#!/usr/bin/env python3
"""
Metro Instant Local File Share Server (Zero external dependencies, 0 MB when closed).
- Binds a free port in 1755..1764 (already open in UFW for local LAN / Hotspot).
- Protected by a per-session random cryptographic token (only embedded in QR URL).
- Serves a dark Metro mobile page for Phone <-> Laptop download & upload.
- Uploads stream directly into ~/Downloads/PhoneDrop with sanitized unique names.
- Communicates with FileShareModal.qml via NDJSON on stdout and line commands on stdin.
"""
import base64
import html
import http.server
import json
import os
import re
import secrets
import signal
import socket
import socketserver
import subprocess
import sys
import threading
import urllib.parse

HOME = os.path.expanduser("~")
UPLOAD_DIR = os.path.join(HOME, "Downloads", "PhoneDrop")
PORT_RANGE = range(1755, 1765)

STATE_LOCK = threading.Lock()
SHARED_FILES = {}  # id -> {id, name, path, size}
RECEIVED_FILES = []  # [{name, size, path}]
TOKEN = secrets.token_urlsafe(12)
SERVER_PORT = 0
CURRENT_IP = ""
INTERFACES = []
SHUTDOWN_EVENT = threading.Event()


def emit(obj):
    try:
        sys.stdout.write(json.dumps(obj) + "\n")
        sys.stdout.flush()
    except Exception:
        pass


def detect_interfaces():
    out = []
    try:
        r = subprocess.run(["ip", "-4", "-o", "addr", "show", "up"], capture_output=True, text=True, timeout=3)
        for line in (r.stdout or "").splitlines():
            parts = line.split()
            if len(parts) < 4:
                continue
            iface = parts[1]
            ip = parts[3].split("/")[0]
            if iface == "lo" or ip.startswith("127.") or iface.startswith("tailscale"):
                continue
            if iface == "ap0":
                out.append({"priority": 0, "iface": iface, "label": "Hotspot", "ip": ip})
            elif iface.startswith("wl"):
                out.append({"priority": 1, "iface": iface, "label": "Wi-Fi", "ip": ip})
            elif iface.startswith(("en", "eth")):
                out.append({"priority": 2, "iface": iface, "label": "Ethernet", "ip": ip})
            else:
                out.append({"priority": 3, "iface": iface, "label": iface, "ip": ip})
    except Exception:
        pass
    out.sort(key=lambda x: x["priority"])
    return [{"iface": x["iface"], "label": x["label"], "ip": x["ip"]} for x in out]


def make_qr_data_uri(url):
    try:
        r = subprocess.run(
            ["qrencode", "-t", "PNG", "-s", "8", "-m", "4", "-l", "M", "-o", "-"],
            input=url.encode("utf-8"),
            capture_output=True,
            timeout=4,
        )
        if r.returncode == 0 and r.stdout:
            return "data:image/png;base64," + base64.b64encode(r.stdout).decode("ascii")
    except Exception:
        pass
    return ""


def sanitize_filename(raw_name):
    base = os.path.basename((raw_name or "").replace("\\", "/")).strip()
    base = re.sub(r"[\x00-\x1f/\\<>:\"|?*]+", "_", base).strip(". ")
    if not base:
        base = "phone_upload"
    return base[:180]


def unique_dest_path(filename):
    os.makedirs(UPLOAD_DIR, exist_ok=True)
    clean = sanitize_filename(filename)
    stem, ext = os.path.splitext(clean)
    candidate = os.path.join(UPLOAD_DIR, clean)
    n = 1
    while os.path.exists(candidate):
        candidate = os.path.join(UPLOAD_DIR, f"{stem}_{n}{ext}")
        n += 1
    return candidate


def fmt_size(b):
    n = float(b or 0)
    if n < 1024:
        return f"{int(n)} B"
    if n < 1024 * 1024:
        return f"{n / 1024:.1f} KB"
    if n < 1024 * 1024 * 1024:
        return f"{n / (1024 * 1024):.1f} MB"
    return f"{n / (1024 * 1024 * 1024):.2f} GB"


