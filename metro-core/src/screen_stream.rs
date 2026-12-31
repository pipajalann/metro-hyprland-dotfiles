use crate::http_tls::{self, ConnStream};
use crate::json::{self, Json};
use crate::sys;
use std::fs::{self, File};
use std::io::{Read, Write};
use std::net::TcpListener;
use std::os::unix::io::{AsRawFd, FromRawFd};
use std::os::unix::process::CommandExt;
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const PORT: u16 = 8766;
const LOOPBACK_PORT: u16 = 18766;
const AUTO_OFF_SECONDS: u64 = 1800;
const MAX_UPLOAD_BYTES: usize = 50 * 1024 * 1024;
const LOCK_STATE_FILE: &str = "/tmp/metro-locked-devices.json";
const BRIGHTNESS_STATE_FILE: &str = "/tmp/metro-saved-brightness";
const INPUT_IDLE_UNLOCK_SECONDS: u64 = 60;

const SCREEN_HTML_TMPL: &str = include_str!("assets/screen.html");

#[derive(Clone, Copy)]
struct Preset {
    key: &'static str,
    width: u32,
    fps: u32,
    crf: u32,
    grim_scale: &'static str,
}

const PRESETS: &[Preset] = &[
    Preset {
        key: "fast",
        width: 960,
        fps: 30,
        crf: 29,
        grim_scale: "0.5",
    },
    Preset {
        key: "smooth",
        width: 1280,
        fps: 30,
        crf: 27,
        grim_scale: "0.67",
    },
    Preset {
        key: "sharp",
        width: 1920,
        fps: 20,
        crf: 25,
        grim_scale: "1.0",
    },
];

fn find_preset(key: &str) -> Preset {
    PRESETS
        .iter()
        .copied()
        .find(|p| p.key == key)
        .unwrap_or(PRESETS[1])
}

fn quick_key(name: &str) -> Option<(&'static str, &'static str)> {
    match name {
        "enter" => Some(("", "Return")),
        "backspace" => Some(("", "BackSpace")),
        "esc" => Some(("", "Escape")),
        "tab" => Some(("", "Tab")),
        "up" => Some(("", "Up")),
        "down" => Some(("", "Down")),
        "left" => Some(("", "Left")),
        "right" => Some(("", "Right")),
        "ctrl_c" => Some(("CTRL", "c")),
        _ => None,
    }
}

fn get_builtin_input_devices() -> Vec<String> {
    let mut found = Vec::new();
    let res = sys::run_cmd("hyprctl", &["devices", "-j"], None, 2000);
    if res.code == 0 {
        if let Ok(data) = json::parse(&res.stdout) {
            if let Some(kbs) = data.get("keyboards").and_then(|v| v.as_array()) {
                for kb in kbs {
                    if let Some(name) = kb.get("name").and_then(|v| v.as_str()) {
                        if name.to_lowercase().contains("at-translated-set-2-keyboard")
                            && !found.iter().any(|x| x == name)
                        {
                            found.push(name.to_string());
                        }
                    }
                }
            }
            if let Some(mice) = data.get("mice").and_then(|v| v.as_array()) {
                for m in mice {
                    if let Some(name) = m.get("name").and_then(|v| v.as_str()) {
                        let low = name.to_lowercase();
                        if (low.contains("synaptics")
                            || low.contains("trackpoint")
                            || low.contains("elan"))
                            && !found.iter().any(|x| x == name)
                        {
                            found.push(name.to_string());
                        }
                    }
                }
            }
            if let Some(touches) = data.get("touch").and_then(|v| v.as_array()) {
                for t in touches {
                    if let Some(name) = t.get("name").and_then(|v| v.as_str()) {
                        if !name.is_empty() && !found.iter().any(|x| x == name) {
                            found.push(name.to_string());
                        }
                    }
                }
            }
        }
    }
    if found.is_empty() {
        found = vec![
            "at-translated-set-2-keyboard".into(),
            "synaptics-tm3471-020".into(),
            "tpps/2-ibm-trackpoint".into(),
            "elan-touchscreen".into(),
        ];
    }
    found
}

fn state_touchscreen_enabled() -> bool {
    let path = sys::home_dir().join(".config/quickshell/metro/state.json");
    if let Ok(raw) = fs::read_to_string(path) {
        if let Ok(data) = json::parse(&raw) {
            if let Some(b) = data.get("touchscreenEnabled").and_then(|v| v.as_bool()) {
                return b;
            }
        }
    }
    true
}

fn apply_hypr_device_enabled(devices: &[String], enabled: bool) -> Vec<String> {
    let flag = if enabled { "true" } else { "false" };
    let allow_touch = if enabled {
        state_touchscreen_enabled()
    } else {
        true
    };
    let mut applied = Vec::new();
    for name in devices {
        if enabled && !allow_touch && name.to_lowercase().contains("touchscreen") {
            continue;
        }
        let safe = name.replace('\\', "\\\\").replace('"', "\\\"");
        let expr = format!("hl.device({{ name = \"{}\", enabled = {} }})", safe, flag);
        let res = sys::run_cmd("hyprctl", &["eval", &expr], None, 2000);
        if res.code == 0 {
            applied.push(name.clone());
        }
    }
    applied
}

fn read_brightness_pct() -> i32 {
    let res = sys::run_cmd("brightnessctl", &["-m"], None, 2000);
    if res.code == 0 {
        let line = res.stdout.trim();
        let parts: Vec<&str> = line.split(',').collect();
        if parts.len() >= 5 {
            if let (Ok(cur), Ok(mx)) = (parts[2].parse::<f64>(), parts[4].parse::<f64>()) {
                if mx > 0.0 {
                    return ((cur * 100.0) / mx).round().clamp(0.0, 100.0) as i32;
                }
            }
        }
        if parts.len() >= 4 {
            if let Ok(pct) = parts[3].trim().trim_end_matches('%').parse::<i32>() {
                return pct.clamp(0, 100);
            }
        }
    }
    -1
}

fn blackout_lcd() {
    if !Path::new(BRIGHTNESS_STATE_FILE).is_file() {
        let cur = read_brightness_pct();
        let safe_pct = if cur >= 10 { cur } else { 45 };
        let _ = fs::write(BRIGHTNESS_STATE_FILE, safe_pct.to_string());
    }
    let _ = sys::run_cmd("brightnessctl", &["set", "0"], None, 2000);
}

fn restore_lcd() {
    let had_file = Path::new(BRIGHTNESS_STATE_FILE).is_file();
    let pct = if had_file {
        fs::read_to_string(BRIGHTNESS_STATE_FILE)
            .ok()
            .and_then(|s| s.trim().parse::<i32>().ok())
            .map(|v| v.clamp(10, 100))
            .unwrap_or(45)
    } else {
        45
    };
    if had_file || read_brightness_pct() == 0 {
        let pct_arg = format!("{}%", pct);
        let _ = sys::run_cmd("brightnessctl", &["set", &pct_arg], None, 2000);
    }
    if had_file {
        let _ = fs::remove_file(BRIGHTNESS_STATE_FILE);
    }
}

