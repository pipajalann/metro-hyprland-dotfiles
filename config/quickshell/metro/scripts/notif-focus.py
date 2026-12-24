#!/usr/bin/env python3
"""
Smart Hyprland window router for clickable Metro notifications.
Resolves the best matching window from explicit window address, sender PID,
desktop entry, app name, or title hints, switches workspace & focuses it.

Outputs JSON on stdout:
  {"focused": true|false, "action": "focused"|"kdeconnect"|"none", ...}
"""
import argparse
import json
import os
import re
import subprocess
import sys


TERMINAL_CLASSES = {
    "alacritty",
    "kitty",
    "foot",
    "wezterm",
    "org.wezfurlong.wezterm",
    "com.mitchellh.ghostty",
    "ghostty",
    "konsole",
    "gnome-terminal",
}

# System / daemon senders that do not own an application window
NON_WINDOW_SENDERS = {
    "system",
    "notify-send",
    "metro shell",
    "metro",
    "quickshell",
    "networkmanager",
    "nm-applet",
    "power",
    "upower",
    "battery",
    "udiskie",
    "blueman",
    "bluetooth",
    "volume",
    "brightness",
    "screenshot",
    "screenrecord",
    "clipboard",
    "hyprland",
}

# Map appName / desktopEntry keywords -> preferred Hyprland client classes
APP_CLASS_ALIASES = {
    "zen": ["zen", "zen-browser", "zen-alpha", "app.zen_browser.zen"],
    "zen browser": ["zen", "zen-browser", "zen-alpha", "app.zen_browser.zen"],
    "zen-browser": ["zen", "zen-browser", "zen-alpha", "app.zen_browser.zen"],
    "firefox": ["firefox", "firefox-esr", "zen", "zen-browser"],
    "mozilla firefox": ["firefox", "firefox-esr", "zen", "zen-browser"],
    "chromium": ["chromium", "google-chrome", "brave-browser"],
    "google chrome": ["google-chrome", "chromium"],
    "brave": ["brave-browser", "brave"],
    "youtube": ["zen", "zen-browser", "firefox", "chromium", "google-chrome", "brave-browser"],
    "whatsapp": ["zen", "zen-browser", "firefox", "chromium", "google-chrome", "brave-browser", "whatsapp-for-linux"],
    "discord": ["discord", "vesktop", "webcord", "armcord", "zen", "zen-browser"],
    "vesktop": ["vesktop", "discord"],
    "telegram": ["org.telegram.desktop", "telegramdesktop", "telegram"],
    "telegram desktop": ["org.telegram.desktop", "telegramdesktop", "telegram"],
    "spotify": ["spotify", "Spotify"],
    "dolphin": ["org.kde.dolphin", "dolphin"],
    "files": ["org.kde.dolphin", "dolphin", "thunar", "nautilus"],
    "steam": ["steam"],
    "visual studio code": ["code", "code-url-handler", "codium", "vscodium"],
    "code": ["code", "code-url-handler", "codium", "vscodium"],
    "vlc": ["vlc"],
    "mpv": ["mpv"],
    "obs": ["com.obsproject.studio", "obs"],
    "obs studio": ["com.obsproject.studio", "obs"],
    "alacritty": ["alacritty"],
    "kitty": ["kitty"],
}


def run_hyprctl(args):
    try:
        r = subprocess.run(
            ["hyprctl"] + args,
            capture_output=True,
            text=True,
            timeout=3,
        )
        return r.returncode, r.stdout
    except Exception:
        return 1, ""


def get_clients():
    rc, out = run_hyprctl(["clients", "-j"])
    if rc != 0 or not out.strip():
        return []
    try:
        data = json.loads(out)
        return data if isinstance(data, list) else []
    except Exception:
        return []


def read_proc_ppid(pid):
    try:
        with open(f"/proc/{pid}/stat", "r", encoding="utf-8", errors="ignore") as f:
            raw = f.read()
        rparen = raw.rfind(")")
        if rparen < 0:
            return 0
        fields = raw[rparen + 2 :].split()
        if len(fields) >= 2:
            return int(fields[1])
    except Exception:
        pass
    return 0


def ancestor_pids(start_pid, max_depth=16):
    chain = set()
    cur = start_pid
    for _ in range(max_depth):
        if cur <= 1 or cur in chain:
            break
        chain.add(cur)
        cur = read_proc_ppid(cur)
    return chain


