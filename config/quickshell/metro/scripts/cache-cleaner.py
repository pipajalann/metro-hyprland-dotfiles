#!/usr/bin/env python3
"""
Metro Safe Cache Cleaner (STRICT WHITELIST ONLY).
NEVER touches Documents, Downloads, Pictures, ~/.config, ~/.local, browser profiles/cookies, or SSH/GPG keys.
Targets ONLY:
  1. /var/cache/pacman/pkg  -> paccache -rk2 (keeps 2 latest versions for rollback) + paccache -ruk0 (uninstalled only)
  2. /var/log/journal       -> journalctl --vacuum-size=150M
  3. ~/.cache/paru/clone/*/*.pkg.tar.* and ~/.cache/yay/*/*.pkg.tar.* (compiled AUR package archives ONLY)
  4. ~/.cache/thumbnails/*  (regenerated image thumbnails ONLY)
"""
import glob
import json
import os
import re
import subprocess
import sys

HOME = os.path.expanduser("~")
CACHE_ROOT = os.path.realpath(os.path.join(HOME, ".cache"))
THUMB_DIR = os.path.realpath(os.path.join(CACHE_ROOT, "thumbnails"))
AUR_DIRS = [
    os.path.realpath(os.path.join(CACHE_ROOT, "paru", "clone")),
    os.path.realpath(os.path.join(CACHE_ROOT, "yay")),
]
SYSTEM_HELPER = "/usr/local/bin/metro-cache-clean"
JOURNAL_LIMIT_BYTES = 150 * 1024 * 1024


def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def parse_size_str(val_str, unit_str):
    v = float(val_str)
    u = unit_str.lower()
    mult = {
        "b": 1,
        "kib": 1024, "kb": 1000, "k": 1024,
        "mib": 1024**2, "mb": 1000**2, "m": 1024**2,
        "gib": 1024**3, "gb": 1000**3, "g": 1024**3,
        "tib": 1024**4, "tb": 1000**4, "t": 1024**4,
    }.get(u, 1)
    return int(round(v * mult))


def paccache_reclaimable():
    total = 0
    for args in (["paccache", "-dk2"], ["paccache", "-duk0"]):
        try:
            r = subprocess.run(args, capture_output=True, text=True, timeout=6)
            out = (r.stdout or "") + "\n" + (r.stderr or "")
            m = re.search(r"disk space saved:\s*([0-9.]+)\s*([A-Za-z]+)", out)
            if m:
                total += parse_size_str(m.group(1), m.group(2))
        except Exception:
            pass
    return total


def dir_size(path):
    if not os.path.isdir(path):
        return 0
    try:
        r = subprocess.run(["du", "-sb", path], capture_output=True, text=True, timeout=5)
        if r.returncode == 0 and r.stdout:
            return int(r.stdout.split()[0])
    except Exception:
        pass
    return 0


def list_safe_aur_archives():
    files = []
    for base in AUR_DIRS:
        if not os.path.isdir(base):
            continue
        if not base.startswith(CACHE_ROOT + os.sep):
            continue
        for pat in ("*/*.pkg.tar.*", "*/*.pkg.tar"):
            for p in glob.glob(os.path.join(base, pat)):
                if os.path.islink(p) or not os.path.isfile(p):
                    continue
                rp = os.path.realpath(p)
                if rp.startswith(base + os.sep):
                    files.append(rp)
    return files


def list_safe_thumbnails():
    files = []
    if not os.path.isdir(THUMB_DIR) or not THUMB_DIR.startswith(CACHE_ROOT + os.sep):
        return files
    for root_dir, _dirs, filenames in os.walk(THUMB_DIR, followlinks=False):
        rroot = os.path.realpath(root_dir)
        if not (rroot == THUMB_DIR or rroot.startswith(THUMB_DIR + os.sep)):
            continue
        for fn in filenames:
            fp = os.path.join(root_dir, fn)
            if os.path.islink(fp) or not os.path.isfile(fp):
                continue
            files.append(fp)
    return files


def sum_files(paths):
    total = 0
    for p in paths:
        try:
            total += os.path.getsize(p)
        except OSError:
            pass
    return total


def auto_clean_enabled():
    try:
        r = subprocess.run(["systemctl", "is-enabled", "paccache.timer"], capture_output=True, text=True, timeout=3)
        return r.returncode == 0 and "enabled" in (r.stdout or "").lower()
    except Exception:
        return False


