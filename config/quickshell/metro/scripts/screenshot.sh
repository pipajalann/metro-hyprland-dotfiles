#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-area}"
DELAY="${2:-0}"

OUT_DIR="$HOME/Pictures/Screenshots"
TMP_FULL=""

cleanup() {
    [ -n "$TMP_FULL" ] && [ -f "$TMP_FULL" ] && rm -f "$TMP_FULL" || true
}
trap cleanup EXIT

if [ "$DELAY" -gt 0 ] 2>/dev/null; then
    sleep "$DELAY"
fi

# If user triggers record shortcut while already recording, stop recording immediately
if [ "$MODE" = "record" ]; then
    PID_FILE="/tmp/metro-wf-recorder.pid"
    if [ -f "$PID_FILE" ]; then
        REC_PID="$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)"
        if [ -n "$REC_PID" ] && [[ "$REC_PID" =~ ^[0-9]+$ ]] && kill -0 "$REC_PID" 2>/dev/null && \
            [ "$(cat "/proc/$REC_PID/comm" 2>/dev/null || true)" = "wf-recorder" ]; then
            "$HOME/.config/quickshell/metro/scripts/screenrecord.sh" stop
            exit 0
        fi
    fi
fi

case "$MODE" in
    area|ocr|translate|record|scroll)
        TMP_FULL="/tmp/metro-ss-$$-$(date +%s%N).png"
        grim "$TMP_FULL"
        if [ "$MODE" = "ocr" ]; then
            IPC_FN="openFreezeOcr"
        elif [ "$MODE" = "translate" ]; then
            IPC_FN="openFreezeTranslate"
        elif [ "$MODE" = "record" ]; then
            IPC_FN="openFreezeRecord"
        elif [ "$MODE" = "scroll" ]; then
            IPC_FN="openFreezeScroll"
        else
            IPC_FN="openFreezeSnip"
        fi
        if qs ipc -c metro call metro "$IPC_FN" "$TMP_FULL" >/dev/null 2>&1; then
            # MetroSnipFreeze owns $TMP_FULL from here and cleans it up on finish/cancel
            TMP_FULL=""
            exit 0
        fi
        exit 1
        ;;
    screen)
        # Fast 1-press Full Screen copy to clipboard + Metro clipboard history (without cluttering Pictures)
        TMP_FULL="/tmp/metro-ss-full-$$-$(date +%s%N).png"
        grim "$TMP_FULL"
        wl-copy --type image/png < "$TMP_FULL"
        "$HOME/.local/bin/metro-core" clip-store store-image "$TMP_FULL" >/dev/null 2>&1 || true
        qs ipc -c metro call metro showToast "Full screen copied to clipboard" >/dev/null 2>&1 || \
            notify-send "Screenshot" "Full screen copied to clipboard"
        ;;
    save-screen)
        mkdir -p "$OUT_DIR"
        OUT_FILE="$OUT_DIR/screenshot-$(date +%Y%m%d-%H%M%S).png"
        grim "$OUT_FILE"
        wl-copy --type image/png < "$OUT_FILE"
        "$HOME/.local/bin/metro-core" clip-store store-image "$OUT_FILE" >/dev/null 2>&1 || true
        qs ipc -c metro call metro showToast "Saved to Pictures/Screenshots" >/dev/null 2>&1 || \
            notify-send "Screenshot" "Saved to Pictures/Screenshots"
        ;;
    *)
        exit 1
        ;;
esac
