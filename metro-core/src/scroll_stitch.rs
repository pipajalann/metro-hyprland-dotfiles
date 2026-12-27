use crate::json::{self, Json};
use crate::sys;
use std::fs;
use std::io::Write;
use std::process::{Command, Stdio};
use std::thread;
use std::time::{Duration, Instant};

const MAX_TOTAL_HEIGHT: usize = 25000;
const CAPTURE_INTERVAL_MS: u64 = 180;
const IDLE_DIFF_THRESHOLD: f64 = 1.5;
const MATCH_MAD_THRESHOLD: f64 = 9.0;
const MIN_SCROLL_PX: usize = 10;
const SCROLLBAR_RIGHT_MARGIN: usize = 20;
const EDGE_LEFT_MARGIN: usize = 4;

#[derive(Clone)]
struct RgbFrame {
    w: usize,
    h: usize,
    rgb: Vec<u8>,  // len = w * h * 3
    gray: Vec<u8>, // len = w * h
}

impl RgbFrame {
    fn from_ppm(raw: &[u8]) -> Option<Self> {
        if !raw.starts_with(b"P6") {
            return None;
        }
        let mut i = 2usize;
        let mut tokens: Vec<usize> = Vec::with_capacity(3);
        while tokens.len() < 3 && i < raw.len() {
            // Skip whitespace & comments
            while i < raw.len() {
                if raw[i] == b'#' {
                    while i < raw.len() && raw[i] != b'\n' {
                        i += 1;
                    }
                } else if raw[i].is_ascii_whitespace() {
                    i += 1;
                } else {
                    break;
                }
            }
            let start = i;
            while i < raw.len() && !raw[i].is_ascii_whitespace() && raw[i] != b'#' {
                i += 1;
            }
            let s = std::str::from_utf8(&raw[start..i]).ok()?;
            tokens.push(s.parse::<usize>().ok()?);
        }
        if tokens.len() != 3 || tokens[2] != 255 || i >= raw.len() {
            return None;
        }
        // Exactly 1 whitespace byte separates maxval from raw RGB pixels
        i += 1;
        let w = tokens[0];
        let h = tokens[1];
        let expected = w.checked_mul(h)?.checked_mul(3)?;
        if raw.len() < i + expected {
            return None;
        }
        let rgb = raw[i..i + expected].to_vec();
        let mut gray = Vec::with_capacity(w * h);
        for px in rgb.as_chunks::<3>().0 {
            // Standard BT.601 luminance matching Pillow .convert("L")
            let y = ((px[0] as u32 * 299 + px[1] as u32 * 587 + px[2] as u32 * 114 + 500) / 1000) as u8;
            gray.push(y);
        }
        Some(Self { w, h, rgb, gray })
    }

    fn crop_rgb(&self, y0: usize, y1: usize) -> Vec<u8> {
        let start = y0 * self.w * 3;
        let end = y1 * self.w * 3;
        self.rgb[start..end].to_vec()
    }
}

fn mean_abs_diff_full(a: &[u8], b: &[u8]) -> f64 {
    if a.len() != b.len() || a.is_empty() {
        return 999.0;
    }
    let mut sum: u64 = 0;
    for (&x, &y) in a.iter().zip(b.iter()) {
        sum += (x as i32 - y as i32).unsigned_abs() as u64;
    }
    sum as f64 / a.len() as f64
}

fn detect_sticky_bands(prev: &RgbFrame, curr: &RgbFrame) -> (usize, usize) {
    let h = prev.h;
    let w = prev.w;
    let x0 = EDGE_LEFT_MARGIN.min(w / 10);
    let x1 = (w.saturating_sub(SCROLLBAR_RIGHT_MARGIN)).max((x0 + 8).min(w));
    let span = (x1 - x0).max(1) as f64;

    let mut row_diff = vec![0.0f64; h];
    for (y, diff_slot) in row_diff.iter_mut().enumerate() {
        let off = y * w;
        let mut sum: u64 = 0;
        for x in x0..x1 {
            sum += (prev.gray[off + x] as i32 - curr.gray[off + x] as i32).unsigned_abs() as u64;
        }
        *diff_slot = sum as f64 / span;
    }

    let max_top = (h as f64 * 0.35) as usize;
    let mut sticky_top = 0usize;
    while sticky_top < max_top && row_diff[sticky_top] < 2.2 {
        sticky_top += 1;
    }

    let max_bot = (h as f64 * 0.25) as usize;
    let mut sticky_bot = 0usize;
    while sticky_bot < max_bot && row_diff[h - 1 - sticky_bot] < 2.2 {
        sticky_bot += 1;
    }

    if h.saturating_sub(sticky_top + sticky_bot) < 40.max((h as f64 * 0.35) as usize) {
        return (0, 0);
    }
    (sticky_top, sticky_bot)
}

