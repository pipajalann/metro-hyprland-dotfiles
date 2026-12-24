#!/usr/bin/env bash
set -euo pipefail

if ! command -v hyprpicker >/dev/null 2>&1; then
    qs ipc -c metro call metro showToast "hyprpicker not installed" >/dev/null 2>&1 || true
    exit 1
fi

HEX=$(hyprpicker -f hex 2>/dev/null | tr -d '[:space:]' || true)
[ -z "$HEX" ] && exit 0

printf '%s' "$HEX" | wl-copy
printf '%s' "$HEX" | python3 "$HOME/.config/quickshell/metro/scripts/clip-store.py" store 2>/dev/null || true
qs ipc -c metro call metro showToast "Color copied: $HEX" >/dev/null 2>&1 || \
    notify-send -a "Color Picker" -t 3500 "Color copied" "$HEX"
