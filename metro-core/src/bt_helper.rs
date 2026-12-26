use crate::json::{self, Json};
use crate::sys;
use std::os::unix::io::{FromRawFd, RawFd};
use std::process::{Child, Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

const A2DP_SINK_UUID: &str = "0000110b-0000-1000-8000-00805f9b34fb";

fn is_valid_mac(s: &str) -> bool {
    let parts: Vec<&str> = s.split(':').collect();
    parts.len() == 6
        && parts
            .iter()
            .all(|p| p.len() == 2 && p.bytes().all(|b| b.is_ascii_hexdigit()))
}

fn strip_ansi(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == 0x1B && i + 1 < bytes.len() && bytes[i + 1] == b'[' {
            i += 2;
            while i < bytes.len() && !bytes[i].is_ascii_alphabetic() {
                i += 1;
            }
            if i < bytes.len() {
                i += 1;
            }
        } else if bytes[i] == b'\r' {
            i += 1;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    String::from_utf8_lossy(&out).into_owned()
}

struct BtInfo {
    available: bool,
    paired: bool,
    connected: bool,
    services_resolved: bool,
    is_audio: bool,
    has_a2dp_sink: bool,
}

fn line_yes(low: &str, key: &str) -> bool {
    low.lines().any(|ln| {
        let t = ln.trim();
        t.strip_prefix(key)
            .map(|r| r.trim().starts_with("yes"))
            .unwrap_or(false)
    })
}

fn get_bt_info(mac: &str) -> BtInfo {
    let res = sys::run_cmd("bluetoothctl", &["info", mac], None, 4000);
    let combined = format!("{}\n{}", res.stdout, res.stderr);
    let low = combined.to_lowercase();
    if res.code != 0 || low.contains("not available") {
        return BtInfo {
            available: false,
            paired: false,
            connected: false,
            services_resolved: false,
            is_audio: false,
            has_a2dp_sink: false,
        };
    }
    let is_audio = low.contains(A2DP_SINK_UUID)
        || low.contains("audio sink")
        || low.contains("handsfree")
        || low.contains("headset")
        || low.contains("icon: audio-");
    let has_a2dp_sink = low.contains(A2DP_SINK_UUID) || low.contains("audio sink");
    BtInfo {
        available: true,
        paired: line_yes(&low, "paired:"),
        connected: line_yes(&low, "connected:"),
        services_resolved: line_yes(&low, "servicesresolved:"),
        is_audio,
        has_a2dp_sink,
    }
}

fn find_pipewire_bt_audio(mac: &str) -> bool {
    let mac_u = mac.to_uppercase().replace(':', "_");
    let mac_l = mac.to_lowercase().replace(':', "_");

    let s1 = sys::run_cmd("pactl", &["list", "sinks", "short"], None, 3000);
    for ln in s1.stdout.lines() {
        let mut parts = ln.split_whitespace();
        let _idx = parts.next();
        if let Some(name) = parts.next() {
            if name.contains(&mac_u) || name.contains(&mac_l) {
                let _ = sys::run_cmd("pactl", &["set-default-sink", name], None, 3000);
                return true;
            }
        }
    }

    let c1 = sys::run_cmd("pactl", &["list", "cards"], None, 4000);
    if c1.stdout.contains(&mac_u) || c1.stdout.contains(&mac_l) {
        let mut card_name = String::new();
        let mut in_target = false;
        let mut in_profiles = false;
        let mut candidates: Vec<String> = Vec::new();

        for ln in c1.stdout.lines() {
            let s = ln.trim();
            if let Some(rest) = s.strip_prefix("Name:") {
                let cname = rest.trim();
                if cname.contains(&mac_u) || cname.contains(&mac_l) {
                    card_name = cname.to_string();
                    in_target = true;
                    in_profiles = false;
                } else {
                    if in_target {
                        break;
                    }
                    in_target = false;
                }
            } else if in_target {
                if s.starts_with("Profiles:") {
                    in_profiles = true;
                } else if s.starts_with("Active Profile:") || s.starts_with("Ports:") {
                    in_profiles = false;
                } else if in_profiles {
                    if let Some((prof_raw, _)) = s.split_once(':') {
                        let prof = prof_raw.trim();
                        if !prof.is_empty()
                            && prof != "off"
                            && !s.to_lowercase().contains("available: no")
                        {
                            candidates.push(prof.to_string());
                        }
                    }
                }
            }
        }

        if !card_name.is_empty() && !candidates.is_empty() {
            let best = candidates
                .iter()
                .find(|c| *c == "a2dp-sink" || c.starts_with("a2dp-sink"))
                .or_else(|| {
                    candidates
                        .iter()
                        .find(|c| *c == "headset-head-unit" || c.starts_with("headset-head-unit"))
                })
                .unwrap_or(&candidates[0]);
            let _ = sys::run_cmd("pactl", &["set-card-profile", &card_name, best], None, 3000);
            thread::sleep(Duration::from_millis(450));

            let s2 = sys::run_cmd("pactl", &["list", "sinks", "short"], None, 3000);
            for ln in s2.stdout.lines() {
                let mut parts = ln.split_whitespace();
                let _idx = parts.next();
                if let Some(name) = parts.next() {
                    if name.contains(&mac_u) || name.contains(&mac_l) {
                        let _ = sys::run_cmd("pactl", &["set-default-sink", name], None, 3000);
                        return true;
                    }
                }
            }
        }
    }
    false
}

fn wait_for_pipewire_audio(mac: &str, timeout_ms: u64) -> bool {
    let deadline = Instant::now() + Duration::from_millis(timeout_ms);
    while Instant::now() < deadline {
        if find_pipewire_bt_audio(mac) {
            return true;
        }
        thread::sleep(Duration::from_millis(350));
    }
    find_pipewire_bt_audio(mac)
}

struct BtCtlSession {
    master_fd: RawFd,
    child: Child,
    log: String,
}

impl BtCtlSession {
    fn open() -> Option<Self> {
        let (mfd, sfd) = sys::open_pty().ok()?;
        let s_in = unsafe { Stdio::from_raw_fd(sfd) };
        let s_out_fd = unsafe { dup_fd(sfd) };
        let s_err_fd = unsafe { dup_fd(sfd) };
        if s_out_fd < 0 || s_err_fd < 0 {
            sys::close_fd(mfd);
            if s_out_fd >= 0 {
                sys::close_fd(s_out_fd);
            }
            if s_err_fd >= 0 {
                sys::close_fd(s_err_fd);
            }
            drop(s_in);
            return None;
        }
        let child = match Command::new("bluetoothctl")
            .env("LANG", "C")
            .env("LC_ALL", "C")
            .env("TERM", "dumb")
            .stdin(s_in)
            .stdout(unsafe { Stdio::from_raw_fd(s_out_fd) })
            .stderr(unsafe { Stdio::from_raw_fd(s_err_fd) })
            .spawn()
        {
            Ok(c) => c,
            Err(_) => {
                sys::close_fd(mfd);
                return None;
            }
        };

        let mut sess = Self {
            master_fd: mfd,
            child,
            log: String::new(),
        };
        sess.pump(250);
        sess.send("power on");
        sess.send("agent KeyboardDisplay");
        sess.send("default-agent");
        sess.pump(250);
        Some(sess)
    }

    fn send(&self, cmd: &str) {
        let line = format!("{}\n", cmd);
        sys::fd_write_all(self.master_fd, line.as_bytes());
    }

    fn pump(&mut self, duration_ms: u64) {
        let deadline = Instant::now() + Duration::from_millis(duration_ms);
        let mut buf = [0u8; 2048];
        while Instant::now() < deadline {
            let rem = deadline
                .saturating_duration_since(Instant::now())
                .as_millis()
                .clamp(20, 150) as i32;
            if sys::poll_readable(self.master_fd, rem) > 0 {
                let n = sys::fd_read(self.master_fd, &mut buf);
                if n <= 0 {
                    break;
                }
                let txt = strip_ansi(&String::from_utf8_lossy(&buf[..n as usize]));
                self.log.push_str(&txt);
                let low = txt.to_lowercase();
                if low.contains("(yes/no)")
                    || low.contains("confirm passkey")
                    || low.contains("authorize service")
                {
                    self.send("yes");
                }
            }
        }
    }
}

impl Drop for BtCtlSession {
    fn drop(&mut self) {
        self.send("scan off");
        self.send("quit");
        self.pump(150);
        sys::terminate_pid(self.child.id());
        let _ = self.child.kill();
        let _ = self.child.wait();
        sys::close_fd(self.master_fd);
    }
}

unsafe extern "C" {
    fn dup(oldfd: i32) -> i32;
}

unsafe fn dup_fd(fd: RawFd) -> RawFd {
    dup(fd)
}

fn emit_msg(ok: bool, msg: &str) {
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(ok)),
        ("message", Json::Str(msg.to_string())),
    ]));
}