#[allow(clippy::too_many_arguments)]
fn band_mad(
    prev: &RgbFrame,
    curr: &RgbFrame,
    v_top: usize,
    x0: usize,
    x1: usize,
    dy: usize,
    off: usize,
    band_h: usize,
    x_step: usize,
) -> f64 {
    let w = prev.w;
    let mut sum: u64 = 0;
    let mut cnt: u64 = 0;
    for r in 0..band_h {
        let py = (v_top + dy + off + r) * w;
        let cy = (v_top + off + r) * w;
        let mut x = x0;
        while x < x1 {
            sum += (prev.gray[py + x] as i32 - curr.gray[cy + x] as i32).unsigned_abs() as u64;
            cnt += 1;
            x += x_step;
        }
    }
    if cnt == 0 {
        999.0
    } else {
        sum as f64 / cnt as f64
    }
}

fn find_vertical_shift(
    prev: &RgbFrame,
    curr: &RgbFrame,
    sticky_top: usize,
    sticky_bot: usize,
) -> (usize, f64) {
    let h = prev.h;
    let w = prev.w;
    let v_top = sticky_top;
    let v_bot = h.saturating_sub(sticky_bot);
    let vh = v_bot.saturating_sub(v_top);
    if vh < 40 {
        return (0, 999.0);
    }

    let x0 = EDGE_LEFT_MARGIN.min(w / 10);
    let x1 = (w.saturating_sub(SCROLLBAR_RIGHT_MARGIN)).max((x0 + 8).min(w));
    let max_shift = (vh as f64 * 0.84) as usize;
    if max_shift < MIN_SCROLL_PX {
        return (0, 999.0);
    }

    // Coarse 2px vertical, 2px horizontal search
    let mut best_coarse_dy = 0usize;
    let mut best_coarse_mad = 999.0f64;
    let mut dy = MIN_SCROLL_PX;
    while dy <= max_shift {
        let ov = vh - dy;
        let band_h = ov.min(100);
        let off = if ov >= band_h + 16 { 8 } else { 0 };
        let mad = band_mad(prev, curr, v_top, x0, x1, dy, off, band_h, 2);
        if mad < best_coarse_mad {
            best_coarse_mad = mad;
            best_coarse_dy = dy;
        }
        dy += 2;
    }

    if best_coarse_dy == 0 {
        return (0, 999.0);
    }

    // Fine 1px refinement at full width
    let lo = best_coarse_dy.saturating_sub(4).max(MIN_SCROLL_PX);
    let hi = (best_coarse_dy + 4).min(max_shift);
    let mut best_dy = best_coarse_dy;
    let mut best_mad = 999.0f64;

    for cand in lo..=hi {
        let ov = vh - cand;
        let band_h = ov.min(140);
        let off = if ov >= band_h + 16 { 8 } else { 0 };
        let mad = band_mad(prev, curr, v_top, x0, x1, cand, off, band_h, 1);
        if mad < best_mad {
            best_mad = mad;
            best_dy = cand;
        }
    }

    // Guard with full-overlap MAD + Normalized Cross-Correlation (NCC)
    let ov_full = vh - best_dy;
    if ov_full >= 30 && best_mad <= MATCH_MAD_THRESHOLD {
        let mut sum_diff = 0.0f64;
        let mut sum_a = 0.0f64;
        let mut sum_b = 0.0f64;
        let mut sum_aa = 0.0f64;
        let mut sum_bb = 0.0f64;
        let mut sum_ab = 0.0f64;
        let mut n = 0.0f64;

        for r in 0..ov_full {
            let py = (v_top + best_dy + r) * w;
            let cy = (v_top + r) * w;
            for x in x0..x1 {
                let a = prev.gray[py + x] as f64;
                let b = curr.gray[cy + x] as f64;
                sum_diff += (a - b).abs();
                sum_a += a;
                sum_b += b;
                sum_aa += a * a;
                sum_bb += b * b;
                sum_ab += a * b;
                n += 1.0;
            }
        }
        let full_mad = sum_diff / n.max(1.0);
        if full_mad > MATCH_MAD_THRESHOLD * 1.35 {
            return (0, full_mad);
        }
        let mean_a = sum_a / n;
        let mean_b = sum_b / n;
        let var_a = (sum_aa / n - mean_a * mean_a).max(0.0);
        let var_b = (sum_bb / n - mean_b * mean_b).max(0.0);
        if var_a.sqrt() > 4.0 && var_b.sqrt() > 4.0 {
            let cov = sum_ab / n - mean_a * mean_b;
            let denom = (var_a * var_b).sqrt();
            let ncc = if denom > 1e-6 { cov / denom } else { 0.0 };
            if ncc < 0.90 {
                return (0, 999.0);
            }
        }
        best_mad = best_mad.min(full_mad);
    }

    (best_dy, best_mad)
}

