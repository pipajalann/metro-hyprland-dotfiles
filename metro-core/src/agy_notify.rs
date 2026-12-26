use crate::json::{self, Json};
use crate::sys;
use std::collections::HashSet;
use std::env;
use std::fs;
use std::io::{self, Read};

const LOCK_FILE: &str = "/tmp/agy-notify-last.json";
const DEDUP_MS: u128 = 1500;

fn clean_preview(text: &str, max_len: usize) -> String {
    let joined: String = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let count = joined.chars().count();
    if count > max_len {
        let mut s: String = joined.chars().take(max_len.saturating_sub(1)).collect();
        while s.ends_with(char::is_whitespace) {
            s.pop();
        }
        s.push('…');
        s
    } else {
        joined
    }
}

fn collect_ancestor_pids() -> Vec<i32> {
    let mut pids = Vec::new();
    let mut cur = std::process::id() as i32;
    let mut seen = HashSet::new();
    for _ in 0..16 {
        if cur <= 1 || !seen.insert(cur) {
            break;
        }
        pids.push(cur);
        let raw = match fs::read_to_string(format!("/proc/{}/stat", cur)) {
            Ok(s) => s,
            Err(_) => break,
        };
        let rp = match raw.rfind(')') {
            Some(i) => i,
            None => break,
        };
        cur = match raw[rp + 2..]
            .split_whitespace()
            .nth(1)
            .and_then(|s| s.parse::<i32>().ok())
        {
            Some(p) => p,
            None => break,
        };
    }
    pids
}

fn resolve_hypr_window_for_pids(ancestors: &[i32]) -> (String, i32) {
    if ancestors.is_empty() {
        return (String::new(), 0);
    }
    let anc_set: HashSet<i32> = ancestors.iter().copied().collect();
    let res = sys::run_cmd("hyprctl", &["clients", "-j"], None, 2000);
    if res.code == 0 {
        if let Ok(Json::Array(clients)) = json::parse(&res.stdout) {
            for c in clients {
                let cpid = c.get("pid").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                if anc_set.contains(&cpid) {
                    if let Some(addr) = c.get("address").and_then(|v| v.as_str()) {
                        if !addr.is_empty() {
                            return (addr.to_string(), cpid);
                        }
                    }
                }
            }
        }
    }
    (String::new(), 0)
}

fn spawn_dispatch(urgency: &str, title: &str, body: &str) {
    if env::var("AGY_NOTIFY_DRY_RUN").as_deref() == Ok("1") {
        return;
    }
    let anc = collect_ancestor_pids()
        .into_iter()
        .map(|p| p.to_string())
        .collect::<Vec<_>>()
        .join(",");
    let exe = env::current_exe().unwrap_or_else(|_| sys::home_dir().join(".local/bin/metro-core"));
    let exe_s = exe.to_string_lossy();
    sys::spawn_detached(
        &exe_s,
        &["agy-notify", "--dispatch", urgency, title, body, &anc],
    );
}

fn should_skip_dedup(title: &str) -> bool {
    let now_ms = sys::unix_millis();
    if let Ok(raw) = fs::read_to_string(LOCK_FILE) {
        if let Ok(prev) = json::parse(&raw) {
            let p_title = prev.get("title").and_then(|v| v.as_str()).unwrap_or("");
            let p_ts = prev.get("tsMs").and_then(|v| v.as_i64()).unwrap_or(0) as u128;
            if p_title == title && now_ms.saturating_sub(p_ts) < DEDUP_MS {
                return true;
            }
        }
    }
    let payload = Json::obj(vec![
        ("title", Json::Str(title.to_string())),
        ("tsMs", Json::Int(now_ms as i64)),
    ]);
    let _ = fs::write(LOCK_FILE, payload.to_string_compact());
    false
}

fn dispatch_notifications(urgency: &str, title: &str, body: &str, ancestors: &[i32]) {
    if should_skip_dedup(title) {
        return;
    }
    let (win_addr, win_pid) = resolve_hypr_window_for_pids(ancestors);

    // 1. Desktop Metro Notification
    let urg = match urgency {
        "low" | "normal" | "critical" => urgency,
        _ => "normal",
    };
    let mut owned_args: Vec<String> = vec![
        "-a".into(),
        "Antigravity".into(),
        "-i".into(),
        "utilities-terminal".into(),
        "-u".into(),
        urg.into(),
        "-h".into(),
        "string:desktop-entry:Alacritty".into(),
    ];
    if !win_addr.is_empty() {
        owned_args.push("-h".into());
        owned_args.push(format!("string:x-metro-window:{}", win_addr));
    }
    if win_pid > 0 {
        owned_args.push("-h".into());
        owned_args.push(format!("int:x-metro-pid:{}", win_pid));
    }
    if urg == "critical" {
        owned_args.push("-t".into());
        owned_args.push("25000".into());
    }
    owned_args.push(title.into());
    if !body.is_empty() {
        owned_args.push(body.into());
    }
    let refs: Vec<&str> = owned_args.iter().map(|s| s.as_str()).collect();
    let _ = sys::run_cmd("notify-send", &refs, None, 4000);

    // 2. Phone notification via KDE Connect
    let r = sys::run_cmd(
        "qdbus6",
        &[
            "org.kde.kdeconnect",
            "/modules/kdeconnect",
            "org.kde.kdeconnect.daemon.devices",
            "true",
            "true",
        ],
        None,
        3000,
    );
    if r.code == 0 {
        let msg = if body.is_empty() {
            title.to_string()
        } else {
            format!("{}: {}", title, body)
        };
        for dev_id in r.stdout.lines().map(|l| l.trim()).filter(|l| !l.is_empty()) {
            let _ = sys::run_cmd("kdeconnect-cli", &["-d", dev_id, "--ping-msg", &msg], None, 4000);
        }
    }
}

