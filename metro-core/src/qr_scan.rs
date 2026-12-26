use crate::json::Json;
use crate::sys;
use std::fs;
use std::path::Path;

fn decode_with_zxing(path: &str) -> Option<String> {
    let res = sys::run_cmd("ZXingReader", &["-single", "-bytes", path], None, 4000);
    if res.code == 0 {
        let s = res.stdout.trim().to_string();
        if !s.is_empty() {
            return Some(s);
        }
    }
    None
}

fn decode_with_zbar(path: &str) -> Option<String> {
    let res = sys::run_cmd("zbarimg", &["--quiet", "--raw", path], None, 4000);
    if res.code == 0 {
        let s = res.stdout.trim().to_string();
        if !s.is_empty() {
            return Some(s);
        }
    }
    None
}

fn unescape_wifi_field(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars();
    while let Some(ch) = chars.next() {
        if ch == '\\' {
            if let Some(next) = chars.next() {
                out.push(next);
            }
        } else {
            out.push(ch);
        }
    }
    out
}

fn parse_wifi_qr(raw: &str) -> Option<(String, String, String)> {
    let rest = raw
        .strip_prefix("WIFI:")
        .or_else(|| raw.strip_prefix("wifi:"))?;
    let mut ssid = String::new();
    let mut pass = String::new();
    let mut sec = "wpa".to_string();

    // Split by unescaped ';'
    let mut parts: Vec<String> = Vec::new();
    let mut cur = String::new();
    let mut esc = false;
    for ch in rest.chars() {
        if esc {
            cur.push('\\');
            cur.push(ch);
            esc = false;
        } else if ch == '\\' {
            esc = true;
        } else if ch == ';' {
            parts.push(cur);
            cur = String::new();
        } else {
            cur.push(ch);
        }
    }
    if !cur.is_empty() {
        parts.push(cur);
    }

    for p in parts {
        if let Some(v) = p.strip_prefix("S:") {
            ssid = unescape_wifi_field(v);
        } else if let Some(v) = p.strip_prefix("P:") {
            pass = unescape_wifi_field(v);
        } else if let Some(v) = p.strip_prefix("T:") {
            let low = v.trim().to_lowercase();
            sec = if low.is_empty() || low == "nopass" {
                "open".to_string()
            } else {
                "wpa".to_string()
            };
        }
    }
    if ssid.is_empty() {
        None
    } else {
        Some((ssid, pass, sec))
    }
}

fn is_url(s: &str) -> bool {
    let t = s.trim();
    (t.starts_with("http://") || t.starts_with("https://")) && !t.contains(char::is_whitespace)
}

pub fn run(args: &[String]) {
    let mut img_path = String::new();
    let mut delete_after = false;

    for a in args {
        match a.as_str() {
            "--delete" | "-d" => delete_after = true,
            other if img_path.is_empty() => img_path = other.to_string(),
            _ => {}
        }
    }

    if img_path.is_empty() || !Path::new(&img_path).is_file() {
        println!(
            "{}",
            Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("Image not found".to_string())),
            ])
            .to_string_compact()
        );
        return;
    }

    // 1. Direct decode (ZXingReader handles rotated, dark-mode/inverted & QR/barcodes natively; zbarimg fallback)
    let mut decoded = decode_with_zxing(&img_path).or_else(|| decode_with_zbar(&img_path));

    // 2. Upscaled high-contrast retry for tiny/blurry QR codes on screen
    if decoded.is_none() {
        let tmp = format!("/tmp/metro-qr-prep-{}.png", std::process::id());
        let prep = sys::run_cmd(
            "magick",
            &[
                &img_path,
                "-colorspace",
                "Gray",
                "-resize",
                "200%",
                "-bordercolor",
                "white",
                "-border",
                "20",
                &tmp,
            ],
            None,
            4000,
        );
        if prep.code == 0 && Path::new(&tmp).is_file() {
            decoded = decode_with_zxing(&tmp).or_else(|| decode_with_zbar(&tmp));
            let _ = fs::remove_file(&tmp);
        }
    }

    if delete_after {
        let _ = fs::remove_file(&img_path);
    }

    match decoded {
        Some(text) => {
            if let Some((ssid, pass, sec)) = parse_wifi_qr(&text) {
                let out = Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("kind", Json::Str("wifi".to_string())),
                    ("text", Json::Str(text)),
                    ("wifiSsid", Json::Str(ssid)),
                    ("wifiPass", Json::Str(pass)),
                    ("wifiSec", Json::Str(sec)),
                ]);
                println!("{}", out.to_string_compact());
            } else {
                let kind = if is_url(&text) { "url" } else { "text" };
                let out = Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("kind", Json::Str(kind.to_string())),
                    ("text", Json::Str(text)),
                ]);
                println!("{}", out.to_string_compact());
            }
        }
        None => {
            let out = Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("No QR code detected in selection".to_string())),
            ]);
            println!("{}", out.to_string_compact());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_wifi_qr_and_url() {
        let parsed = parse_wifi_qr(r"WIFI:T:WPA;S:Cafe\;WiFi;P:pass\:1234;H:false;;").unwrap();
        assert_eq!(parsed.0, "Cafe;WiFi");
        assert_eq!(parsed.1, "pass:1234");
        assert_eq!(parsed.2, "wpa");
        assert!(is_url("https://github.com/pipajalann"));
        assert!(!is_url("hello world"));
    }
}
