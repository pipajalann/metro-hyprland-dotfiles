#!/usr/bin/env python3
"""
Antigravity CLI (agy) global notification hook.
- Hook modes (stop / pretool / posttool): fast (<30ms), fail-safe JSON stdout,
  spawns a detached worker for desktop (notify-send) + phone (KDE Connect).
- Worker mode (--dispatch <urgency> <title> <body>): visual-only desktop banner
  and KDE Connect ping to reachable paired devices.
"""
import json
import os
import subprocess
import sys
import time

LOCK_FILE = "/tmp/agy-notify-last.json"
DEDUP_SECONDS = 1.5


def clean_preview(text, max_len=90):
    if not text:
        return ""
    s = " ".join(str(text).split())
    if len(s) > max_len:
        return s[: max_len - 1].rstrip() + "…"
    return s


def collect_ancestor_pids(max_depth=16):
    """Fast (<1ms) walk of /proc/<pid>/stat to capture ancestor terminal PIDs before detaching."""
    pids = []
    cur = os.getpid()
    seen = set()
    for _ in range(max_depth):
        if cur <= 1 or cur in seen:
            break
        seen.add(cur)
        pids.append(cur)
        try:
            with open(f"/proc/{cur}/stat", "r", encoding="utf-8", errors="ignore") as f:
                raw = f.read()
            rp = raw.rfind(")")
            if rp < 0:
                break
            fields = raw[rp + 2 :].split()
            if len(fields) < 2:
                break
            cur = int(fields[1])
        except Exception:
            break
    return pids


def resolve_hypr_window_for_pids(ancestors):
    """Find the exact Hyprland window (address, pid) owning this Antigravity session."""
    if not ancestors:
        return "", 0
    anc_set = set(ancestors)
    try:
        r = subprocess.run(
            ["hyprctl", "clients", "-j"],
            capture_output=True,
            text=True,
            timeout=2,
        )
        if r.returncode == 0 and r.stdout.strip():
            clients = json.loads(r.stdout)
            if isinstance(clients, list):
                for c in clients:
                    cpid = int(c.get("pid") or 0)
                    if cpid in anc_set and c.get("address"):
                        return str(c["address"]), cpid
    except Exception:
        pass
    return "", 0


def spawn_dispatch(urgency, title, body):
    if os.environ.get("AGY_NOTIFY_DRY_RUN") == "1":
        return
    ancestors = ",".join(str(p) for p in collect_ancestor_pids())
    try:
        subprocess.Popen(
            [
                sys.executable,
                os.path.abspath(__file__),
                "--dispatch",
                urgency,
                title,
                body,
                ancestors,
            ],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    except Exception:
        pass


def should_skip_dedup(title):
    now = time.time()
    try:
        if os.path.isfile(LOCK_FILE):
            with open(LOCK_FILE, "r", encoding="utf-8") as f:
                prev = json.load(f)
            if prev.get("title") == title and (now - float(prev.get("ts", 0))) < DEDUP_SECONDS:
                return True
    except Exception:
        pass
    try:
        with open(LOCK_FILE, "w", encoding="utf-8") as f:
            json.dump({"title": title, "ts": now}, f)
    except Exception:
        pass
    return False


def dispatch_notifications(urgency, title, body, ancestors=None):
    if should_skip_dedup(title):
        return

    win_addr, win_pid = resolve_hypr_window_for_pids(ancestors or [])

    # 1. Desktop Metro Notification (always shown, visual banner only, silent)
    try:
        urg = urgency if urgency in ("low", "normal", "critical") else "normal"
        cmd = [
            "notify-send",
            "-a",
            "Antigravity",
            "-i",
            "utilities-terminal",
            "-u",
            urg,
            "-h",
            "string:desktop-entry:Alacritty",
        ]
        if win_addr:
            cmd.extend(["-h", f"string:x-metro-window:{win_addr}"])
        if win_pid > 0:
            cmd.extend(["-h", f"int:x-metro-pid:{win_pid}"])
        if urg == "critical":
            cmd.extend(["-t", "25000"])
        cmd.append(title)
        if body:
            cmd.append(body)
        subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=4)
    except Exception:
        pass

    # 2. Phone Notification via KDE Connect (only paired & reachable devices)
    try:
        r = subprocess.run(
            [
                "qdbus6",
                "org.kde.kdeconnect",
                "/modules/kdeconnect",
                "org.kde.kdeconnect.daemon.devices",
                "true",
                "true",
            ],
            capture_output=True,
            text=True,
            timeout=3,
        )
        if r.returncode == 0:
            dev_ids = [ln.strip() for ln in r.stdout.splitlines() if ln.strip()]
            msg = f"{title}: {body}" if body else title
            for dev_id in dev_ids:
                subprocess.run(
                    ["kdeconnect-cli", "-d", dev_id, "--ping-msg", msg],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    timeout=4,
                )
    except Exception:
        pass


