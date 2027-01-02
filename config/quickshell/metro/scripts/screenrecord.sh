#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-toggle}"
MODE="${2:-screen}"
CUSTOM_GEOM="${3:-}"
PID_FILE="/tmp/metro-wf-recorder.pid"
OUT_DIR="$HOME/Videos/Recordings"

is_running() {
    [ -f "$PID_FILE" ] || return 1
    local pid
    pid="$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)"
    [ -n "$pid" ] && [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null && \
        [ "$(cat "/proc/$pid/comm" 2>/dev/null || true)" = "wf-recorder" ]
}

stop_rec() {
    if is_running; then
        local pid
        pid=$(cat "$PID_FILE")
        kill -INT "$pid" 2>/dev/null || true
        for _ in $(seq 1 40); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.1
        done
    fi
    rm -f "$PID_FILE"
    qs ipc -c metro call metro setRecording false >/dev/null 2>&1 || true
    notify-send "Screen Record" "Video saved to Videos/Recordings"
}

if [ "$ACTION" = "stop" ] || { [ "$ACTION" = "toggle" ] && is_running; }; then
    stop_rec
    exit 0
fi

if is_running; then
    exit 0
fi

if ! command -v wf-recorder >/dev/null 2>&1; then
    notify-send "Screen Record" "wf-recorder is not installed"
    exit 1
fi

mkdir -p "$OUT_DIR"
OUT_FILE="$OUT_DIR/rec-$(date +%Y%m%d-%H%M%S).mp4"

sleep 0.22

ARGS=(
    -f "$OUT_FILE"
    -c libx264
    -x yuv420p
    -F "crop=trunc(iw/2)*2:trunc(ih/2)*2,scale=in_range=full:out_range=limited:out_color_matrix=bt709"
    -p crf=20
    -p preset=veryfast
    -p color_range=tv
    -p colorspace=bt709
    -p color_primaries=bt709
    -p color_trc=bt709
)
if [ "$MODE" = "area" ]; then
    if [ -n "$CUSTOM_GEOM" ]; then
        GEOM="$CUSTOM_GEOM"
    else
        GEOM=$(slurp -d -c "#e51400ff" -b "#00000055" -w 2 || true)
        [ -z "$GEOM" ] && exit 0
    fi
    ARGS+=(-g "$GEOM")
fi

# Rekam audio output sistem (PipeWire/Pulse monitor) jika tersedia
MON_DEV=$(pactl get-default-sink 2>/dev/null || true)
if [ -n "$MON_DEV" ]; then
    ARGS+=("--audio=${MON_DEV}.monitor")
fi

wf-recorder "${ARGS[@]}" >/tmp/metro-wf-recorder.log 2>&1 &
REC_PID=$!
echo "$REC_PID" > "$PID_FILE"
trap 'kill -INT "$REC_PID" 2>/dev/null || true' INT TERM HUP
qs ipc -c metro call metro setRecording true >/dev/null 2>&1 || true
notify-send "Screen Record" "Screen recording started"

wait "$REC_PID" || true
if [ ! -f "$PID_FILE" ] || [ "$(tr -d '[:space:]' < "$PID_FILE" 2>/dev/null || true)" = "$REC_PID" ]; then
    rm -f "$PID_FILE"
    qs ipc -c metro call metro setRecording false >/dev/null 2>&1 || true
fi
