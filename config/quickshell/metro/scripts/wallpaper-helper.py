#!/usr/bin/env python3
"""
Lightweight desktop wallpaper gallery & file-picker helper for Metro Shell.
Actions:
  list -> JSON array of { path, name } from ~/Pictures/Wallpapers and ~/Pictures
  pick -> Opens kdialog file chooser and applies selection via Quickshell IPC
"""
import json
import os
import subprocess
import sys

EXTS = {".png", ".jpg", ".jpeg", ".webp", ".bmp"}
WALL_DIR = os.path.expanduser("~/Pictures/Wallpapers")
PIC_DIR = os.path.expanduser("~/Pictures")


def list_wallpapers():
    os.makedirs(WALL_DIR, exist_ok=True)
    seen = set()
    items = []

    def scan_dir(d):
        if not os.path.isdir(d):
            return
        try:
            for fn in os.listdir(d):
                full = os.path.join(d, fn)
                if not os.path.isfile(full):
                    continue
                ext = os.path.splitext(fn)[1].lower()
                if ext not in EXTS:
                    continue
                abs_p = os.path.abspath(full)
                if abs_p in seen:
                    continue
                seen.add(abs_p)
                try:
                    mt = os.path.getmtime(abs_p)
                except OSError:
                    mt = 0
                items.append({"path": abs_p, "name": fn, "mtime": mt})
        except OSError:
            pass

    scan_dir(WALL_DIR)
    scan_dir(PIC_DIR)
    items.sort(key=lambda x: x["mtime"], reverse=True)
    return [{"path": x["path"], "name": x["name"]} for x in items[:30]]


def pick_wallpaper():
    os.makedirs(WALL_DIR, exist_ok=True)
    start_dir = WALL_DIR if any(os.scandir(WALL_DIR)) else PIC_DIR
    chosen = ""
    try:
        r = subprocess.run(
            [
                "kdialog",
                "--title", "Choose Workspace Wallpaper",
                "--getopenfilename", start_dir,
                "Images (*.png *.jpg *.jpeg *.webp *.bmp)",
            ],
            capture_output=True,
            text=True,
            timeout=300,
        )
        if r.returncode == 0:
            chosen = r.stdout.strip()
    except Exception:
        chosen = ""

    if chosen and os.path.isfile(chosen):
        subprocess.run(
            ["qs", "ipc", "-c", "metro", "call", "metro", "setWallpaper", chosen],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "list"
    if action == "list":
        print(json.dumps(list_wallpapers(), ensure_ascii=False))
    elif action == "pick":
        pick_wallpaper()


if __name__ == "__main__":
    main()