struct ScrollStitcher {
    max_height: usize,
    width: usize,
    frame_height: usize,
    frames_count: usize,
    base_rgb: Option<Vec<u8>>,
    base_h: usize,
    strips: Vec<(usize, Vec<u8>)>,
    last_frame: Option<RgbFrame>,
    prev_raw_gray: Vec<u8>,
    sticky_bot: usize,
    total_height: usize,
}

impl ScrollStitcher {
    fn new(max_height: usize) -> Self {
        Self {
            max_height,
            width: 0,
            frame_height: 0,
            frames_count: 0,
            base_rgb: None,
            base_h: 0,
            strips: Vec::new(),
            last_frame: None,
            prev_raw_gray: Vec::new(),
            sticky_bot: 0,
            total_height: 0,
        }
    }

    fn add_frame(&mut self, frame: RgbFrame) -> &'static str {
        if self.base_rgb.is_none() {
            self.width = frame.w;
            self.frame_height = frame.h;
            self.base_h = frame.h;
            self.base_rgb = Some(frame.rgb.clone());
            self.prev_raw_gray = frame.gray.clone();
            self.last_frame = Some(frame);
            self.frames_count = 1;
            self.total_height = self.frame_height;
            return "init";
        }
        if frame.w != self.width || frame.h != self.frame_height {
            return "idle";
        }

        let raw_diff = mean_abs_diff_full(&self.prev_raw_gray, &frame.gray);
        self.prev_raw_gray = frame.gray.clone();
        if raw_diff < IDLE_DIFF_THRESHOLD {
            return "idle";
        }

        let last_ref = self.last_frame.as_ref().unwrap();
        let acc_diff = mean_abs_diff_full(&last_ref.gray, &frame.gray);
        if acc_diff < IDLE_DIFF_THRESHOLD {
            return "idle";
        }
        if self.total_height >= self.max_height {
            return "limit";
        }

        let (st_top, st_bot) = detect_sticky_bands(last_ref, &frame);
        let (dy, mad) = find_vertical_shift(last_ref, &frame, st_top, st_bot);
        if dy < MIN_SCROLL_PX || mad > MATCH_MAD_THRESHOLD {
            return "too_fast";
        }

        if self.frames_count == 1 {
            self.sticky_bot = st_bot;
            if self.sticky_bot > 0 {
                let new_h = self.frame_height - self.sticky_bot;
                if let Some(ref mut base) = self.base_rgb {
                    base.truncate(new_h * self.width * 3);
                }
                self.base_h = new_h;
            }
        }

        let v_bot = self.frame_height - self.sticky_bot;
        let strip_top = st_top.max(v_bot.saturating_sub(dy));
        let mut strip_bot = v_bot;
        let mut strip_h = strip_bot.saturating_sub(strip_top);
        if strip_h < MIN_SCROLL_PX {
            return "idle";
        }

        let remaining = self.max_height.saturating_sub(self.total_height);
        if strip_h > remaining {
            strip_bot = strip_top + remaining;
            strip_h = remaining;
            if strip_h == 0 {
                return "limit";
            }
        }

