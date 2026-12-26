use crate::json::{self, Json};
use crate::sys;
use std::collections::HashMap;
use std::fs;
use std::os::unix::fs::MetadataExt;
use std::path::Path;

fn friendly_app_name(name: &str) -> Option<&'static str> {
    match name {
        "zen" | "zen-bin" => Some("Zen Browser"),
        "firefox" => Some("Firefox"),
        "chromium" => Some("Chromium"),
        "chrome" => Some("Chrome"),
        "brave" => Some("Brave"),
        "discord" | "vesktop" | "webcord" => Some("Discord"),
        "obs" => Some("OBS Studio"),
        "telegram-desktop" | "Telegram" | "telegram" => Some("Telegram"),
        "zoom" => Some("Zoom"),
        "mpv" => Some("mpv"),
        "vlc" => Some("VLC"),
        "ffmpeg" => Some("FFmpeg"),
        "pw-record" => Some("PipeWire Recorder"),
        "wf-recorder" | "gpu-screen-recorder" => Some("Screen Recorder"),
        _ => None,
    }
}

fn prettify_app(raw: &str) -> String {
    let s = raw.trim().trim_matches('"');
    if s.is_empty() {
        return String::new();
    }
    let base = Path::new(s)
        .file_name()
        .and_then(|x| x.to_str())
        .unwrap_or(s);
    if let Some(f) = friendly_app_name(base) {
        return f.to_string();
    }
    let low = base.to_lowercase();
    if let Some(f) = friendly_app_name(&low) {
        return f.to_string();
    }
    if low.starts_with("webrtc") {
        return "Browser (WebRTC)".to_string();
    }
    s.to_string()
}

fn extract_quoted_prop(block: &str, key: &str) -> Option<String> {
    for line in block.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix(key) {
            let rest = rest.trim_start();
            if let Some(after_eq) = rest.strip_prefix('=') {
                let after_eq = after_eq.trim_start();
                if let Some(inner) = after_eq.strip_prefix('"') {
                    if let Some(end) = inner.find('"') {
                        return Some(inner[..end].to_string());
                    }
                }
            }
        }
    }
    None
}

fn detect_mic_state() -> (bool, bool, Vec<String>) {
    // Run mute check and source-outputs check concurrently; skip `list sources short` when idle
    let h_mute = std::thread::spawn(|| {
        sys::run_cmd("pactl", &["get-source-mute", "@DEFAULT_SOURCE@"], None, 2000)
    });
    let res_o = sys::run_cmd("pactl", &["list", "source-outputs"], None, 2000);
    let res_m = h_mute.join().unwrap_or(sys::CmdOutput {
        code: 1,
        stdout: String::new(),
        stderr: String::new(),
    });
    let mic_muted = res_m.code == 0 && res_m.stdout.to_lowercase().contains("yes");

    if res_o.code != 0 || !res_o.stdout.to_lowercase().contains("source output #") {
        return (false, mic_muted, Vec::new());
    }

    let mut source_names: HashMap<String, String> = HashMap::new();
    let res_s = sys::run_cmd("pactl", &["list", "sources", "short"], None, 2000);
    if res_s.code == 0 {
        for ln in res_s.stdout.lines() {
            let mut parts = ln.split_whitespace();
            if let (Some(id), Some(name)) = (parts.next(), parts.next()) {
                source_names.insert(id.to_string(), name.to_string());
            }
        }
    }

    // Split into blocks starting with "Source Output #<num>"
    let mut blocks: Vec<String> = Vec::new();
    let mut current = String::new();
    let mut in_block = false;
    for ln in res_o.stdout.lines() {
        if ln.starts_with("Source Output #") {
            if in_block {
                blocks.push(std::mem::take(&mut current));
            }
            in_block = true;
        } else if in_block {
            current.push_str(ln);
            current.push('\n');
        }
    }
    if in_block && !current.is_empty() {
        blocks.push(current);
    }

    let mut apps: Vec<String> = Vec::new();
    for blk in &blocks {
        let mut is_monitor = false;
        let mut is_corked = false;

        for ln in blk.lines() {
            let t = ln.trim();
            if let Some(rest) = t.strip_prefix("Source:") {
                let src_id = rest.trim().split_whitespace().next().unwrap_or("");
                if let Some(sname) = source_names.get(src_id) {
                    if sname.ends_with(".monitor") || sname.contains(".monitor") {
                        is_monitor = true;
                        break;
                    }
                }
            } else if let Some(rest) = t.strip_prefix("Corked:") {
                if rest.trim().eq_ignore_ascii_case("yes") {
                    is_corked = true;
                    break;
                }
            }
        }
        if is_monitor || is_corked {
            continue;
        }
        if blk.contains("application.id = \"org.PulseAudio.pavucontrol\"")
            || blk.contains("media.name = \"Peak detect\"")
        {
            continue;
        }

        let mut app_name = String::new();
        for key in [
            "application.name",
            "application.process.binary",
            "node.name",
            "media.name",
        ] {
            if let Some(val) = extract_quoted_prop(blk, key) {
                if !val.trim().is_empty() {
                    let cand = prettify_app(&val);
                    let low = cand.to_lowercase();
                    if !cand.is_empty()
                        && low != "speech-dispatcher"
                        && low != "speech-dispatcher-dummy"
                    {
                        app_name = cand;
                        break;
                    }
                }
            }
        }
        if app_name.is_empty() {
            app_name = "App".to_string();
        }
        if !apps.contains(&app_name) {
            apps.push(app_name);
        }
    }

    (!apps.is_empty(), mic_muted, apps)
}

