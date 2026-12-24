#!/usr/bin/env python3
"""
Smart Wi-Fi Connection Helper for Metro Shell (Visible + Manual + Hidden SSIDs).
Reads JSON payload from stdin:
  {"ssid": "...", "password": "...", "security": "wpa"|"open", "hidden": true|false}
Outputs single-line JSON on stdout:
  {"ok": true|false, "message": "...", "needPassword": true|false}

Features:
- Connects to Hidden Wi-Fi networks (`802-11-wireless.hidden yes` + directed `rescan ssid <SSID>`).
- Supports WPA2-PSK, WPA3-SAE fallback, and Open hidden/manual networks.
- Automatically cleans up stray profiles created by NetworkManager when a password is mistyped,
  so a wrong password never traps the network in a broken "Saved" state.
"""
import json
import subprocess
import sys
import time


def emit(ok, message, **extra):
    payload = {"ok": bool(ok), "message": message}
    payload.update(extra)
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()


def run_cmd(args, timeout=25):
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
        out = ((r.stdout or "") + "\n" + (r.stderr or "")).strip()
        return r.returncode, out
    except subprocess.TimeoutExpired:
        return 124, "Connection timed out"
    except Exception as e:
        return 1, str(e)


def get_wifi_ifname():
    rc, out = run_cmd(["nmcli", "-t", "-f", "DEVICE,TYPE", "device", "status"], timeout=4)
    if rc == 0:
        for ln in out.splitlines():
            parts = ln.split(":")
            if len(parts) >= 2 and parts[1].strip() == "wifi" and parts[0].strip():
                return parts[0].strip()
    return "wlan0"


def list_wifi_profiles():
    """Returns dict {uuid: name} of all saved 802-11-wireless profiles."""
    rc, out = run_cmd(["nmcli", "-t", "-f", "UUID,TYPE,NAME", "connection", "show"], timeout=4)
    profiles = {}
    if rc != 0:
        return profiles
    for ln in out.splitlines():
        first = ln.find(":")
        if first < 0:
            continue
        second = ln.find(":", first + 1)
        if second < 0:
            continue
        uuid = ln[:first].strip()
        ctype = ln[first + 1 : second].strip()
        name = ln[second + 1 :].replace("\\:", ":").strip()
        if uuid and ctype == "802-11-wireless":
            profiles[uuid] = name
    return profiles


def find_profiles_for_ssid(ssid):
    matches = []
    for uuid, name in list_wifi_profiles().items():
        if name == ssid:
            matches.append(uuid)
    return matches


def cleanup_new_profiles(before_uuids):
    after = list_wifi_profiles()
    for uuid in after:
        if uuid not in before_uuids:
            run_cmd(["nmcli", "connection", "delete", "uuid", uuid], timeout=5)


def is_ssid_visible_in_scan(ifname, ssid):
    rc, out = run_cmd(
        ["nmcli", "-t", "-f", "SSID,SECURITY", "device", "wifi", "list", "ifname", ifname, "--rescan", "no"],
        timeout=5,
    )
    if rc != 0:
        return False, ""
    for ln in out.splitlines():
        idx = ln.rfind(":")
        if idx < 0:
            continue
        s = ln[:idx].replace("\\:", ":").strip()
        sec = ln[idx + 1 :].strip()
        if s == ssid:
            return True, sec
    return False, ""


def classify_nm_error(out):
    low = (out or "").lower()
    if "secrets were required" in low or "7" in low and "no-secrets" in low or "wrong" in low or "psk" in low:
        return "Incorrect Wi-Fi password", True
    if "no network with ssid" in low:
        return "Network not found in range — check SSID spelling", False
    if "timed out" in low or "timeout" in low:
        return "Connection timed out — check password or signal", True
    return "Incorrect password or connection failed", True


def connect_via_explicit_hidden_profile(ifname, ssid, password, security, key_mgmt="wpa-psk"):
    """Creates an explicit hidden Wi-Fi profile (`802-11-wireless.hidden yes`) and activates it."""
    add_cmd = [
        "nmcli",
        "connection",
        "add",
        "type",
        "wifi",
        "ifname",
        ifname,
        "con-name",
        ssid,
        "ssid",
        ssid,
        "802-11-wireless.hidden",
        "yes",
    ]
    if security != "open" and password:
        add_cmd += ["wifi-sec.key-mgmt", key_mgmt, "wifi-sec.psk", password]

    rc, out = run_cmd(add_cmd, timeout=6)
    if rc != 0:
        return rc, out

    rc_up, out_up = run_cmd(["nmcli", "--wait", "22", "connection", "up", "id", ssid, "ifname", ifname], timeout=25)
    return rc_up, out_up


