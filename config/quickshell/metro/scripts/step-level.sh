#!/usr/bin/env bash
set -euo pipefail

kind="${1:-}"
dir="${2:-}"

snap_step() {
    local cur="$1"
    local d="$2"
    local min_v="$3"
    local max_v="$4"
    local next
    if (( cur % 2 != 0 )); then
        if [ "$d" = "up" ]; then
            next=$(( cur + 1 ))
        else
            next=$(( cur - 1 ))
        fi
    else
        if [ "$d" = "up" ]; then
            next=$(( cur + 2 ))
        else
            next=$(( cur - 2 ))
        fi
    fi
    (( next < min_v )) && next="$min_v"
    (( next > max_v )) && next="$max_v"
    printf '%d' "$next"
}

is_headset_sink() {
    local def_sink
    def_sink="$(pactl get-default-sink 2>/dev/null || true)"
    case "${def_sink,,}" in
        *usb*|*bluez*|*bluetooth*|*headset*|*headphone*)
            return 0
            ;;
    esac
    # Also detect wired 3.5mm headphones plugged into analog jack
    if [ -n "$def_sink" ]; then
        local port
        port="$(pactl list sinks 2>/dev/null | awk -v target="$def_sink" '
            $1 == "Name:" { active = ($2 == target) }
            active && /Active Port:/ { print tolower($0); exit }
        ')"
        case "$port" in
            *headphone*|*headset*)
                return 0
                ;;
        esac
    fi
    return 1
}

if [ "$kind" = "vol" ]; then
    raw="$(wpctl get-volume @DEFAULT_AUDIO_SINK@ 2>/dev/null || echo 'Volume: 0.50')"
    cur="$(awk '{printf "%.0f", $2 * 100}' <<< "$raw")"
    if is_headset_sink; then
        max_vol=150
        limit_val="1.5"
    else
        max_vol=100
        limit_val="1.0"
    fi
    next="$(snap_step "${cur:-0}" "$dir" 0 "$max_vol")"
    wpctl set-volume -l "$limit_val" @DEFAULT_AUDIO_SINK@ "${next}%"
elif [ "$kind" = "bright" ]; then
    cur="$(brightnessctl -m 2>/dev/null | awk -F, '{if ($5 > 0) printf "%.0f", ($3 * 100) / $5; else print 50}')"
    next="$(snap_step "${cur:-50}" "$dir" 2 100)"
    brightnessctl set "${next}%" >/dev/null
    qs ipc -c metro call metro showBrightness "$next" >/dev/null 2>&1 || true
fi
