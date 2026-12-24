#!/usr/bin/env python3
import datetime
import fcntl
import hashlib
import json
import os
import re
import struct
import subprocess
import sys
import time

CACHE_DIR = os.path.expanduser("~/.cache/metro-clipboard")
IMG_DIR = os.path.join(CACHE_DIR, "images")
HISTORY_FILE = os.path.join(CACHE_DIR, "history.json")
LOCK_FILE = os.path.join(CACHE_DIR, ".lock")
PAUSE_FILE = os.path.join(CACHE_DIR, "paused")
MAX_ITEMS = 40
MAX_ITEM_CHARS = 16000
MAX_IMAGE_BYTES = 20 * 1024 * 1024

SECRET_PATTERNS = [
    re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"),
    re.compile(r"\b(?:ghp|gho|ghu|ghs)_[A-Za-z0-9]{20,}\b"),
    re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b"),
    re.compile(r"\bglpat-[A-Za-z0-9_-]{18,}\b"),
    re.compile(r"\bsk-(?:proj-|live-|test-)?[A-Za-z0-9_-]{20,}\b"),
    re.compile(r"\bAIza[0-9A-Za-z_-]{30,}\b"),
    re.compile(r"\bAKIA[0-9A-Z]{16}\b"),
    re.compile(r"\btskey-(?:auth|api|client)-[A-Za-z0-9_-]{10,}\b"),
    re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{15,}\b"),
    re.compile(r"\bnpm_[A-Za-z0-9]{20,}\b"),
    re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"),
    re.compile(r"(?i)\bauthorization:\s*bearer\s+\S{16,}"),
]

URL_RE = re.compile(r"^https?://\S+$", re.I)


def is_paused():
    return os.path.exists(PAUSE_FILE)


def looks_sensitive_text(raw):
    text = raw.strip()
    if not text:
        return False
    for pat in SECRET_PATTERNS:
        if pat.search(text):
            return True
    return False


def is_sensitive_clipboard():
    try:
        r = subprocess.run(
            ["wl-paste", "--list-types"],
            capture_output=True,
            text=True,
            timeout=2,
        )
        if r.returncode == 0 and r.stdout:
            lowered = r.stdout.lower()
            if "x-kde-passwordmanagerhint" in lowered or "x-gnome-privacy-scope" in lowered:
                return True
    except Exception:
        pass
    return False


def png_dimensions(data):
    try:
        if len(data) >= 24 and data[:8] == b"\x89PNG\r\n\x1a\n":
            w, h = struct.unpack(">II", data[16:24])
            if w > 0 and h > 0:
                return w, h
    except Exception:
        pass
    return 0, 0


def sort_pinned_first(items):
    pinned = [it for it in items if bool(it.get("pinned"))]
    unpinned = [it for it in items if not bool(it.get("pinned"))]
    return pinned + unpinned


def load_history():
    try:
        with open(HISTORY_FILE, "r", encoding="utf-8") as f:
            data = json.load(f)
            if isinstance(data, list):
                cleaned = []
                for it in data:
                    if not isinstance(it, dict):
                        continue
                    it["pinned"] = bool(it.get("pinned", False))
                    if it.get("type") == "image":
                        p = it.get("imagePath", "")
                        if p and os.path.isfile(p):
                            cleaned.append(it)
                    else:
                        if "type" not in it:
                            it["type"] = "text"
                        cleaned.append(it)
                return sort_pinned_first(cleaned)
    except Exception:
        pass
    return []


def prune_orphan_images(kept_items):
    if not os.path.isdir(IMG_DIR):
        return
    kept_paths = {
        os.path.abspath(it["imagePath"])
        for it in kept_items
        if it.get("type") == "image" and it.get("imagePath")
    }
    try:
        for fn in os.listdir(IMG_DIR):
            full = os.path.abspath(os.path.join(IMG_DIR, fn))
            if full not in kept_paths:
                try:
                    os.remove(full)
                except OSError:
                    pass
    except OSError:
        pass


