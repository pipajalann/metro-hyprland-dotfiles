use crate::http_tls::{self, ConnStream};
use crate::json::{self, Json};
use crate::osk_kbd::{self, VirtualKeyboard};
use crate::sha256;
use crate::sys;
use std::ffi::c_void;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::os::unix::io::AsRawFd;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

unsafe extern "C" {
    fn ioctl(fd: i32, request: usize, ...) -> i32;
}

const UI_DEV_CREATE: usize = 0x5501;
const UI_DEV_DESTROY: usize = 0x5502;
const UI_DEV_SETUP: usize = 0x405c_5503;
const UI_SET_EVBIT: usize = 0x4004_5564;
const UI_SET_KEYBIT: usize = 0x4004_5565;
const UI_SET_RELBIT: usize = 0x4004_5566;

const EV_SYN: u16 = 0x00;
const EV_KEY: u16 = 0x01;
const EV_REL: u16 = 0x02;
const SYN_REPORT: u16 = 0x00;
const REL_X: u16 = 0x00;
const REL_Y: u16 = 0x01;
const REL_HWHEEL: u16 = 0x06;
const REL_WHEEL: u16 = 0x08;
const BTN_LEFT: u16 = 0x110;
const BTN_RIGHT: u16 = 0x111;
const BTN_MIDDLE: u16 = 0x112;

#[repr(C)]
struct InputId {
    bustype: u16,
    vendor: u16,
    product: u16,
    version: u16,
}

#[repr(C)]
struct UinputSetup {
    id: InputId,
    name: [u8; 80],
    ff_effects_max: u32,
}

#[repr(C)]
struct InputEvent {
    tv_sec: i64,
    tv_usec: i64,
    ev_type: u16,
    code: u16,
    value: i32,
}

struct VirtualMouse {
    file: File,
}

impl VirtualMouse {
    fn open() -> Result<Self, String> {
        let file = OpenOptions::new()
            .read(true)
            .write(true)
            .open("/dev/uinput")
            .map_err(|e| format!("Cannot open /dev/uinput: {}", e))?;
        let fd = file.as_raw_fd();
        unsafe {
            let bits: [(usize, i32); 9] = [
                (UI_SET_EVBIT, EV_KEY as i32),
                (UI_SET_KEYBIT, BTN_LEFT as i32),
                (UI_SET_KEYBIT, BTN_RIGHT as i32),
                (UI_SET_KEYBIT, BTN_MIDDLE as i32),
                (UI_SET_EVBIT, EV_REL as i32),
                (UI_SET_RELBIT, REL_X as i32),
                (UI_SET_RELBIT, REL_Y as i32),
                (UI_SET_RELBIT, REL_WHEEL as i32),
                (UI_SET_RELBIT, REL_HWHEEL as i32),
            ];
            for (req, val) in bits {
                if ioctl(fd, req, val) < 0 {
                    return Err("uinput ioctl bit setup failed".into());
                }
            }
            let mut setup = UinputSetup {
                id: InputId {
                    bustype: 0x03, // BUS_USB
                    vendor: 0x1209,
                    product: 0x4d54,
                    version: 1,
                },
                name: [0u8; 80],
                ff_effects_max: 0,
            };
            let label = b"Metro Remote Touchpad";
            setup.name[..label.len()].copy_from_slice(label);
            if ioctl(fd, UI_DEV_SETUP, &setup as *const UinputSetup as *const c_void) < 0 {
                return Err("uinput UI_DEV_SETUP failed".into());
            }
            if ioctl(fd, UI_DEV_CREATE) < 0 {
                return Err("uinput UI_DEV_CREATE failed".into());
            }
        }
        thread::sleep(Duration::from_millis(80));
        Ok(Self { file })
    }

    fn emit(&mut self, ev_type: u16, code: u16, value: i32) -> Result<(), String> {
        let ev = InputEvent {
            tv_sec: 0,
            tv_usec: 0,
            ev_type,
            code,
            value,
        };
        let bytes = unsafe {
            std::slice::from_raw_parts(
                (&ev as *const InputEvent) as *const u8,
                std::mem::size_of::<InputEvent>(),
            )
        };
        self.file.write_all(bytes).map_err(|e| e.to_string())
    }

    fn syn(&mut self) -> Result<(), String> {
        self.emit(EV_SYN, SYN_REPORT, 0)
    }

    fn move_rel(&mut self, dx: i32, dy: i32) -> Result<(), String> {
        let cx = dx.clamp(-240, 240);
        let cy = dy.clamp(-240, 240);
        if cx != 0 {
            self.emit(EV_REL, REL_X, cx)?;
        }
        if cy != 0 {
            self.emit(EV_REL, REL_Y, cy)?;
        }
        if cx != 0 || cy != 0 {
            self.syn()?;
        }
        Ok(())
    }

    fn click(&mut self, btn_code: u16) -> Result<(), String> {
        self.emit(EV_KEY, btn_code, 1)?;
        self.syn()?;
        thread::sleep(Duration::from_millis(18));
        self.emit(EV_KEY, btn_code, 0)?;
        self.syn()
    }

    fn scroll(&mut self, dx: i32, dy: i32) -> Result<(), String> {
        let sy = dy.clamp(-8, 8);
        let sx = dx.clamp(-8, 8);
        if sy != 0 {
            self.emit(EV_REL, REL_WHEEL, sy)?;
        }
        if sx != 0 {
            self.emit(EV_REL, REL_HWHEEL, sx)?;
        }
        if sy != 0 || sx != 0 {
            self.syn()?;
        }
        Ok(())
    }
}

impl Drop for VirtualMouse {
    fn drop(&mut self) {
        unsafe {
            let _ = ioctl(self.file.as_raw_fd(), UI_DEV_DESTROY);
        }
    }
}

fn handle_touchpad_event(
    mouse_slot: &Arc<Mutex<Option<VirtualMouse>>>,
    kbd_slot: &Arc<Mutex<Option<VirtualKeyboard>>>,
    parsed: &Json,
) -> Result<(), String> {
    let kind = parsed.get("type").and_then(|v| v.as_str()).unwrap_or("");
    match kind {
        "move" | "click" | "scroll" => {
            let mut guard = mouse_slot.lock().unwrap();
            if guard.is_none() {
                *guard = Some(VirtualMouse::open()?);
            }
            let m = guard.as_mut().unwrap();
            match kind {
                "move" => {
                    let dx = parsed.get("dx").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                    let dy = parsed.get("dy").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                    m.move_rel(dx, dy)
                }
                "click" => {
                    let btn = match parsed.get("button").and_then(|v| v.as_str()).unwrap_or("left") {
                        "right" => BTN_RIGHT,
                        "middle" => BTN_MIDDLE,
                        _ => BTN_LEFT,
                    };
                    m.click(btn)
                }
                "scroll" => {
                    let dx = parsed.get("dx").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                    let dy = parsed.get("dy").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                    m.scroll(dx, dy)
                }
                _ => unreachable!(),
            }
        }
        "key" => {
            let key_name = parsed
                .get("key")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_uppercase();
            let code = osk_kbd::key_from_name(&key_name)
                .ok_or_else(|| format!("Unsupported key: {}", key_name))?;
            let mod_name = parsed
                .get("mod")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_uppercase();
            let mut guard = kbd_slot.lock().unwrap();
            if guard.is_none() {
                *guard = Some(VirtualKeyboard::open()?);
            }
            let k = guard.as_mut().unwrap();
            if !mod_name.is_empty() {
                if let Some(mc) = osk_kbd::mod_code(&mod_name) {
                    return k.combo(&[mc], code);
                }
            }
            k.tap(code)
        }
        "text" => {
            let text = parsed.get("text").and_then(|v| v.as_str()).unwrap_or("");
            let with_enter = parsed.get("enter").and_then(|v| v.as_bool()).unwrap_or(false);
            if text.len() > 2048 {
                return Err("Text too long".into());
            }
            let mut guard = kbd_slot.lock().unwrap();
            if guard.is_none() {
                *guard = Some(VirtualKeyboard::open()?);
            }
            let k = guard.as_mut().unwrap();
            if !text.is_empty() {
                let all_ascii_typable = text.chars().all(|c| osk_kbd::ascii_char_to_key(c).is_some());
                if all_ascii_typable {
                    k.type_ascii(text)?;
                } else {
                    // Non-ASCII fallback: paste via Wayland clipboard + Ctrl+V
                    let _ = sys::run_cmd("wl-copy", &[], Some(text.as_bytes()), 2000);
                    thread::sleep(Duration::from_millis(25));
                    if let (Some(ctrl), Some(v_key)) = (osk_kbd::mod_code("CTRL"), osk_kbd::key_from_name("V")) {
                        k.combo(&[ctrl], v_key)?;
                    }
                }
            }
            if with_enter {
                if let Some(ent) = osk_kbd::key_from_name("ENTER") {
                    thread::sleep(Duration::from_millis(12));
                    k.tap(ent)?;
                }
            }
            Ok(())
        }
        _ => Err("Unknown touchpad event".into()),
    }
}

