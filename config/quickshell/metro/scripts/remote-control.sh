#!/usr/bin/env bash
set -euo pipefail

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

TARGET="${1:-sync}"
ACTION="${2:-status}"

METRO_CORE="$HOME/.local/bin/metro-core"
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
    pgrep -f "metro-core screen-stream$" >/dev/null 2>&1
}

is_cam_on() {
    pgrep -f "metro-core cam-stream$" >/dev/null 2>&1
}

is_companion_on() {
    pgrep -f "metro-core companion$" >/dev/null 2>&1
}

unlock_builtin_input() {
    if [ -x "$METRO_CORE" ]; then
        "$METRO_CORE" screen-stream --unlock-input >/dev/null 2>&1 || true
    fi
}

sync_metro() {
    local S="false"
    local C="false"
    is_screen_on && S="true"
    is_cam_on && C="true"
    qs ipc -c metro call metro setRemoteState "$S" "$C" >/dev/null 2>&1 || true
}

resolve_real_user() {
    if [ -n "${PKEXEC_UID:-}" ]; then
        id -nu "$PKEXEC_UID" 2>/dev/null && return 0
    fi
    if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
        printf '%s\n' "$SUDO_USER"
        return 0
    fi
    logname 2>/dev/null || id -un
}

toast() {
    qs ipc -c metro call metro showToast "$1" >/dev/null 2>&1 || true
}

start_cam_server() {
    if ! is_cam_on; then
        systemctl --user reset-failed metro-cam.service >/dev/null 2>&1 || true
        systemd-run --user --quiet --collect --unit=metro-cam \
            -p StandardOutput=truncate:/tmp/metro-cam.log \
            -p StandardError=inherit \
            -p "ExecStopPost=$HOME/.config/quickshell/metro/scripts/remote-control.sh sync" \
            "$METRO_CORE" cam-stream >/dev/null 2>&1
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
            -p "ExecStopPost=$HOME/.config/quickshell/metro/scripts/remote-control.sh post-stop-screen" \
            "$METRO_CORE" screen-stream >/dev/null 2>&1
        for _ in $(seq 1 20); do
            ss -tln 2>/dev/null | grep -q ":8766 " && break
            sleep 0.1
        done
    fi
}