pub fn unlock_builtin_input_standalone() {
    let mut devices = Vec::new();
    if let Ok(raw) = fs::read_to_string(LOCK_STATE_FILE) {
        if let Ok(saved) = json::parse(&raw) {
            let arr = saved
                .get("devices")
                .and_then(|v| v.as_array())
                .or_else(|| saved.as_array());
            if let Some(list) = arr {
                for item in list {
                    if let Some(s) = item.as_str() {
                        if !devices.iter().any(|x| x == s) {
                            devices.push(s.to_string());
                        }
                    }
                }
            }
        }
    }
    for d in get_builtin_input_devices() {
        if !devices.iter().any(|x| x == &d) {
            devices.push(d);
        }
    }
    let _ = apply_hypr_device_enabled(&devices, true);
    let _ = fs::remove_file(LOCK_STATE_FILE);
    restore_lcd();
}

fn dispatch_hypr_key(mods: &str, key: &str) -> Result<(), String> {
    let sm = mods.replace('\\', "\\\\").replace('"', "\\\"");
    let sk = key.replace('\\', "\\\\").replace('"', "\\\"");
    let lua = format!(
        "hl.dispatch(hl.dsp.send_shortcut({{ mods = \"{}\", key = \"{}\" }}))",
        sm, sk
    );
    let res = sys::run_cmd("hyprctl", &["eval", &lua], None, 2000);
    let out = res.stdout.trim();
    if res.code != 0 || (!out.is_empty() && out != "ok") {
        let msg = if !res.stderr.trim().is_empty() {
            res.stderr.trim().to_string()
        } else if !out.is_empty() {
            out.to_string()
        } else {
            "hyprctl eval failed".to_string()
        };
        return Err(msg);
    }
    Ok(())
}

fn paste_remote_text(text: &str, send_enter: bool) -> Result<(), String> {
    if !text.is_empty() {
        let mut child = Command::new("wl-copy")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("wl-copy failed: {}", e))?;
        if let Some(mut cin) = child.stdin.take() {
            let _ = cin.write_all(text.as_bytes());
        }
        let deadline = Instant::now() + Duration::from_secs(2);
        loop {
            match child.try_wait() {
                Ok(Some(_)) => break,
                Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(5)),
                _ => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err("wl-copy timeout".into());
                }
            }
        }

        thread::sleep(Duration::from_millis(35));
        let paste_lua = concat!(
            "local w = hl.get_active_window(); ",
            "local cls = w and tostring(w.class or \"\"):lower() or \"\"; ",
            "local terms = { ",
            "[\"alacritty\"]=true, [\"metro-scratchpad\"]=true, [\"kitty\"]=true, [\"foot\"]=true, ",
            "[\"wezterm\"]=true, [\"org.wezfurlong.wezterm\"]=true, [\"konsole\"]=true, ",
            "[\"org.kde.konsole\"]=true, [\"ghostty\"]=true, [\"com.mitchellh.ghostty\"]=true, ",
            "[\"xfce4-terminal\"]=true, [\"gnome-terminal\"]=true ",
            "}; ",
            "local m = terms[cls] and \"CTRL SHIFT\" or \"CTRL\"; ",
            "hl.dispatch(hl.dsp.send_shortcut({ mods = m, key = \"v\" }))"
        );
        let res = sys::run_cmd("hyprctl", &["eval", paste_lua], None, 2000);
        let out = res.stdout.trim();
        if res.code != 0 || (!out.is_empty() && out != "ok") {
            let msg = if !res.stderr.trim().is_empty() {
                res.stderr.trim().to_string()
            } else if !out.is_empty() {
                out.to_string()
            } else {
                "paste failed".to_string()
            };
            return Err(msg);
        }
    }

    if send_enter {
        if !text.is_empty() {
            thread::sleep(Duration::from_millis(65));
        }
        dispatch_hypr_key("", "Return")?;
    }
    Ok(())
}

fn read_laptop_clipboard() -> String {
    let res = sys::run_cmd("wl-paste", &["--no-newline"], None, 2000);
    if res.code == 0 {
        let mut s = res.stdout;
        if s.chars().count() > 32768 {
            s = s.chars().take(32768).collect();
        }
        s
    } else {
        String::new()
    }
}

fn write_laptop_clipboard(text: &str) -> Result<(), String> {
    let mut child = Command::new("wl-copy")
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("wl-copy failed: {}", e))?;
    if let Some(mut cin) = child.stdin.take() {
        let _ = cin.write_all(text.as_bytes());
    }
    let deadline = Instant::now() + Duration::from_secs(2);
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Ok(None) if Instant::now() < deadline => thread::sleep(Duration::from_millis(5)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return Err("wl-copy timeout".into());
            }
        }
    }
    sys::metro_toast("Clipboard received from phone");
    Ok(())
}

fn sanitize_upload_name(raw: &str) -> String {
    let base = raw
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or("")
        .trim();
    let mut clean: String = base
        .chars()
        .filter(|&c| !c.is_control() && c != '/' && c != '\\' && c != '\0')
        .take(180)
        .collect();
    while clean.starts_with('.') {
        clean.remove(0);
    }
    let clean = clean.trim().to_string();
    if clean.is_empty() {
        format!("phone-upload-{}.bin", sys::unix_millis())
    } else {
        clean
    }
}

fn save_uploaded_file(raw_name: &str, data: &[u8]) -> Result<(String, String), String> {
    let dir = sys::home_dir().join("Downloads/From-Phone");
    fs::create_dir_all(&dir).map_err(|e| format!("mkdir failed: {}", e))?;

    let safe = sanitize_upload_name(raw_name);
    let mut final_name = safe.clone();
    let mut dest = dir.join(&final_name);

    if dest.exists() {
        let (stem, ext) = match safe.rfind('.') {
            Some(idx) if idx > 0 => (&safe[..idx], &safe[idx..]),
            _ => (safe.as_str(), ""),
        };
        for n in 1..1000 {
            let cand = format!("{} ({}){}", stem, n, ext);
            let p = dir.join(&cand);
            if !p.exists() {
                final_name = cand;
                dest = p;
                break;
            }
        }
    }

    fs::write(&dest, data).map_err(|e| format!("write failed: {}", e))?;
    sys::metro_toast(&format!("Uploaded from phone: {}", final_name));
    Ok((final_name, dest.to_string_lossy().into_owned()))
}

