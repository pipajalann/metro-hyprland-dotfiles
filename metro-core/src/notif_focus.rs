use crate::json::{self, Json};
use crate::sys;
use std::collections::{HashMap, HashSet};
use std::fs;

fn is_terminal_class(cls: &str) -> bool {
    matches!(
        cls,
        "alacritty"
            | "kitty"
            | "foot"
            | "wezterm"
            | "org.wezfurlong.wezterm"
            | "com.mitchellh.ghostty"
            | "ghostty"
            | "konsole"
            | "gnome-terminal"
    )
}

fn is_non_window_sender(s: &str) -> bool {
    matches!(
        s,
        "system"
            | "notify-send"
            | "metro shell"
            | "metro"
            | "quickshell"
            | "networkmanager"
            | "nm-applet"
            | "power"
            | "upower"
            | "battery"
            | "udiskie"
            | "blueman"
            | "bluetooth"
            | "volume"
            | "brightness"
            | "screenshot"
            | "screenrecord"
            | "clipboard"
            | "hyprland"
    )
}

fn app_class_aliases(key: &str) -> &'static [&'static str] {
    match key {
        "zen" | "zen browser" | "zen-browser" => {
            &["zen", "zen-browser", "zen-alpha", "app.zen_browser.zen"]
        }
        "firefox" | "mozilla firefox" => &["firefox", "firefox-esr", "zen", "zen-browser"],
        "chromium" => &["chromium", "google-chrome", "brave-browser"],
        "google chrome" => &["google-chrome", "chromium"],
        "brave" => &["brave-browser", "brave"],
        "youtube" => &[
            "zen",
            "zen-browser",
            "firefox",
            "chromium",
            "google-chrome",
            "brave-browser",
        ],
        "whatsapp" => &[
            "zen",
            "zen-browser",
            "firefox",
            "chromium",
            "google-chrome",
            "brave-browser",
            "whatsapp-for-linux",
        ],
        "discord" => &["discord", "vesktop", "webcord", "armcord", "zen", "zen-browser"],
        "vesktop" => &["vesktop", "discord"],
        "telegram" | "telegram desktop" => &["org.telegram.desktop", "telegramdesktop", "telegram"],
        "spotify" => &["spotify"],
        "dolphin" => &["org.kde.dolphin", "dolphin"],
        "files" => &["org.kde.dolphin", "dolphin", "thunar", "nautilus"],
        "steam" => &["steam"],
        "visual studio code" | "code" => &["code", "code-url-handler", "codium", "vscodium"],
        "vlc" => &["vlc"],
        "mpv" => &["mpv"],
        "obs" | "obs studio" => &["com.obsproject.studio", "obs"],
        "alacritty" => &["alacritty"],
        "kitty" => &["kitty"],
        _ => &[],
    }
}

fn norm(s: &str) -> String {
    let low = s.trim().to_lowercase();
    low.strip_suffix(".desktop").unwrap_or(&low).to_string()
}

fn read_proc_ppid(pid: i32) -> i32 {
    let raw = match fs::read_to_string(format!("/proc/{}/stat", pid)) {
        Ok(s) => s,
        Err(_) => return 0,
    };
    let rp = match raw.rfind(')') {
        Some(i) => i,
        None => return 0,
    };
    raw[rp + 2..]
        .split_whitespace()
        .nth(1)
        .and_then(|s| s.parse::<i32>().ok())
        .unwrap_or(0)
}

fn ancestor_pids(start_pid: i32) -> HashSet<i32> {
    let mut chain = HashSet::new();
    let mut cur = start_pid;
    for _ in 0..16 {
        if cur <= 1 || !chain.insert(cur) {
            break;
        }
        cur = read_proc_ppid(cur);
    }
    chain
}

