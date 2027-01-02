#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-status}"
MY_UID="$(id -u)"

is_idle_running() {
    pgrep -u "$MY_UID" -x hypridle >/dev/null 2>&1
}

stop_idle() {
    pkill -u "$MY_UID" -x hypridle 2>/dev/null || true
    for _ in $(seq 1 10); do
        is_idle_running || return 0
        sleep 0.05
    done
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
        stop_idle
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
            stop_idle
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