const PORT: u16 = 8764;
const SCREEN_LOOPBACK_PORT: u16 = 18766;
const CAM_LOOPBACK_PORT: u16 = 18765;
const MAX_UPLOAD_BYTES: usize = 50 * 1024 * 1024;
const MAX_LOGIN_FAILS: u32 = 5;
const LOGIN_LOCKOUT_SECS: u64 = 60;

const COMPANION_HTML_TMPL: &str = include_str!("assets/companion.html");
const SCREEN_HTML_TMPL: &str = include_str!("assets/screen.html");
const CAM_HTML_TMPL: &str = include_str!("assets/cam.html");
const SW_JS: &[u8] = include_bytes!("assets/sw.js");
const ICON_192: &[u8] = include_bytes!("assets/icon-192.png");
const ICON_512: &[u8] = include_bytes!("assets/icon-512.png");

fn metro_toast(msg: &str) {
    sys::spawn_detached("qs", &["ipc", "-c", "metro", "call", "metro", "showToast", msg]);
}

fn read_accent_color() -> String {
    let path = sys::home_dir().join(".config/quickshell/metro/state.json");
    if let Ok(raw) = fs::read_to_string(path) {
        if let Ok(parsed) = json::parse(&raw) {
            if let Some(c) = parsed.get("accentColor").and_then(|v| v.as_str()) {
                let s = c.trim();
                if s.len() == 7
                    && s.starts_with('#')
                    && s[1..].bytes().all(|b| b.is_ascii_hexdigit())
                {
                    return s.to_string();
                }
            }
        }
    }
    "#00aba9".to_string()
}

fn read_battery_info() -> (i64, bool) {
    let ps = Path::new("/sys/class/power_supply");
    if let Ok(entries) = fs::read_dir(ps) {
        let mut names: Vec<String> = entries
            .flatten()
            .filter_map(|e| e.file_name().into_string().ok())
            .filter(|n| n.starts_with("BAT"))
            .collect();
        names.sort();
        if let Some(bat) = names.first() {
            let dir = ps.join(bat);
            let pct = fs::read_to_string(dir.join("capacity"))
                .ok()
                .and_then(|s| s.trim().parse::<i64>().ok())
                .unwrap_or(-1);
            let status = fs::read_to_string(dir.join("status"))
                .unwrap_or_default()
                .trim()
                .to_lowercase();
            let charging = status == "charging";
            return (pct, charging);
        }
    }
    (-1, false)
}

fn read_cpu_temp() -> i64 {
    let tz_root = Path::new("/sys/class/thermal");
    let mut fallback_temp: i64 = -1;
    if let Ok(entries) = fs::read_dir(tz_root) {
        for e in entries.flatten() {
            let p = e.path();
            let name = e.file_name().to_string_lossy().to_string();
            if !name.starts_with("thermal_zone") {
                continue;
            }
            let kind = fs::read_to_string(p.join("type"))
                .unwrap_or_default()
                .trim()
                .to_lowercase();
            let milli = fs::read_to_string(p.join("temp"))
                .ok()
                .and_then(|s| s.trim().parse::<i64>().ok())
                .unwrap_or(0);
            if milli <= 0 {
                continue;
            }
            let c = milli / 1000;
            if kind.contains("x86_pkg") || kind.contains("coretemp") || kind.contains("k10temp") {
                return c;
            }
            if fallback_temp < 0 {
                fallback_temp = c;
            }
        }
    }
    fallback_temp
}

fn read_power_profile() -> String {
    let res = sys::run_cmd("powerprofilesctl", &["get"], None, 1200);
    match res.stdout.trim() {
        "power-saver" => "Power Saver".to_string(),
        "performance" => "Performance".to_string(),
        "balanced" => "Balanced".to_string(),
        other if !other.is_empty() => other.to_string(),
        _ => "Balanced".to_string(),
    }
}

fn read_keep_awake() -> bool {
    let script = sys::home_dir().join(".config/quickshell/metro/scripts/keep-awake.sh");
    let res = sys::run_cmd("/bin/bash", &[&script.to_string_lossy(), "status"], None, 1200);
    res.stdout.trim() == "on"
}

fn read_media_info() -> (String, String, String) {
    let res = sys::run_cmd(
        "playerctl",
        &["metadata", "--format", "{{status}}\t{{title}}\t{{artist}}"],
        None,
        1000,
    );
    if res.code != 0 {
        return ("Stopped".into(), String::new(), String::new());
    }
    let line = res.stdout.lines().next().unwrap_or("").trim_end_matches('\r');
    let mut parts = line.splitn(3, '\t');
    let status = parts.next().unwrap_or("Stopped").trim().to_string();
    let title = parts.next().unwrap_or("").trim().to_string();
    let artist = parts.next().unwrap_or("").trim().to_string();
    (status, title, artist)
}

fn parse_wpctl_volume(raw: &str) -> (i64, bool) {
    let muted = raw.contains("[MUTED]");
    let mut pct = 50i64;
    for tok in raw.split_whitespace() {
        if let Ok(v) = tok.parse::<f64>() {
            pct = (v * 100.0).round().clamp(0.0, 150.0) as i64;
            break;
        }
    }
    (pct, muted)
}

fn read_audio_info() -> (i64, bool) {
    let res = sys::run_cmd("wpctl", &["get-volume", "@DEFAULT_AUDIO_SINK@"], None, 1200);
    if res.code != 0 {
        return (50, false);
    }
    parse_wpctl_volume(&res.stdout)
}

fn is_proc_running(pattern: &str) -> bool {
    sys::run_cmd("pgrep", &["-f", pattern], None, 1000).code == 0
}

fn tailscale_url_for_port(ts_ip: &str, port: u16) -> (String, bool) {
    let cert_dir = sys::home_dir().join(".config/quickshell/metro/certs");
    let crt = cert_dir.join("tailscale.crt");
    let key = cert_dir.join("tailscale.key");
    let fqdn_file = cert_dir.join("fqdn.txt");
    if crt.is_file() && key.is_file() && fqdn_file.is_file() {
        if let Ok(fqdn) = fs::read_to_string(&fqdn_file) {
            let clean = fqdn.trim();
            if !clean.is_empty() {
                return (format!("https://{}:{}", clean, port), true);
            }
        }
    }
    (format!("http://{}:{}", ts_ip, port), false)
}

fn read_laptop_clipboard() -> String {
    let res = sys::run_cmd("wl-paste", &["--no-newline", "--type", "text/plain"], None, 1500);
    if res.code == 0 {
        return res.stdout;
    }
    let res2 = sys::run_cmd("wl-paste", &["--no-newline"], None, 1500);
    if res2.code == 0 {
        res2.stdout
    } else {
        String::new()
    }
}

fn write_laptop_clipboard(text: &str) -> Result<(), String> {
    let res = sys::run_cmd("wl-copy", &[], Some(text.as_bytes()), 2000);
    if res.code == 0 {
        metro_toast("Clipboard synced from phone");
        Ok(())
    } else {
        Err("wl-copy failed".into())
    }
}