def save_history(items):
    os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)
    os.makedirs(IMG_DIR, mode=0o700, exist_ok=True)
    try:
        os.chmod(CACHE_DIR, 0o700)
        os.chmod(IMG_DIR, 0o700)
    except OSError:
        pass
    # Keep ALL pinned items + up to MAX_ITEMS unpinned items so pinned snippets never get evicted
    pinned = [it for it in items if bool(it.get("pinned"))]
    unpinned = [it for it in items if not bool(it.get("pinned"))][:MAX_ITEMS]
    trimmed = pinned + unpinned
    tmp = HISTORY_FILE + ".tmp"
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(trimmed, f, ensure_ascii=False)
    os.replace(tmp, HISTORY_FILE)
    prune_orphan_images(trimmed)


def make_preview(text):
    lines = [ln.strip() for ln in text.strip().splitlines() if ln.strip()]
    joined = " ".join(lines)
    if len(joined) > 140:
        return joined[:140] + "…"
    return joined


def with_history_lock(fn):
    os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)
    with open(LOCK_FILE, "w", encoding="utf-8") as lf:
        fcntl.flock(lf.fileno(), fcntl.LOCK_EX)
        try:
            return fn()
        finally:
            fcntl.flock(lf.fileno(), fcntl.LOCK_UN)


def cmd_store():
    if is_paused():
        return
    raw = sys.stdin.read()
    if not raw or not raw.strip():
        return
    if is_sensitive_clipboard() or looks_sensitive_text(raw):
        return
    if len(raw) > MAX_ITEM_CHARS:
        raw = raw[:MAX_ITEM_CHARS]

    def _op():
        items = load_history()
        was_pinned = any(
            bool(it.get("pinned"))
            for it in items
            if it.get("type", "text") == "text" and it.get("text") == raw
        )
        items = [it for it in items if not (it.get("type", "text") == "text" and it.get("text") == raw)]
        now_str = datetime.datetime.now().strftime("%H:%M")
        items.insert(0, {
            "id": str(int(time.time() * 1000)),
            "type": "text",
            "text": raw,
            "preview": make_preview(raw),
            "time": now_str,
            "pinned": was_pinned,
        })
        save_history(sort_pinned_first(items))

    with_history_lock(_op)


