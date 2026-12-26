use crate::json::{self, Json};
use crate::sys;
use std::thread;
use std::time::Duration;

fn get_monitors() -> Vec<Json> {
    let res = sys::run_cmd("hyprctl", &["monitors", "all", "-j"], None, 4000);
    if res.code != 0 || res.stdout.trim().is_empty() {
        return Vec::new();
    }
    match json::parse(&res.stdout) {
        Ok(Json::Array(arr)) => arr,
        _ => Vec::new(),
    }
}

fn classify_monitors(mons: &[Json]) -> (Option<&Json>, Vec<&Json>) {
    let mut internal: Option<&Json> = None;
    let mut externals: Vec<&Json> = Vec::new();
    for m in mons {
        let name = m.get("name").and_then(|v| v.as_str()).unwrap_or("");
        if name.is_empty() {
            continue;
        }
        if name.starts_with("eDP") {
            internal = Some(m);
        } else {
            externals.push(m);
        }
    }
    if internal.is_none() && !mons.is_empty() {
        internal = Some(&mons[0]);
        externals = mons[1..].iter().collect();
    }
    (internal, externals)
}

fn detect_mode(internal: Option<&Json>, externals: &[&Json]) -> &'static str {
    if externals.is_empty() {
        return "laptop";
    }
    let ext = externals[0];
    let ext_disabled = ext.get("disabled").and_then(|v| v.as_bool()).unwrap_or(false);
    let int_disabled = internal
        .and_then(|i| i.get("disabled"))
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    if ext_disabled {
        return "laptop";
    }
    if int_disabled {
        return "external";
    }
    let mirror_of = ext
        .get("mirrorOf")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_lowercase();
    if !mirror_of.is_empty() && mirror_of != "none" {
        return "mirror";
    }
    let ext_x = ext.get("x").and_then(|v| v.as_i64()).unwrap_or(0);
    let int_x = internal
        .and_then(|i| i.get("x"))
        .and_then(|v| v.as_i64())
        .unwrap_or(0);
    if ext_x < int_x {
        "extend-left"
    } else {
        "extend-right"
    }
}

fn get_audio_options() -> (Vec<Json>, bool) {
    let r_def = sys::run_cmd("pactl", &["get-default-sink"], None, 2000);
    let default_sink = if r_def.code == 0 {
        r_def.stdout.trim().to_string()
    } else {
        String::new()
    };

    let r = sys::run_cmd("pactl", &["list", "sinks"], None, 3000);
    if r.code != 0 || r.stdout.is_empty() {
        return (Vec::new(), false);
    }

    struct SinkTmp {
        name: String,
        desc: String,
        is_hdmi: bool,
        active: bool,
    }

    let mut raw_sinks: Vec<SinkTmp> = Vec::new();
    let mut cur: Option<SinkTmp> = None;

    for raw in r.stdout.lines() {
        let ln = raw.trim();
        if ln.starts_with("Sink #") {
            if let Some(c) = cur.take() {
                if !c.name.is_empty() {
                    raw_sinks.push(c);
                }
            }
            cur = Some(SinkTmp {
                name: String::new(),
                desc: String::new(),
                is_hdmi: false,
                active: false,
            });
        } else if let Some(ref mut c) = cur {
            if let Some(nm) = ln.strip_prefix("Name:") {
                let nm = nm.trim().to_string();
                let low = nm.to_lowercase();
                if low.contains("hdmi") || low.contains("displayport") {
                    c.is_hdmi = true;
                }
                c.active = nm == default_sink;
                c.name = nm;
            } else if let Some(desc) = ln.strip_prefix("Description:") {
                let desc = desc.trim().to_string();
                let low = desc.to_lowercase();
                if low.contains("hdmi") || low.contains("displayport") {
                    c.is_hdmi = true;
                }
                c.desc = desc;
            }
        }
    }
    if let Some(c) = cur.take() {
        if !c.name.is_empty() {
            raw_sinks.push(c);
        }
    }

    let has_hdmi = raw_sinks.iter().any(|s| s.is_hdmi);
    let out: Vec<Json> = raw_sinks
        .into_iter()
        .map(|s| {
            let low = format!("{} {}", s.name, s.desc).to_lowercase();
            let short_label = if s.is_hdmi {
                "HDMI / Projector".to_string()
            } else if low.contains("bluez") {
                if s.desc.is_empty() {
                    "Bluetooth".to_string()
                } else {
                    s.desc.clone()
                }
            } else if low.contains("analog") || low.contains("built-in") || low.contains("speaker") {
                "Laptop Speakers".to_string()
            } else if !s.desc.is_empty() {
                s.desc.clone()
            } else {
                s.name.clone()
            };
            Json::obj(vec![
                ("name", Json::Str(s.name)),
                ("desc", Json::Str(s.desc)),
                ("isHdmi", Json::Bool(s.is_hdmi)),
                ("active", Json::Bool(s.active)),
                ("shortLabel", Json::Str(short_label)),
            ])
        })
        .collect();
    (out, has_hdmi)
}

