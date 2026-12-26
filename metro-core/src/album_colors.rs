use crate::http_tls;
use crate::json::{self, Json};
use crate::sys;
use std::fs;
use std::path::Path;

fn hex_to_rgb(h: &str) -> (f64, f64, f64) {
    let s = h.trim_start_matches('#');
    if s.len() < 6 {
        return (0.0, 0.67, 0.66);
    }
    let r = u8::from_str_radix(&s[0..2], 16).unwrap_or(0) as f64 / 255.0;
    let g = u8::from_str_radix(&s[2..4], 16).unwrap_or(0) as f64 / 255.0;
    let b = u8::from_str_radix(&s[4..6], 16).unwrap_or(0) as f64 / 255.0;
    (r, g, b)
}

fn rgb_to_hex(r: f64, g: f64, b: f64) -> String {
    let ri = (r * 255.0).round().clamp(0.0, 255.0) as u8;
    let gi = (g * 255.0).round().clamp(0.0, 255.0) as u8;
    let bi = (b * 255.0).round().clamp(0.0, 255.0) as u8;
    format!("#{:02x}{:02x}{:02x}", ri, gi, bi)
}

fn rgb_to_hls(r: f64, g: f64, b: f64) -> (f64, f64, f64) {
    let maxc = r.max(g).max(b);
    let minc = r.min(g).min(b);
    let sumc = maxc + minc;
    let rangec = maxc - minc;
    let l = sumc / 2.0;
    if minc == maxc {
        return (0.0, l, 0.0);
    }
    let s = if l <= 0.5 {
        rangec / sumc
    } else {
        rangec / (2.0 - maxc - minc)
    };
    let rc = (maxc - r) / rangec;
    let gc = (maxc - g) / rangec;
    let bc = (maxc - b) / rangec;
    let mut h = if r == maxc {
        bc - gc
    } else if g == maxc {
        2.0 + rc - bc
    } else {
        4.0 + gc - rc
    };
    h = (h / 6.0).rem_euclid(1.0);
    (h, l, s)
}

fn v_helper(m1: f64, m2: f64, hue: f64) -> f64 {
    let hue = hue.rem_euclid(1.0);
    if hue < 1.0 / 6.0 {
        m1 + (m2 - m1) * hue * 6.0
    } else if hue < 0.5 {
        m2
    } else if hue < 2.0 / 3.0 {
        m1 + (m2 - m1) * (2.0 / 3.0 - hue) * 6.0
    } else {
        m1
    }
}

fn hls_to_rgb(h: f64, l: f64, s: f64) -> (f64, f64, f64) {
    if s == 0.0 {
        return (l, l, l);
    }
    let m2 = if l <= 0.5 {
        l * (1.0 + s)
    } else {
        l + s - (l * s)
    };
    let m1 = 2.0 * l - m2;
    (
        v_helper(m1, m2, h + 1.0 / 3.0),
        v_helper(m1, m2, h),
        v_helper(m1, m2, h - 1.0 / 3.0),
    )
}

fn boost_for_dark_stage(hex_col: &str, min_s: f64, min_l: f64, max_l: f64) -> String {
    let (r, g, b) = hex_to_rgb(hex_col);
    let (h, l, s) = rgb_to_hls(r, g, b);
    let s2 = s.clamp(min_s, 0.92);
    let l2 = l.clamp(min_l, max_l);
    let (nr, ng, nb) = hls_to_rgb(h, l2, s2);
    rgb_to_hex(nr, ng, nb)
}

fn analogous_palette(base_hex: &str) -> (String, String, String) {
    let (r, g, b) = hex_to_rgb(base_hex);
    let (h, l, s) = rgb_to_hls(r, g, b);
    let p = boost_for_dark_stage(base_hex, 0.55, 0.48, 0.62);
    let (r2, g2, b2) = hls_to_rgb((h + 0.08).rem_euclid(1.0), l.clamp(0.42, 0.60), s.max(0.50));
    let (r3, g3, b3) = hls_to_rgb((h - 0.08).rem_euclid(1.0), l.clamp(0.36, 0.54), s.max(0.45));
    (p, rgb_to_hex(r2, g2, b2), rgb_to_hex(r3, g3, b3))
}