def store_image_bytes(data, label="Image"):
    if not data or len(data) < 32 or len(data) > MAX_IMAGE_BYTES:
        return
    digest = hashlib.sha256(data).hexdigest()[:20]
    os.makedirs(IMG_DIR, mode=0o700, exist_ok=True)

    def _op():
        items = load_history()
        was_pinned = any(
            bool(it.get("pinned"))
            for it in items
            if it.get("type") == "image" and it.get("hash") == digest
        )
        items = [it for it in items if not (it.get("type") == "image" and it.get("hash") == digest)]
        item_id = str(int(time.time() * 1000))
        dest = os.path.join(IMG_DIR, f"img-{item_id}-{digest[:8]}.png")
        fd = os.open(dest, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        w, h = png_dimensions(data)
        preview = f"{label} ({w}×{h})" if (w > 0 and h > 0) else label
        now_str = datetime.datetime.now().strftime("%H:%M")
        items.insert(0, {
            "id": item_id,
            "type": "image",
            "imagePath": dest,
            "hash": digest,
            "text": "",
            "preview": preview,
            "time": now_str,
            "pinned": was_pinned,
        })
        save_history(sort_pinned_first(items))

    with_history_lock(_op)


def cmd_store_image(path):
    if is_paused() or not path or not os.path.isfile(path):
        return
    try:
        with open(path, "rb") as f:
            data = f.read(MAX_IMAGE_BYTES + 1)
        if len(data) <= MAX_IMAGE_BYTES:
            store_image_bytes(data, label="Screenshot")
    except Exception:
        pass


def cmd_store_image_stdin():
    if is_paused() or is_sensitive_clipboard():
        return
    try:
        data = sys.stdin.buffer.read(MAX_IMAGE_BYTES + 1)
        if len(data) <= MAX_IMAGE_BYTES:
            store_image_bytes(data, label="Image")
    except Exception:
        pass


def cmd_list():
    print(json.dumps(load_history(), ensure_ascii=False))


def cmd_copy(item_id):
    items = load_history()
    target = None
    for it in items:
        if str(it.get("id")) == str(item_id):
            target = it
            break
    if target is None:
        return
    if target.get("type") == "image":
        p = target.get("imagePath", "")
        if p and os.path.isfile(p):
            with open(p, "rb") as f:
                data = f.read()
            subprocess.run(["wl-copy", "--type", "image/png"], input=data, check=False)
    else:
        subprocess.run(["wl-copy"], input=target.get("text", "").encode("utf-8"), check=False)


def cmd_toggle_pin(item_id):
    def _op():
        items = load_history()
        new_pin = False
        found = False
        for it in items:
            if str(it.get("id")) == str(item_id):
                new_pin = not bool(it.get("pinned"))
                it["pinned"] = new_pin
                found = True
                break
        if found:
            save_history(sort_pinned_first(items))
        print(json.dumps({"ok": found, "pinned": new_pin}))

    with_history_lock(_op)


def cmd_delete(item_id):
    def _op():
        items = [it for it in load_history() if str(it.get("id")) != str(item_id)]
        save_history(items)

    with_history_lock(_op)


def cmd_qr(item_id):
    items = load_history()
    target = None
    for it in items:
        if str(it.get("id")) == str(item_id):
            target = it
            break
    if target is None or target.get("type") == "image":
        print(json.dumps({"ok": False, "error": "Text item not found"}))
        return
    text = target.get("text", "")
    if not text:
        print(json.dumps({"ok": False, "error": "Empty text"}))
        return
    if len(text) > 1800:
        print(json.dumps({"ok": False, "error": "Text too long for QR (use Send to Phone icon instead)"}))
        return
    nonce = int(time.time() * 1000)
    uid = os.getuid()
    try:
        for fn in os.listdir("/tmp"):
            if fn.startswith(f"metro-qr-{uid}"):
                try:
                    os.remove(os.path.join("/tmp", fn))
                except OSError:
                    pass
    except OSError:
        pass
    qr_path = f"/tmp/metro-qr-{uid}-{nonce}.png"
    r = subprocess.run(
        ["qrencode", "-t", "PNG", "-s", "10", "-m", "2", "-l", "M", "-o", qr_path],
        input=text.encode("utf-8"),
        capture_output=True,
        timeout=4,
    )
    if r.returncode != 0 or not os.path.isfile(qr_path):
        print(json.dumps({"ok": False, "error": "Failed to generate QR"}))
        return
    try:
        os.chmod(qr_path, 0o600)
    except OSError:
        pass
    print(json.dumps({
        "ok": True,
        "itemId": str(item_id),
        "path": qr_path,
        "preview": make_preview(text),
        "nonce": nonce,
    }, ensure_ascii=False))


def get_reachable_phone():
    """Returns (device_id, device_name) of first paired & reachable KDE Connect device, or ('', '')."""
    try:
        r_id = subprocess.run(
            ["kdeconnect-cli", "-a", "--id-only"],
            capture_output=True,
            text=True,
            timeout=3,
        )
        ids = [ln.strip() for ln in (r_id.stdout or "").splitlines() if ln.strip()]
        if not ids:
            return "", ""
        dev_id = ids[0]
        r_nm = subprocess.run(
            ["kdeconnect-cli", "-a", "--name-only"],
            capture_output=True,
            text=True,
            timeout=3,
        )
        names = [ln.strip() for ln in (r_nm.stdout or "").splitlines() if ln.strip()]
        dev_name = names[0] if names else "Phone"
        return dev_id, dev_name
    except Exception:
        return "", ""


def cmd_share_phone(item_id):
    items = load_history()
    target = None
    for it in items:
        if str(it.get("id")) == str(item_id):
            target = it
            break
    if target is None:
        print(json.dumps({"ok": False, "error": "Clipboard item not found"}))
        return

    dev_id, dev_name = get_reachable_phone()
    is_img = target.get("type") == "image"
    text = (target.get("text") or "").strip()

    if not dev_id:
        # Smart fallback: if phone isn't reachable on KDE Connect and item is QR-able text, offer instant QR!
        if not is_img and 0 < len(text) <= 1800:
            print(json.dumps({
                "ok": False,
                "fallbackQr": True,
                "itemId": str(item_id),
                "error": "Phone offline on KDE Connect — opened QR instead",
            }))
        else:
            print(json.dumps({
                "ok": False,
                "fallbackQr": False,
                "error": "No phone connected on KDE Connect",
            }))
        return

    try:
        if is_img:
            p = target.get("imagePath", "")
            if not p or not os.path.isfile(p):
                print(json.dumps({"ok": False, "error": "Image file missing"}))
                return
            r = subprocess.run(
                ["kdeconnect-cli", "-d", dev_id, "--share", p],
                capture_output=True,
                text=True,
                timeout=8,
            )
            if r.returncode == 0:
                print(json.dumps({"ok": True, "message": f"Image sent to {dev_name}"}))
            else:
                print(json.dumps({"ok": False, "error": f"Failed sending image to {dev_name}"}))
            return

        if URL_RE.match(text):
            r = subprocess.run(
                ["kdeconnect-cli", "-d", dev_id, "--share", text],
                capture_output=True,
                text=True,
                timeout=6,
            )
        else:
            r = subprocess.run(
                ["kdeconnect-cli", "-d", dev_id, "--share-text", text],
                capture_output=True,
                text=True,
                timeout=6,
            )
        if r.returncode == 0:
            print(json.dumps({"ok": True, "message": f"Sent to {dev_name}"}))
        else:
            print(json.dumps({"ok": False, "error": f"Failed sending to {dev_name}"}))
    except Exception as e:
        print(json.dumps({"ok": False, "error": str(e)}))


def cmd_clear():
    def _op():
        kept_pinned = [it for it in load_history() if bool(it.get("pinned"))]
        save_history(kept_pinned)
        print(json.dumps({"ok": True, "keptPinned": len(kept_pinned)}))

    with_history_lock(_op)


def cmd_status():
    print(json.dumps({"paused": is_paused()}))


def cmd_toggle_pause():
    os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)
    if is_paused():
        try:
            os.remove(PAUSE_FILE)
        except OSError:
            pass
    else:
        fd = os.open(PAUSE_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("1\n")
    print(json.dumps({"paused": is_paused()}))


if __name__ == "__main__":
    action = sys.argv[1] if len(sys.argv) > 1 else "list"
    if action == "store":
        cmd_store()
    elif action == "store-image" and len(sys.argv) > 2:
        cmd_store_image(sys.argv[2])
    elif action == "store-image-stdin":
        cmd_store_image_stdin()
    elif action == "list":
        cmd_list()
    elif action == "status":
        cmd_status()
    elif action == "toggle-pause":
        cmd_toggle_pause()
    elif action == "copy" and len(sys.argv) > 2:
        cmd_copy(sys.argv[2])
    elif action == "toggle-pin" and len(sys.argv) > 2:
        cmd_toggle_pin(sys.argv[2])
    elif action == "qr" and len(sys.argv) > 2:
        cmd_qr(sys.argv[2])
    elif action == "share-phone" and len(sys.argv) > 2:
        cmd_share_phone(sys.argv[2])
    elif action == "delete" and len(sys.argv) > 2:
        cmd_delete(sys.argv[2])
    elif action == "clear":
        cmd_clear()
