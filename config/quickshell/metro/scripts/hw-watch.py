#!/usr/bin/env python3
"""
Ultra-lightweight Hardware Privacy (Mic & Camera) + Removable USB Drive Helper for Metro Shell.
Zero heavy subprocesses when no USB is plugged in or no camera is open.

Subcommands:
  status              -> JSON {micActive, micMuted, micApps, camActive, camApps, usbDrives}
  toggle-mic          -> Toggles default PipeWire source mute and returns JSON {ok, micMuted}
  usb-open <dev>      -> Mounts (if needed) via udisksctl and opens in Dolphin -> JSON {ok, message}
  usb-eject <dev>     -> Flushes writes (`os.sync()`), unmounts all partitions on disk, powers off USB -> JSON {ok, message}
"""
import json
import os
import re
import subprocess
import sys

FRIENDLY_APP_NAMES = {
    "zen": "Zen Browser",
    "zen-bin": "Zen Browser",
    "firefox": "Firefox",
    "chromium": "Chromium",
    "chrome": "Chrome",
    "brave": "Brave",
    "discord": "Discord",
    "vesktop": "Discord",
    "webcord": "Discord",
    "obs": "OBS Studio",
    "telegram-desktop": "Telegram",
    "Telegram": "Telegram",
    "zoom": "Zoom",
    "mpv": "mpv",
    "vlc": "VLC",
    "ffmpeg": "FFmpeg",
    "pw-record": "PipeWire Recorder",
    "wf-recorder": "Screen Recorder",
    "gpu-screen-recorder": "Screen Recorder",
}


def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def run_cmd(args, timeout=8):
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return r.returncode, (r.stdout or ""), (r.stderr or "")
    except Exception as e:
        return 1, "", str(e)


def prettify_app(raw):
    s = (raw or "").strip().strip('"')
    if not s:
        return ""
    base = os.path.basename(s)
    if base in FRIENDLY_APP_NAMES:
        return FRIENDLY_APP_NAMES[base]
    low = base.lower()
    if low in FRIENDLY_APP_NAMES:
        return FRIENDLY_APP_NAMES[low]
    if low.startswith("webrtc"):
        return "Browser (WebRTC)"
    return s


def detect_mic_state():
    """Returns (mic_active: bool, mic_muted: bool, apps: list[str])."""
    mic_muted = False
    rc_m, out_m, _ = run_cmd(["pactl", "get-source-mute", "@DEFAULT_SOURCE@"], timeout=2)
    if rc_m == 0 and "yes" in out_m.lower():
        mic_muted = True

    rc_s, out_s, _ = run_cmd(["pactl", "list", "sources", "short"], timeout=2)
    source_names = {}
    if rc_s == 0:
        for ln in out_s.splitlines():
            parts = ln.split()
            if len(parts) >= 2:
                source_names[parts[0].strip()] = parts[1].strip()

    rc_o, out_o, _ = run_cmd(["pactl", "list", "source-outputs"], timeout=2)
    if rc_o != 0 or "source output #" not in out_o.lower():
        return False, mic_muted, []

    apps = []
    blocks = re.split(r"(?m)^Source Output #\d+", out_o)
    for blk in blocks[1:]:
        m_src = re.search(r"^\s*Source:\s*(\d+)", blk, re.M)
        if m_src:
            sname = source_names.get(m_src.group(1), "")
            # Ignore desktop speaker loopback monitors (audio visualizer, Party Mode, desktop audio recording)
            if sname.endswith(".monitor") or ".monitor" in sname:
                continue

        m_cork = re.search(r"^\s*Corked:\s*(\S+)", blk, re.M)
        if m_cork and m_cork.group(1).strip().lower() == "yes":
            continue

        # Ignore volume-meter peak detectors (e.g. pavucontrol)
        if 'application.id = "org.PulseAudio.pavucontrol"' in blk or 'media.name = "Peak detect"' in blk:
            continue

        app_name = ""
        for key in ("application.name", "application.process.binary", "node.name", "media.name"):
            m_prop = re.search(rf'{re.escape(key)}\s*=\s*"([^"]+)"', blk)
            if m_prop and m_prop.group(1).strip():
                cand = prettify_app(m_prop.group(1))
                if cand and cand.lower() not in ("speech-dispatcher", "speech-dispatcher-dummy"):
                    app_name = cand
                    break
        if not app_name:
            app_name = "App"
        if app_name not in apps:
            apps.append(app_name)

    return len(apps) > 0, mic_muted, apps