fn fmt_mon(m: Option<&Json>) -> Json {
    let m = match m {
        Some(v) => v,
        None => return Json::Null,
    };
    let w = m.get("width").and_then(|v| v.as_i64()).unwrap_or(0);
    let h = m.get("height").and_then(|v| v.as_i64()).unwrap_or(0);
    let hz = m
        .get("refreshRate")
        .and_then(|v| v.as_f64())
        .unwrap_or(60.0)
        .round() as i64;
    let name = m.get("name").and_then(|v| v.as_str()).unwrap_or("");
    let desc = m
        .get("description")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .or_else(|| m.get("model").and_then(|v| v.as_str()).filter(|s| !s.is_empty()))
        .unwrap_or(name);
    let res = if w > 0 {
        format!("{}x{}@{}Hz", w, h, hz)
    } else {
        String::new()
    };
    Json::obj(vec![
        ("name", Json::Str(name.to_string())),
        ("desc", Json::Str(desc.to_string())),
        ("res", Json::Str(res)),
        (
            "disabled",
            Json::Bool(m.get("disabled").and_then(|v| v.as_bool()).unwrap_or(false)),
        ),
        (
            "mirrorOf",
            Json::Str(
                m.get("mirrorOf")
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
                    .unwrap_or("none")
                    .to_string(),
            ),
        ),
    ])
}

fn cmd_status() {
    let mons = get_monitors();
    let (internal, externals) = classify_monitors(&mons);
    let mode = detect_mode(internal, &externals);
    let (sinks, has_hdmi_audio) = get_audio_options();

    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("hasExternal", Json::Bool(!externals.is_empty())),
        ("mode", Json::Str(mode.to_string())),
        ("internal", fmt_mon(internal)),
        (
            "externals",
            Json::Array(externals.iter().map(|e| fmt_mon(Some(e))).collect()),
        ),
        ("sinks", Json::Array(sinks)),
        ("hasHdmiAudio", Json::Bool(has_hdmi_audio)),
    ]));
}

fn set_monitor(
    output: &str,
    mode: Option<&str>,
    position: Option<&str>,
    scale: Option<i32>,
    mirror: Option<&str>,
    disabled: bool,
) -> Result<(), String> {
    let mut fields = vec![format!(
        "output = {}",
        Json::Str(output.to_string()).to_string_compact()
    )];
    if disabled {
        fields.push("disabled = true".to_string());
    } else {
        if let Some(m) = mode {
            fields.push(format!("mode = {}", Json::Str(m.to_string()).to_string_compact()));
        }
        if let Some(p) = position {
            fields.push(format!(
                "position = {}",
                Json::Str(p.to_string()).to_string_compact()
            ));
        }
        if let Some(s) = scale {
            fields.push(format!("scale = {}", s));
        }
        if let Some(mir) = mirror {
            fields.push(format!(
                "mirror = {}",
                Json::Str(mir.to_string()).to_string_compact()
            ));
        }
    }
    let lua = format!("hl.monitor({{ {} }})", fields.join(", "));
    let res = sys::run_cmd("hyprctl", &["eval", &lua], None, 4000);
    if res.code == 0 && res.stdout.trim() == "ok" {
        Ok(())
    } else {
        let msg = if !res.stderr.trim().is_empty() {
            res.stderr.trim().to_string()
        } else {
            res.stdout.trim().to_string()
        };
        Err(msg)
    }
}