def add_shared_path(raw_path):
    p = raw_path.strip()
    if p.startswith("file://"):
        p = urllib.parse.unquote(p[7:])
    if not p or not os.path.isfile(p):
        return False
    rp = os.path.realpath(p)
    try:
        sz = os.path.getsize(rp)
    except OSError:
        return False
    with STATE_LOCK:
        for existing in SHARED_FILES.values():
            if existing["path"] == rp:
                return False
        fid = secrets.token_hex(6)
        SHARED_FILES[fid] = {
            "id": fid,
            "name": os.path.basename(rp),
            "path": rp,
            "size": sz,
        }
    emit_files()
    return True


def remove_shared_id(fid):
    with STATE_LOCK:
        if fid in SHARED_FILES:
            del SHARED_FILES[fid]
    emit_files()


def emit_files():
    with STATE_LOCK:
        lst = [{"id": v["id"], "name": v["name"], "size": v["size"]} for v in SHARED_FILES.values()]
    emit({"event": "files", "files": lst})


def open_file_picker():
    def _worker():
        picked = []
        try:
            r = subprocess.run(
                ["kdialog", "--title", "Select files to share with phone", "--getopenfilename", "--multiple", "--separate-output", HOME],
                capture_output=True,
                text=True,
                timeout=300,
            )
            if r.returncode == 0 and r.stdout:
                picked = [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]
        except FileNotFoundError:
            try:
                r = subprocess.run(
                    ["zenity", "--file-selection", "--multiple", "--separator=\n", "--title=Select files to share with phone"],
                    capture_output=True,
                    text=True,
                    timeout=300,
                )
                if r.returncode == 0 and r.stdout:
                    picked = [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]
            except Exception:
                pass
        except Exception:
            pass
        for p in picked:
            add_shared_path(p)

    threading.Thread(target=_worker, daemon=True).start()