def resolve_pipewire_video_clients():
    """If pipewire/wireplumber holds /dev/video*, inspect pw-dump for Stream/Input/Video clients."""
    rc, out, _ = run_cmd(["pw-dump"], timeout=3)
    if rc != 0 or not out:
        return []
    try:
        objs = json.loads(out)
    except Exception:
        return []
    clients = []
    for obj in objs:
        info = obj.get("info") or {}
        props = info.get("props") or {}
        if props.get("media.class") == "Stream/Input/Video":
            name = (
                props.get("application.name")
                or props.get("application.process.binary")
                or props.get("node.name")
                or "Camera App"
            )
            pretty = prettify_app(str(name))
            if pretty and pretty not in clients:
                clients.append(pretty)
    return clients


def detect_camera_apps():
    """Pure /proc scan (0 subprocesses at idle) for open /dev/video* descriptors."""
    try:
        has_video = any(fn.startswith("video") for fn in os.listdir("/dev"))
    except OSError:
        return []
    if not has_video:
        return []

    my_uid = os.getuid()
    apps = []
    saw_pipewire = False

    try:
        pids = [p for p in os.listdir("/proc") if p.isdigit()]
    except OSError:
        return []

    for pid in pids:
        pdir = f"/proc/{pid}"
        try:
            if os.stat(pdir).st_uid != my_uid:
                continue
            fddir = f"{pdir}/fd"
            opens_video = False
            for fd in os.listdir(fddir):
                try:
                    target = os.readlink(f"{fddir}/{fd}")
                    if target.startswith("/dev/video"):
                        opens_video = True
                        break
                except OSError:
                    continue
            if not opens_video:
                continue
            with open(f"{pdir}/comm", "r", encoding="utf-8", errors="ignore") as f:
                comm = f.read().strip()
            # Check if this is Metro's own remote camera stream (already has dedicated CAM badge)
            try:
                with open(f"{pdir}/cmdline", "rb") as cf:
                    cmdline = cf.read().decode("utf-8", errors="ignore")
                if "cam-stream" in cmdline or "remote-control" in cmdline or "mjpeg" in cmdline:
                    continue
            except OSError:
                pass

            if comm in ("pipewire", "wireplumber"):
                saw_pipewire = True
            else:
                pretty = prettify_app(comm) or comm
                if pretty not in apps:
                    apps.append(pretty)
        except OSError:
            continue

    if saw_pipewire and not apps:
        pw_clients = resolve_pipewire_video_clients()
        for c in pw_clients:
            if c not in apps:
                apps.append(c)

    return apps


def has_removable_sysfs_block():
    """0.1ms sysfs check so lsblk is never spawned when no USB/SD card is plugged in."""
    try:
        entries = os.listdir("/sys/block")
    except OSError:
        return False
    for b in entries:
        if b.startswith(("loop", "zram", "ram", "dm-", "nvme")):
            continue
        bpath = f"/sys/block/{b}"
        try:
            with open(f"{bpath}/removable", "r", encoding="utf-8") as f:
                rem = f.read().strip() == "1"
        except OSError:
            rem = False
        try:
            real = os.path.realpath(bpath)
        except OSError:
            real = ""
        if rem or "/usb" in real or b.startswith("mmcblk"):
            return True
    return False


def detect_usb_drives():
    if not has_removable_sysfs_block():
        return []
    rc, out, _ = run_cmd(
        ["lsblk", "-J", "-o", "NAME,PATH,PKNAME,RM,TRAN,TYPE,FSTYPE,LABEL,SIZE,MOUNTPOINTS"],
        timeout=4,
    )
    if rc != 0 or not out:
        return []
    try:
        data = json.loads(out)
    except Exception:
        return []

    drives = []

    def walk(node, parent_disk_path="", parent_is_usb=False, parent_size=""):
        ntype = str(node.get("type") or "")
        path = str(node.get("path") or "")
        name = str(node.get("name") or "")
        if name.startswith(("loop", "zram", "nvme")):
            return
        rm = bool(node.get("rm"))
        tran = str(node.get("tran") or "").lower()
        is_usb = parent_is_usb or rm or tran in ("usb", "mmc")
        disk_path = parent_disk_path or (path if ntype == "disk" else "")
        size = str(node.get("size") or parent_size or "").strip()
        children = node.get("children") or []

        if children:
            for ch in children:
                walk(ch, disk_path, is_usb, size)
            return

        if not is_usb or ntype not in ("part", "disk"):
            return
        fstype = str(node.get("fstype") or "").strip().lower()
        if not fstype or fstype in ("swap", "linux_raid_member"):
            return
        mps = [m for m in (node.get("mountpoints") or []) if m]
        # Never offer to eject root / boot / home partitions even if running off live USB
        if any(m in ("/", "/boot", "/boot/efi", "/home") for m in mps):
            return
        mp = mps[0] if mps else ""
        label = str(node.get("label") or "").strip()
        if not label:
            label = os.path.basename(mp) if mp else f"USB ({name})"
        drives.append(
            {
                "dev": path,
                "disk": disk_path or path,
                "label": label,
                "size": size,
                "fstype": fstype,
                "mountpoint": mp,
                "mounted": bool(mp),
            }
        )

    for top in data.get("blockdevices") or []:
        walk(top)

    return drives