fn get_active_monitor() -> (String, u32, u32) {
    let res = sys::run_cmd("hyprctl", &["monitors", "-j"], None, 2000);
    if res.code == 0 {
        if let Ok(Json::Array(mons)) = json::parse(&res.stdout) {
            if !mons.is_empty() {
                let chosen = mons
                    .iter()
                    .find(|m| m.get("focused").and_then(|v| v.as_bool()) == Some(true))
                    .unwrap_or(&mons[0]);
                let name = chosen
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let w = chosen.get("width").and_then(|v| v.as_i64()).unwrap_or(1920) as u32;
                let h = chosen.get("height").and_then(|v| v.as_i64()).unwrap_or(1080) as u32;
                if w > 0 && h > 0 {
                    return (name, w, h);
                }
            }
        }
    }
    (String::new(), 1920, 1080)
}

fn calc_target_dims(mon_w: u32, mon_h: u32, target_w: u32) -> (u32, u32) {
    let w = if mon_w > 0 {
        target_w.min(mon_w)
    } else {
        target_w
    };
    let w = (w / 2 * 2).max(320);
    let h = if mon_w > 0 && mon_h > 0 {
        ((w as f64) * (mon_h as f64) / (mon_w as f64)).round() as u32
    } else {
        ((w as f64) * 9.0 / 16.0).round() as u32
    };
    let h = (h / 2 * 2).max(180);
    (w, h)
}

fn capture_grim_yuv(w: u32, h: u32, scale: &str) -> Option<Vec<u8>> {
    let expected = (w as usize) * (h as usize) * 3 / 2;
    let g = sys::run_cmd_bytes("grim", &["-t", "ppm", "-s", scale, "-"], None, 2500);
    if g.code != 0 || g.stdout.len() < 100 {
        return None;
    }
    let vf = format!("scale={}:{}:flags=fast_bilinear,format=yuv420p", w, h);
    let f = sys::run_cmd_bytes(
        "ffmpeg",
        &[
            "-hide_banner",
            "-loglevel",
            "error",
            "-f",
            "image2pipe",
            "-vcodec",
            "ppm",
            "-i",
            "pipe:0",
            "-vf",
            &vf,
            "-frames:v",
            "1",
            "-f",
            "rawvideo",
            "pipe:1",
        ],
        Some(&g.stdout),
        2500,
    );
    if f.code == 0 && f.stdout.len() == expected {
        Some(f.stdout)
    } else {
        None
    }
}

fn extract_avcc_codec(moov_box: &[u8]) -> String {
    if let Some(idx) = moov_box.windows(4).position(|w| w == b"avcC") {
        if idx + 8 <= moov_box.len() {
            return format!(
                "avc1.{:02x}{:02x}{:02x}",
                moov_box[idx + 5],
                moov_box[idx + 6],
                moov_box[idx + 7]
            );
        }
    }
    "avc1.42c01f".to_string()
}

fn is_avcc_keyframe(mdat_box: &[u8]) -> bool {
    let mut pos = 8usize;
    let n = mdat_box.len();
    while pos + 5 <= n {
        let nal_len = u32::from_be_bytes([
            mdat_box[pos],
            mdat_box[pos + 1],
            mdat_box[pos + 2],
            mdat_box[pos + 3],
        ]) as usize;
        if nal_len == 0 || pos + 4 + nal_len > n {
            break;
        }
        if (mdat_box[pos + 4] & 0x1F) == 5 {
            return true;
        }
        pos += 4 + nal_len;
    }
    false
}

struct StreamState {
    running: bool,
    viewers: usize,
    preset_key: String,
    preset_gen: u64,
    init_seg: Option<Arc<Vec<u8>>>,
    codec: String,
    stream_gen: u64,
    frag_seq: u64,
    frags: Vec<(u64, bool, Arc<Vec<u8>>)>,
}

struct InputLockState {
    locked: bool,
    devices: Vec<String>,
    idle_gen: u64,
}

struct ScreenHub {
    state: Mutex<StreamState>,
    cvar: Condvar,
    stop_session: AtomicBool,
    child_pids: Mutex<Vec<u32>>,
    audio_pids: Mutex<Vec<u32>>,
    input_state: Mutex<InputLockState>,
}

