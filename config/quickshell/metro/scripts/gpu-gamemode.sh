#!/usr/bin/env bash
set -euo pipefail

# Metro Game Mode Runtime Helper (Power Profile + Intel iGPU Min Clock + Preempt Timeout)
# Usage: gpu-gamemode.sh <on|off>

ACTION="${1:-off}"
STATE_FILE="/run/user/$(id -u)/metro-pregame-profile"

find_intel_card() {
    for c in /sys/class/drm/card[0-9]*; do
        if [ -f "$c/gt_min_freq_mhz" ] && [ -f "$c/gt_RPn_freq_mhz" ]; then
            printf '%s\n' "$c"
            return 0
        fi
    done
    return 1
}

CARD="$(find_intel_card || true)"

case "$ACTION" in
    on)
        # 1. Save current power profile once, then switch to performance
        if command -v powerprofilesctl >/dev/null 2>&1; then
            if [ ! -f "$STATE_FILE" ]; then
                CUR_PROF="$(powerprofilesctl get 2>/dev/null || echo balanced)"
                printf '%s\n' "$CUR_PROF" > "$STATE_FILE" 2>/dev/null || true
            fi
            powerprofilesctl set performance >/dev/null 2>&1 || true
        fi

        # 2. Raise Intel iGPU min clock to avoid 300<->1100 MHz stutter & ensure 10s rcs0 timeout
        if [ -n "$CARD" ]; then
            if [ -w "$CARD/gt_min_freq_mhz" ]; then
                MAX_MHZ="$(cat "$CARD/gt_max_freq_mhz" 2>/dev/null || echo 1100)"
                TARGET=850
                if [ "$MAX_MHZ" -lt "$TARGET" ] 2>/dev/null; then
                    TARGET="$MAX_MHZ"
                fi
                printf '%s' "$TARGET" > "$CARD/gt_min_freq_mhz" 2>/dev/null || true
            fi
            if [ -w "$CARD/engine/rcs0/preempt_timeout_ms" ]; then
                printf '10000' > "$CARD/engine/rcs0/preempt_timeout_ms" 2>/dev/null || true
            fi
        fi
        ;;
    off)
        # 1. Restore Intel iGPU min clock back to idle RPn (e.g. 300 MHz) for battery savings
        if [ -n "$CARD" ] && [ -w "$CARD/gt_min_freq_mhz" ]; then
            IDLE_MHZ="$(cat "$CARD/gt_RPn_freq_mhz" 2>/dev/null || echo 300)"
            printf '%s' "$IDLE_MHZ" > "$CARD/gt_min_freq_mhz" 2>/dev/null || true
        fi

        # 2. Restore previous power profile
        if command -v powerprofilesctl >/dev/null 2>&1 && [ -f "$STATE_FILE" ]; then
            PREV_PROF="$(cat "$STATE_FILE" 2>/dev/null || true)"
            rm -f "$STATE_FILE" 2>/dev/null || true
            case "$PREV_PROF" in
                performance|balanced|power-saver)
                    powerprofilesctl set "$PREV_PROF" >/dev/null 2>&1 || true
                    ;;
            esac
        fi
        ;;
    *)
        echo "Usage: $0 <on|off>" >&2
        exit 1
        ;;
esac
