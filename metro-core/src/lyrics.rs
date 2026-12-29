use crate::json::{self, Json};
use crate::sha256;
use crate::sys;
use std::fs;
use std::io::{self, BufRead};
use std::path::PathBuf;
use std::time::Instant;

const UA: &str = "DesktopMetroUI/1.3 (https://github.com/pipajalann/metro-hyprland-dotfiles)";

const HEX: [char; 16] = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
];

fn url_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 2);
    for b in s.as_bytes() {
        match *b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(*b as char);
            }
            b' ' => out.push_str("%20"),
            _ => {
                out.push('%');
                out.push(HEX[(*b >> 4) as usize]);
                out.push(HEX[(*b & 0x0f) as usize]);
            }
        }
    }
    out
}

fn cache_dir() -> PathBuf {
    let home = std::env::var("HOME").unwrap_or_else(|_| "/tmp".into());
    PathBuf::from(home).join(".cache").join("metro-lyrics")
}

fn cache_path(title: &str, artist: &str) -> PathBuf {
    let key = format!("{}|{}", title.to_lowercase().trim(), artist.to_lowercase().trim());
    let hex = sha256::sha256_hex(key.as_bytes());
    cache_dir().join(format!("{}.json", &hex[..24]))
}

fn is_generic_artist(a: &str) -> bool {
    let low = a.trim().to_lowercase();
    low.is_empty()
        || matches!(
            low.as_str(),
            "youtube"
                | "youtube music"
                | "chromium"
                | "google chrome"
                | "brave"
                | "firefox"
                | "zen"
                | "zen browser"
                | "vlc"
                | "mpv"
                | "spotify"
                | "pipewire audio"
                | "active media"
        )
}

fn strip_bracket_noise(s: &str) -> String {
    let noise_words = [
        "official",
        "music video",
        "lyric",
        "audio",
        "video",
        "mv",
        "m/v",
        "hd",
        "4k",
        "hq",
        "visualizer",
        "live",
        "remaster",
        "full ver",
        "short ver",
        "tv size",
        "feat.",
        "ft.",
        "feat ",
        "ft ",
        "with ",
        "prod.",
        "sped up",
        "slowed",
        "sub indo",
        "lirik",
        "terjemahan",
    ];
    let mut out = String::with_capacity(s.len());
    let chars: Vec<char> = s.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        let open = chars[i];
        let close = match open {
            '(' => Some(')'),
            '[' => Some(']'),
            '【' => Some('】'),
            '「' => Some('」'),
            _ => None,
        };
        if let Some(cl) = close {
            if let Some(rel) = chars[i + 1..].iter().position(|&c| c == cl) {
                let inner: String = chars[i + 1..i + 1 + rel].iter().collect();
                let low = inner.to_lowercase();
                let is_noise = open == '【'
                    || noise_words.iter().any(|w| low.contains(w));
                if is_noise {
                    i += rel + 2;
                    continue;
                }
            }
        }
        out.push(open);
        i += 1;
    }
    out
}

