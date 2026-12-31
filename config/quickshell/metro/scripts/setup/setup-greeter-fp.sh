#!/usr/bin/env bash
set -euo pipefail

# Metro Greeter: Boot fingerprint reliability + canonical 2-stage Metro Greeter QML sync

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo $0" >&2
    exit 1
fi

echo "[1/3] Tuning /etc/pam.d/greetd (max-tries=3 timeout=10 so typed password never deadlocks behind fprintd)..."
PAM_GREETD="/etc/pam.d/greetd"
if [ -f "$PAM_GREETD" ] && grep -q "pam_fprintd\.so" "$PAM_GREETD"; then
    [ ! -f "${PAM_GREETD}.bak-fp" ] && cp -a "$PAM_GREETD" "${PAM_GREETD}.bak-fp"
    sed -i 's|pam_fprintd\.so.*|pam_fprintd.so max-tries=3 timeout=10|' "$PAM_GREETD"
    grep "pam_fprintd" "$PAM_GREETD"
else
    echo "      (pam_fprintd.so not configured in /etc/pam.d/greetd; skipping PAM line tune)"
fi

echo "[2/3] Pre-warming fprintd.service alongside silent greetd.service VT1 handoff..."
mkdir -p /etc/systemd/system/greetd.service.d
cat > /etc/systemd/system/greetd.service.d/silent.conf << 'EOF'
[Unit]
Wants=fprintd.service

[Service]
StandardOutput=null
StandardError=null
TTYVTDisallocate=yes
ExecStartPre=-/usr/bin/sh -c "printf '\033[H\033[2J\033[3J\033[?25l' > /dev/tty1 2>/dev/null || true"
ExecStopPost=-/usr/bin/sh -c "printf '\033[H\033[2J\033[3J\033[?25l' > /dev/tty1 2>/dev/null || true"
EOF
chmod 644 /etc/systemd/system/greetd.service.d/silent.conf
systemctl daemon-reload

echo "[3/3] Syncing canonical /etc/greetd/metro-greeter/shell.qml..."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_QML="$SCRIPT_DIR/../../../../../system/greetd/metro-greeter/shell.qml"
TARGET_USER="${SUDO_USER:-pipa}"
if [ ! -f "$REPO_QML" ] && [ -n "${SUDO_USER:-}" ]; then
    USER_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6 || true)"
    [ -n "$USER_HOME" ] && REPO_QML="$USER_HOME/Projects/metro-hyprland-dotfiles/system/greetd/metro-greeter/shell.qml"
fi
GREETER_QML="/etc/greetd/metro-greeter/shell.qml"
if [ -f "$REPO_QML" ] && [ -d /etc/greetd/metro-greeter ]; then
    [ -f "$GREETER_QML" ] && [ ! -f "${GREETER_QML}.bak-fp" ] && cp -a "$GREETER_QML" "${GREETER_QML}.bak-fp"
    install -Dm644 "$REPO_QML" "$GREETER_QML"
    if [ "$TARGET_USER" != "pipa" ]; then
        sed -i "s|readonly property string targetUser: \"pipa\"|readonly property string targetUser: \"$TARGET_USER\"|" "$GREETER_QML"
    fi
    if [ ! -x /etc/greetd/start-session.sh ]; then
        sed -i 's|"/etc/greetd/start-session.sh"|"/usr/bin/start-hyprland"|' "$GREETER_QML"
    fi
    echo "      Synced $GREETER_QML cleanly."
fi

echo ""
echo "Done! Metro Greeter fingerprint pre-warm & UI sync complete."
