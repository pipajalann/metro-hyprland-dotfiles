#!/usr/bin/env python3
"""
Local listening TCP port inspector for Quickshell Metro taskbar.
Actions:
  list         -> JSON { devCount, totalCount, ports: [...] }
  count        -> JSON { devCount, totalCount }
  kill <pid>   -> Safely terminates a user-owned process listening on a port
  open <port>  -> Opens http://localhost:<port> in default browser
"""
import json
import os
import re
import signal
import subprocess
import sys
import time

SYSTEM_PROCS = {
    "systemd-resolve",
    "systemd-resolved",
    "avahi-daemon",
    "kdeconnectd",
    "tailscaled",
    "agy",
    "cupsd",
    "sshd",
    "dbus-daemon",
    "systemd",
    "rpcbind",
    "dnsmasq",
    "NetworkManager",
    "wpa_supplicant",
    "bluetoothd",
}

NON_HTTP_PORTS = {
    22, 53, 111, 631, 1716, 3306, 33060, 5353, 5355,
    5432, 6379, 11211, 27017,
}

KNOWN_SERVICES = {
    "mysqld": "MySQL",
    "mariadbd": "MariaDB",
    "postgres": "PostgreSQL",
    "redis-server": "Redis",
    "valkey-server": "Valkey",
    "mongod": "MongoDB",
    "nginx": "Nginx",
    "httpd": "Apache",
    "apache2": "Apache",
    "caddy": "Caddy",
    "php": "PHP Server",
    "php-fpm": "PHP-FPM",
    "docker-proxy": "Docker",
    "rootlessport": "Podman",
    "frankenphp": "FrankenPHP",
}

DEV_RUNTIMES = {
    "node", "bun", "deno", "npm", "pnpm", "yarn", "vite", "next-server",
    "php", "python", "python3", "uvicorn", "gunicorn", "flask", "django",
    "ruby", "rails", "puma", "go", "air", "cargo", "java", "dotnet",
    "hugo", "jekyll", "esbuild", "webpack", "nuxt", "astro", "svelte",
}


def read_proc_info(pid):
    cmdline = ""
    cwd = ""
    can_kill = False
    if pid <= 1:
        return cmdline, cwd, can_kill
    proc_dir = f"/proc/{pid}"
    try:
        st = os.stat(proc_dir)
        can_kill = (st.st_uid == os.getuid())
    except Exception:
        return cmdline, cwd, False
    try:
        with open(f"{proc_dir}/cmdline", "rb") as f:
            raw = f.read().replace(b"\x00", b" ").decode("utf-8", errors="ignore").strip()
            cmdline = re.sub(r"\s+", " ", raw)
    except Exception:
        pass
    try:
        cwd = os.readlink(f"{proc_dir}/cwd")
    except Exception:
        pass
    return cmdline, cwd, can_kill


def parse_addr_port(raw_local):
    # Examples: 127.0.0.1:3000, [::1]:5173, *:8080, 0.0.0.0:80, 127.0.0.53%lo:53
    idx = raw_local.rfind(":")
    if idx < 0:
        return "", 0
    addr = raw_local[:idx]
    port_s = raw_local[idx + 1:]
    try:
        port = int(port_s)
    except ValueError:
        return "", 0
    addr_clean = addr.split("%")[0].strip("[]")
    return addr_clean, port


def classify_scope(addr):
    if addr in ("127.0.0.1", "::1") or addr.startswith("127."):
        return "localhost"
    if addr.startswith("100.") or addr.startswith("fd7a:115c:a1e0:"):
        return "tailscale"
    if addr in ("0.0.0.0", "::", "*"):
        return "all interfaces"
    return "LAN"


def derive_label(proc, cmdline, cwd, port):
    low_cmd = cmdline.lower()
    low_proc = proc.lower()

    if "cam-stream" in low_cmd:
        return "Metro Camera", "metro-core" if "metro-core" in low_cmd else "cam-stream.py"
    if "screen-stream" in low_cmd:
        return "Metro Screen View", "metro-core" if "metro-core" in low_cmd else "screen-stream.py"
    if low_proc in KNOWN_SERVICES:
        sub = os.path.basename(cwd) if cwd and cwd not in ("/", os.path.expanduser("~")) else proc
        return KNOWN_SERVICES[low_proc], sub

    framework = ""
    for kw, nice in (
        ("vite", "Vite"),
        ("next", "Next.js"),
        ("nuxt", "Nuxt"),
        ("astro", "Astro"),
        ("artisan serve", "Laravel"),
        ("manage.py runserver", "Django"),
        ("uvicorn", "Uvicorn"),
        ("gunicorn", "Gunicorn"),
        ("flask", "Flask"),
        ("http.server", "Python HTTP"),
        ("php -s", "PHP Server"),
        ("live-server", "Live Server"),
        ("storybook", "Storybook"),
        ("webpack", "Webpack"),
    ):
        if kw in low_cmd:
            framework = nice
            break

    home = os.path.expanduser("~")
    folder = ""
    if cwd and cwd not in ("/", home, "/tmp", "/var", "/usr"):
        folder = os.path.basename(cwd.rstrip("/"))

    if folder and framework:
        return folder, f"{framework} ({proc})"
    if folder:
        return folder, proc or f"port {port}"
    if framework:
        return framework, proc
    if proc:
        return proc, f"port {port}"
    if port == 53:
        return "DNS Resolver", "systemd-resolved"
    if port == 5355:
        return "LLMNR", "systemd-resolved"
    return f"Port {port}", "system"


