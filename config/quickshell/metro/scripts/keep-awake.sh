#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-status}"

is_idle_running() {
    pgrep -x hypridle >/dev/null 2>&1
}

case "$ACTION" in
    status)
        if is_idle_running; then
            echo "off"
        else
            echo "on"
        fi
        ;;
    on)
        pkill -x hypridle 2>/dev/null || true
        echo "on"
        ;;
    off)
        if ! is_idle_running; then
            nohup hypridle >/dev/null 2>&1 </dev/null &
        fi
        echo "off"
        ;;
    toggle)
        if is_idle_running; then
            pkill -x hypridle 2>/dev/null || true
            echo "on"
        else
            nohup hypridle >/dev/null 2>&1 </dev/null &
            echo "off"
        fi
        ;;
    *)
        exit 1
        ;;
esac