fn cmd_apply(mode: &str, target_ext: &str) {
    let mons = get_monitors();
    let (internal, externals) = classify_monitors(&mons);
    let int_name = internal
        .and_then(|i| i.get("name"))
        .and_then(|v| v.as_str())
        .unwrap_or("eDP-1");

    let ext = if !target_ext.is_empty() {
        externals
            .iter()
            .copied()
            .find(|e| e.get("name").and_then(|v| v.as_str()) == Some(target_ext))
            .or_else(|| externals.first().copied())
    } else {
        externals.first().copied()
    };

    if mode == "laptop" {
        let _ = set_monitor(int_name, Some("preferred"), Some("0x0"), Some(1), None, false);
        thread::sleep(Duration::from_millis(120));
        for e in &externals {
            if let Some(ename) = e.get("name").and_then(|v| v.as_str()) {
                if !ename.is_empty() {
                    let _ = set_monitor(ename, None, None, None, None, true);
                }
            }
        }
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("mode", Json::Str("laptop".into())),
            ("message", Json::Str("Laptop screen only".into())),
        ]));
        return;
    }

    let ext_name = match ext.and_then(|e| e.get("name")).and_then(|v| v.as_str()) {
        Some(n) if !n.is_empty() => n,
        _ => {
            let _ = set_monitor(int_name, Some("preferred"), Some("0x0"), Some(1), None, false);
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("mode", Json::Str("laptop".into())),
                (
                    "message",
                    Json::Str("No external HDMI / DisplayPort connected".into()),
                ),
            ]));
            return;
        }
    };

    match mode {
        "mirror" => {
            let _ = set_monitor(int_name, Some("preferred"), Some("0x0"), Some(1), None, false);
            thread::sleep(Duration::from_millis(100));
            match set_monitor(ext_name, Some("preferred"), Some("auto"), Some(1), Some(int_name), false) {
                Ok(()) => json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("mode", Json::Str("mirror".into())),
                    ("message", Json::Str(format!("Duplicate (Mirror) on {}", ext_name))),
                ])),
                Err(e) => json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("message", Json::Str(if e.is_empty() { "Failed to set mirror mode".into() } else { e })),
                ])),
            }
        }
        "extend-right" => {
            let _ = set_monitor(int_name, Some("preferred"), Some("0x0"), Some(1), None, false);
            thread::sleep(Duration::from_millis(100));
            match set_monitor(ext_name, Some("preferred"), Some("auto-right"), Some(1), None, false) {
                Ok(()) => json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("mode", Json::Str("extend-right".into())),
                    ("message", Json::Str(format!("Extend Right ({})", ext_name))),
                ])),
                Err(e) => json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("message", Json::Str(if e.is_empty() { "Failed to extend display".into() } else { e })),
                ])),
            }
        }
        "extend-left" => {
            let _ = set_monitor(int_name, Some("preferred"), Some("0x0"), Some(1), None, false);
            thread::sleep(Duration::from_millis(100));
            match set_monitor(ext_name, Some("preferred"), Some("auto-left"), Some(1), None, false) {
                Ok(()) => json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(true)),
                    ("mode", Json::Str("extend-left".into())),
                    ("message", Json::Str(format!("Extend Left ({})", ext_name))),
                ])),
                Err(e) => json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("message", Json::Str(if e.is_empty() { "Failed to extend display".into() } else { e })),
                ])),
            }
        }
        "external" => {
            if let Err(e) = set_monitor(ext_name, Some("preferred"), Some("0x0"), Some(1), None, false) {
                json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("message", Json::Str(if e.is_empty() { "Failed to activate external display".into() } else { e })),
                ]));
                return;
            }
            thread::sleep(Duration::from_millis(180));
            let _ = set_monitor(int_name, None, None, None, None, true);
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("mode", Json::Str("external".into())),
                ("message", Json::Str(format!("Second screen only ({})", ext_name))),
            ]));
        }
        _ => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str(format!("Unknown mode: {}", mode))),
            ]));
        }
    }
}

fn cmd_recover_internal() {
    let mons = get_monitors();
    let (internal, externals) = classify_monitors(&mons);
    let int_name = internal
        .and_then(|i| i.get("name"))
        .and_then(|v| v.as_str())
        .unwrap_or("eDP-1");
    let is_disabled = internal
        .and_then(|i| i.get("disabled"))
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    if externals.is_empty() && is_disabled {
        match set_monitor(int_name, Some("preferred"), Some("0x0"), Some(1), None, false) {
            Ok(()) => json::emit(&Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("recovered", Json::Bool(true)),
                ("message", Json::Str("Laptop display restored".into())),
            ])),
            Err(e) => json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("recovered", Json::Bool(false)),
                ("message", Json::Str(if e.is_empty() { "Failed to restore display".into() } else { e })),
            ])),
        }
    } else {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("recovered", Json::Bool(false)),
        ]));
    }
}

fn cmd_set_audio(sink_name: &str) {
    let r = sys::run_cmd("pactl", &["set-default-sink", sink_name], None, 3000);
    if r.code == 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("message", Json::Str("Audio output switched".into())),
        ]));
    } else {
        let msg = if r.stderr.trim().is_empty() {
            "Failed to switch audio output".to_string()
        } else {
            r.stderr.trim().to_string()
        };
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str(msg)),
        ]));
    }
}

pub fn run(args: &[String]) {
    let action = args.first().map(|s| s.as_str()).unwrap_or("status");
    match action {
        "status" => cmd_status(),
        "apply" if args.len() >= 2 => {
            let ext = args.get(2).map(|s| s.as_str()).unwrap_or("");
            cmd_apply(&args[1], ext);
        }
        "recover-internal" => cmd_recover_internal(),
        "set-audio" if args.len() >= 2 => cmd_set_audio(&args[1]),
        _ => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str("Unknown command".into())),
            ]));
            std::process::exit(1);
        }
    }
}
