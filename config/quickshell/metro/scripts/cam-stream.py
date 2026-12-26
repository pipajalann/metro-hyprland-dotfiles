#!/usr/bin/env python3
"""
Private MJPEG webcam streamer + 2-Way Intercom bound exclusively to Tailscale.
- Bind IP: tailscale0 IPv4 only (refuses to run if Tailscale is down).
- TLS: Automatically uses official Tailscale HTTPS certs in ~/.config/quickshell/metro/certs/ if present.
- Auth: HTTP Basic Auth reusing ~/.config/quickshell/metro/cam-auth.json (0600).
- Video: 1280x720 @ 15fps via ffmpeg /dev/video0.
- Phone Mic -> Laptop Speaker: Real-time 16kHz PCM streaming to on-demand PipeWire `pw-cat` (auto-unmutes speaker).
- Laptop Mic -> Phone Speaker: Optional on-demand `LISTEN` toggle via `ffmpeg -f pulse` (0% CPU when OFF).
- Auto-off: shuts down automatically after 30 minutes (1800s) and releases /dev/video0 & audio devices.
"""
import base64
import hmac
import http.server
import json
import os
import secrets
import signal
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import time
import urllib.parse

PORT = 8765
AUTO_OFF_SECONDS = 1800
AUTH_FILE = os.path.expanduser("~/.config/quickshell/metro/cam-auth.json")
CERT_DIR = os.path.expanduser("~/.config/quickshell/metro/certs")
CERT_FILE = os.path.join(CERT_DIR, "tailscale.crt")
KEY_FILE = os.path.join(CERT_DIR, "tailscale.key")
REMOTE_CTL = os.path.expanduser("~/.config/quickshell/metro/scripts/remote-control.sh")
DEVICE = "/dev/video0"


def ensure_auth():
    os.makedirs(os.path.dirname(AUTH_FILE), exist_ok=True)
    if os.path.isfile(AUTH_FILE):
        try:
            with open(AUTH_FILE, "r", encoding="utf-8") as f:
                data = json.load(f)
            if data.get("username") and data.get("password"):
                os.chmod(AUTH_FILE, 0o600)
                return data["username"], data["password"]
        except Exception:
            pass
    username = "pipa"
    password = secrets.token_urlsafe(12)
    fd = os.open(AUTH_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump({"username": username, "password": password}, f, indent=2)
    os.chmod(AUTH_FILE, 0o600)
    return username, password


def get_tailscale_ip():
    try:
        r = subprocess.run(["tailscale", "ip", "-4"], capture_output=True, text=True, timeout=3)
        if r.returncode == 0:
            for ln in r.stdout.splitlines():
                ip = ln.strip()
                if ip.startswith("100."):
                    return ip
    except Exception:
        pass
    return ""


def load_tls_context():
    if os.path.isfile(CERT_FILE) and os.path.isfile(KEY_FILE):
        try:
            ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            ctx.load_cert_chain(certfile=CERT_FILE, keyfile=KEY_FILE)
            return ctx
        except Exception as e:
            sys.stderr.write(f"[cam-stream] TLS cert load failed (falling back to HTTP): {e}\n")
            sys.stderr.flush()
    return None


class FrameHub:
    def __init__(self):
        self.lock = threading.Condition()
        self.frame = b""
        self.seq = 0
        self.running = True
        self.proc = None

    def start(self):
        t = threading.Thread(target=self._capture_loop, daemon=True)
        t.start()

    def _spawn_ffmpeg(self, use_mjpeg_input):
        cmd = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-f", "v4l2"]
        if use_mjpeg_input:
            cmd.extend(["-input_format", "mjpeg"])
        cmd.extend([
            "-video_size", "1280x720",
            "-framerate", "15",
            "-i", DEVICE,
            "-f", "mjpeg",
            "-q:v", "6",
            "pipe:1",
        ])
        return subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            bufsize=0,
        )

    def _capture_loop(self):
        use_mjpeg = True
        while self.running:
            try:
                self.proc = self._spawn_ffmpeg(use_mjpeg)
                buf = bytearray()
                got_frame = False
                while self.running and self.proc.poll() is None:
                    chunk = self.proc.stdout.read(16384)
                    if not chunk:
                        break
                    buf.extend(chunk)
                    while True:
                        soi = buf.find(b"\xff\xd8")
                        if soi < 0:
                            if len(buf) > 131072:
                                buf.clear()
                            break
                        if soi > 0:
                            del buf[:soi]
                        eoi = buf.find(b"\xff\xd9", 2)
                        if eoi < 0:
                            break
                        jpg = bytes(buf[: eoi + 2])
                        del buf[: eoi + 2]
                        got_frame = True
                        with self.lock:
                            self.frame = jpg
                            self.seq += 1
                            self.lock.notify_all()
                if not got_frame and use_mjpeg:
                    use_mjpeg = False
                    continue
                if self.running:
                    time.sleep(0.5)
            except Exception:
                if self.running:
                    time.sleep(0.8)

    def stop(self):
        self.running = False
        if self.proc is not None:
            try:
                self.proc.terminate()
                self.proc.wait(timeout=2)
            except Exception:
                try:
                    self.proc.kill()
                except Exception:
                    pass
            self.proc = None
        with self.lock:
            self.lock.notify_all()