fn connect_or_pair(mac: &str, force_repair: bool) -> i32 {
    let mut bt = match BtCtlSession::open() {
        Some(s) => s,
        None => {
            emit_msg(false, "Failed to launch bluetoothctl");
            return 1;
        }
    };

    let mut info = get_bt_info(mac);
    if force_repair && info.available {
        bt.send(&format!("disconnect {}", mac));
        bt.pump(500);
        bt.send(&format!("remove {}", mac));
        bt.pump(800);
        info = get_bt_info(mac);
    }

    if !info.available {
        bt.send("scan on");
        let mut seen = false;
        let t0 = Instant::now();
        while t0.elapsed() < Duration::from_secs(7) {
            bt.pump(450);
            info = get_bt_info(mac);
            if info.available {
                seen = true;
                break;
            }
        }
        bt.send("scan off");
        bt.pump(350);
        if !seen {
            emit_msg(false, "Device not in range (put device in pairing mode)");
            return 1;
        }
    } else {
        bt.send("scan off");
        bt.pump(350);
    }

    if !info.paired {
        bt.log.clear();
        bt.send(&format!("pair {}", mac));
        let t0 = Instant::now();
        let mut paired_ok = false;
        while t0.elapsed() < Duration::from_secs(16) {
            bt.pump(400);
            info = get_bt_info(mac);
            let low_log = bt.log.to_lowercase();
            if info.paired
                || low_log.contains("pairing successful")
                || low_log.contains("alreadyexists")
            {
                paired_ok = true;
                break;
            }
            if low_log.contains("authenticationfailed")
                || low_log.contains("authenticationcanceled")
                || low_log.contains("authenticationrejected")
                || low_log.contains("connectionattemptfailed")
                || low_log.contains("org.bluez.error.failed")
            {
                break;
            }
        }
        if !paired_ok && !get_bt_info(mac).paired {
            emit_msg(false, "Pairing failed — put device in pairing mode & try again");
            return 1;
        }
        let t_sdp = Instant::now();
        while t_sdp.elapsed() < Duration::from_secs(4) {
            info = get_bt_info(mac);
            if info.services_resolved || info.is_audio {
                break;
            }
            bt.pump(350);
        }
    }

    bt.send(&format!("trust {}", mac));
    bt.pump(200);

    bt.log.clear();
    bt.send(&format!("connect {}", mac));
    let t0 = Instant::now();
    while t0.elapsed() < Duration::from_secs(9) {
        bt.pump(400);
        let low_log = bt.log.to_lowercase();
        if low_log.contains("connection successful")
            || low_log.contains("org.bluez.error.failed")
            || low_log.contains("permission denied")
            || low_log.contains("authenticationfailed")
        {
            break;
        }
        info = get_bt_info(mac);
        if info.connected && (!info.is_audio || find_pipewire_bt_audio(mac)) {
            break;
        }
    }

    info = get_bt_info(mac);
    if !info.is_audio {
        if !info.connected {
            bt.pump(800);
            bt.send(&format!("connect {}", mac));
            let t1 = Instant::now();
            while t1.elapsed() < Duration::from_secs(7) {
                bt.pump(400);
                if get_bt_info(mac).connected {
                    break;
                }
            }
            info = get_bt_info(mac);
        }
        if info.connected {
            emit_msg(true, "Connected");
            return 0;
        }
        emit_msg(false, "Connection failed — check if device is turned on");
        return 1;
    }

    if info.connected && wait_for_pipewire_audio(mac, 3200) {
        emit_msg(true, "Audio connected");
        return 0;
    }

    if info.has_a2dp_sink {
        bt.log.clear();
        bt.send(&format!("connect {} {}", mac, A2DP_SINK_UUID));
        let t1 = Instant::now();
        while t1.elapsed() < Duration::from_secs(7) {
            bt.pump(400);
            if find_pipewire_bt_audio(mac) {
                emit_msg(true, "Audio connected (A2DP)");
                return 0;
            }
            if bt.log.to_lowercase().contains("org.bluez.error.failed") {
                break;
            }
        }
    }

    bt.send(&format!("disconnect {}", mac));
    bt.pump(1100);
    bt.log.clear();
    if info.has_a2dp_sink {
        bt.send(&format!("connect {} {}", mac, A2DP_SINK_UUID));
    } else {
        bt.send(&format!("connect {}", mac));
    }
    let t2 = Instant::now();
    while t2.elapsed() < Duration::from_secs(8) {
        bt.pump(400);
        if get_bt_info(mac).connected && find_pipewire_bt_audio(mac) {
            emit_msg(true, "Audio connected");
            return 0;
        }
        if bt.log.to_lowercase().contains("org.bluez.error.failed") {
            break;
        }
    }

    info = get_bt_info(mac);
    if info.connected && wait_for_pipewire_audio(mac, 2000) {
        emit_msg(true, "Audio connected");
        return 0;
    }

    let low_log = bt.log.to_lowercase();
    if info.connected {
        bt.send(&format!("disconnect {}", mac));
        bt.pump(600);
    }

    if low_log.contains("permission denied") || low_log.contains("authentication") {
        emit_msg(false, "Pairing key out of sync — right-click and choose Re-pair");
    } else if low_log.contains("refused")
        || low_log.contains("would block")
        || low_log.contains("br-connection")
    {
        emit_msg(false, "Audio refused — disconnect device from phone first, or Re-pair");
    } else {
        emit_msg(false, "Could not attach Bluetooth audio — try Re-pair");
    }
    1
}

