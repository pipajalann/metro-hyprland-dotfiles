#!/usr/bin/env python3
"""
Smart Bluetooth Pairing & Verified Audio Connection Helper for Metro Shell.
Solves:
1. Zombie ACL connections (`Connected: yes` in BlueZ while A2DP/PipeWire audio failed).
2. Premature `sleep 4` timeouts during pairing / SDP service resolution.
3. Hands-Free (HFP) `Permission denied (13)` dragging down A2DP stereo (`connect <MAC> <A2DP_UUID>`).
4. Auto-accepting SSP passkey / service authorization prompts via PTY agent.
5. Auto-switching PipeWire card profile (`a2dp-sink`) & default audio sink on connect.

Usage:
  bt-helper.py connect <MAC> [--repair]
Outputs single-line JSON on stdout and exits 0 on verified connection, 1 on failure.
"""
import errno
import json
import os
import pty
import re
import select
import subprocess
import sys
import time

A2DP_SINK_UUID = "0000110b-0000-1000-8000-00805f9b34fb"
AUDIO_SOURCE_UUID = "0000110a-0000-1000-8000-00805f9b34fb"
MAC_RE = re.compile(r"^[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}$")


def emit(ok, message, **extra):
    payload = {"ok": bool(ok), "message": message}
    payload.update(extra)
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()


def run_cmd(args, timeout=5):
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        return r.returncode, (r.stdout or "") + "\n" + (r.stderr or "")
    except Exception as e:
        return 1, str(e)


def get_bt_info(mac):
    rc, out = run_cmd(["bluetoothctl", "info", mac], timeout=4)
    if rc != 0 or "not available" in out.lower():
        return {"available": False, "raw": out}
    low = out.lower()
    paired = bool(re.search(r"^\s*paired:\s*yes\b", low, re.M))
    bonded = bool(re.search(r"^\s*bonded:\s*yes\b", low, re.M))
    trusted = bool(re.search(r"^\s*trusted:\s*yes\b", low, re.M))
    connected = bool(re.search(r"^\s*connected:\s*yes\b", low, re.M))
    services_resolved = bool(re.search(r"^\s*servicesresolved:\s*yes\b", low, re.M))
    is_audio = (
        A2DP_SINK_UUID in low
        or "audio sink" in low
        or "handsfree" in low
        or "headset" in low
        or "icon: audio-" in low
    )
    has_a2dp_sink = (A2DP_SINK_UUID in low) or ("audio sink" in low)
    return {
        "available": True,
        "paired": paired,
        "bonded": bonded,
        "trusted": trusted,
        "connected": connected,
        "services_resolved": services_resolved,
        "is_audio": is_audio,
        "has_a2dp_sink": has_a2dp_sink,
        "raw": out,
    }


def find_pipewire_bt_audio(mac):
    """
    Check if PipeWire has created a card and/or output sink for this Bluetooth MAC.
    If a bluez_card exists but its profile is 'off', activate an A2DP/headset profile.
    If a bluez_output sink exists, switch default sink to it.
    Returns True once a usable audio sink (or input-only source) is active.
    """
    mac_u = mac.upper().replace(":", "_")
    mac_l = mac.lower().replace(":", "_")

    # 1. Check sinks first
    _, sinks_out = run_cmd(["pactl", "list", "sinks", "short"], timeout=3)
    for ln in sinks_out.splitlines():
        parts = ln.split()
        if len(parts) >= 2 and (mac_u in parts[1] or mac_l in parts[1]):
            sink_name = parts[1]
            run_cmd(["pactl", "set-default-sink", sink_name], timeout=3)
            return True

    # 2. Check if bluez_card exists with profile 'off' and wake its A2DP profile
    _, cards_out = run_cmd(["pactl", "list", "cards"], timeout=4)
    if mac_u in cards_out or mac_l in cards_out:
        card_name = None
        best_profile = None
        in_target = False
        in_profiles = False
        candidates = []
        for ln in cards_out.splitlines():
            s = ln.strip()
            if s.startswith("Name:"):
                cname = s.split(":", 1)[1].strip()
                if mac_u in cname or mac_l in cname:
                    card_name = cname
                    in_target = True
                    in_profiles = False
                else:
                    if in_target:
                        break
                    in_target = False
            elif in_target:
                if s.startswith("Profiles:"):
                    in_profiles = True
                elif s.startswith("Active Profile:") or s.startswith("Ports:"):
                    in_profiles = False
                elif in_profiles and ":" in s:
                    prof = s.split(":", 1)[0].strip()
                    if prof and prof != "off" and "available: no" not in s.lower():
                        candidates.append(prof)

        if card_name and candidates:
            # Prefer a2dp-sink high quality stereo first
            for pref in ("a2dp-sink", "headset-head-unit"):
                for c in candidates:
                    if c == pref or c.startswith(pref):
                        best_profile = c
                        break
                if best_profile:
                    break
            if not best_profile:
                best_profile = candidates[0]
            run_cmd(["pactl", "set-card-profile", card_name, best_profile], timeout=3)
            time.sleep(0.45)
            _, sinks_out2 = run_cmd(["pactl", "list", "sinks", "short"], timeout=3)
            for ln in sinks_out2.splitlines():
                parts = ln.split()
                if len(parts) >= 2 and (mac_u in parts[1] or mac_l in parts[1]):
                    run_cmd(["pactl", "set-default-sink", parts[1]], timeout=3)
                    return True

    return False


