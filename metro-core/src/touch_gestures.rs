use crate::json::{self, Json};
use crate::sys;
use std::collections::BTreeMap;
use std::env;
use std::fs::{self, OpenOptions};
use std::io::{Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::io::AsRawFd;
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::sync::atomic::Ordering;
use std::thread;
use std::time::{Duration, Instant};

const O_NONBLOCK: i32 = 0o4000;

const EV_SYN: u16 = 0x00;
const SYN_REPORT: u16 = 0x00;
const EV_ABS: u16 = 0x03;

const ABS_MT_SLOT: u16 = 0x2F;
const ABS_MT_POSITION_X: u16 = 0x35;
const ABS_MT_POSITION_Y: u16 = 0x36;
const ABS_MT_TRACKING_ID: u16 = 0x39;

const LOCK_STATE_FILE: &str = "/tmp/metro-locked-devices.json";

#[derive(Clone, Copy)]
struct SlotState {
    x: Option<f64>,
    y: Option<f64>,
}

fn is_remote_input_locked() -> bool {
    let raw = match fs::read_to_string(LOCK_STATE_FILE) {
        Ok(s) => s,
        Err(_) => return false,
    };
    let parsed = match json::parse(&raw) {
        Ok(v) => v,
        Err(_) => return false,
    };
    if let Some(pid) = parsed.get("pid").and_then(|v| v.as_i64()) {
        if pid > 0 {
            return Path::new(&format!("/proc/{}", pid)).exists();
        }
    }
    false
}

fn is_taskbar_on_left() -> bool {
    let path = sys::home_dir().join(".config/quickshell/metro/state.json");
    let raw = match fs::read_to_string(&path) {
        Ok(s) => s,
        Err(_) => return false,
    };
    let parsed = match json::parse(&raw) {
        Ok(v) => v,
        Err(_) => return false,
    };
    parsed
        .get("taskbarPosition")
        .and_then(|v| v.as_str())
        .map(|s| s == "left")
        .unwrap_or(false)
}

fn classify_edge_swipe(
    sx: f64,
    sy: f64,
    dx: f64,
    dy: f64,
    on_left: bool,
    live_move: bool,
) -> Option<&'static str> {
    if on_left {
        if sx > 0.038 {
            return None;
        }
        if live_move {
            if dx >= 0.19 && dx.abs() > dy.abs() * 1.45 {
                return Some("edge_actioncenter");
            }
            return None;
        }
        if dx >= 0.045 && dx.abs() > dy.abs() * 1.35 {
            if dx >= 0.17 || (sy >= 0.72 && dx >= 0.075) {
                return Some("edge_actioncenter");
            }
            return Some("edge_taskbar");
        }
        None
    } else {
        if sx < 0.962 {
            return None;
        }
        if live_move {
            if dx <= -0.19 && dx.abs() > dy.abs() * 1.45 {
                return Some("edge_actioncenter");
            }
            return None;
        }
        if dx <= -0.045 && dx.abs() > dy.abs() * 1.35 {
            if dx <= -0.17 || (sy >= 0.72 && dx <= -0.075) {
                return Some("edge_actioncenter");
            }
            return Some("edge_taskbar");
        }
        None
    }
}

fn find_touchscreen_device() -> Option<String> {
    let content = fs::read_to_string("/proc/bus/input/devices").ok()?;
    let mut fallback: Option<String> = None;

    for blk in content.split("\n\n") {
        let mut name = String::new();
        let mut handlers = String::new();
        let mut prop_val: u64 = 0;

        for ln in blk.lines() {
            if let Some(rest) = ln.strip_prefix("N: Name=") {
                name = rest.trim().trim_matches('"').to_string();
            } else if let Some(rest) = ln.strip_prefix("H: Handlers=") {
                handlers = rest.trim().to_string();
            } else if let Some(rest) = ln.strip_prefix("B: PROP=") {
                prop_val = u64::from_str_radix(rest.trim(), 16).unwrap_or(0);
            }
        }

        let ev_tok = match handlers.split_whitespace().find(|t| t.starts_with("event")) {
            Some(t) => t,
            None => continue,
        };
        let dev_path = format!("/dev/input/{}", ev_tok);
        let low = name.to_lowercase();

        if low.contains("elan touchscreen") && !low.contains("unknown") {
            return Some(dev_path);
        }
        if (prop_val & 0x02) != 0 && low.contains("touch") && fallback.is_none() {
            fallback = Some(dev_path);
        }
    }
    fallback
}