impl ScreenHub {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            state: Mutex::new(StreamState {
                running: true,
                viewers: 0,
                preset_key: "smooth".into(),
                preset_gen: 0,
                init_seg: None,
                codec: "avc1.42c01f".into(),
                stream_gen: 0,
                frag_seq: 0,
                frags: Vec::new(),
            }),
            cvar: Condvar::new(),
            stop_session: AtomicBool::new(false),
            child_pids: Mutex::new(Vec::new()),
            audio_pids: Mutex::new(Vec::new()),
            input_state: Mutex::new(InputLockState {
                locked: false,
                devices: Vec::new(),
                idle_gen: 0,
            }),
        })
    }

    fn register_audio_pid(&self, pid: u32) -> bool {
        if !self.is_running() {
            sys::terminate_pid(pid);
            return false;
        }
        self.audio_pids.lock().unwrap().push(pid);
        true
    }

    fn unregister_audio_pid(&self, pid: u32) {
        self.audio_pids.lock().unwrap().retain(|&p| p != pid);
    }

    fn kill_audio_procs(&self) {
        let pids: Vec<u32> = {
            let mut g = self.audio_pids.lock().unwrap();
            std::mem::take(&mut *g)
        };
        for pid in pids {
            sys::terminate_pid(pid);
        }
    }

    fn register_pid(&self, pid: u32) {
        let mut pids = self.child_pids.lock().unwrap();
        if !self.stop_session.load(Ordering::SeqCst) {
            pids.push(pid);
        } else {
            sys::terminate_pid(pid);
        }
    }

    fn kill_session_procs(&self) {
        self.stop_session.store(true, Ordering::SeqCst);
        let pids: Vec<u32> = {
            let mut g = self.child_pids.lock().unwrap();
            std::mem::take(&mut *g)
        };
        for pid in pids {
            sys::terminate_pid(pid);
        }
    }

    fn set_input_locked(&self, locked: bool, reason: &str) -> (bool, Vec<String>) {
        let mut guard = self.input_state.lock().unwrap();
        guard.idle_gen = guard.idle_gen.wrapping_add(1);
        if locked {
            let devices = get_builtin_input_devices();
            let applied = apply_hypr_device_enabled(&devices, false);
            guard.devices = devices.clone();
            guard.locked = true;
            let payload = Json::obj(vec![
                ("pid", Json::Int(std::process::id() as i64)),
                (
                    "devices",
                    Json::Array(devices.into_iter().map(Json::Str).collect()),
                ),
            ]);
            let _ = fs::write(LOCK_STATE_FILE, payload.to_string_compact());
            blackout_lcd();
            sys::metro_toast("Stealth Lock ON (input + LCD off)");
            (true, applied)
        } else {
            let mut devices = guard.devices.clone();
            if let Ok(raw) = fs::read_to_string(LOCK_STATE_FILE) {
                if let Ok(saved) = json::parse(&raw) {
                    let arr = saved
                        .get("devices")
                        .and_then(|v| v.as_array())
                        .or_else(|| saved.as_array());
                    if let Some(list) = arr {
                        for it in list {
                            if let Some(s) = it.as_str() {
                                if !devices.iter().any(|x| x == s) {
                                    devices.push(s.to_string());
                                }
                            }
                        }
                    }
                }
            }
            if devices.is_empty() {
                devices = get_builtin_input_devices();
            }
            let was_locked = guard.locked
                || Path::new(LOCK_STATE_FILE).is_file()
                || Path::new(BRIGHTNESS_STATE_FILE).is_file();
            let applied = apply_hypr_device_enabled(&devices, true);
            restore_lcd();
            guard.devices.clear();
            guard.locked = false;
            let _ = fs::remove_file(LOCK_STATE_FILE);
            if was_locked {
                let msg = if reason.is_empty() {
                    "Laptop input & LCD UNLOCKED".to_string()
                } else {
                    format!("Laptop input & LCD UNLOCKED ({})", reason)
                };
                sys::metro_toast(&msg);
            }
            (false, applied)
        }
    }

    fn is_input_locked(&self) -> bool {
        self.input_state.lock().unwrap().locked
    }

    fn set_preset(&self, key: &str) {
        if !PRESETS.iter().any(|p| p.key == key) {
            return;
        }
        {
            let mut st = self.state.lock().unwrap();
            if st.preset_key == key {
                return;
            }
            st.preset_key = key.to_string();
            st.preset_gen += 1;
            st.init_seg = None;
            st.frags.clear();
            self.cvar.notify_all();
        }
        self.kill_session_procs();
    }

    fn get_preset_key(&self) -> String {
        self.state.lock().unwrap().preset_key.clone()
    }

    fn add_viewer(&self) {
        {
            let mut st = self.state.lock().unwrap();
            st.viewers += 1;
            self.cvar.notify_all();
        }
        let mut ig = self.input_state.lock().unwrap();
        ig.idle_gen = ig.idle_gen.wrapping_add(1);
    }

    fn remove_viewer(self: &Arc<Self>) {
        let should_stop = {
            let mut st = self.state.lock().unwrap();
            st.viewers = st.viewers.saturating_sub(1);
            self.cvar.notify_all();
            st.viewers == 0
        };
        if should_stop {
            let hub_stop = Arc::clone(self);
            thread::spawn(move || {
                thread::sleep(Duration::from_millis(2500));
                let idle = hub_stop.state.lock().unwrap().viewers == 0;
                if idle {
                    hub_stop.kill_session_procs();
                }
            });

            let my_gen = {
                let mut ig = self.input_state.lock().unwrap();
                if !ig.locked {
                    return;
                }
                ig.idle_gen = ig.idle_gen.wrapping_add(1);
                ig.idle_gen
            };
            let hub_unlock = Arc::clone(self);
            thread::spawn(move || {
                thread::sleep(Duration::from_secs(INPUT_IDLE_UNLOCK_SECONDS));
                let still_same = {
                    let ig = hub_unlock.input_state.lock().unwrap();
                    ig.locked && ig.idle_gen == my_gen
                };
                let idle = hub_unlock.state.lock().unwrap().viewers == 0;
                if still_same && idle {
                    hub_unlock.set_input_locked(false, "auto: viewer disconnected");
                }
            });
        }
    }

    fn stop(&self) {
        {
            let mut st = self.state.lock().unwrap();
            st.running = false;
            self.cvar.notify_all();
        }
        self.kill_session_procs();
        self.kill_audio_procs();
        self.set_input_locked(false, "remote stopped");
    }

    fn is_running(&self) -> bool {
        self.state.lock().unwrap().running
    }

    fn start_capture_loop(self: &Arc<Self>) {
        let hub = Arc::clone(self);
        thread::spawn(move || {
            loop {
                let (cfg, gen) = {
                    let mut st = hub.state.lock().unwrap();
                    loop {
                        if !st.running {
                            return;
                        }
                        if st.viewers > 0 {
                            break (find_preset(&st.preset_key), st.preset_gen);
                        }
                        let (g, _) = hub
                            .cvar
                            .wait_timeout(st, Duration::from_secs(1))
                            .unwrap();
                        st = g;
                    }
                };
                hub.run_h264_session(cfg, gen);
            }
        });
    }

    fn run_h264_session(self: &Arc<Self>, cfg: Preset, gen: u64) {
        self.stop_session.store(false, Ordering::SeqCst);
        let (mon_name, mon_w, mon_h) = get_active_monitor();
        let (w, h) = calc_target_dims(mon_w, mon_h, cfg.width);
        let fps = cfg.fps;
        let frame_size = (w as usize) * (h as usize) * 3 / 2;

        // 1) Instant grim seed frame
        let seed = capture_grim_yuv(w, h, cfg.grim_scale).unwrap_or_else(|| {
            let mut v = vec![16u8; (w as usize) * (h as usize)];
            v.resize(frame_size, 128u8);
            v
        });
        let frame_holder = Arc::new(Mutex::new(Arc::new(seed)));

        // 2) Start ffmpeg libx264 zerolatency -> per-frame fMP4
        let size_arg = format!("{}x{}", w, h);
        let fps_arg = fps.to_string();
        let crf_arg = cfg.crf.to_string();
        let x264_arg = format!("keyint={}:min-keyint={}:scenecut=0:bframes=0", fps, fps);

        let mut ff_proc = match Command::new("ffmpeg")
            .args([
                "-hide_banner",
                "-loglevel",
                "error",
                "-f",
                "rawvideo",
                "-pix_fmt",
                "yuv420p",
                "-s",
                &size_arg,
                "-r",
                &fps_arg,
                "-i",
                "pipe:0",
                "-c:v",
                "libx264",
                "-preset",
                "ultrafast",
                "-tune",
                "zerolatency",
                "-profile:v",
                "baseline",
                "-crf",
                &crf_arg,
                "-threads",
                "3",
                "-x264-params",
                &x264_arg,
                "-f",
                "mp4",
                "-movflags",
                "empty_moov+default_base_moof+frag_every_frame+skip_trailer",
                "-flush_packets",
                "1",
                "pipe:1",
            ])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
        {
            Ok(c) => c,
            Err(e) => {
                eprintln!("[screen-stream] ffmpeg launch failed: {}", e);
                return;
            }
        };

        self.register_pid(ff_proc.id());

        {
            let mut st = self.state.lock().unwrap();
            st.init_seg = None;
            st.frags.clear();
            st.stream_gen += 1;
            self.cvar.notify_all();
        }

        let ff_stdin = match ff_proc.stdin.take() {
            Some(s) => s,
            None => {
                self.kill_session_procs();
                let _ = ff_proc.kill();
                let _ = ff_proc.wait();
                return;
            }
        };
        let mut ff_stdout = match ff_proc.stdout.take() {
            Some(s) => s,
            None => {
                self.kill_session_procs();
                let _ = ff_proc.kill();
                let _ = ff_proc.wait();
                return;
            }
        };

        // 3) Background capture thread: wf-recorder rawvideo + grim fallback
        let hub_cap = Arc::clone(self);
        let holder_cap = Arc::clone(&frame_holder);
        let mon_cap = mon_name.clone();
        let cap_t = thread::spawn(move || {
            let vf_arg = format!("scale={}:{}:flags=fast_bilinear,format=yuv420p", w, h);
            let fps_s = fps.to_string();

            while hub_cap.is_running() && !hub_cap.stop_session.load(Ordering::SeqCst) {
                if let Ok((r_fd, w_fd)) = sys::create_pipe() {
                    let fd_path = format!("/dev/fd/{}", w_fd);
                    let mut cmd = Command::new("wf-recorder");
                    cmd.args([
                        "--no-dmabuf",
                        "-r",
                        &fps_s,
                        "-c",
                        "rawvideo",
                        "-m",
                        "rawvideo",
                        "-x",
                        "yuv420p",
                        "-F",
                        &vf_arg,
                        "-y",
                        "-f",
                        &fd_path,
                    ]);
                    if !mon_cap.is_empty() {
                        cmd.args(["-o", &mon_cap]);
                    }
                    cmd.stdin(Stdio::null())
                        .stdout(Stdio::null())
                        .stderr(Stdio::null());
                    unsafe {
                        cmd.pre_exec(move || {
                            sys::clear_cloexec(w_fd);
                            Ok(())
                        });
                    }

                    let wf_spawn = cmd.spawn();
                    sys::close_fd(w_fd);
                    let mut r_file = unsafe { File::from_raw_fd(r_fd) };

                    if let Ok(mut wf_proc) = wf_spawn {
                        hub_cap.register_pid(wf_proc.id());
                        let mut raw_buf: Vec<u8> = Vec::with_capacity(frame_size * 2);
                        let mut chunk = vec![0u8; 524288];

                        while hub_cap.is_running() && !hub_cap.stop_session.load(Ordering::SeqCst) {
                            let pr = sys::poll_readable(r_file.as_raw_fd(), 500);
                            if pr <= 0 {
                                if let Ok(Some(_)) = wf_proc.try_wait() {
                                    break;
                                }
                                continue;
                            }
                            match r_file.read(&mut chunk) {
                                Ok(0) => break,
                                Ok(n) => {
                                    raw_buf.extend_from_slice(&chunk[..n]);
                                    if raw_buf.len() >= frame_size {
                                        let n_full = raw_buf.len() / frame_size;
                                        let start_off = (n_full - 1) * frame_size;
                                        let newest = Arc::new(
                                            raw_buf[start_off..start_off + frame_size].to_vec(),
                                        );
                                        raw_buf.drain(..n_full * frame_size);
                                        *holder_cap.lock().unwrap() = newest;
                                    }
                                }
                                Err(_) => break,
                            }
                        }

                        sys::terminate_pid(wf_proc.id());
                        let _ = wf_proc.kill();
                        let _ = wf_proc.wait();
                    }
                }

                if !hub_cap.is_running() || hub_cap.stop_session.load(Ordering::SeqCst) {
                    break;
                }

                // Fallback grim updater for 15s before retrying wf-recorder
                let retry_at = Instant::now() + Duration::from_secs(15);
                while hub_cap.is_running()
                    && !hub_cap.stop_session.load(Ordering::SeqCst)
                    && Instant::now() < retry_at
                {
                    let t0 = Instant::now();
                    if let Some(yuv) = capture_grim_yuv(w, h, cfg.grim_scale) {
                        *holder_cap.lock().unwrap() = Arc::new(yuv);
                    }
                    let elapsed = t0.elapsed();
                    if elapsed < Duration::from_millis(160) {
                        thread::sleep(Duration::from_millis(160) - elapsed);
                    }
                }
            }
        });

        // 4) Constant-FPS zero-copy Arc feeder into ffmpeg.stdin
        let hub_feed = Arc::clone(self);
        let holder_feed = Arc::clone(&frame_holder);
        let feed_t = thread::spawn(move || {
            let mut stdin = ff_stdin;
            let interval = Duration::from_secs_f64(1.0 / (fps as f64));
            let y0 = Arc::clone(&holder_feed.lock().unwrap());
            if stdin.write_all(&y0).is_err()
                || stdin.write_all(&y0).is_err()
                || stdin.flush().is_err()
            {
                return;
            }
            let mut next_t = Instant::now() + interval;
            while hub_feed.is_running() && !hub_feed.stop_session.load(Ordering::SeqCst) {
                let y = Arc::clone(&holder_feed.lock().unwrap());
                if stdin.write_all(&y).is_err() || stdin.flush().is_err() {
                    break;
                }
                let now = Instant::now();
                if next_t > now + Duration::from_millis(2) {
                    thread::sleep(next_t - now);
                    next_t += interval;
                } else {
                    next_t = now + interval;
                }
            }
        });

        // 5) Read fMP4 boxes from ffmpeg.stdout and broadcast Arc<Vec<u8>>
        let out_fd = ff_stdout.as_raw_fd();
        let mut buf: Vec<u8> = Vec::with_capacity(131072);
        let mut tmp = [0u8; 65536];
        let mut ftyp_box: Vec<u8> = Vec::new();
        let mut pending_moof: Vec<u8> = Vec::new();

        while self.is_running() && !self.stop_session.load(Ordering::SeqCst) {
            {
                let st = self.state.lock().unwrap();
                if st.viewers == 0 || st.preset_gen != gen {
                    break;
                }
            }

            let pr = sys::poll_readable(out_fd, 500);
            if pr <= 0 {
                if let Ok(Some(_)) = ff_proc.try_wait() {
                    break;
                }
                continue;
            }

            match ff_stdout.read(&mut tmp) {
                Ok(0) => break,
                Ok(n) => buf.extend_from_slice(&tmp[..n]),
                Err(_) => break,
            }

            let mut offset = 0usize;
            while buf.len() - offset >= 8 {
                let box_size = u32::from_be_bytes([
                    buf[offset],
                    buf[offset + 1],
                    buf[offset + 2],
                    buf[offset + 3],
                ]) as usize;
                let box_type = &buf[offset + 4..offset + 8];
                if box_size < 8 {
                    offset = buf.len();
                    break;
                }
                if buf.len() - offset < box_size {
                    break;
                }
                let bdata = &buf[offset..offset + box_size];
                if box_type == b"ftyp" {
                    ftyp_box = bdata.to_vec();
                } else if box_type == b"moov" {
                    let codec = extract_avcc_codec(bdata);
                    let mut init = Vec::with_capacity(ftyp_box.len() + bdata.len());
                    init.extend_from_slice(&ftyp_box);
                    init.extend_from_slice(bdata);
                    let mut st = self.state.lock().unwrap();
                    st.codec = codec;
                    st.init_seg = Some(Arc::new(init));
                    self.cvar.notify_all();
                } else if box_type == b"moof" {
                    pending_moof = bdata.to_vec();
                } else if box_type == b"mdat" && !pending_moof.is_empty() {
                    let is_kf = is_avcc_keyframe(bdata);
                    let mut frag = Vec::with_capacity(pending_moof.len() + bdata.len());
                    frag.extend_from_slice(&pending_moof);
                    frag.extend_from_slice(bdata);
                    pending_moof.clear();
                    let frag_arc = Arc::new(frag);

                    let mut st = self.state.lock().unwrap();
                    st.frag_seq += 1;
                    let entry = (st.frag_seq, is_kf, frag_arc);
                    if is_kf {
                        st.frags.clear();
                        st.frags.push(entry);
                    } else {
                        st.frags.push(entry);
                        if st.frags.len() > 90 {
                            let excess = st.frags.len() - 90;
                            st.frags.drain(..excess);
                        }
                    }
                    self.cvar.notify_all();
                }
                offset += box_size;
            }
            if offset > 0 {
                buf.drain(..offset);
            }
        }

        self.kill_session_procs();
        let _ = ff_proc.kill();
        let _ = ff_proc.wait();
        let _ = cap_t.join();
        let _ = feed_t.join();
    }
}