def wait_for_pipewire_audio(mac, timeout_sec=4.5):
    deadline = time.monotonic() + timeout_sec
    while time.monotonic() < deadline:
        if find_pipewire_bt_audio(mac):
            return True
        time.sleep(0.35)
    return find_pipewire_bt_audio(mac)


class BtCtlSession:
    """Interactive PTY wrapper around bluetoothctl with auto-accept pairing agent."""

    def __init__(self):
        self.master_fd, slave_fd = pty.openpty()
        env = dict(os.environ)
        env["LANG"] = "C"
        env["LC_ALL"] = "C"
        env["TERM"] = "dumb"
        self.proc = subprocess.Popen(
            ["bluetoothctl"],
            stdin=slave_fd,
            stdout=slave_fd,
            stderr=slave_fd,
            env=env,
            close_fds=True,
        )
        os.close(slave_fd)
        self.log = ""
        self._ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]|\r")
        self.pump(0.25)
        self.send("power on")
        self.send("agent KeyboardDisplay")
        self.send("default-agent")
        self.pump(0.25)

    def send(self, cmd):
        try:
            os.write(self.master_fd, (cmd + "\n").encode("utf-8"))
        except OSError:
            pass

    def pump(self, duration):
        end = time.monotonic() + duration
        collected = ""
        while time.monotonic() < end:
            rem = max(0.02, end - time.monotonic())
            ready, _, _ = select.select([self.master_fd], [], [], min(0.15, rem))
            if self.master_fd in ready:
                try:
                    chunk = os.read(self.master_fd, 2048)
                except OSError as e:
                    if e.errno == errno.EIO:
                        break
                    raise
                if not chunk:
                    break
                txt = self._ANSI_RE.sub("", chunk.decode("utf-8", errors="ignore"))
                collected += txt
                self.log += txt
                low = txt.lower()
                # Auto-confirm SSP passkey / service authorization prompts
                if "(yes/no)" in low or "confirm passkey" in low or "authorize service" in low:
                    self.send("yes")
        return collected

    def close(self):
        self.send("scan off")
        self.send("quit")
        self.pump(0.15)
        if self.proc.poll() is None:
            try:
                self.proc.terminate()
                self.proc.wait(timeout=1.0)
            except Exception:
                try:
                    self.proc.kill()
                except Exception:
                    pass
        try:
            os.close(self.master_fd)
        except OSError:
            pass


