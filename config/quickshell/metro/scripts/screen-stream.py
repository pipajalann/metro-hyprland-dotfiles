#!/usr/bin/env python3
"""
Ultra-Low-Latency View-Only Wayland Screen Streamer (Native H.264 fMP4 + Smooth Android PiP)
bound exclusively to Tailscale.
- Bind IP: tailscale0 IPv4 only (refuses to run if Tailscale is down).
- Auth: HTTP Basic Auth reusing ~/.config/quickshell/metro/cam-auth.json (0600).
- Capture:
  * Instant 1-frame `grim` seed on connect (works even when laptop screen is 100% static!).
  * Persistent `wf-recorder --no-dmabuf -c rawvideo -m rawvideo` (Wayland damage-tracked, zero 32KB AVIO delay,
    zero i915 VA-API hang risk) updates the latest YUV420p frame in RAM whenever pixels change.
  * Constant-FPS feeder feeds latest YUV420p frame into `ffmpeg` (`libx264 ultrafast zerolatency`, 2 threads)
    producing per-frame fragmented MP4 (`frag_every_frame`, `-flush_packets 1`) -> first keyframe in ~150ms!
  * Automatic fallback to `grim` updater if `wf-recorder` is unavailable/busy, while STILL streaming native H.264!
- Playback: Native hardware-decoded H.264 <video> via MediaSource Extensions (MSE) over WebSocket
            + direct /video.mp4 fallback. Silky-smooth 20-24 FPS in Android floating Picture-in-Picture (PiP)!
- On-demand: 0% CPU when no viewer tab is connected; auto-off after 30 minutes (1800s).
"""
import base64
import hmac
import http.server
import json
import os
import secrets
import select
import signal
import socket
import socketserver
import struct
import subprocess
import sys
import threading
import time
import urllib.parse

PORT = 8766
AUTO_OFF_SECONDS = 1800
AUTH_FILE = os.path.expanduser("~/.config/quickshell/metro/cam-auth.json")
REMOTE_CTL = os.path.expanduser("~/.config/quickshell/metro/scripts/remote-control.sh")
LOCK_STATE_FILE = "/tmp/metro-locked-devices.json"
INPUT_IDLE_UNLOCK_SECONDS = 60.0

PRESETS = {
    "fast": {
        "label": "FAST 540p 30",
        "width": 960,
        "fps": 30,
        "crf": 29,
        "grim_scale": "0.5",
    },
    "smooth": {
        "label": "SMOOTH 720p 30",
        "width": 1280,
        "fps": 30,
        "crf": 27,
        "grim_scale": "0.67",
    },
    "sharp": {
        "label": "SHARP 1080p 20",
        "width": 1920,
        "fps": 20,
        "crf": 25,
        "grim_scale": "1.0",
    },
}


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


def get_builtin_input_devices():
    """
    Query exact Hyprland device names for ONLY the laptop's built-in physical inputs
    (keyboard, touchpad, trackpoint, touchscreen). Never touches KDE Connect virtual
    devices or external USB/2.4G wireless receivers.
    """
    found = []
    try:
        r = subprocess.run(["hyprctl", "devices", "-j"], capture_output=True, text=True, timeout=2)
        if r.returncode == 0:
            data = json.loads(r.stdout)
            for kb in data.get("keyboards", []):
                name = str(kb.get("name") or "")
                low = name.lower()
                if "at-translated-set-2-keyboard" in low:
                    found.append(name)
            for m in data.get("mice", []):
                name = str(m.get("name") or "")
                low = name.lower()
                if any(k in low for k in ("synaptics", "trackpoint", "elan")):
                    found.append(name)
            for t in data.get("touch", []):
                name = str(t.get("name") or "")
                if name:
                    found.append(name)
    except Exception:
        pass
    if not found:
        found = [
            "at-translated-set-2-keyboard",
            "synaptics-tm3471-020",
            "tpps/2-ibm-trackpoint",
            "elan-touchscreen",
        ]
    # Deduplicate preserving order
    return list(dict.fromkeys(found))


def _state_touchscreen_enabled():
    """Respect Metro Settings -> Touchscreen toggle so UNLOCK INPUT doesn't force it back ON."""
    state_path = os.path.expanduser("~/.config/quickshell/metro/state.json")
    try:
        with open(state_path, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict) and isinstance(data.get("touchscreenEnabled"), bool):
            return data["touchscreenEnabled"]
    except Exception:
        pass
    return True


def _apply_hypr_device_enabled(devices, enabled):
    flag = "true" if enabled else "false"
    allow_touch = _state_touchscreen_enabled() if enabled else True
    applied = []
    for name in devices:
        if enabled and not allow_touch and "touchscreen" in str(name).lower():
            continue
        safe = str(name).replace("\\", "\\\\").replace('"', '\\"')
        expr = f'hl.device({{ name = "{safe}", enabled = {flag} }})'
        try:
            r = subprocess.run(["hyprctl", "eval", expr], capture_output=True, text=True, timeout=2)
            if r.returncode == 0:
                applied.append(name)
        except Exception:
            pass
    return applied


