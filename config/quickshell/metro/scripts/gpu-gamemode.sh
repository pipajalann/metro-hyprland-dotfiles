#!/usr/bin/env bash
set -euo pipefail

# Metro Game Mode Runtime Helper
# - Switches ACPI platform_profile to performance via powerprofilesctl
# - Balances CPU EPP (balance_performance) so CPU threads don't starve shared-TDP Intel iGPU
# - Raises Intel iGPU min/boost clock & 10s rcs0 preempt timeout
# - Engages ThinkPad Active Cooling (level 7 / full-speed >=84C) to defeat false dytc_lapmode=1
# Usage: gpu-gamemode.sh <on|off>

ACTION="${1:-off}"
RUN_USER_DIR="/run/user/$(id -u)"
STATE_FILE="$RUN_USER_DIR/metro-pregame-profile"
EPP_FILE="$RUN_USER_DIR/metro-pregame-epp"
FAN_PID_FILE="$RUN_USER_DIR/metro-fan-keeper.pid"
TP_FAN="/proc/acpi/ibm/fan"

mkdir -p "$RUN_USER_DIR"
exec 9>"$RUN_USER_DIR/metro-gamemode.lock"
flock -w 3 9 || true

find_intel_card() {
    for c in /sys/class/drm/card[0-9]*; do
        if [ -f "$c/gt_min_freq_mhz" ] && [ -f "$c/gt_RPn_freq_mhz" ]; then
            printf '%s\n' "$c"
            return 0
        fi
    done
    return 1
}

stop_fan_keeper() {
    if [ -f "$FAN_PID_FILE" ]; then
        local fpid cmdline
        fpid="$(tr -d '[:space:]' < "$FAN_PID_FILE" 2>/dev/null || true)"
        rm -f "$FAN_PID_FILE" 2>/dev/null || true
        if [ -n "$fpid" ] && [[ "$fpid" =~ ^[0-9]+$ ]] && [ "$fpid" -gt 1 ] && kill -0 "$fpid" 2>/dev/null; then
            cmdline="$(tr '\0' ' ' < "/proc/$fpid/cmdline" 2>/dev/null || true)"
            if [[ "$cmdline" == *"/proc/acpi/ibm/fan"* ]]; then
                kill -TERM -"$fpid" 2>/dev/null || kill -TERM "$fpid" 2>/dev/null || true
            fi
        fi
    fi
    if [ -w "$TP_FAN" ]; then
        printf 'level auto\n' > "$TP_FAN" 2>/dev/null || true
    fi
}

start_fan_keeper() {
    [ -w "$TP_FAN" ] || return 0
    stop_fan_keeper
    printf 'level 7\n' > "$TP_FAN" 2>/dev/null || true
    # Re-poke every 35s to satisfy thinkpad_acpi's 120s safety watchdog (auto-recovers to 'auto' if session crashes)
    setsid bash -c '
        TP_FAN="/proc/acpi/ibm/fan"
        while [ -w "$TP_FAN" ]; do
            TEMP_C=0
            if [ -r /proc/acpi/ibm/thermal ]; then
                TEMP_C="$(awk "{print \$2+0}" /proc/acpi/ibm/thermal 2>/dev/null || echo 0)"
            fi
            if [ "${TEMP_C:-0}" -ge 84 ] 2>/dev/null; then
                printf "level full-speed\n" > "$TP_FAN" 2>/dev/null || true
            else
                printf "level 7\n" > "$TP_FAN" 2>/dev/null || true
            fi
            sleep 35
        done
    ' >/dev/null 2>&1 </dev/null &
    printf '%s\n' "$!" > "$FAN_PID_FILE" 2>/dev/null || true
}

set_cpu_epp() {
    local target="$1"
    for epp in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/energy_performance_preference; do
        [ -w "$epp" ] && printf '%s' "$target" > "$epp" 2>/dev/null || true
    done
}

CARD="$(find_intel_card || true)"

case "$ACTION" in
    on)
        # 1. Save current power profile & EPP once, then switch platform_profile to performance
        if [ ! -f "$EPP_FILE" ] && [ -r /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference ]; then
            cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference > "$EPP_FILE" 2>/dev/null || true
        fi
        if command -v powerprofilesctl >/dev/null 2>&1; then
            if [ ! -f "$STATE_FILE" ]; then
                CUR_PROF="$(powerprofilesctl get 2>/dev/null || echo balanced)"
                printf '%s\n' "$CUR_PROF" > "$STATE_FILE" 2>/dev/null || true
            fi
            powerprofilesctl set performance >/dev/null 2>&1 || true
        fi

        # 2. On Intel iGPU shared-TDP laptops, keep CPU at balance_performance so iGPU gets steady watt headroom
        if [ -n "$CARD" ]; then
            set_cpu_epp "balance_performance"
        fi

        # 3. Raise Intel iGPU floor (750 MHz) & boost ceiling, plus 10s rcs0 timeout
        if [ -n "$CARD" ]; then
            MAX_MHZ="$(cat "$CARD/gt_max_freq_mhz" 2>/dev/null || echo 1100)"
            if [ -w "$CARD/gt_min_freq_mhz" ]; then
                TARGET=750
                if [ "$MAX_MHZ" -lt "$TARGET" ] 2>/dev/null; then
                    TARGET="$MAX_MHZ"
                fi
                printf '%s' "$TARGET" > "$CARD/gt_min_freq_mhz" 2>/dev/null || true
            fi
            if [ -w "$CARD/gt_boost_freq_mhz" ]; then
                printf '%s' "$MAX_MHZ" > "$CARD/gt_boost_freq_mhz" 2>/dev/null || true
            fi
            if [ -w "$CARD/engine/rcs0/preempt_timeout_ms" ]; then
                printf '10000' > "$CARD/engine/rcs0/preempt_timeout_ms" 2>/dev/null || true
            fi
        fi

        # 4. Engage ThinkPad Active Cooling (overrides false lap-detected passive fan curve)
        start_fan_keeper
        ;;
    off)
        # 1. Restore ThinkPad fan to automatic EC curve
        stop_fan_keeper

        # 2. Restore Intel iGPU min clock back to idle RPn (300 MHz) for battery savings
        if [ -n "$CARD" ] && [ -w "$CARD/gt_min_freq_mhz" ]; then
            IDLE_MHZ="$(cat "$CARD/gt_RPn_freq_mhz" 2>/dev/null || echo 300)"
            printf '%s' "$IDLE_MHZ" > "$CARD/gt_min_freq_mhz" 2>/dev/null || true
        fi

        # 3. Restore previous power profile & saved CPU EPP
        if command -v powerprofilesctl >/dev/null 2>&1 && [ -f "$STATE_FILE" ]; then
            PREV_PROF="$(cat "$STATE_FILE" 2>/dev/null || true)"
            rm -f "$STATE_FILE" 2>/dev/null || true
            case "$PREV_PROF" in
                performance|balanced|power-saver)
                    powerprofilesctl set "$PREV_PROF" >/dev/null 2>&1 || true
                    ;;
            esac
        fi
        if [ -f "$EPP_FILE" ]; then
            PREV_EPP="$(tr -d '[:space:]' < "$EPP_FILE" 2>/dev/null || true)"
            rm -f "$EPP_FILE" 2>/dev/null || true
            [ -n "$PREV_EPP" ] && set_cpu_epp "$PREV_EPP"
        fi
        ;;
    *)
        echo "Usage: $0 <on|off>" >&2
        exit 1
        ;;
esac
