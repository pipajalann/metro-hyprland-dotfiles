use crate::json::{self, Json};
use crate::sys;
use std::io::{self, Read};

const MAX_TRANSLATE_CHARS: usize = 3500;

fn url_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 2);
    for b in s.as_bytes() {
        match *b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(*b as char);
            }
            _ => {
                out.push('%');
                out.push(HEX[(*b >> 4) as usize]);
                out.push(HEX[(*b & 0x0f) as usize]);
            }
        }
    }
    out
}

const HEX: [char; 16] = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
];

fn normalize_lang(raw: &str) -> String {
    let low = raw.trim().to_lowercase();
    match low.as_str() {
        "" | "auto" => "auto".to_string(),
        "id" | "in" | "indo" | "indonesian" => "id".to_string(),
        "en" | "eng" | "english" => "en".to_string(),
        "ja" | "jp" | "japanese" => "ja".to_string(),
        "ko" | "kr" | "korean" => "ko".to_string(),
        "zh" | "cn" | "zh-cn" => "zh-CN".to_string(),
        "ar" | "arabic" => "ar".to_string(),
        "fr" | "french" => "fr".to_string(),
        "de" | "german" => "de".to_string(),
        "es" | "spanish" => "es".to_string(),
        other => {
            if other.len() <= 8
                && other
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || c == '-')
            {
                other.to_string()
            } else {
                "auto".to_string()
            }
        }
    }
}

fn translate_gtx(text: &str, sl: &str, tl: &str) -> Option<(String, String)> {
    let url = format!(
        "https://translate.googleapis.com/translate_a/single?client=gtx&sl={}&tl={}&dt=t",
        sl, tl
    );
    let form = format!("q={}", url_encode(text));
    let res = sys::run_cmd(
        "curl",
        &[
            "-fsSL",
            "--max-time",
            "6",
            "-A",
            "Mozilla/5.0",
            "-X",
            "POST",
            "-H",
            "Content-Type: application/x-www-form-urlencoded; charset=utf-8",
            "--data-binary",
            &form,
            &url,
        ],
        None,
        7500,
    );
    if res.code != 0 || res.stdout.trim().is_empty() {
        return None;
    }
    let parsed = json::parse(&res.stdout).ok()?;
    let root = parsed.as_array()?;
    let segs = root.first()?.as_array()?;
    let mut translated = String::new();
    for seg in segs {
        if let Some(arr) = seg.as_array() {
            if let Some(piece) = arr.first().and_then(|v| v.as_str()) {
                translated.push_str(piece);
            }
        }
    }
    if translated.trim().is_empty() {
        return None;
    }
    let detected = root
        .get(2)
        .and_then(|v| v.as_str())
        .unwrap_or(sl)
        .to_lowercase();
    Some((detected, translated))
}

fn translate_mymemory(text: &str, sl: &str, tl: &str) -> Option<(String, String)> {
    let src = if sl == "auto" {
        if tl == "id" {
            "en"
        } else {
            "id"
        }
    } else {
        sl
    };
    let clipped: String = text.chars().take(480).collect();
    let url = format!(
        "https://api.mymemory.translated.net/get?q={}&langpair={}|{}",
        url_encode(&clipped),
        src,
        tl
    );
    let res = sys::run_cmd("curl", &["-fsSL", "--max-time", "6", &url], None, 7000);
    if res.code != 0 || res.stdout.trim().is_empty() {
        return None;
    }
    let parsed = json::parse(&res.stdout).ok()?;
    let tr = parsed
        .get("responseData")
        .and_then(|d| d.get("translatedText"))
        .and_then(|v| v.as_str())?
        .trim()
        .to_string();
    if tr.is_empty() {
        return None;
    }
    Some((src.to_string(), tr))
}

pub fn run(args: &[String]) {
    let mut to_lang = "auto".to_string();
    let mut from_lang = "auto".to_string();
    let mut text_parts: Vec<String> = Vec::new();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--to" | "-t" => {
                if let Some(v) = args.get(i + 1) {
                    to_lang = normalize_lang(v);
                    i += 2;
                    continue;
                }
            }
            "--from" | "-f" => {
                if let Some(v) = args.get(i + 1) {
                    from_lang = normalize_lang(v);
                    i += 2;
                    continue;
                }
            }
            other => text_parts.push(other.to_string()),
        }
        i += 1;
    }

    let raw_text = if !text_parts.is_empty() {
        text_parts.join(" ")
    } else {
        let mut buf = String::new();
        let _ = io::stdin().read_to_string(&mut buf);
        buf
    };
    let clean: String = raw_text.trim().chars().take(MAX_TRANSLATE_CHARS).collect();
    if clean.is_empty() {
        println!(
            "{}",
            Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("No text to translate".to_string())),
            ])
            .to_string_compact()
        );
        return;
    }

    let (target_first, is_auto_target) = if to_lang == "auto" {
        ("id".to_string(), true)
    } else {
        (to_lang.clone(), false)
    };

    let mut result = translate_gtx(&clean, &from_lang, &target_first);
    let mut final_target = target_first.clone();

    // Auto bidirectional ID <-> EN: if input is already Indonesian, translate to English!
    if is_auto_target {
        if let Some((ref det, _)) = result {
            if det == "id" || det == "in" || det == "ms" {
                if let Some(en_res) = translate_gtx(&clean, "id", "en") {
                    result = Some(en_res);
                    final_target = "en".to_string();
                }
            }
        }
    }

    if result.is_none() {
        result = translate_mymemory(&clean, &from_lang, &final_target);
    }

    match result {
        Some((src_lang, translated)) => {
            let out = Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("srcLang", Json::Str(src_lang)),
                ("targetLang", Json::Str(final_target)),
                ("source", Json::Str(clean)),
                ("translated", Json::Str(translated)),
            ]);
            println!("{}", out.to_string_compact());
        }
        None => {
            let out = Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("source", Json::Str(clean)),
                (
                    "error",
                    Json::Str("Translation failed (check internet connection)".to_string()),
                ),
            ]);
            println!("{}", out.to_string_compact());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_url_encode_and_lang_norm() {
        assert_eq!(url_encode("hello world!"), "hello%20world%21");
        assert_eq!(normalize_lang("INDO"), "id");
        assert_eq!(normalize_lang("English"), "en");
        assert_eq!(normalize_lang("auto"), "auto");
    }
}