def connect_or_pair(mac, force_repair=False):
    bt = BtCtlSession()
    try:
        info = get_bt_info(mac)

        if force_repair and info.get("available"):
            bt.send(f"disconnect {mac}")
            bt.pump(0.5)
            bt.send(f"remove {mac}")
            bt.pump(0.8)
            info = get_bt_info(mac)

        # 1. If device is not yet in BlueZ cache (or was just removed for re-pair), scan briefly until seen
        if not info.get("available"):
            bt.send("scan on")
            seen = False
            t0 = time.monotonic()
            while (time.monotonic() - t0) < 7.0:
                bt.pump(0.45)
                info = get_bt_info(mac)
                if info.get("available"):
                    seen = True
                    break
            bt.send("scan off")
            bt.pump(0.35)
            if not seen:
                emit(False, "Device not in range (put device in pairing mode)")
                return 1
        else:
            # Always stop active inquiry scan before BR/EDR page/connect on Intel adapters
            bt.send("scan off")
            bt.pump(0.35)

        # 2. Pair if not paired
        if not info.get("paired"):
            bt.log = ""
            bt.send(f"pair {mac}")
            t0 = time.monotonic()
            paired_ok = False
            while (time.monotonic() - t0) < 16.0:
                bt.pump(0.4)
                info = get_bt_info(mac)
                low_log = bt.log.lower()
                if info.get("paired") or "pairing successful" in low_log or "alreadyexists" in low_log:
                    paired_ok = True
                    break
                if any(
                    err in low_log
                    for err in (
                        "authenticationfailed",
                        "authenticationcanceled",
                        "authenticationrejected",
                        "connectionattemptfailed",
                        "org.bluez.error.failed",
                    )
                ):
                    break
            if not paired_ok and not get_bt_info(mac).get("paired"):
                emit(False, "Pairing failed — put device in pairing mode & try again")
                return 1

            # Wait briefly for SDP UUID resolution right after fresh pairing
            t_sdp = time.monotonic()
            while (time.monotonic() - t_sdp) < 4.0:
                info = get_bt_info(mac)
                if info.get("services_resolved") or info.get("is_audio"):
                    break
                bt.pump(0.35)

        bt.send(f"trust {mac}")
        bt.pump(0.2)

        # 3. Connect (attempt 1: standard connect, or direct A2DP UUID if audio sink is known)
        info = get_bt_info(mac)
        bt.log = ""
        bt.send(f"connect {mac}")
        t0 = time.monotonic()
        while (time.monotonic() - t0) < 9.0:
            bt.pump(0.4)
            low_log = bt.log.lower()
            if "connection successful" in low_log:
                break
            if "org.bluez.error.failed" in low_log or "permission denied" in low_log or "authenticationfailed" in low_log:
                break
            info = get_bt_info(mac)
            if info.get("connected") and (not info.get("is_audio") or find_pipewire_bt_audio(mac)):
                break

        info = get_bt_info(mac)

        # Non-audio device (mouse / keyboard / gamepad / phone): ACL Connected == real connection!
        if not info.get("is_audio"):
            if not info.get("connected"):
                bt.pump(0.8)
                bt.send(f"connect {mac}")
                t1 = time.monotonic()
                while (time.monotonic() - t1) < 7.0:
                    bt.pump(0.4)
                    if get_bt_info(mac).get("connected"):
                        break
                info = get_bt_info(mac)
            if info.get("connected"):
                emit(True, "Connected")
                return 0
            emit(False, "Connection failed — check if device is turned on")
            return 1

        # 4. Audio Device Verification: ensure PipeWire audio sink ACTUALLY attaches!
        if info.get("connected") and wait_for_pipewire_audio(mac, timeout_sec=3.2):
            emit(True, "Audio connected")
            return 0

        # 5. Recovery for Zombie ACL / HFP `Permission denied (13)` dragging down A2DP:
        # Connect directly to A2DP Audio Sink UUID (bypasses broken Hands-Free gateway on TWS/speakers like K12!)
        if info.get("has_a2dp_sink"):
            bt.log = ""
            bt.send(f"connect {mac} {A2DP_SINK_UUID}")
            t1 = time.monotonic()
            while (time.monotonic() - t1) < 7.0:
                bt.pump(0.4)
                if find_pipewire_bt_audio(mac):
                    emit(True, "Audio connected (A2DP)")
                    return 0
                if "org.bluez.error.failed" in bt.log.lower():
                    break

        # 6. Second recovery: clean disconnect of stuck ACL link, short pause, then direct A2DP connect
        bt.send(f"disconnect {mac}")
        bt.pump(1.1)
        bt.log = ""
        if info.get("has_a2dp_sink"):
            bt.send(f"connect {mac} {A2DP_SINK_UUID}")
        else:
            bt.send(f"connect {mac}")
        t2 = time.monotonic()
        while (time.monotonic() - t2) < 8.0:
            bt.pump(0.4)
            if get_bt_info(mac).get("connected") and find_pipewire_bt_audio(mac):
                emit(True, "Audio connected")
                return 0
            if "org.bluez.error.failed" in bt.log.lower():
                break

        # Final check
        info = get_bt_info(mac)
        if info.get("connected") and wait_for_pipewire_audio(mac, timeout_sec=2.0):
            emit(True, "Audio connected")
            return 0

        # Prevent Fake "Connected" UI state! Tear down zombie ACL link if audio profile refused to attach.
        low_log = bt.log.lower()
        if info.get("connected"):
            bt.send(f"disconnect {mac}")
            bt.pump(0.6)

        if "permission denied" in low_log or "authentication" in low_log:
            emit(False, "Pairing key out of sync — right-click and choose Re-pair")
        elif "refused" in low_log or "would block" in low_log or "br-connection" in low_log:
            emit(False, "Audio refused — disconnect device from phone first, or Re-pair")
        else:
            emit(False, "Could not attach Bluetooth audio — try Re-pair")
        return 1
    finally:
        bt.close()


