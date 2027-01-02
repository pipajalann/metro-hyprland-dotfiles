#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo $0" >&2
    exit 1
fi

echo "[1/3] Installing daily-driver & gaming packages..."
PKGS=(
    scrcpy
    android-tools
    okular
    7zip
    ntfs-3g
    sshfs
    steam
    gamemode
    mangohud
)
if pacman -Si lib32-gamemode >/dev/null 2>&1; then
    PKGS+=(lib32-gamemode)
fi
if ! pacman -S --needed --noconfirm "${PKGS[@]}"; then
    echo "Retrying package installation (using Arch extra mirror for ntfs-3g if CachyOS mirror hiccuped)..."
    RETRY_PKGS=(scrcpy android-tools okular 7zip extra/ntfs-3g sshfs steam gamemode mangohud)
    pacman -Si lib32-gamemode >/dev/null 2>&1 && RETRY_PKGS+=(lib32-gamemode)
    pacman -S --needed --noconfirm "${RETRY_PKGS[@]}"
fi

echo "[2/3] Configuring ThinkPad Battery Care (75% start / 85% stop, persistent across reboots)..."
if [ -e /sys/class/power_supply/BAT0/charge_control_end_threshold ]; then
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
else
    echo "      No ThinkPad BAT0 charge threshold sysfs detected; skipping Battery Care."
    echo "[3/3] Done!"
fi