def cmd_status():
    mic_active, mic_muted, mic_apps = detect_mic_state()
    cam_apps = detect_camera_apps()
    usb_drives = detect_usb_drives()
    emit(
        {
            "micActive": mic_active,
            "micMuted": mic_muted,
            "micApps": mic_apps,
            "camActive": len(cam_apps) > 0,
            "camApps": cam_apps,
            "usbDrives": usb_drives,
        }
    )


def cmd_toggle_mic():
    run_cmd(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"], timeout=3)
    _, out_m, _ = run_cmd(["pactl", "get-source-mute", "@DEFAULT_SOURCE@"], timeout=2)
    muted = "yes" in out_m.lower()
    emit({"ok": True, "micMuted": muted})


def cmd_usb_open(target_dev):
    drives = detect_usb_drives()
    match = None
    for d in drives:
        if d["dev"] == target_dev or d["disk"] == target_dev:
            match = d
            break
    if not match:
        emit({"ok": False, "message": "USB drive not found"})
        return

    mp = match["mountpoint"]
    if not mp:
        rc, out, err = run_cmd(["udisksctl", "mount", "-b", match["dev"], "--no-user-interaction"], timeout=12)
        if rc != 0:
            msg = (err or out or "Failed to mount USB drive").strip()
            emit({"ok": False, "message": msg})
            return
        # Re-read mountpoint from lsblk
        for d2 in detect_usb_drives():
            if d2["dev"] == match["dev"] and d2["mountpoint"]:
                mp = d2["mountpoint"]
                break

    if not mp:
        emit({"ok": False, "message": "Mounted, but mount path could not be resolved"})
        return

    subprocess.Popen(
        ["dolphin", mp],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    emit({"ok": True, "message": f"Opened {match['label']}", "mountpoint": mp})


def cmd_usb_eject(target_dev):
    drives = detect_usb_drives()
    disk_path = ""
    label = "USB Drive"
    for d in drives:
        if d["dev"] == target_dev or d["disk"] == target_dev:
            disk_path = d["disk"]
            label = d["label"]
            break
    if not disk_path:
        emit({"ok": False, "message": "USB drive already removed"})
        return

    # 1. Flush all pending filesystem buffers to flash storage first
    try:
        os.sync()
    except Exception:
        pass

    # 2. Unmount every mounted partition belonging to this USB disk
    siblings = [d for d in drives if d["disk"] == disk_path]
    for part in siblings:
        if part["mounted"]:
            rc, out, err = run_cmd(
                ["udisksctl", "unmount", "-b", part["dev"], "--no-user-interaction"],
                timeout=15,
            )
            if rc != 0:
                low = ((out or "") + " " + (err or "")).lower()
                if "busy" in low:
                    emit({"ok": False, "message": f"{label} is busy — close open files first"})
                else:
                    emit({"ok": False, "message": f"Could not unmount {label}"})
                return

    # 3. Power off USB device safely (ignore if card reader doesn't support port power-off)
    run_cmd(["udisksctl", "power-off", "-b", disk_path, "--no-user-interaction"], timeout=10)
    emit({"ok": True, "message": f"Safe to remove {label}"})


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "status"
    if action == "status":
        cmd_status()
    elif action == "toggle-mic":
        cmd_toggle_mic()
    elif action == "usb-open" and len(sys.argv) > 2:
        cmd_usb_open(sys.argv[2])
    elif action == "usb-eject" and len(sys.argv) > 2:
        cmd_usb_eject(sys.argv[2])
    else:
        emit({"ok": False, "message": "Unknown command"})
        sys.exit(1)


if __name__ == "__main__":
    main()