fn spawn_detached_post_stop() {
    let ctl = http_tls::remote_ctl_path();
    let ctl_s = ctl.to_string_lossy();
    sys::spawn_detached(
        "systemd-run",
        &[
            "--user",
            "--quiet",
            "--collect",
            "/bin/bash",
            &ctl_s,
            "post-stop-screen",
        ],
    );
}

fn spawn_detached_screen_stop() {
    let ctl = http_tls::remote_ctl_path();
    let ctl_s = ctl.to_string_lossy();
    sys::spawn_detached(
        "systemd-run",
        &[
            "--user",
            "--quiet",
            "--collect",
            "/bin/bash",
            &ctl_s,
            "screen",
            "stop",
        ],
    );
}

fn render_screen_html(hub: &ScreenHub, start_instant: Instant, is_https: bool) -> String {
    let elapsed_s = start_instant.elapsed().as_secs();
    let rem_s = AUTO_OFF_SECONDS.saturating_sub(elapsed_s);
    let rem_min = ((rem_s / 60) + 1).max(1);
    let cur = hub.get_preset_key();
    let is_locked = hub.is_input_locked();

    let cur_short = match cur.as_str() {
        "fast" => "540p",
        "sharp" => "1080p",
        _ => "720p",
    };
    let mut btns = String::new();
    for p in PRESETS {
        let active_cls = if p.key == cur { " active" } else { "" };
        let short = match p.key {
            "fast" => "540p 30",
            "sharp" => "1080p 20",
            _ => "720p 30",
        };
        btns.push_str(&format!(
            "<button type=\"button\" class=\"mode{}\" data-mode=\"{}\" data-short=\"{}\">{}</button>",
            active_cls,
            p.key,
            short.split_whitespace().next().unwrap_or("720p"),
            short
        ));
    }

    http_tls::load_web_template("screen.html", SCREEN_HTML_TMPL)
        .replace("{{ACCENT}}", &http_tls::read_accent_color())
        .replace("{{HOST_NAME}}", &http_tls::machine_hostname())
        .replace("{{TLS_CLS}}", if is_https { "tls" } else { "" })
        .replace("{{TLS_BADGE}}", if is_https { "HTTPS" } else { "HTTP" })
        .replace("{{REM_MIN}}", &rem_min.to_string())
        .replace("{{CUR_PRESET}}", cur_short)
        .replace("{{BTNS_HTML}}", &btns)
        .replace("{{LOCK_CLS}}", if is_locked { " locked" } else { "" })
        .replace("{{LOCK_TXT}}", if is_locked { "Unlock" } else { "Lock" })
        .replace("{{IS_LOCKED}}", if is_locked { "true" } else { "false" })
}