fn read_stdin_json() -> Json {
    let mut raw = String::new();
    if io::stdin().read_to_string(&mut raw).is_ok() && !raw.trim().is_empty() {
        if let Ok(v) = json::parse(&raw) {
            return v;
        }
    }
    Json::Object(Vec::new())
}

fn handle_stop(payload: &Json) {
    let reason = payload
        .get("terminationReason")
        .and_then(|v| v.as_str())
        .unwrap_or("");
    if reason != "USER_CANCELED" {
        if reason == "ERROR" {
            let err_raw = payload
                .get("error")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .unwrap_or("Stopped due to an error");
            spawn_dispatch("critical", "Antigravity — Error", &clean_preview(err_raw, 90));
        } else if matches!(
            reason,
            "MAX_INVOCATIONS" | "MAX_FORCED_INVOCATIONS" | "MAX_TOKEN_BUDGET_EXCEEDED"
        ) {
            spawn_dispatch("normal", "Antigravity — Paused", "Reached execution limit");
        } else {
            let last_in = clean_preview(
                payload
                    .get("lastUserInput")
                    .and_then(|v| v.as_str())
                    .unwrap_or(""),
                90,
            );
            let body = if last_in.is_empty() {
                "Task completed"
            } else {
                &last_in
            };
            spawn_dispatch("normal", "Antigravity — Ready", body);
        }
    }
    json::emit(&Json::obj(vec![("decision", Json::Str("stop".into()))]));
}

fn handle_pretool(payload: &Json) {
    let tc = payload.get("toolCall");
    let name = tc
        .and_then(|t| t.get("name"))
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let args = tc.and_then(|t| t.get("args"));

    if name == "ask_question" {
        let q = args
            .and_then(|a| a.get("questions"))
            .and_then(|v| v.as_array())
            .and_then(|arr| arr.first())
            .and_then(|q0| q0.get("question"))
            .and_then(|v| v.as_str())
            .unwrap_or("");
        let preview = clean_preview(q, 90);
        let body = if preview.is_empty() {
            "Please choose an option"
        } else {
            &preview
        };
        spawn_dispatch("critical", "Antigravity — Waiting for answer", body);
        json::emit(&Json::obj(vec![("decision", Json::Str("allow".into()))]));
        return;
    }

    if name == "run_command" {
        let bypass = args
            .and_then(|a| a.get("BypassSandbox"))
            .and_then(|v| v.as_bool())
            .unwrap_or(false);
        if bypass {
            let sum_raw = args
                .and_then(|a| a.get("toolSummary"))
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .or_else(|| {
                    args.and_then(|a| a.get("CommandLine"))
                        .and_then(|v| v.as_str())
                        .filter(|s| !s.is_empty())
                })
                .unwrap_or("Command needs approval");
            spawn_dispatch(
                "critical",
                "Antigravity — Needs approval",
                &clean_preview(sum_raw, 90),
            );
            json::emit(&Json::obj(vec![("decision", Json::Str("ask".into()))]));
        } else {
            json::emit(&Json::obj(vec![("decision", Json::Str("allow".into()))]));
        }
        return;
    }

    json::emit(&Json::obj(vec![("decision", Json::Str("ask".into()))]));
}

fn handle_posttool(payload: &Json) {
    let meta = payload
        .get("toolCall")
        .and_then(|t| t.get("args"))
        .and_then(|a| a.get("ArtifactMetadata"));
    if let Some(m) = meta {
        if m.get("RequestFeedback").and_then(|v| v.as_bool()) == Some(true) {
            let sum = clean_preview(
                m.get("Summary").and_then(|v| v.as_str()).unwrap_or(""),
                90,
            );
            let body = if sum.is_empty() {
                "Review and approve the plan"
            } else {
                &sum
            };
            spawn_dispatch("normal", "Antigravity — Plan ready", body);
        }
    }
    println!("{{}}");
}

pub fn run(args: &[String]) {
    let mode = args.first().map(|s| s.as_str()).unwrap_or("");
    if mode == "--dispatch" {
        let urgency = args.get(1).map(|s| s.as_str()).unwrap_or("normal");
        let title = args.get(2).map(|s| s.as_str()).unwrap_or("Antigravity");
        let body = args.get(3).map(|s| s.as_str()).unwrap_or("");
        let anc_raw = args.get(4).map(|s| s.as_str()).unwrap_or("");
        let mut ancestors: Vec<i32> = anc_raw
            .split(',')
            .filter_map(|x| x.trim().parse::<i32>().ok())
            .collect();
        if ancestors.is_empty() {
            ancestors = collect_ancestor_pids();
        }
        dispatch_notifications(urgency, title, body, &ancestors);
        return;
    }

    let payload = read_stdin_json();
    match mode {
        "stop" => handle_stop(&payload),
        "pretool" => handle_pretool(&payload),
        "posttool" => handle_posttool(&payload),
        _ => println!("{{}}"),
    }
}