fn resolve_pipewire_video_clients() -> Vec<String> {
    let res = sys::run_cmd("pw-dump", &[], None, 3000);
    if res.code != 0 || res.stdout.is_empty() {
        return Vec::new();
    }
    let parsed = match json::parse(&res.stdout) {
        Ok(v) => v,
        Err(_) => return Vec::new(),
    };
    let arr = match parsed.as_array() {
        Some(a) => a,
        None => return Vec::new(),
    };

    let mut clients: Vec<String> = Vec::new();
    for obj in arr {
        let props = match obj.get("info").and_then(|i| i.get("props")) {
            Some(p) => p,
            None => continue,
        };
        if props.get("media.class").and_then(|v| v.as_str()) == Some("Stream/Input/Video") {
            let name = props
                .get("application.name")
                .and_then(|v| v.as_str())
                .or_else(|| props.get("application.process.binary").and_then(|v| v.as_str()))
                .or_else(|| props.get("node.name").and_then(|v| v.as_str()))
                .unwrap_or("Camera App");
            let pretty = prettify_app(name);
            if !pretty.is_empty() && !clients.contains(&pretty) {
                clients.push(pretty);
            }
        }
    }
    clients
}

fn detect_camera_apps() -> Vec<String> {
    let has_video = fs::read_dir("/dev")
        .ok()
        .map(|rd| {
            rd.flatten().any(|e| {
                e.file_name()
                    .to_str()
                    .map(|n| n.starts_with("video"))
                    .unwrap_or(false)
            })
        })
        .unwrap_or(false);
    if !has_video {
        return Vec::new();
    }

    let my_uid = sys::current_uid();
    let mut apps: Vec<String> = Vec::new();
    let mut saw_pipewire = false;

    let proc_entries = match fs::read_dir("/proc") {
        Ok(rd) => rd,
        Err(_) => return Vec::new(),
    };

    for entry in proc_entries.flatten() {
        let fname = entry.file_name();
        let pid_str = match fname.to_str() {
            Some(s) if !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit()) => s,
            _ => continue,
        };

        let pdir = entry.path();
        let meta = match fs::metadata(&pdir) {
            Ok(m) => m,
            Err(_) => continue,
        };
        if meta.uid() != my_uid {
            continue;
        }

        let fddir = pdir.join("fd");
        let fd_entries = match fs::read_dir(&fddir) {
            Ok(rd) => rd,
            Err(_) => continue,
        };

        let mut opens_video = false;
        for fd_e in fd_entries.flatten() {
            if let Ok(target) = fs::read_link(fd_e.path()) {
                if target.to_string_lossy().starts_with("/dev/video") {
                    opens_video = true;
                    break;
                }
            }
        }
        if !opens_video {
            continue;
        }

        let comm = fs::read_to_string(pdir.join("comm"))
            .unwrap_or_else(|_| pid_str.to_string())
            .trim()
            .to_string();

        if let Ok(raw_cmd) = fs::read(pdir.join("cmdline")) {
            let cmdline = String::from_utf8_lossy(&raw_cmd);
            if cmdline.contains("cam-stream")
                || cmdline.contains("remote-control")
                || cmdline.contains("mjpeg")
            {
                continue;
            }
        }

        if comm == "pipewire" || comm == "wireplumber" {
            saw_pipewire = true;
        } else {
            let pretty = prettify_app(&comm);
            let label = if pretty.is_empty() { comm } else { pretty };
            if !apps.contains(&label) {
                apps.push(label);
            }
        }
    }

    if saw_pipewire && apps.is_empty() {
        for c in resolve_pipewire_video_clients() {
            if !apps.contains(&c) {
                apps.push(c);
            }
        }
    }

    apps
}

