#!/usr/bin/env bash
set -euo pipefail

# CachyOS Desktop Metro UI — Clean up minor boot log conflicts & race conditions
# 1) Disable unused thermald (ThinkPad T490 uses throttled + DYTC)
# 2) Disable duplicate mDNS in systemd-resolved so avahi-daemon runs cleanly without conflicts
# 3) Fix BAT0 Battery Care udev race condition before thinkpad_acpi attaches
# 4) Remove unused metro-boot-splash flag touch in /etc/greetd/start-session.sh

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo /home/pipa/.config/quickshell/metro/scripts/fix-system-polish.sh"
    exit 1
fi

echo "[1/4] Disabling unused thermald.service (throttled is active)..."
systemctl disable --now thermald.service 2>/dev/null || true

echo "[2/4] Resolving mDNS conflict (systemd-resolved MulticastDNS=no, keeping avahi-daemon)..."
mkdir -p /etc/systemd/resolved.conf.d
cat > /etc/systemd/resolved.conf.d/no-mdns.conf << 'EOF'
[Resolve]
MulticastDNS=no
EOF
chmod 644 /etc/systemd/resolved.conf.d/no-mdns.conf
systemctl restart systemd-resolved.service 2>/dev/null || true
systemctl restart avahi-daemon.service 2>/dev/null || true

echo "[3/4] Fixing BAT0 Battery Care udev race condition..."
cat > /etc/udev/rules.d/99-thinkpad-battery-care.rules << 'EOF'
# ThinkPad T490 Battery Care: only run once thinkpad_acpi exposes charge_control_* attributes
ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT0", ATTR{charge_control_end_threshold}=="*", \
    RUN+="/bin/sh -c 'chgrp wheel /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; chmod 664 /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 85 > /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 75 > /sys/class/power_supply/BAT0/charge_control_start_threshold 2>/dev/null || true'"
EOF
chmod 644 /etc/udev/rules.d/99-thinkpad-battery-care.rules
udevadm control --reload-rules

echo "[4/4] Tidying /etc/greetd/start-session.sh..."
cat > /etc/greetd/start-session.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Clear VT1 and hide cursor so post-login DRM handoff is pure black with zero text flash
printf '\033[H\033[2J\033[?25l' 2>/dev/null || true

mkdir -p "$HOME/.cache"
exec /usr/bin/start-hyprland >"$HOME/.cache/hyprland-session.log" 2>&1
EOF
chmod 755 /etc/greetd/start-session.sh

echo ""
echo "Done! All 3 boot log warnings/conflicts and start-session.sh are cleaned up."