fn auto_connect_known() -> i32 {
    let res = sys::run_cmd("bluetoothctl", &["devices", "Paired"], None, 4000);
    if res.code != 0 || res.stdout.trim().is_empty() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str(String::new())),
            ("noneReachable", Json::Bool(true)),
        ]));
        return 0;
    }

    let mut candidates: Vec<(u8, String, String, BtInfo)> = Vec::new();
    for ln in res.stdout.lines() {
        let rest = match ln.trim().strip_prefix("Device ") {
            Some(r) => r,
            None => continue,
        };
        let mut parts = rest.splitn(2, ' ');
        let mac = parts.next().unwrap_or("").trim();
        if !is_valid_mac(mac) {
            continue;
        }
        let name = parts.next().unwrap_or(mac).trim().to_string();
        let info = get_bt_info(mac);
        if !info.available || !info.paired {
            continue;
        }
        if info.connected && (!info.is_audio || find_pipewire_bt_audio(mac)) {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("message", Json::Str(String::new())),
                ("alreadyConnected", Json::Bool(true)),
                ("mac", Json::Str(mac.to_string())),
                ("name", Json::Str(name)),
            ]));
            return 0;
        }
        let prio = if info.is_audio { 0 } else { 1 };
        candidates.push((prio, mac.to_string(), name, info));
    }

    candidates.sort_by_key(|c| c.0);

    for (_prio, mac, name, info) in candidates.into_iter().take(4) {
        let _ = sys::run_cmd("bluetoothctl", &["connect", &mac], None, 4000);
        let mut cur = get_bt_info(&mac);
        if !cur.connected && info.is_audio && info.has_a2dp_sink {
            let _ = sys::run_cmd("bluetoothctl", &["connect", &mac, A2DP_SINK_UUID], None, 4000);
            cur = get_bt_info(&mac);
        }
        if cur.connected {
            if !cur.is_audio || wait_for_pipewire_audio(&mac, 3000) {
                json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("message", Json::Str(format!("Connected to {}", name))),
                    ("mac", Json::Str(mac)),
                    ("name", Json::Str(name)),
                ]));
                return 0;
            }
            if cur.has_a2dp_sink {
                let _ = sys::run_cmd("bluetoothctl", &["connect", &mac, A2DP_SINK_UUID], None, 4000);
                if wait_for_pipewire_audio(&mac, 2000) {
                    json::emit(&Json::obj(vec![
                        ("ok", Json::Bool(true)),
                        ("message", Json::Str(format!("Connected to {}", name))),
                        ("mac", Json::Str(mac)),
                        ("name", Json::Str(name)),
                    ]));
                    return 0;
                }
            }
            let _ = sys::run_cmd("bluetoothctl", &["disconnect", &mac], None, 3000);
        }
    }

    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(false)),
        ("message", Json::Str(String::new())),
        ("noneReachable", Json::Bool(true)),
    ]));
    0
}

pub fn run(args: &[String]) {
    let sub = args.first().map(|s| s.as_str()).unwrap_or("");
    if sub == "auto-connect" {
        std::process::exit(auto_connect_known());
    }
    if sub != "connect" || args.len() < 2 {
        emit_msg(false, "Usage: bt-helper connect <MAC> [--repair] | auto-connect");
        std::process::exit(1);
    }
    let mac = args[1].trim();
    if !is_valid_mac(mac) {
        emit_msg(false, "Invalid Bluetooth MAC address");
        std::process::exit(1);
    }
    let repair = args[2..].iter().any(|a| a == "--repair");
    std::process::exit(connect_or_pair(mac, repair));
}
