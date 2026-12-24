#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-area}"
ARG2="${2:-}"
ARG3="${3:-}"

CLIP_SCRIPT="$HOME/.config/quickshell/metro/scripts/clip-store.py"
TMP_FULL=""
TMP_CROP=""
TMP_PREP=""

cleanup() {
    [ -n "$TMP_FULL" ] && [ -f "$TMP_FULL" ] && rm -f "$TMP_FULL" || true
    [ -n "$TMP_CROP" ] && [ -f "$TMP_CROP" ] && rm -f "$TMP_CROP" || true
    [ -n "$TMP_PREP" ] && [ -f "$TMP_PREP" ] && rm -f "$TMP_PREP" || true
}
trap cleanup EXIT

run_ocr_on_file() {
    local SRC="$1"
    local DEL_SRC="${2:-0}"

    if [ ! -f "$SRC" ]; then
        qs ipc -c metro call metro showToast "OCR failed: image not found" >/dev/null 2>&1 || true
        exit 1
    fi

    TMP_PREP="/tmp/metro-ocr-prep-$$-$(date +%s%N).png"
    # Upscale 2x + grayscale for sharper small-font OCR accuracy
    if command -v magick >/dev/null 2>&1; then
        magick "$SRC" -colorspace Gray -resize 200% -sharpen 0x1 "$TMP_PREP" 2>/dev/null || cp "$SRC" "$TMP_PREP"
    else
        cp "$SRC" "$TMP_PREP"
    fi

    local LANGS="eng"
    if tesseract --list-langs 2>/dev/null | grep -qx "ind"; then
        LANGS="ind+eng"
    fi

    local TEXT=""
    TEXT=$(tesseract "$TMP_PREP" stdout -l "$LANGS" --psm 6 2>/dev/null | sed -e 's/[[:space:]]*$//' | awk 'NF{p=1} p' || true)
    # Trim trailing blank lines
    TEXT=$(printf '%s' "$TEXT" | awk '{lines[NR]=$0} END{n=NR; while(n>0 && lines[n]=="") n--; for(i=1;i<=n;i++) print lines[i]}')

    if [ "$DEL_SRC" = "1" ]; then
        rm -f "$SRC" || true
    fi

    if [ -n "$TEXT" ]; then
        printf '%s' "$TEXT" | wl-copy
        printf '%s' "$TEXT" | python3 "$CLIP_SCRIPT" store 2>/dev/null || true
        local CHARS="${#TEXT}"
        qs ipc -c metro call metro showToast "Text copied (${CHARS} chars)" >/dev/null 2>&1 || \
            notify-send -a "OCR" -t 4000 "Text copied" "${CHARS} characters copied to clipboard"
    else
        qs ipc -c metro call metro showToast "No text detected" >/dev/null 2>&1 || \
            notify-send -a "OCR" -t 3500 "OCR" "No text detected in selection"
    fi
}

case "$MODE" in
    area)
        TMP_FULL="/tmp/metro-ocr-full-$$-$(date +%s%N).png"
        grim "$TMP_FULL"
        if qs ipc -c metro call metro openFreezeOcr "$TMP_FULL" >/dev/null 2>&1; then
            TMP_FULL=""
            exit 0
        fi
        SEL=$(slurp -d -f "%x %y %w %h" -c "#00aba9ff" -b "#00000055" -w 2 || true)
        [ -z "$SEL" ] && exit 0
        read -r LX LY LW LH <<< "$SEL"
        [ "${LW:-0}" -le 0 ] || [ "${LH:-0}" -le 0 ] && exit 0
        TMP_CROP="/tmp/metro-ocr-crop-$$-$(date +%s%N).png"
        magick "$TMP_FULL" -crop "${LW}x${LH}+${LX}+${LY}" +repage "$TMP_CROP"
        run_ocr_on_file "$TMP_CROP" 0
        ;;
    file)
        if [ "$ARG3" = "--delete" ]; then
            run_ocr_on_file "$ARG2" 1
        else
            run_ocr_on_file "$ARG2" 0
        fi
        ;;
    *)
        exit 1
        ;;
esac
