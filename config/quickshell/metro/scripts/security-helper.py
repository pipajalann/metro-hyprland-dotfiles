#!/usr/bin/env python3
"""
Metro Sign-In & Security helper (fprintd + passwd + greetd auto-login).
Subcommands:
  status                  -> JSON {user, hasDevice, deviceName, fingers, autoLogin}
  enroll <finger>         -> Streams NDJSON enrollment progress from fprintd-enroll
  delete-finger <finger>  -> JSON {ok, message}
  delete-all              -> JSON {ok, message}
  passwd                  -> Reads JSON {"current":"...","new":"..."} from stdin (never argv!)
  autologin <on|off>      -> Updates /etc/greetd/config.toml via pkexec -> JSON {ok, autoLogin, message}
"""
import errno
import getpass
import json
import os
import pty
import re
import select
import signal
import subprocess
import sys
import time


VALID_FINGERS = {
    "left-thumb",
    "left-index-finger",
    "left-middle-finger",
    "left-ring-finger",
    "left-little-finger",
    "right-thumb",
    "right-index-finger",
    "right-middle-finger",
    "right-ring-finger",
    "right-little-finger",
}

GREETD_CONFIG = "/etc/greetd/config.toml"
HYPR_SESSION_CMD = (
    "/etc/greetd/start-session.sh"
    if os.path.isfile("/etc/greetd/start-session.sh")
    else "/usr/bin/start-hyprland"
)


def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def get_username():
    return os.environ.get("USER") or getpass.getuser()


def read_autologin_state(user):
    try:
        with open(GREETD_CONFIG, "r", encoding="utf-8") as f:
            txt = f.read()
    except Exception:
        return False
    m = re.search(r"^\s*\[initial_session\](.*?)(?=^\s*\[|\Z)", txt, re.M | re.S)
    if not m:
        return False
    block = m.group(1)
    u_match = re.search(r'^\s*user\s*=\s*"([^"]+)"', block, re.M)
    return bool(u_match and u_match.group(1) == user)


def cmd_status():
    user = get_username()
    has_device = False
    device_name = ""
    fingers = []
    try:
        r = subprocess.run(
            ["fprintd-list", user],
            capture_output=True,
            text=True,
            timeout=5,
        )
        out = (r.stdout or "") + "\n" + (r.stderr or "")
        if "found 0 devices" not in out.lower() and "no devices available" not in out.lower():
            if "device at " in out.lower() or "using device " in out.lower() or "fingerprints for user" in out.lower():
                has_device = True
        m_dev = re.search(r"Fingerprints for user\s+\S+\s+on\s+(.+?):", out)
        if m_dev:
            device_name = m_dev.group(1).strip()
            has_device = True
        for ln in out.splitlines():
            m_f = re.match(r"^\s*-\s*#\d+:\s*([a-z0-9-]+)\s*$", ln.strip())
            if m_f:
                fname = m_f.group(1)
                if fname not in fingers:
                    fingers.append(fname)
    except FileNotFoundError:
        has_device = False
    except Exception:
        pass

    emit(
        {
            "user": user,
            "hasDevice": has_device,
            "deviceName": device_name,
            "fingers": fingers,
            "autoLogin": read_autologin_state(user),
        }
    )


def cmd_delete_finger(finger):
    if finger not in VALID_FINGERS:
        emit({"ok": False, "message": "Invalid finger name"})
        return
    user = get_username()
    try:
        r = subprocess.run(
            ["fprintd-delete", user, "-f", finger],
            capture_output=True,
            text=True,
            timeout=30,
        )
        out = ((r.stdout or "") + " " + (r.stderr or "")).strip()
        if r.returncode == 0:
            emit({"ok": True, "message": "Fingerprint removed"})
        else:
            msg = "Cancelled or not authorized" if ("auth" in out.lower() or "dismiss" in out.lower()) else (out or "Failed to remove fingerprint")
            emit({"ok": False, "message": msg})
    except Exception as e:
        emit({"ok": False, "message": str(e)})