fn clean_artist(raw: &str) -> String {
    let mut s = raw.trim().to_string();
    for suf in [" - Topic", " – Topic", " — Topic", "VEVO", " Official"] {
        if let Some(head) = s.strip_suffix(suf) {
            s = head.trim().to_string();
        }
    }
    // Strip browser/site noise
    if is_generic_artist(&s) {
        return String::new();
    }
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn clean_title(raw: &str) -> String {
    let mut s = raw.trim().to_string();
    for suf in [
        " - YouTube Music",
        " - YouTube",
        " | Spotify",
        " — YouTube",
    ] {
        if let Some(head) = s.strip_suffix(suf) {
            s = head.trim().to_string();
        }
    }
    s = strip_bracket_noise(&s);
    // Drop trailing " | ..." pipe metadata common on YouTube
    if let Some(idx) = s.find(" | ") {
        let head = s[..idx].trim();
        if head.len() >= 2 {
            s = head.to_string();
        }
    }
    // Drop trailing " feat. ..." / " ft. ..."
    let low = s.to_lowercase();
    for pat in [" feat. ", " ft. ", " feat ", " ft "] {
        if let Some(idx) = low.find(pat) {
            let head = s[..idx].trim();
            if head.len() >= 2 {
                s = head.to_string();
                break;
            }
        }
    }
    s.trim_matches(|c: char| c.is_whitespace() || c == '-' || c == '–' || c == '—')
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
}

fn split_youtube_title(title: &str) -> Option<(String, String)> {
    for sep in [" - ", " – ", " — "] {
        if let Some(idx) = title.find(sep) {
            let left = title[..idx].trim();
            let right = title[idx + sep.len()..].trim();
            if left.len() >= 2 && right.len() >= 2 {
                return Some((clean_artist(left), clean_title(right)));
            }
        }
    }
    None
}

fn parse_lrc(lrc: &str) -> Vec<(i64, String)> {
    let mut out: Vec<(i64, String)> = Vec::new();
    for raw_line in lrc.lines() {
        let mut s = raw_line.trim();
        if s.is_empty() {
            continue;
        }
        let mut times: Vec<i64> = Vec::new();
        while s.starts_with('[') {
            let Some(end) = s.find(']') else { break };
            let tag = &s[1..end];
            if let Some(ms) = parse_lrc_timestamp(tag) {
                times.push(ms);
                s = &s[end + 1..];
            } else {
                // Metadata tag like [ar:...] or [ti:...]
                s = &s[end + 1..];
            }
        }
        let text = s.trim();
        if times.is_empty() {
            continue;
        }
        for ms in times {
            out.push((ms, text.to_string()));
        }
    }
    out.sort_by_key(|(ms, _)| *ms);
    out
}

fn parse_lrc_timestamp(tag: &str) -> Option<i64> {
    let (m_str, rest) = tag.split_once(':')?;
    let mins: i64 = m_str.trim().parse().ok()?;
    if mins < 0 || mins > 600 {
        return None;
    }
    let (s_str, frac_str) = match rest.split_once('.') {
        Some((a, b)) => (a, b),
        None => (rest, "0"),
    };
    let secs: i64 = s_str.trim().parse().ok()?;
    if secs < 0 || secs >= 60 {
        return None;
    }
    let frac_trim = frac_str.trim();
    let frac_ms: i64 = match frac_trim.len() {
        0 => 0,
        1 => frac_trim.parse::<i64>().ok()? * 100,
        2 => frac_trim.parse::<i64>().ok()? * 10,
        _ => frac_trim[..3].parse::<i64>().ok()?,
    };
    Some((mins * 60 + secs) * 1000 + frac_ms)
}

fn http_get_json(url: &str) -> Option<Json> {
    let res = sys::run_cmd(
        "curl",
        &[
            "-fsSL",
            "--max-time",
            "7",
            "-A",
            UA,
            "-H",
            "Accept: application/json",
            url,
        ],
        None,
        8500,
    );
    if res.code != 0 || res.stdout.trim().is_empty() {
        return None;
    }
    json::parse(&res.stdout).ok()
}

fn has_synced(item: &Json) -> bool {
    item.get("syncedLyrics")
        .and_then(|v| v.as_str())
        .map(|s| !s.trim().is_empty())
        .unwrap_or(false)
}

fn has_lyrics(item: &Json) -> bool {
    let synced = has_synced(item);
    let plain = item
        .get("plainLyrics")
        .and_then(|v| v.as_str())
        .map(|s| !s.trim().is_empty())
        .unwrap_or(false);
    let inst = item
        .get("instrumental")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    synced || plain || inst
}

fn score_candidate(item: &Json, want_title: &str, want_artist: &str, want_dur: i64) -> i64 {
    let mut score: i64 = 0;
    let synced = item
        .get("syncedLyrics")
        .and_then(|v| v.as_str())
        .map(|s| !s.trim().is_empty())
        .unwrap_or(false);
    let plain = item
        .get("plainLyrics")
        .and_then(|v| v.as_str())
        .map(|s| !s.trim().is_empty())
        .unwrap_or(false);
    let inst = item
        .get("instrumental")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);

    if synced {
        score += 500;
    } else if plain {
        score += 200;
    } else if inst {
        score += 30;
    } else {
        return -1000;
    }

    let t = item
        .get("trackName")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_lowercase();
    let a = item
        .get("artistName")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_lowercase();
    let wt = want_title.to_lowercase();
    let wa = want_artist.to_lowercase();

    if !wt.is_empty() {
        if t == wt {
            score += 180;
        } else if t.contains(&wt) || wt.contains(&t) {
            score += 90;
        }
    }
    if !wa.is_empty() {
        if a == wa {
            score += 150;
        } else if a.contains(&wa) || wa.contains(&a) {
            score += 75;
        }
    }
    if want_dur > 0 {
        let d = item
            .get("duration")
            .and_then(|v| v.as_f64())
            .map(|x| x.round() as i64)
            .unwrap_or(0);
        if d > 0 {
            let diff = (d - want_dur).abs();
            if diff <= 3 {
                score += 140;
            } else if diff <= 10 {
                score += 70;
            } else if diff <= 25 {
                score += 20;
            } else {
                score -= diff.min(180);
            }
        }
    }
    score
}