class AudioOutHub:
    """On-demand PipeWire speaker playback for real-time 16kHz s16le mono PCM from phone mic."""
    def __init__(self):
        self.lock = threading.Lock()
        self.proc = None
        self.last_ts = 0.0
        self.running = True
        t = threading.Thread(target=self._idle_reaper, daemon=True)
        t.start()

    def _close_proc_locked(self):
        p = self.proc
        self.proc = None
        if p is not None:
            try:
                if p.stdin:
                    p.stdin.close()
            except Exception:
                pass
            if p.poll() is None:
                try:
                    p.terminate()
                    p.wait(timeout=0.5)
                except Exception:
                    try:
                        p.kill()
                    except Exception:
                        pass

    def _unmute_speaker(self):
        try:
            subprocess.Popen(
                ["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "0"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except Exception:
            pass

    def write_pcm(self, pcm_bytes):
        if not self.running or not pcm_bytes:
            return False
        # Ensure even byte count for 16-bit PCM samples
        if len(pcm_bytes) % 2 != 0:
            pcm_bytes = pcm_bytes[:-1]
        if not pcm_bytes:
            return False
        with self.lock:
            if not self.running:
                return False
            if self.proc is None or self.proc.poll() is not None:
                self._close_proc_locked()
                self._unmute_speaker()
                try:
                    self.proc = subprocess.Popen(
                        [
                            "pw-cat", "--playback", "--raw",
                            "--rate", "16000",
                            "--channels", "1",
                            "--format", "s16",
                            "--latency", "100ms",
                            "-",
                        ],
                        stdin=subprocess.PIPE,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                    )
                except Exception as e:
                    sys.stderr.write(f"[cam-stream] pw-cat launch failed: {e}\n")
                    sys.stderr.flush()
                    self.proc = None
                    return False
            try:
                self.proc.stdin.write(pcm_bytes)
                self.proc.stdin.flush()
                self.last_ts = time.monotonic()
                return True
            except Exception:
                self._close_proc_locked()
                return False

    def end_talk(self):
        with self.lock:
            self._close_proc_locked()

    def _idle_reaper(self):
        while self.running:
            time.sleep(0.5)
            with self.lock:
                if self.proc is not None and (time.monotonic() - self.last_ts) > 1.8:
                    self._close_proc_locked()

    def stop(self):
        self.running = False
        with self.lock:
            self._close_proc_locked()


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True
    ssl_context = None

    def process_request_thread(self, request, client_address):
        if self.ssl_context is not None:
            try:
                request.settimeout(5.0)
                request = self.ssl_context.wrap_socket(request, server_side=True)
                request.settimeout(None)
            except Exception:
                self.shutdown_request(request)
                return
        super().process_request_thread(request, client_address)


def make_handler(hub, audio_out, username, password, start_ts, stop_callback, is_https):
    expected_token = base64.b64encode(f"{username}:{password}".encode("utf-8")).decode("ascii")
    active_mic_procs = set()
    mic_lock = threading.Lock()

    def stop_all_room_mics():
        with mic_lock:
            procs = list(active_mic_procs)
            active_mic_procs.clear()
        for p in procs:
            if p.poll() is None:
                try:
                    p.terminate()
                    p.wait(timeout=0.5)
                except Exception:
                    try:
                        p.kill()
                    except Exception:
                        pass

    class CamHandler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            return

        def _check_auth(self):
            hdr = self.headers.get("Authorization", "")
            if hdr.startswith("Basic "):
                got = hdr[6:].strip()
                if hmac.compare_digest(got, expected_token):
                    return True
            body = b"Authentication required"
            self.send_response(401)
            self.send_header("WWW-Authenticate", 'Basic realm="Metro Camera"')
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
            return False

        def do_GET(self):
            if not self._check_auth():
                return

            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path

            if path == "/":
                rem_min = max(1, int((AUTO_OFF_SECONDS - (time.time() - start_ts)) / 60) + 1)
                tls_badge = "HTTPS" if is_https else "HTTP"
                html = f"""<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=4,user-scalable=yes">
<title>Metro Camera</title>
<style>
  *{{box-sizing:border-box}}
  html,body{{margin:0;padding:0;background:#000;color:#fff;font-family:system-ui,-apple-system,sans-serif;height:100%;display:flex;flex-direction:column;overflow:hidden}}
  header{{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;padding:8px 12px;background:#0d0d0d;border-bottom:1px solid #2a2a2a}}
  .meta{{font-size:12px;color:#9a9a9a;display:flex;align-items:center;gap:8px;flex-wrap:wrap}}
  .meta strong{{color:#fff;font-weight:600}}
  .pill{{font-family:ui-monospace,monospace;font-size:10px;padding:2px 6px;border:1px solid #333;color:#ccc}}
  .pill.tls{{border-color:#00aba9;color:#00aba9}}
  button{{border:1px solid #333;background:#1a1a1a;color:#ddd;padding:7px 12px;font-size:12px;font-weight:600;border-radius:0;cursor:pointer;letter-spacing:.3px;user-select:none;-webkit-user-select:none;touch-action:manipulation}}
  button.stop{{background:#e51400;color:#fff;border-color:#e51400}}
  main{{flex:1;display:flex;align-items:center;justify-content:center;overflow:hidden;background:#000;min-height:0;position:relative}}
  img{{max-width:100%;max-height:100%;object-fit:contain;display:block}}
  .dock{{display:flex;flex-direction:column;gap:8px;padding:10px 12px;background:#0d0d0d;border-top:1px solid #2a2a2a}}
  .row{{display:flex;align-items:center;gap:8px}}
  #pttBtn{{flex:1;padding:14px 12px;font-size:13px;background:#1a1a1a;color:#fff;border:1px solid #444;position:relative;overflow:hidden}}
  #pttBtn.talking{{background:#e51400;border-color:#e51400;color:#fff}}
  #lvlBar{{position:absolute;left:0;bottom:0;height:3px;width:0%;background:#fff;transition:width 60ms linear}}
  #liveBtn.active{{background:#e51400;border-color:#e51400;color:#fff}}
  #listenBtn.active{{background:#fff;border-color:#fff;color:#000}}
  #statusLine{{font-size:11px;color:#9a9a9a;min-height:14px;text-align:center}}
  #statusLine.warn{{color:#f0a30a}}
</style>
</head>
<body>
  <header>
    <div class="meta">
      <strong>PIPAJALAN</strong>
      <span class="pill {'tls' if is_https else ''}">{tls_badge}</span>
      <span>720p (~{rem_min}m)</span>
    </div>
    <form id="stopForm" method="POST" action="/stop" style="margin:0"><button type="submit" id="stopBtn" class="stop">STOP</button></form>
  </header>
  <main><img id="feedImg" src="/stream" alt="Live Camera"></main>
  <section class="dock">
    <div class="row">
      <button type="button" id="pttBtn">HOLD TO TALK<span id="lvlBar"></span></button>
      <button type="button" id="liveBtn">LIVE MIC</button>
      <button type="button" id="listenBtn">LISTEN</button>
    </div>
    <div id="statusLine">Interkom siap — tahan HOLD TO TALK untuk bicara ke speaker laptop</div>
  </section>
  <audio id="roomAudio" preload="none" style="display:none"></audio>
  <script>
    const stopForm = document.getElementById('stopForm');
    const stopBtn = document.getElementById('stopBtn');
    const feedImg = document.getElementById('feedImg');
    const pttBtn = document.getElementById('pttBtn');
    const liveBtn = document.getElementById('liveBtn');
    const listenBtn = document.getElementById('listenBtn');
    const lvlBar = document.getElementById('lvlBar');
    const statusLine = document.getElementById('statusLine');
    const roomAudio = document.getElementById('roomAudio');

    let stopping = false;
    let listening = false;
    let liveMicOn = false;
    let pttHeld = false;
    let micStream = null;
    let audioCtx = null;
    let micSource = null;
    let procNode = null;
    let pcmAccum = [];
    let pcmSamples = 0;
    let sendChain = Promise.resolve();
    let pendingPosts = 0;

    function setStatus(msg, isWarn = false) {{
      statusLine.textContent = msg;
      statusLine.classList.toggle('warn', isWarn);
    }}

    function isTalking() {{
      return pttHeld || liveMicOn;
    }}

    function downsampleTo16kInt16(float32, inRate) {{
      const outRate = 16000;
      if (inRate === outRate) {{
        const out = new Int16Array(float32.length);
        for (let i = 0; i < float32.length; i++) {{
          const s = Math.max(-1, Math.min(1, float32[i]));
          out[i] = s < 0 ? s * 32768 : s * 32767;
        }}
        return out;
      }}
      const ratio = inRate / outRate;
      const outLen = Math.max(1, Math.floor(float32.length / ratio));
      const out = new Int16Array(outLen);
      for (let i = 0; i < outLen; i++) {{
        const start = Math.floor(i * ratio);
        const end = Math.min(float32.length, Math.floor((i + 1) * ratio));
        let sum = 0, cnt = 0;
        for (let j = start; j < end; j++) {{ sum += float32[j]; cnt++; }}
        const s = Math.max(-1, Math.min(1, cnt ? (sum / cnt) : 0));
        out[i] = s < 0 ? s * 32768 : s * 32767;
      }}
      return out;
    }}

    function pushPcmChunk(int16Arr) {{
      if (pendingPosts > 3) return;
      pendingPosts++;
      const bytes = new Uint8Array(int16Arr.buffer, int16Arr.byteOffset, int16Arr.byteLength);
      sendChain = sendChain.then(() =>
        fetch('/talk-chunk', {{
          method: 'POST',
          headers: {{ 'Content-Type': 'application/octet-stream' }},
          body: bytes,
        }}).catch(() => {{}}).finally(() => {{ pendingPosts = Math.max(0, pendingPosts - 1); }})
      );
    }}

    async function ensureMicReady() {{
      if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) {{
        setStatus('Browser butuh HTTPS untuk izin Mic — jalankan setup Tailscale HTTPS di laptop', true);
        return false;
      }}
      if (micStream && audioCtx) {{
        if (audioCtx.state === 'suspended') await audioCtx.resume();
        return true;
      }}
      try {{
        micStream = await navigator.mediaDevices.getUserMedia({{
          audio: {{
            echoCancellation: true,
            noiseSuppression: true,
            autoGainControl: true,
            channelCount: 1,
          }},
          video: false,
        }});
        const AC = window.AudioContext || window.webkitAudioContext;
        audioCtx = new AC();
        if (audioCtx.state === 'suspended') await audioCtx.resume();
        micSource = audioCtx.createMediaStreamSource(micStream);
        procNode = audioCtx.createScriptProcessor(4096, 1, 1);
        const zeroGain = audioCtx.createGain();
        zeroGain.gain.value = 0;
        procNode.onaudioprocess = (ev) => {{
          if (!isTalking()) {{
            lvlBar.style.width = '0%';
            return;
          }}
          const input = ev.inputBuffer.getChannelData(0);
          let peak = 0;
          for (let i = 0; i < input.length; i += 8) {{
            const a = Math.abs(input[i]);
            if (a > peak) peak = a;
          }}
          lvlBar.style.width = Math.min(100, Math.round(peak * 160)) + '%';
          const down = downsampleTo16kInt16(input, audioCtx.sampleRate);
          pcmAccum.push(down);
          pcmSamples += down.length;
          if (pcmSamples >= 3200) {{
            const merged = new Int16Array(pcmSamples);
            let off = 0;
            for (const part of pcmAccum) {{
              merged.set(part, off);
              off += part.length;
            }}
            pcmAccum = [];
            pcmSamples = 0;
            pushPcmChunk(merged);
          }}
        }};
        micSource.connect(procNode);
        procNode.connect(zeroGain);
        zeroGain.connect(audioCtx.destination);
        return true;
      }} catch (err) {{
        setStatus('Izin Mic ditolak/gagal: ' + (err && err.name ? err.name : err), true);
        return false;
      }}
    }}

    function flushTalkEnd() {{
      if (pcmSamples > 0) {{
        const merged = new Int16Array(pcmSamples);
        let off = 0;
        for (const part of pcmAccum) {{
          merged.set(part, off);
          off += part.length;
        }}
        pcmAccum = [];
        pcmSamples = 0;
        pushPcmChunk(merged);
      }}
      lvlBar.style.width = '0%';
      sendChain = sendChain.then(() => fetch('/talk-end', {{ method: 'POST' }}).catch(() => {{}}));
    }}

    function updateTalkUi() {{
      const talking = isTalking();
      pttBtn.classList.toggle('talking', pttHeld);
      liveBtn.classList.toggle('active', liveMicOn);
      // Auto-duck room audio while speaking to prevent acoustic feedback
      if (listening) roomAudio.muted = talking;
      if (talking) {{
        setStatus(liveMicOn ? 'LIVE MIC ON — suara langsung keluar di speaker laptop' : 'BICARA... (lepas tombol untuk berhenti)');
      }} else {{
        setStatus(listening ? 'LISTEN ON — mendengarkan mic ruangan laptop' : 'Interkom siap — tahan HOLD TO TALK untuk bicara ke speaker laptop');
      }}
    }}

    async function startPtt(e) {{
      e.preventDefault();
      if (liveMicOn) return;
      const ok = await ensureMicReady();
      if (!ok) return;
      pttHeld = true;
      updateTalkUi();
    }}

    function stopPtt(e) {{
      if (e) e.preventDefault();
      if (!pttHeld) return;
      pttHeld = false;
      if (!isTalking()) flushTalkEnd();
      updateTalkUi();
    }}

    pttBtn.addEventListener('pointerdown', startPtt);
    pttBtn.addEventListener('pointerup', stopPtt);
    pttBtn.addEventListener('pointercancel', stopPtt);
    pttBtn.addEventListener('pointerleave', stopPtt);
    pttBtn.addEventListener('contextmenu', (e) => e.preventDefault());

    liveBtn.addEventListener('click', async () => {{
      if (liveMicOn) {{
        liveMicOn = false;
        pttHeld = false;
        flushTalkEnd();
        updateTalkUi();
      }} else {{
        const ok = await ensureMicReady();
        if (!ok) return;
        pttHeld = false;
        liveMicOn = true;
        updateTalkUi();
      }}
    }});

    listenBtn.addEventListener('click', () => {{
      if (listening) {{
        listening = false;
        listenBtn.classList.remove('active');
        try {{ roomAudio.pause(); roomAudio.removeAttribute('src'); roomAudio.load(); }} catch (_) {{}}
        updateTalkUi();
      }} else {{
        listening = true;
        listenBtn.classList.add('active');
        roomAudio.muted = isTalking();
        roomAudio.src = '/audio?t=' + Date.now();
        roomAudio.play().catch(() => {{}});
        updateTalkUi();
      }}
    }});

    function teardownLocalMedia() {{
      liveMicOn = false;
      pttHeld = false;
      listening = false;
      try {{ roomAudio.pause(); roomAudio.removeAttribute('src'); roomAudio.load(); }} catch (_) {{}}
      try {{ if (micStream) micStream.getTracks().forEach((t) => t.stop()); }} catch (_) {{}}
      try {{ if (audioCtx) audioCtx.close(); }} catch (_) {{}}
    }}

    stopForm.addEventListener('submit', async (e) => {{
      e.preventDefault();
      if (stopping) return;
      stopping = true;
      stopBtn.disabled = true;
      stopBtn.textContent = '...';
      teardownLocalMedia();
      try {{ feedImg.src = ''; feedImg.removeAttribute('src'); }} catch (_) {{}}
      try {{ await fetch('/stop', {{ method: 'POST', keepalive: true }}); }} catch (_) {{}}
      document.body.innerHTML = '<div style="padding:28px;font-family:sans-serif"><h2>Camera stopped</h2><p style="color:#9a9a9a">Kamera, audio & indikator taskbar laptop sudah dimatikan.</p></div>';
    }});
  </script>
</body>
</html>""".encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(len(html)))
                self.end_headers()
                self.wfile.write(html)
                return

            if path == "/stream":
                try:
                    self.connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                except Exception:
                    pass
                self.send_response(200)
                self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
                self.send_header("Pragma", "no-cache")
                self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
                self.send_header("Connection", "close")
                self.end_headers()
                last_seq = -1
                try:
                    while hub.running:
                        with hub.lock:
                            hub.lock.wait_for(lambda: not hub.running or hub.seq != last_seq, timeout=2.0)
                            if not hub.running:
                                break
                            if hub.seq == last_seq or not hub.frame:
                                continue
                            jpg = hub.frame
                            last_seq = hub.seq
                        part = (
                            b"--frame\r\n"
                            b"Content-Type: image/jpeg\r\n"
                            + f"Content-Length: {len(jpg)}\r\n\r\n".encode("ascii")
                            + jpg
                            + b"\r\n"
                        )
                        self.wfile.write(part)
                        self.wfile.flush()
                except Exception:
                    return
                finally:
                    self.close_connection = True
                return

            if path == "/audio":
                try:
                    self.connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                except Exception:
                    pass
                mic_proc = None
                try:
                    mic_proc = subprocess.Popen(
                        [
                            "ffmpeg", "-hide_banner", "-loglevel", "error",
                            "-f", "pulse", "-i", "default",
                            "-ac", "1", "-ar", "24000",
                            "-c:a", "libmp3lame", "-b:a", "48k",
                            "-flush_packets", "1",
                            "-f", "mp3", "pipe:1",
                        ],
                        stdout=subprocess.PIPE,
                        stderr=subprocess.DEVNULL,
                        bufsize=0,
                    )
                except Exception:
                    self.send_response(503)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return

                with mic_lock:
                    active_mic_procs.add(mic_proc)

                self.send_response(200)
                self.send_header("Content-Type", "audio/mpeg")
                self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
                self.send_header("Connection", "close")
                self.end_headers()
                try:
                    while hub.running and mic_proc.poll() is None:
                        chunk = mic_proc.stdout.read(2048)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        self.wfile.flush()
                except Exception:
                    return
                finally:
                    with mic_lock:
                        active_mic_procs.discard(mic_proc)
                    if mic_proc.poll() is None:
                        try:
                            mic_proc.terminate()
                            mic_proc.wait(timeout=0.5)
                        except Exception:
                            try:
                                mic_proc.kill()
                            except Exception:
                                pass
                    self.close_connection = True
                return

            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_POST(self):
            if not self._check_auth():
                return

            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path

            if path == "/talk-chunk":
                cl = min(131072, int(self.headers.get("Content-Length") or "0"))
                pcm = self.rfile.read(cl) if cl > 0 else b""
                ok = audio_out.write_pcm(pcm)
                self.send_response(204 if ok else 500)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return

            if path == "/talk-end":
                audio_out.end_talk()
                self.send_response(204)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return

            if path == "/stop":
                body = b"<!doctype html><html><body style='background:#000;color:#fff;font-family:sans-serif;padding:24px'><h2>Camera stopped</h2></body></html>"
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)
                self.wfile.flush()
                self.close_connection = True
                try:
                    subprocess.Popen(
                        ["systemd-run", "--user", "--quiet", "--collect", "/bin/bash", REMOTE_CTL, "cam", "stop"],
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        start_new_session=True,
                    )
                except Exception:
                    pass
                threading.Thread(target=stop_callback, daemon=True).start()
                return

            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()

    return CamHandler, stop_all_room_mics


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--ensure-auth":
        u, p = ensure_auth()
        print(json.dumps({"username": u, "password": p}))
        return

    ts_ip = get_tailscale_ip()
    if not ts_ip:
        sys.stderr.write("Tailscale IPv4 not available (refusing to bind non-Tailscale interface).\n")
        sys.exit(2)

    username, password = ensure_auth()
    tls_ctx = load_tls_context()
    hub = FrameHub()
    hub.start()
    audio_out = AudioOutHub()
    start_ts = time.time()
    server_holder = {"srv": None}
    shutting_down = threading.Event()
    stop_mics_holder = {"fn": None}

    def _spawn_detached_sync():
        try:
            subprocess.Popen(
                ["systemd-run", "--user", "--quiet", "--collect", "/bin/bash", REMOTE_CTL, "sync"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        except Exception:
            pass

    def shutdown_all(*_args):
        if shutting_down.is_set():
            return
        shutting_down.set()
        hub.stop()
        audio_out.stop()
        if stop_mics_holder["fn"] is not None:
            try:
                stop_mics_holder["fn"]()
            except Exception:
                pass
        def _force_exit():
            time.sleep(0.6)
            _spawn_detached_sync()
            os._exit(0)
        threading.Thread(target=_force_exit, daemon=True).start()
        srv = server_holder.get("srv")
        if srv is not None:
            try:
                srv.shutdown()
            except Exception:
                pass

    def handle_signal(*_args):
        threading.Thread(target=shutdown_all, daemon=True).start()

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    auto_off = threading.Timer(AUTO_OFF_SECONDS, shutdown_all)
    auto_off.daemon = True
    auto_off.start()

    handler, stop_mics = make_handler(hub, audio_out, username, password, start_ts, shutdown_all, tls_ctx is not None)
    stop_mics_holder["fn"] = stop_mics
    srv = ThreadingHTTPServer((ts_ip, PORT), handler)
    srv.ssl_context = tls_ctx
    server_holder["srv"] = srv
    try:
        srv.serve_forever()
    finally:
        auto_off.cancel()
        hub.stop()
        audio_out.stop()
        stop_mics()
        srv.server_close()
        _spawn_detached_sync()


if __name__ == "__main__":
    main()