fn has_removable_sysfs_block() -> bool {
    let entries = match fs::read_dir("/sys/block") {
        Ok(rd) => rd,
        Err(_) => return false,
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let b = match name.to_str() {
            Some(s) => s,
            None => continue,
        };
        if b.starts_with("loop")
            || b.starts_with("zram")
            || b.starts_with("ram")
            || b.starts_with("dm-")
            || b.starts_with("nvme")
        {
            continue;
        }
        let bpath = entry.path();
        let rem = fs::read_to_string(bpath.join("removable"))
            .map(|s| s.trim() == "1")
            .unwrap_or(false);
        let real = fs::canonicalize(&bpath)
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_default();
        if rem || real.contains("/usb") || b.starts_with("mmcblk") {
            return true;
        }
    }
    false
}

#[derive(Clone)]
struct UsbDrive {
    dev: String,
    disk: String,
    label: String,
    size: String,
    fstype: String,
    mountpoint: String,
    mounted: bool,
}

impl UsbDrive {
    fn to_json(&self) -> Json {
        Json::obj(vec![
            ("dev", Json::Str(self.dev.clone())),
            ("disk", Json::Str(self.disk.clone())),
            ("label", Json::Str(self.label.clone())),
            ("size", Json::Str(self.size.clone())),
            ("fstype", Json::Str(self.fstype.clone())),
            ("mountpoint", Json::Str(self.mountpoint.clone())),
            ("mounted", Json::Bool(self.mounted)),
        ])
    }
}

fn walk_lsblk(
    node: &Json,
    parent_disk_path: &str,
    parent_is_usb: bool,
    parent_size: &str,
    drives: &mut Vec<UsbDrive>,
) {
    let ntype = node.get("type").and_then(|v| v.as_str()).unwrap_or("");
    let path = node.get("path").and_then(|v| v.as_str()).unwrap_or("");
    let name = node.get("name").and_then(|v| v.as_str()).unwrap_or("");
    if name.starts_with("loop") || name.starts_with("zram") || name.starts_with("nvme") {
        return;
    }

    let rm = match node.get("rm") {
        Some(Json::Bool(b)) => *b,
        Some(Json::Int(n)) => *n != 0,
        Some(Json::Str(s)) => s == "1" || s.eq_ignore_ascii_case("true"),
        _ => false,
    };
    let tran = node
        .get("tran")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_lowercase();
    let is_usb = parent_is_usb || rm || tran == "usb" || tran == "mmc";
    let disk_path = if !parent_disk_path.is_empty() {
        parent_disk_path
    } else if ntype == "disk" {
        path
    } else {
        ""
    };
    let size = node
        .get("size")
        .and_then(|v| v.as_str())
        .filter(|s| !s.trim().is_empty())
        .unwrap_or(parent_size)
        .trim();

    if let Some(children) = node.get("children").and_then(|v| v.as_array()) {
        if !children.is_empty() {
            for ch in children {
                walk_lsblk(ch, disk_path, is_usb, size, drives);
            }
            return;
        }
    }

    if !is_usb || (ntype != "part" && ntype != "disk") {
        return;
    }
    let fstype = node
        .get("fstype")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_lowercase();
    if fstype.is_empty() || fstype == "swap" || fstype == "linux_raid_member" {
        return;
    }

    let mut mps: Vec<&str> = Vec::new();
    if let Some(arr) = node.get("mountpoints").and_then(|v| v.as_array()) {
        for m in arr {
            if let Some(ms) = m.as_str() {
                if !ms.is_empty() {
                    mps.push(ms);
                }
            }
        }
    }
    if mps
        .iter()
        .any(|m| matches!(*m, "/" | "/boot" | "/boot/efi" | "/home"))
    {
        return;
    }

    let mp = mps.first().copied().unwrap_or("");
    let raw_label = node
        .get("label")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    let label = if !raw_label.is_empty() {
        raw_label.to_string()
    } else if !mp.is_empty() {
        Path::new(mp)
            .file_name()
            .and_then(|x| x.to_str())
            .unwrap_or(mp)
            .to_string()
    } else {
        format!("USB ({})", name)
    };

    drives.push(UsbDrive {
        dev: path.to_string(),
        disk: if disk_path.is_empty() {
            path.to_string()
        } else {
            disk_path.to_string()
        },
        label,
        size: size.to_string(),
        fstype,
        mountpoint: mp.to_string(),
        mounted: !mp.is_empty(),
    });
}

fn detect_usb_drives() -> Vec<UsbDrive> {
    if !has_removable_sysfs_block() {
        return Vec::new();
    }
    let res = sys::run_cmd(
        "lsblk",
        &[
            "-J",
            "-o",
            "NAME,PATH,PKNAME,RM,TRAN,TYPE,FSTYPE,LABEL,SIZE,MOUNTPOINTS",
        ],
        None,
        4000,
    );
    if res.code != 0 || res.stdout.is_empty() {
        return Vec::new();
    }
    let parsed = match json::parse(&res.stdout) {
        Ok(v) => v,
        Err(_) => return Vec::new(),
    };
    let mut drives = Vec::new();
    if let Some(arr) = parsed.get("blockdevices").and_then(|v| v.as_array()) {
        for top in arr {
            walk_lsblk(top, "", false, "", &mut drives);
        }
    }
    drives
}