fn pick_best(arr: &[Json], want_title: &str, want_artist: &str, want_dur: i64) -> Option<Json> {
    let mut best: Option<(i64, &Json)> = None;
    for item in arr {
        if !has_lyrics(item) {
            continue;
        }
        let sc = score_candidate(item, want_title, want_artist, want_dur);
        if sc < 0 {
            continue;
        }
        if best.map(|(bs, _)| sc > bs).unwrap_or(true) {
            best = Some((sc, item));
        }
    }
    best.map(|(_, item)| item.clone())
}

fn fetch_lrclib(title: &str, artist: &str, album: &str, duration: i64) -> Option<Json> {
    let mut fallback_plain: Option<Json> = None;

    // Stage 1: Exact match via /api/get when artist is known — only short-circuit if SYNCED!
    if !artist.is_empty() {
        let mut url = format!(
            "https://lrclib.net/api/get?track_name={}&artist_name={}",
            url_encode(title),
            url_encode(artist)
        );
        if !album.is_empty() {
            url.push_str("&album_name=");
            url.push_str(&url_encode(album));
        }
        if duration > 0 {
            url.push_str(&format!("&duration={}", duration));
        }
        if let Some(obj) = http_get_json(&url) {
            if has_synced(&obj) {
                return Some(obj);
            }
            if has_lyrics(&obj) {
                fallback_plain = Some(obj);
            }
        }
    }

    // Stage 2: Structured /api/search with track_name + artist_name (strongly prefers synced)
    if !artist.is_empty() {
        let url = format!(
            "https://lrclib.net/api/search?track_name={}&artist_name={}",
            url_encode(title),
            url_encode(artist)
        );
        if let Some(Json::Array(arr)) = http_get_json(&url) {
            if let Some(best) = pick_best(&arr, title, artist, duration) {
                if has_synced(&best) {
                    return Some(best);
                }
                if fallback_plain.is_none() {
                    fallback_plain = Some(best);
                }
            }
        }
    }

    // Stage 3: Broad /api/search?q=...
    let q = if artist.is_empty() {
        title.to_string()
    } else {
        format!("{} {}", artist, title)
    };
    let url = format!("https://lrclib.net/api/search?q={}", url_encode(&q));
    if let Some(Json::Array(arr)) = http_get_json(&url) {
        if let Some(best) = pick_best(&arr, title, artist, duration) {
            if has_synced(&best) {
                return Some(best);
            }
            if fallback_plain.is_none() {
                fallback_plain = Some(best);
            }
        }
    }

    // Stage 4: Title-only fallback if artist was a noisy YouTube channel name
    if !artist.is_empty() {
        let url2 = format!("https://lrclib.net/api/search?q={}", url_encode(title));
        if let Some(Json::Array(arr)) = http_get_json(&url2) {
            if let Some(best) = pick_best(&arr, title, "", duration) {
                if has_synced(&best) {
                    return Some(best);
                }
                if fallback_plain.is_none() {
                    fallback_plain = Some(best);
                }
            }
        }
    }

    fallback_plain
}

