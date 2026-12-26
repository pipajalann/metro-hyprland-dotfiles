#!/usr/bin/env bash
set -euo pipefail

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

TARGET="${1:-sync}"
ACTION="${2:-status}"

METRO_CORE="$HOME/.local/bin/metro-core"
CAM_SCRIPT="$HOME/.config/quickshell/metro/scripts/cam-stream.py"
SCREEN_SCRIPT="$HOME/.config/quickshell/metro/scripts/screen-stream.py"
CERT_DIR="$HOME/.config/quickshell/metro/certs"

cam_url_for_ip() {
    local IP="$1"
    if [ -r "$CERT_DIR/tailscale.crt" ] && [ -r "$CERT_DIR/tailscale.key" ] && [ -r "$CERT_DIR/fqdn.txt" ]; then
        local FQDN
        FQDN=$(tr -d '[:space:]' < "$CERT_DIR/fqdn.txt" 2>/dev/null || true)
        if [ -n "$FQDN" ]; then
            printf 'https://%s:8765\n' "$FQDN"
            return 0
        fi
    fi
    printf 'http://%s:8765\n' "$IP"
}

screen_url_for_ip() {
    local IP="$1"
    if [ -r "$CERT_DIR/tailscale.crt" ] && [ -r "$CERT_DIR/tailscale.key" ] && [ -r "$CERT_DIR/fqdn.txt" ]; then
        local FQDN
        FQDN=$(tr -d '[:space:]' < "$CERT_DIR/fqdn.txt" 2>/dev/null || true)
        if [ -n "$FQDN" ]; then
            printf 'https://%s:8766\n' "$FQDN"
            return 0
        fi
    fi
    printf 'http://%s:8766\n' "$IP"
}

is_screen_on() {
    pgrep -f "metro-core screen-stream$|^(/usr/bin/)?python3 .*quickshell/metro/scripts/screen-stream\.py$" >/dev/null 2>&1
}

is_cam_on() {
    pgrep -f "metro-core cam-stream$|^(/usr/bin/)?python3 .*quickshell/metro/scripts/cam-stream\.py$" >/dev/null 2>&1
}

unlock_builtin_input() {
    if [ -x "$METRO_CORE" ]; then
        "$METRO_CORE" screen-stream --unlock-input >/dev/null 2>&1 || true
        return 0
    fi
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
bf = "/tmp/metro-saved-brightness"
if os.path.isfile(bf):
    pct = 45
    try:
        pct = max(10, min(100, int(open(bf, "r", encoding="utf-8").read().strip())))
    except Exception:
        pct = 45
    subprocess.run(["brightnessctl", "set", f"{pct}%"], capture_output=True, timeout=2)
    try:
        os.remove(bf)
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
    if [ -z "$DEV" ] && [ -r "$HOME/.config/quickshell/metro/kdeconnect-device.txt" ]; then
        DEV=$(tr -d '[:space:]' < "$HOME/.config/quickshell/metro/kdeconnect-device.txt" 2>/dev/null || true)
    fi
    [ -z "$DEV" ] && return 0
    kdeconnect-cli --device "$DEV" --share "$URL" >/dev/null 2>&1 || true
}

start_cam_server() {
    if ! is_cam_on; then
        systemctl --user reset-failed metro-cam.service >/dev/null 2>&1 || true
        if [ -x "$METRO_CORE" ]; then
            systemd-run --user --quiet --collect --unit=metro-cam \
                -p StandardOutput=truncate:/tmp/metro-cam.log \
                -p StandardError=inherit \
                -p "ExecStopPost=$HOME/.config/quickshell/metro/scripts/remote-control.sh sync" \
                "$METRO_CORE" cam-stream >/dev/null 2>&1
        else
            systemd-run --user --quiet --collect --unit=metro-cam \
                -p StandardOutput=truncate:/tmp/metro-cam.log \
                -p StandardError=inherit \
                -p "ExecStopPost=$HOME/.config/quickshell/metro/scripts/remote-control.sh sync" \
                /usr/bin/python3 "$CAM_SCRIPT" >/dev/null 2>&1
        fi
        for _ in $(seq 1 20); do
            ss -tln 2>/dev/null | grep -q ":8765 " && break
            sleep 0.1
        done
    fi
}