def cmd_delete_all():
    user = get_username()
    try:
        r = subprocess.run(
            ["fprintd-delete", user],
            capture_output=True,
            text=True,
            timeout=30,
        )
        out = ((r.stdout or "") + " " + (r.stderr or "")).strip()
        if r.returncode == 0:
            emit({"ok": True, "message": "All fingerprints removed"})
        else:
            msg = "Cancelled or not authorized" if ("auth" in out.lower() or "dismiss" in out.lower()) else (out or "Failed to remove fingerprints")
            emit({"ok": False, "message": msg})
    except Exception as e:
        emit({"ok": False, "message": str(e)})


def cmd_enroll(finger):
    if finger not in VALID_FINGERS:
        emit({"event": "done", "ok": False, "message": "Invalid finger name"})
        return
    user = get_username()
    master_fd, slave_fd = pty.openpty()
    env = dict(os.environ)
    env["LANG"] = "C"
    env["LC_ALL"] = "C"

    proc = subprocess.Popen(
        ["fprintd-enroll", "-f", finger, user],
        stdin=slave_fd,
        stdout=slave_fd,
        stderr=slave_fd,
        env=env,
        close_fds=True,
    )
    os.close(slave_fd)

    def cleanup_proc(*_args):
        if proc.poll() is None:
            try:
                proc.terminate()
                proc.wait(timeout=1.5)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass

    signal.signal(signal.SIGTERM, cleanup_proc)
    signal.signal(signal.SIGINT, cleanup_proc)

    emit({"event": "start", "finger": finger, "stages": 0, "message": "Confirm password if prompted, then touch sensor"})

    buf = ""
    stages = 0
    done_emitted = False
    stdin_fd = sys.stdin.fileno()
    watch_stdin = True

    try:
        while True:
            fds = [master_fd]
            if watch_stdin:
                fds.append(stdin_fd)
            ready, _, _ = select.select(fds, [], [], 0.25)

            if watch_stdin and stdin_fd in ready:
                try:
                    line = os.read(stdin_fd, 256).decode("utf-8", errors="ignore")
                    if not line:
                        watch_stdin = False
                    elif "cancel" in line.lower():
                        cleanup_proc()
                        emit({"event": "done", "ok": False, "cancelled": True, "message": "Enrollment cancelled"})
                        done_emitted = True
                        break
                except OSError:
                    watch_stdin = False

            if master_fd in ready:
                try:
                    chunk = os.read(master_fd, 1024)
                except OSError as e:
                    if e.errno == errno.EIO:
                        break
                    raise
                if not chunk:
                    break
                buf += chunk.decode("utf-8", errors="ignore")
                while "\n" in buf or "\r" in buf:
                    idx_n = buf.find("\n")
                    idx_r = buf.find("\r")
                    idxs = [i for i in (idx_n, idx_r) if i >= 0]
                    cut = min(idxs)
                    ln = buf[:cut].strip()
                    buf = buf[cut + 1 :]
                    if not ln:
                        continue
                    low = ln.lower()
                    if "enrolling " in low:
                        emit({"event": "ready", "stages": stages, "message": "Touch the fingerprint sensor now"})
                    elif "enroll-stage-passed" in low:
                        stages += 1
                        emit({"event": "stage", "stages": stages, "message": f"Good! Lift and touch again ({stages})"})
                    elif "enroll-completed" in low:
                        stages += 1
                        emit({"event": "done", "ok": True, "stages": stages, "message": "Fingerprint enrolled successfully"})
                        done_emitted = True
                    elif "enroll-finger-not-centered" in low:
                        emit({"event": "retry", "stages": stages, "message": "Finger not centered — try again"})
                    elif "enroll-swipe-too-short" in low:
                        emit({"event": "retry", "stages": stages, "message": "Touch a bit longer — try again"})
                    elif "enroll-remove-and-retry" in low:
                        emit({"event": "retry", "stages": stages, "message": "Lift your finger and touch again"})
                    elif "enroll-retry-scan" in low:
                        emit({"event": "retry", "stages": stages, "message": "Scan unclear — touch again"})
                    elif "enroll-data-full" in low:
                        emit({"event": "done", "ok": False, "message": "Sensor storage is full — delete an old finger first"})
                        done_emitted = True
                    elif "enroll-failed" in low or "enroll-unknown-error" in low or "enroll-disconnected" in low:
                        emit({"event": "done", "ok": False, "message": "Enrollment failed — please try again"})
                        done_emitted = True
                    elif "notauthorized" in low or "permissiondenied" in low or "not authorized" in low:
                        emit({"event": "done", "ok": False, "message": "Not authorized (Polkit cancelled)"})
                        done_emitted = True
                    elif "already" in low and "claimed" in low:
                        emit({"event": "done", "ok": False, "message": "Fingerprint sensor is currently busy"})
                        done_emitted = True

            if proc.poll() is not None:
                # Drain any remaining bytes from PTY
                try:
                    r2, _, _ = select.select([master_fd], [], [], 0.05)
                    if master_fd in r2:
                        continue
                except Exception:
                    pass
                break
    finally:
        cleanup_proc()
        try:
            os.close(master_fd)
        except OSError:
            pass

    if not done_emitted:
        rc = proc.returncode
        if rc == 0:
            emit({"event": "done", "ok": True, "stages": stages, "message": "Fingerprint enrolled successfully"})
        else:
            emit({"event": "done", "ok": False, "message": "Enrollment stopped or cancelled"})


