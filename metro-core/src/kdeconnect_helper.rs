use crate::http_tls;
use crate::json::{self, Json};
use crate::sys;
use std::collections::{HashMap, HashSet};
use std::net::UdpSocket;
use std::path::Path;
use std::thread;
use std::time::Duration;

fn qdbus_val(path: &str, prop: &str, extra: &[&str]) -> String {
    let mut args = vec!["org.kde.kdeconnect", path, prop];
    args.extend_from_slice(extra);
    let res = sys::run_cmd("qdbus6", &args, None, 2000);
    if res.code == 0 {
        res.stdout.trim().to_string()
    } else {
        String::new()
    }
}

fn ensure_daemon() -> bool {
    if !qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.selfId", &[]).is_empty() {
        return true;
    }
    if Path::new("/usr/bin/kdeconnectd").exists() {
        sys::spawn_detached("/usr/bin/kdeconnectd", &[]);
        for _ in 0..8 {
            thread::sleep(Duration::from_millis(150));
            if !qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.selfId", &[]).is_empty()
            {
                return true;
            }
        }
    }
    !qdbus_val("/modules/kdeconnect", "org.kde.kdeconnect.daemon.selfId", &[]).is_empty()
}

pub fn get_local_ip() -> String {
    if let Ok(sock) = UdpSocket::bind("0.0.0.0:0") {
        if sock.connect("10.255.255.255:1").is_ok() {
            if let Ok(addr) = sock.local_addr() {
                let ip = addr.ip().to_string();
                if !ip.starts_with("127.") {
                    return ip;
                }
            }
        }
    }
    let res = sys::run_cmd("ip", &["-4", "-br", "addr"], None, 2000);
    if res.code == 0 {
        for line in res.stdout.lines() {
            let parts: Vec<&str> = line.split_whitespace().collect();
            if parts.len() >= 3 && parts[0] != "lo" {
                return parts[2].split('/').next().unwrap_or("").to_string();
            }
        }
    }
    String::new()
}

fn get_custom_ips() -> Vec<String> {
    let raw = qdbus_val(
        "/modules/kdeconnect",
        "org.kde.kdeconnect.daemon.customDevices",
        &[],
    );
    raw.lines()
        .map(|l| l.trim().to_string())
        .filter(|l| !l.is_empty())
        .collect()
}

fn set_custom_ips(ips: &[String]) {
    let mut clean = Vec::new();
    for ip in ips {
        let s = ip.trim();
        if !s.is_empty() && !clean.iter().any(|x| x == s) {
            clean.push(s.to_string());
        }
    }
    let variant = if clean.is_empty() {
        "<@as []>".to_string()
    } else {
        let quoted: Vec<String> = clean
            .iter()
            .map(|x| format!("'{}'", x.replace('\'', "")))
            .collect();
        format!("<[{}]>", quoted.join(", "))
    };
    let _ = sys::run_cmd(
        "gdbus",
        &[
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
            &variant,
        ],
        None,
        3000,
    );
    let _ = qdbus_val(
        "/modules/kdeconnect",
        "org.kde.kdeconnect.daemon.forceOnNetworkChange",
        &[],
    );
}

