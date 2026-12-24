#!/usr/bin/env python3
"""
Display & Presentation Switcher Helper for Metro Shell (Hyprland + PipeWire).
Subcommands:
  status                    -> JSON with monitors, active mode, and HDMI vs Laptop audio sinks
  apply <mode> [ext_name]   -> Applies mirror | extend-right | extend-left | external | laptop safely
  recover-internal          -> Guarantees eDP-1 is re-enabled if HDMI cable is unplugged while in external-only mode
  set-audio <sink_name>     -> Switches PipeWire default audio sink (e.g. Laptop vs HDMI projector)
"""
import json
import subprocess
import sys
import time


def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def run_cmd(args, timeout=5):
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return r.returncode, (r.stdout or ""), (r.stderr or "")
    except Exception as e:
        return 1, "", str(e)


def get_monitors():
    rc, out, _ = run_cmd(["hyprctl", "monitors", "all", "-j"], timeout=4)
    if rc != 0 or not out.strip():
        return []
    try:
        data = json.loads(out)
        return data if isinstance(data, list) else []
    except Exception:
        return []


def classify_monitors(mons):
    internal = None
    externals = []
    for m in mons:
        name = str(m.get("name") or "")
        if not name:
            continue
        if name.startswith("eDP"):
            internal = m
        else:
            externals.append(m)
    if internal is None and mons:
        internal = mons[0]
        externals = mons[1:]
    return internal, externals


def detect_mode(internal, externals):
    if not externals:
        return "laptop"
    ext = externals[0]
    ext_disabled = bool(ext.get("disabled", False))
    int_disabled = bool(internal.get("disabled", False)) if internal else False
    if ext_disabled:
        return "laptop"
    if int_disabled:
        return "external"
    mirror_of = str(ext.get("mirrorOf") or "").strip().lower()
    if mirror_of and mirror_of != "none":
        return "mirror"
    ext_x = int(ext.get("x", 0) or 0)
    int_x = int(internal.get("x", 0) or 0) if internal else 0
    if ext_x < int_x:
        return "extend-left"
    return "extend-right"


def get_audio_options():
    """Return compact list of output sinks (useful for switching Laptop Speakers vs HDMI Audio)."""
    rc_def, out_def, _ = run_cmd(["pactl", "get-default-sink"], timeout=2)
    default_sink = out_def.strip() if rc_def == 0 else ""

    rc, out, _ = run_cmd(["pactl", "list", "sinks"], timeout=3)
    if rc != 0 or not out:
        return [], False

    sinks = []
    cur = {}
    for raw in out.splitlines():
        ln = raw.strip()
        if ln.startswith("Sink #"):
            if cur.get("name"):
                sinks.append(cur)
            cur = {"name": "", "desc": "", "isHdmi": False, "active": False}
        elif ln.startswith("Name:"):
            nm = ln.split(":", 1)[1].strip()
            cur["name"] = nm
            cur["active"] = (nm == default_sink)
            if "hdmi" in nm.lower() or "displayport" in nm.lower():
                cur["isHdmi"] = True
        elif ln.startswith("Description:"):
            desc = ln.split(":", 1)[1].strip()
            cur["desc"] = desc
            if "hdmi" in desc.lower() or "displayport" in desc.lower():
                cur["isHdmi"] = True
    if cur.get("name"):
        sinks.append(cur)

    has_hdmi = any(s["isHdmi"] for s in sinks)
    # Keep short friendly labels
    for s in sinks:
        low = (s["name"] + " " + s["desc"]).lower()
        if s["isHdmi"]:
            s["shortLabel"] = "HDMI / Projector"
        elif "bluez" in low:
            s["shortLabel"] = s["desc"] or "Bluetooth"
        elif "analog" in low or "built-in" in low or "speaker" in low:
            s["shortLabel"] = "Laptop Speakers"
        else:
            s["shortLabel"] = s["desc"] or s["name"]
    return sinks, has_hdmi


def cmd_status():
    mons = get_monitors()
    internal, externals = classify_monitors(mons)
    mode = detect_mode(internal, externals)
    sinks, has_hdmi_audio = get_audio_options()

    def fmt_mon(m):
        if not m:
            return None
        w = int(m.get("width", 0) or 0)
        h = int(m.get("height", 0) or 0)
        hz = round(float(m.get("refreshRate", 60) or 60))
        desc = str(m.get("description") or m.get("model") or m.get("name") or "")
        return {
            "name": str(m.get("name") or ""),
            "desc": desc,
            "res": f"{w}x{h}@{hz}Hz" if w > 0 else "",
            "disabled": bool(m.get("disabled", False)),
            "mirrorOf": str(m.get("mirrorOf") or "none"),
        }

    emit({
        "ok": True,
        "hasExternal": len(externals) > 0,
        "mode": mode,
        "internal": fmt_mon(internal),
        "externals": [fmt_mon(e) for e in externals],
        "sinks": sinks,
        "hasHdmiAudio": has_hdmi_audio,
    })


