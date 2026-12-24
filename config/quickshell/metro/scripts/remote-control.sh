#!/usr/bin/env bash
set -euo pipefail

TARGET="${1:-sync}"
ACTION="${2:-status}"

CAM_SCRIPT="$HOME/.config/quickshell/metro/scripts/cam-stream.py"

is_screen_on() {
    pgrep -x sunshine >/dev/null 2>&1
}

is_cam_on() {
    pgrep -f "^(/usr/bin/)?python3 .*quickshell/metro/scripts/cam-stream\.py$" >/dev/null 2>&1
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

case "$TARGET" in
    sync)
        sync_metro
        ;;
    screen)
        case "$ACTION" in
            start)
                if ! is_screen_on; then
                    systemctl --user reset-failed metro-sunshine.service >/dev/null 2>&1 || true
                    systemd-run --user --quiet --collect --unit=metro-sunshine \
                        -p StandardOutput=truncate:/tmp/metro-sunshine.log \
                        -p StandardError=inherit \
                        /usr/bin/sunshine >/dev/null 2>&1
                    sleep 0.8
                fi
                sync_metro
                toast "Remote screen ON (Sunshine)"
                ;;
            stop)
                systemctl --user stop metro-sunshine.service >/dev/null 2>&1 || true
                pkill -x sunshine 2>/dev/null || true
                for _ in $(seq 1 20); do
                    is_screen_on || break
                    sleep 0.1
                done
                sync_metro
                toast "Remote screen OFF"
                ;;
            status)
                is_screen_on && echo "on" || echo "off"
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