start_screen_server() {
    if ! is_screen_on; then
        systemctl --user reset-failed metro-screen.service >/dev/null 2>&1 || true
        if [ -x "$METRO_CORE" ]; then
            systemd-run --user --quiet --collect --unit=metro-screen \
                -p StandardOutput=truncate:/tmp/metro-screen.log \
                -p StandardError=inherit \
                -p "ExecStopPost=$HOME/.config/quickshell/metro/scripts/remote-control.sh post-stop-screen" \
                "$METRO_CORE" screen-stream >/dev/null 2>&1
        else
            systemd-run --user --quiet --collect --unit=metro-screen \
                -p StandardOutput=truncate:/tmp/metro-screen.log \
                -p StandardError=inherit \
                -p "ExecStopPost=$HOME/.config/quickshell/metro/scripts/remote-control.sh post-stop-screen" \
                /usr/bin/python3 "$SCREEN_SCRIPT" >/dev/null 2>&1
        fi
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
    post-stop-screen)
        unlock_builtin_input
        sync_metro
        ;;
    lock)
        unlock_builtin_input
        if ! qs ipc -c metro call metro lockScreen >/dev/null 2>&1; then
            pidof hyprlock >/dev/null 2>&1 || hyprlock >/dev/null 2>&1 &
        fi
        ;;
    https-setup)
        if [ "${EUID:-$(id -u)}" -ne 0 ]; then
            echo "Jalankan pakai sudo: sudo $0 https-setup" >&2
            exit 1
        fi
        REAL_USER="${SUDO_USER:-pipa}"
        REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
        CDIR="$REAL_HOME/.config/quickshell/metro/certs"
        FQDN=$(tailscale status --json 2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print((d.get('Self',{}).get('DNSName') or '').rstrip('.'))" 2>/dev/null || true)
        if [ -z "$FQDN" ]; then
            echo "Gagal deteksi nama MagicDNS Tailscale. Pastikan Tailscale aktif & MagicDNS ON di https://login.tailscale.com/admin/dns" >&2
            exit 1
        fi
        mkdir -p "$CDIR"
        echo "Mengambil sertifikat HTTPS resmi Tailscale untuk: $FQDN ..."
        if ! tailscale cert --cert-file "$CDIR/tailscale.crt" --key-file "$CDIR/tailscale.key" "$FQDN"; then
            echo "" >&2
            echo "Belum aktif! Buka https://login.tailscale.com/admin/dns -> aktifkan 'MagicDNS' dan 'HTTPS Certificates', lalu jalankan command ini lagi." >&2
            exit 1
        fi
        printf '%s\n' "$FQDN" > "$CDIR/fqdn.txt"
        chown -R "$REAL_USER:$REAL_USER" "$CDIR"
        chmod 700 "$CDIR"
        chmod 644 "$CDIR/tailscale.crt" "$CDIR/fqdn.txt"
        chmod 600 "$CDIR/tailscale.key"
        echo "Berhasil! Sertifikat HTTPS tersimpan di $CDIR"
        echo "URL Kamera HTTPS kamu: https://${FQDN}:8765"
        ;;
    https-renew)
        if [ "${EUID:-$(id -u)}" -ne 0 ]; then
            echo "Jalankan pakai sudo: sudo $0 https-renew" >&2
            exit 1
        fi
        REAL_USER="${SUDO_USER:-pipa}"
        REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
        CDIR="$REAL_HOME/.config/quickshell/metro/certs"
        # Skip cleanly (exit 0) if Tailscale is currently offline or certs not set up yet
        if ! tailscale ip -4 >/dev/null 2>&1; then
            exit 0
        fi
        FQDN=$(tailscale status --json 2>/dev/null | python3 -c "import json,sys; d=json.load(sys.stdin); print((d.get('Self',{}).get('DNSName') or '').rstrip('.'))" 2>/dev/null || true)
        [ -z "$FQDN" ] && exit 0
        mkdir -p "$CDIR"
        if tailscale cert --cert-file "$CDIR/tailscale.crt" --key-file "$CDIR/tailscale.key" "$FQDN" >/dev/null 2>&1; then
            printf '%s\n' "$FQDN" > "$CDIR/fqdn.txt"
            chown -R "$REAL_USER:$REAL_USER" "$CDIR"
            chmod 700 "$CDIR"
            chmod 644 "$CDIR/tailscale.crt" "$CDIR/fqdn.txt"
            chmod 600 "$CDIR/tailscale.key"
        fi
        ;;
    https-timer)
        if [ "${EUID:-$(id -u)}" -ne 0 ]; then
            echo "Jalankan pakai sudo: sudo $0 https-timer" >&2
            exit 1
        fi
        REAL_USER="${SUDO_USER:-pipa}"
        REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
        SCRIPT_PATH="$REAL_HOME/.config/quickshell/metro/scripts/remote-control.sh"
        cat > /etc/systemd/system/metro-tailscale-cert.service <<EOF