fn sanitize_filename(raw: &str) -> String {
    let base = raw
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or("upload.bin")
        .trim();
    let mut clean: String = base
        .chars()
        .map(|c| {
            if c.is_ascii_control() || matches!(c, '/' | '\\' | '\0') {
                '_'
            } else {
                c
            }
        })
        .collect();
    clean = clean.trim_matches('.').trim().to_string();
    if clean.is_empty() {
        clean = format!("phone-upload-{}.bin", sys::unix_millis());
    }
    if clean.len() > 160 {
        clean.truncate(160);
    }
    clean
}

fn save_uploaded_file(raw_name: &str, data: &[u8]) -> Result<(String, String), String> {
    save_uploaded_file_in(raw_name, data, None)
}

fn save_uploaded_file_in(
    raw_name: &str,
    data: &[u8],
    subdir: Option<&str>,
) -> Result<(String, String), String> {
    let mut dl_dir = sys::home_dir().join("Downloads");
    let mut toast_dest = "Downloads";
    if matches!(subdir, Some("scans")) {
        dl_dir = dl_dir.join("Scans");
        toast_dest = "Downloads/Scans";
    }
    fs::create_dir_all(&dl_dir).map_err(|e| e.to_string())?;
    let clean = sanitize_filename(raw_name);
    let mut candidate = dl_dir.join(&clean);
    let mut final_name = clean.clone();

    if candidate.exists() {
        let (stem, ext) = match clean.rsplit_once('.') {
            Some((s, e)) if !s.is_empty() => (s.to_string(), format!(".{}", e)),
            _ => (clean.clone(), String::new()),
        };
        for idx in 1..1000 {
            let alt = format!("{} ({}){}", stem, idx, ext);
            let p = dl_dir.join(&alt);
            if !p.exists() {
                final_name = alt;
                candidate = p;
                break;
            }
        }
    }

    let mut f = File::create(&candidate).map_err(|e| e.to_string())?;
    f.write_all(data).map_err(|e| e.to_string())?;
    let path_str = candidate.to_string_lossy().to_string();
    metro_toast(&format!("Saved {} to {}", final_name, toast_dest));
    Ok((final_name, path_str))
}

fn is_supported_ocr_image(data: &[u8]) -> bool {
    if data.len() < 32 {
        return false;
    }
    let is_jpeg = data[0] == 0xFF && data[1] == 0xD8 && data[2] == 0xFF;
    let is_png = &data[..8] == b"\x89PNG\r\n\x1a\n";
    is_jpeg || is_png
}

fn run_doc_ocr(data: &[u8]) -> Result<String, String> {
    if !is_supported_ocr_image(data) {
        return Err("Unsupported image format (expected JPEG or PNG)".into());
    }
    let mut res = sys::run_cmd(
        "tesseract",
        &["stdin", "stdout", "-l", "ind+eng", "--psm", "3"],
        Some(data),
        15000,
    );
    if res.code != 0 {
        let fallback = sys::run_cmd(
            "tesseract",
            &["stdin", "stdout", "-l", "eng", "--psm", "3"],
            Some(data),
            15000,
        );
        if fallback.code == 0 {
            res = fallback;
        } else {
            let err_msg = res.stderr.trim();
            if err_msg.is_empty() {
                return Err("tesseract is not installed or failed".into());
            }
            return Err(format!("OCR failed: {}", err_msg.lines().next().unwrap_or(err_msg)));
        }
    }
    let text = res.stdout.trim().to_string();
    if !text.is_empty() {
        let copy_res = sys::run_cmd("wl-copy", &[], Some(text.as_bytes()), 2000);
        if copy_res.code == 0 {
            metro_toast("Doc Scan OCR copied to clipboard");
        }
    }
    Ok(text)
}

fn is_safe_web_url(raw: &str) -> bool {
    let s = raw.trim();
    if s.is_empty() || s.len() > 4096 {
        return false;
    }
    if !(s.starts_with("http://") || s.starts_with("https://")) {
        return false;
    }
    !s.chars().any(|c| c.is_control() || c.is_whitespace())
}

fn extract_boundary(content_type: &str) -> Option<String> {
    for part in content_type.split(';') {
        let trimmed = part.trim();
        if let Some(rest) = trimmed.strip_prefix("boundary=") {
            let b = rest.trim().trim_matches('"');
            if !b.is_empty() {
                return Some(b.to_string());
            }
        }
    }
    None
}

fn extract_cd_attr(header: &str, attr: &str) -> Option<String> {
    let needle = format!("{}=", attr);
    let pos = header.find(&needle)?;
    let rest = &header[pos + needle.len()..];
    if let Some(stripped) = rest.strip_prefix('"') {
        let end = stripped.find('"')?;
        Some(stripped[..end].to_string())
    } else {
        let end = rest.find(';').unwrap_or(rest.len());
        Some(rest[..end].trim().to_string())
    }
}

#[derive(Default)]
struct SharePayload {
    title: String,
    text: String,
    url: String,
    files: Vec<(String, Vec<u8>)>,
}

fn find_bytes(haystack: &[u8], needle: &[u8]) -> Option<usize> {
    if needle.is_empty() || needle.len() > haystack.len() {
        return None;
    }
    haystack.windows(needle.len()).position(|w| w == needle)
}

fn parse_multipart_share(content_type: &str, body: &[u8]) -> SharePayload {
    let mut out = SharePayload::default();
    let boundary = match extract_boundary(content_type) {
        Some(b) => b,
        None => return out,
    };
    let delim = format!("--{}", boundary).into_bytes();
    let mut pos = match find_bytes(body, &delim) {
        Some(i) => i + delim.len(),
        None => return out,
    };

    while pos < body.len() {
        if body[pos..].starts_with(b"--") {
            break;
        }
        if body[pos..].starts_with(b"\r\n") {
            pos += 2;
        } else if body[pos..].starts_with(b"\n") {
            pos += 1;
        }
        let next = match find_bytes(&body[pos..], &delim) {
            Some(rel) => pos + rel,
            None => break,
        };
        let mut part = &body[pos..next];
        if part.ends_with(b"\r\n") {
            part = &part[..part.len() - 2];
        } else if part.ends_with(b"\n") {
            part = &part[..part.len() - 1];
        }

        if let Some(hdr_end) = find_bytes(part, b"\r\n\r\n") {
            let hdr_str = String::from_utf8_lossy(&part[..hdr_end]);
            let data = &part[hdr_end + 4..];
            let mut cd_line = "";
            for line in hdr_str.lines() {
                if line.to_ascii_lowercase().starts_with("content-disposition:") {
                    cd_line = line;
                    break;
                }
            }
            let field_name = extract_cd_attr(cd_line, "name").unwrap_or_default();
            let filename = extract_cd_attr(cd_line, "filename");
            if let Some(fname) = filename {
                if !fname.is_empty() && !data.is_empty() {
                    out.files.push((fname, data.to_vec()));
                }
            } else {
                let val = String::from_utf8_lossy(data).trim().to_string();
                match field_name.as_str() {
                    "title" => out.title = val,
                    "text" => out.text = val,
                    "url" => out.url = val,
                    _ => {}
                }
            }
        }
        pos = next + delim.len();
    }
    out
}

fn percent_encode_query(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else if b == b' ' {
            out.push_str("%20");
        } else {
            out.push_str(&format!("%{:02X}", b));
        }
    }
    out
}

