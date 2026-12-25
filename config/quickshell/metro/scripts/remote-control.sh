#!/usr/bin/env bash
set -euo pipefail

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

TARGET="${1:-sync}"
ACTION="${2:-status}"

CAM_SCRIPT="$HOME/.config/quickshell/metro/scripts/cam-stream.py"
SCREEN_SCRIPT="$HOME/.config/quickshell/metro/scripts/screen-stream.py"

is_screen_on() {
    pgrep -f "^(/usr/bin/)?python3 .*quickshell/metro/scripts/screen-stream\.py$" >/dev/null 2>&1
}

is_cam_on() {
    pgrep -f "^(/usr/bin/)?python3 .*quickshell/metro/scripts/cam-stream\.py$" >/dev/null 2>&1
}

unlock_builtin_input() {
    python3 - <<'PY' >/dev/null 2>&1 || true
import json, os, subprocess
lock_file = "/tmp/metro-locked-devices.json"
state_file = os.path.expanduser("~/.config/quickshell/metro/state.json")
allow_touch = True
try:
    with open(state_file, "r", encoding="utf-8") as f:
        st = json.load(f)
    if isinstance(st, dict) and isinstance(st.get("touchscreenEnabled"), bool):
        allow_touch = st["touchscreenEnabled"]
except Exception:
    pass
devices = []
if os.path.isfile(lock_file):
    try:
        with open(lock_file, "r", encoding="utf-8") as f:
            saved = json.load(f)
        if isinstance(saved, dict) and isinstance(saved.get("devices"), list):
            devices.extend(saved["devices"])
        elif isinstance(saved, list):
            devices.extend(saved)
    except Exception:
        pass
try:
    r = subprocess.run(["hyprctl", "devices", "-j"], capture_output=True, text=True, timeout=2)
    if r.returncode == 0:
        data = json.loads(r.stdout)
        for kb in data.get("keyboards", []):
            n = str(kb.get("name") or "")
            if "at-translated-set-2-keyboard" in n.lower():
                devices.append(n)
        for m in data.get("mice", []):
            n = str(m.get("name") or "")
            if any(k in n.lower() for k in ("synaptics", "trackpoint", "elan")):
                devices.append(n)
        for t in data.get("touch", []):
            n = str(t.get("name") or "")
            if n:
                devices.append(n)
except Exception:
    pass
if not devices:
    devices = ["at-translated-set-2-keyboard", "synaptics-tm3471-020", "tpps/2-ibm-trackpoint", "elan-touchscreen"]
for name in dict.fromkeys(devices):
    if not allow_touch and "touchscreen" in str(name).lower():
        continue
    safe = str(name).replace("\\", "\\\\").replace('"', '\\"')
    subprocess.run(["hyprctl", "eval", f'hl.device({{ name = "{safe}", enabled = true }})'], capture_output=True, timeout=2)
try:
    if os.path.isfile(lock_file):
        os.remove(lock_file)
except Exception:
    pass
PY
}

sync_metro() {
    local S="false"
    local C="false"
    is_screen_on && S="true"
    is_cam_on && C="true"
    qs ipc -c metro call metro setRemoteState "$S" "$C" >/dev/null 2>&1 || true
}

toast() {
    qs ipc -c metro call metro showToast "$1" >/dev/null 2>&1 || true
}

share_url_to_phone() {
    local URL="$1"
    local DEV
    DEV=$(kdeconnect-cli --list-available --id-only 2>/dev/null | head -n1 || true)
    if [ -z "$DEV" ]; then
        DEV="b795810e65224f7a94ab7943a9fb54e2"
    fi
    kdeconnect-cli --device "$DEV" --share "$URL" >/dev/null 2>&1 || true
}

start_cam_server() {
    if ! is_cam_on; then
        systemctl --user reset-failed metro-cam.service >/dev/null 2>&1 || true
        systemd-run --user --quiet --collect --unit=metro-cam \
            -p StandardOutput=truncate:/tmp/metro-cam.log \
            -p StandardError=inherit \
            /usr/bin/python3 "$CAM_SCRIPT" >/dev/null 2>&1
        for _ in $(seq 1 20); do
            ss -tln 2>/dev/null | grep -q ":8765 " && break
            sleep 0.1
        done
    fi
}

