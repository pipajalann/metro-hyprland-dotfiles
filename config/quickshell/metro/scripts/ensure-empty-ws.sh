#!/bin/sh
# Clear any inherited workspace/startup tokens so Hyprland places the new app on the active empty workspace
unset HL_INITIAL_WORKSPACE_TOKEN XDG_ACTIVATION_TOKEN DESKTOP_STARTUP_ID

WINS=$(hyprctl activeworkspace 2>/dev/null | awk '/windows:/{print $2; exit}')
if [ "${WINS:-0}" -gt 0 ]; then
    hyprctl dispatch 'hl.dsp.focus({ workspace = "empty" })' >/dev/null 2>&1
fi

if [ "$#" -gt 0 ]; then
    exec "$@"
fi
