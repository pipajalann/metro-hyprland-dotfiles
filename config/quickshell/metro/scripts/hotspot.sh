#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-}"
SSID="${2:-CachyOS-Hotspot}"
PASS="${3:-12345678}"
AUTO_OFF="${4:-1}"
CTL="/usr/local/bin/metro-hotspot-ctl"

is_active() {
  if [ -f /run/metro-hotspot/hostapd.pid ] && [ -e /sys/class/net/ap0 ]; then
    local hpid
    hpid="$(cat /run/metro-hotspot/hostapd.pid 2>/dev/null || true)"
    if [ -n "$hpid" ] && [ -r "/proc/$hpid/comm" ] && [ "$(cat "/proc/$hpid/comm" 2>/dev/null || true)" = "hostapd" ]; then
      return 0
    fi
  fi
  return 1
}

emit_info_json() {
  python3 - <<'PY'
import json, os, re, subprocess

def run(cmd):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=3)
        return r.stdout or ""
    except Exception:
        return ""

active = False
pid_path = "/run/metro-hotspot/hostapd.pid"
if os.path.isfile(pid_path) and os.path.exists("/sys/class/net/ap0"):
    try:
        hpid = open(pid_path, "r", encoding="utf-8").read().strip()
        if hpid and os.path.isfile(f"/proc/{hpid}/comm"):
            if open(f"/proc/{hpid}/comm", "r", encoding="utf-8").read().strip() == "hostapd":
                active = True
    except Exception:
        pass

ssid = ""
channel = 0
freq = 0
band = ""
ip_addr = "10.42.0.1" if active else ""

if active:
    ap_info = run(["iw", "dev", "ap0", "info"])
    m_ssid = re.search(r"^\s*ssid\s+(.+)$", ap_info, re.M)
    if m_ssid:
        ssid = m_ssid.group(1).strip()
    m_ch = re.search(r"^\s*channel\s+(\d+)\s+\((\d+)\s+MHz\)", ap_info, re.M)
    if m_ch:
        channel = int(m_ch.group(1))
        freq = int(m_ch.group(2))
        band = "5 GHz" if freq >= 5000 else "2.4 GHz"
    addr_out = run(["ip", "-4", "-o", "addr", "show", "dev", "ap0"])
    m_ip = re.search(r"inet\s+([0-9.]+)", addr_out)
    if m_ip:
        ip_addr = m_ip.group(1)

# Upstream interface & name
upstream_type = ""
upstream_name = ""
route_out = run(["ip", "route", "show", "default"])
m_dev = re.search(r"\bdev\s+(\S+)", route_out)
if m_dev:
    out_if = m_dev.group(1)
    if out_if.startswith("wl"):
        upstream_type = "Wi-Fi"
        w_info = run(["iw", "dev", out_if, "info"])
        m_wssid = re.search(r"^\s*ssid\s+(.+)$", w_info, re.M)
        upstream_name = m_wssid.group(1).strip() if m_wssid else out_if
    elif out_if.startswith(("en", "eth")):
        upstream_type = "Ethernet"
        upstream_name = out_if
    else:
        upstream_type = "Network"
        upstream_name = out_if