def auto_connect_known():
    """
    Quietly probe paired devices and auto-connect the first reachable one (preferring audio devices).
    Never emits noisy errors if all devices are turned off / in their case.
    """
    rc, out = run_cmd(["bluetoothctl", "devices", "Paired"], timeout=4)
    if rc != 0 or not out.strip():
        emit(False, "", noneReachable=True)
        return 0

    candidates = []
    for ln in out.splitlines():
        ln = ln.strip()
        if not ln.startswith("Device "):
            continue
        parts = ln.split(None, 2)
        if len(parts) < 2:
            continue
        mac = parts[1].strip()
        if not MAC_RE.match(mac):
            continue
        name = parts[2].strip() if len(parts) >= 3 else mac
        info = get_bt_info(mac)
        if not info.get("available") or not info.get("paired"):
            continue
        if info.get("connected"):
            if not info.get("is_audio") or find_pipewire_bt_audio(mac):
                emit(True, "", alreadyConnected=True, mac=mac, name=name)
                return 0
        candidates.append((0 if info.get("is_audio") else 1, mac, name, info))

    if not candidates:
        emit(False, "", noneReachable=True)
        return 0

    candidates.sort(key=lambda x: x[0])

    for _prio, mac, name, info in candidates[:4]:
        # Fast direct probe via bluetoothctl connect (returns quickly if device is off/in case)
        rc_c, _out_c = run_cmd(["bluetoothctl", "connect", mac], timeout=4)
        cur = get_bt_info(mac)
        if not cur.get("connected") and info.get("is_audio") and info.get("has_a2dp_sink"):
            run_cmd(["bluetoothctl", "connect", mac, A2DP_SINK_UUID], timeout=4)
            cur = get_bt_info(mac)

        if cur.get("connected"):
            if not cur.get("is_audio"):
                emit(True, f"Connected to {name}", mac=mac, name=name)
                return 0
            if wait_for_pipewire_audio(mac, timeout_sec=3.0):
                emit(True, f"Connected to {name}", mac=mac, name=name)
                return 0
            # Try A2DP sink UUID directly before giving up on zombie ACL
            if cur.get("has_a2dp_sink"):
                run_cmd(["bluetoothctl", "connect", mac, A2DP_SINK_UUID], timeout=4)
                if wait_for_pipewire_audio(mac, timeout_sec=2.0):
                    emit(True, f"Connected to {name}", mac=mac, name=name)
                    return 0
            # Tear down zombie ACL if audio profile never came up
            run_cmd(["bluetoothctl", "disconnect", mac], timeout=3)

    emit(False, "", noneReachable=True)
    return 0


def main():
    if len(sys.argv) >= 2 and sys.argv[1] == "auto-connect":
        sys.exit(auto_connect_known())
    if len(sys.argv) < 3 or sys.argv[1] != "connect":
        emit(False, "Usage: bt-helper.py connect <MAC> [--repair] | auto-connect")
        sys.exit(1)
    mac = sys.argv[2].strip()
    if not MAC_RE.match(mac):
        emit(False, "Invalid Bluetooth MAC address")
        sys.exit(1)
    repair = "--repair" in sys.argv[3:]
    rc = connect_or_pair(mac, force_repair=repair)
    sys.exit(rc)


if __name__ == "__main__":
    main()
