#!/usr/bin/env python3
"""
Extracts 3 rich dominant colors from an MPRIS album art URL (file:// or https://)
for Metro Party Mode's Chill theme. Fast one-shot via ImageMagick.
"""
import colorsys
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request


def hex_to_rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i : i + 2], 16) / 255.0 for i in (0, 2, 4))


def rgb_to_hex(r, g, b):
    return "#{:02x}{:02x}{:02x}".format(
        max(0, min(255, int(round(r * 255)))),
        max(0, min(255, int(round(g * 255)))),
        max(0, min(255, int(round(b * 255)))),
    )


def boost_for_dark_stage(hex_col, min_s=0.45, min_l=0.42, max_l=0.68):
    r, g, b = hex_to_rgb(hex_col)
    h, l, s = colorsys.rgb_to_hls(r, g, b)
    s = max(min_s, min(0.92, s))
    l = max(min_l, min(max_l, l))
    nr, ng, nb = colorsys.hls_to_rgb(h, l, s)
    return rgb_to_hex(nr, ng, nb)


def analogous_palette(base_hex):
    r, g, b = hex_to_rgb(base_hex)
    h, l, s = colorsys.rgb_to_hls(r, g, b)
    p = boost_for_dark_stage(base_hex, 0.55, 0.48, 0.62)
    r2, g2, b2 = colorsys.hls_to_rgb((h + 0.08) % 1.0, max(0.42, min(0.60, l)), max(0.50, s))
    r3, g3, b3 = colorsys.hls_to_rgb((h - 0.08) % 1.0, max(0.36, min(0.54, l)), max(0.45, s))
    return p, rgb_to_hex(r2, g2, b2), rgb_to_hex(r3, g3, b3)


def fetch_art_path(url):
    if not url:
        return None, False
    if url.startswith("file://"):
        p = urllib.parse.unquote(url[7:])
        return (p if os.path.isfile(p) else None), False
    if os.path.isfile(url):
        return url, False
    if url.startswith("http://") or url.startswith("https://"):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "MetroShell/1.0"})
            with urllib.request.urlopen(req, timeout=3) as resp:
                data = resp.read(5 * 1024 * 1024)
            fd, tmp = tempfile.mkstemp(prefix="metro-art-", suffix=".img")
            with os.fdopen(fd, "wb") as f:
                f.write(data)
            return tmp, True
        except Exception:
            return None, False
    return None, False


def extract_colors(img_path, fallback_hex):
    try:
        out = subprocess.check_output(
            [
                "magick",
                img_path + "[0]",
                "-resize", "64x64!",
                "-dither", "None",
                "-colors", "8",
                "-unique-colors",
                "txt:-",
            ],
            text=True,
            stderr=subprocess.DEVNULL,
            timeout=4,
        )
    except Exception:
        return analogous_palette(fallback_hex)

    candidates = []
    for line in out.splitlines():
        m = re.search(r"#([0-9A-Fa-f]{6})", line)
        if not m:
            continue
        hx = "#" + m.group(1).lower()
        r, g, b = hex_to_rgb(hx)
        h, l, s = colorsys.rgb_to_hls(r, g, b)
        # Score richness: prefer vibrant mid-tone album colors over near-black/near-white
        if l < 0.08 or l > 0.94:
            continue
        score = (s * 2.2) + (1.0 - abs(l - 0.5) * 1.4)
        candidates.append((score, h, hx))

    if not candidates:
        return analogous_palette(fallback_hex)

    candidates.sort(key=lambda x: x[0], reverse=True)
    picked = []
    picked_hues = []
    for _score, h, hx in candidates:
        if all(min(abs(h - ph), 1.0 - abs(h - ph)) > 0.07 for ph in picked_hues):
            picked.append(boost_for_dark_stage(hx))
            picked_hues.append(h)
        if len(picked) >= 3:
            break

    if len(picked) == 1:
        p, s2, t3 = analogous_palette(picked[0])
        return p, s2, t3
    if len(picked) == 2:
        _, _, t3 = analogous_palette(picked[0])
        return picked[0], picked[1], t3
    return picked[0], picked[1], picked[2]


def main():
    url = sys.argv[1] if len(sys.argv) > 1 else ""
    fallback = sys.argv[2] if len(sys.argv) > 2 else "#00aba9"
    if not re.match(r"^#[0-9A-Fa-f]{6}$", fallback):
        fallback = "#00aba9"

    img_path, is_tmp = fetch_art_path(url)
    try:
        if img_path:
            p, s, t = extract_colors(img_path, fallback)
        else:
            p, s, t = analogous_palette(fallback)
    finally:
        if is_tmp and img_path and os.path.isfile(img_path):
            try:
                os.remove(img_path)
            except OSError:
                pass

    print(json.dumps({"primary": p, "secondary": s, "tertiary": t}))


if __name__ == "__main__":
    main()
