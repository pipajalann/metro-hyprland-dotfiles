#!/usr/bin/env bash
set -euo pipefail

if ! command -v scrcpy >/dev/null 2>&1; then
    notify-send -a "Phone Mirror" -u critical "scrcpy not installed" "Run ~/.config/quickshell/metro/scripts/setup/setup-daily-essentials.sh to install scrcpy"
    exit 1
fi

if ! command -v adb >/dev/null 2>&1; then
    notify-send -a "Phone Mirror" -u critical "ADB not installed" "Install android-tools first"
    exit 1
fi

# Check for already-authorized ADB device (USB or TCP)
if ! adb devices | awk 'NR>1 && $2=="device" {found=1} END {exit !found}'; then
    notify-send -a "Phone Mirror" -u normal "No ADB phone detected" "Plug in USB cable with USB Debugging enabled"
    exit 1
fi

exec env SDL_VIDEODRIVER=wayland SDL_VIDEO_WAYLAND_PREFER_LIBDECOR=1 scrcpy --window-title="Phone Mirror" --stay-awake --max-fps=60