fn trigger_ring() {
    metro_toast("Phone is ringing this laptop");
    thread::spawn(|| {
        let (prev_vol, prev_muted) = read_audio_info();
        let bumped = prev_muted || prev_vol < 65;
        if prev_muted {
            let _ = sys::run_cmd(
                "wpctl",
                &["set-mute", "@DEFAULT_AUDIO_SINK@", "0"],
                None,
                1200,
            );
        }
        if prev_vol < 65 {
            let _ = sys::run_cmd(
                "wpctl",
                &["set-volume", "@DEFAULT_AUDIO_SINK@", "70%"],
                None,
                1200,
            );
        }
        for _ in 0..3 {
            let _ = sys::run_cmd(
                "ffplay",
                &[
                    "-f",
                    "lavfi",
                    "-i",
                    "sine=frequency=920:duration=0.22",
                    "-nodisp",
                    "-autoexit",
                    "-loglevel",
                    "quiet",
                ],
                None,
                1500,
            );
            thread::sleep(Duration::from_millis(140));
        }
        if bumped {
            let restore_arg = format!("{}%", prev_vol.clamp(0, 150));
            let _ = sys::run_cmd(
                "wpctl",
                &["set-volume", "@DEFAULT_AUDIO_SINK@", &restore_arg],
                None,
                1200,
            );
            if prev_muted {
                let _ = sys::run_cmd(
                    "wpctl",
                    &["set-mute", "@DEFAULT_AUDIO_SINK@", "1"],
                    None,
                    1200,
                );
            }
        }
    });
}

struct LoginLimiter {
    fails: u32,
    locked_until: Option<Instant>,
}

impl LoginLimiter {
    fn new() -> Self {
        Self {
            fails: 0,
            locked_until: None,
        }
    }

    fn check_locked(&mut self) -> Option<u64> {
        if let Some(until) = self.locked_until {
            let now = Instant::now();
            if now < until {
                return Some((until - now).as_secs().max(1));
            }
            self.locked_until = None;
            self.fails = 0;
        }
        None
    }

    fn record_failure(&mut self) -> Option<u64> {
        self.fails += 1;
        if self.fails >= MAX_LOGIN_FAILS {
            self.locked_until = Some(Instant::now() + Duration::from_secs(LOGIN_LOCKOUT_SECS));
            return Some(LOGIN_LOCKOUT_SECS);
        }
        None
    }

    fn record_success(&mut self) {
        self.fails = 0;
        self.locked_until = None;
    }
}

struct AuthConfig {
    username: String,
    password: String,
    basic_token: String,
    session_token: String,
}

impl AuthConfig {
    fn from_pair(username: String, password: String) -> Self {
        let basic_token = http_tls::base64_encode(format!("{}:{}", username, password).as_bytes());
        let session_token =
            sha256::sha256_hex(format!("metro-session-v1:{}:{}", username, password).as_bytes());
        Self {
            username,
            password,
            basic_token,
            session_token,
        }
    }
}

fn check_cookie_auth(cookie_header: &str, expected_session: &str) -> bool {
    for part in cookie_header.split(';') {
        if let Some((k, v)) = part.trim().split_once('=') {
            if k.trim() == "metro_session" {
                return http_tls::ct_eq(v.trim().as_bytes(), expected_session.as_bytes());
            }
        }
    }
    false
}

fn is_authed(req: &http_tls::HttpRequest, auth: &AuthConfig) -> bool {
    check_cookie_auth(req.header("cookie"), &auth.session_token)
        || req.check_basic_auth(&auth.basic_token)
}