fn build_status(do_refresh: bool) -> Json {
    let host = http_tls::machine_hostname();
    if !ensure_daemon() {
        return Json::obj(vec![
            ("daemonRunning", Json::Bool(false)),
            ("selfName", Json::Str(host)),
            ("localIp", Json::Str(get_local_ip())),
            ("customIps", Json::Array(Vec::new())),
            ("devices", Json::Array(Vec::new())),
        ]);
    }

    if do_refresh {
        let _ = qdbus_val(
            "/modules/kdeconnect",
            "org.kde.kdeconnect.daemon.forceOnNetworkChange",
            &[],
        );
        thread::sleep(Duration::from_millis(850));
    }

    let announced = qdbus_val(
        "/modules/kdeconnect",
        "org.kde.kdeconnect.daemon.announcedName",
        &[],
    );
    let self_name = if announced.is_empty() { host } else { announced };
    let pair_reqs: HashSet<String> = qdbus_val(
        "/modules/kdeconnect",
        "org.kde.kdeconnect.daemon.pairingRequests",
        &[],
    )
    .lines()
    .map(|l| l.trim().to_string())
    .filter(|l| !l.is_empty())
    .collect();

    let mut dev_ids: Vec<String> = qdbus_val(
        "/modules/kdeconnect",
        "org.kde.kdeconnect.daemon.devices",
        &["false", "false"],
    )
    .lines()
    .map(|l| l.trim().to_string())
    .filter(|l| !l.is_empty())
    .collect();

    // Secondary fallback from kdeconnect-cli -l
    let cli_res = sys::run_cmd("kdeconnect-cli", &["-l"], None, 3000);
    let mut cli_map: HashMap<String, (String, String)> = HashMap::new();
    for line in cli_res.stdout.lines() {
        let t = line.trim();
        if let Some(rest) = t.strip_prefix("- ") {
            if let Some((nm, after_colon)) = rest.split_once(": ") {
                if let Some((cid, paren)) = after_colon.split_once(" (") {
                    let cid = cid.trim().to_string();
                    let st = paren.trim_end_matches(')').to_lowercase();
                    cli_map.insert(cid.clone(), (nm.trim().to_string(), st));
                    if !dev_ids.contains(&cid) {
                        dev_ids.push(cid);
                    }
                }
            }
        }
    }

    let mut rows: Vec<(bool, bool, bool, bool, String, Json)> = Vec::new();
    for dev_id in dev_ids {
        let dev_path = format!("/modules/kdeconnect/devices/{}", dev_id);
        let mut name = qdbus_val(&dev_path, "org.kde.kdeconnect.device.name", &[]);
        let dev_type_raw = qdbus_val(&dev_path, "org.kde.kdeconnect.device.type", &[]);
        let dev_type = if dev_type_raw.is_empty() {
            "smartphone".to_string()
        } else {
            dev_type_raw
        };
        let reach_s = qdbus_val(&dev_path, "org.kde.kdeconnect.device.isReachable", &[]).to_lowercase();
        let pair_s = qdbus_val(&dev_path, "org.kde.kdeconnect.device.isPaired", &[]).to_lowercase();
        let trust_s = qdbus_val(&dev_path, "org.kde.kdeconnect.device.isTrusted", &[]).to_lowercase();
        let req_peer_s = qdbus_val(&dev_path, "org.kde.kdeconnect.device.isPairRequestedByPeer", &[]).to_lowercase();
        let req_us_s = qdbus_val(&dev_path, "org.kde.kdeconnect.device.isPairRequested", &[]).to_lowercase();
        let has_req_s = qdbus_val(&dev_path, "org.kde.kdeconnect.device.hasPairingRequests", &[]).to_lowercase();

        if name.is_empty() {
            if let Some((cn, _)) = cli_map.get(&dev_id) {
                name = cn.clone();
            }
        }
        if name.is_empty() {
            name = dev_id.clone();
        }

        let reachable = if reach_s == "true" || reach_s == "false" {
            reach_s == "true"
        } else if let Some((_, st)) = cli_map.get(&dev_id) {
            st.contains("reachable") && !st.contains("not reachable")
        } else {
            false
        };

        let paired = if pair_s == "true" || trust_s == "true" {
            true
        } else if pair_s == "false" && (trust_s.is_empty() || trust_s == "false") {
            false
        } else if let Some((_, st)) = cli_map.get(&dev_id) {
            st.contains("paired") && !st.contains("not paired")
        } else {
            false
        };

        let has_pair_req =
            pair_reqs.contains(&dev_id) || req_peer_s == "true" || has_req_s == "true";
        let pair_req_by_us = req_us_s == "true";

        let obj = Json::obj(vec![
            ("id", Json::Str(dev_id)),
            ("name", Json::Str(name.clone())),
            ("type", Json::Str(dev_type)),
            ("paired", Json::Bool(paired)),
            ("reachable", Json::Bool(reachable)),
            ("hasPairingRequest", Json::Bool(has_pair_req)),
            ("pairRequestedByUs", Json::Bool(pair_req_by_us)),
        ]);
        rows.push((
            !has_pair_req,
            !(paired && reachable),
            !reachable,
            !paired,
            name.to_lowercase(),
            obj,
        ));
    }

    rows.sort_by(|a, b| {
        a.0.cmp(&b.0)
            .then_with(|| a.1.cmp(&b.1))
            .then_with(|| a.2.cmp(&b.2))
            .then_with(|| a.3.cmp(&b.3))
            .then_with(|| a.4.cmp(&b.4))
    });

    Json::obj(vec![
        ("daemonRunning", Json::Bool(true)),
        ("selfName", Json::Str(self_name)),
        ("localIp", Json::Str(get_local_ip())),
        (
            "customIps",
            Json::Array(get_custom_ips().into_iter().map(Json::Str).collect()),
        ),
        ("devices", Json::Array(rows.into_iter().map(|r| r.5).collect())),
    ])
}