def read_stdin_json():
    try:
        raw = sys.stdin.read()
        if raw and raw.strip():
            return json.loads(raw)
    except Exception:
        pass
    return {}


def handle_stop(payload):
    reason = str(payload.get("terminationReason", "") or "")
    if reason != "USER_CANCELED":
        if reason == "ERROR":
            err = clean_preview(payload.get("error", "") or "Stopped due to an error")
            spawn_dispatch("critical", "Antigravity — Error", err)
        elif reason in ("MAX_INVOCATIONS", "MAX_FORCED_INVOCATIONS", "MAX_TOKEN_BUDGET_EXCEEDED"):
            spawn_dispatch("normal", "Antigravity — Paused", "Reached execution limit")
        else:
            last_in = clean_preview(payload.get("lastUserInput", ""))
            body = last_in if last_in else "Task completed"
            spawn_dispatch("normal", "Antigravity — Ready", body)
    print(json.dumps({"decision": "stop"}))


def handle_pretool(payload):
    tool_call = payload.get("toolCall") or {}
    name = str(tool_call.get("name", "") or "")
    args = tool_call.get("args") or {}

    if name == "ask_question":
        q_preview = ""
        questions = args.get("questions")
        if isinstance(questions, list) and questions:
            first_q = questions[0]
            if isinstance(first_q, dict):
                q_preview = clean_preview(first_q.get("question", ""))
        spawn_dispatch(
            "critical",
            "Antigravity — Waiting for answer",
            q_preview or "Please choose an option",
        )
        print(json.dumps({"decision": "allow"}))
        return

    if name == "run_command":
        bypass = bool(args.get("BypassSandbox", False))
        if bypass:
            summary = clean_preview(args.get("toolSummary") or args.get("CommandLine") or "Command needs approval")
            spawn_dispatch("critical", "Antigravity — Needs approval", summary)
            print(json.dumps({"decision": "ask"}))
        else:
            print(json.dumps({"decision": "allow"}))
        return

    # Fail-safe default for any unexpected matcher hit
    print(json.dumps({"decision": "ask"}))


def handle_posttool(payload):
    tool_call = payload.get("toolCall") or {}
    args = tool_call.get("args") or {}
    meta = args.get("ArtifactMetadata")
    if isinstance(meta, dict) and bool(meta.get("RequestFeedback", False)):
        summary = clean_preview(meta.get("Summary", ""))
        spawn_dispatch(
            "normal",
            "Antigravity — Plan ready",
            summary or "Review and approve the plan",
        )
    print("{}")


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "--dispatch":
        urgency = sys.argv[2] if len(sys.argv) > 2 else "normal"
        title = sys.argv[3] if len(sys.argv) > 3 else "Antigravity"
        body = sys.argv[4] if len(sys.argv) > 4 else ""
        anc_raw = sys.argv[5] if len(sys.argv) > 5 else ""
        ancestors = [int(x) for x in anc_raw.split(",") if x.strip().isdigit()]
        if not ancestors:
            ancestors = collect_ancestor_pids()
        dispatch_notifications(urgency, title, body, ancestors)
        return

    payload = read_stdin_json()
    try:
        if mode == "stop":
            handle_stop(payload)
        elif mode == "pretool":
            handle_pretool(payload)
        elif mode == "posttool":
            handle_posttool(payload)
        else:
            print("{}")
    except Exception:
        # Fail-safe valid JSON output so Antigravity is never blocked by hook errors
        if mode == "stop":
            print(json.dumps({"decision": "stop"}))
        elif mode == "pretool":
            print(json.dumps({"decision": "ask"}))
        else:
            print("{}")


if __name__ == "__main__":
    main()