fn read_abs_range(fd: i32, code: u32, default_max: f64) -> (f64, f64) {
    if let Some(info) = sys::ioctl_eviocgabs(fd, code) {
        if info.maximum > info.minimum {
            return (info.minimum as f64, info.maximum as f64);
        }
    }
    (0.0, default_max)
}

fn sleep_interruptible(total_ms: u64) {
    let mut elapsed = 0;
    while elapsed < total_ms && !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
        let step = (total_ms - elapsed).min(100);
        thread::sleep(Duration::from_millis(step));
        elapsed += step;
    }
}

#[derive(Clone, Debug)]
struct PipWindow {
    address: String,
    x: f64,
    y: f64,
    w: f64,
    h: f64,
    mon_x: f64,
    mon_y: f64,
    mon_w: f64,
    mon_h: f64,
}

struct PipDragState {
    pip: PipWindow,
    start_px: f64,
    start_py: f64,
    last_px: f64,
    last_py: f64,
    active: bool,
    last_sent: Instant,
}

struct PipPinchState {
    pip: PipWindow,
    start_dist: f64,
    start_mid_x: f64,
    start_mid_y: f64,
    last_dist: f64,
    last_mid_x: f64,
    last_mid_y: f64,
    last_sent: Instant,
}

fn hypr_socket_path() -> Option<String> {
    let sig = env::var("HYPRLAND_INSTANCE_SIGNATURE").ok()?;
    let xdg = env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/run/user/1000".into());
    if sig.is_empty() {
        return None;
    }
    Some(format!("{}/hypr/{}/.socket.sock", xdg, sig))
}

fn hypr_ipc(cmd: &str) -> Option<String> {
    let sock = hypr_socket_path()?;
    let mut stream = UnixStream::connect(&sock).ok()?;
    let _ = stream.set_read_timeout(Some(Duration::from_millis(120)));
    let _ = stream.set_write_timeout(Some(Duration::from_millis(120)));
    stream.write_all(cmd.as_bytes()).ok()?;
    let mut out = String::new();
    let _ = stream.read_to_string(&mut out);
    Some(out)
}

fn is_safe_hypr_addr(addr: &str) -> bool {
    addr.starts_with("0x")
        && addr.len() >= 3
        && addr.len() <= 20
        && addr[2..].bytes().all(|b| b.is_ascii_hexdigit())
}

