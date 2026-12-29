use crate::json::{self, Json};
use crate::sys;
use std::collections::BTreeMap;
use std::fs::{self, OpenOptions};
use std::io::Read;
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::io::AsRawFd;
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

        // (sx, sy, lx, ly, t0)
        let mut one_start: Option<(f64, f64, f64, f64, Instant)> = None;
        // ([(slot, x, y); 2], t0)
        type TwoFingerStart = ([(i32, f64, f64); 2], Instant);
        let mut two_start: Option<TwoFingerStart> = None;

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
                        if !gesture_fired && max_fingers == 1 {
                            if let Some((sx, sy, lx, ly, t0)) = one_start {
                                let dx = lx - sx;
                                let dy = ly - sy;
                                let dt = Instant::now().duration_since(t0).as_secs_f64();
                                if sx >= 0.962
                                    && dx <= -0.045
                                    && dx.abs() > dy.abs() * 1.35
                                    && dt <= 0.75
                                {
                                    if dx <= -0.17 || (sy >= 0.72 && dx <= -0.075) {
                                        fire("edge_actioncenter", &mut gesture_fired, &mut last_fire_ts);
                                    } else {
                                        fire("edge_taskbar", &mut gesture_fired, &mut last_fire_ts);
                                    }
                                }
                            }
                        }
                        max_fingers = 0;
                        gesture_fired = false;
                        one_start = None;
                        two_start = None;
                        continue;
                    }

                    if gesture_fired {
                        continue;
                    }

                    // 1-finger right-edge swipe
                    if max_fingers == 1 && n == 1 {
                        if let Some(pt) = active.values().next() {
                            if let (Some(px), Some(py)) = (pt.x, pt.y) {
                                let nx = (px - min_x) / span_x;
                                let ny = (py - min_y) / span_y;
                                match one_start {
                                    None => {
                                        one_start = Some((nx, ny, nx, ny, Instant::now()));
                                    }
                                    Some((sx, sy, _, _, t0)) => {
                                        one_start = Some((sx, sy, nx, ny, t0));
                                        let dx = nx - sx;
                                        let dy = ny - sy;
                                        if sx >= 0.962
                                            && dx <= -0.19
                                            && dx.abs() > dy.abs() * 1.45
                                        {
                                            fire("edge_actioncenter", &mut gesture_fired, &mut last_fire_ts);
                                        }
                                    }
                                }
                            }
                        }
                        continue;
                    }

                    // 2-finger parallel swipe (anti-pinch)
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