def cmd_passwd():
    """Change current user password securely via PTY `passwd` using single-line JSON passed on stdin."""
    try:
        raw = sys.stdin.readline()
        data = json.loads(raw or "{}")
    except Exception:
        emit({"ok": False, "message": "Invalid input"})
        return

    cur_pw = str(data.get("current") or "")
    new_pw = str(data.get("new") or "")

    if not cur_pw or not new_pw:
        emit({"ok": False, "message": "Current and new password are required"})
        return
    if len(new_pw) < 4:
        emit({"ok": False, "message": "New password must be at least 4 characters"})
        return

    master_fd, slave_fd = pty.openpty()
    env = dict(os.environ)
    env["LANG"] = "C"
    env["LC_ALL"] = "C"

    proc = subprocess.Popen(
        ["passwd"],
        stdin=slave_fd,
        stdout=slave_fd,
        stderr=slave_fd,
        env=env,
        close_fds=True,
    )
    os.close(slave_fd)

    sent_cur = False
    sent_new = False
    sent_retype = False
    accum = ""
    all_lines = []
    deadline = time.monotonic() + 18.0

    try:
        while time.monotonic() < deadline:
            ready, _, _ = select.select([master_fd], [], [], 0.2)
            if master_fd in ready:
                try:
                    chunk = os.read(master_fd, 1024)
                except OSError as e:
                    if e.errno == errno.EIO:
                        break
                    raise
                if not chunk:
                    break
                text = chunk.decode("utf-8", errors="ignore")
                accum += text
                low = accum.lower()

                if not sent_cur and ("current password:" in low or "(current) unix password:" in low):
                    os.write(master_fd, (cur_pw + "\n").encode("utf-8"))
                    sent_cur = True
                    all_lines.append(accum.strip())
                    accum = ""
                elif sent_cur and not sent_new and ("new password:" in low and "retype" not in low):
                    os.write(master_fd, (new_pw + "\n").encode("utf-8"))
                    sent_new = True
                    all_lines.append(accum.strip())
                    accum = ""
                elif sent_new and not sent_retype and ("retype new password:" in low or "confirm new password:" in low):
                    os.write(master_fd, (new_pw + "\n").encode("utf-8"))
                    sent_retype = True
                    all_lines.append(accum.strip())
                    accum = ""
                elif sent_new and not sent_retype and ("bad password:" in low or ("new password:" in low and "retype" not in low)):
                    # PAM rejected password strength/unchanged and re-prompted for New password -> abort immediately
                    all_lines.append(accum.strip())
                    accum = ""
                    try:
                        proc.terminate()
                    except Exception:
                        pass
                    break
            elif proc.poll() is not None:
                break
    finally:
        if accum.strip():
            all_lines.append(accum.strip())
        if proc.poll() is None:
            try:
                proc.terminate()
                proc.wait(timeout=1.5)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
        try:
            os.close(master_fd)
        except OSError:
            pass

    full_out = "\n".join(all_lines)
    low_all = full_out.lower()

    if proc.returncode == 0 or "password updated successfully" in low_all:
        emit({"ok": True, "message": "Password updated successfully"})
        return

    # Extract concise, user-friendly PAM error
    if "authentication token manipulation error" in low_all or "authentication failure" in low_all or "incorrect" in low_all:
        emit({"ok": False, "message": "Current password is incorrect"})
    elif "bad password:" in low_all:
        m = re.search(r"BAD PASSWORD:\s*([^\r\n]+)", full_out, re.I)
        detail = m.group(1).strip() if m else "Password rejected by system policy"
        emit({"ok": False, "message": detail})
    elif "unchanged" in low_all:
        emit({"ok": False, "message": "Password unchanged"})
    else:
        emit({"ok": False, "message": "Failed to update password"})


