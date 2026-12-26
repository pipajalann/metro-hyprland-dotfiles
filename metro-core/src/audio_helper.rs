use crate::json::{self, Json};
use crate::sys;
use std::thread;

fn parse_json_list(cmd: &str, args: &[&str]) -> Vec<Json> {
    let res = sys::run_cmd(cmd, args, None, 4000);
    if res.stdout.trim().is_empty() {
        return Vec::new();
    }
    match json::parse(&res.stdout) {
        Ok(Json::Array(arr)) => arr,
        _ => Vec::new(),
    }
}

fn extract_vol_percent(vol_obj: Option<&Json>) -> i64 {
    let pairs = match vol_obj {
        Some(Json::Object(p)) => p,
        _ => return 100,
    };
    let mut sum = 0i64;
    let mut cnt = 0i64;
    for (_ch, val) in pairs {
        if let Some(vp) = val.get("value_percent").and_then(|v| v.as_str()) {
            let digits: String = vp.chars().skip_while(|c| !c.is_ascii_digit()).take_while(|c| c.is_ascii_digit()).collect();
            if let Ok(n) = digits.parse::<i64>() {
                sum += n;
                cnt += 1;
            }
        }
    }
    if cnt == 0 {
        return 100;
    }
    ((sum as f64 / cnt as f64).round() as i64).clamp(0, 100)
}

fn parse_devices(raw_list: Vec<Json>, default_name: &str, exclude_monitor: bool) -> Vec<Json> {
    let mut out = Vec::new();
    for it in raw_list {
        let name = it.get("name").and_then(|v| v.as_str()).unwrap_or("").to_string();
        if name.is_empty() {
            continue;
        }
        if exclude_monitor && name.contains(".monitor") {
            continue;
        }
        let desc = it
            .get("description")
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
            .unwrap_or(&name)
            .to_string();
        let idx = it.get("index").and_then(|v| v.as_i64()).unwrap_or(-1);
        let muted = it.get("mute").and_then(|v| v.as_bool()).unwrap_or(false);
        let active = name == default_name;
        out.push(Json::obj(vec![
            ("index", Json::Int(idx)),
            ("name", Json::Str(name)),
            ("desc", Json::Str(desc)),
            ("active", Json::Bool(active)),
            ("muted", Json::Bool(muted)),
        ]));
    }
    out
}

fn parse_apps(raw_list: Vec<Json>) -> Vec<Json> {
    let mut entries: Vec<(u8, String, i64, Json)> = Vec::new();
    for it in raw_list {
        let props = it.get("properties");
        let prop_str = |k: &str| -> &str {
            props
                .and_then(|p| p.get(k))
                .and_then(|v| v.as_str())
                .unwrap_or("")
        };
        if prop_str("media.role").eq_ignore_ascii_case("event") {
            continue;
        }
        let app = [
            prop_str("application.name"),
            prop_str("application.process.binary"),
            prop_str("media.name"),
        ]
        .into_iter()
        .find(|s| !s.trim().is_empty())
        .unwrap_or("Application")
        .trim()
        .to_string();

        let app_low = app.to_lowercase();
        if app_low == "speech dispatcher" || app_low == "speech-dispatcher-dummy" {
            continue;
        }

        let mut media = prop_str("media.name").trim().to_string();
        let m_low = media.to_lowercase();
        if m_low == app_low
            || matches!(
                m_low.as_str(),
                "audiostream" | "playback" | "audio stream" | "output"
            )
        {
            media.clear();
        }

        let icon = [
            prop_str("application.icon_name"),
            prop_str("application.process.binary"),
        ]
        .into_iter()
        .find(|s| !s.trim().is_empty())
        .map(|s| s.trim().to_string())
        .unwrap_or_else(|| app_low.clone());

        let id = it.get("index").and_then(|v| v.as_i64()).unwrap_or(-1);
        let pct = extract_vol_percent(it.get("volume"));
        let muted = it.get("mute").and_then(|v| v.as_bool()).unwrap_or(false);
        let corked = it.get("corked").and_then(|v| v.as_bool()).unwrap_or(false);
        let sink_idx = it.get("sink").and_then(|v| v.as_i64()).unwrap_or(-1);

        let obj = Json::obj(vec![
            ("id", Json::Int(id)),
            ("app", Json::Str(app)),
            ("media", Json::Str(media)),
            ("icon", Json::Str(icon)),
            ("percent", Json::Int(pct)),
            ("muted", Json::Bool(muted)),
            ("corked", Json::Bool(corked)),
            ("sinkIndex", Json::Int(sink_idx)),
        ]);
        entries.push((if corked { 1 } else { 0 }, app_low, id, obj));
    }

    entries.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)).then_with(|| a.2.cmp(&b.2)));
    entries.into_iter().map(|e| e.3).collect()
}

