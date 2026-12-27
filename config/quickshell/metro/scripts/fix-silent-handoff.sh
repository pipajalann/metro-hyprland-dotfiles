#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo $0" >&2
    exit 1
fi

echo "[1/5] Silencing systemd status lines & capping shutdown timeout (10s)..."
mkdir -p /etc/systemd/system.conf.d
cat > /etc/systemd/system.conf.d/99-silent-boot.conf << 'EOF'
[Manager]
ShowStatus=no
DefaultTimeoutStopSec=10s
EOF
chmod 644 /etc/systemd/system.conf.d/99-silent-boot.conf

echo "[2/5] Silencing kernel console printk (logs still kept in journalctl/dmesg)..."
mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-silent-printk.conf << 'EOF'
kernel.printk = 0 0 0 0
EOF
chmod 644 /etc/sysctl.d/99-silent-printk.conf
sysctl -q -p /etc/sysctl.d/99-silent-printk.conf || true

echo "[3/5] Hardening greetd.service TTY1 handoff & disabling getty@tty1 race..."
systemctl disable getty@tty1.service >/dev/null 2>&1 || true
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

echo "[4/5] Clearing TTY1 scrollback in start-greeter.sh & start-session.sh..."
cat > /etc/greetd/start-greeter.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/bin"
export HOME="/var/lib/greeter"
export XDG_CACHE_HOME="/var/lib/greeter/.cache"
export XDG_CONFIG_HOME="/var/lib/greeter/.config"
export XDG_STATE_HOME="/var/lib/greeter/.local/state"

mkdir -p "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"
chmod 700 "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"

if [ -z "${XDG_RUNTIME_DIR:-}" ] || [ ! -w "${XDG_RUNTIME_DIR:-}" ]; then
    export XDG_RUNTIME_DIR="/var/lib/greeter/runtime"
    mkdir -p "$XDG_RUNTIME_DIR"
    chmod 700 "$XDG_RUNTIME_DIR"
fi

printf '\033[H\033[2J\033[3J\033[?25l' 2>/dev/null || true
printf '\033[H\033[2J\033[3J\033[?25l' >/dev/tty1 2>/dev/null || true
exec /usr/bin/Hyprland --config /etc/greetd/hyprland.lua >/var/lib/greeter/hyprland.log 2>&1
EOF
chmod 755 /etc/greetd/start-greeter.sh

cat > /etc/greetd/start-session.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Clear active VT + TTY1 scrollback and hide cursor so DRM handoff is pure black
printf '\033[H\033[2J\033[3J\033[?25l' 2>/dev/null || true
printf '\033[H\033[2J\033[3J\033[?25l' >/dev/tty1 2>/dev/null || true

mkdir -p "$HOME/.cache"
exec /usr/bin/start-hyprland >"$HOME/.cache/hyprland-session.log" 2>&1
EOF
chmod 755 /etc/greetd/start-session.sh

echo "[5/5] Clearing TTY1 before Plymouth poweroff/reboot splash..."
for unit in plymouth-poweroff.service plymouth-reboot.service; do
    mkdir -p "/etc/systemd/system/${unit}.d"
    cat > "/etc/systemd/system/${unit}.d/silent-tty1.conf" << 'EOF'
[Service]
ExecStartPre=-/usr/bin/sh -c "printf '\033[H\033[2J\033[3J\033[?25l' > /dev/tty1 2>/dev/null || true"
EOF
    chmod 644 "/etc/systemd/system/${unit}.d/silent-tty1.conf"
done

systemctl daemon-reload
echo ""
echo "Done! TTY1 boot/login/shutdown handoff is now 100% silent (Ctrl+Alt+F2/F3 still work for recovery)."