fn pid_has_descendant_named(root_pid: i32, targets: &[&str]) -> bool {
    if root_pid <= 1 {
        return false;
    }
    let mut children: HashMap<i32, Vec<i32>> = HashMap::new();
    let mut comms: HashMap<i32, String> = HashMap::new();

    if let Ok(rd) = fs::read_dir("/proc") {
        for entry in rd.flatten() {
            let fname = entry.file_name();
            let pid = match fname.to_str().and_then(|s| s.parse::<i32>().ok()) {
                Some(p) => p,
                None => continue,
            };
            if let Ok(raw) = fs::read_to_string(format!("/proc/{}/stat", pid)) {
                if let (Some(lp), Some(rp)) = (raw.find('('), raw.rfind(')')) {
                    if rp > lp {
                        let comm = raw[lp + 1..rp].to_lowercase();
                        if let Some(ppid) = raw[rp + 2..]
                            .split_whitespace()
                            .nth(1)
                            .and_then(|s| s.parse::<i32>().ok())
                        {
                            comms.insert(pid, comm);
                            children.entry(ppid).or_default().push(pid);
                        }
                    }
                }
            }
        }
    }

    let mut stack = children.get(&root_pid).cloned().unwrap_or_default();
    let mut visited = HashSet::new();
    visited.insert(root_pid);

    while let Some(p) = stack.pop() {
        if !visited.insert(p) {
            continue;
        }
        if let Some(c) = comms.get(&p) {
            if targets.iter().any(|t| c.contains(*t)) {
                return true;
            }
        }
        if let Ok(raw_cmd) = fs::read(format!("/proc/{}/cmdline", p)) {
            let cmd = String::from_utf8_lossy(&raw_cmd).to_lowercase();
            if targets.iter().any(|t| cmd.contains(*t)) {
                return true;
            }
        }
        if let Some(ch) = children.get(&p) {
            stack.extend(ch.iter().copied());
        }
    }
    false
}

fn focus_client(client: &Json) -> bool {
    let addr = client
        .get("address")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    if !addr.starts_with("0x") || addr.len() <= 2 || !addr[2..].bytes().all(|b| b.is_ascii_hexdigit()) {
        return false;
    }

    let ws = client.get("workspace");
    let ws_name = ws
        .and_then(|w| w.get("name"))
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let ws_id = ws.and_then(|w| w.get("id")).and_then(|v| v.as_i64()).unwrap_or(0);

    if let Some(sp) = ws_name.strip_prefix("special:") {
        let special_name: String = sp
            .chars()
            .filter(|c| c.is_ascii_alphanumeric() || *c == '_' || *c == '-')
            .collect();
        let mut already_open = false;
        let mon_res = sys::run_cmd("hyprctl", &["monitors", "-j"], None, 2000);
        if mon_res.code == 0 {
            if let Ok(Json::Array(mons)) = json::parse(&mon_res.stdout) {
                for m in mons {
                    let sw = m
                        .get("specialWorkspace")
                        .and_then(|v| v.get("name"))
                        .and_then(|v| v.as_str())
                        .unwrap_or("");
                    if sw == ws_name {
                        already_open = true;
                        break;
                    }
                }
            }
        }
        if !already_open && !special_name.is_empty() {
            let arg = format!("hl.dsp.workspace.toggle_special(\"{}\")", special_name);
            let _ = sys::run_cmd("hyprctl", &["dispatch", &arg], None, 2000);
        }
    } else if ws_id > 0 {
        let arg = format!("hl.dsp.focus({{ workspace = {} }})", ws_id);
        let _ = sys::run_cmd("hyprctl", &["dispatch", &arg], None, 2000);
    }

    let arg = format!("hl.dsp.focus({{ window = \"address:{}\" }})", addr);
    sys::run_cmd("hyprctl", &["dispatch", &arg], None, 2000).code == 0
}

fn pick_best<'a>(candidates: Vec<&'a Json>, summary: &str, body: &str) -> Option<&'a Json> {
    if candidates.is_empty() {
        return None;
    }
    if candidates.len() == 1 {
        return Some(candidates[0]);
    }
    let combined = format!("{} {}", summary, body);
    let mut hint_words = Vec::new();
    let mut cur = String::new();
    for ch in combined.chars() {
        if ch.is_ascii_alphanumeric() {
            cur.push(ch.to_ascii_lowercase());
        } else {
            if cur.len() >= 3
                && !matches!(
                    cur.as_str(),
                    "the" | "and" | "for" | "from" | "with" | "new" | "message" | "notification"
                )
            {
                hint_words.push(cur.clone());
            }
            cur.clear();
        }
    }
    if cur.len() >= 3 {
        hint_words.push(cur);
    }

    let mut scored: Vec<(i64, i64, &'a Json)> = candidates
        .into_iter()
        .map(|c| {
            let title = c
                .get("title")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .to_lowercase();
            let hits = hint_words.iter().filter(|w| title.contains(w.as_str())).count() as i64;
            let fhid = c
                .get("focusHistoryID")
                .and_then(|v| v.as_i64())
                .unwrap_or(9999);
            (-hits, fhid, c)
        })
        .collect();
    scored.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
    Some(scored[0].2)
}

