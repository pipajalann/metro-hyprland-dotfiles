#!/usr/bin/env python3
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time


def run_out(cmd, timeout=4):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
        return r.stdout.strip(), r.returncode
    except Exception:
        return "", 1


def qdbus_val(path, prop, args=None):
    cmd = ["qdbus6", "org.kde.kdeconnect", path, prop]
    if args:
        cmd.extend(args)
    out, rc = run_out(cmd, timeout=2)
    return out if rc == 0 else ""


def ensure_daemon():
    self_id = qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.selfId")
    if self_id:
        return True
    if os.path.exists("/usr/bin/kdeconnectd"):
        try:
            subprocess.Popen(
                ["/usr/bin/kdeconnectd"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            for _ in range(8):
                time.sleep(0.15)
                if qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.selfId"):
                    break
        except Exception:
            pass
    return bool(qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.selfId"))


def get_local_ip():
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(0.2)
        s.connect(("10.255.255.255", 1))
        ip = s.getsockname()[0]
        s.close()
        if ip and not ip.startswith("127."):
            return ip
    except Exception:
        pass
    out, rc = run_out(["ip", "-4", "-br", "addr"])
    if rc == 0:
        for line in out.splitlines():
            parts = line.split()
            if len(parts) >= 3 and parts[0] != "lo":
                return parts[2].split("/")[0]
    return ""


def get_custom_ips():
    raw = qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.customDevices")
    if not raw:
        return []
    return [ln.strip() for ln in raw.splitlines() if ln.strip()]


def set_custom_ips(ip_list):
    clean = []
    for ip in ip_list:
        s = ip.strip()
        if s and s not in clean:
            clean.append(s)
    quoted = ", ".join("'" + x.replace("'", "") + "'" for x in clean)
    variant = f"<[{quoted}]>" if clean else "<@as []>"
    run_out(
        [
            "gdbus",
            "call",
            "--session",
            "--dest",
            "org.kde.kdeconnect",
            "--object-path",
            "/modules/kdeconnect",
            "--method",
            "org.freedesktop.DBus.Properties.Set",
            "org.kde.kdeconnect.daemon",
            "customDevices",
            variant,
        ],
        timeout=3,
    )
    qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.forceOnNetworkChange")


def build_status(do_refresh=False):
    running = ensure_daemon()
    if not running:
        return {
            "daemonRunning": False,
            "selfName": socket.gethostname(),
            "localIp": get_local_ip(),
            "customIps": [],
            "devices": [],
        }

    if do_refresh:
        qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.forceOnNetworkChange")
        time.sleep(0.85)

    self_name = qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.announcedName") or socket.gethostname()
    pair_reqs = set(
        x.strip()
        for x in qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.pairingRequests").splitlines()
        if x.strip()
    )
    dev_ids = [
        x.strip()
        for x in qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.devices", ["false", "false"]).splitlines()
        if x.strip()
    ]

    # Secondary fallback from kdeconnect-cli -l if any IDs were missed
    cli_out, _ = run_out(["kdeconnect-cli", "-l"])
    cli_pat = re.compile(r"^-\s+(.+?):\s+([A-Za-z0-9_-]+)\s+\((.+)\)$")
    cli_map = {}
    for line in cli_out.splitlines():
        m = cli_pat.match(line.strip())
        if m:
            cid = m.group(2).strip()
            cli_map[cid] = (m.group(1).strip(), m.group(3).lower())
            if cid not in dev_ids:
                dev_ids.append(cid)

    devices = []
    for dev_id in dev_ids:
        dev_path = f"/modules/kdeconnect/devices/{dev_id}"
        name = qdbus_val(dev_path, "org.kde.kdeconnect.device.name")
        dev_type = qdbus_val(dev_path, "org.kde.kdeconnect.device.type") or "smartphone"
        reach_s = qdbus_val(dev_path, "org.kde.kdeconnect.device.isReachable").lower()
        pair_s = qdbus_val(dev_path, "org.kde.kdeconnect.device.isPaired").lower()
        trust_s = qdbus_val(dev_path, "org.kde.kdeconnect.device.isTrusted").lower()
        req_peer_s = qdbus_val(dev_path, "org.kde.kdeconnect.device.isPairRequestedByPeer").lower()
        req_us_s = qdbus_val(dev_path, "org.kde.kdeconnect.device.isPairRequested").lower()
        has_req_s = qdbus_val(dev_path, "org.kde.kdeconnect.device.hasPairingRequests").lower()

        if not name and dev_id in cli_map:
            name = cli_map[dev_id][0]
        if not name:
            name = dev_id

        if reach_s in ("true", "false"):
            reachable = reach_s == "true"
        elif dev_id in cli_map:
            st = cli_map[dev_id][1]
            reachable = "reachable" in st and "not reachable" not in st
        else:
            reachable = False

        if pair_s == "true" or trust_s == "true":
            paired = True
        elif pair_s == "false" and trust_s in ("", "false"):
            paired = False
        elif dev_id in cli_map:
            st = cli_map[dev_id][1]
            paired = "paired" in st and "not paired" not in st
        else:
            paired = False

        has_pair_req = (dev_id in pair_reqs) or (req_peer_s == "true") or (has_req_s == "true")
        pair_req_by_us = req_us_s == "true"

        devices.append(
            {
                "id": dev_id,
                "name": name,
                "type": dev_type,
                "paired": paired,
                "reachable": reachable,
                "hasPairingRequest": has_pair_req,
                "pairRequestedByUs": pair_req_by_us,
            }
        )

    devices.sort(
        key=lambda d: (
            not d["hasPairingRequest"],
            not (d["paired"] and d["reachable"]),
            not d["reachable"],
            not d["paired"],
            d["name"].lower(),
        )
    )

    return {
        "daemonRunning": True,
        "selfName": self_name,
        "localIp": get_local_ip(),
        "customIps": get_custom_ips(),
        "devices": devices,
    }


def main():
    action = sys.argv[1] if len(sys.argv) > 1 else "list"
    arg = sys.argv[2] if len(sys.argv) > 2 else ""

    if action == "list":
        print(json.dumps(build_status(do_refresh=False), ensure_ascii=False))
    elif action == "refresh":
        print(json.dumps(build_status(do_refresh=True), ensure_ascii=False))
    elif action == "add-ip" and arg:
        ensure_daemon()
        ips = get_custom_ips()
        if arg.strip() not in ips:
            ips.append(arg.strip())
        set_custom_ips(ips)
        time.sleep(0.85)
        print(json.dumps(build_status(do_refresh=False), ensure_ascii=False))
    elif action == "remove-ip" and arg:
        ensure_daemon()
        ips = [x for x in get_custom_ips() if x != arg.strip()]
        set_custom_ips(ips)
        print(json.dumps(build_status(do_refresh=False), ensure_ascii=False))
    elif action == "ping" and arg:
        subprocess.run(["kdeconnect-cli", "-d", arg, "--ping-msg", "Ping from PIPAJALAN"], check=False)
    elif action == "ring" and arg:
        subprocess.run(["kdeconnect-cli", "-d", arg, "--ring"], check=False)
    elif action == "pair" and arg:
        _, rc = run_out(["qdbus6", "org.kde.kdeconnect", f"/modules/kdeconnect/devices/{arg}", "org.kde.kdeconnect.device.requestPairing"])
        if rc != 0:
            subprocess.run(["kdeconnect-cli", "-d", arg, "--pair"], check=False)
    elif action == "accept" and arg:
        run_out(["qdbus6", "org.kde.kdeconnect", f"/modules/kdeconnect/devices/{arg}", "org.kde.kdeconnect.device.acceptPairing"])
    elif action == "reject" and arg:
        _, rc = run_out(["qdbus6", "org.kde.kdeconnect", f"/modules/kdeconnect/devices/{arg}", "org.kde.kdeconnect.device.cancelPairing"])
        if rc != 0:
            run_out(["qdbus6", "org.kde.kdeconnect", f"/modules/kdeconnect/devices/{arg}", "org.kde.kdeconnect.device.rejectPairing"])
    elif action == "unpair" and arg:
        _, rc = run_out(["qdbus6", "org.kde.kdeconnect", f"/modules/kdeconnect/devices/{arg}", "org.kde.kdeconnect.device.unpair"])
        if rc != 0:
            subprocess.run(["kdeconnect-cli", "-d", arg, "--unpair"], check=False)
    elif action == "share-clip" and arg:
        clip, rc = run_out(["wl-paste", "--no-newline"])
        if rc == 0 and clip:
            subprocess.run(["kdeconnect-cli", "-d", arg, "--share-text", clip], check=False)
    elif action == "share-file" and arg:
        fpath, rc = run_out(["kdialog", "--title", "Send File", "--getopenfilename", os.path.expanduser("~")], timeout=120)
        if rc == 0 and fpath:
            subprocess.run(["kdeconnect-cli", "-d", arg, "--share", fpath], check=False)
    elif action == "browse" and arg:
        if not shutil.which("sshfs"):
            subprocess.run(["notify-send", "-a", "KDE Connect", "Browse Files", "Install sshfs to browse phone storage."], check=False)
            return
        sftp_path = f"/modules/kdeconnect/devices/{arg}/sftp"
        run_out(["qdbus6", "org.kde.kdeconnect", sftp_path, "org.kde.kdeconnect.device.sftp.mountAndWait"], timeout=12)
        mp = qdbus_val(sftp_path, "org.kde.kdeconnect.device.sftp.mountPoint")
        if mp and os.path.isdir(mp):
            subprocess.Popen(
                ["dolphin", mp],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        else:
            subprocess.run(["notify-send", "-a", "KDE Connect", "Browse Files", "Unable to mount phone storage. Enable Filesystem Expose on phone."], check=False)


if __name__ == "__main__":
    main()