def cmd_autologin(mode):
    want = mode.lower() in ("on", "true", "1", "enable")
    user = get_username()
    if not re.match(r"^[a-zA-Z0-9._-]+$", user):
        emit({"ok": False, "autoLogin": False, "message": "Invalid username"})
        return

    try:
        with open(GREETD_CONFIG, "r", encoding="utf-8") as f:
            orig = f.read()
    except Exception as e:
        emit({"ok": False, "autoLogin": False, "message": f"Cannot read greetd config: {e}"})
        return

    # Strip existing [initial_session] block cleanly
    cleaned = re.sub(r"\n?^\s*\[initial_session\].*?(?=^\s*\[|\Z)", "", orig, flags=re.M | re.S).rstrip() + "\n"
    if want:
        new_cfg = (
            cleaned
            + "\n[initial_session]\n"
            + f'command = "{HYPR_SESSION_CMD}"\n'
            + f'user = "{user}"\n'
        )
    else:
        new_cfg = cleaned

    writer = (
        "import sys; "
        f"open({GREETD_CONFIG!r}, 'w', encoding='utf-8').write(sys.stdin.read())"
    )
    try:
        r = subprocess.run(
            ["pkexec", "python3", "-c", writer],
            input=new_cfg,
            capture_output=True,
            text=True,
            timeout=45,
        )
        if r.returncode == 0:
            actual = read_autologin_state(user)
            emit(
                {
                    "ok": True,
                    "autoLogin": actual,
                    "message": "Auto-login on boot enabled" if actual else "Auto-login on boot disabled",
                }
            )
        else:
            emit(
                {
                    "ok": False,
                    "autoLogin": read_autologin_state(user),
                    "message": "Cancelled or not authorized",
                }
            )
    except Exception as e:
        emit({"ok": False, "autoLogin": read_autologin_state(user), "message": str(e)})


def main():
    if len(sys.argv) < 2:
        cmd_status()
        return
    sub = sys.argv[1].lower()
    if sub == "status":
        cmd_status()
    elif sub == "enroll" and len(sys.argv) >= 3:
        cmd_enroll(sys.argv[2].strip().lower())
    elif sub == "delete-finger" and len(sys.argv) >= 3:
        cmd_delete_finger(sys.argv[2].strip().lower())
    elif sub == "delete-all":
        cmd_delete_all()
    elif sub == "passwd":
        cmd_passwd()
    elif sub == "autologin" and len(sys.argv) >= 3:
        cmd_autologin(sys.argv[2].strip().lower())
    else:
        emit({"ok": False, "message": "Unknown command"})


if __name__ == "__main__":
    main()
