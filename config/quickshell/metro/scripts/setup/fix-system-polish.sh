#!/usr/bin/env bash
set -euo pipefail

# CachyOS Desktop Metro UI — Clean up minor boot log conflicts & race conditions
# 1) Disable unused thermald (ThinkPad T490 uses throttled + DYTC)
# 2) Disable duplicate mDNS in systemd-resolved so avahi-daemon runs cleanly without conflicts
# 3) Fix BAT0 Battery Care udev race condition before thinkpad_acpi attaches
# 4) Ensure zero-leak /etc/greetd/start-session.sh (consistent with setup-silent-boot.sh)
# 5) Sync canonical /usr/local/bin/metro-hotspot-ctl from repo if available
# 6) Trim Btrfs Snapper snapshot retention (50 -> 10)

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo $0" >&2
    exit 1
fi

echo "[1/6] Disabling unused thermald.service (throttled is active)..."
systemctl disable --now thermald.service 2>/dev/null || true

echo "[2/6] Resolving mDNS conflict (systemd-resolved MulticastDNS=no, keeping avahi-daemon)..."
mkdir -p /etc/systemd/resolved.conf.d
cat > /etc/systemd/resolved.conf.d/no-mdns.conf << 'EOF'
[Resolve]
MulticastDNS=no
EOF
chmod 644 /etc/systemd/resolved.conf.d/no-mdns.conf
systemctl restart systemd-resolved.service 2>/dev/null || true
systemctl restart avahi-daemon.service 2>/dev/null || true

echo "[3/6] Fixing BAT0 Battery Care udev race condition..."
cat > /etc/udev/rules.d/99-thinkpad-battery-care.rules << 'EOF'
# ThinkPad T490 Battery Care: only run once thinkpad_acpi exposes charge_control_* attributes
ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT0", ATTR{charge_control_end_threshold}=="*", \
    RUN+="/bin/sh -c 'chgrp wheel /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; chmod 664 /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 85 > /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 75 > /sys/class/power_supply/BAT0/charge_control_start_threshold 2>/dev/null || true'"
EOF
chmod 644 /etc/udev/rules.d/99-thinkpad-battery-care.rules
udevadm control --reload-rules

echo "[4/6] Ensuring zero-leak /etc/greetd/start-session.sh..."
if [ -d /etc/greetd ]; then
    cat > /etc/greetd/start-session.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Clear active VT via already-open stdout fd (never reopen /dev/tty1 by path!)
printf '\033[H\033[2J\033[3J\033[?25l' 2>/dev/null || true

mkdir -p "$HOME/.cache" 2>/dev/null || true
exec >"$HOME/.cache/hyprland-session.log" 2>&1

exec /usr/bin/start-hyprland
EOF
    chmod 755 /etc/greetd/start-session.sh
fi

echo "[5/6] Syncing canonical /usr/local/bin/metro-hotspot-ctl..."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_HOTSPOT="$SCRIPT_DIR/../../../../../system/bin/metro-hotspot-ctl"
if [ ! -f "$REPO_HOTSPOT" ] && [ -n "${SUDO_USER:-}" ]; then
    USER_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6 || true)"
    [ -n "$USER_HOME" ] && REPO_HOTSPOT="$USER_HOME/Projects/metro-hyprland-dotfiles/system/bin/metro-hotspot-ctl"
fi
if [ -f "$REPO_HOTSPOT" ]; then
    install -Dm755 "$REPO_HOTSPOT" /usr/local/bin/metro-hotspot-ctl
    bash -n /usr/local/bin/metro-hotspot-ctl
fi

echo "[6/6] Trimming Btrfs Snapper snapshot limit (50 -> 10) & pruning old excess snapshots..."
SNAPPER_ROOT="/etc/snapper/configs/root"
if [ -f "$SNAPPER_ROOT" ]; then
    [ ! -f "${SNAPPER_ROOT}.bak-metro" ] && cp -a "$SNAPPER_ROOT" "${SNAPPER_ROOT}.bak-metro"
    sed -i \
        -e 's/^NUMBER_LIMIT=".*"/NUMBER_LIMIT="10"/' \
        -e 's/^NUMBER_LIMIT_IMPORTANT=".*"/NUMBER_LIMIT_IMPORTANT="5"/' \
        "$SNAPPER_ROOT"
    if command -v snapper >/dev/null 2>&1; then
        snapper -c root cleanup number || true
        snapper -c root cleanup empty-pre-post || true
    fi
fi

echo ""
echo "Done! System polish, Hotspot controller, and Btrfs Snapper trim (10 latest snapshots) are applied."
df -h / | awk 'NR==1 || NR==2 {print "      " $0}'
