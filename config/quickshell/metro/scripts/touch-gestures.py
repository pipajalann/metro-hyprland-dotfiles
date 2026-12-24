#!/usr/bin/env python3
"""
Ultra-lightweight zero-dependency touchscreen gesture reader for Metro Shell.
Uses only Python stdlib (os, fcntl, select, struct, json) -> ~5-6 MB RSS, 0.0% idle CPU.
Reads Linux MT Protocol B events directly from ELAN Touchscreen (/dev/input/event*).

Emits single-line JSON events on stdout:
  {"gesture": "edge_taskbar"}        -> 1-finger right-edge swipe left (short)
  {"gesture": "edge_actioncenter"}   -> 1-finger right-edge swipe left (long or bottom-right)
  {"gesture": "two_down"}            -> 2-finger parallel swipe down (open Start)
  {"gesture": "two_up"}              -> 2-finger parallel swipe up (close Start / flyouts)
  {"gesture": "two_left"}            -> 2-finger parallel swipe left (next workspace / Start->Settings)
  {"gesture": "two_right"}           -> 2-finger parallel swipe right (prev workspace / Settings->Start)
"""
import errno
import fcntl
import json
import math
import os
import select
import signal
import struct
import sys
import time

EV_SYN = 0x00
SYN_REPORT = 0x00
EV_ABS = 0x03

ABS_MT_SLOT = 0x2F
ABS_MT_POSITION_X = 0x35
ABS_MT_POSITION_Y = 0x36
ABS_MT_TRACKING_ID = 0x39

INPUT_EVENT = struct.Struct("qqHHi")  # 24 bytes on x86_64
ABS_INFO = struct.Struct("6i")        # 24 bytes


def eviocgabs(code):
    return (2 << 30) | (24 << 16) | (ord("E") << 8) | (0x40 + code)


LOCK_STATE_FILE = "/tmp/metro-locked-devices.json"


def is_remote_input_locked():
    if not os.path.isfile(LOCK_STATE_FILE):
        return False
    try:
        with open(LOCK_STATE_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict):
            pid = int(data.get("pid") or 0)
            return pid > 0 and os.path.exists(f"/proc/{pid}")
    except Exception:
        pass
    return False


def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def find_touchscreen_device():
    """Find /dev/input/eventX for ELAN Touchscreen (or any direct MT touchscreen)."""
    try:
        with open("/proc/bus/input/devices", "r", encoding="utf-8", errors="ignore") as f:
            blocks = f.read().split("\n\n")
    except OSError:
        return None

    fallback = None
    for blk in blocks:
        name = ""
        handlers = ""
        prop_val = 0
        for ln in blk.splitlines():
            if ln.startswith("N: Name="):
                name = ln.split("=", 1)[1].strip().strip('"')
            elif ln.startswith("H: Handlers="):
                handlers = ln.split("=", 1)[1].strip()
            elif ln.startswith("B: PROP="):
                try:
                    prop_val = int(ln.split("=", 1)[1].strip(), 16)
                except ValueError:
                    prop_val = 0
        ev_tok = ""
        for tok in handlers.split():
            if tok.startswith("event"):
                ev_tok = tok
                break
        if not ev_tok:
            continue
        dev_path = "/dev/input/" + ev_tok
        low = name.lower()
        if "elan touchscreen" in low and "unknown" not in low:
            return dev_path
        if (prop_val & 0x02) and ("touch" in low) and fallback is None:
            fallback = dev_path
    return fallback


def read_abs_range(fd, code, default_max):
    try:
        buf = bytearray(24)
        fcntl.ioctl(fd, eviocgabs(code), buf, True)
        _val, mn, mx, _fuzz, _flat, _res = ABS_INFO.unpack(buf)
        if mx > mn:
            return float(mn), float(mx)
    except OSError:
        pass
    return 0.0, float(default_max)