def cmd_status():
    pac_total = dir_size("/var/cache/pacman/pkg")
    pac_reclaim = paccache_reclaimable()
    jrn_total = dir_size("/var/log/journal")
    jrn_reclaim = max(0, jrn_total - JOURNAL_LIMIT_BYTES)
    aur_bytes = sum_files(list_safe_aur_archives())
    thumb_bytes = sum_files(list_safe_thumbnails())
    total_reclaim = pac_reclaim + jrn_reclaim + aur_bytes + thumb_bytes
    emit({
        "ok": True,
        "pacmanTotal": pac_total,
        "pacmanReclaim": pac_reclaim,
        "journalTotal": jrn_total,
        "journalReclaim": jrn_reclaim,
        "aurReclaim": aur_bytes,
        "thumbReclaim": thumb_bytes,
        "totalReclaim": total_reclaim,
        "autoEnabled": auto_clean_enabled(),
    })


def clean_user_caches():
    freed_aur = 0
    for p in list_safe_aur_archives():
        try:
            sz = os.path.getsize(p)
            os.remove(p)
            freed_aur += sz
        except OSError:
            pass

    freed_thumb = 0
    for p in list_safe_thumbnails():
        try:
            sz = os.path.getsize(p)
            os.remove(p)
            freed_thumb += sz
        except OSError:
            pass
    return freed_aur, freed_thumb


def sync_user_weekly_timer(enable):
    unit_dir = os.path.join(HOME, ".config", "systemd", "user")
    svc_path = os.path.join(unit_dir, "metro-cache-clean.service")
    tmr_path = os.path.join(unit_dir, "metro-cache-clean.timer")
    script_path = os.path.realpath(__file__)
    if enable:
        os.makedirs(unit_dir, exist_ok=True)
        with open(svc_path, "w", encoding="utf-8") as f:
            f.write(
                "[Unit]\n"
                "Description=Metro Safe User Cache Cleaner (thumbnails + AUR pkg archives)\n\n"
                "[Service]\n"
                "Type=oneshot\n"
                f"ExecStart=/usr/bin/python3 {script_path} clean-user\n"
            )
        with open(tmr_path, "w", encoding="utf-8") as f:
            f.write(
                "[Unit]\n"
                "Description=Weekly Metro Safe User Cache Cleanup\n\n"
                "[Timer]\n"
                "OnCalendar=weekly\n"
                "Persistent=true\n\n"
                "[Install]\n"
                "WantedBy=timers.target\n"
            )
        subprocess.run(["systemctl", "--user", "daemon-reload"], capture_output=True, timeout=5)
        subprocess.run(["systemctl", "--user", "enable", "--now", "metro-cache-clean.timer"], capture_output=True, timeout=5)
    else:
        subprocess.run(["systemctl", "--user", "disable", "--now", "metro-cache-clean.timer"], capture_output=True, timeout=5)


def cmd_clean_all():
    freed_aur, freed_thumb = clean_user_caches()
    freed_pkg = 0
    freed_jrn = 0
    sys_cancelled = False

    need_sys = (paccache_reclaimable() > 0) or (dir_size("/var/log/journal") > JOURNAL_LIMIT_BYTES)
    if need_sys and os.path.isfile(SYSTEM_HELPER):
        try:
            r = subprocess.run(["pkexec", SYSTEM_HELPER, "clean"], capture_output=True, text=True, timeout=120)
            if r.returncode == 0 and r.stdout:
                data = json.loads(r.stdout.strip().splitlines()[-1])
                freed_pkg = int(data.get("freedPkg", 0))
                freed_jrn = int(data.get("freedJournal", 0))
            else:
                sys_cancelled = True
        except Exception:
            sys_cancelled = True

    total = freed_aur + freed_thumb + freed_pkg + freed_jrn
    emit({
        "ok": True,
        "freedTotal": total,
        "freedPkg": freed_pkg,
        "freedJournal": freed_jrn,
        "freedAur": freed_aur,
        "freedThumb": freed_thumb,
        "sysCancelled": sys_cancelled,
    })


def cmd_auto(mode):
    enable = mode == "on"
    if not os.path.isfile(SYSTEM_HELPER):
        emit({"ok": False, "message": "System cleaner helper not installed"})
        return
    r = subprocess.run(
        ["pkexec", SYSTEM_HELPER, "auto-on" if enable else "auto-off"],
        capture_output=True,
        text=True,
        timeout=60,
    )
    if r.returncode != 0:
        emit({"ok": False, "autoEnabled": auto_clean_enabled(), "message": "Cancelled or not authorized"})
        return
    sync_user_weekly_timer(enable)
    emit({"ok": True, "autoEnabled": auto_clean_enabled()})


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "status"
    if cmd == "status":
        cmd_status()
    elif cmd == "clean-user":
        fa, ft = clean_user_caches()
        emit({"ok": True, "freedAur": fa, "freedThumb": ft, "freedTotal": fa + ft})
    elif cmd == "clean":
        cmd_clean_all()
    elif cmd == "auto" and len(sys.argv) > 2:
        cmd_auto(sys.argv[2])
    else:
        emit({"ok": False, "message": "Unknown command"})
        sys.exit(1)