fn find_pip_window() -> Option<PipWindow> {
    let mons_raw = hypr_ipc("j/monitors")?;
    let mons = json::parse(&mons_raw).ok()?;
    let mut mon_x = 0.0f64;
    let mut mon_y = 0.0f64;
    let mut mon_w = 1920.0f64;
    let mut mon_h = 1080.0f64;
    if let Some(arr) = mons.as_array() {
        // Prefer internal laptop display (eDP-*) since touchscreen maps to it; fallback to focused
        let mut chosen = arr.iter().find(|m| {
            m.get("name")
                .and_then(|v| v.as_str())
                .map(|n| n.starts_with("eDP"))
                .unwrap_or(false)
        });
        if chosen.is_none() {
            chosen = arr
                .iter()
                .find(|m| m.get("focused").and_then(|v| v.as_bool()).unwrap_or(false))
                .or_else(|| arr.first());
        }
        if let Some(m) = chosen {
            let scale = m
                .get("scale")
                .and_then(|v| v.as_f64())
                .filter(|&s| s > 0.1)
                .unwrap_or(1.0);
            mon_x = m.get("x").and_then(|v| v.as_f64()).unwrap_or(0.0);
            mon_y = m.get("y").and_then(|v| v.as_f64()).unwrap_or(0.0);
            mon_w = m.get("width").and_then(|v| v.as_f64()).unwrap_or(1920.0) / scale;
            mon_h = m.get("height").and_then(|v| v.as_f64()).unwrap_or(1080.0) / scale;
        }
    }

    let clients_raw = hypr_ipc("j/clients")?;
    let clients = json::parse(&clients_raw).ok()?;
    let arr = clients.as_array()?;
    for c in arr {
        let mapped = c.get("mapped").and_then(|v| v.as_bool()).unwrap_or(false);
        let hidden = c.get("hidden").and_then(|v| v.as_bool()).unwrap_or(false);
        let floating = c.get("floating").and_then(|v| v.as_bool()).unwrap_or(false);
        if !mapped || hidden || !floating {
            continue;
        }
        let pinned = c.get("pinned").and_then(|v| v.as_bool()).unwrap_or(false);
        let title = c
            .get("title")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_lowercase();
        let is_pip = pinned
            || title.contains("picture-in-picture")
            || title.contains("gambar dalam gambar");
        if !is_pip {
            continue;
        }
        let addr = c.get("address").and_then(|v| v.as_str()).unwrap_or("");
        if !is_safe_hypr_addr(addr) {
            continue;
        }
        let at = c.get("at").and_then(|v| v.as_array());
        let sz = c.get("size").and_then(|v| v.as_array());
        if let (Some(at_arr), Some(sz_arr)) = (at, sz) {
            if at_arr.len() >= 2 && sz_arr.len() >= 2 {
                let x = at_arr[0].as_f64().unwrap_or(0.0);
                let y = at_arr[1].as_f64().unwrap_or(0.0);
                let w = sz_arr[0].as_f64().unwrap_or(0.0);
                let h = sz_arr[1].as_f64().unwrap_or(0.0);
                if w >= 80.0 && h >= 60.0 {
                    return Some(PipWindow {
                        address: addr.to_string(),
                        x,
                        y,
                        w,
                        h,
                        mon_x,
                        mon_y,
                        mon_w,
                        mon_h,
                    });
                }
            }
        }
    }
    None
}

fn point_in_rect(px: f64, py: f64, x: f64, y: f64, w: f64, h: f64, pad: f64) -> bool {
    px >= x - pad && px <= x + w + pad && py >= y - pad && py <= y + h + pad
}

fn compute_pip_drag(pip: &PipWindow, dx: f64, dy: f64) -> (i32, i32) {
    let min_x = pip.mon_x + 4.0;
    let max_x = (pip.mon_x + pip.mon_w - pip.w - 4.0).max(min_x);
    let min_y = pip.mon_y + 4.0;
    let max_y = (pip.mon_y + pip.mon_h - pip.h - 4.0).max(min_y);
    let nx = (pip.x + dx).clamp(min_x, max_x).round() as i32;
    let ny = (pip.y + dy).clamp(min_y, max_y).round() as i32;
    (nx, ny)
}