def run_loop(probe_only=False):
    running = True

    def stop_handler(_sig, _frame):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, stop_handler)
    signal.signal(signal.SIGINT, stop_handler)

    while running:
        dev_path = find_touchscreen_device()
        if not dev_path:
            if probe_only:
                emit({"ok": False, "error": "no touchscreen found"})
                return
            time.sleep(3.0)
            continue

        try:
            fd = os.open(dev_path, os.O_RDONLY | os.O_NONBLOCK)
        except OSError as e:
            if probe_only:
                emit({"ok": False, "device": dev_path, "error": str(e)})
                return
            time.sleep(3.0)
            continue

        min_x, max_x = read_abs_range(fd, ABS_MT_POSITION_X, 32767)
        min_y, max_y = read_abs_range(fd, ABS_MT_POSITION_Y, 32767)
        span_x = max(1.0, max_x - min_x)
        span_y = max(1.0, max_y - min_y)

        if probe_only:
            os.close(fd)
            emit({"ok": True, "device": dev_path, "minX": min_x, "maxX": max_x, "minY": min_y, "maxY": max_y})
            return

        # MT Protocol B tracking state
        cur_slot = 0
        # slot -> {"id": int, "x": float, "y": float}
        active = {}
        max_fingers = 0
        gesture_fired = False
        last_fire_ts = 0.0

        # Snapshot when 1-finger or 2-finger gesture starts
        one_start = None  # (x, y, t)
        two_start = None  # {slot: (x, y)}, t0

        def reset_gesture():
            nonlocal max_fingers, gesture_fired, one_start, two_start
            max_fingers = 0
            gesture_fired = False
            one_start = None
            two_start = None

        def fire(name):
            nonlocal gesture_fired, last_fire_ts
            if is_remote_input_locked():
                gesture_fired = True
                return
            now = time.monotonic()
            if (now - last_fire_ts) < 0.28:
                return
            gesture_fired = True
            last_fire_ts = now
            emit({"gesture": name})

        def evaluate_frame():
            nonlocal max_fingers, one_start, two_start

            n = len(active)
            if n > max_fingers:
                max_fingers = n

            if n == 0:
                # Finger(s) lifted — evaluate final right-edge swipe if not yet fired
                if not gesture_fired and max_fingers == 1 and one_start is not None:
                    sx, sy, lx, ly, t0 = one_start
                    dx = lx - sx
                    dy = ly - sy
                    dt = time.monotonic() - t0
                    if sx >= 0.962 and dx <= -0.045 and abs(dx) > abs(dy) * 1.35 and dt <= 0.75:
                        if dx <= -0.17 or (sy >= 0.72 and dx <= -0.075):
                            fire("edge_actioncenter")
                        else:
                            fire("edge_taskbar")
                reset_gesture()
                return

            if gesture_fired:
                return

            # Track 1-finger right-edge swipe
            if max_fingers == 1 and n == 1:
                pt = next(iter(active.values()))
                if pt["x"] is not None and pt["y"] is not None:
                    nx = (pt["x"] - min_x) / span_x
                    ny = (pt["y"] - min_y) / span_y
                    if one_start is None:
                        one_start = (nx, ny, nx, ny, time.monotonic())
                    else:
                        sx, sy, _lx, _ly, t0 = one_start
                        one_start = (sx, sy, nx, ny, t0)
                        dx = nx - sx
                        dy = ny - sy
                        # Instant trigger on decisive long right-edge swipe -> Action Center
                        if sx >= 0.962 and dx <= -0.19 and abs(dx) > abs(dy) * 1.45:
                            fire("edge_actioncenter")
                return

            # Track 2-finger parallel swipe (anti-pinch!)
            if max_fingers == 2 and n == 2:
                one_start = None
                pts = {}
                for sl, st in active.items():
                    if st["x"] is None or st["y"] is None:
                        return
                    pts[sl] = ((st["x"] - min_x) / span_x, (st["y"] - min_y) / span_y)

                if two_start is None:
                    two_start = (pts, time.monotonic())
                    return

                start_pts, t0 = two_start
                if set(start_pts.keys()) != set(pts.keys()):
                    two_start = (pts, time.monotonic())
                    return

                keys = list(pts.keys())
                s0, s1 = start_pts[keys[0]], start_pts[keys[1]]
                c0, c1 = pts[keys[0]], pts[keys[1]]

                dx0, dy0 = c0[0] - s0[0], c0[1] - s0[1]
                dx1, dy1 = c1[0] - s1[0], c1[1] - s1[1]
                adx = (dx0 + dx1) * 0.5
                ady = (dy0 + dy1) * 0.5
                move_dist = math.hypot(adx, ady)

                if move_dist < 0.085:
                    return

                # Anti-pinch check: distance between the 2 fingers must stay roughly constant,
                # and both fingers must travel in the same direction (positive dot product).
                d_start = math.hypot(s1[0] - s0[0], s1[1] - s0[1])
                d_now = math.hypot(c1[0] - c0[0], c1[1] - c0[1])
                pinch_delta = abs(d_now - d_start)
                if pinch_delta > max(0.055, 0.38 * move_dist):
                    return
                if (dx0 * dx1 + dy0 * dy1) <= 0:
                    return

                dt = time.monotonic() - t0
                if dt > 1.1:
                    return

                if abs(ady) >= abs(adx) * 1.25:
                    if ady >= 0.095:
                        fire("two_down")
                    elif ady <= -0.095:
                        fire("two_up")
                elif abs(adx) >= abs(ady) * 1.25:
                    if adx <= -0.095:
                        fire("two_left")
                    elif adx >= 0.095:
                        fire("two_right")

        try:
            buf = b""
            while running:
                r, _, _ = select.select([fd], [], [], 1.0)
                if not r:
                    continue
                try:
                    chunk = os.read(fd, 24 * 64)
                except OSError as e:
                    if e.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
                        continue
                    break
                if not chunk:
                    break
                buf += chunk
                ev_size = INPUT_EVENT.size
                while len(buf) >= ev_size:
                    _sec, _usec, ev_type, code, value = INPUT_EVENT.unpack_from(buf, 0)
                    buf = buf[ev_size:]

                    if ev_type == EV_ABS:
                        if code == ABS_MT_SLOT:
                            cur_slot = value
                        elif code == ABS_MT_TRACKING_ID:
                            if value == -1:
                                active.pop(cur_slot, None)
                            else:
                                active[cur_slot] = {"id": value, "x": None, "y": None}
                        elif code == ABS_MT_POSITION_X:
                            st = active.get(cur_slot)
                            if st is not None:
                                st["x"] = value
                        elif code == ABS_MT_POSITION_Y:
                            st = active.get(cur_slot)
                            if st is not None:
                                st["y"] = value
                    elif ev_type == EV_SYN and code == SYN_REPORT:
                        evaluate_frame()
        finally:
            try:
                os.close(fd)
            except OSError:
                pass
            if running:
                time.sleep(1.5)


if __name__ == "__main__":
    run_loop(probe_only=("--probe" in sys.argv))
