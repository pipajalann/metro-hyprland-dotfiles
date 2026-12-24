#!/usr/bin/env python3
import math
import signal
import struct
import subprocess
import sys

NUM_BANDS = 28
FFT_SIZE = 512
HOP_SAMPLES = 512
SAMPLE_RATE = 16000

# Precompute Hann window and bit-reversal / twiddle tables for fast 256-pt radix-2 FFT
HANN = [0.5 * (1.0 - math.cos(2.0 * math.pi * i / (FFT_SIZE - 1))) for i in range(FFT_SIZE)]

BITS = int(math.log2(FFT_SIZE))
BITREV = [0] * FFT_SIZE
for i in range(FFT_SIZE):
    r = 0
    x = i
    for _ in range(BITS):
        r = (r << 1) | (x & 1)
        x >>= 1
    BITREV[i] = r

STAGES = []
size = 2
while size <= FFT_SIZE:
    half = size >> 1
    ang = -2.0 * math.pi / size
    tw = [(math.cos(ang * k), math.sin(ang * k)) for k in range(half)]
    STAGES.append((size, half, tw))
    size <<= 1

# Logarithmic frequency bin ranges across 28 distinct bands (31 Hz -> 7600 Hz)
MIN_BIN = 1
MAX_BIN = FFT_SIZE // 2 - 1
BAND_RANGES = []
prev_end = MIN_BIN
for b in range(NUM_BANDS):
    f1 = MIN_BIN * ((MAX_BIN / MIN_BIN) ** ((b + 1) / NUM_BANDS))
    i0 = prev_end
    i1 = max(i0 + 1, min(MAX_BIN + 1, int(round(f1))))
    prev_end = i1 if i1 < MAX_BIN else MAX_BIN
    # Per-band tilt so vocals & treble stay lively alongside bass
    tilt = 0.85 + (b / NUM_BANDS) * 1.9
    BAND_RANGES.append((i0, i1, tilt))


def fft_magnitudes(samples):
    re = [samples[BITREV[i]] * HANN[BITREV[i]] for i in range(FFT_SIZE)]
    im = [0.0] * FFT_SIZE

    for size, half, tw in STAGES:
        for start in range(0, FFT_SIZE, size):
            for k in range(half):
                wr, wi = tw[k]
                u_idx = start + k
                v_idx = u_idx + half
                vr = re[v_idx]
                vi = im[v_idx]
                tr = wr * vr - wi * vi
                ti = wr * vi + wi * vr
                ur = re[u_idx]
                ui = im[u_idx]
                re[u_idx] = ur + tr
                im[u_idx] = ui + ti
                re[v_idx] = ur - tr
                im[v_idx] = ui - ti

    half_n = FFT_SIZE // 2
    return [math.hypot(re[i], im[i]) for i in range(half_n)]


def get_monitor_source():
    try:
        sink = subprocess.check_output(
            ["pactl", "get-default-sink"], text=True, stderr=subprocess.DEVNULL
        ).strip()
        if sink:
            return sink + ".monitor"
    except Exception:
        pass
    return "@DEFAULT_MONITOR@"


def main():
    monitor = get_monitor_source()
    proc = subprocess.Popen(
        [
            "parec",
            "--device=" + monitor,
            "--rate=" + str(SAMPLE_RATE),
            "--channels=1",
            "--format=s16le",
            "--latency-msec=25",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
    )

    def cleanup(*_):
        try:
            proc.terminate()
        except Exception:
            pass
        sys.exit(0)

    signal.signal(signal.SIGTERM, cleanup)
    signal.signal(signal.SIGINT, cleanup)

    chunk_bytes = HOP_SAMPLES * 2
    smooth = [0.0] * NUM_BANDS
    peak = 0.25

    try:
        while True:
            raw = proc.stdout.read(chunk_bytes)
            if not raw or len(raw) < chunk_bytes:
                break
            ints = struct.unpack("<" + str(HOP_SAMPLES) + "h", raw)
            # Use the latest FFT_SIZE samples normalized to [-1, 1]
            tail = ints[-FFT_SIZE:]
            inv = 1.0 / 32768.0
            samples = [v * inv for v in tail]

            mags = fft_magnitudes(samples)
            raw_bands = []
            frame_max = 0.0
            for i0, i1, tilt in BAND_RANGES:
                s = 0.0
                for j in range(i0, i1):
                    if mags[j] > s:
                        s = mags[j]
                val = math.log1p(s * 5.5 * tilt)
                raw_bands.append(val)
                if val > frame_max:
                    frame_max = val

            # Adaptive gain so quiet melodies and loud drops both fill the tile nicely
            if frame_max > peak:
                peak = peak * 0.6 + frame_max * 0.4
            else:
                peak = max(0.35, peak * 0.992)

            out = []
            for b in range(NUM_BANDS):
                norm = min(1.0, raw_bands[b] / peak)
                target = (norm ** 1.35) * 96.0
                if target > smooth[b]:
                    smooth[b] = smooth[b] * 0.25 + target * 0.75
                else:
                    smooth[b] = smooth[b] * 0.68 + target * 0.32
                out.append(str(int(round(smooth[b]))))

            sys.stdout.write(",".join(out) + "\n")
            sys.stdout.flush()
    except BrokenPipeError:
        pass
    finally:
        try:
            proc.terminate()
        except Exception:
            pass


if __name__ == "__main__":
    main()