enum Target<'a> {
    Window(&'a Json),
    KdeConnectFlyout,
    None,
}

fn find_target<'a>(
    clients: &'a [Json],
    app_name: &str,
    desktop_entry: &str,
    window_addr: &str,
    sender_pid: i32,
    summary: &str,
    body: &str,
) -> Target<'a> {
    let mapped: Vec<&Json> = clients
        .iter()
        .filter(|c| c.get("mapped").and_then(|v| v.as_bool()).unwrap_or(true))
        .collect();
    if mapped.is_empty() {
        return Target::None;
    }

    // 1. Explicit window address
    if !window_addr.trim().is_empty() {
        let want = window_addr.trim().to_lowercase();
        for c in &mapped {
            if c.get("address")
                .and_then(|v| v.as_str())
                .unwrap_or("")
                .trim()
                .to_lowercase()
                == want
            {
                return Target::Window(c);
            }
        }
    }

    // 2. Sender PID / ancestor PID match
    if sender_pid > 1 {
        let anc = ancestor_pids(sender_pid);
        for c in &mapped {
            let cpid = c.get("pid").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
            if anc.contains(&cpid) {
                return Target::Window(c);
            }
        }
    }

    let regular: Vec<&Json> = mapped
        .into_iter()
        .filter(|c| {
            let cls = norm(c.get("class").and_then(|v| v.as_str()).unwrap_or(""));
            let title = c.get("title").and_then(|v| v.as_str()).unwrap_or("");
            !matches!(cls.as_str(), "metro-scratchpad" | "org.quickshell" | "quickshell")
                && title != "Metro Security"
        })
        .collect();

    let app_l = norm(app_name);
    let desk_l = norm(desktop_entry);

    // 3. KDE Connect
    if app_l.contains("kdeconnect") || app_l.contains("kde connect") || desk_l.contains("kdeconnect") {
        let kc_wins: Vec<&Json> = regular
            .iter()
            .copied()
            .filter(|c| {
                let cls = norm(c.get("class").and_then(|v| v.as_str()).unwrap_or(""));
                let icls = norm(c.get("initialClass").and_then(|v| v.as_str()).unwrap_or(""));
                let title = c.get("title").and_then(|v| v.as_str()).unwrap_or("").to_lowercase();
                cls.contains("kdeconnect") || icls.contains("kdeconnect") || title.contains("kde connect")
            })
            .collect();
        if let Some(best) = pick_best(kc_wins, summary, body) {
            return Target::Window(best);
        }
        return Target::KdeConnectFlyout;
    }

    if regular.is_empty() {
        return Target::None;
    }

    // 4. Antigravity terminal targeting
    if app_l == "antigravity" || desk_l == "antigravity" {
        let terms: Vec<&Json> = regular
            .iter()
            .copied()
            .filter(|c| {
                let cls = norm(c.get("class").and_then(|v| v.as_str()).unwrap_or(""));
                let icls = norm(c.get("initialClass").and_then(|v| v.as_str()).unwrap_or(""));
                is_terminal_class(&cls) || is_terminal_class(&icls)
            })
            .collect();

        let title_hits: Vec<&Json> = terms
            .iter()
            .copied()
            .filter(|c| {
                let t = c.get("title").and_then(|v| v.as_str()).unwrap_or("").to_lowercase();
                t.contains("agy") || t.contains("antigravity")
            })
            .collect();
        if let Some(best) = pick_best(title_hits, summary, body) {
            return Target::Window(best);
        }

        let proc_hits: Vec<&Json> = terms
            .iter()
            .copied()
            .filter(|c| {
                let pid = c.get("pid").and_then(|v| v.as_i64()).unwrap_or(0) as i32;
                pid_has_descendant_named(pid, &["agy", "antigravity"])
            })
            .collect();
        if let Some(best) = pick_best(proc_hits, summary, body) {
            return Target::Window(best);
        }
        if let Some(best) = pick_best(terms, summary, body) {
            return Target::Window(best);
        }
        return Target::None;
    }

    // Skip pure system daemons
    if is_non_window_sender(&app_l) && (desk_l.is_empty() || is_non_window_sender(&desk_l)) {
        return Target::None;
    }

    // 5. Alias map
    let mut alias_classes: Vec<&str> = Vec::new();
    for key in [desk_l.as_str(), app_l.as_str()] {
        for &cls in app_class_aliases(key) {
            if !alias_classes.contains(&cls) {
                alias_classes.push(cls);
            }
        }
    }
    if !alias_classes.is_empty() {
        let hits: Vec<&Json> = regular
            .iter()
            .copied()
            .filter(|c| {
                let cls = norm(c.get("class").and_then(|v| v.as_str()).unwrap_or(""));
                let icls = norm(c.get("initialClass").and_then(|v| v.as_str()).unwrap_or(""));
                alias_classes.iter().any(|a| *a == cls || *a == icls)
            })
            .collect();
        if let Some(best) = pick_best(hits, summary, body) {
            return Target::Window(best);
        }
    }

    // 6. Direct token match
    let mut tokens: Vec<String> = Vec::new();
    for raw in [&desk_l, &app_l] {
        if raw.len() < 2 {
            continue;
        }
        tokens.push(raw.clone());
        if let Some((_, last)) = raw.rsplit_once('.') {
            if last.len() >= 3 {
                tokens.push(last.to_string());
            }
        }
    }

    let mut exact_hits = Vec::new();
    let mut partial_hits = Vec::new();
    for &c in &regular {
        let cls = norm(c.get("class").and_then(|v| v.as_str()).unwrap_or(""));
        let icls = norm(c.get("initialClass").and_then(|v| v.as_str()).unwrap_or(""));
        let title = c.get("title").and_then(|v| v.as_str()).unwrap_or("").to_lowercase();
        let ititle = c
            .get("initialTitle")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_lowercase();

        for tok in &tokens {
            if tok == &cls || tok == &icls {
                exact_hits.push(c);
                break;
            }
            if tok.len() >= 3
                && (cls.contains(tok)
                    || icls.contains(tok)
                    || title.contains(tok)
                    || ititle.contains(tok))
            {
                partial_hits.push(c);
                break;
            }
        }
    }

    if let Some(best) = pick_best(exact_hits, summary, body) {
        return Target::Window(best);
    }
    if let Some(best) = pick_best(partial_hits, summary, body) {
        return Target::Window(best);
    }
    Target::None
}