fn handle_video_http(stream: &mut ConnStream, hub: &Arc<ScreenHub>) {
    stream.set_nodelay(true);
    hub.add_viewer();

    struct ViewerGuard(Arc<ScreenHub>);
    impl Drop for ViewerGuard {
        fn drop(&mut self) {
            self.0.remove_viewer();
        }
    }
    let _guard = ViewerGuard(Arc::clone(hub));

    let deadline = Instant::now() + Duration::from_secs(8);
    let (init_seg, codec, my_pgen, my_sgen, initial_batch) = {
        let mut st = hub.state.lock().unwrap();
        loop {
            if !st.running || Instant::now() >= deadline {
                let _ = http_tls::write_response(stream, 503, "Service Unavailable", None, &[], b"", true);
                return;
            }
            if let Some(ref init) = st.init_seg {
                if !st.frags.is_empty() && st.frags[0].1 {
                    break (
                        Arc::clone(init),
                        st.codec.clone(),
                        st.preset_gen,
                        st.stream_gen,
                        st.frags.clone(),
                    );
                }
            }
            let (g, _) = hub
                .cvar
                .wait_timeout(st, Duration::from_millis(150))
                .unwrap();
            st = g;
        }
    };

    let hdr = format!(
        "HTTP/1.1 200 OK\r\n\
         Content-Type: video/mp4\r\n\
         X-Codec: video/mp4; codecs=\"{}\"\r\n\
         Transfer-Encoding: chunked\r\n\
         Cache-Control: no-store, no-cache, must-revalidate, max-age=0\r\n\
         Connection: close\r\n\r\n",
        codec
    );
    if stream.write_all(hdr.as_bytes()).is_err() || http_tls::write_chunk(stream, &init_seg).is_err() {
        return;
    }

    let mut last_seq = 0u64;
    for (seq, _kf, frag) in &initial_batch {
        if http_tls::write_chunk(stream, frag).is_err() {
            return;
        }
        last_seq = *seq;
    }

    while hub.is_running() {
        let batch: Vec<(u64, bool, Arc<Vec<u8>>)> = {
            let mut st = hub.state.lock().unwrap();
            loop {
                if !st.running {
                    return;
                }
                if st.preset_gen != my_pgen || st.stream_gen != my_sgen {
                    let _ = stream.write_all(b"0\r\n\r\n");
                    let _ = stream.flush();
                    return;
                }
                if st.frag_seq > last_seq && !st.frags.is_empty() {
                    let out: Vec<_> = if st.frags[0].0 > last_seq + 1 {
                        st.frags.clone()
                    } else {
                        st.frags
                            .iter()
                            .filter(|e| e.0 > last_seq)
                            .cloned()
                            .collect()
                    };
                    if !out.is_empty() {
                        break out;
                    }
                }
                let (g, _) = hub
                    .cvar
                    .wait_timeout(st, Duration::from_millis(400))
                    .unwrap();
                st = g;
            }
        };

        for (seq, _kf, frag) in &batch {
            if http_tls::write_chunk(stream, frag).is_err() {
                return;
            }
            last_seq = *seq;
        }
    }
}