def pid_has_descendant_named(root_pid, target_names):
    """Check /proc to see if a terminal PID owns a descendant matching target_names."""
    if not root_pid or root_pid <= 1:
        return False
    children = {}
    comms = {}
    try:
        for entry in os.listdir("/proc"):
            if not entry.isdigit():
                continue
            pid = int(entry)
            try:
                with open(f"/proc/{pid}/stat", "r", encoding="utf-8", errors="ignore") as f:
                    raw = f.read()
                lp = raw.find("(")
                rp = raw.rfind(")")
                if lp < 0 or rp < 0:
                    continue
                comm = raw[lp + 1 : rp].lower()
                fields = raw[rp + 2 :].split()
                if len(fields) < 2:
                    continue
                ppid = int(fields[1])
                comms[pid] = comm
                children.setdefault(ppid, []).append(pid)
            except Exception:
                continue
    except Exception:
        return False

    stack = list(children.get(root_pid, []))
    visited = {root_pid}
    while stack:
        p = stack.pop()
        if p in visited:
            continue
        visited.add(p)
        c = comms.get(p, "")
        if any(t in c for t in target_names):
            return True
        try:
            with open(f"/proc/{p}/cmdline", "r", encoding="utf-8", errors="ignore") as f:
                cmd = f.read().replace("\x00", " ").lower()
            if any(t in cmd for t in target_names):
                return True
        except Exception:
            pass
        stack.extend(children.get(p, []))
    return False


def focus_client(client):
    addr = str(client.get("address") or "").strip()
    if not re.match(r"^0x[0-9a-fA-F]+$", addr):
        return False
    ws = client.get("workspace") or {}
    ws_name = str(ws.get("name") or "")
    ws_id = int(ws.get("id") or 0)
    if ws_name.startswith("special:"):
        special_name = re.sub(r"[^A-Za-z0-9_-]", "", ws_name.split(":", 1)[1])
        # Ensure special workspace is visible before focusing
        rc, mon_out = run_hyprctl(["monitors", "-j"])
        already_open = False
        if rc == 0 and mon_out.strip():
            try:
                for m in json.loads(mon_out):
                    sw = (m.get("specialWorkspace") or {}).get("name", "")
                    if sw == ws_name:
                        already_open = True
                        break
            except Exception:
                pass
        if not already_open and special_name:
            run_hyprctl(["dispatch", f'hl.dsp.workspace.toggle_special("{special_name}")'])
    elif ws_id > 0:
        run_hyprctl(["dispatch", f"hl.dsp.focus({{ workspace = {ws_id} }})"])

    rc, _ = run_hyprctl(["dispatch", f'hl.dsp.focus({{ window = "address:{addr}" }})'])
    return rc == 0


def norm(s):
    s = (s or "").strip().lower()
    if s.endswith(".desktop"):
        s = s[:-8]
    return s


def pick_best(candidates, summary="", body=""):
    if not candidates:
        return None
    if len(candidates) == 1:
        return candidates[0]
    hint_words = [
        w.lower()
        for w in re.findall(r"[A-Za-z0-9]{3,}", f"{summary} {body}")
        if w.lower() not in {"the", "and", "for", "from", "with", "new", "message", "notification"}
    ]

    def score(c):
        title = (c.get("title") or "").lower()
        title_hits = sum(1 for w in hint_words if w in title)
        fhid = int(c.get("focusHistoryID", 9999))
        return (-title_hits, fhid)

    return sorted(candidates, key=score)[0]


