#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo /home/pipa/.config/quickshell/metro/scripts/setup/setup-daily-essentials.sh"
    exit 1
fi

echo "[1/3] Installing daily-driver & gaming packages..."
PKGS=(
    scrcpy
    okular
    7zip
    udiskie
    ntfs-3g
    sshfs
    steam
    gamemode
    lib32-gamemode
    mangohud
)
if ! pacman -S --needed --noconfirm "${PKGS[@]}"; then
    echo "Retrying package installation (using Arch extra mirror for ntfs-3g if CachyOS mirror hiccuped)..."
    pacman -S --needed --noconfirm \
        scrcpy okular 7zip udiskie extra/ntfs-3g sshfs steam gamemode lib32-gamemode mangohud
fi

echo "[2/3] Configuring ThinkPad Battery Care (75% start / 85% stop, persistent across reboots)..."
cat > /etc/udev/rules.d/99-thinkpad-battery-care.rules << 'EOF'
# ThinkPad T490 Battery Care: only run once thinkpad_acpi exposes charge_control_* attributes
ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT0", ATTR{charge_control_end_threshold}=="*", \
    RUN+="/bin/sh -c 'chgrp wheel /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; chmod 664 /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 85 > /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 75 > /sys/class/power_supply/BAT0/charge_control_start_threshold 2>/dev/null || true'"
EOF
chmod 644 /etc/udev/rules.d/99-thinkpad-battery-care.rules

if [ -w /sys/class/power_supply/BAT0/charge_control_end_threshold ]; then
    chgrp wheel /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold
    chmod 664 /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold
    # Write start before end (or end first if current start > 85)
    printf '75' > /sys/class/power_supply/BAT0/charge_control_start_threshold 2>/dev/null || true
    printf '85' > /sys/class/power_supply/BAT0/charge_control_end_threshold
    printf '75' > /sys/class/power_supply/BAT0/charge_control_start_threshold
fi

echo "[3/3] Reloading udev rules..."
udevadm control --reload-rules

echo "Done! Battery thresholds now: start=$(cat /sys/class/power_supply/BAT0/charge_control_start_threshold)% stop=$(cat /sys/class/power_supply/BAT0/charge_control_end_threshold)%"