pub fn run(args: &[String]) {
    let mut app = String::new();
    let mut desktop = String::new();
    let mut window = String::new();
    let mut pid_str = String::new();
    let mut summary = String::new();
    let mut body = String::new();

    let mut i = 0;
    while i < args.len() {
        let flag = args[i].as_str();
        let val = args.get(i + 1).cloned().unwrap_or_default();
        match flag {
            "--app" => { app = val; i += 2; }
            "--desktop" => { desktop = val; i += 2; }
            "--window" => { window = val; i += 2; }
            "--pid" => { pid_str = val; i += 2; }
            "--summary" => { summary = val; i += 2; }
            "--body" => { body = val; i += 2; }
            _ => i += 1,
        }
    }

    let sender_pid = pid_str.trim().parse::<i32>().unwrap_or(0);
    let res = sys::run_cmd("hyprctl", &["clients", "-j"], None, 3000);
    let clients = match json::parse(&res.stdout) {
        Ok(Json::Array(arr)) => arr,
        _ => Vec::new(),
    };

    match find_target(&clients, &app, &desktop, &window, sender_pid, &summary, &body) {
        Target::KdeConnectFlyout => {
            json::emit(&Json::obj(vec![
                ("focused", Json::Bool(true)),
                ("action", Json::Str("kdeconnect".into())),
            ]));
        }
        Target::Window(c) => {
            let ok = focus_client(c);
            json::emit(&Json::obj(vec![
                ("focused", Json::Bool(ok)),
                ("action", Json::Str(if ok { "focused" } else { "none" }.into())),
                (
                    "address",
                    Json::Str(c.get("address").and_then(|v| v.as_str()).unwrap_or("").into()),
                ),
                (
                    "class",
                    Json::Str(c.get("class").and_then(|v| v.as_str()).unwrap_or("").into()),
                ),
                (
                    "title",
                    Json::Str(c.get("title").and_then(|v| v.as_str()).unwrap_or("").into()),
                ),
            ]));
        }
        Target::None => {
            json::emit(&Json::obj(vec![
                ("focused", Json::Bool(false)),
                ("action", Json::Str("none".into())),
            ]));
        }
    }
}