start_screen_server() {
    if ! is_screen_on; then
        systemctl --user reset-failed metro-screen.service >/dev/null 2>&1 || true
        systemd-run --user --quiet --collect --unit=metro-screen \
            -p StandardOutput=truncate:/tmp/metro-screen.log \
            -p StandardError=inherit \
            /usr/bin/python3 "$SCREEN_SCRIPT" >/dev/null 2>&1
        for _ in $(seq 1 20); do
            ss -tln 2>/dev/null | grep -q ":8766 " && break
            sleep 0.1
        done
    fi
}

case "$TARGET" in
    sync)
        sync_metro
        ;;
    lock)
        unlock_builtin_input
        if ! qs ipc -c metro call metro lockScreen >/dev/null 2>&1; then
            pidof hyprlock >/dev/null 2>&1 || hyprlock >/dev/null 2>&1 &
        fi
        ;;
    screen)
        case "$ACTION" in
            start)
                TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                if [ -z "$TS_IP" ]; then
                    toast "Connect Tailscale first (tailscale up)"
                    sync_metro
                    exit 1
                fi
                start_screen_server
                sync_metro
                if is_screen_on; then
                    share_url_to_phone "http://${TS_IP}:8766"
                    toast "Screen view ON: http://${TS_IP}:8766 (30m)"
                else
                    toast "Failed to start screen view"
                fi
                ;;
            open)
                TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                if [ -z "$TS_IP" ]; then
                    toast "Connect Tailscale first (tailscale up)"
                    sync_metro
                    exit 1
                fi
                start_screen_server
                sync_metro
                if is_screen_on; then
                    share_url_to_phone "http://${TS_IP}:8766"
                    toast "Opened screen on phone: http://${TS_IP}:8766"
                else
                    toast "Failed to start screen view"
                fi
                ;;
            stop)
                systemctl --user stop metro-screen.service >/dev/null 2>&1 || true
                pkill -f "^(/usr/bin/)?python3 .*quickshell/metro/scripts/screen-stream\.py$" 2>/dev/null || true
                for _ in $(seq 1 15); do
                    is_screen_on || break
                    sleep 0.1
                done
                if is_screen_on; then
                    pkill -9 -f "^(/usr/bin/)?python3 .*quickshell/metro/scripts/screen-stream\.py$" 2>/dev/null || true
                    sleep 0.1
                fi
                unlock_builtin_input
                sync_metro
                toast "Screen view OFF"
                ;;
            status)
                is_screen_on && echo "on" || echo "off"
                ;;
            *)
                exit 1
                ;;
        esac
        ;;
    input)
        case "$ACTION" in
            unlock)
                unlock_builtin_input
                toast "Laptop input UNLOCKED"
                ;;
            *)
                exit 1
                ;;
        esac
        ;;
    cam)
        case "$ACTION" in
            start)
                TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                if [ -z "$TS_IP" ]; then
                    toast "Connect Tailscale first (tailscale up)"
                    sync_metro
                    exit 1
                fi
                start_cam_server
                sync_metro
                if is_cam_on; then
                    toast "Camera live: http://${TS_IP}:8765 (30m)"
                else
                    toast "Failed to start camera stream"
                fi
                ;;
            open)
                TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                if [ -z "$TS_IP" ]; then
                    toast "Connect Tailscale first (tailscale up)"
                    sync_metro
                    exit 1
                fi
                start_cam_server
                sync_metro
                if is_cam_on; then
                    share_url_to_phone "http://${TS_IP}:8765"
                    toast "Opened camera on phone: http://${TS_IP}:8765"
                else
                    toast "Failed to start camera stream"
                fi
                ;;
            stop)
                systemctl --user stop metro-cam.service >/dev/null 2>&1 || true
                pkill -f "^(/usr/bin/)?python3 .*quickshell/metro/scripts/cam-stream\.py$" 2>/dev/null || true
                pkill -f "ffmpeg.*${DEVICE:-/dev/video0}" 2>/dev/null || true
                for _ in $(seq 1 15); do
                    is_cam_on || break
                    sleep 0.1
                done
                if is_cam_on; then
                    pkill -9 -f "^(/usr/bin/)?python3 .*quickshell/metro/scripts/cam-stream\.py$" 2>/dev/null || true
                    pkill -9 -f "ffmpeg.*${DEVICE:-/dev/video0}" 2>/dev/null || true
                    sleep 0.1
                fi
                sync_metro
                toast "Camera stream OFF"
                ;;
            status)
                is_cam_on && echo "on" || echo "off"
                ;;
            ensure-auth)
                python3 "$CAM_SCRIPT" --ensure-auth
                ;;
            *)
                exit 1
                ;;
        esac
        ;;
    *)
        exit 1
        ;;
esac