fn build_result(item: &Json, cached: bool) -> Json {
    let track_name = item
        .get("trackName")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let artist_name = item
        .get("artistName")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let album_name = item
        .get("albumName")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let duration = item
        .get("duration")
        .and_then(|v| v.as_f64())
        .map(|d| d.round() as i64)
        .unwrap_or(0);
    let instrumental = item
        .get("instrumental")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let synced_raw = item
        .get("syncedLyrics")
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let plain_raw = item
        .get("plainLyrics")
        .and_then(|v| v.as_str())
        .unwrap_or("");

    let parsed_lines = if !synced_raw.trim().is_empty() {
        parse_lrc(synced_raw)
    } else {
        Vec::new()
    };
    let synced = !parsed_lines.is_empty();
    let lines_json: Vec<Json> = parsed_lines
        .into_iter()
        .map(|(ms, text)| Json::obj(vec![("ms", Json::Int(ms)), ("text", Json::Str(text))]))
        .collect();

    Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("cached", Json::Bool(cached)),
        ("source", Json::Str("lrclib".into())),
        ("trackName", Json::Str(track_name)),
        ("artistName", Json::Str(artist_name)),
        ("albumName", Json::Str(album_name)),
        ("duration", Json::Int(duration)),
        ("instrumental", Json::Bool(instrumental)),
        ("synced", Json::Bool(synced)),
        ("lines", Json::Array(lines_json)),
        ("plain", Json::Str(plain_raw.trim().to_string())),
    ])
}

fn parse_shazam_json(raw: &str, elapsed_sec: f64, mode: &str) -> Option<Json> {
    let root = json::parse(raw).ok()?;
    let track = root.get("track")?;
    let title = track
        .get("title")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    if title.is_empty() {
        return None;
    }
    let artist = track
        .get("subtitle")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();

    let cover_url = track
        .get("images")
        .and_then(|img| {
            img.get("coverarthq")
                .or_else(|| img.get("coverart"))
                .and_then(|v| v.as_str())
        })
        .unwrap_or("")
        .to_string();

    let match_offset = root
        .get("matches")
        .and_then(|v| v.as_array())
        .and_then(|arr| arr.first())
        .and_then(|m| m.get("offset"))
        .and_then(|v| v.as_f64())
        .unwrap_or(0.0);

    let mut album = String::new();
    let mut shazam_lyrics = String::new();
    if let Some(sections) = track.get("sections").and_then(|v| v.as_array()) {
        for sec in sections {
            let stype = sec.get("type").and_then(|v| v.as_str()).unwrap_or("");
            if stype == "SONG" {
                if let Some(meta) = sec.get("metadata").and_then(|v| v.as_array()) {
                    for m in meta {
                        if m.get("title").and_then(|v| v.as_str()) == Some("Album") {
                            if let Some(t) = m.get("text").and_then(|v| v.as_str()) {
                                album = t.trim().to_string();
                            }
                        }
                    }
                }
            } else if stype == "LYRICS" {
                if let Some(lines) = sec.get("text").and_then(|v| v.as_array()) {
                    let joined: Vec<&str> = lines.iter().filter_map(|v| v.as_str()).collect();
                    shazam_lyrics = joined.join("\n").trim().to_string();
                }
            }
        }
    }

    let live_offset = if match_offset > 0.0 {
        ((match_offset + elapsed_sec) * 10.0).round() / 10.0
    } else {
        0.0
    };

    Some(Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("mode", Json::Str(mode.to_string())),
        ("title", Json::Str(title)),
        ("artist", Json::Str(artist)),
        ("album", Json::Str(album)),
        ("coverUrl", Json::Str(cover_url)),
        ("offsetSec", Json::Float(live_offset)),
        ("shazamLyrics", Json::Str(shazam_lyrics)),
    ]))
}

