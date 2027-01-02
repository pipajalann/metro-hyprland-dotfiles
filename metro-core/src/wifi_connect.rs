use crate::json::{self, Json};
use crate::sys;
use std::collections::HashMap;
use std::io::{self, BufRead};
use std::thread;
use std::time::Duration;

fn emit(ok: bool, msg: &str, need_pw: Option<bool>) {
    let mut fields = vec![
        ("ok", Json::Bool(ok)),
        ("message", Json::Str(msg.to_string())),
    ];
    if let Some(np) = need_pw {
        fields.push(("needPassword", Json::Bool(np)));
    }
    json::emit(&Json::obj(fields));
}

fn run_nm(args: &[&str], timeout_ms: u64) -> (i32, String) {
    let res = sys::run_cmd("nmcli", args, None, timeout_ms);
    let combined = format!("{}\n{}", res.stdout, res.stderr).trim().to_string();
    (res.code, combined)
}

fn get_wifi_ifname() -> String {
    let (rc, out) = run_nm(&["-t", "-f", "DEVICE,TYPE", "device", "status"], 4000);
    if rc == 0 {
        for ln in out.lines() {
            let mut parts = ln.split(':');
            if let (Some(dev), Some(typ)) = (parts.next(), parts.next()) {
                let d = dev.trim();
                if typ.trim() == "wifi" && !d.is_empty() && d != "ap0" && !d.starts_with("p2p-") {
                    return d.to_string();
                }
            }
        }
    }
    "wlan0".to_string()
}

fn list_wifi_profiles() -> HashMap<String, String> {
    let mut map = HashMap::new();
    let (rc, out) = run_nm(&["-t", "-f", "UUID,TYPE,NAME", "connection", "show"], 4000);
    if rc != 0 {
        return map;
    }
    for ln in out.lines() {
        let first = match ln.find(':') {
            Some(i) => i,
            None => continue,
        };
        let second = match ln[first + 1..].find(':') {
            Some(r) => first + 1 + r,
            None => continue,
        };
        let uuid = ln[..first].trim();
        let ctype = ln[first + 1..second].trim();
        let name = ln[second + 1..].replace("\\:", ":").trim().to_string();
        if !uuid.is_empty() && ctype == "802-11-wireless" {
            map.insert(uuid.to_string(), name);
        }
    }
    map
}

fn find_profiles_for_ssid(ssid: &str) -> Vec<String> {
    list_wifi_profiles()
        .into_iter()
        .filter(|(_, name)| name == ssid)
        .map(|(uuid, _)| uuid)
        .collect()
}

fn cleanup_new_profiles(before: &HashMap<String, String>) {
    for uuid in list_wifi_profiles().keys() {
        if !before.contains_key(uuid) {
            let _ = run_nm(&["connection", "delete", "uuid", uuid], 5000);
        }
    }
}

fn is_ssid_visible_in_scan(ifname: &str, ssid: &str) -> bool {
    let (rc, out) = run_nm(
        &[
            "-t",
            "-f",
            "SSID,SECURITY",
            "device",
            "wifi",
            "list",
            "ifname",
            ifname,
            "--rescan",
            "no",
        ],
        5000,
    );
    if rc != 0 {
        return false;
    }
    for ln in out.lines() {
        if let Some(idx) = ln.rfind(':') {
            let s = ln[..idx].replace("\\:", ":");
            if s.trim() == ssid {
                return true;
            }
        }
    }
    false
}

fn is_hotspot_active() -> bool {
    if std::path::Path::new("/sys/class/net/ap0").exists() {
        return true;
    }
    if let Ok(iface) = std::fs::read_to_string("/run/metro-hotspot/iface") {
        let clean = iface.trim();
        if !clean.is_empty() && std::path::Path::new(&format!("/sys/class/net/{}", clean)).exists()
        {
            return true;
        }
    }
    false
}

fn classify_nm_error(out: &str) -> (&'static str, bool) {
    if is_hotspot_active() {
        return (
            "Turn off Hotspot first to switch Wi-Fi band/channel",
            false,
        );
    }
    let low = out.to_lowercase();
    if low.contains("secrets were required")
        || (low.contains('7') && low.contains("no-secrets"))
        || low.contains("wrong")
        || low.contains("psk")
    {
        return ("Incorrect Wi-Fi password", true);
    }
    if low.contains("no network with ssid") {
        return ("Network not found in range — check SSID spelling", false);
    }
    if low.contains("timed out") || low.contains("timeout") {
        return ("Connection timed out — check password or signal", true);
    }
    ("Incorrect password or connection failed", true)
}

fn connect_via_explicit_hidden_profile(
    ifname: &str,
    ssid: &str,
    password: &str,
    security: &str,
    key_mgmt: &str,
) -> (i32, String) {
    let mut add_args = vec![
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
    ];
    if security != "open" && !password.is_empty() {
        add_args.extend_from_slice(&["wifi-sec.key-mgmt", key_mgmt, "wifi-sec.psk", password]);
    }
    let (rc, out) = run_nm(&add_args, 6000);
    if rc != 0 {
        return (rc, out);
    }
    run_nm(
        &["--wait", "22", "connection", "up", "id", ssid, "ifname", ifname],
        25000,
    )
}