fn compute_pip_pinch(
    pip: &PipWindow,
    start_dist: f64,
    cur_dist: f64,
    dx_mid: f64,
    dy_mid: f64,
) -> (i32, i32, i32, i32) {
    let aspect = (pip.w / pip.h.max(1.0)).clamp(0.4, 3.0);
    let scale = (cur_dist / start_dist.max(24.0)).clamp(0.35, 3.0);
    let max_w = (pip.mon_w * 0.78).max(260.0);
    let max_h = (pip.mon_h * 0.78).max(150.0);
    let mut nw = (pip.w * scale).clamp(240.0, max_w);
    let mut nh = nw / aspect;
    if nh > max_h {
        nh = max_h;
        nw = (nh * aspect).clamp(240.0, max_w);
    } else if nh < 135.0 {
        nh = 135.0;
        nw = (nh * aspect).clamp(240.0, max_w);
    }
    let cx = pip.x + pip.w * 0.5 + dx_mid;
    let cy = pip.y + pip.h * 0.5 + dy_mid;
    let min_x = pip.mon_x + 4.0;
    let max_x = (pip.mon_x + pip.mon_w - nw - 4.0).max(min_x);
    let min_y = pip.mon_y + 4.0;
    let max_y = (pip.mon_y + pip.mon_h - nh - 4.0).max(min_y);
    let nx = (cx - nw * 0.5).clamp(min_x, max_x).round() as i32;
    let ny = (cy - nh * 0.5).clamp(min_y, max_y).round() as i32;
    (nx, ny, nw.round() as i32, nh.round() as i32)
}

fn apply_pip_move(addr: &str, x: i32, y: i32) {
    let cmd = format!(
        "eval hl.dispatch(hl.dsp.window.move({{ x = {}, y = {}, relative = false, window = \"address:{}\" }}))",
        x, y, addr
    );
    let _ = hypr_ipc(&cmd);
}

fn apply_pip_resize_move(addr: &str, x: i32, y: i32, w: i32, h: i32) {
    let cmd = format!(
        "eval hl.dispatch(hl.dsp.window.resize({{ x = {}, y = {}, relative = false, window = \"address:{}\" }})); hl.dispatch(hl.dsp.window.move({{ x = {}, y = {}, relative = false, window = \"address:{}\" }}))",
        w, h, addr, x, y, addr
    );
    let _ = hypr_ipc(&cmd);
}