fn recognize_audio(mode: &str) {
    let clean_mode = if mode == "mic" { "mic" } else { "system" };

    // 1. Check songrec availability
    let chk = sys::run_cmd("songrec", &["--version"], None, 2000);
    if chk.code != 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("missingDep", Json::Str("songrec".into())),
            (
                "error",
                Json::Str("Install songrec first: sudo pacman -S songrec".into()),
            ),
        ]));
        return;
    }

    // 2. Pick PipeWire PulseAudio source (default sink monitor for system audio, or default mic)
    let pulse_src = if clean_mode == "mic" {
        "default".to_string()
    } else {
        let sink = sys::run_cmd("pactl", &["get-default-sink"], None, 2000);
        let s = sink.stdout.trim();
        if !s.is_empty() {
            format!("{}.monitor", s)
        } else {
            "default".to_string()
        }
    };

    let wav_path = format!("/tmp/metro-recognize-{}.wav", std::process::id());
    let started = Instant::now();

    let rec = sys::run_cmd(
        "ffmpeg",
        &[
            "-y",
            "-loglevel",
            "error",
            "-f",
            "pulse",
            "-i",
            &pulse_src,
            "-t",
            "5.5",
            "-ac",
            "1",
            "-ar",
            "16000",
            &wav_path,
        ],
        None,
        10000,
    );

    if rec.code != 0 || !PathBuf::from(&wav_path).is_file() {
        let _ = fs::remove_file(&wav_path);
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            (
                "error",
                Json::Str("Failed to record audio sample from PipeWire".into()),
            ),
        ]));
        return;
    }

    let res = sys::run_cmd(
        "songrec",
        &["audio-file-to-recognized-song", &wav_path],
        None,
        18000,
    );
    let _ = fs::remove_file(&wav_path);

    let elapsed = started.elapsed().as_secs_f64();

    if res.code == 0 {
        if let Some(parsed) = parse_shazam_json(&res.stdout, elapsed, clean_mode) {
            json::emit(&parsed);
            return;
        }
    }

    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(false)),
        (
            "error",
            Json::Str(if clean_mode == "mic" {
                "No song matched from microphone — try closer to the audio"
            } else {
                "No song matched from system audio — make sure music is playing"
            }
            .into()),
        ),
    ]));
}