# DHCP leases: <expiry> <mac> <ip> <hostname> <clientid>
leases = {}
lease_path = "/run/metro-hotspot/dnsmasq.leases"
if os.path.isfile(lease_path):
    try:
        with open(lease_path, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                parts = line.strip().split()
                if len(parts) >= 4:
                    mac = parts[1].lower()
                    ip = parts[2]
                    host = parts[3] if parts[3] != "*" else ""
                    leases[mac] = {"ip": ip, "name": host}
    except Exception:
        pass

# ARP / neighbor fallback on ap0
neigh = {}
if active:
    n_out = run(["ip", "neigh", "show", "dev", "ap0"])
    for line in n_out.splitlines():
        m_n = re.match(r"^([0-9.]+)\s+lladdr\s+([0-9a-fA-F:]+)", line.strip())
        if m_n:
            neigh[m_n.group(2).lower()] = m_n.group(1)

clients = []
if active:
    st_out = run(["iw", "dev", "ap0", "station", "dump"])
    cur = None
    for raw in st_out.splitlines():
        line = raw.strip()
        m_st = re.match(r"^Station\s+([0-9a-fA-F:]{17})\b", line)
        if m_st:
            if cur:
                clients.append(cur)
            mac = m_st.group(1).lower()
            lease = leases.get(mac, {})
            ip = lease.get("ip") or neigh.get(mac) or ""
            name = lease.get("name") or ""
            cur = {
                "mac": mac,
                "name": name,
                "ip": ip,
                "signalDbm": -65,
                "signalPct": 70,
                "connectedSec": 0,
                "downBytes": 0,
                "upBytes": 0,
                "bitrate": "",
            }
            continue
        if not cur:
            continue
        if line.startswith("signal:"):
            m_sig = re.search(r"(-?\d+)\s*dBm", line)
            if m_sig:
                dbm = int(m_sig.group(1))
                cur["signalDbm"] = dbm
                pct = max(0, min(100, int(round((dbm + 90) * 100 / 50))))
                cur["signalPct"] = pct
        elif line.startswith("connected time:"):
            m_ct = re.search(r"(\d+)\s+seconds", line)
            if m_ct:
                cur["connectedSec"] = int(m_ct.group(1))
        elif line.startswith("tx bytes:"):
            m_tx = re.search(r"(\d+)", line)
            if m_tx:
                # AP TX = Client Download
                cur["downBytes"] = int(m_tx.group(1))
        elif line.startswith("rx bytes:"):
            m_rx = re.search(r"(\d+)", line)
            if m_rx:
                # AP RX = Client Upload
                cur["upBytes"] = int(m_rx.group(1))
        elif line.startswith("tx bitrate:"):
            m_br = re.search(r"tx bitrate:\s*([0-9.]+\s*\S+)", line)
            if m_br:
                cur["bitrate"] = m_br.group(1).strip()
    if cur:
        clients.append(cur)

clients.sort(key=lambda c: (-c["connectedSec"], c["mac"]))

print(json.dumps({
    "active": active,
    "ssid": ssid,
    "band": band,
    "channel": channel,
    "freq": freq,
    "ip": ip_addr,
    "upstreamType": upstream_type,
    "upstreamName": upstream_name,
    "autoOffActive": os.path.isfile("/run/metro-hotspot/watchdog.pid"),
    "clients": clients,
}))
PY
}

emit_qr_data_uri() {
  if ! command -v qrencode >/dev/null 2>&1; then
    exit 1
  fi
  python3 -c '
import base64, subprocess, sys
ssid = sys.stdin.readline().rstrip("\r\n")
pw = sys.stdin.readline().rstrip("\r\n")
if not ssid:
    sys.exit(1)
def esc(s):
    return s.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,").replace(":", "\\:").replace("\"", "\\\"")
payload = f"WIFI:T:WPA;S:{esc(ssid)};P:{esc(pw)};H:false;;"
r = subprocess.run(
    ["qrencode", "-t", "PNG", "-s", "8", "-m", "4", "-l", "M", "-o", "-"],
    input=payload.encode("utf-8"),
    capture_output=True,
    timeout=4,
)
if r.returncode == 0 and r.stdout:
    sys.stdout.write("data:image/png;base64," + base64.b64encode(r.stdout).decode("ascii"))
else:
    sys.exit(1)
'
}

case "$ACTION" in
  status)
    if is_active; then
      echo "active"
      exit 0
    fi
    echo "inactive"
    exit 1
    ;;
  info)
    emit_info_json
    ;;
  qr)
    emit_qr_data_uri
    ;;
  start)
    nmcli radio wifi on >/dev/null 2>&1 || true
    printf '%s\n%s\n%s\n' "$SSID" "$PASS" "$AUTO_OFF" | pkexec "$CTL" start
    ;;
  kick)
    pkexec "$CTL" kick "${2:-}"
    ;;
  stop)
    if is_active || [ -e /sys/class/net/ap0 ] || [ -d /run/metro-hotspot ]; then
      pkexec "$CTL" stop
    fi
    nmcli connection down Hotspot >/dev/null 2>&1 || true
    ;;
  *)
    echo "Usage: $0 {status|info|qr|start <ssid> <pass> [autoOff]|kick <mac>|stop}" >&2
    exit 1
    ;;
esac