fn handle_audio_http(stream: &mut ConnStream, hub: &Arc<ScreenHub>) {
    stream.set_nodelay(true);
    // On-demand PipeWire desktop audio monitor (zero CPU when unused, ~80-150ms Web Audio PCM)
    let mut proc = match Command::new("parec")
        .args([
            "-d",
            "@DEFAULT_MONITOR@",
            "--format=s16le",
            "--rate=32000",
            "--channels=2",
            "--latency-msec=30",
            "--raw",
            "-n",
            "Metro Screen Audio",
            "--stream-name=Desktop Monitor",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
    {
        Ok(c) => c,
        Err(_) => {
            let _ = http_tls::write_response(
                stream,
                503,
                "Service Unavailable",
                Some("text/plain"),
                &[("Cache-Control", "no-store")],
                b"parec unavailable",
                true,
            );
            return;
        }
    };

    let pid = proc.id();
    if !hub.register_audio_pid(pid) {
        let _ = proc.kill();
        let _ = proc.wait();
        return;
    }

    let hdr = "HTTP/1.1 200 OK\r\n\
               Content-Type: application/octet-stream\r\n\
               X-Audio-Rate: 32000\r\n\
               X-Audio-Channels: 2\r\n\
               Cache-Control: no-store, no-cache, must-revalidate, max-age=0\r\n\
               Transfer-Encoding: chunked\r\n\
               Connection: close\r\n\r\n";

    if stream.write_all(hdr.as_bytes()).is_ok() && stream.flush().is_ok() {
        if let Some(mut out) = proc.stdout.take() {
            // 2560 bytes = 20ms of 32kHz 16-bit stereo PCM
            let mut buf = [0u8; 2560];
            while hub.is_running() {
                match out.read(&mut buf) {
                    Ok(0) | Err(_) => break,
                    Ok(n) => {
                        if http_tls::write_chunk(stream, &buf[..n]).is_err() {
                            break;
                        }
                    }
                }
            }
        }
    }

    hub.unregister_audio_pid(pid);
    sys::terminate_pid(pid);
    let _ = proc.kill();
    let _ = proc.wait();
}

fn handle_client(
    mut stream: ConnStream,
    hub: Arc<ScreenHub>,
    expected_token: Arc<String>,
    start_instant: Instant,
    is_https: bool,
    shutdown_flag: Arc<AtomicBool>,
) {
    let mut read_buf = Vec::new();
    loop {
        if shutdown_flag.load(Ordering::SeqCst) {
            break;
        }
        let req = match http_tls::read_http_request_with_limit(&mut stream, &mut read_buf, |p| {
            if p == "/upload" {
                MAX_UPLOAD_BYTES
            } else {
                65536
            }
        }) {
            Ok(http_tls::HttpReadResult::Request(r)) => r,
            Ok(http_tls::HttpReadResult::PayloadTooLarge) => {
                let _ = http_tls::write_413(&mut stream);
                break;
            }
            _ => break,
        };

        if !req.check_basic_auth(&expected_token) {
            let _ = http_tls::write_401(&mut stream, "Metro Screen View");
            break;
        }

        let close = req.wants_close();
        match (req.method.as_str(), req.path.as_str()) {
            ("GET", "/video.mp4") => {
                handle_video_http(&mut stream, &hub);
                break;
            }
            ("GET", "/audio") => {
                handle_audio_http(&mut stream, &hub);
                break;
            }
            ("GET", "/") => {
                let html = render_screen_html(&hub, start_instant, is_https);
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("text/html; charset=utf-8"),
                    &[("Cache-Control", "no-store")],
                    html.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("GET", "/clip") => {
                let txt = read_laptop_clipboard();
                let body = Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("text", Json::Str(txt)),
                ])
                .to_string_compact();
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("application/json"),
                    &[("Cache-Control", "no-store")],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/clip") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let mut text = parsed
                    .get("text")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                if text.chars().count() > 32768 {
                    text = text.chars().take(32768).collect();
                }
                let (status, reason, ok, err) = match write_laptop_clipboard(&text) {
                    Ok(()) => (200, "OK", true, String::new()),
                    Err(e) => (500, "Internal Server Error", false, e),
                };
                let body = Json::obj(vec![
                    ("ok", Json::Bool(ok)),
                    ("error", Json::Str(err)),
                ])
                .to_string_compact();
                if http_tls::write_response(
                    &mut stream,
                    status,
                    reason,
                    Some("application/json"),
                    &[],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/upload") => {
                let raw_name = req.query_param("name").unwrap_or_default();
                let (status, reason, body) = match save_uploaded_file(&raw_name, &req.body) {
                    Ok((fname, path)) => (
                        200,
                        "OK",
                        Json::obj(vec![
                            ("ok", Json::Bool(true)),
                            ("filename", Json::Str(fname)),
                            ("size", Json::Int(req.body.len() as i64)),
                            ("path", Json::Str(path)),
                        ])
                        .to_string_compact(),
                    ),
                    Err(e) => (
                        500,
                        "Internal Server Error",
                        Json::obj(vec![
                            ("ok", Json::Bool(false)),
                            ("error", Json::Str(e)),
                        ])
                        .to_string_compact(),
                    ),
                };
                if http_tls::write_response(
                    &mut stream,
                    status,
                    reason,
                    Some("application/json"),
                    &[],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/type") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let mut text = parsed
                    .get("text")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let send_enter = parsed
                    .get("enter")
                    .and_then(|v| v.as_bool())
                    .unwrap_or(true);
                if text.chars().count() > 16000 {
                    text = text.chars().take(16000).collect();
                }
                let (status, reason, ok, err) = match paste_remote_text(&text, send_enter) {
                    Ok(()) => (200, "OK", true, String::new()),
                    Err(e) => (500, "Internal Server Error", false, e),
                };
                let body = Json::obj(vec![
                    ("ok", Json::Bool(ok)),
                    ("error", Json::Str(err)),
                ])
                .to_string_compact();
                if http_tls::write_response(
                    &mut stream,
                    status,
                    reason,
                    Some("application/json"),
                    &[],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/key") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let kname = parsed
                    .get("key")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .trim()
                    .to_lowercase();
                if let Some((mods, keysym)) = quick_key(&kname) {
                    let (status, reason, ok, err) = match dispatch_hypr_key(mods, keysym) {
                        Ok(()) => (200, "OK", true, String::new()),
                        Err(e) => (500, "Internal Server Error", false, e),
                    };
                    let body = Json::obj(vec![
                        ("ok", Json::Bool(ok)),
                        ("error", Json::Str(err)),
                    ])
                    .to_string_compact();
                    if http_tls::write_response(
                        &mut stream,
                        status,
                        reason,
                        Some("application/json"),
                        &[],
                        body.as_bytes(),
                        close,
                    )
                    .is_err()
                    {
                        break;
                    }
                } else if http_tls::write_response(
                    &mut stream,
                    400,
                    "Bad Request",
                    None,
                    &[],
                    b"",
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/input-lock") => {
                let want = req
                    .query_param("locked")
                    .map(|v| {
                        matches!(
                            v.trim().to_lowercase().as_str(),
                            "1" | "true" | "yes" | "on"
                        )
                    })
                    .unwrap_or(false);
                let (locked_state, devices) = hub.set_input_locked(want, "");
                let body = Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("locked", Json::Bool(locked_state)),
                    (
                        "devices",
                        Json::Array(devices.into_iter().map(Json::Str).collect()),
                    ),
                ])
                .to_string_compact();
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("application/json"),
                    &[],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/preset") => {
                let mode = req
                    .query_param("mode")
                    .unwrap_or_default()
                    .trim()
                    .to_lowercase();
                if PRESETS.iter().any(|p| p.key == mode) {
                    hub.set_preset(&mode);
                    let body = Json::obj(vec![
                        ("ok", Json::Bool(true)),
                        ("mode", Json::Str(mode)),
                    ])
                    .to_string_compact();
                    if http_tls::write_response(
                        &mut stream,
                        200,
                        "OK",
                        Some("application/json"),
                        &[],
                        body.as_bytes(),
                        close,
                    )
                    .is_err()
                    {
                        break;
                    }
                } else if http_tls::write_response(
                    &mut stream,
                    400,
                    "Bad Request",
                    None,
                    &[],
                    b"",
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/stop") => {
                let body = b"<!doctype html><html><body style='background:#000;color:#fff;font-family:sans-serif;padding:24px'><h2>Screen view stopped</h2></body></html>";
                let _ = http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("text/html; charset=utf-8"),
                    &[],
                    body,
                    true,
                );
                spawn_detached_screen_stop();
                trigger_shutdown(&hub, &shutdown_flag);
                break;
            }
            _ => {
                if http_tls::write_response(
                    &mut stream,
                    404,
                    "Not Found",
                    None,
                    &[],
                    b"",
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
        }

        if close {
            break;
        }
    }
}

fn trigger_shutdown(hub: &Arc<ScreenHub>, shutdown_flag: &Arc<AtomicBool>) {
    if shutdown_flag.swap(true, Ordering::SeqCst) {
        return;
    }
    hub.stop();
    thread::spawn(|| {
        thread::sleep(Duration::from_millis(600));
        spawn_detached_post_stop();
        std::process::exit(0);
    });
}

pub fn run(args: &[String]) {
    if args.iter().any(|a| a == "--ensure-auth") {
        let (u, p) = http_tls::ensure_auth();
        json::emit(&Json::obj(vec![
            ("username", Json::Str(u)),
            ("password", Json::Str(p)),
        ]));
        return;
    }
    if args.iter().any(|a| a == "--unlock-input") {
        unlock_builtin_input_standalone();
        return;
    }

    sys::install_stop_handlers();

    let ts_ip = match http_tls::get_tailscale_ip() {
        Some(ip) => ip,
        None => {
            eprintln!("Tailscale IPv4 not available (refusing to bind non-Tailscale interface).");
            std::process::exit(2);
        }
    };

    let (username, password) = http_tls::ensure_auth();
    let expected_token = Arc::new(http_tls::base64_encode(
        format!("{}:{}", username, password).as_bytes(),
    ));
    let tls_ctx = http_tls::load_tailscale_tls_context("screen-stream");
    let is_https = tls_ctx.is_some();

    let bind_addr = format!("{}:{}", ts_ip, PORT);
    let listener = match TcpListener::bind(&bind_addr) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("[screen-stream] bind {} failed: {}", bind_addr, e);
            std::process::exit(1);
        }
    };
    let _ = listener.set_nonblocking(true);

    let hub = ScreenHub::new();
    hub.start_capture_loop();
    let start_instant = Instant::now();
    let shutdown_flag = Arc::new(AtomicBool::new(false));

    // Auto-off timer (30 minutes)
    let hub_auto = Arc::clone(&hub);
    let flag_auto = Arc::clone(&shutdown_flag);
    thread::spawn(move || {
        let mut elapsed = 0u64;
        while elapsed < AUTO_OFF_SECONDS
            && !flag_auto.load(Ordering::SeqCst)
            && !sys::STOP_REQUESTED.load(Ordering::SeqCst)
        {
            thread::sleep(Duration::from_secs(1));
            elapsed += 1;
        }
        if !flag_auto.load(Ordering::SeqCst) {
            trigger_shutdown(&hub_auto, &flag_auto);
        }
    });

    // Loopback-only listener for single-origin PWA proxy from metro-core companion (:8764)
    if let Ok(lb_listener) = TcpListener::bind(format!("127.0.0.1:{}", LOOPBACK_PORT)) {
        let _ = lb_listener.set_nonblocking(true);
        let hub_lb = Arc::clone(&hub);
        let tok_lb = Arc::clone(&expected_token);
        let flag_lb = Arc::clone(&shutdown_flag);
        thread::spawn(move || {
            let lb_fd = lb_listener.as_raw_fd();
            while !flag_lb.load(Ordering::SeqCst) && !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
                if sys::poll_readable(lb_fd, 250) <= 0 {
                    continue;
                }
                match lb_listener.accept() {
                    Ok((tcp, _)) => {
                        let _ = tcp.set_nonblocking(false);
                        let hub_c = Arc::clone(&hub_lb);
                        let tok_c = Arc::clone(&tok_lb);
                        let flag_c = Arc::clone(&flag_lb);
                        thread::spawn(move || {
                            handle_client(
                                ConnStream::Plain(tcp),
                                hub_c,
                                tok_c,
                                start_instant,
                                is_https,
                                flag_c,
                            );
                        });
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
                    Err(_) => thread::sleep(Duration::from_millis(50)),
                }
            }
        });
    }

    let listener_fd = listener.as_raw_fd();
    while !shutdown_flag.load(Ordering::SeqCst) && !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
        let pr = sys::poll_readable(listener_fd, 250);
        if pr <= 0 {
            continue;
        }
        match listener.accept() {
            Ok((tcp, _)) => {
                let _ = tcp.set_nonblocking(false);
                let tls_c = tls_ctx.clone();
                let hub_c = Arc::clone(&hub);
                let tok_c = Arc::clone(&expected_token);
                let flag_c = Arc::clone(&shutdown_flag);
                thread::spawn(move || {
                    let conn = match tls_c {
                        Some(ctx) => match ctx.accept(tcp) {
                            Ok(ts) => ConnStream::Tls(ts),
                            Err(_) => return,
                        },
                        None => ConnStream::Plain(tcp),
                    };
                    handle_client(conn, hub_c, tok_c, start_instant, is_https, flag_c);
                });
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
            Err(_) => thread::sleep(Duration::from_millis(50)),
        }
    }

    hub.stop();
    spawn_detached_post_stop();
}