pub fn run() {
    let mut raw = String::new();
    let stdin = io::stdin();
    if stdin.lock().read_line(&mut raw).is_err() || raw.trim().is_empty() {
        emit(false, "Empty request", None);
        std::process::exit(1);
    }
    let req = match json::parse(&raw) {
        Ok(v) => v,
        Err(_) => {
            emit(false, "Invalid request payload", None);
            std::process::exit(1);
        }
    };

    let ssid = req
        .get("ssid")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    let password = req
        .get("password")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let security = req
        .get("security")
        .and_then(|v| v.as_str())
        .unwrap_or("wpa")
        .trim()
        .to_lowercase();
    let hidden = req.get("hidden").and_then(|v| v.as_bool()).unwrap_or(false);

    if ssid.is_empty() {
        emit(false, "Enter a network name (SSID)", None);
        std::process::exit(1);
    }
    if security != "open" && !password.is_empty() && password.chars().count() < 8 {
        emit(
            false,
            "Wi-Fi password must be at least 8 characters",
            Some(true),
        );
        std::process::exit(1);
    }

    let ifname = get_wifi_ifname();
    let mut before_profiles = list_wifi_profiles();
    let existing_uuids = find_profiles_for_ssid(&ssid);

    // 1. Saved profile activation
    if !existing_uuids.is_empty() && password.is_empty() && !(hidden && security == "open") {
        let target_uuid = &existing_uuids[0];
        if hidden {
            let _ = run_nm(
                &["connection", "modify", "uuid", target_uuid, "802-11-wireless.hidden", "yes"],
                4000,
            );
            let _ = run_nm(
                &["device", "wifi", "rescan", "ifname", &ifname, "ssid", &ssid],
                5000,
            );
            thread::sleep(Duration::from_millis(1100));
        }
        let (rc, out) = run_nm(
            &["--wait", "20", "connection", "up", "uuid", target_uuid, "ifname", &ifname],
            23000,
        );
        if rc == 0 {
            emit(true, &format!("Connected to {}", ssid), None);
            return;
        }
        let (msg, need_pw) = classify_nm_error(&out);
        emit(false, msg, Some(need_pw));
        std::process::exit(1);
    }

    // 2. Replace old profiles if new password / explicit open
    if !existing_uuids.is_empty() && (!password.is_empty() || security == "open") {
        for u in &existing_uuids {
            let _ = run_nm(&["connection", "delete", "uuid", u], 5000);
        }
        before_profiles = list_wifi_profiles();
    }

    // 3. Directed hidden probe
    let mut visible = is_ssid_visible_in_scan(&ifname, &ssid);
    if hidden && !visible {
        let _ = run_nm(
            &["device", "wifi", "rescan", "ifname", &ifname, "ssid", &ssid],
            5000,
        );
        thread::sleep(Duration::from_millis(1250));
        visible = is_ssid_visible_in_scan(&ifname, &ssid);
    }

    // 4. Primary connect
    let mut cmd_args = vec![
        "--wait",
        "22",
        "device",
        "wifi",
        "connect",
        ssid.as_str(),
        "ifname",
        ifname.as_str(),
    ];
    if security != "open" && !password.is_empty() {
        cmd_args.extend_from_slice(&["password", password.as_str()]);
    }
    if hidden && !visible {
        cmd_args.extend_from_slice(&["hidden", "yes"]);
    }
    let (rc, out) = run_nm(&cmd_args, 25000);
    if rc == 0 {
        if hidden {
            for u in find_profiles_for_ssid(&ssid) {
                let _ = run_nm(
                    &["connection", "modify", "uuid", &u, "802-11-wireless.hidden", "yes"],
                    4000,
                );
            }
        }
        emit(true, &format!("Connected to {}", ssid), None);
        return;
    }

    cleanup_new_profiles(&before_profiles);

    // 5. Hidden fallback
    if hidden {
        if security == "open" || password.is_empty() {
            let (rc2, out2) =
                connect_via_explicit_hidden_profile(&ifname, &ssid, "", "open", "wpa-psk");
            if rc2 == 0 {
                emit(true, &format!("Connected to {}", ssid), None);
                return;
            }
            cleanup_new_profiles(&before_profiles);
            let (msg, need_pw) = classify_nm_error(&out2);
            emit(false, msg, Some(need_pw));
            std::process::exit(1);
        } else {
            let mut last_out = String::new();
            for km in ["wpa-psk", "sae"] {
                let (rc2, out2) =
                    connect_via_explicit_hidden_profile(&ifname, &ssid, &password, "wpa", km);
                if rc2 == 0 {
                    emit(true, &format!("Connected to {}", ssid), None);
                    return;
                }
                last_out = out2;
                cleanup_new_profiles(&before_profiles);
            }
            let (msg, need_pw) = classify_nm_error(&last_out);
            emit(false, msg, Some(need_pw));
            std::process::exit(1);
        }
    }

    let (msg, need_pw) = classify_nm_error(&out);
    emit(false, msg, Some(need_pw));
    std::process::exit(1);
}