pub fn run(args: &[String]) {
    let probe_only = args.iter().any(|a| a == "--probe");
    if !probe_only {
        sys::die_with_parent();
    }
    sys::install_stop_handlers();

    while !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
        let dev_path = match find_touchscreen_device() {
            Some(p) => p,
            None => {
                if probe_only {
                    json::emit(&Json::obj(vec![
                        ("ok", Json::Bool(false)),
                        ("error", Json::Str("no touchscreen found".into())),
                    ]));
                    return;
                }
                sleep_interruptible(3000);
                continue;
            }
        };

        let mut file = match OpenOptions::new()
            .read(true)
            .custom_flags(O_NONBLOCK)
            .open(&dev_path)
        {
            Ok(f) => f,
            Err(e) => {
                if probe_only {
                    json::emit(&Json::obj(vec![
                        ("ok", Json::Bool(false)),
                        ("device", Json::Str(dev_path)),
                        ("error", Json::Str(e.to_string())),
                    ]));
                    return;
                }
                sleep_interruptible(3000);
                continue;
            }
        };

        let fd = file.as_raw_fd();
        let (min_x, max_x) = read_abs_range(fd, ABS_MT_POSITION_X as u32, 32767.0);
        let (min_y, max_y) = read_abs_range(fd, ABS_MT_POSITION_Y as u32, 32767.0);
        let span_x = (max_x - min_x).max(1.0);
        let span_y = (max_y - min_y).max(1.0);

        if probe_only {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("device", Json::Str(dev_path)),
                ("minX", Json::Float(min_x)),
                ("maxX", Json::Float(max_x)),
                ("minY", Json::Float(min_y)),
                ("maxY", Json::Float(max_y)),
            ]));
            return;
        }

        let mut cur_slot: i32 = 0;
        let mut active: BTreeMap<i32, SlotState> = BTreeMap::new();
        let mut max_fingers: usize = 0;
        let mut gesture_fired = false;
        let mut last_fire_ts: Option<Instant> = None;

        // (sx, sy, lx, ly, t0, on_left)
        let mut one_start: Option<(f64, f64, f64, f64, Instant, bool)> = None;
        // ([(slot, x, y); 2], t0)
        type TwoFingerStart = ([(i32, f64, f64); 2], Instant);
        let mut two_start: Option<TwoFingerStart> = None;
        let mut pip_drag: Option<PipDragState> = None;
        let mut pip_pinch: Option<PipPinchState> = None;
        let mut pip_checked_for_touch = false;

        let mut buf: Vec<u8> = Vec::with_capacity(24 * 64);
        let mut tmp = [0u8; 24 * 64];

        while !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
            let pr = sys::poll_readable(fd, 1000);
            if pr <= 0 {
                continue;
            }
            match file.read(&mut tmp) {
                Ok(0) => break,
                Ok(n) => buf.extend_from_slice(&tmp[..n]),
                Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => continue,
                Err(_) => break,
            }

            let mut offset = 0;
            while offset + 24 <= buf.len() {
                let ev = &buf[offset..offset + 24];
                offset += 24;

                let ev_type = u16::from_ne_bytes([ev[16], ev[17]]);
                let code = u16::from_ne_bytes([ev[18], ev[19]]);
                let value = i32::from_ne_bytes([ev[20], ev[21], ev[22], ev[23]]);

                if ev_type == EV_ABS {
                    match code {
                        ABS_MT_SLOT => cur_slot = value,
                        ABS_MT_TRACKING_ID => {
                            if value == -1 {
                                active.remove(&cur_slot);
                            } else {
                                active.insert(cur_slot, SlotState { x: None, y: None });
                            }
                        }
                        ABS_MT_POSITION_X => {
                            if let Some(st) = active.get_mut(&cur_slot) {
                                st.x = Some(value as f64);
                            }
                        }
                        ABS_MT_POSITION_Y => {
                            if let Some(st) = active.get_mut(&cur_slot) {
                                st.y = Some(value as f64);
                            }
                        }
                        _ => {}
                    }
                } else if ev_type == EV_SYN && code == SYN_REPORT {
                    let fire = |name: &str,
                                gesture_fired: &mut bool,
                                last_fire_ts: &mut Option<Instant>| {
                        if is_remote_input_locked() {
                            *gesture_fired = true;
                            return;
                        }
                        let now = Instant::now();
                        if let Some(prev) = *last_fire_ts {
                            if now.duration_since(prev).as_secs_f64() < 0.28 {
                                return;
                            }
                        }
                        *gesture_fired = true;
                        *last_fire_ts = Some(now);
                        json::emit(&Json::obj(vec![("gesture", Json::Str(name.into()))]));
                    };

                    let n = active.len();
                    if n > max_fingers {
                        max_fingers = n;
                    }

                    if n == 0 {
                        if let Some(pd) = pip_drag.take() {
                            if pd.active {
                                let (nx, ny) = compute_pip_drag(
                                    &pd.pip,
                                    pd.last_px - pd.start_px,
                                    pd.last_py - pd.start_py,
                                );
                                apply_pip_move(&pd.pip.address, nx, ny);
                            }
                        }
                        if let Some(pp) = pip_pinch.take() {
                            let (nx, ny, nw, nh) = compute_pip_pinch(
                                &pp.pip,
                                pp.start_dist,
                                pp.last_dist,
                                pp.last_mid_x - pp.start_mid_x,
                                pp.last_mid_y - pp.start_mid_y,
                            );
                            apply_pip_resize_move(&pp.pip.address, nx, ny, nw, nh);
                        }
                        if !gesture_fired && max_fingers == 1 {
                            if let Some((sx, sy, lx, ly, t0, on_left)) = one_start {
                                let dx = lx - sx;
                                let dy = ly - sy;
                                let dt = Instant::now().duration_since(t0).as_secs_f64();
                                if dt <= 0.75 {
                                    if let Some(ev_name) = classify_edge_swipe(sx, sy, dx, dy, on_left, false) {
                                        fire(ev_name, &mut gesture_fired, &mut last_fire_ts);
                                    }
                                }
                            }
                        }
                        max_fingers = 0;
                        gesture_fired = false;
                        one_start = None;
                        two_start = None;
                        pip_checked_for_touch = false;
                        continue;
                    }

                    if gesture_fired && pip_drag.is_none() && pip_pinch.is_none() {
                        continue;
                    }

                    // 1-finger PiP drag or right-edge swipe
                    if max_fingers == 1 && n == 1 {
                        if let Some(pt) = active.values().next() {
                            if let (Some(px), Some(py)) = (pt.x, pt.y) {
                                let nx = (px - min_x) / span_x;
                                let ny = (py - min_y) / span_y;
                                if !pip_checked_for_touch {
                                    pip_checked_for_touch = true;
                                    if !is_remote_input_locked() {
                                        if let Some(pip) = find_pip_window() {
                                            let sx_px = pip.mon_x + nx * pip.mon_w;
                                            let sy_px = pip.mon_y + ny * pip.mon_h;
                                            if point_in_rect(sx_px, sy_px, pip.x, pip.y, pip.w, pip.h, 8.0) {
                                                pip_drag = Some(PipDragState {
                                                    pip,
                                                    start_px: sx_px,
                                                    start_py: sy_px,
                                                    last_px: sx_px,
                                                    last_py: sy_px,
                                                    active: false,
                                                    last_sent: Instant::now() - Duration::from_millis(50),
                                                });
                                            }
                                        }
                                    }
                                }

                                if let Some(ref mut pd) = pip_drag {
                                    let cur_px = pd.pip.mon_x + nx * pd.pip.mon_w;
                                    let cur_py = pd.pip.mon_y + ny * pd.pip.mon_h;
                                    pd.last_px = cur_px;
                                    pd.last_py = cur_py;
                                    let dx_px = cur_px - pd.start_px;
                                    let dy_px = cur_py - pd.start_py;
                                    if !pd.active && dx_px.hypot(dy_px) >= 16.0 {
                                        pd.active = true;
                                        gesture_fired = true;
                                    }
                                    if pd.active && pd.last_sent.elapsed() >= Duration::from_millis(14) {
                                        let (mx, my) = compute_pip_drag(&pd.pip, dx_px, dy_px);
                                        apply_pip_move(&pd.pip.address, mx, my);
                                        pd.last_sent = Instant::now();
                                    }
                                    continue;
                                }

                                match one_start {
                                    None => {
                                        let on_left = if nx <= 0.038 || nx >= 0.962 {
                                            is_taskbar_on_left()
                                        } else {
                                            false
                                        };
                                        one_start = Some((nx, ny, nx, ny, Instant::now(), on_left));
                                    }
                                    Some((sx, sy, _, _, t0, on_left)) => {
                                        one_start = Some((sx, sy, nx, ny, t0, on_left));
                                        let dx = nx - sx;
                                        let dy = ny - sy;
                                        if let Some(ev_name) = classify_edge_swipe(sx, sy, dx, dy, on_left, true) {
                                            fire(ev_name, &mut gesture_fired, &mut last_fire_ts);
                                        }
                                    }
                                }
                            }
                        }
                        continue;
                    }

                    // 2-finger PiP pinch-to-resize OR parallel workspace/Start swipe
                    if max_fingers == 2 && n == 2 {
                        one_start = None;
                        let mut iter = active.iter();
                        let (k0, v0) = iter.next().unwrap();
                        let (k1, v1) = iter.next().unwrap();
                        let (x0, y0, x1, y1) = match (v0.x, v0.y, v1.x, v1.y) {
                            (Some(a), Some(b), Some(c), Some(d)) => (
                                (a - min_x) / span_x,
                                (b - min_y) / span_y,
                                (c - min_x) / span_x,
                                (d - min_y) / span_y,
                            ),
                            _ => continue,
                        };

                        // Transition cleanly from 1-finger PiP touch or fresh 2-finger pinch on PiP
                        if pip_pinch.is_none() && (!gesture_fired || pip_drag.is_some()) {
                            pip_drag = None;
                            if !is_remote_input_locked() {
                                if let Some(pip) = find_pip_window() {
                                    let p0x = pip.mon_x + x0 * pip.mon_w;
                                    let p0y = pip.mon_y + y0 * pip.mon_h;
                                    let p1x = pip.mon_x + x1 * pip.mon_w;
                                    let p1y = pip.mon_y + y1 * pip.mon_h;
                                    let f0_near = point_in_rect(p0x, p0y, pip.x, pip.y, pip.w, pip.h, 64.0);
                                    let f1_near = point_in_rect(p1x, p1y, pip.x, pip.y, pip.w, pip.h, 64.0);
                                    let either_in = point_in_rect(p0x, p0y, pip.x, pip.y, pip.w, pip.h, 16.0)
                                        || point_in_rect(p1x, p1y, pip.x, pip.y, pip.w, pip.h, 16.0);
                                    if f0_near && f1_near && either_in {
                                        let dist = (p1x - p0x).hypot(p1y - p0y).max(24.0);
                                        let mx = (p0x + p1x) * 0.5;
                                        let my = (p0y + p1y) * 0.5;
                                        pip_pinch = Some(PipPinchState {
                                            pip,
                                            start_dist: dist,
                                            start_mid_x: mx,
                                            start_mid_y: my,
                                            last_dist: dist,
                                            last_mid_x: mx,
                                            last_mid_y: my,
                                            last_sent: Instant::now() - Duration::from_millis(50),
                                        });
                                        gesture_fired = true;
                                        two_start = None;
                                    }
                                }
                            }
                        }

                        if let Some(ref mut pp) = pip_pinch {
                            let p0x = pp.pip.mon_x + x0 * pp.pip.mon_w;
                            let p0y = pp.pip.mon_y + y0 * pp.pip.mon_h;
                            let p1x = pp.pip.mon_x + x1 * pp.pip.mon_w;
                            let p1y = pp.pip.mon_y + y1 * pp.pip.mon_h;
                            let cur_dist = (p1x - p0x).hypot(p1y - p0y).max(24.0);
                            let mx = (p0x + p1x) * 0.5;
                            let my = (p0y + p1y) * 0.5;
                            pp.last_dist = cur_dist;
                            pp.last_mid_x = mx;
                            pp.last_mid_y = my;
                            if pp.last_sent.elapsed() >= Duration::from_millis(16) {
                                let (nx, ny, nw, nh) = compute_pip_pinch(
                                    &pp.pip,
                                    pp.start_dist,
                                    cur_dist,
                                    mx - pp.start_mid_x,
                                    my - pp.start_mid_y,
                                );
                                apply_pip_resize_move(&pp.pip.address, nx, ny, nw, nh);
                                pp.last_sent = Instant::now();
                            }
                            continue;
                        }

                        if gesture_fired {
                            continue;
                        }

                        let cur_pts = [(*k0, x0, y0), (*k1, x1, y1)];

                        let (start_pts, t0) = match two_start {
                            None => {
                                two_start = Some((cur_pts, Instant::now()));
                                continue;
                            }
                            Some((sp, t)) => {
                                if sp[0].0 != cur_pts[0].0 || sp[1].0 != cur_pts[1].0 {
                                    two_start = Some((cur_pts, Instant::now()));
                                    continue;
                                }
                                (sp, t)
                            }
                        };

                        let dx0 = cur_pts[0].1 - start_pts[0].1;
                        let dy0 = cur_pts[0].2 - start_pts[0].2;
                        let dx1 = cur_pts[1].1 - start_pts[1].1;
                        let dy1 = cur_pts[1].2 - start_pts[1].2;
                        let adx = (dx0 + dx1) * 0.5;
                        let ady = (dy0 + dy1) * 0.5;
                        let move_dist = adx.hypot(ady);

                        if move_dist < 0.085 {
                            continue;
                        }

                        let d_start = (start_pts[1].1 - start_pts[0].1)
                            .hypot(start_pts[1].2 - start_pts[0].2);
                        let d_now = (cur_pts[1].1 - cur_pts[0].1)
                            .hypot(cur_pts[1].2 - cur_pts[0].2);
                        let pinch_delta = (d_now - d_start).abs();
                        if pinch_delta > (0.38 * move_dist).max(0.055) {
                            continue;
                        }
                        if (dx0 * dx1 + dy0 * dy1) <= 0.0 {
                            continue;
                        }

                        let dt = Instant::now().duration_since(t0).as_secs_f64();
                        if dt > 1.1 {
                            continue;
                        }

                        if ady.abs() >= adx.abs() * 1.25 {
                            if ady >= 0.095 {
                                fire("two_down", &mut gesture_fired, &mut last_fire_ts);
                            } else if ady <= -0.095 {
                                fire("two_up", &mut gesture_fired, &mut last_fire_ts);
                            }
                        } else if adx.abs() >= ady.abs() * 1.25 {
                            if adx <= -0.095 {
                                fire("two_left", &mut gesture_fired, &mut last_fire_ts);
                            } else if adx >= 0.095 {
                                fire("two_right", &mut gesture_fired, &mut last_fire_ts);
                            }
                        }
                    }
                }
            }

            if offset > 0 {
                buf.drain(..offset);
            }
        }

        if !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
            sleep_interruptible(1500);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_pip_drag_and_pinch_geometry() {
        let pip = PipWindow {
            address: "0x1234".into(),
            x: 100.0,
            y: 100.0,
            w: 480.0,
            h: 270.0,
            mon_x: 0.0,
            mon_y: 0.0,
            mon_w: 1920.0,
            mon_h: 1080.0,
        };
        assert!(point_in_rect(120.0, 120.0, pip.x, pip.y, pip.w, pip.h, 0.0));
        assert!(!point_in_rect(10.0, 10.0, pip.x, pip.y, pip.w, pip.h, 0.0));
        assert_eq!(compute_pip_drag(&pip, 50.0, -20.0), (150, 80));
        // Clamped to monitor bounds
        assert_eq!(compute_pip_drag(&pip, -500.0, 2000.0), (4, 806));
        // 1.5x pinch preserves 16:9 aspect ratio around center
        let (nx, ny, nw, nh) = compute_pip_pinch(&pip, 200.0, 300.0, 0.0, 0.0);
        assert_eq!((nw, nh), (720, 405));
        assert!(nx >= 4 && ny >= 4 && nx + nw <= 1916 && ny + nh <= 1076);
        assert!(is_safe_hypr_addr("0x55a31be8f300"));
        assert!(!is_safe_hypr_addr("0x12;os.execute()"));

        // Right-edge swipe when taskbar is on RIGHT
        assert_eq!(classify_edge_swipe(0.98, 0.5, -0.08, 0.0, false, false), Some("edge_taskbar"));
        assert_eq!(classify_edge_swipe(0.98, 0.5, -0.22, 0.0, false, true), Some("edge_actioncenter"));
        assert_eq!(classify_edge_swipe(0.02, 0.5, 0.22, 0.0, false, false), None);
        // Left-edge swipe when taskbar is on LEFT
        assert_eq!(classify_edge_swipe(0.02, 0.5, 0.08, 0.0, true, false), Some("edge_taskbar"));
        assert_eq!(classify_edge_swipe(0.02, 0.5, 0.22, 0.0, true, true), Some("edge_actioncenter"));
        assert_eq!(classify_edge_swipe(0.98, 0.5, -0.22, 0.0, true, false), None);
    }
}