fn render_login_html(is_https: bool) -> String {
    let accent = read_accent_color();
    let host = http_tls::machine_hostname();
    let tls_badge = if is_https { "HTTPS" } else { "HTTP" };
    format!(
        r##"<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover">
<meta name="theme-color" content="#000000">
<meta name="mobile-web-app-capable" content="yes">
<link rel="manifest" href="/manifest.json">
<link rel="icon" type="image/png" sizes="192x192" href="/icon-192.png">
<link rel="apple-touch-icon" href="/icon-192.png">
<title>Metro Companion</title>
<style>
  :root{{--accent:{accent};}}
  *{{box-sizing:border-box;}}
  html,body{{margin:0;padding:0;background:#000;color:#fff;font-family:"Selawik","Segoe UI",system-ui,sans-serif;min-height:100vh;display:flex;align-items:center;justify-content:center;}}
  .box{{width:100%;max-width:360px;padding:28px 22px;}}
  .kicker{{display:inline-block;font-family:ui-monospace,monospace;font-size:10px;padding:2px 6px;border:1px solid var(--accent);color:var(--accent);letter-spacing:1px;}}
  h1{{margin:10px 0 4px 0;font-size:32px;font-weight:300;letter-spacing:-0.4px;}}
  .sub{{margin:0 0 24px 0;font-size:13px;color:#9a9a9a;}}
  label{{display:block;font-size:11px;color:#9a9a9a;letter-spacing:0.8px;text-transform:uppercase;margin:14px 0 6px 0;}}
  input{{width:100%;background:#121212;color:#fff;border:1px solid #2e2e2e;border-radius:0;padding:12px;font-size:15px;outline:none;}}
  input:focus{{border-color:var(--accent);}}
  button{{margin-top:20px;width:100%;background:var(--accent);color:#fff;border:none;border-radius:0;padding:13px;font-size:14px;font-weight:600;letter-spacing:0.6px;cursor:pointer;}}
  #err{{margin-top:12px;font-size:12px;color:#e51400;min-height:16px;}}
</style>
</head>
<body>
  <div class="box">
    <span class="kicker">{tls_badge}</span>
    <h1>{host}</h1>
    <p class="sub">Sign in once to unlock Metro Companion</p>
    <form id="f">
      <label for="u">Username</label>
      <input id="u" name="username" autocomplete="username" autocapitalize="none" required>
      <label for="p">Password</label>
      <input id="p" name="password" type="password" autocomplete="current-password" required>
      <button type="submit" id="btn">SIGN IN</button>
      <div id="err"></div>
    </form>
  </div>
<script>
  if ('serviceWorker' in navigator) navigator.serviceWorker.register('/sw.js').catch(()=>{{}});
  document.getElementById('f').addEventListener('submit', async (e) => {{
    e.preventDefault();
    const btn = document.getElementById('btn');
    const err = document.getElementById('err');
    btn.disabled = true; err.textContent = '';
    try {{
      const res = await fetch('/api/login', {{
        method: 'POST',
        credentials: 'same-origin',
        headers: {{'Content-Type': 'application/json'}},
        body: JSON.stringify({{
          username: document.getElementById('u').value.trim(),
          password: document.getElementById('p').value
        }})
      }});
      if (res.ok) {{ window.location.replace('/'); return; }}
      err.textContent = 'Invalid username or password';
    }} catch (_) {{ err.textContent = 'Connection error'; }}
    btn.disabled = false;
  }});
</script>
</body>
</html>"##,
        accent = accent,
        host = host,
        tls_badge = tls_badge
    )
}

fn proxy_to_loopback(
    client: &mut ConnStream,
    req: &http_tls::HttpRequest,
    basic_token: &str,
    backend_port: u16,
    sub_path: &str,
) {
    let addr = SocketAddr::from(([127, 0, 0, 1], backend_port));
    let mut backend = match TcpStream::connect_timeout(&addr, Duration::from_secs(2)) {
        Ok(s) => s,
        Err(_) => {
            let body = b"<!doctype html><html><body style='background:#000;color:#fff;font-family:sans-serif;padding:24px'><h2>Stream offline</h2><p><a href='/' style='color:#00aba9'>Back to Metro Companion</a></p></body></html>";
            let _ = http_tls::write_response(
                client,
                503,
                "Service Unavailable",
                Some("text/html; charset=utf-8"),
                &[("Cache-Control", "no-store")],
                body,
                true,
            );
            return;
        }
    };
    let _ = backend.set_nodelay(true);
    client.set_nodelay(true);

    let target = if req.query.is_empty() {
        sub_path.to_string()
    } else {
        format!("{}?{}", sub_path, req.query)
    };
    let mut head = format!(
        "{} {} HTTP/1.1\r\nHost: 127.0.0.1:{}\r\nAuthorization: Basic {}\r\nConnection: close\r\n",
        req.method, target, backend_port, basic_token
    );
    let ct = req.header("content-type");
    if !ct.is_empty() {
        head.push_str(&format!("Content-Type: {}\r\n", ct));
    }
    if !req.body.is_empty() {
        head.push_str(&format!("Content-Length: {}\r\n", req.body.len()));
    }
    head.push_str("\r\n");

    if backend.write_all(head.as_bytes()).is_err() {
        return;
    }
    if !req.body.is_empty() && backend.write_all(&req.body).is_err() {
        return;
    }
    let _ = backend.flush();

    let mut buf = [0u8; 8192];
    loop {
        match backend.read(&mut buf) {
            Ok(0) | Err(_) => break,
            Ok(n) => {
                if client.write_all(&buf[..n]).is_err() || client.flush().is_err() {
                    break;
                }
            }
        }
    }
}

fn build_manifest_json() -> String {
    let accent = read_accent_color();
    Json::obj(vec![
        ("id", Json::Str("/".into())),
        ("name", Json::Str("Metro Companion".into())),
        ("short_name", Json::Str("Metro".into())),
        ("start_url", Json::Str("/".into())),
        ("scope", Json::Str("/".into())),
        ("display", Json::Str("standalone".into())),
        ("orientation", Json::Str("portrait".into())),
        ("background_color", Json::Str("#000000".into())),
        ("theme_color", Json::Str(accent)),
        (
            "icons",
            Json::Array(vec![
                Json::obj(vec![
                    ("src", Json::Str("/icon-192.png".into())),
                    ("sizes", Json::Str("192x192".into())),
                    ("type", Json::Str("image/png".into())),
                    ("purpose", Json::Str("any".into())),
                ]),
                Json::obj(vec![
                    ("src", Json::Str("/icon-192.png".into())),
                    ("sizes", Json::Str("192x192".into())),
                    ("type", Json::Str("image/png".into())),
                    ("purpose", Json::Str("maskable".into())),
                ]),
                Json::obj(vec![
                    ("src", Json::Str("/icon-512.png".into())),
                    ("sizes", Json::Str("512x512".into())),
                    ("type", Json::Str("image/png".into())),
                    ("purpose", Json::Str("any".into())),
                ]),
                Json::obj(vec![
                    ("src", Json::Str("/icon-512.png".into())),
                    ("sizes", Json::Str("512x512".into())),
                    ("type", Json::Str("image/png".into())),
                    ("purpose", Json::Str("maskable".into())),
                ]),
            ]),
        ),
        (
            "share_target",
            Json::obj(vec![
                ("action", Json::Str("/share-target".into())),
                ("method", Json::Str("POST".into())),
                ("enctype", Json::Str("multipart/form-data".into())),
                (
                    "params",
                    Json::obj(vec![
                        ("title", Json::Str("title".into())),
                        ("text", Json::Str("text".into())),
                        ("url", Json::Str("url".into())),
                        (
                            "files",
                            Json::Array(vec![Json::obj(vec![
                                ("name", Json::Str("files".into())),
                                (
                                    "accept",
                                    Json::Array(vec![
                                        Json::Str("*/*".into()),
                                        Json::Str("image/*".into()),
                                        Json::Str("video/*".into()),
                                        Json::Str("application/*".into()),
                                        Json::Str("text/*".into()),
                                    ]),
                                ),
                            ])]),
                        ),
                    ]),
                ),
            ]),
        ),
    ])
    .to_string_compact()
}

fn render_companion_html(ts_ip: &str, is_https: bool) -> String {
    let accent = read_accent_color();
    let (screen_url, _) = tailscale_url_for_port(ts_ip, 8766);
    let (cam_url, _) = tailscale_url_for_port(ts_ip, 8765);
    http_tls::load_web_template("companion.html", COMPANION_HTML_TMPL)
        .replace("{{ACCENT}}", &accent)
        .replace("{{HOST_NAME}}", &http_tls::machine_hostname())
        .replace("{{TLS_CLS}}", if is_https { "tls" } else { "" })
        .replace("{{TLS_BADGE}}", if is_https { "HTTPS" } else { "HTTP" })
        .replace("{{SCREEN_URL}}", &screen_url)
        .replace("{{CAM_URL}}", &cam_url)
}

fn build_status_json(ts_ip: &str) -> String {
    let (bat_pct, bat_chg) = read_battery_info();
    let cpu_temp = read_cpu_temp();
    let power_profile = read_power_profile();
    let keep_awake = read_keep_awake();
    let (m_status, m_title, m_artist) = read_media_info();
    let (vol_pct, muted) = read_audio_info();
    let screen_on = is_proc_running("metro-core screen-stream$");
    let cam_on = is_proc_running("metro-core cam-stream$");
    let (screen_url, _) = tailscale_url_for_port(ts_ip, 8766);
    let (cam_url, _) = tailscale_url_for_port(ts_ip, 8765);

    Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("host", Json::Str(http_tls::machine_hostname())),
        ("accent", Json::Str(read_accent_color())),
        (
            "battery",
            Json::obj(vec![
                ("pct", Json::Int(bat_pct)),
                ("charging", Json::Bool(bat_chg)),
            ]),
        ),
        ("cpuTemp", Json::Int(cpu_temp)),
        ("powerProfile", Json::Str(power_profile)),
        ("keepAwake", Json::Bool(keep_awake)),
        (
            "media",
            Json::obj(vec![
                ("status", Json::Str(m_status)),
                ("title", Json::Str(m_title)),
                ("artist", Json::Str(m_artist)),
            ]),
        ),
        (
            "audio",
            Json::obj(vec![
                ("volumePct", Json::Int(vol_pct)),
                ("muted", Json::Bool(muted)),
            ]),
        ),
        (
            "remote",
            Json::obj(vec![
                ("screenOn", Json::Bool(screen_on)),
                ("camOn", Json::Bool(cam_on)),
                ("screenUrl", Json::Str(screen_url)),
                ("camUrl", Json::Str(cam_url)),
            ]),
        ),
    ])
    .to_string_compact()
}

fn run_action(action: &str) -> Result<String, String> {
    let ctl = http_tls::remote_ctl_path();
    let ctl_s = ctl.to_string_lossy().to_string();
    let scripts_dir = sys::home_dir().join(".config/quickshell/metro/scripts");

    match action {
        "lock" => {
            sys::spawn_detached("/bin/bash", &[&ctl_s, "lock"]);
            Ok("locked".into())
        }
        "unlock-input" => {
            sys::spawn_detached("/bin/bash", &[&ctl_s, "input", "unlock"]);
            Ok("unlocked".into())
        }
        "screenshot" => {
            let ss = scripts_dir.join("screenshot.sh");
            sys::spawn_detached("/bin/bash", &[&ss.to_string_lossy(), "save-screen"]);
            Ok("screenshot".into())
        }
        "ring" => {
            trigger_ring();
            Ok("ringing".into())
        }
        "keep-awake" => {
            let ka = scripts_dir.join("keep-awake.sh");
            let res = sys::run_cmd("/bin/bash", &[&ka.to_string_lossy(), "toggle"], None, 2000);
            Ok(res.stdout.trim().to_string())
        }
        "cycle-power" => {
            let cur = sys::run_cmd("powerprofilesctl", &["get"], None, 1200);
            let next = match cur.stdout.trim() {
                "power-saver" => "balanced",
                "balanced" => "performance",
                _ => "power-saver",
            };
            let res = sys::run_cmd("powerprofilesctl", &["set", next], None, 1500);
            if res.code == 0 {
                metro_toast(&format!("Power mode: {}", next));
                Ok(next.into())
            } else {
                Err("powerprofilesctl failed".into())
            }
        }
        "screen-start" => {
            let res = sys::run_cmd("/bin/bash", &[&ctl_s, "screen", "start"], None, 6000);
            if res.code == 0 {
                Ok("started".into())
            } else {
                Err("Failed to start screen stream".into())
            }
        }
        "screen-stop" => {
            let _ = sys::run_cmd("/bin/bash", &[&ctl_s, "screen", "stop"], None, 4000);
            Ok("stopped".into())
        }
        "cam-start" => {
            let res = sys::run_cmd("/bin/bash", &[&ctl_s, "cam", "start"], None, 6000);
            if res.code == 0 {
                Ok("started".into())
            } else {
                Err("Failed to start camera stream".into())
            }
        }
        "cam-stop" => {
            let _ = sys::run_cmd("/bin/bash", &[&ctl_s, "cam", "stop"], None, 4000);
            Ok("stopped".into())
        }
        _ => Err("Unknown action".into()),
    }
}

fn handle_client(
    mut stream: ConnStream,
    ts_ip: Arc<String>,
    auth: Arc<AuthConfig>,
    limiter: Arc<Mutex<LoginLimiter>>,
    vmouse: Arc<Mutex<Option<VirtualMouse>>>,
    vkbd: Arc<Mutex<Option<VirtualKeyboard>>>,
    is_https: bool,
    shutdown_flag: Arc<AtomicBool>,
) {
    let mut read_buf = Vec::new();
    loop {
        if shutdown_flag.load(Ordering::SeqCst) {
            break;
        }
        let req = match http_tls::read_http_request_with_limit(&mut stream, &mut read_buf, |p| {
            if p == "/api/upload" || p == "/share-target" || p == "/screen/upload" {
                MAX_UPLOAD_BYTES
            } else if p == "/api/doc-ocr" {
                16 * 1024 * 1024
            } else if p == "/cam/talk-chunk" {
                131072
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

        let close = req.wants_close();

        // Reject cross-site POST CSRF (exempt /share-target used by Android Share Sheet)
        if req.method == "POST"
            && req.path != "/share-target"
            && req.header("sec-fetch-site").eq_ignore_ascii_case("cross-site")
        {
            let _ = http_tls::write_response(
                &mut stream,
                403,
                "Forbidden",
                Some("application/json"),
                &[("Cache-Control", "no-store")],
                b"{\"ok\":false,\"error\":\"Cross-site request blocked\"}",
                true,
            );
            break;
        }

        // Public PWA metadata on Tailscale-only interface (no sensitive data)
        match (req.method.as_str(), req.path.as_str()) {
            ("GET", "/manifest.json") => {
                let body = build_manifest_json();
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("application/manifest+json; charset=utf-8"),
                    &[("Cache-Control", "no-cache")],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
                if close {
                    break;
                }
                continue;
            }
            ("GET", "/sw.js") => {
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("application/javascript; charset=utf-8"),
                    &[
                        ("Cache-Control", "no-cache"),
                        ("Service-Worker-Allowed", "/"),
                    ],
                    SW_JS,
                    close,
                )
                .is_err()
                {
                    break;
                }
                if close {
                    break;
                }
                continue;
            }
            ("GET", "/icon-192.png") => {
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("image/png"),
                    &[("Cache-Control", "public, max-age=86400")],
                    ICON_192,
                    close,
                )
                .is_err()
                {
                    break;
                }
                if close {
                    break;
                }
                continue;
            }
            ("GET", "/icon-512.png") => {
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("image/png"),
                    &[("Cache-Control", "public, max-age=86400")],
                    ICON_512,
                    close,
                )
                .is_err()
                {
                    break;
                }
                if close {
                    break;
                }
                continue;
            }
            ("POST", "/api/login") => {
                if let Some(wait_s) = limiter.lock().unwrap().check_locked() {
                    let wait_str = wait_s.to_string();
                    let body = Json::obj(vec![
                        ("ok", Json::Bool(false)),
                        ("error", Json::Str("Too many attempts, try again later".into())),
                    ])
                    .to_string_compact();
                    let _ = http_tls::write_response(
                        &mut stream,
                        429,
                        "Too Many Requests",
                        Some("application/json"),
                        &[("Retry-After", &wait_str), ("Cache-Control", "no-store")],
                        body.as_bytes(),
                        true,
                    );
                    break;
                }
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let u = parsed.get("username").and_then(|v| v.as_str()).unwrap_or("");
                let p = parsed.get("password").and_then(|v| v.as_str()).unwrap_or("");
                let ok = http_tls::ct_eq(u.as_bytes(), auth.username.as_bytes())
                    && http_tls::ct_eq(p.as_bytes(), auth.password.as_bytes());
                if ok {
                    limiter.lock().unwrap().record_success();
                    let sec = if is_https { "; Secure" } else { "" };
                    let cookie = format!(
                        "metro_session={}; Path=/; HttpOnly; SameSite=Lax; Max-Age=2592000{}",
                        auth.session_token, sec
                    );
                    let body = Json::obj(vec![("ok", Json::Bool(true))]).to_string_compact();
                    if http_tls::write_response(
                        &mut stream,
                        200,
                        "OK",
                        Some("application/json"),
                        &[("Set-Cookie", &cookie), ("Cache-Control", "no-store")],
                        body.as_bytes(),
                        close,
                    )
                    .is_err()
                    {
                        break;
                    }
                } else {
                    let locked_now = limiter.lock().unwrap().record_failure();
                    let (status, reason, msg) = if locked_now.is_some() {
                        (429, "Too Many Requests", "Too many failed attempts (locked 60s)")
                    } else {
                        (401, "Unauthorized", "Invalid credentials")
                    };
                    let body = Json::obj(vec![
                        ("ok", Json::Bool(false)),
                        ("error", Json::Str(msg.into())),
                    ])
                    .to_string_compact();
                    if http_tls::write_response(
                        &mut stream,
                        status,
                        reason,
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
                if close {
                    break;
                }
                continue;
            }
            ("POST", "/api/logout") => {
                let sec = if is_https { "; Secure" } else { "" };
                let cookie = format!(
                    "metro_session=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0{}",
                    sec
                );
                let body = Json::obj(vec![("ok", Json::Bool(true))]).to_string_compact();
                if http_tls::write_response(
                    &mut stream,
                    200,
                    "OK",
                    Some("application/json"),
                    &[("Set-Cookie", &cookie), ("Cache-Control", "no-store")],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
                if close {
                    break;
                }
                continue;
            }
            ("GET", "/") => {
                // Always return 200 OK on start_url so Android Chrome mints a true WebAPK (no Chrome badge)
                let html = if is_authed(&req, &auth) {
                    render_companion_html(&ts_ip, is_https)
                } else {
                    render_login_html(is_https)
                };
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
                if close {
                    break;
                }
                continue;
            }
            _ => {}
        }

        if !is_authed(&req, &auth) {
            if req.path.starts_with("/api/") {
                let body = Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("error", Json::Str("Unauthorized".into())),
                ])
                .to_string_compact();
                let _ = http_tls::write_response(
                    &mut stream,
                    401,
                    "Unauthorized",
                    Some("application/json"),
                    &[("Cache-Control", "no-store")],
                    body.as_bytes(),
                    true,
                );
            } else {
                let _ = http_tls::write_response(
                    &mut stream,
                    302,
                    "Found",
                    None,
                    &[("Location", "/")],
                    b"",
                    true,
                );
            }
            break;
        }

        // Single-origin reverse proxy for Screen Live (/screen/*) & Camera Intercom (/cam/*)
        if req.path == "/screen" {
            let _ = http_tls::write_response(
                &mut stream,
                302,
                "Found",
                None,
                &[("Location", "/screen/")],
                b"",
                close,
            );
            if close {
                break;
            }
            continue;
        }
        if let Some(rest) = req.path.strip_prefix("/screen/") {
            let sub = format!("/{}", rest);
            proxy_to_loopback(&mut stream, &req, &auth.basic_token, SCREEN_LOOPBACK_PORT, &sub);
            break;
        }
        if req.path == "/cam" {
            let _ = http_tls::write_response(
                &mut stream,
                302,
                "Found",
                None,
                &[("Location", "/cam/")],
                b"",
                close,
            );
            if close {
                break;
            }
            continue;
        }
        if let Some(rest) = req.path.strip_prefix("/cam/") {
            let sub = format!("/{}", rest);
            proxy_to_loopback(&mut stream, &req, &auth.basic_token, CAM_LOOPBACK_PORT, &sub);
            break;
        }

        match (req.method.as_str(), req.path.as_str()) {
            ("GET", "/api/status") => {
                let body = build_status_json(&ts_ip);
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
            ("POST", "/api/media") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let act = parsed.get("action").and_then(|v| v.as_str()).unwrap_or("");
                let sub = match act {
                    "play-pause" => Some("play-pause"),
                    "next" => Some("next"),
                    "prev" | "previous" => Some("previous"),
                    _ => None,
                };
                if let Some(cmd) = sub {
                    let _ = sys::run_cmd("playerctl", &[cmd], None, 1500);
                    let body = Json::obj(vec![("ok", Json::Bool(true))]).to_string_compact();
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
                } else if http_tls::write_response(&mut stream, 400, "Bad Request", None, &[], b"", close).is_err() {
                    break;
                }
            }
            ("POST", "/api/volume") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                if parsed.get("mute").is_some() {
                    let _ = sys::run_cmd(
                        "wpctl",
                        &["set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"],
                        None,
                        1500,
                    );
                } else if let Some(pct) = parsed.get("pct").and_then(|v| v.as_i64()) {
                    let clamped = pct.clamp(0, 100);
                    let arg = format!("{}%", clamped);
                    let _ = sys::run_cmd(
                        "wpctl",
                        &["set-volume", "@DEFAULT_AUDIO_SINK@", &arg],
                        None,
                        1500,
                    );
                }
                let (v_pct, muted) = read_audio_info();
                let body = Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("volumePct", Json::Int(v_pct)),
                    ("muted", Json::Bool(muted)),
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
            ("GET", "/api/clip") => {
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
            ("POST", "/api/clip") => {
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
            ("POST", "/api/upload") => {
                let raw_name = req.query_param("name").unwrap_or_default();
                let folder = req.query_param("folder").unwrap_or_default();
                let subdir = if folder.eq_ignore_ascii_case("scans") {
                    Some("scans")
                } else {
                    None
                };
                let (status, reason, body) =
                    match save_uploaded_file_in(&raw_name, &req.body, subdir) {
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
            ("POST", "/api/doc-ocr") => {
                let (status, reason, body) = match run_doc_ocr(&req.body) {
                    Ok(text) => {
                        let chars = text.chars().count() as i64;
                        (
                            200,
                            "OK",
                            Json::obj(vec![
                                ("ok", Json::Bool(true)),
                                ("text", Json::Str(text)),
                                ("chars", Json::Int(chars)),
                            ])
                            .to_string_compact(),
                        )
                    }
                    Err(e) => {
                        let code = if e.starts_with("Unsupported") { 400 } else { 500 };
                        let rsn = if code == 400 { "Bad Request" } else { "Internal Server Error" };
                        (
                            code,
                            rsn,
                            Json::obj(vec![
                                ("ok", Json::Bool(false)),
                                ("error", Json::Str(e)),
                            ])
                            .to_string_compact(),
                        )
                    }
                };
                if http_tls::write_response(
                    &mut stream,
                    status,
                    reason,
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
            ("POST", "/api/open-url") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let url = parsed.get("url").and_then(|v| v.as_str()).unwrap_or("").trim();
                if !is_safe_web_url(url) {
                    let body = Json::obj(vec![
                        ("ok", Json::Bool(false)),
                        ("error", Json::Str("Invalid URL".into())),
                    ])
                    .to_string_compact();
                    if http_tls::write_response(
                        &mut stream,
                        400,
                        "Bad Request",
                        Some("application/json"),
                        &[],
                        body.as_bytes(),
                        close,
                    )
                    .is_err()
                    {
                        break;
                    }
                } else {
                    sys::spawn_detached("xdg-open", &[url]);
                    metro_toast("Opened URL from phone");
                    let body = Json::obj(vec![("ok", Json::Bool(true))]).to_string_compact();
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
            }
            ("POST", "/api/touchpad") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let (status, reason, body) = match handle_touchpad_event(&vmouse, &vkbd, &parsed) {
                    Ok(()) => (
                        200,
                        "OK",
                        Json::obj(vec![("ok", Json::Bool(true))]).to_string_compact(),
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
                    &[("Cache-Control", "no-store")],
                    body.as_bytes(),
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            ("POST", "/api/action") => {
                let raw = String::from_utf8_lossy(&req.body);
                let parsed = json::parse(&raw).unwrap_or(Json::Null);
                let act = parsed.get("action").and_then(|v| v.as_str()).unwrap_or("");
                let (status, reason, body) = match run_action(act) {
                    Ok(res) => (
                        200,
                        "OK",
                        Json::obj(vec![
                            ("ok", Json::Bool(true)),
                            ("result", Json::Str(res)),
                        ])
                        .to_string_compact(),
                    ),
                    Err(e) => (
                        400,
                        "Bad Request",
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
            ("POST", "/share-target") => {
                let ct = req.header("content-type").to_string();
                let payload = parse_multipart_share(&ct, &req.body);
                let mut saved_files = 0usize;
                for (fname, data) in &payload.files {
                    if save_uploaded_file(fname, data).is_ok() {
                        saved_files += 1;
                    }
                }
                let shared_text = if !payload.url.is_empty() {
                    payload.url.clone()
                } else if !payload.text.is_empty() {
                    payload.text.clone()
                } else {
                    payload.title.clone()
                };
                if !shared_text.is_empty() {
                    let _ = write_laptop_clipboard(&shared_text);
                }
                let summary = if saved_files > 0 {
                    format!("Saved {} file(s) to Downloads", saved_files)
                } else if !shared_text.is_empty() {
                    "Shared text copied to laptop".to_string()
                } else {
                    "Nothing shared".to_string()
                };
                let loc = format!("/?shared={}", percent_encode_query(&summary));
                if http_tls::write_response(
                    &mut stream,
                    303,
                    "See Other",
                    None,
                    &[("Location", &loc)],
                    b"",
                    close,
                )
                .is_err()
                {
                    break;
                }
            }
            _ => {
                if http_tls::write_response(&mut stream, 404, "Not Found", None, &[], b"", close)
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

fn detect_tailscale_state(ts_ip: &str, tls: bool) -> &'static str {
    let has_bin = sys::run_cmd("which", &["tailscale"], None, 1000).code == 0;
    if !has_bin {
        return "not_installed";
    }
    if !ts_ip.is_empty() {
        return if tls { "ready" } else { "no_https" };
    }
    let active = sys::run_cmd("systemctl", &["is-active", "--quiet", "tailscaled"], None, 1200).code == 0;
    if !active {
        "stopped"
    } else {
        "logged_out"
    }
}

fn cmd_info() {
    let running = is_proc_running("metro-core companion$");
    let screen_on = is_proc_running("metro-core screen-stream$");
    let cam_on = is_proc_running("metro-core cam-stream$");
    let ts_ip = http_tls::get_tailscale_ip().unwrap_or_default();
    let (url, tls) = if !ts_ip.is_empty() {
        tailscale_url_for_port(&ts_ip, PORT)
    } else {
        (String::new(), false)
    };
    let ts_state = detect_tailscale_state(&ts_ip, tls);
    let fqdn = fs::read_to_string(sys::home_dir().join(".config/quickshell/metro/certs/fqdn.txt"))
        .unwrap_or_default()
        .trim()
        .to_string();
    let (username, password) = http_tls::ensure_auth();

    let mut qr_uri = String::new();
    if !url.is_empty() {
        let res = sys::run_cmd_bytes(
            "qrencode",
            &["-t", "PNG", "-s", "6", "-m", "2", "-l", "M", "-o", "-"],
            Some(url.as_bytes()),
            4000,
        );
        if res.code == 0 && !res.stdout.is_empty() {
            qr_uri = format!(
                "data:image/png;base64,{}",
                http_tls::base64_encode(&res.stdout)
            );
        }
    }

    json::emit(&Json::obj(vec![
        ("running", Json::Bool(running)),
        ("screenOn", Json::Bool(screen_on)),
        ("camOn", Json::Bool(cam_on)),
        ("tailscaleState", Json::Str(ts_state.into())),
        ("url", Json::Str(url)),
        ("fqdn", Json::Str(fqdn)),
        ("qrDataUri", Json::Str(qr_uri)),
        ("username", Json::Str(username)),
        ("password", Json::Str(password)),
        ("tls", Json::Bool(tls)),
        ("tailscaleIp", Json::Str(ts_ip)),
    ]));
}

fn export_web_to_dir(dir: &Path, force: bool) -> Result<Vec<String>, String> {
    fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    let files: [(&str, &str); 3] = [
        ("companion.html", COMPANION_HTML_TMPL),
        ("screen.html", SCREEN_HTML_TMPL),
        ("cam.html", CAM_HTML_TMPL),
    ];
    let mut written = Vec::new();
    for (name, content) in files {
        let dst = dir.join(name);
        if force || !dst.exists() {
            fs::write(&dst, content).map_err(|e| e.to_string())?;
            written.push(name.to_string());
        }
    }
    Ok(written)
}

fn cmd_export_web(force: bool) {
    let dir = sys::home_dir().join(".config/quickshell/metro/web");
    match export_web_to_dir(&dir, force) {
        Ok(written) => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("dir", Json::Str(dir.to_string_lossy().into_owned())),
                (
                    "written",
                    Json::Array(written.into_iter().map(Json::Str).collect()),
                ),
            ]));
        }
        Err(e) => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str(e)),
            ]));
            std::process::exit(1);
        }
    }
}

pub fn run(args: &[String]) {
    if args.iter().any(|a| a == "--info") {
        cmd_info();
        return;
    }
    if args.iter().any(|a| a == "--export-web") {
        let force = args.iter().any(|a| a == "--force");
        cmd_export_web(force);
        return;
    }

    sys::install_stop_handlers();

    let ts_ip = match http_tls::get_tailscale_ip() {
        Some(ip) => ip,
        None => {
            eprintln!(
                "[companion] Tailscale IPv4 not available (refusing to bind non-Tailscale interface)."
            );
            std::process::exit(2);
        }
    };

    let (username, password) = http_tls::ensure_auth();
    let auth_cfg = Arc::new(AuthConfig::from_pair(username, password));
    let tls_ctx = http_tls::load_tailscale_tls_context("companion");
    let is_https = tls_ctx.is_some();

    let bind_addr = format!("{}:{}", ts_ip, PORT);
    let listener = match TcpListener::bind(&bind_addr) {
        Ok(l) => l,
        Err(e) => {
            eprintln!("[companion] bind {} failed: {}", bind_addr, e);
            std::process::exit(1);
        }
    };
    let _ = listener.set_nonblocking(true);

    let ts_ip_arc = Arc::new(ts_ip);
    let limiter = Arc::new(Mutex::new(LoginLimiter::new()));
    let vmouse: Arc<Mutex<Option<VirtualMouse>>> = Arc::new(Mutex::new(None));
    let vkbd: Arc<Mutex<Option<VirtualKeyboard>>> = Arc::new(Mutex::new(None));
    let shutdown_flag = Arc::new(AtomicBool::new(false));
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
                let ip_c = Arc::clone(&ts_ip_arc);
                let auth_c = Arc::clone(&auth_cfg);
                let lim_c = Arc::clone(&limiter);
                let vm_c = Arc::clone(&vmouse);
                let vk_c = Arc::clone(&vkbd);
                let flag_c = Arc::clone(&shutdown_flag);
                thread::spawn(move || {
                    let conn = match tls_c {
                        Some(ctx) => match ctx.accept(tcp) {
                            Ok(ts) => ConnStream::Tls(ts),
                            Err(_) => return,
                        },
                        None => ConnStream::Plain(tcp),
                    };
                    handle_client(conn, ip_c, auth_c, lim_c, vm_c, vk_c, is_https, flag_c);
                });
            }
            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
            Err(_) => thread::sleep(Duration::from_millis(50)),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_url_and_filename_safety() {
        assert!(is_safe_web_url("https://example.com/path?a=1"));
        assert!(is_safe_web_url("http://100.64.0.1:8764/"));
        assert!(!is_safe_web_url("javascript:alert(1)"));
        assert!(!is_safe_web_url("file:///etc/passwd"));
        assert!(!is_safe_web_url("https://bad url.com"));

        assert_eq!(sanitize_filename("../../etc/passwd"), "passwd");
        assert_eq!(sanitize_filename("photo.jpg"), "photo.jpg");
        assert!(sanitize_filename("...").starts_with("phone-upload-"));
    }

    #[test]
    fn test_wpctl_parser() {
        assert_eq!(parse_wpctl_volume("Volume: 0.64"), (64, false));
        assert_eq!(parse_wpctl_volume("Volume: 0.30 [MUTED]"), (30, true));
    }

    #[test]
    fn test_multipart_share_parser() {
        let ct = "multipart/form-data; boundary=----TestBound";
        let body = b"------TestBound\r\n\
Content-Disposition: form-data; name=\"url\"\r\n\r\n\
https://archlinux.org\r\n\
------TestBound\r\n\
Content-Disposition: form-data; name=\"files\"; filename=\"hello.txt\"\r\n\
Content-Type: text/plain\r\n\r\n\
Hello Metro\r\n\
------TestBound--\r\n";
        let parsed = parse_multipart_share(ct, body);
        assert_eq!(parsed.url, "https://archlinux.org");
        assert_eq!(parsed.files.len(), 1);
        assert_eq!(parsed.files[0].0, "hello.txt");
        assert_eq!(parsed.files[0].1, b"Hello Metro");
    }

    #[test]
    fn test_manifest_json_valid() {
        let raw = build_manifest_json();
        let parsed = json::parse(&raw).expect("manifest must be valid JSON");
        assert_eq!(
            parsed.get("display").and_then(|v| v.as_str()),
            Some("standalone")
        );
        assert_eq!(
            parsed
                .get("share_target")
                .and_then(|s| s.get("action"))
                .and_then(|v| v.as_str()),
            Some("/share-target")
        );
    }

    #[test]
    fn test_export_web_preserves_existing() {
        let dir = std::env::temp_dir().join(format!("metro-web-test-{}", sys::unix_millis()));
        let w1 = export_web_to_dir(&dir, false).expect("initial export should succeed");
        assert_eq!(w1.len(), 3);
        let custom = dir.join("companion.html");
        fs::write(&custom, "<!-- custom user edit -->").unwrap();
        let w2 = export_web_to_dir(&dir, false).expect("second export should preserve existing");
        assert!(w2.is_empty());
        assert_eq!(
            fs::read_to_string(&custom).unwrap(),
            "<!-- custom user edit -->"
        );
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_cookie_auth_parsing() {
        let cfg = AuthConfig::from_pair("user".into(), "pass123".into());
        let hdr = format!("foo=1; metro_session={}; bar=2", cfg.session_token);
        assert!(check_cookie_auth(&hdr, &cfg.session_token));
        assert!(!check_cookie_auth("metro_session=wrong", &cfg.session_token));
        assert!(!check_cookie_auth("", &cfg.session_token));
    }

    #[test]
    fn test_login_rate_limiter() {
        let mut lim = LoginLimiter::new();
        for _ in 0..(MAX_LOGIN_FAILS - 1) {
            assert!(lim.record_failure().is_none());
            assert!(lim.check_locked().is_none());
        }
        assert!(lim.record_failure().is_some());
        assert!(lim.check_locked().is_some());
        lim.record_success();
        assert!(lim.check_locked().is_none());
    }

    #[test]
    fn test_uinput_struct_sizes() {
        assert_eq!(std::mem::size_of::<UinputSetup>(), 92);
        assert_eq!(std::mem::size_of::<InputEvent>(), 24);
    }

    #[test]
    fn test_doc_ocr_image_magic_validation() {
        let mut fake_jpg = vec![0xFF, 0xD8, 0xFF, 0xE0];
        fake_jpg.resize(64, 0);
        assert!(is_supported_ocr_image(&fake_jpg));

        let mut fake_png = b"\x89PNG\r\n\x1a\n".to_vec();
        fake_png.resize(64, 0);
        assert!(is_supported_ocr_image(&fake_png));

        assert!(!is_supported_ocr_image(b"not an image at all, just text bytes!!"));
        assert!(!is_supported_ocr_image(&[0xFF, 0xD8, 0xFF]));
    }
}