def is_dev_port(proc, cmdline, port, scope, can_kill):
    low_proc = proc.lower()
    if low_proc in SYSTEM_PROCS:
        return False
    if "cam-stream" in cmdline.lower() or "screen-stream" in cmdline.lower():
        return True
    if port in (53, 5353, 5355, 1716, 46381) and not can_kill:
        return False
    if scope == "tailscale" and not can_kill and port not in (8765, 8766):
        return False
    if not proc and not can_kill and port >= 32768:
        return False
    if low_proc in DEV_RUNTIMES or low_proc in KNOWN_SERVICES:
        return True
    if can_kill:
        return True
    if port in (80, 443, 3000, 3001, 3306, 4000, 4200, 4321, 5000, 5173, 5432, 6379, 8000, 8080, 8081, 8443, 8888, 9000, 27017):
        return True
    return False


def collect_ports():
    try:
        r = subprocess.run(
            ["ss", "-tlpnH"],
            capture_output=True,
            text=True,
            timeout=3,
        )
        out = r.stdout
    except Exception:
        return []

    by_key = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) < 4:
            continue
        local_raw = parts[3]
        addr, port = parse_addr_port(local_raw)
        if port <= 0:
            continue

        rest = " ".join(parts[5:]) if len(parts) > 5 else ""
        m_proc = re.search(r'\("([^"]+)",pid=(\d+)', rest)
        proc = m_proc.group(1) if m_proc else ""
        pid = int(m_proc.group(2)) if m_proc else 0

        # Deduplicate IPv4 + IPv6 listeners on same (port, pid)
        key = (port, pid if pid > 0 else proc)
        scope = classify_scope(addr)
        if key in by_key:
            # Prefer localhost/all-interfaces over IPv6 duplicate
            if by_key[key]["scope"] == "tailscale" and scope != "tailscale":
                by_key[key]["scope"] = scope
            continue

        cmdline, cwd, can_kill = read_proc_info(pid)
        if proc.lower() in SYSTEM_PROCS:
            can_kill = False

        dev = is_dev_port(proc, cmdline, port, scope, can_kill)
        label, subtitle = derive_label(proc, cmdline, cwd, port)

        is_https = port in (443, 8443)
        is_http = (
            (port not in NON_HTTP_PORTS)
            and (proc.lower() not in ("mysqld", "mariadbd", "postgres", "redis-server", "valkey-server", "mongod", "sshd", "kdeconnectd", "agy"))
            and not (scope == "tailscale" and not can_kill and port not in (8765, 8766))
        )
        if scope == "tailscale" and not proc:
            label = "Tailscale"
            subtitle = "peer-api"
        scheme = "https" if is_https else "http"
        host = addr if (scope == "tailscale" and addr and ":" not in addr) else "localhost"
        url = f"{scheme}://{host}:{port}"

        home = os.path.expanduser("~")
        short_cwd = cwd.replace(home, "~", 1) if cwd.startswith(home) else cwd

        by_key[key] = {
            "port": port,
            "pid": pid,
            "proc": proc or "system",
            "label": label,
            "subtitle": subtitle,
            "scope": scope,
            "cwd": short_cwd,
            "url": url,
            "isHttp": is_http,
            "isDev": dev,
            "canKill": can_kill,
        }

    items = list(by_key.values())
    items.sort(key=lambda x: (0 if x["isDev"] else 1, x["port"], x["pid"]))
    return items


def kill_pid(pid):
    if pid <= 1:
        return {"ok": False, "error": "Invalid PID"}
    proc_dir = f"/proc/{pid}"
    try:
        st = os.stat(proc_dir)
    except FileNotFoundError:
        return {"ok": True, "msg": "Already stopped"}
    except Exception as e:
        return {"ok": False, "error": str(e)}

    if st.st_uid != os.getuid():
        return {"ok": False, "error": "System process (not owned by user)"}

    try:
        with open(f"{proc_dir}/comm", "r", encoding="utf-8") as f:
            comm = f.read().strip().lower()
        if comm in SYSTEM_PROCS or comm in ("quickshell", "hyprland"):
            return {"ok": False, "error": f"Protected process: {comm}"}
    except Exception:
        pass

    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        return {"ok": True, "msg": "Stopped"}
    except Exception as e:
        return {"ok": False, "error": str(e)}

    for _ in range(10):
        time.sleep(0.08)
        if not os.path.exists(proc_dir):
            return {"ok": True, "msg": f"Stopped PID {pid}"}

    try:
        os.kill(pid, signal.SIGKILL)
        time.sleep(0.08)
    except ProcessLookupError:
        pass
    except Exception as e:
        return {"ok": False, "error": str(e)}

    return {"ok": True, "msg": f"Force-stopped PID {pid}"}


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "list"

    if action == "list":
        ports = collect_ports()
        dev_count = sum(1 for p in ports if p["isDev"])
        print(json.dumps({
            "devCount": dev_count,
            "totalCount": len(ports),
            "ports": ports,
        }))
        return

    if action == "count":
        ports = collect_ports()
        dev_count = sum(1 for p in ports if p["isDev"])
        print(json.dumps({
            "devCount": dev_count,
            "totalCount": len(ports),
        }))
        return

    if action == "kill" and len(sys.argv) > 2:
        try:
            pid = int(sys.argv[2])
        except ValueError:
            print(json.dumps({"ok": False, "error": "Invalid PID"}))
            return
        print(json.dumps(kill_pid(pid)))
        return

    if action == "open" and len(sys.argv) > 2:
        url = sys.argv[2].strip()
        if url.startswith("http://") or url.startswith("https://"):
            subprocess.Popen(
                ["xdg-open", url],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            print(json.dumps({"ok": True}))
            return
        print(json.dumps({"ok": False, "error": "Invalid URL"}))
        return

    print(json.dumps({"ok": False, "error": "Unknown action"}))


if __name__ == "__main__":
    main()