def find_target(clients, app_name, desktop_entry, window_addr, sender_pid, summary, body):
    mapped = [c for c in clients if c.get("mapped", True)]
    if not mapped:
        return None

    # 1. Explicit Hyprland window address (e.g. from x-metro-window hint)
    if window_addr:
        want = window_addr.strip().lower()
        for c in mapped:
            if (c.get("address") or "").strip().lower() == want:
                return c

    # 2. Sender PID / ancestor PID match
    if sender_pid and sender_pid > 1:
        anc = ancestor_pids(sender_pid)
        for c in mapped:
            cpid = int(c.get("pid") or 0)
            if cpid in anc:
                return c

    # Exclude internal hidden scratchpad & Metro Security modal from generic class/title fallback matching
    regular = [
        c
        for c in mapped
        if norm(c.get("class")) not in {"metro-scratchpad", "org.quickshell", "quickshell"}
        and (c.get("title") or "") != "Metro Security"
    ]

    app_l = norm(app_name)
    desk_l = norm(desktop_entry)

    # 3. KDE Connect GUI window check (works even when no other regular windows are open!)
    if "kdeconnect" in app_l or "kde connect" in app_l or "kdeconnect" in desk_l:
        kc_wins = [
            c
            for c in regular
            if "kdeconnect" in norm(c.get("class"))
            or "kdeconnect" in norm(c.get("initialClass"))
            or "kde connect" in (c.get("title") or "").lower()
        ]
        if kc_wins:
            return pick_best(kc_wins, summary, body)
        return "KDECONNECT_FLYOUT"

    if not regular:
        return None

    # 4. Antigravity terminal targeting fallback (exact terminal running agy)
    if app_l == "antigravity" or desk_l == "antigravity":
        terms = [
            c
            for c in regular
            if norm(c.get("class")) in TERMINAL_CLASSES
            or norm(c.get("initialClass")) in TERMINAL_CLASSES
        ]
        # 4a. Title explicitly shows agy / antigravity
        title_hits = [
            c
            for c in terms
            if "agy" in (c.get("title") or "").lower()
            or "antigravity" in (c.get("title") or "").lower()
        ]
        if title_hits:
            return pick_best(title_hits, summary, body)
        # 4b. Inspect child processes of open terminals for agy
        proc_hits = [
            c for c in terms if pid_has_descendant_named(int(c.get("pid") or 0), ("agy", "antigravity"))
        ]
        if proc_hits:
            return pick_best(proc_hits, summary, body)
        # 4c. Most recently focused terminal as last resort
        if terms:
            return pick_best(terms, summary, body)
        return None

    # Skip pure system daemons without desktop windows
    if app_l in NON_WINDOW_SENDERS and (not desk_l or desk_l in NON_WINDOW_SENDERS):
        return None

    # 5. Alias map (browsers, chat apps, media, editors, etc.)
    alias_classes = []
    for key in (desk_l, app_l):
        if key and key in APP_CLASS_ALIASES:
            for cls in APP_CLASS_ALIASES[key]:
                if cls.lower() not in alias_classes:
                    alias_classes.append(cls.lower())
    if alias_classes:
        hits = [
            c
            for c in regular
            if norm(c.get("class")) in alias_classes
            or norm(c.get("initialClass")) in alias_classes
        ]
        if hits:
            return pick_best(hits, summary, body)

    # 6. Direct match on desktopEntry or appName vs Hyprland class / initialClass / title
    tokens = []
    for raw in (desk_l, app_l):
        if not raw or len(raw) < 2:
            continue
        tokens.append(raw)
        # Also add last segment of reverse-DNS desktop IDs (e.g. org.kde.dolphin -> dolphin)
        if "." in raw:
            last = raw.rsplit(".", 1)[-1]
            if len(last) >= 3:
                tokens.append(last)

    exact_hits = []
    partial_hits = []
    for c in regular:
        cls = norm(c.get("class"))
        icls = norm(c.get("initialClass"))
        title = (c.get("title") or "").lower()
        ititle = (c.get("initialTitle") or "").lower()
        for tok in tokens:
            if tok == cls or tok == icls:
                exact_hits.append(c)
                break
            if len(tok) >= 3 and (tok in cls or tok in icls or tok in title or tok in ititle):
                partial_hits.append(c)
                break

    if exact_hits:
        return pick_best(exact_hits, summary, body)
    if partial_hits:
        return pick_best(partial_hits, summary, body)

    return None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", default="")
    parser.add_argument("--desktop", default="")
    parser.add_argument("--window", default="")
    parser.add_argument("--pid", default="0")
    parser.add_argument("--summary", default="")
    parser.add_argument("--body", default="")
    args = parser.parse_args()

    try:
        sender_pid = int(str(args.pid).strip() or "0")
    except Exception:
        sender_pid = 0

    clients = get_clients()
    target = find_target(
        clients,
        args.app,
        args.desktop,
        args.window,
        sender_pid,
        args.summary,
        args.body,
    )

    if target == "KDECONNECT_FLYOUT":
        print(json.dumps({"focused": True, "action": "kdeconnect"}))
        return

    if isinstance(target, dict):
        ok = focus_client(target)
        print(
            json.dumps(
                {
                    "focused": ok,
                    "action": "focused" if ok else "none",
                    "address": target.get("address", ""),
                    "class": target.get("class", ""),
                    "title": target.get("title", ""),
                }
            )
        )
        return

    print(json.dumps({"focused": False, "action": "none"}))


if __name__ == "__main__":
    main()
