#!/usr/bin/env python3
"""
Metro Scrolling Screenshot Daemon (numpy + Pillow + grim).
Captures a screen region continuously while the user scrolls natively,
automatically detects sticky headers/footers, stitches newly revealed vertical
strips pixel-accurately, and exports on command via stdin.

Stdin commands:
  finish copy
  finish save
  finish edit
  cancel

Stdout: newline-delimited JSON status updates.
"""
import argparse
import io
import json
import os
import select
import subprocess
import sys
import time
from datetime import datetime

import numpy as np
from PIL import Image


MAX_TOTAL_HEIGHT = 25000
CAPTURE_INTERVAL = 0.18
IDLE_DIFF_THRESHOLD = 1.5
MATCH_MAD_THRESHOLD = 9.0
MIN_SCROLL_PX = 10
SCROLLBAR_RIGHT_MARGIN = 20
EDGE_LEFT_MARGIN = 4


def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def to_gray_u8(pil_img):
    # Fast luminance conversion (H, W) uint8
    arr = np.asarray(pil_img.convert("L"), dtype=np.uint8)
    return arr


def detect_sticky_bands(prev_g, curr_g):
    """
    Detect static unchanged top/bottom bars (sticky headers / fixed footers)
    between two frames so they are excluded from overlap matching and never duplicated.
    """
    h, w = prev_g.shape
    x0 = min(EDGE_LEFT_MARGIN, max(0, w // 10))
    x1 = max(x0 + 8, w - SCROLLBAR_RIGHT_MARGIN)
    row_diff = np.abs(
        prev_g[:, x0:x1].astype(np.int16) - curr_g[:, x0:x1].astype(np.int16)
    ).mean(axis=1)

    max_top = int(h * 0.35)
    sticky_top = 0
    while sticky_top < max_top and row_diff[sticky_top] < 2.2:
        sticky_top += 1

    max_bot = int(h * 0.25)
    sticky_bot = 0
    while sticky_bot < max_bot and row_diff[h - 1 - sticky_bot] < 2.2:
        sticky_bot += 1

    # Require a meaningful scrolling viewport (>= 35% of frame height)
    if (h - sticky_top - sticky_bot) < max(40, int(h * 0.35)):
        return 0, 0
    return sticky_top, sticky_bot


def find_vertical_shift(prev_g, curr_g, sticky_top, sticky_bot):
    """
    Find positive downward scroll shift `dy` (in pixels) between prev_g and curr_g
    within the scrolling viewport [sticky_top : h - sticky_bot].

    Returns (best_dy, best_mad) or (0, 999.0) if no confident downward overlap found.
    """
    h, w = prev_g.shape
    v_top = sticky_top
    v_bot = h - sticky_bot
    vh = v_bot - v_top
    if vh < 40:
        return 0, 999.0

    x0 = min(EDGE_LEFT_MARGIN, max(0, w // 10))
    x1 = max(x0 + 8, w - SCROLLBAR_RIGHT_MARGIN)

    # Crop to active scrolling band (exclude scrollbar & sticky chrome)
    p = prev_g[v_top:v_bot, x0:x1].astype(np.int16)
    c = curr_g[v_top:v_bot, x0:x1].astype(np.int16)

    max_shift = int(vh * 0.84)
    if max_shift < MIN_SCROLL_PX:
        return 0, 999.0

    # Downsample horizontally by stride 2 for fast coarse search
    p_ds = p[:, ::2]
    c_ds = c[:, ::2]

    # Pick an anchor strip near the bottom of prev viewport (or middle-bottom)
    # Using anchor at bottom of prev: prev[vh - anchor_h : vh] matches curr[vh - anchor_h - dy : vh - dy]
    # Wait: if user scrolled down by `dy`, content that was at `y` in prev is now at `y - dy` in curr!
    # So prev[dy : vh] matches curr[0 : vh - dy].
    # Anchor strip taken from top of curr: curr[0 : strip_h] matches prev[dy : dy + strip_h]
    # OR anchor strip taken from bottom of prev: prev[vh - strip_h : vh] matches curr[vh - strip_h - dy : vh - dy].
    # Taking anchor from curr[0 : strip_h] is super clean as long as strip_h <= vh - dy!
    # Even better: for each candidate dy, compare overlapping band of height `band_h = min(110, vh - dy)`
    # centered slightly above the bottom edge of overlap (avoids bottom fade/lazy-load glitches).

    best_coarse_dy = 0
    best_coarse_mad = 999.0

    # Coarse step = 2px
    for dy in range(MIN_SCROLL_PX, max_shift + 1, 2):
        ov = vh - dy
        band_h = min(100, ov)
        # Anchor near the top of curr (i.e. prev[dy : dy + band_h] vs curr[0 : band_h])
        # plus if ov >= 160, sample a bit below v_top to avoid subtle header shadows
        off = 8 if ov >= band_h + 16 else 0
        mad = float(np.abs(p_ds[dy + off : dy + off + band_h] - c_ds[off : off + band_h]).mean())
        if mad < best_coarse_mad:
            best_coarse_mad = mad
            best_coarse_dy = dy

    if best_coarse_dy <= 0:
        return 0, 999.0

    # Fine 1px refinement at full horizontal width around best_coarse_dy
    best_dy = best_coarse_dy
    best_mad = 999.0
    lo = max(MIN_SCROLL_PX, best_coarse_dy - 4)
    hi = min(max_shift, best_coarse_dy + 4)

    for dy in range(lo, hi + 1):
        ov = vh - dy
        band_h = min(140, ov)
        off = 8 if ov >= band_h + 16 else 0
        mad = float(np.abs(p[dy + off : dy + off + band_h] - c[off : off + band_h]).mean())
        if mad < best_mad:
            best_mad = mad
            best_dy = dy

    # Guard against dark/flat-background false positives using full-overlap MAD + Normalized Cross-Correlation (NCC)
    ov_full = vh - best_dy
    if ov_full >= 30 and best_mad <= MATCH_MAD_THRESHOLD:
        pa = p[best_dy:vh].astype(np.float32)
        cb = c[0:ov_full].astype(np.float32)
        full_mad = float(np.abs(pa - cb).mean())
        if full_mad > MATCH_MAD_THRESHOLD * 1.35:
            return 0, full_mad
        pa_std = float(pa.std())
        cb_std = float(cb.std())
        if pa_std > 4.0 and cb_std > 4.0:
            a0 = pa - pa.mean()
            b0 = cb - cb.mean()
            denom = float(np.sqrt((a0 * a0).sum() * (b0 * b0).sum()))
            ncc = float((a0 * b0).sum() / denom) if denom > 1e-6 else 0.0
            if ncc < 0.90:
                return 0, 999.0
        best_mad = min(best_mad, full_mad)

    return best_dy, best_mad


class ScrollStitcher:
    def __init__(self, max_height=MAX_TOTAL_HEIGHT):
        self.max_height = max_height
        self.width = 0
        self.frame_height = 0
        self.frames_count = 0
        self.base_img = None       # First full frame (includes top header)
        self.strips = []           # List of newly revealed PIL.Image strips (without sticky footer)
        self.last_img = None       # Most recent accepted full frame (for sticky footer)
        self.last_gray = None      # Grayscale of most recent accepted frame
        self.prev_raw_gray = None  # Grayscale of immediately preceding captured frame
        self.sticky_top = 0
        self.sticky_bot = 0
        self.total_height = 0

    def add_frame(self, pil_img):
        """Process one captured PIL.Image frame. Returns status string: init|idle|ok|too_fast|limit."""
        rgb = pil_img.convert("RGB")
        gray = to_gray_u8(rgb)

        if self.base_img is None:
            self.width, self.frame_height = rgb.size
            self.base_img = rgb
            self.last_img = rgb
            self.last_gray = gray
            self.prev_raw_gray = gray
            self.frames_count = 1
            self.total_height = self.frame_height
            return "init"

        if rgb.size != (self.width, self.frame_height):
            return "idle"

        # Fast check: did the screen change at all since last poll?
        raw_diff = float(np.abs(self.prev_raw_gray.astype(np.int16) - gray.astype(np.int16)).mean())
        self.prev_raw_gray = gray
        if raw_diff < IDLE_DIFF_THRESHOLD:
            return "idle"

        # Also check against last accepted stitched frame (ignores tiny flicker or scrolling back to same spot)
        acc_diff = float(np.abs(self.last_gray.astype(np.int16) - gray.astype(np.int16)).mean())
        if acc_diff < IDLE_DIFF_THRESHOLD:
            return "idle"

        if self.total_height >= self.max_height:
            return "limit"

        st_top, st_bot = detect_sticky_bands(self.last_gray, gray)
        dy, mad = find_vertical_shift(self.last_gray, gray, st_top, st_bot)

        if dy < MIN_SCROLL_PX or mad > MATCH_MAD_THRESHOLD:
            return "too_fast"

        # Lock sticky footer once on the first real scroll step so base/strips/footer stay 100% consistent
        if self.frames_count == 1:
            self.sticky_top = st_top
            self.sticky_bot = st_bot
            if self.sticky_bot > 0:
                self.base_img = self.base_img.crop((0, 0, self.width, self.frame_height - self.sticky_bot))

        use_bot = self.sticky_bot
        v_bot = self.frame_height - use_bot
        strip_top = max(st_top, v_bot - dy)
        strip_bot = v_bot
        strip_h = strip_bot - strip_top
        if strip_h < MIN_SCROLL_PX:
            return "idle"

        # Enforce max height cap
        remaining = self.max_height - self.total_height
        if strip_h > remaining:
            strip_bot = strip_top + remaining
            strip_h = remaining
            if strip_h <= 0:
                return "limit"

        strip = rgb.crop((0, strip_top, self.width, strip_bot))
        self.strips.append(strip)
        self.last_img = rgb
        self.last_gray = gray
        self.frames_count += 1
        self.total_height = self.base_img.size[1] + sum(s.size[1] for s in self.strips) + self.sticky_bot
        return "ok"

    def assemble(self):
        if self.base_img is None:
            return None
        parts = [self.base_img] + self.strips
        if self.frames_count > 1 and self.sticky_bot > 0 and self.last_img is not None:
            footer = self.last_img.crop((0, self.frame_height - self.sticky_bot, self.width, self.frame_height))
            parts.append(footer)

        out_h = sum(p.size[1] for p in parts)
        out_img = Image.new("RGB", (self.width, out_h))
        y = 0
        for p in parts:
            out_img.paste(p, (0, y))
            y += p.size[1]
        return out_img


def capture_region_pil(geom):
    r = subprocess.run(
        ["grim", "-g", geom, "-"],
        capture_output=True,
        timeout=3,
    )
    if r.returncode != 0 or not r.stdout:
        return None
    return Image.open(io.BytesIO(r.stdout))


def copy_to_clipboard(path):
    try:
        with open(path, "rb") as f:
            subprocess.run(["wl-copy", "--type", "image/png"], stdin=f, timeout=4)
    except Exception:
        pass
    try:
        clip_script = os.path.expanduser("~/.config/quickshell/metro/scripts/clip-store.py")
        if os.path.isfile(clip_script):
            subprocess.run(
                ["python3", clip_script, "store-image", path],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=4,
            )
    except Exception:
        pass


def finish_capture(stitcher, action):
    img = stitcher.assemble()
    if img is None:
        emit({"done": True, "ok": False, "action": action, "error": "No frames captured"})
        return

    ts = datetime.now().strftime("%Y%m%d-%H%M%S")
    w, h = img.size

    if action == "save":
        out_dir = os.path.expanduser("~/Pictures/Screenshots")
        os.makedirs(out_dir, exist_ok=True)
        out_path = os.path.join(out_dir, f"scroll-{ts}.png")
        img.save(out_path, format="PNG", compress_level=4)
        copy_to_clipboard(out_path)
        emit({"done": True, "ok": True, "action": "save", "path": out_path, "width": w, "height": h})
        return

    if action == "edit":
        out_path = f"/tmp/metro-edit-scroll-{os.getpid()}-{int(time.time() * 1000)}.png"
        img.save(out_path, format="PNG", compress_level=3)
        emit({"done": True, "ok": True, "action": "edit", "path": out_path, "width": w, "height": h})
        return

    # Default: copy only (zero clutter in ~/Pictures/Screenshots)
    tmp_path = f"/tmp/metro-scroll-copy-{os.getpid()}-{int(time.time() * 1000)}.png"
    try:
        img.save(tmp_path, format="PNG", compress_level=3)
        copy_to_clipboard(tmp_path)
    finally:
        try:
            os.remove(tmp_path)
        except OSError:
            pass
    emit({"done": True, "ok": True, "action": "copy", "path": "", "width": w, "height": h})


def run_daemon(args):
    geom = f"{args.x},{args.y} {args.w}x{args.h}"
    stitcher = ScrollStitcher(max_height=args.max_height)

    # Small grace delay so freeze window is completely unmapped before first grim shot
    time.sleep(0.14)

    first = capture_region_pil(geom)
    if first is None:
        emit({"done": True, "ok": False, "error": "grim capture failed"})
        return
    stitcher.add_frame(first)
    emit({
        "status": "ready",
        "frames": stitcher.frames_count,
        "width": stitcher.width,
        "height": stitcher.total_height,
    })

    next_tick = time.monotonic() + CAPTURE_INTERVAL
    stdin_fd = sys.stdin.fileno()

    while True:
        wait = max(0.01, next_tick - time.monotonic())
        ready, _, _ = select.select([stdin_fd], [], [], wait)
        if ready:
            line = sys.stdin.readline()
            if not line:
                return
            cmd = line.strip().lower()
            if cmd == "cancel":
                emit({"done": True, "ok": False, "action": "cancel"})
                return
            if cmd.startswith("finish"):
                parts = cmd.split()
                action = parts[1] if len(parts) > 1 else "copy"
                # Grab one last frame right before finishing so final scroll position is never missed
                tail = capture_region_pil(geom)
                if tail is not None:
                    stitcher.add_frame(tail)
                finish_capture(stitcher, action)
                return

        now = time.monotonic()
        if now >= next_tick:
            next_tick = now + CAPTURE_INTERVAL
            frame = capture_region_pil(geom)
            if frame is None:
                continue
            st = stitcher.add_frame(frame)
            if st in ("ok", "too_fast", "limit"):
                emit({
                    "status": st,
                    "frames": stitcher.frames_count,
                    "width": stitcher.width,
                    "height": stitcher.total_height,
                })


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--x", type=int, required=True)
    parser.add_argument("--y", type=int, required=True)
    parser.add_argument("--w", type=int, required=True)
    parser.add_argument("--h", type=int, required=True)
    parser.add_argument("--max-height", type=int, default=MAX_TOTAL_HEIGHT)
    args = parser.parse_args()
    run_daemon(args)


if __name__ == "__main__":
    main()