        let strip_rgb = frame.crop_rgb(strip_top, strip_bot);
        self.strips.push((strip_h, strip_rgb));
        self.last_frame = Some(frame);
        self.frames_count += 1;
        let strips_h: usize = self.strips.iter().map(|s| s.0).sum();
        self.total_height = self.base_h + strips_h + self.sticky_bot;
        "ok"
    }

    fn write_png(&self, out_path: &str) -> Option<(usize, usize)> {
        let base = self.base_rgb.as_ref()?;
        let mut out_h = self.base_h;
        for (sh, _) in &self.strips {
            out_h += *sh;
        }
        let footer = if self.frames_count > 1 && self.sticky_bot > 0 {
            self.last_frame
                .as_ref()
                .map(|f| f.crop_rgb(self.frame_height - self.sticky_bot, self.frame_height))
        } else {
            None
        };
        if footer.is_some() {
            out_h += self.sticky_bot;
        }

        let mut child = Command::new("magick")
            .args(["ppm:-", "-define", "png:compression-level=4", out_path])
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .ok()?;

        if let Some(mut cin) = child.stdin.take() {
            let hdr = format!("P6\n{} {}\n255\n", self.width, out_h);
            let _ = cin.write_all(hdr.as_bytes());
            let _ = cin.write_all(base);
            for (_, sdata) in &self.strips {
                let _ = cin.write_all(sdata);
            }
            if let Some(ref ft) = footer {
                let _ = cin.write_all(ft);
            }
        }
        let ok = child.wait().ok().map(|s| s.success()).unwrap_or(false);
        if ok {
            Some((self.width, out_h))
        } else {
            None
        }
    }
}

fn capture_region_ppm(geom: &str) -> Option<RgbFrame> {
    let r = sys::run_cmd_bytes("grim", &["-t", "ppm", "-g", geom, "-"], None, 3000);
    if r.code != 0 || r.stdout.is_empty() {
        return None;
    }
    RgbFrame::from_ppm(&r.stdout)
}

fn copy_png_to_clipboard(path: &str) {
    if let Ok(data) = fs::read(path) {
        let _ = sys::run_cmd("wl-copy", &["--type", "image/png"], Some(&data), 4000);
    }
    let exe = std::env::current_exe()
        .unwrap_or_else(|_| sys::home_dir().join(".local/bin/metro-core"));
    let exe_s = exe.to_string_lossy();
    let _ = sys::run_cmd(&exe_s, &["clip-store", "store-image", path], None, 4000);
}

fn finish_capture(stitcher: &ScrollStitcher, action: &str) {
    let ts = sys::local_timestamp_compact();
    match action {
        "save" => {
            let out_dir = sys::home_dir().join("Pictures/Screenshots");
            let _ = fs::create_dir_all(&out_dir);
            let out_path = out_dir
                .join(format!("scroll-{}.png", ts))
                .to_string_lossy()
                .into_owned();
            if let Some((w, h)) = stitcher.write_png(&out_path) {
                copy_png_to_clipboard(&out_path);
                json::emit(&Json::obj(vec![
                    ("done", Json::Bool(true)),
                    ("ok", Json::Bool(true)),
                    ("action", Json::Str("save".into())),
                    ("path", Json::Str(out_path)),
                    ("width", Json::Int(w as i64)),
                    ("height", Json::Int(h as i64)),
                ]));
            } else {
                json::emit(&Json::obj(vec![
                    ("done", Json::Bool(true)),
                    ("ok", Json::Bool(false)),
                    ("action", Json::Str("save".into())),
                    ("error", Json::Str("Failed to save PNG".into())),
                ]));
            }
        }
        "edit" => {
            let out_path = format!(
                "/tmp/metro-edit-scroll-{}-{}.png",
                std::process::id(),
                sys::unix_millis()
            );
            if let Some((w, h)) = stitcher.write_png(&out_path) {
                json::emit(&Json::obj(vec![
                    ("done", Json::Bool(true)),
                    ("ok", Json::Bool(true)),
                    ("action", Json::Str("edit".into())),
                    ("path", Json::Str(out_path)),
                    ("width", Json::Int(w as i64)),
                    ("height", Json::Int(h as i64)),
                ]));
            } else {
                json::emit(&Json::obj(vec![
                    ("done", Json::Bool(true)),
                    ("ok", Json::Bool(false)),
                    ("action", Json::Str("edit".into())),
                    ("error", Json::Str("Failed to export edit PNG".into())),
                ]));
            }
        }
        _ => {
            let tmp_path = format!(
                "/tmp/metro-scroll-copy-{}-{}.png",
                std::process::id(),
                sys::unix_millis()
            );
            if let Some((w, h)) = stitcher.write_png(&tmp_path) {
                copy_png_to_clipboard(&tmp_path);
                let _ = fs::remove_file(&tmp_path);
                json::emit(&Json::obj(vec![
                    ("done", Json::Bool(true)),
                    ("ok", Json::Bool(true)),
                    ("action", Json::Str("copy".into())),
                    ("path", Json::Str(String::new())),
                    ("width", Json::Int(w as i64)),
                    ("height", Json::Int(h as i64)),
                ]));
            } else {
                let _ = fs::remove_file(&tmp_path);
                json::emit(&Json::obj(vec![
                    ("done", Json::Bool(true)),
                    ("ok", Json::Bool(false)),
                    ("action", Json::Str("copy".into())),
                    ("error", Json::Str("Failed to export copy PNG".into())),
                ]));
            }
        }
    }
}