start_companion_server() {
    if ! is_companion_on; then
        systemctl --user reset-failed metro-companion.service >/dev/null 2>&1 || true
        systemd-run --user --quiet --collect --unit=metro-companion \
            -p StandardOutput=truncate:/tmp/metro-companion.log \
            -p StandardError=inherit \
            "$METRO_CORE" companion >/dev/null 2>&1
        for _ in $(seq 1 20); do
            ss -tln 2>/dev/null | grep -q ":8764 " && break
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
    tailscale-connect)
        if [ "${EUID:-$(id -u)}" -ne 0 ]; then
            exec pkexec /bin/bash "$0" tailscale-connect
        fi
        REAL_USER="$(resolve_real_user)"
        REAL_UID="$(id -u "$REAL_USER")"
        REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6)"
        systemctl enable --now tailscaled >/dev/null 2>&1 || true
        sleep 0.6
        if ! tailscale ip -4 >/dev/null 2>&1; then
            LOG_FILE="$(mktemp -t metro-ts-up.XXXXXX)"
            chmod 600 "$LOG_FILE"
            TS_PID=""
            trap '[ -n "${TS_PID:-}" ] && kill "$TS_PID" 2>/dev/null || true; rm -f "$LOG_FILE"' EXIT
            tailscale up --accept-dns=true >"$LOG_FILE" 2>&1 &
            TS_PID=$!
            OPENED=0
            for _ in $(seq 1 120); do
                if [ "$OPENED" -eq 0 ] && [ -r "$LOG_FILE" ]; then
                    AUTH_URL=$(grep -oE 'https://login\.tailscale\.com/[^[:space:]]+' "$LOG_FILE" | head -n1 || true)
                    if [ -n "$AUTH_URL" ]; then
                        OPENED=1
                        W_DISP=$(ls "/run/user/$REAL_UID"/wayland-* 2>/dev/null | grep -v '\.lock$' | head -n1 | xargs -r basename || echo "wayland-1")
                        sudo -u "$REAL_USER" env XDG_RUNTIME_DIR="/run/user/$REAL_UID" WAYLAND_DISPLAY="$W_DISP" xdg-open "$AUTH_URL" >/dev/null 2>&1 &
                    fi
                fi
                tailscale ip -4 >/dev/null 2>&1 && break
                kill -0 "$TS_PID" 2>/dev/null || break
                sleep 0.5
            done
            if ! tailscale ip -4 >/dev/null 2>&1 && kill -0 "$TS_PID" 2>/dev/null; then
                kill "$TS_PID" 2>/dev/null || true
            fi
            wait "$TS_PID" 2>/dev/null || true
            TS_PID=""
            rm -f "$LOG_FILE"
        fi
        if tailscale ip -4 >/dev/null 2>&1; then
            sudo -u "$REAL_USER" env XDG_RUNTIME_DIR="/run/user/$REAL_UID" \
                /bin/bash "$REAL_HOME/.config/quickshell/metro/scripts/remote-control.sh" companion autostart >/dev/null 2>&1 || true
            echo "Tailscale connected"
        else
            echo "Tailscale login timed out — try again" >&2
            exit 1
        fi
        ;;
    https-all)
        if [ "${EUID:-$(id -u)}" -ne 0 ]; then
            exec pkexec /bin/bash "$0" https-all
        fi
        REAL_USER="$(resolve_real_user)"
        REAL_UID="$(id -u "$REAL_USER")"
        REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6)"
        SUDO_USER="$REAL_USER" /bin/bash "$0" https-setup
        SUDO_USER="$REAL_USER" /bin/bash "$0" https-timer
        sudo -u "$REAL_USER" env XDG_RUNTIME_DIR="/run/user/$REAL_UID" \
            /bin/bash "$REAL_HOME/.config/quickshell/metro/scripts/remote-control.sh" companion stop >/dev/null 2>&1 || true
        sudo -u "$REAL_USER" env XDG_RUNTIME_DIR="/run/user/$REAL_UID" \
            /bin/bash "$REAL_HOME/.config/quickshell/metro/scripts/remote-control.sh" companion autostart >/dev/null 2>&1 || true
        echo "HTTPS PWA active"
        ;;
    https-setup)
        if [ "${EUID:-$(id -u)}" -ne 0 ]; then
            echo "Jalankan pakai sudo: sudo $0 https-setup" >&2
            exit 1
        fi
        REAL_USER="$(resolve_real_user)"
        REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
        CDIR="$REAL_HOME/.config/quickshell/metro/certs"
        FQDN=$("$REAL_HOME/.local/bin/metro-core" hotspot-helper tailscale-fqdn 2>/dev/null || true)
        if [ -z "$FQDN" ]; then
            echo "Enable MagicDNS at https://login.tailscale.com/admin/dns first" >&2
            exit 1
        fi
        mkdir -p "$CDIR"
        echo "Requesting Tailscale HTTPS certificate for: $FQDN ..."
        if ! tailscale cert --cert-file "$CDIR/tailscale.crt" --key-file "$CDIR/tailscale.key" "$FQDN"; then
            echo "Enable MagicDNS & HTTPS Certificates at https://login.tailscale.com/admin/dns then retry" >&2
            exit 1
        fi
        printf '%s\n' "$FQDN" > "$CDIR/fqdn.txt"
        chown -R "$REAL_USER:$REAL_USER" "$CDIR"
        chmod 700 "$CDIR"
        chmod 644 "$CDIR/tailscale.crt" "$CDIR/fqdn.txt"
        chmod 600 "$CDIR/tailscale.key"
        echo "HTTPS ready: https://${FQDN}:8764"
        ;;
    https-renew)
        if [ "${EUID:-$(id -u)}" -ne 0 ]; then
            echo "Jalankan pakai sudo: sudo $0 https-renew" >&2
            exit 1
        fi
        REAL_USER="$(resolve_real_user)"
        REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
        CDIR="$REAL_HOME/.config/quickshell/metro/certs"
        # Skip cleanly (exit 0) if Tailscale is currently offline or certs not set up yet
        if ! tailscale ip -4 >/dev/null 2>&1; then
            exit 0
        fi
        FQDN=$("$REAL_HOME/.local/bin/metro-core" hotspot-helper tailscale-fqdn 2>/dev/null || true)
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
        REAL_USER="$(resolve_real_user)"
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
                    toast "Connect Tailscale first"
                    sync_metro
                    exit 1
                fi
                start_screen_server
                sync_metro
                if is_screen_on; then
                    toast "Screen view ON"
                else
                    toast "Failed to start screen view"
                fi
                ;;
            open)
                TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                if [ -z "$TS_IP" ]; then
                    toast "Connect Tailscale first"
                    sync_metro
                    exit 1
                fi
                start_screen_server
                sync_metro
                if is_screen_on; then
                    SCREEN_URL=$(screen_url_for_ip "$TS_IP")
                    wl-copy "$SCREEN_URL" >/dev/null 2>&1 || true
                    toast "Screen URL copied"
                else
                    toast "Failed to start screen view"
                fi
                ;;
            stop)
                systemctl --user stop metro-screen.service >/dev/null 2>&1 || true
                pkill -f "metro-core screen-stream$" 2>/dev/null || true
                for _ in $(seq 1 15); do
                    is_screen_on || break
                    sleep 0.1
                done
                if is_screen_on; then
                    pkill -9 -f "metro-core screen-stream$" 2>/dev/null || true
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
    companion)
        case "$ACTION" in
            start)
                TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                if [ -z "$TS_IP" ]; then
                    toast "Connect Tailscale first"
                    exit 1
                fi
                start_companion_server
                if is_companion_on; then
                    toast "Metro Companion ON"
                else
                    toast "Failed to start Metro Companion"
                fi
                ;;
            autostart)
                # Wait up to 30s after login for Wi-Fi + tailscaled to bring tailscale0 online
                TS_IP=""
                for _ in $(seq 1 15); do
                    TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                    if [ -n "$TS_IP" ] && ip link show tailscale0 >/dev/null 2>&1; then
                        break
                    fi
                    sleep 2
                done
                [ -z "$TS_IP" ] && exit 0
                start_companion_server || true
                ;;
            stop)
                systemctl --user stop metro-companion.service >/dev/null 2>&1 || true
                pkill -f "metro-core companion$" 2>/dev/null || true
                for _ in $(seq 1 15); do
                    is_companion_on || break
                    sleep 0.1
                done
                if is_companion_on; then
                    pkill -9 -f "metro-core companion$" 2>/dev/null || true
                fi
                toast "Metro Companion OFF"
                ;;
            toggle)
                if is_companion_on; then
                    "$0" companion stop
                else
                    "$0" companion start
                fi
                ;;
            status)
                is_companion_on && echo "on" || echo "off"
                ;;
            info)
                "$METRO_CORE" companion --info
                ;;
            init-web)
                "$METRO_CORE" companion --export-web >/dev/null
                WEB_DIR="$HOME/.config/quickshell/metro/web"
                xdg-open "$WEB_DIR" >/dev/null 2>&1 &
                toast "Editable web UI exported to ~/.config/quickshell/metro/web"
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
                    toast "Connect Tailscale first"
                    sync_metro
                    exit 1
                fi
                start_cam_server
                sync_metro
                if is_cam_on; then
                    CAM_URL=$(cam_url_for_ip "$TS_IP")
                    toast "Camera live"
                else
                    toast "Failed to start camera stream"
                fi
                ;;
            open)
                TS_IP=$(tailscale ip -4 2>/dev/null | head -n1 || true)
                if [ -z "$TS_IP" ]; then
                    toast "Connect Tailscale first"
                    sync_metro
                    exit 1
                fi
                start_cam_server
                sync_metro
                if is_cam_on; then
                    CAM_URL=$(cam_url_for_ip "$TS_IP")
                    wl-copy "$CAM_URL" >/dev/null 2>&1 || true
                    toast "Camera URL copied"
                else
                    toast "Failed to start camera stream"
                fi
                ;;
            stop)
                for cpid in $(pgrep -f "metro-core cam-stream$" 2>/dev/null || true); do
                    pkill -P "$cpid" 2>/dev/null || true
                done
                systemctl --user stop metro-cam.service >/dev/null 2>&1 || true
                pkill -f "metro-core cam-stream$" 2>/dev/null || true
                for _ in $(seq 1 15); do
                    is_cam_on || break
                    sleep 0.1
                done
                if is_cam_on; then
                    for cpid in $(pgrep -f "metro-core cam-stream$" 2>/dev/null || true); do
                        pkill -9 -P "$cpid" 2>/dev/null || true
                    done
                    pkill -9 -f "metro-core cam-stream$" 2>/dev/null || true
                    sleep 0.1
                fi
                sync_metro
                toast "Camera stream OFF"
                ;;
            status)
                is_cam_on && echo "on" || echo "off"
                ;;
            ensure-auth)
                "$METRO_CORE" cam-stream --ensure-auth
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