[Unit]
Description=Renew Metro Tailscale HTTPS certificate for camera intercom
After=network-online.target tailscaled.service
Wants=network-online.target

[Service]
Type=oneshot
Environment=SUDO_USER=${REAL_USER}
ExecStart=/usr/bin/bash ${SCRIPT_PATH} https-renew
EOF
        cat > /etc/systemd/system/metro-tailscale-cert.timer <<'EOF'
[Unit]
Description=Monthly auto-renewal for Metro Tailscale HTTPS certificate

[Timer]
OnCalendar=monthly
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
        chmod 644 /etc/systemd/system/metro-tailscale-cert.service /etc/systemd/system/metro-tailscale-cert.timer
        systemctl daemon-reload
        systemctl enable --now metro-tailscale-cert.timer
        echo "Timer auto-renew aktif! Sertifikat Tailscale HTTPS akan diperbarui otomatis tiap bulan."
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
                    SCREEN_URL=$(screen_url_for_ip "$TS_IP")
                    share_url_to_phone "$SCREEN_URL"
                    toast "Screen view ON: ${SCREEN_URL} (30m)"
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
                    SCREEN_URL=$(screen_url_for_ip "$TS_IP")
                    share_url_to_phone "$SCREEN_URL"
                    toast "Opened screen on phone: ${SCREEN_URL}"
                else
                    toast "Failed to start screen view"
                fi
                ;;
            stop)
                systemctl --user stop metro-screen.service >/dev/null 2>&1 || true
                pkill -f "metro-core screen-stream$|^(/usr/bin/)?python3 .*quickshell/metro/scripts/screen-stream\.py$" 2>/dev/null || true
                for _ in $(seq 1 15); do
                    is_screen_on || break
                    sleep 0.1
                done
                if is_screen_on; then
                    pkill -9 -f "metro-core screen-stream$|^(/usr/bin/)?python3 .*quickshell/metro/scripts/screen-stream\.py$" 2>/dev/null || true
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
                    CAM_URL=$(cam_url_for_ip "$TS_IP")
                    toast "Camera live: ${CAM_URL} (30m)"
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
                    CAM_URL=$(cam_url_for_ip "$TS_IP")
                    share_url_to_phone "$CAM_URL"
                    toast "Opened camera on phone: ${CAM_URL}"
                else
                    toast "Failed to start camera stream"
                fi
                ;;
            stop)
                systemctl --user stop metro-cam.service >/dev/null 2>&1 || true
                pkill -f "metro-core cam-stream$|^(/usr/bin/)?python3 .*quickshell/metro/scripts/cam-stream\.py$" 2>/dev/null || true
                pkill -f "ffmpeg.*${DEVICE:-/dev/video0}" 2>/dev/null || true
                pkill -f "pw-cat --playback --raw --rate 16000" 2>/dev/null || true
                for _ in $(seq 1 15); do
                    is_cam_on || break
                    sleep 0.1
                done
                if is_cam_on; then
                    pkill -9 -f "metro-core cam-stream$|^(/usr/bin/)?python3 .*quickshell/metro/scripts/cam-stream\.py$" 2>/dev/null || true
                    pkill -9 -f "ffmpeg.*${DEVICE:-/dev/video0}" 2>/dev/null || true
                    pkill -9 -f "pw-cat --playback --raw --rate 16000" 2>/dev/null || true
                    sleep 0.1
                fi
                sync_metro
                toast "Camera stream OFF"
                ;;
            status)
                is_cam_on && echo "on" || echo "off"
                ;;
            ensure-auth)
                if [ -x "$METRO_CORE" ]; then
                    "$METRO_CORE" cam-stream --ensure-auth
                else
                    python3 "$CAM_SCRIPT" --ensure-auth
                fi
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