fn cmd_status() {
    let (mic_active, mic_muted, mic_apps) = detect_mic_state();
    let cam_apps = detect_camera_apps();
    let usb_drives = detect_usb_drives();

    json::emit(&Json::obj(vec![
        ("micActive", Json::Bool(mic_active)),
        ("micMuted", Json::Bool(mic_muted)),
        (
            "micApps",
            Json::Array(mic_apps.into_iter().map(Json::Str).collect()),
        ),
        ("camActive", Json::Bool(!cam_apps.is_empty())),
        (
            "camApps",
            Json::Array(cam_apps.into_iter().map(Json::Str).collect()),
        ),
        (
            "usbDrives",
            Json::Array(usb_drives.iter().map(|d| d.to_json()).collect()),
        ),
    ]));
}

fn cmd_toggle_mic() {
    let _ = sys::run_cmd(
        "wpctl",
        &["set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"],
        None,
        3000,
    );
    let res = sys::run_cmd("pactl", &["get-source-mute", "@DEFAULT_SOURCE@"], None, 2000);
    let muted = res.stdout.to_lowercase().contains("yes");
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("micMuted", Json::Bool(muted)),
    ]));
}

fn cmd_usb_open(target_dev: &str) {
    let drives = detect_usb_drives();
    let matched = match drives
        .iter()
        .find(|d| d.dev == target_dev || d.disk == target_dev)
    {
        Some(d) => d.clone(),
        None => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str("USB drive not found".into())),
            ]));
            return;
        }
    };

    let mut mp = matched.mountpoint.clone();
    if mp.is_empty() {
        let res = sys::run_cmd(
            "udisksctl",
            &["mount", "-b", &matched.dev, "--no-user-interaction"],
            None,
            12000,
        );
        if res.code != 0 {
            let msg = if !res.stderr.trim().is_empty() {
                res.stderr.trim().to_string()
            } else if !res.stdout.trim().is_empty() {
                res.stdout.trim().to_string()
            } else {
                "Failed to mount USB drive".to_string()
            };
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str(msg)),
            ]));
            return;
        }
        for d2 in detect_usb_drives() {
            if d2.dev == matched.dev && !d2.mountpoint.is_empty() {
                mp = d2.mountpoint;
                break;
            }
        }
    }

    if mp.is_empty() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            (
                "message",
                Json::Str("Mounted, but mount path could not be resolved".into()),
            ),
        ]));
        return;
    }

    sys::spawn_detached("dolphin", &[&mp]);
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("message", Json::Str(format!("Opened {}", matched.label))),
        ("mountpoint", Json::Str(mp)),
    ]));
}

fn cmd_usb_eject(target_dev: &str) {
    let drives = detect_usb_drives();
    let (disk_path, label) = match drives
        .iter()
        .find(|d| d.dev == target_dev || d.disk == target_dev)
    {
        Some(d) => (d.disk.clone(), d.label.clone()),
        None => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str("USB drive already removed".into())),
            ]));
            return;
        }
    };

    sys::sync_filesystems();

    for part in drives.iter().filter(|d| d.disk == disk_path && d.mounted) {
        let res = sys::run_cmd(
            "udisksctl",
            &["unmount", "-b", &part.dev, "--no-user-interaction"],
            None,
            15000,
        );
        if res.code != 0 {
            let low = format!("{} {}", res.stdout, res.stderr).to_lowercase();
            let msg = if low.contains("busy") {
                format!("{} is busy — close open files first", label)
            } else {
                format!("Could not unmount {}", label)
            };
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str(msg)),
            ]));
            return;
        }
    }

    let _ = sys::run_cmd(
        "udisksctl",
        &["power-off", "-b", &disk_path, "--no-user-interaction"],
        None,
        10000,
    );
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("message", Json::Str(format!("Safe to remove {}", label))),
    ]));
}

pub fn run(args: &[String]) {
    let action = args.first().map(|s| s.as_str()).unwrap_or("status");
    match action {
        "status" => cmd_status(),
        "toggle-mic" => cmd_toggle_mic(),
        "usb-open" if args.len() >= 2 => cmd_usb_open(&args[1]),
        "usb-eject" if args.len() >= 2 => cmd_usb_eject(&args[1]),
        _ => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str("Unknown command".into())),
            ]));
            std::process::exit(1);
        }
    }
}