pub fn run(args: &[String]) {
    let action = args.first().map(|s| s.as_str()).unwrap_or("list");
    let arg = args.get(1).map(|s| s.as_str()).unwrap_or("");

    match action {
        "list" => json::emit(&build_status(false)),
        "refresh" => json::emit(&build_status(true)),
        "add-ip" if !arg.is_empty() => {
            ensure_daemon();
            let mut ips = get_custom_ips();
            let clean = arg.trim().to_string();
            if !ips.contains(&clean) {
                ips.push(clean);
            }
            set_custom_ips(&ips);
            thread::sleep(Duration::from_millis(850));
            json::emit(&build_status(false));
        }
        "remove-ip" if !arg.is_empty() => {
            ensure_daemon();
            let ips: Vec<String> = get_custom_ips()
                .into_iter()
                .filter(|x| x != arg.trim())
                .collect();
            set_custom_ips(&ips);
            json::emit(&build_status(false));
        }
        "ping" if !arg.is_empty() => {
            let msg = format!("Ping from {}", http_tls::machine_hostname());
            let _ = sys::run_cmd("kdeconnect-cli", &["-d", arg, "--ping-msg", &msg], None, 4000);
        }
        "ring" if !arg.is_empty() => {
            let _ = sys::run_cmd("kdeconnect-cli", &["-d", arg, "--ring"], None, 4000);
        }
        "pair" if !arg.is_empty() => {
            let p = format!("/modules/kdeconnect/devices/{}", arg);
            let r = sys::run_cmd(
                "qdbus6",
                &["org.kde.kdeconnect", &p, "org.kde.kdeconnect.device.requestPairing"],
                None,
                3000,
            );
            if r.code != 0 {
                let _ = sys::run_cmd("kdeconnect-cli", &["-d", arg, "--pair"], None, 4000);
            }
        }
        "accept" if !arg.is_empty() => {
            let p = format!("/modules/kdeconnect/devices/{}", arg);
            let _ = sys::run_cmd(
                "qdbus6",
                &["org.kde.kdeconnect", &p, "org.kde.kdeconnect.device.acceptPairing"],
                None,
                3000,
            );
        }
        "reject" if !arg.is_empty() => {
            let p = format!("/modules/kdeconnect/devices/{}", arg);
            let r = sys::run_cmd(
                "qdbus6",
                &["org.kde.kdeconnect", &p, "org.kde.kdeconnect.device.cancelPairing"],
                None,
                3000,
            );
            if r.code != 0 {
                let _ = sys::run_cmd(
                    "qdbus6",
                    &["org.kde.kdeconnect", &p, "org.kde.kdeconnect.device.rejectPairing"],
                    None,
                    3000,
                );
            }
        }
        "unpair" if !arg.is_empty() => {
            let p = format!("/modules/kdeconnect/devices/{}", arg);
            let r = sys::run_cmd(
                "qdbus6",
                &["org.kde.kdeconnect", &p, "org.kde.kdeconnect.device.unpair"],
                None,
                3000,
            );
            if r.code != 0 {
                let _ = sys::run_cmd("kdeconnect-cli", &["-d", arg, "--unpair"], None, 4000);
            }
        }
        "share-clip" if !arg.is_empty() => {
            let clip = sys::run_cmd("wl-paste", &["--no-newline"], None, 2000);
            if clip.code == 0 && !clip.stdout.is_empty() {
                let _ = sys::run_cmd(
                    "kdeconnect-cli",
                    &["-d", arg, "--share-text", &clip.stdout],
                    None,
                    4000,
                );
            }
        }
        "share-file" if !arg.is_empty() => {
            let home = sys::home_dir().to_string_lossy().into_owned();
            let r = sys::run_cmd(
                "kdialog",
                &["--title", "Send File", "--getopenfilename", &home],
                None,
                120000,
            );
            let fpath = r.stdout.trim();
            if r.code == 0 && !fpath.is_empty() {
                let _ = sys::run_cmd("kdeconnect-cli", &["-d", arg, "--share", fpath], None, 8000);
            }
        }
        "browse" if !arg.is_empty() => {
            let has_sshfs = sys::run_cmd("which", &["sshfs"], None, 2000).code == 0;
            if !has_sshfs {
                let _ = sys::run_cmd(
                    "notify-send",
                    &[
                        "-a",
                        "KDE Connect",
                        "Browse Files",
                        "Install sshfs to browse phone storage.",
                    ],
                    None,
                    3000,
                );
                return;
            }
            let sftp_path = format!("/modules/kdeconnect/devices/{}/sftp", arg);
            let _ = sys::run_cmd(
                "qdbus6",
                &[
                    "org.kde.kdeconnect",
                    &sftp_path,
                    "org.kde.kdeconnect.device.sftp.mountAndWait",
                ],
                None,
                12000,
            );
            let mp = qdbus_val(
                &sftp_path,
                "org.kde.kdeconnect.device.sftp.mountPoint",
                &[],
            );
            if !mp.is_empty() && Path::new(&mp).is_dir() {
                sys::spawn_detached("dolphin", &[&mp]);
            } else {
                let _ = sys::run_cmd(
                    "notify-send",
                    &[
                        "-a",
                        "KDE Connect",
                        "Browse Files",
                        "Unable to mount phone storage. Enable Filesystem Expose on phone.",
                    ],
                    None,
                    3000,
                );
            }
        }
        _ => {}
    }
}
