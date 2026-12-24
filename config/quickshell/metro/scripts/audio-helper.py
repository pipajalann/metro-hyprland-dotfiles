#!/usr/bin/env python3
import json
import re
import subprocess
import sys


def run_out(cmd):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=4)
        return r.stdout
    except Exception:
        return ""


def parse_json_out(cmd):
    raw = run_out(cmd)
    if not raw.strip():
        return []
    try:
        data = json.loads(raw)
        return data if isinstance(data, list) else []
    except Exception:
        return []


def extract_vol_percent(vol_obj):
    if not isinstance(vol_obj, dict):
        return 100
    vals = []
    for ch in vol_obj.values():
        if isinstance(ch, dict):
            vp = str(ch.get("value_percent", ""))
            m = re.search(r"(\d+)", vp)
            if m:
                vals.append(int(m.group(1)))
    if not vals:
        return 100
    return max(0, min(100, round(sum(vals) / len(vals))))


def parse_devices(kind, default_name, exclude_monitor=False):
    raw_list = parse_json_out(["pactl", "-f", "json", "list", kind])
    out = []
    for it in raw_list:
        name = str(it.get("name") or "")
        if not name:
            continue
        if exclude_monitor and ".monitor" in name:
            continue
        out.append({
            "index": int(it.get("index", -1)),
            "name": name,
            "desc": str(it.get("description") or name),
            "active": name == default_name,
            "muted": bool(it.get("mute", False)),
        })
    return out


def parse_apps():
    raw_list = parse_json_out(["pactl", "-f", "json", "list", "sink-inputs"])
    out = []
    for it in raw_list:
        props = it.get("properties") or {}
        role = str(props.get("media.role") or "").lower()
        if role == "event":
            continue
        app = (
            props.get("application.name")
            or props.get("application.process.binary")
            or props.get("media.name")
            or "Application"
        )
        app = str(app).strip()
        if app.lower() in ("speech dispatcher", "speech-dispatcher-dummy"):
            continue

        media = str(props.get("media.name") or "").strip()
        if media.lower() in (app.lower(), "audiostream", "playback", "audio stream", "output"):
            media = ""

        icon = str(
            props.get("application.icon_name")
            or props.get("application.process.binary")
            or app.lower()
        ).strip()

        out.append({
            "id": int(it.get("index", -1)),
            "app": app,
            "media": media,
            "icon": icon,
            "percent": extract_vol_percent(it.get("volume")),
            "muted": bool(it.get("mute", False)),
            "corked": bool(it.get("corked", False)),
            "sinkIndex": int(it.get("sink", -1)),
        })

    out.sort(key=lambda x: (1 if x["corked"] else 0, x["app"].lower(), x["id"]))
    return out


def cmd_list():
    def_sink = run_out(["pactl", "get-default-sink"]).strip()
    def_src = run_out(["pactl", "get-default-source"]).strip()
    sinks = parse_devices("sinks", def_sink, exclude_monitor=False)
    sources = parse_devices("sources", def_src, exclude_monitor=True)
    apps = parse_apps()

    mic_muted = False
    mic_vol = 100
    wv = run_out(["wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@"]).strip()
    if wv:
        mic_muted = "[MUTED]" in wv
        for p in wv.split():
            try:
                mic_vol = round(float(p) * 100)
                break
            except ValueError:
                pass

    print(json.dumps({
        "sinks": sinks,
        "sources": sources,
        "apps": apps,
        "micMuted": mic_muted,
        "micPercent": mic_vol,
    }, ensure_ascii=False))


def cmd_set_sink(name):
    subprocess.run(["pactl", "set-default-sink", name], check=False)
    inputs = run_out(["pactl", "list", "short", "sink-inputs"])
    for line in inputs.splitlines():
        cols = line.split()
        if cols:
            subprocess.run(["pactl", "move-sink-input", cols[0], name], check=False)


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "list"
    arg = sys.argv[2] if len(sys.argv) > 2 else ""
    arg2 = sys.argv[3] if len(sys.argv) > 3 else ""

    if action == "list":
        cmd_list()
    elif action == "set-sink" and arg:
        cmd_set_sink(arg)
    elif action == "set-source" and arg:
        subprocess.run(["pactl", "set-default-source", arg], check=False)
    elif action == "toggle-mic":
        subprocess.run(["wpctl", "set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"], check=False)
    elif action == "set-mic-vol" and arg:
        subprocess.run(["wpctl", "set-volume", "@DEFAULT_AUDIO_SOURCE@", arg], check=False)
    elif action == "set-app-vol" and arg and arg2:
        subprocess.run(["pactl", "set-sink-input-volume", arg, arg2], check=False)
    elif action == "toggle-app-mute" and arg:
        subprocess.run(["pactl", "set-sink-input-mute", arg, "toggle"], check=False)
    elif action == "move-app" and arg and arg2:
        subprocess.run(["pactl", "move-sink-input", arg, arg2], check=False)


if __name__ == "__main__":
    main()