fn cmd_list() {
    let h_sink = thread::spawn(|| sys::run_cmd("pactl", &["get-default-sink"], None, 3000).stdout.trim().to_string());
    let h_src = thread::spawn(|| sys::run_cmd("pactl", &["get-default-source"], None, 3000).stdout.trim().to_string());
    let h_sinks = thread::spawn(|| parse_json_list("pactl", &["-f", "json", "list", "sinks"]));
    let h_srcs = thread::spawn(|| parse_json_list("pactl", &["-f", "json", "list", "sources"]));
    let h_apps = thread::spawn(|| parse_json_list("pactl", &["-f", "json", "list", "sink-inputs"]));
    let wv = sys::run_cmd("wpctl", &["get-volume", "@DEFAULT_AUDIO_SOURCE@"], None, 3000).stdout;

    let def_sink = h_sink.join().unwrap_or_default();
    let def_src = h_src.join().unwrap_or_default();
    let sinks = parse_devices(h_sinks.join().unwrap_or_default(), &def_sink, false);
    let sources = parse_devices(h_srcs.join().unwrap_or_default(), &def_src, true);
    let apps = parse_apps(h_apps.join().unwrap_or_default());

    let wv_t = wv.trim();
    let mic_muted = wv_t.contains("[MUTED]");
    let mut mic_vol = 100i64;
    for part in wv_t.split_whitespace() {
        if let Ok(f) = part.parse::<f64>() {
            mic_vol = (f * 100.0).round() as i64;
            break;
        }
    }

    json::emit(&Json::obj(vec![
        ("sinks", Json::Array(sinks)),
        ("sources", Json::Array(sources)),
        ("apps", Json::Array(apps)),
        ("micMuted", Json::Bool(mic_muted)),
        ("micPercent", Json::Int(mic_vol)),
    ]));
}

fn cmd_set_sink(name: &str) {
    let _ = sys::run_cmd("pactl", &["set-default-sink", name], None, 3000);
    let res = sys::run_cmd("pactl", &["list", "short", "sink-inputs"], None, 3000);
    for line in res.stdout.lines() {
        if let Some(id) = line.split_whitespace().next() {
            let _ = sys::run_cmd("pactl", &["move-sink-input", id, name], None, 3000);
        }
    }
}

pub fn run(args: &[String]) {
    let action = args.first().map(|s| s.as_str()).unwrap_or("list");
    let a1 = args.get(1).map(|s| s.as_str()).unwrap_or("");
    let a2 = args.get(2).map(|s| s.as_str()).unwrap_or("");

    match action {
        "list" => cmd_list(),
        "set-sink" if !a1.is_empty() => cmd_set_sink(a1),
        "set-source" if !a1.is_empty() => {
            let _ = sys::run_cmd("pactl", &["set-default-source", a1], None, 3000);
        }
        "toggle-mic" => {
            let _ = sys::run_cmd("wpctl", &["set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"], None, 3000);
        }
        "set-mic-vol" if !a1.is_empty() => {
            let _ = sys::run_cmd("wpctl", &["set-volume", "@DEFAULT_AUDIO_SOURCE@", a1], None, 3000);
        }
        "set-app-vol" if !a1.is_empty() && !a2.is_empty() => {
            let _ = sys::run_cmd("pactl", &["set-sink-input-volume", a1, a2], None, 3000);
        }
        "toggle-app-mute" if !a1.is_empty() => {
            let _ = sys::run_cmd("pactl", &["set-sink-input-mute", a1, "toggle"], None, 3000);
        }
        "move-app" if !a1.is_empty() && !a2.is_empty() => {
            let _ = sys::run_cmd("pactl", &["move-sink-input", a1, a2], None, 3000);
        }
        _ => {}
    }
}
