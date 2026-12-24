#!/usr/bin/env python3
"""
Private MJPEG webcam streamer bound exclusively to the Tailscale interface.
- Bind IP: tailscale0 IPv4 only (refuses to run if Tailscale is down).
- Auth: HTTP Basic Auth using credentials in ~/.config/quickshell/metro/cam-auth.json (0600).
- Video: 1280x720 @ 15fps via ffmpeg /dev/video0.
- Auto-off: shuts down automatically after 30 minutes (1800s) and releases /dev/video0.
"""
import base64
import hmac
import http.server
import json
import os
import secrets
import signal
import socketserver
import subprocess
import sys
import threading
import time

PORT = 8765
AUTO_OFF_SECONDS = 1800
AUTH_FILE = os.path.expanduser("~/.config/quickshell/metro/cam-auth.json")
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


class ThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def make_handler(hub, username, password, start_ts, stop_callback):
    expected_token = base64.b64encode(f"{username}:{password}".encode("utf-8")).decode("ascii")

    class CamHandler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            return

        def _check_auth(self):
            hdr = self.headers.get("Authorization", "")
            if hdr.startswith("Basic "):
                got = hdr[6:].strip()
                if hmac.compare_digest(got, expected_token):
                    return True
            self.send_response(401)
            self.send_header("WWW-Authenticate", 'Basic realm="Metro Camera"')
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.end_headers()
            self.wfile.write(b"Authentication required")
            return False

        def do_GET(self):
            if not self._check_auth():
                return
            if self.path == "/" or self.path.startswith("/?"):
                rem_min = max(1, int((AUTO_OFF_SECONDS - (time.time() - start_ts)) / 60) + 1)
                html = f"""<!doctype html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Metro Camera</title>
<style>
  html,body{{margin:0;padding:0;background:#000;color:#fff;font-family:sans-serif;height:100%;display:flex;flex-direction:column}}
  header{{display:flex;align-items:center;justify-content:space-between;padding:10px 14px;background:#121212;border-bottom:1px solid #2a2a2a}}
  .meta{{font-size:13px;color:#9a9a9a}}
  .meta strong{{color:#fff;font-weight:600}}
  button{{background:#e51400;color:#fff;border:0;padding:8px 14px;font-size:13px;font-weight:600;cursor:pointer}}
  main{{flex:1;display:flex;align-items:center;justify-content:center;overflow:hidden;background:#000}}
  img{{max-width:100%;max-height:100%;object-fit:contain}}
</style>
</head>
<body>
  <header>
    <div class="meta"><strong>PIPAJALAN</strong> 720p 15fps (auto-off ~{rem_min}m)</div>
    <form method="POST" action="/stop"><button type="submit">Stop Camera</button></form>
  </header>
  <main><img src="/stream" alt="Live Camera"></main>
</body>
</html>""".encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(html)))
                self.end_headers()
                self.wfile.write(html)
                return

            if self.path == "/stream":
                self.send_response(200)
                self.send_header("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0")
                self.send_header("Pragma", "no-cache")
                self.send_header("Content-Type", "multipart/x-mixed-replace; boundary=frame")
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
                return

            self.send_response(404)
            self.end_headers()

        def do_POST(self):
            if not self._check_auth():
                return
            if self.path == "/stop":
                body = b"<!doctype html><html><body style='background:#000;color:#fff;font-family:sans-serif;padding:24px'><h2>Camera stopped</h2></body></html>"
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                threading.Thread(target=stop_callback, daemon=True).start()
                return
            self.send_response(404)
            self.end_headers()

    return CamHandler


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
    hub = FrameHub()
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