fn fetch_art_path(url: &str) -> Option<(String, bool)> {
    if url.is_empty() {
        return None;
    }
    if let Some(rest) = url.strip_prefix("file://") {
        let p = http_tls::url_decode(rest);
        return if Path::new(&p).is_file() {
            Some((p, false))
        } else {
            None
        };
    }
    if Path::new(url).is_file() {
        return Some((url.to_string(), false));
    }
    if url.starts_with("http://") || url.starts_with("https://") {
        let tmp = format!("/tmp/metro-art-{}-{}.img", std::process::id(), sys::unix_millis());
        let r = sys::run_cmd(
            "curl",
            &[
                "-fsSL",
                "--max-time",
                "3",
                "--max-filesize",
                "5242880",
                "-A",
                "MetroShell/1.0",
                "-o",
                &tmp,
                url,
            ],
            None,
            4000,
        );
        if r.code == 0 && Path::new(&tmp).is_file() {
            return Some((tmp, true));
        }
        let _ = fs::remove_file(&tmp);
    }
    None
}

fn extract_colors(img_path: &str, fallback_hex: &str) -> (String, String, String) {
    let target = format!("{}[0]", img_path);
    let res = sys::run_cmd(
        "magick",
        &[
            &target,
            "-resize",
            "64x64!",
            "-dither",
            "None",
            "-colors",
            "8",
            "-unique-colors",
            "txt:-",
        ],
        None,
        4000,
    );
    if res.code != 0 || res.stdout.is_empty() {
        return analogous_palette(fallback_hex);
    }

    let mut candidates: Vec<(f64, f64, String)> = Vec::new();
    for line in res.stdout.lines() {
        if let Some(pos) = line.find('#') {
            let rest = &line[pos + 1..];
            if rest.len() >= 6 && rest.as_bytes()[..6].iter().all(|b| b.is_ascii_hexdigit()) {
                let hx = format!("#{}", rest[..6].to_lowercase());
                let (r, g, b) = hex_to_rgb(&hx);
                let (h, l, s) = rgb_to_hls(r, g, b);
                if !(0.08..=0.94).contains(&l) {
                    continue;
                }
                let score = (s * 2.2) + (1.0 - (l - 0.5).abs() * 1.4);
                candidates.push((score, h, hx));
            }
        }
    }

    if candidates.is_empty() {
        return analogous_palette(fallback_hex);
    }

    candidates.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
    let mut picked: Vec<String> = Vec::new();
    let mut picked_hues: Vec<f64> = Vec::new();
    for (_score, h, hx) in candidates {
        let distinct = picked_hues.iter().all(|&ph| {
            let d = (h - ph).abs();
            d.min(1.0 - d) > 0.07
        });
        if distinct {
            picked.push(boost_for_dark_stage(&hx, 0.45, 0.42, 0.68));
            picked_hues.push(h);
        }
        if picked.len() >= 3 {
            break;
        }
    }

    match picked.len() {
        0 => analogous_palette(fallback_hex),
        1 => analogous_palette(&picked[0]),
        2 => {
            let (_, _, t3) = analogous_palette(&picked[0]);
            (picked[0].clone(), picked[1].clone(), t3)
        }
        _ => (picked[0].clone(), picked[1].clone(), picked[2].clone()),
    }
}

pub fn run(args: &[String]) {
    let url = args.first().map(|s| s.as_str()).unwrap_or("");
    let raw_fb = args.get(1).map(|s| s.as_str()).unwrap_or("#00aba9");
    let fallback = if raw_fb.len() == 7
        && raw_fb.starts_with('#')
        && raw_fb.as_bytes()[1..].iter().all(|b| b.is_ascii_hexdigit())
    {
        raw_fb
    } else {
        "#00aba9"
    };

    let (p, s, t) = if let Some((path, is_tmp)) = fetch_art_path(url) {
        let out = extract_colors(&path, fallback);
        if is_tmp {
            let _ = fs::remove_file(&path);
        }
        out
    } else {
        analogous_palette(fallback)
    };

    json::emit(&Json::obj(vec![
        ("primary", Json::Str(p)),
        ("secondary", Json::Str(s)),
        ("tertiary", Json::Str(t)),
    ]));
}