pub fn run(args: &[String]) {
    if args.first().map(|s| s.as_str()) == Some("recognize") {
        let mode = args.get(1).map(|s| s.as_str()).unwrap_or("system");
        recognize_audio(mode);
        return;
    }

    let (raw_title, raw_artist, raw_album, duration, force_refresh) = if !args.is_empty() {
        let t = args.first().cloned().unwrap_or_default();
        let a = args.get(1).cloned().unwrap_or_default();
        let d = args
            .get(2)
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(0);
        (t, a, String::new(), d, false)
    } else {
        let mut line = String::new();
        let stdin = io::stdin();
        if stdin.lock().read_line(&mut line).is_err() || line.trim().is_empty() {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("Empty lyrics request".into())),
            ]));
            return;
        }
        let Ok(req) = json::parse(&line) else {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("Invalid JSON payload".into())),
            ]));
            return;
        };
        let t = req
            .get("title")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let a = req
            .get("artist")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let al = req
            .get("album")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        let d = req
            .get("duration")
            .and_then(|v| v.as_f64())
            .map(|x| x.round() as i64)
            .unwrap_or(0);
        let r = req
            .get("refresh")
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        (t, a, al, d, r)
    };

    // Build normalized (title, artist) pair — auto-split YouTube "Artist - Title" when helpful
    let mut artist = clean_artist(&raw_artist);
    let mut title = clean_title(&raw_title);
    if let Some((sp_artist, sp_title)) = split_youtube_title(&raw_title) {
        if artist.is_empty() || !sp_artist.is_empty() && artist.to_lowercase() != sp_artist.to_lowercase() {
            // Prefer split pair when browser/channel metadata doesn't match the embedded artist
            if artist.is_empty() || raw_title.contains(" - ") {
                artist = sp_artist;
                title = sp_title;
            }
        }
    }
    let album = raw_album.trim().to_string();

    if title.is_empty() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("No track title detected".into())),
        ]));
        return;
    }

    let cpath = cache_path(&title, &artist);
    if !force_refresh {
        if let Ok(raw) = fs::read_to_string(&cpath) {
            if let Ok(cached_item) = json::parse(&raw) {
                if has_lyrics(&cached_item) {
                    json::emit(&build_result(&cached_item, true));
                    return;
                }
            }
        }
    }

    if let Some(item) = fetch_lrclib(&title, &artist, &album, duration) {
        let _ = fs::create_dir_all(cache_dir());
        let _ = fs::write(&cpath, item.to_string_compact());
        json::emit(&build_result(&item, false));
        return;
    }

    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(false)),
        ("error", Json::Str("Lyrics not found for this track".into())),
        ("trackName", Json::Str(title)),
        ("artistName", Json::Str(artist)),
    ]));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cleans_youtube_titles() {
        assert_eq!(
            clean_title("Idol (Official Music Video) [4K] - YouTube"),
            "Idol"
        );
        assert_eq!(clean_artist("YOASOBI - Topic"), "YOASOBI");
        let split = split_youtube_title("YOASOBI - Idol (Official Music Video)").unwrap();
        assert_eq!(split.0, "YOASOBI");
        assert_eq!(split.1, "Idol");
    }

    #[test]
    fn parses_synced_lrc_and_multi_tags() {
        let sample = "[ti:Test]\n[00:12.34]First line\n[00:05.5][00:25.100]Chorus\n";
        let lines = parse_lrc(sample);
        assert_eq!(lines.len(), 3);
        assert_eq!(lines[0], (5500, "Chorus".to_string()));
        assert_eq!(lines[1], (12340, "First line".to_string()));
        assert_eq!(lines[2], (25100, "Chorus".to_string()));
    }

    #[test]
    fn parses_shazam_recognition_payload() {
        let sample = r#"{
            "matches":[{"offset":41.5}],
            "track":{
                "title":"Idol",
                "subtitle":"YOASOBI",
                "images":{"coverarthq":"https://example.com/art.jpg"},
                "sections":[
                    {"type":"SONG","metadata":[{"title":"Album","text":"THE BOOK 3"}]},
                    {"type":"LYRICS","text":["Line 1","Line 2"]}
                ]
            }
        }"#;
        let out = parse_shazam_json(sample, 6.2, "system").unwrap();
        assert_eq!(out.get("title").and_then(|v| v.as_str()), Some("Idol"));
        assert_eq!(out.get("artist").and_then(|v| v.as_str()), Some("YOASOBI"));
        assert_eq!(out.get("album").and_then(|v| v.as_str()), Some("THE BOOK 3"));
        assert_eq!(
            out.get("coverUrl").and_then(|v| v.as_str()),
            Some("https://example.com/art.jpg")
        );
        assert_eq!(
            out.get("shazamLyrics").and_then(|v| v.as_str()),
            Some("Line 1\nLine 2")
        );
        assert_eq!(out.get("offsetSec").and_then(|v| v.as_f64()), Some(47.7));
    }
}