def main():
    raw = sys.stdin.readline()
    if not raw:
        emit(False, "Empty request")
        sys.exit(1)
    try:
        req = json.loads(raw)
    except Exception:
        emit(False, "Invalid request payload")
        sys.exit(1)

    ssid = str(req.get("ssid") or "").strip()
    password = str(req.get("password") or "")
    security = str(req.get("security") or "wpa").strip().lower()
    hidden = bool(req.get("hidden", False))

    if not ssid:
        emit(False, "Enter a network name (SSID)")
        sys.exit(1)

    if security != "open" and len(password) > 0 and len(password) < 8:
        emit(False, "Wi-Fi password must be at least 8 characters", needPassword=True)
        sys.exit(1)

    ifname = get_wifi_ifname()
    before_profiles = list_wifi_profiles()
    existing_uuids = find_profiles_for_ssid(ssid)

    # 1. Saved profile activation when no new password is supplied (unless explicitly adding Open manual network)
    if existing_uuids and not password and not (hidden and security == "open"):
        target_uuid = existing_uuids[0]
        if hidden:
            run_cmd(["nmcli", "connection", "modify", "uuid", target_uuid, "802-11-wireless.hidden", "yes"], timeout=4)
            run_cmd(["nmcli", "device", "wifi", "rescan", "ifname", ifname, "ssid", ssid], timeout=5)
            time.sleep(1.1)
        rc, out = run_cmd(["nmcli", "--wait", "20", "connection", "up", "uuid", target_uuid, "ifname", ifname], timeout=23)
        if rc == 0:
            emit(True, f"Connected to {ssid}")
            sys.exit(0)
        msg, need_pw = classify_nm_error(out)
        emit(False, msg, needPassword=need_pw)
        sys.exit(1)

    # 2. If user supplied a new password (or explicit open mode) and old profiles exist for this SSID, replace cleanly
    if existing_uuids and (password or security == "open"):
        for u in existing_uuids:
            run_cmd(["nmcli", "connection", "delete", "uuid", u], timeout=5)
        before_profiles = list_wifi_profiles()

    # 3. Manual / Hidden network flow: send directed probe first so wpa_supplicant discovers hidden AP capabilities
    visible_in_scan, scanned_sec = is_ssid_visible_in_scan(ifname, ssid)
    if hidden and not visible_in_scan:
        run_cmd(["nmcli", "device", "wifi", "rescan", "ifname", ifname, "ssid", ssid], timeout=5)
        time.sleep(1.25)
        visible_in_scan, scanned_sec = is_ssid_visible_in_scan(ifname, ssid)

    # 4. Primary connect attempt via `nmcli device wifi connect`
    cmd = ["nmcli", "--wait", "22", "device", "wifi", "connect", ssid, "ifname", ifname]
    if security != "open" and password:
        cmd += ["password", password]
    if hidden and not visible_in_scan:
        cmd += ["hidden", "yes"]

    rc, out = run_cmd(cmd, timeout=25)
    if rc == 0:
        # Ensure hidden flag stays persisted on the saved profile so future auto-reconnects probe it automatically
        if hidden:
            for u in find_profiles_for_ssid(ssid):
                run_cmd(["nmcli", "connection", "modify", "uuid", u, "802-11-wireless.hidden", "yes"], timeout=4)
        emit(True, f"Connected to {ssid}")
        sys.exit(0)

    cleanup_new_profiles(before_profiles)

    # 5. Fallback for Hidden APs where `nmcli dev wifi connect` could not match a blank-SSID beacon
    if hidden:
        if security == "open" or not password:
            rc2, out2 = connect_via_explicit_hidden_profile(ifname, ssid, "", "open")
            if rc2 == 0:
                emit(True, f"Connected to {ssid}")
                sys.exit(0)
            cleanup_new_profiles(before_profiles)
            msg, need_pw = classify_nm_error(out2)
            emit(False, msg, needPassword=need_pw)
            sys.exit(1)
        else:
            # Try WPA2-PSK/WPA3 mixed (`wpa-psk`) first, then pure WPA3 (`sae`) if router is WPA3-only
            for km in ("wpa-psk", "sae"):
                rc2, out2 = connect_via_explicit_hidden_profile(ifname, ssid, password, "wpa", key_mgmt=km)
                if rc2 == 0:
                    emit(True, f"Connected to {ssid}")
                    sys.exit(0)
                cleanup_new_profiles(before_profiles)
            msg, need_pw = classify_nm_error(out2)
            emit(False, msg, needPassword=need_pw)
            sys.exit(1)

    msg, need_pw = classify_nm_error(out)
    emit(False, msg, needPassword=need_pw)
    sys.exit(1)


if __name__ == "__main__":
    main()