def render_mobile_html():
    with STATE_LOCK:
        files = list(SHARED_FILES.values())
    file_rows = []
    if files:
        for f in files:
            nm = html.escape(f["name"])
            sz = html.escape(fmt_size(f["size"]))
            dl_url = f"/{TOKEN}/dl/{f['id']}"
            file_rows.append(
                f'<a class="row" href="{dl_url}" download>'
                f'<div class="meta"><div class="name">{nm}</div><div class="sub">{sz}</div></div>'
                f'<div class="btn">GET</div></a>'
            )
    else:
        file_rows.append('<div class="empty">No files added on laptop yet.<br>Add files on laptop or upload from phone below.</div>')

    files_html = "\n".join(file_rows)
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Metro File Drop</title>
<style>
*{{box-sizing:border-box;border-radius:0!important}}
body{{margin:0;background:#000;color:#fff;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;padding:22px 18px;max-width:520px;margin-inline:auto}}
h1{{margin:0 0 4px;font-weight:300;font-size:32px;letter-spacing:-.5px}}
.subhead{{color:#999;font-size:13px;margin:0 0 22px}}
.sec{{font-size:11px;letter-spacing:1.2px;color:#888;font-weight:600;margin:22px 0 10px}}
.row{{display:flex;align-items:center;gap:12px;background:#141414;padding:14px;margin-bottom:8px;text-decoration:none;color:#fff}}
.row:active{{background:#00aba9}}
.meta{{flex:1;min-width:0}}
.name{{font-size:15px;font-weight:500;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}}
.sub{{font-size:12px;color:#999;margin-top:2px}}
.btn{{background:#00aba9;color:#fff;font-size:11px;font-weight:700;letter-spacing:.8px;padding:8px 14px}}
.empty{{background:#111;color:#888;padding:18px;font-size:13px;line-height:1.5}}
.upbox{{background:#141414;padding:16px}}
input[type=file]{{display:none}}
.pick{{display:block;width:100%;background:#00aba9;color:#fff;border:0;padding:14px;font-size:14px;font-weight:600;text-align:center;cursor:pointer}}
.status{{margin-top:12px;font-size:13px;color:#00aba9;min-height:18px}}
.barwrap{{height:4px;background:#262626;margin-top:10px;display:none}}
.bar{{height:4px;background:#00aba9;width:0%}}
</style>
</head>
<body>
<h1>file drop</h1>
<div class="subhead">Direct LAN transfer with laptop</div>

<div class="sec">FROM LAPTOP</div>
<div id="flist">{files_html}</div>

<div class="sec">SEND TO LAPTOP</div>
<div class="upbox">
  <label class="pick" for="finput">CHOOSE FILES FROM PHONE</label>
  <input id="finput" type="file" multiple>
  <div class="barwrap" id="bw"><div class="bar" id="bar"></div></div>
  <div class="status" id="st">Saved directly to ~/Downloads/PhoneDrop</div>
</div>

<script>
const finput = document.getElementById('finput');
const st = document.getElementById('st');
const bw = document.getElementById('bw');
const bar = document.getElementById('bar');
finput.addEventListener('change', async () => {{
  const files = Array.from(finput.files || []);
  if (!files.length) return;
  bw.style.display = 'block';
  let ok = 0;
  for (let i = 0; i < files.length; i++) {{
    const f = files[i];
    st.textContent = `Uploading ${{i+1}}/${{files.length}}: ${{f.name}}...`;
    bar.style.width = '0%';
    await new Promise((resolve) => {{
      const xhr = new XMLHttpRequest();
      xhr.open('POST', '/{TOKEN}/upload?name=' + encodeURIComponent(f.name));
      xhr.upload.onprogress = (e) => {{
        if (e.lengthComputable) bar.style.width = Math.round(e.loaded * 100 / e.total) + '%';
      }};
      xhr.onload = () => {{ if (xhr.status === 200) ok++; resolve(); }};
      xhr.onerror = () => resolve();
      xhr.send(f);
    }});
  }}
  bar.style.width = '100%';
  st.textContent = `Sent ${{ok}}/${{files.length}} file(s) to laptop!`;
  finput.value = '';
}});
</script>
</body>
</html>"""


class ShareHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, format, *args):
        return

    def _reject(self):
        body = b"Forbidden"
        self.send_response(403)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        prefix = f"/{TOKEN}"
        if not (parsed.path == prefix or parsed.path.startswith(prefix + "/")):
            self._reject()
            return
        sub = parsed.path[len(prefix):]
        if sub in ("", "/"):
            body = render_mobile_html().encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return

        if sub.startswith("/dl/"):
            fid = sub[4:].strip("/")
            with STATE_LOCK:
                item = SHARED_FILES.get(fid)
            if not item or not os.path.isfile(item["path"]):
                self.send_response(404)
                self.send_header("Content-Length", "9")
                self.end_headers()
                self.wfile.write(b"Not found")
                return
            try:
                sz = os.path.getsize(item["path"])
                fname = item["name"]
                quoted = urllib.parse.quote(fname)
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Disposition", f"attachment; filename*=UTF-8''{quoted}")
                self.send_header("Content-Length", str(sz))
                self.end_headers()
                with open(item["path"], "rb") as f:
                    while True:
                        chunk = f.read(65536)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                emit({"event": "downloaded", "name": fname})
            except (BrokenPipeError, ConnectionResetError):
                pass
            return

        self.send_response(404)
        self.send_header("Content-Length", "9")
        self.end_headers()
        self.wfile.write(b"Not found")

    def do_POST(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path != f"/{TOKEN}/upload":
            self._reject()
            return
        qs = urllib.parse.parse_qs(parsed.query)
        raw_name = (qs.get("name") or ["upload.bin"])[0]
        length = int(self.headers.get("Content-Length") or "0")
        if length <= 0 or length > 4 * 1024 * 1024 * 1024:
            self.send_response(400)
            self.send_header("Content-Length", "11")
            self.end_headers()
            self.wfile.write(b"Bad request")
            return

        dest = unique_dest_path(raw_name)
        tmp = dest + ".part"
        written = 0
        try:
            with open(tmp, "wb") as out:
                rem = length
                while rem > 0:
                    chunk = self.rfile.read(min(65536, rem))
                    if not chunk:
                        break
                    out.write(chunk)
                    written += len(chunk)
                    rem -= len(chunk)
            if written == length:
                os.replace(tmp, dest)
                rec = {"name": os.path.basename(dest), "size": written, "path": dest}
                with STATE_LOCK:
                    RECEIVED_FILES.insert(0, rec)
                emit({"event": "uploaded", **rec})
                resp = b'{"ok":true}'
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(resp)))
                self.end_headers()
                self.wfile.write(resp)
            else:
                try:
                    os.remove(tmp)
                except OSError:
                    pass
                self.send_response(499)
                self.send_header("Content-Length", "10")
                self.end_headers()
                self.wfile.write(b"Incomplete")
        except Exception:
            try:
                os.remove(tmp)
            except OSError:
                pass
            self.send_response(500)
            self.send_header("Content-Length", "5")
            self.end_headers()
            self.wfile.write(b"Error")


class ThreadedHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    allow_reuse_address = True
    daemon_threads = True


def start_server():
    for port in PORT_RANGE:
        try:
            srv = ThreadedHTTPServer(("0.0.0.0", port), ShareHandler)
            return srv, port
        except OSError:
            continue
    return None, 0


def emit_ready(ip):
    global CURRENT_IP
    CURRENT_IP = ip
    url = f"http://{ip}:{SERVER_PORT}/{TOKEN}/" if ip else ""
    qr = make_qr_data_uri(url) if url else ""
    emit({
        "event": "ready",
        "ip": ip,
        "port": SERVER_PORT,
        "url": url,
        "qrData": qr,
        "interfaces": INTERFACES,
        "uploadDir": UPLOAD_DIR,
    })


def stdin_loop(srv):
    for raw in sys.stdin:
        line = raw.strip()
        if not line:
            continue
        if line == "quit":
            break
        elif line == "pick":
            open_file_picker()
        elif line.startswith("add "):
            add_shared_path(line[4:])
        elif line.startswith("remove "):
            remove_shared_id(line[7:].strip())
        elif line.startswith("switch_ip "):
            target_ip = line[10:].strip()
            emit_ready(target_ip)
        elif line == "refresh_ifaces":
            global INTERFACES
            INTERFACES = detect_interfaces()
            ip = CURRENT_IP if any(x["ip"] == CURRENT_IP for x in INTERFACES) else (INTERFACES[0]["ip"] if INTERFACES else "")
            emit_ready(ip)
    SHUTDOWN_EVENT.set()
    threading.Thread(target=srv.shutdown, daemon=True).start()


def main():
    global SERVER_PORT, INTERFACES
    INTERFACES = detect_interfaces()
    srv, port = start_server()
    if not srv:
        emit({"event": "error", "message": "No free port in 1755-1764"})
        sys.exit(1)
    SERVER_PORT = port

    def _sig(*_a):
        SHUTDOWN_EVENT.set()
        threading.Thread(target=srv.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, _sig)
    signal.signal(signal.SIGINT, _sig)

    first_ip = INTERFACES[0]["ip"] if INTERFACES else ""
    emit_ready(first_ip)

    threading.Thread(target=stdin_loop, args=(srv,), daemon=True).start()
    try:
        srv.serve_forever(poll_interval=0.25)
    finally:
        srv.server_close()


if __name__ == "__main__":
    main()