def set_monitor(output, mode=None, position=None, scale=None, mirror=None, disabled=False):
    fields = [f"output = {json.dumps(str(output))}"]
    if disabled:
        fields.append("disabled = true")
    else:
        if mode is not None:
            fields.append(f"mode = {json.dumps(str(mode))}")
        if position is not None:
            fields.append(f"position = {json.dumps(str(position))}")
        if scale is not None:
            if isinstance(scale, (int, float)):
                fields.append(f"scale = {scale}")
            else:
                fields.append(f"scale = {json.dumps(str(scale))}")
        if mirror is not None:
            fields.append(f"mirror = {json.dumps(str(mirror))}")
    lua = "hl.monitor({ " + ", ".join(fields) + " })"
    rc, out, err = run_cmd(["hyprctl", "eval", lua], timeout=4)
    if rc == 0 and out.strip() != "ok":
        return 1, out, (err or out).strip()
    return rc, out, err


def cmd_apply(mode, target_ext=""):
    mons = get_monitors()
    internal, externals = classify_monitors(mons)
    int_name = str(internal.get("name")) if internal else "eDP-1"

    ext = None
    if target_ext:
        for e in externals:
            if str(e.get("name")) == target_ext:
                ext = e
                break
    if ext is None and externals:
        ext = externals[0]

    if mode == "laptop":
        set_monitor(int_name, mode="preferred", position="0x0", scale=1)
        time.sleep(0.12)
        for e in externals:
            ename = str(e.get("name") or "")
            if ename:
                set_monitor(ename, disabled=True)
        emit({"ok": True, "mode": "laptop", "message": "Laptop screen only"})
        return

    if not ext:
        set_monitor(int_name, mode="preferred", position="0x0", scale=1)
        emit({"ok": False, "mode": "laptop", "message": "No external HDMI / DisplayPort connected"})
        return

    ext_name = str(ext.get("name"))

    if mode == "mirror":
        set_monitor(int_name, mode="preferred", position="0x0", scale=1)
        time.sleep(0.1)
        rc, _, err = set_monitor(ext_name, mode="preferred", position="auto", scale=1, mirror=int_name)
        if rc == 0:
            emit({"ok": True, "mode": "mirror", "message": f"Duplicate (Mirror) on {ext_name}"})
        else:
            emit({"ok": False, "message": err.strip() or "Failed to set mirror mode"})
    elif mode == "extend-right":
        set_monitor(int_name, mode="preferred", position="0x0", scale=1)
        time.sleep(0.1)
        rc, _, err = set_monitor(ext_name, mode="preferred", position="auto-right", scale=1)
        if rc == 0:
            emit({"ok": True, "mode": "extend-right", "message": f"Extend Right ({ext_name})"})
        else:
            emit({"ok": False, "message": err.strip() or "Failed to extend display"})
    elif mode == "extend-left":
        set_monitor(int_name, mode="preferred", position="0x0", scale=1)
        time.sleep(0.1)
        rc, _, err = set_monitor(ext_name, mode="preferred", position="auto-left", scale=1)
        if rc == 0:
            emit({"ok": True, "mode": "extend-left", "message": f"Extend Left ({ext_name})"})
        else:
            emit({"ok": False, "message": err.strip() or "Failed to extend display"})
    elif mode == "external":
        # ALWAYS enable external monitor BEFORE disabling internal laptop display!
        rc, _, err = set_monitor(ext_name, mode="preferred", position="0x0", scale=1)
        if rc != 0:
            emit({"ok": False, "message": err.strip() or "Failed to activate external display"})
            return
        time.sleep(0.18)
        set_monitor(int_name, disabled=True)
        emit({"ok": True, "mode": "external", "message": f"Second screen only ({ext_name})"})
    else:
        emit({"ok": False, "message": f"Unknown mode: {mode}"})


def cmd_recover_internal():
    mons = get_monitors()
    internal, externals = classify_monitors(mons)
    int_name = str(internal.get("name")) if internal else "eDP-1"
    if not externals and internal and bool(internal.get("disabled", False)):
        rc, _, err = set_monitor(int_name, mode="preferred", position="0x0", scale=1)
        if rc == 0:
            emit({"ok": True, "recovered": True, "message": "Laptop display restored"})
        else:
            emit({"ok": False, "recovered": False, "message": err.strip() or "Failed to restore display"})
    else:
        emit({"ok": True, "recovered": False})


def cmd_set_audio(sink_name):
    rc, _, err = run_cmd(["pactl", "set-default-sink", sink_name], timeout=3)
    if rc == 0:
        emit({"ok": True, "message": "Audio output switched"})
    else:
        emit({"ok": False, "message": err.strip() or "Failed to switch audio output"})


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "status"
    if action == "status":
        cmd_status()
    elif action == "apply" and len(sys.argv) > 2:
        ext = sys.argv[3] if len(sys.argv) > 3 else ""
        cmd_apply(sys.argv[2], ext)
    elif action == "recover-internal":
        cmd_recover_internal()
    elif action == "set-audio" and len(sys.argv) > 2:
        cmd_set_audio(sys.argv[2])
    else:
        emit({"ok": False, "message": "Unknown command"})
        sys.exit(1)


if __name__ == "__main__":
    main()