pub fn run(args: &[String]) {
    let mut x = 0i32;
    let mut y = 0i32;
    let mut w = 0i32;
    let mut h = 0i32;
    let mut max_height = MAX_TOTAL_HEIGHT;

    let mut i = 0;
    while i < args.len() {
        let f = args[i].as_str();
        let v = args.get(i + 1).map(|s| s.as_str()).unwrap_or("");
        match f {
            "--x" => { x = v.parse().unwrap_or(0); i += 2; }
            "--y" => { y = v.parse().unwrap_or(0); i += 2; }
            "--w" => { w = v.parse().unwrap_or(0); i += 2; }
            "--h" => { h = v.parse().unwrap_or(0); i += 2; }
            "--max-height" => { max_height = v.parse().unwrap_or(MAX_TOTAL_HEIGHT); i += 2; }
            _ => i += 1,
        }
    }

    if w <= 0 || h <= 0 {
        json::emit(&Json::obj(vec![
            ("done", Json::Bool(true)),
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Invalid capture geometry".into())),
        ]));
        return;
    }

    let geom = format!("{},{} {}x{}", x, y, w, h);
    let mut stitcher = ScrollStitcher::new(max_height);

    thread::sleep(Duration::from_millis(140));
    let first = match capture_region_ppm(&geom) {
        Some(f) => f,
        None => {
            json::emit(&Json::obj(vec![
                ("done", Json::Bool(true)),
                ("ok", Json::Bool(false)),
                ("error", Json::Str("grim capture failed".into())),
            ]));
            return;
        }
    };
    stitcher.add_frame(first);
    json::emit(&Json::obj(vec![
        ("status", Json::Str("ready".into())),
        ("frames", Json::Int(stitcher.frames_count as i64)),
        ("width", Json::Int(stitcher.width as i64)),
        ("height", Json::Int(stitcher.total_height as i64)),
    ]));

    let mut next_tick = Instant::now() + Duration::from_millis(CAPTURE_INTERVAL_MS);
    let mut in_buf = String::new();
    let mut tmp = [0u8; 256];

    loop {
        let wait_ms = next_tick
            .saturating_duration_since(Instant::now())
            .as_millis()
            .max(10) as i32;
        if sys::poll_readable(0, wait_ms) > 0 {
            let n = sys::fd_read(0, &mut tmp);
            if n <= 0 {
                return;
            }
            in_buf.push_str(&String::from_utf8_lossy(&tmp[..n as usize]));
            while let Some(nl) = in_buf.find('\n') {
                let cmd = in_buf[..nl].trim().to_lowercase();
                in_buf.drain(..=nl);
                if cmd == "cancel" {
                    json::emit(&Json::obj(vec![
                        ("done", Json::Bool(true)),
                        ("ok", Json::Bool(false)),
                        ("action", Json::Str("cancel".into())),
                    ]));
                    return;
                }
                if cmd.starts_with("finish") {
                    let action = cmd.split_whitespace().nth(1).unwrap_or("copy");
                    if let Some(tail) = capture_region_ppm(&geom) {
                        stitcher.add_frame(tail);
                    }
                    finish_capture(&stitcher, action);
                    return;
                }
            }
        }

        if Instant::now() >= next_tick {
            next_tick = Instant::now() + Duration::from_millis(CAPTURE_INTERVAL_MS);
            if let Some(frame) = capture_region_ppm(&geom) {
                let st = stitcher.add_frame(frame);
                if matches!(st, "ok" | "too_fast" | "limit") {
                    json::emit(&Json::obj(vec![
                        ("status", Json::Str(st.into())),
                        ("frames", Json::Int(stitcher.frames_count as i64)),
                        ("width", Json::Int(stitcher.width as i64)),
                        ("height", Json::Int(stitcher.total_height as i64)),
                    ]));
                }
            }
        }
    }
}