def _metro_toast(msg):
    try:
        subprocess.Popen(
            ["qs", "ipc", "-c", "metro", "call", "metro", "showToast", msg],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


def get_active_monitor():
    """Return (name, width, height) of focused Hyprland monitor."""
    try:
        r = subprocess.run(["hyprctl", "monitors", "-j"], capture_output=True, text=True, timeout=2)
        if r.returncode == 0:
            mons = json.loads(r.stdout)
            if isinstance(mons, list) and mons:
                chosen = None
                for m in mons:
                    if m.get("focused"):
                        chosen = m
                        break
                if chosen is None:
                    chosen = mons[0]
                name = str(chosen.get("name") or "")
                w = int(chosen.get("width") or 1920)
                h = int(chosen.get("height") or 1080)
                if w > 0 and h > 0:
                    return name, w, h
    except Exception:
        pass
    return "", 1920, 1080


def calc_target_dims(mon_w, mon_h, target_w):
    w = min(target_w, mon_w) if mon_w > 0 else target_w
    w = max(320, (w // 2) * 2)
    h = int(round(w * (mon_h / float(mon_w)))) if mon_w > 0 and mon_h > 0 else int(round(w * 9 / 16))
    h = max(180, (h // 2) * 2)
    return w, h


def capture_grim_yuv(w, h, scale):
    """Grab one instant frame via grim (works even on 100% static desktop) as exact WxH yuv420p bytes."""
    expected = w * h * 3 // 2
    try:
        g = subprocess.run(["grim", "-t", "ppm", "-s", scale, "-"], capture_output=True, timeout=2.5)
        if g.returncode != 0 or len(g.stdout) < 100:
            return b""
        f = subprocess.run(
            [
                "ffmpeg", "-hide_banner", "-loglevel", "error",
                "-f", "image2pipe", "-vcodec", "ppm", "-i", "pipe:0",
                "-vf", f"scale={w}:{h}:flags=fast_bilinear,format=yuv420p",
                "-frames:v", "1", "-f", "rawvideo", "pipe:1",
            ],
            input=g.stdout,
            capture_output=True,
            timeout=2.5,
        )
        if f.returncode == 0 and len(f.stdout) == expected:
            return f.stdout
    except Exception:
        pass
    return b""


def extract_avcc_codec(moov_box):
    idx = moov_box.find(b"avcC")
    if idx >= 0 and idx + 8 <= len(moov_box):
        p, c, l = moov_box[idx + 5], moov_box[idx + 6], moov_box[idx + 7]
        return f"avc1.{p:02x}{c:02x}{l:02x}"
    return "avc1.42c01f"


def is_avcc_keyframe(mdat_box):
    pos = 8
    n = len(mdat_box)
    while pos + 5 <= n:
        nal_len = struct.unpack(">I", mdat_box[pos : pos + 4])[0]
        if nal_len <= 0 or pos + 4 + nal_len > n:
            break
        if (mdat_box[pos + 4] & 0x1F) == 5:
            return True
        pos += 4 + nal_len
    return False


class ScreenHub:
    def __init__(self):
        self.lock = threading.Condition()
        self.running = True
        self.viewers = 0
        self.preset_key = "smooth"
        self.preset_gen = 0

        # Live H.264 fMP4 stream state
        self.init_seg = b""
        self.codec = "avc1.42c01f"
        self.stream_gen = 0
        self.frag_seq = 0
        self.frags = []  # ring of (seq, is_keyframe, bytes), starting at latest keyframe

        self._procs = []
        self._proc_lock = threading.Lock()
        self._stop_session = threading.Event()

        # Built-in physical input lock state (runtime-only, auto-unlocks on stop/idle/exit)
        self.input_locked = False
        self._locked_devices = []
        self._input_lock = threading.Lock()
        self._idle_unlock_timer = None

    def set_input_locked(self, locked, reason=""):
        with self._input_lock:
            if self._idle_unlock_timer is not None:
                self._idle_unlock_timer.cancel()
                self._idle_unlock_timer = None
            if locked:
                devices = get_builtin_input_devices()
                applied = _apply_hypr_device_enabled(devices, False)
                self._locked_devices = list(devices)
                self.input_locked = True
                try:
                    with open(LOCK_STATE_FILE, "w", encoding="utf-8") as f:
                        json.dump({"pid": os.getpid(), "devices": self._locked_devices}, f)
                except Exception:
                    pass
                _metro_toast("Laptop input LOCKED (remote only)")
                return True, applied
            else:
                devices = list(self._locked_devices)
                if os.path.isfile(LOCK_STATE_FILE):
                    try:
                        with open(LOCK_STATE_FILE, "r", encoding="utf-8") as f:
                            saved = json.load(f)
                        if isinstance(saved, dict) and isinstance(saved.get("devices"), list):
                            devices = list(dict.fromkeys(devices + saved["devices"]))
                        elif isinstance(saved, list):
                            devices = list(dict.fromkeys(devices + saved))
                    except Exception:
                        pass
                if not devices:
                    devices = get_builtin_input_devices()
                was_locked = self.input_locked or os.path.isfile(LOCK_STATE_FILE)
                applied = _apply_hypr_device_enabled(devices, True)
                self._locked_devices = []
                self.input_locked = False
                try:
                    if os.path.isfile(LOCK_STATE_FILE):
                        os.remove(LOCK_STATE_FILE)
                except Exception:
                    pass
                if was_locked:
                    msg = f"Laptop input UNLOCKED ({reason})" if reason else "Laptop input UNLOCKED"
                    _metro_toast(msg)
                return False, applied

    def is_input_locked(self):
        with self._input_lock:
            return self.input_locked

    def _schedule_idle_unlock(self):
        with self._input_lock:
            if self._idle_unlock_timer is not None:
                self._idle_unlock_timer.cancel()
                self._idle_unlock_timer = None
            if not self.input_locked:
                return
            t = threading.Timer(INPUT_IDLE_UNLOCK_SECONDS, self._auto_unlock_if_still_idle)
            t.daemon = True
            self._idle_unlock_timer = t
            t.start()

    def _cancel_idle_unlock(self):
        with self._input_lock:
            if self._idle_unlock_timer is not None:
                self._idle_unlock_timer.cancel()
                self._idle_unlock_timer = None

    def _auto_unlock_if_still_idle(self):
        with self.lock:
            idle = (self.viewers == 0)
        if idle and self.is_input_locked():
            self.set_input_locked(False, reason="auto: viewer disconnected")

    def _kill_procs(self):
        self._stop_session.set()
        with self._proc_lock:
            procs = list(self._procs)
            self._procs = []
        for p in procs:
            if p is not None and p.poll() is None:
                try:
                    p.terminate()
                except Exception:
                    pass
        for p in procs:
            if p is not None and p.poll() is None:
                try:
                    p.wait(timeout=0.8)
                except Exception:
                    try:
                        p.kill()
                    except Exception:
                        pass

    def set_preset(self, key):
        if key in PRESETS:
            with self.lock:
                if self.preset_key == key:
                    return
                self.preset_key = key
                self.preset_gen += 1
                self.init_seg = b""
                self.frags = []
                self.lock.notify_all()
            self._kill_procs()

    def get_preset_key(self):
        with self.lock:
            return self.preset_key

    def add_viewer(self):
        with self.lock:
            self.viewers += 1
            self.lock.notify_all()
        self._cancel_idle_unlock()

    def remove_viewer(self):
        should_stop = False
        with self.lock:
            self.viewers = max(0, self.viewers - 1)
            should_stop = (self.viewers == 0)
            self.lock.notify_all()
        if should_stop:
            threading.Thread(target=self._stop_if_idle, daemon=True).start()
            self._schedule_idle_unlock()

    def _stop_if_idle(self):
        time.sleep(2.5)
        with self.lock:
            idle = (self.viewers == 0)
        if idle:
            self._kill_procs()

    def start(self):
        t = threading.Thread(target=self._capture_loop, daemon=True)
        t.start()

    def _run_h264_session(self, cfg, gen):
        """
        Capture raw YUV420p frames from Wayland (grim seed + wf-recorder damage-tracked rawvideo,
        with grim fallback), pace at constant FPS into ffmpeg libx264 zerolatency -> per-frame fMP4.
        """
        self._stop_session.clear()
        mon_name, mon_w, mon_h = get_active_monitor()
        w, h = calc_target_dims(mon_w, mon_h, int(cfg["width"]))
        fps = int(cfg["fps"])
        frame_size = w * h * 3 // 2

        # 1) Grab instant seed frame via grim (works immediately even on 100% static desktop!)
        seed = capture_grim_yuv(w, h, cfg["grim_scale"])
        if not seed:
            seed = bytes([16] * (w * h) + [128] * (w * h // 2))

        frame_holder = {"yuv": seed}
        frame_lock = threading.Lock()

        # 2) Start persistent ffmpeg H.264 -> per-frame fMP4 encoder
        ff_cmd = [
            "ffmpeg",
            "-hide_banner",
            "-loglevel", "error",
            "-f", "rawvideo",
            "-pix_fmt", "yuv420p",
            "-s", f"{w}x{h}",
            "-r", str(fps),
            "-i", "pipe:0",
            "-c:v", "libx264",
            "-preset", "ultrafast",
            "-tune", "zerolatency",
            "-profile:v", "baseline",
            "-crf", str(cfg["crf"]),
            "-threads", "3",
            "-x264-params", f"keyint={fps}:min-keyint={fps}:scenecut=0:bframes=0",
            "-f", "mp4",
            "-movflags", "empty_moov+default_base_moof+frag_every_frame+skip_trailer",
            "-flush_packets", "1",
            "pipe:1",
        ]

        try:
            ff_proc = subprocess.Popen(
                ff_cmd,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
        except Exception as e:
            sys.stderr.write(f"[screen-stream] ffmpeg launch failed: {e}\n")
            sys.stderr.flush()
            return

        with self._proc_lock:
            self._procs = [ff_proc]

        with self.lock:
            self.init_seg = b""
            self.frags = []
            self.stream_gen += 1
            self.lock.notify_all()

        # 3) Background capture thread: wf-recorder rawvideo (damage-tracked!) with automatic grim fallback
        def capture_worker():
            while self.running and not self._stop_session.is_set():
                r_wf, w_wf = os.pipe()
                wf_cmd = [
                    "wf-recorder",
                    "--no-dmabuf",
                    "-r", str(fps),
                    "-c", "rawvideo",
                    "-m", "rawvideo",
                    "-x", "yuv420p",
                    "-F", f"scale={w}:{h}:flags=fast_bilinear,format=yuv420p",
                    "-y",
                    "-f", f"/dev/fd/{w_wf}",
                ]
                if mon_name:
                    wf_cmd.extend(["-o", mon_name])

                wf_proc = None
                got_wf_frames = 0
                try:
                    wf_proc = subprocess.Popen(
                        wf_cmd,
                        pass_fds=(w_wf,),
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.PIPE,
                    )
                    os.close(w_wf)
                    w_wf = -1
                    with self._proc_lock:
                        if not self._stop_session.is_set():
                            self._procs.append(wf_proc)

                    raw_buf = bytearray()
                    while self.running and not self._stop_session.is_set():
                        rlist, _, _ = select.select([r_wf], [], [], 0.5)
                        if not rlist:
                            if wf_proc.poll() is not None:
                                break
                            continue
                        chunk = os.read(r_wf, 524288)
                        if not chunk:
                            break
                        raw_buf.extend(chunk)
                        if len(raw_buf) >= frame_size:
                            # Keep newest complete frame if multiple arrived at once
                            n_full = len(raw_buf) // frame_size
                            start_off = (n_full - 1) * frame_size
                            newest = bytes(raw_buf[start_off : start_off + frame_size])
                            del raw_buf[: n_full * frame_size]
                            with frame_lock:
                                frame_holder["yuv"] = newest
                            got_wf_frames += 1
                except Exception as e:
                    sys.stderr.write(f"[screen-stream] wf-recorder capture err: {e}\n")
                    sys.stderr.flush()
                finally:
                    if w_wf >= 0:
                        try:
                            os.close(w_wf)
                        except Exception:
                            pass
                    try:
                        os.close(r_wf)
                    except Exception:
                        pass
                    if wf_proc is not None:
                        if wf_proc.poll() is None:
                            try:
                                wf_proc.terminate()
                                wf_proc.wait(timeout=0.5)
                            except Exception:
                                try:
                                    wf_proc.kill()
                                except Exception:
                                    pass
                        try:
                            err = wf_proc.stderr.read().decode("utf-8", errors="replace").strip() if wf_proc.stderr else ""
                            if got_wf_frames == 0 and err and not self._stop_session.is_set():
                                sys.stderr.write(f"[screen-stream] wf-recorder fallback ({w}x{h}): {err}\n")
                                sys.stderr.flush()
                        except Exception:
                            pass

                if self._stop_session.is_set() or not self.running:
                    break

                # Fallback loop using grim for 15s before retrying wf-recorder
                retry_at = time.monotonic() + 15.0
                while self.running and not self._stop_session.is_set() and time.monotonic() < retry_at:
                    t0 = time.monotonic()
                    yuv = capture_grim_yuv(w, h, cfg["grim_scale"])
                    if yuv:
                        with frame_lock:
                            frame_holder["yuv"] = yuv
                    dt = 0.16 - (time.monotonic() - t0)
                    if dt > 0.01:
                        self._stop_session.wait(dt)

        # 4) Constant-FPS feeder thread into ffmpeg.stdin (primes 2 frames immediately -> fMP4 out in ~150ms!)
        def feeder_worker():
            interval = 1.0 / float(fps)
            try:
                # Immediate 2-frame prime so ffmpeg flushes ftyp+moov+first keyframe right away
                with frame_lock:
                    y0 = frame_holder["yuv"]
                ff_proc.stdin.write(y0)
                ff_proc.stdin.write(y0)
                ff_proc.stdin.flush()

                next_t = time.monotonic() + interval
                while self.running and not self._stop_session.is_set():
                    if ff_proc.poll() is not None:
                        break
                    with frame_lock:
                        y = frame_holder["yuv"]
                    ff_proc.stdin.write(y)
                    ff_proc.stdin.flush()
                    now = time.monotonic()
                    sleep_s = next_t - now
                    if sleep_s > 0.002:
                        self._stop_session.wait(sleep_s)
                        next_t += interval
                    else:
                        next_t = now + interval
            except Exception:
                pass
            finally:
                try:
                    ff_proc.stdin.close()
                except Exception:
                    pass

        cap_t = threading.Thread(target=capture_worker, daemon=True)
        feed_t = threading.Thread(target=feeder_worker, daemon=True)
        cap_t.start()
        feed_t.start()

        # 5) Read MP4 boxes from ffmpeg.stdout and broadcast to all viewers
        out_fd = ff_proc.stdout.fileno()
        buf = bytearray()
        ftyp_box = b""
        pending_moof = b""

        try:
            while self.running and not self._stop_session.is_set():
                with self.lock:
                    if self.viewers <= 0 or self.preset_gen != gen:
                        break

                rlist, _, _ = select.select([out_fd], [], [], 0.5)
                if not rlist:
                    if ff_proc.poll() is not None:
                        break
                    continue

                chunk = os.read(out_fd, 65536)
                if not chunk:
                    break
                buf.extend(chunk)

                while len(buf) >= 8:
                    box_size, box_type = struct.unpack(">I4s", buf[:8])
                    if box_size < 8:
                        buf.clear()
                        break
                    if len(buf) < box_size:
                        break
                    box = bytes(buf[:box_size])
                    del buf[:box_size]

                    if box_type == b"ftyp":
                        ftyp_box = box
                    elif box_type == b"moov":
                        codec = extract_avcc_codec(box)
                        init_seg = ftyp_box + box
                        with self.lock:
                            self.codec = codec
                            self.init_seg = init_seg
                            self.lock.notify_all()
                    elif box_type == b"moof":
                        pending_moof = box
                    elif box_type == b"mdat" and pending_moof:
                        frag = pending_moof + box
                        pending_moof = b""
                        is_kf = is_avcc_keyframe(box)
                        with self.lock:
                            self.frag_seq += 1
                            entry = (self.frag_seq, is_kf, frag)
                            if is_kf:
                                self.frags = [entry]
                            else:
                                self.frags.append(entry)
                                if len(self.frags) > 90:
                                    self.frags = self.frags[-90:]
                            self.lock.notify_all()
        finally:
            self._kill_procs()
            try:
                err = ff_proc.stderr.read().decode("utf-8", errors="replace").strip() if ff_proc.stderr else ""
                if err:
                    sys.stderr.write(f"[screen-stream] ffmpeg err: {err}\n")
                    sys.stderr.flush()
            except Exception:
                pass
            cap_t.join(timeout=1.0)
            feed_t.join(timeout=1.0)

    def _capture_loop(self):
        while self.running:
            with self.lock:
                self.lock.wait_for(lambda: not self.running or self.viewers > 0, timeout=1.0)
                if not self.running:
                    break
                if self.viewers <= 0:
                    continue
                cfg = PRESETS.get(self.preset_key, PRESETS["smooth"])
                gen = self.preset_gen
            self._run_h264_session(cfg, gen)

    def stop(self):
        self.running = False
        self._kill_procs()
        self.set_input_locked(False, reason="remote stopped")
        with self.lock:
            self.lock.notify_all()


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def make_handler(hub, username, password, start_ts, stop_callback):
    expected_token = base64.b64encode(f"{username}:{password}".encode("utf-8")).decode("ascii")

    class ScreenHandler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            return

        def _is_basic_authed(self):
            hdr = self.headers.get("Authorization", "")
            if hdr.startswith("Basic "):
                got = hdr[6:].strip()
                if hmac.compare_digest(got, expected_token):
                    return True
            return False

        def _check_auth(self):
            if self._is_basic_authed():
                return True
            body = b"Authentication required"
            self.send_response(401)
            self.send_header("WWW-Authenticate", 'Basic realm="Metro Screen View"')
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(body)
            return False

        def _write_chunk(self, data):
            if not data:
                return
            self.wfile.write(f"{len(data):x}\r\n".encode("ascii") + data + b"\r\n")
            self.wfile.flush()

        def _handle_video_http(self):
            """HTTP/1.1 chunked fMP4 stream consumed by fetch().body.getReader() -> MediaSource."""
            try:
                self.connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            except Exception:
                pass
            hub.add_viewer()
            try:
                deadline = time.monotonic() + 8.0
                init_seg = b""
                codec = "avc1.42c01f"
                my_preset_gen = -1
                my_stream_gen = -1
                initial_batch = []
                with hub.lock:
                    while hub.running and time.monotonic() < deadline:
                        if hub.init_seg and hub.frags and hub.frags[0][1]:
                            init_seg = hub.init_seg
                            codec = hub.codec
                            my_preset_gen = hub.preset_gen
                            my_stream_gen = hub.stream_gen
                            initial_batch = list(hub.frags)
                            break
                        hub.lock.wait(timeout=0.15)

                if not init_seg or not initial_batch:
                    self.send_response(503)
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return

                self.send_response(200)
                self.send_header("Content-Type", "video/mp4")
                self.send_header("X-Codec", f'video/mp4; codecs="{codec}"')
                self.send_header("Transfer-Encoding", "chunked")
                self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
                self.send_header("Connection", "close")
                self.end_headers()

                self._write_chunk(init_seg)
                last_seq = -1
                for seq, _kf, frag in initial_batch:
                    self._write_chunk(frag)
                    last_seq = seq

                while hub.running:
                    batch = []
                    with hub.lock:
                        while hub.running:
                            if hub.preset_gen != my_preset_gen or hub.stream_gen != my_stream_gen:
                                try:
                                    self.wfile.write(b"0\r\n\r\n")
                                    self.wfile.flush()
                                except Exception:
                                    pass
                                return
                            if hub.frag_seq > last_seq and hub.frags:
                                if hub.frags[0][0] > last_seq + 1:
                                    batch = list(hub.frags)
                                else:
                                    batch = [e for e in hub.frags if e[0] > last_seq]
                                if batch:
                                    break
                            hub.lock.wait(timeout=0.4)
                    if not hub.running:
                        break
                    for seq, _kf, frag in batch:
                        self._write_chunk(frag)
                        last_seq = seq
            except Exception:
                return
            finally:
                hub.remove_viewer()
                self.close_connection = True

        def do_GET(self):
            if not self._check_auth():
                return

            parsed = urllib.parse.urlparse(self.path)
            path = parsed.path

            if path == "/video.mp4":
                self._handle_video_http()
                return

            if path == "/":
                rem_min = max(1, int((AUTO_OFF_SECONDS - (time.time() - start_ts)) / 60) + 1)
                cur = hub.get_preset_key()
                is_locked = hub.is_input_locked()
                lock_cls = " locked" if is_locked else ""
                lock_txt = "UNLOCK INPUT" if is_locked else "LOCK INPUT"
                btns = []
                for k, meta in PRESETS.items():
                    active_cls = " active" if k == cur else ""
                    btns.append(
                        f'<button type="button" class="mode{active_cls}" data-mode="{k}">{meta["label"]}</button>'
                    )
                btns_html = "".join(btns)

                html = f"""<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=4,user-scalable=yes">
<title>Metro Screen View</title>
<style>
  *{{box-sizing:border-box}}
  html,body{{margin:0;padding:0;background:#000;color:#fff;font-family:system-ui,-apple-system,sans-serif;height:100%;display:flex;flex-direction:column;overflow:hidden}}
  header{{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:8px;padding:8px 12px;background:#0d0d0d;border-bottom:1px solid #2a2a2a}}
  header.hidden{{display:none}}
  .meta{{font-size:12px;color:#9a9a9a;display:flex;align-items:center;gap:8px;flex-wrap:wrap}}
  .meta strong{{color:#fff;font-weight:600}}
  .stat{{font-family:ui-monospace,monospace;font-size:11px;color:#ccc}}
  .controls{{display:flex;align-items:center;gap:6px;flex-wrap:wrap}}
  button{{border:1px solid #333;background:#1a1a1a;color:#ddd;padding:6px 10px;font-size:11px;font-weight:600;border-radius:0;cursor:pointer;letter-spacing:.3px}}
  button.mode.active,button.pip.active{{background:#fff;color:#000;border-color:#fff}}
  button.lockbtn.locked{{background:#f0a30a;color:#000;border-color:#f0a30a}}
  button.stop{{background:#e51400;color:#fff;border-color:#e51400}}
  main{{flex:1;display:flex;align-items:center;justify-content:center;overflow:auto;background:#000;touch-action:pinch-zoom;position:relative}}
  video{{max-width:100%;max-height:100%;width:100%;height:100%;object-fit:contain;display:block;user-select:none;background:#000}}
  #pipHint{{position:fixed;bottom:18px;left:50%;transform:translateX(-50%);background:#111;color:#fff;border:1px solid #fff;padding:8px 14px;font-size:12px;z-index:9999;display:none;max-width:92vw;text-align:center}}
</style>
</head>
<body>
  <header id="hdr">
    <div class="meta">
      <strong>PIPAJALAN</strong>
      <span id="stat" class="stat">connecting...</span>
      <span>(~{rem_min}m)</span>
    </div>
    <div class="controls">
      {btns_html}
      <button type="button" id="lockBtn" class="lockbtn{lock_cls}">{lock_txt}</button>
      <button type="button" id="pipBtn" class="pip">PIP</button>
      <button type="button" id="fsBtn">FULL</button>
      <form method="POST" action="/stop" style="margin:0"><button type="submit" class="stop">STOP</button></form>
    </div>
  </header>
  <main id="stage">
    <video id="vid" autoplay muted playsinline></video>
  </main>
  <div id="pipHint"></div>
  <script>
    const hdr = document.getElementById('hdr');
    const stage = document.getElementById('stage');
    const pipBtn = document.getElementById('pipBtn');
    const lockBtn = document.getElementById('lockBtn');
    const fsBtn = document.getElementById('fsBtn');
    const statEl = document.getElementById('stat');
    const vid = document.getElementById('vid');
    const pipHint = document.getElementById('pipHint');
    let inputLocked = {json.dumps(is_locked)};

    lockBtn.addEventListener('click', async (e) => {{
      e.stopPropagation();
      const want = !inputLocked;
      try {{
        const res = await fetch('/input-lock?locked=' + (want ? '1' : '0'), {{ method: 'POST' }});
        if (res.ok) {{
          const data = await res.json();
          inputLocked = !!data.locked;
          lockBtn.classList.toggle('locked', inputLocked);
          lockBtn.textContent = inputLocked ? 'UNLOCK INPUT' : 'LOCK INPUT';
          showHint(
            inputLocked
              ? 'Keyboard, touchpad & touchscreen laptop DIKUNCI (auto-unlock saat STOP / HP putus 60d)'
              : 'Input fisik laptop AKTIF kembali',
            3600
          );
        }}
      }} catch (_) {{}}
    }});

    let hintTimer = null;
    function showHint(msg, ms = 4000) {{
      pipHint.textContent = msg;
      pipHint.style.display = 'block';
      clearTimeout(hintTimer);
      hintTimer = setTimeout(() => {{ pipHint.style.display = 'none'; }}, ms);
    }}

    stage.addEventListener('click', () => hdr.classList.toggle('hidden'));
    fsBtn.addEventListener('click', (e) => {{
      e.stopPropagation();
      if (!document.fullscreenElement) {{
        (vid.requestFullscreen || document.documentElement.requestFullscreen)?.call(vid.requestFullscreen ? vid : document.documentElement).catch(() => {{}});
      }} else {{
        document.exitFullscreen?.().catch(() => {{}});
      }}
    }});

    vid.addEventListener('enterpictureinpicture', () => pipBtn.classList.add('active'));
    vid.addEventListener('leavepictureinpicture', () => pipBtn.classList.remove('active'));
    document.addEventListener('fullscreenchange', () => {{
      if (document.fullscreenElement !== vid) {{
        vid.controls = false;
      }}
    }});

    pipBtn.addEventListener('click', (e) => {{
      e.stopPropagation();
      if (document.pictureInPictureElement) {{
        document.exitPictureInPicture().catch(() => {{}});
        return;
      }}
      if (document.pictureInPictureEnabled && typeof vid.requestPictureInPicture === 'function') {{
        vid.play().catch(() => {{}});
        vid.requestPictureInPicture().catch(() => {{
          vid.controls = true;
          vid.requestFullscreen?.().catch(() => showHint('Izin Picture-in-Picture belum aktif di browser HP', 4000));
        }});
      }} else if (vid.requestFullscreen) {{
        vid.controls = true;
        vid.requestFullscreen().catch(() => {{}});
        showHint('Tekan Home / pindah ke KDE Connect saat fullscreen untuk PiP', 4000);
      }} else {{
        showHint('Browser ini tidak mendukung PiP', 3500);
      }}
    }});

    document.querySelectorAll('button.mode').forEach((btn) => {{
      btn.addEventListener('click', async (e) => {{
        e.stopPropagation();
        const m = btn.dataset.mode;
        try {{
          const res = await fetch('/preset?mode=' + encodeURIComponent(m), {{ method: 'POST' }});
          if (res.ok) {{
            document.querySelectorAll('button.mode').forEach((b) => b.classList.toggle('active', b === btn));
          }}
        }} catch (_) {{}}
      }});
    }});

    let abortCtl = null;
    let ms = null;
    let sb = null;
    let queue = [];
    let bytesIn = 0;
    let chunksIn = 0;
    let streamActive = false;
    let lastStatTs = performance.now();
    let reconnectTimer = null;
    let lastTrimTs = performance.now();

    vid.addEventListener('error', () => {{
      const e = vid.error;
      statEl.textContent = 'vid.err code=' + (e ? e.code : '?');
    }});

    function keepLiveEdge() {{
      try {{
        if (vid.buffered.length > 0) {{
          const lastIdx = vid.buffered.length - 1;
          const bStart = vid.buffered.start(lastIdx);
          const bEnd = vid.buffered.end(lastIdx);
          const lag = bEnd - vid.currentTime;
          if (vid.currentTime < bStart || lag > 0.55) {{
            vid.currentTime = Math.max(bStart, bEnd - 0.06);
            vid.playbackRate = 1.0;
          }} else if (lag > 0.22) {{
            if (vid.playbackRate !== 1.08) vid.playbackRate = 1.08;
          }} else {{
            if (vid.playbackRate !== 1.0) vid.playbackRate = 1.0;
          }}
        }}
        if (vid.paused && vid.readyState >= 2) {{
          vid.play().catch(() => {{}});
        }}
      }} catch (_) {{}}
    }}

    function flushQueue() {{
      if (!sb || sb.updating || !ms || ms.readyState !== 'open') return;
      const now = performance.now();
      if (now - lastTrimTs > 4000 && vid.buffered.length > 0) {{
        const start = vid.buffered.start(0);
        const safeEnd = vid.currentTime - 2.5;
        if (safeEnd > start + 1.0) {{
          lastTrimTs = now;
          try {{
            sb.remove(start, safeEnd);
            return;
          }} catch (_) {{}}
        }}
      }}
      if (queue.length === 0) {{
        keepLiveEdge();
        return;
      }}
      let chunk;
      if (queue.length === 1) {{
        chunk = queue.shift();
      }} else {{
        let total = 0;
        for (const q of queue) total += q.byteLength;
        chunk = new Uint8Array(total);
        let off = 0;
        for (const q of queue) {{
          chunk.set(q, off);
          off += q.byteLength;
        }}
        queue.length = 0;
      }}
      try {{
        sb.appendBuffer(chunk);
      }} catch (err) {{
        statEl.textContent = 'reconnecting...';
        cleanupStream();
        scheduleReconnect(400);
      }}
    }}

    setInterval(() => {{
      const now = performance.now();
      const dt = (now - lastStatTs) / 1000;
      if (streamActive && dt > 0.3) {{
        const kbps = Math.round((bytesIn * 8) / 1000 / dt);
        statEl.textContent = 'H.264 LIVE • ' + kbps + 'kbps';
        bytesIn = 0;
        chunksIn = 0;
        lastStatTs = now;
      }}
      keepLiveEdge();
    }}, 1000);

    function cleanupStream() {{
      streamActive = false;
      queue.length = 0;
      if (abortCtl) {{
        try {{ abortCtl.abort(); }} catch (_) {{}}
        abortCtl = null;
      }}
      sb = null;
      if (ms) {{
        try {{ if (ms.readyState === 'open') ms.endOfStream(); }} catch (_) {{}}
        ms = null;
      }}
    }}

    function scheduleReconnect(delayMs) {{
      clearTimeout(reconnectTimer);
      reconnectTimer = setTimeout(startMseStream, delayMs);
    }}

    function startDirectVideoFallback() {{
      cleanupStream();
      vid.src = '/video.mp4?t=' + Date.now();
      vid.play().catch(() => {{}});
      statEl.textContent = 'H.264 HTTP';
    }}

    function startMseStream() {{
      cleanupStream();
      if (!('MediaSource' in window)) {{
        startDirectVideoFallback();
        return;
      }}

      statEl.textContent = 'connecting...';
      ms = new MediaSource();
      const objUrl = URL.createObjectURL(ms);
      vid.src = objUrl;

      ms.addEventListener('sourceopen', async () => {{
        URL.revokeObjectURL(objUrl);
        abortCtl = new AbortController();
        const myAbort = abortCtl;
        try {{
          const res = await fetch('/video.mp4?t=' + Date.now(), {{
            cache: 'no-store',
            signal: myAbort.signal,
          }});
          if (!res.ok || !res.body) {{
            throw new Error('HTTP ' + res.status);
          }}
          const mime = res.headers.get('X-Codec') || 'video/mp4; codecs="avc1.42c01f"';
          if (!MediaSource.isTypeSupported(mime)) {{
            startDirectVideoFallback();
            return;
          }}
          sb = ms.addSourceBuffer(mime);
          try {{ sb.mode = 'segments'; }} catch (_) {{}}
          sb.addEventListener('updateend', () => {{
            keepLiveEdge();
            flushQueue();
          }});
          if ('mediaSession' in navigator) {{
            try {{
              navigator.mediaSession.metadata = new MediaMetadata({{ title: 'Metro Screen View', artist: 'PIPAJALAN' }});
              navigator.mediaSession.setActionHandler('enterpictureinpicture', () => {{
                vid.requestPictureInPicture?.().catch(() => {{}});
              }});
            }} catch (_) {{}}
          }}

          streamActive = true;
          lastStatTs = performance.now();
          statEl.textContent = 'H.264 LIVE';

          const reader = res.body.getReader();
          while (true) {{
            const {{ done, value }} = await reader.read();
            if (done) break;
            if (value && value.byteLength > 0) {{
              bytesIn += value.byteLength;
              chunksIn++;
              queue.push(value);
              if (queue.length > 120) {{
                cleanupStream();
                scheduleReconnect(200);
                return;
              }}
              flushQueue();
            }}
          }}
          if (!myAbort.signal.aborted) {{
            statEl.textContent = 'reconnecting...';
            scheduleReconnect(300);
          }}
        }} catch (err) {{
          if (myAbort.signal.aborted) return;
          statEl.textContent = 'reconnecting...';
          scheduleReconnect(1000);
        }}
      }}, {{ once: true }});
    }}

    startMseStream();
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

            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()

        def do_POST(self):
            if not self._check_auth():
                return

            parsed = urllib.parse.urlparse(self.path)
            if parsed.path == "/input-lock":
                qs = urllib.parse.parse_qs(parsed.query)
                want = (qs.get("locked") or ["0"])[0].strip().lower() in ("1", "true", "yes", "on")
                locked_state, devices = hub.set_input_locked(want)
                body = json.dumps({"ok": True, "locked": locked_state, "devices": devices}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return

            if parsed.path == "/preset":
                qs = urllib.parse.parse_qs(parsed.query)
                mode = (qs.get("mode") or [""])[0].strip().lower()
                if mode in PRESETS:
                    hub.set_preset(mode)
                    body = json.dumps({"ok": True, "mode": mode}).encode("utf-8")
                    self.send_response(200)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(body)))
                    self.end_headers()
                    self.wfile.write(body)
                    return
                self.send_response(400)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return

            if parsed.path == "/stop":
                body = b"<!doctype html><html><body style='background:#000;color:#fff;font-family:sans-serif;padding:24px'><h2>Screen view stopped</h2></body></html>"
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(body)
                self.close_connection = True
                threading.Thread(target=stop_callback, daemon=True).start()
                return

            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()

    return ScreenHandler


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
    hub = ScreenHub()
    hub.start()
    start_ts = time.time()
    server_holder = {"srv": None}
    shutting_down = threading.Event()

    def shutdown_all(*_args):
        if shutting_down.is_set():
            return
        shutting_down.set()
        hub.stop()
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

    handler = make_handler(hub, username, password, start_ts, shutdown_all)
    srv = ThreadingHTTPServer((ts_ip, PORT), handler)
    server_holder["srv"] = srv
    try:
        srv.serve_forever()
    finally:
        auto_off.cancel()
        hub.stop()
        srv.server_close()
        try:
            subprocess.Popen([REMOTE_CTL, "sync"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except Exception:
            pass


if __name__ == "__main__":
    main()
