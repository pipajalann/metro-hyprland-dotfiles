use crate::json::{self, Json};
use crate::sys;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::io::AsRawFd;
use std::path::PathBuf;

const MAX_NOTES: usize = 60;
const MAX_BODY_CHARS: usize = 32_000;

fn notes_dir() -> PathBuf {
    sys::home_dir().join(".local/share/metro-notes")
}

fn notes_file() -> PathBuf {
    notes_dir().join("notes.json")
}

fn lock_file() -> PathBuf {
    notes_dir().join(".lock")
}

fn with_lock<F: FnOnce()>(f: F) {
    let dir = notes_dir();
    let _ = fs::create_dir_all(&dir);
    let _ = fs::set_permissions(&dir, fs::Permissions::from_mode(0o700));
    let lf = OpenOptions::new()
        .create(true)
        .truncate(false)
        .read(true)
        .write(true)
        .mode(0o600)
        .open(lock_file());
    if let Ok(file) = lf {
        let fd = file.as_raw_fd();
        let _ = sys::flock_exclusive(fd);
        f();
        sys::flock_unlock(fd);
    } else {
        f();
    }
}

fn default_notes() -> Vec<Json> {
    let now = sys::local_hhmm();
    vec![Json::obj(vec![
        ("id", Json::Str(sys::unix_millis().to_string())),
        ("title", Json::Str("Quick Note".to_string())),
        (
            "body",
            Json::Str(
                "- [ ] Welcome to Metro Quick Notes\n- [ ] Click checkboxes or type freely (auto-saved)\n"
                    .to_string(),
            ),
        ),
        ("pinned", Json::Bool(false)),
        ("updated", Json::Str(now)),
    ])]
}

fn load_notes() -> Vec<Json> {
    let p = notes_file();
    if !p.is_file() {
        return Vec::new();
    }
    let raw = match fs::read_to_string(&p) {
        Ok(s) => s,
        Err(_) => return Vec::new(),
    };
    match json::parse(&raw) {
        Ok(Json::Array(arr)) => arr
            .into_iter()
            .filter(|v| matches!(v, Json::Object(_)))
            .collect(),
        _ => Vec::new(),
    }
}

fn sort_notes(notes: &mut [Json]) {
    notes.sort_by(|a, b| {
        let pa = a.get("pinned").and_then(|v| v.as_bool()).unwrap_or(false);
        let pb = b.get("pinned").and_then(|v| v.as_bool()).unwrap_or(false);
        pb.cmp(&pa).then_with(|| {
            let ta = a.get("updatedMs").and_then(|v| v.as_i64()).unwrap_or(0);
            let tb = b.get("updatedMs").and_then(|v| v.as_i64()).unwrap_or(0);
            tb.cmp(&ta)
        })
    });
}

fn save_notes(notes: &[Json]) {
    let dir = notes_dir();
    let _ = fs::create_dir_all(&dir);
    let tmp = dir.join(format!("notes.json.tmp.{}", std::process::id()));
    let payload = Json::Array(notes.to_vec()).to_string_compact();
    if let Ok(mut f) = OpenOptions::new()
        .create(true)
        .truncate(true)
        .write(true)
        .mode(0o600)
        .open(&tmp)
    {
        if f.write_all(payload.as_bytes()).is_ok() {
            let _ = f.sync_all();
            let _ = fs::rename(&tmp, notes_file());
        } else {
            let _ = fs::remove_file(&tmp);
        }
    }
}

fn read_stdin_string() -> String {
    let mut s = String::new();
    let _ = io::stdin().read_to_string(&mut s);
    s
}

fn trunc_chars(s: &str, max_c: usize) -> String {
    if s.chars().count() <= max_c {
        s.to_string()
    } else {
        s.chars().take(max_c).collect()
    }
}

fn print_notes(notes: &[Json]) {
    println!("{}", Json::Array(notes.to_vec()).to_string_compact());
}

fn cmd_list() {
    with_lock(|| {
        let mut notes = load_notes();
        if notes.is_empty() {
            notes = default_notes();
            save_notes(&notes);
        }
        sort_notes(&mut notes);
        print_notes(&notes);
    });
}

fn cmd_save() {
    let raw = read_stdin_string();
    let parsed = match json::parse(&raw) {
        Ok(v) => v,
        Err(_) => {
            println!("{{\"ok\":false,\"error\":\"Invalid JSON\"}}");
            return;
        }
    };
    let req_id = parsed
        .get("id")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    let title = trunc_chars(
        parsed
            .get("title")
            .and_then(|v| v.as_str())
            .unwrap_or("Untitled")
            .trim(),
        120,
    );
    let body = trunc_chars(
        parsed.get("body").and_then(|v| v.as_str()).unwrap_or(""),
        MAX_BODY_CHARS,
    );
    let pinned_opt = parsed.get("pinned").and_then(|v| v.as_bool());
    let now_ms = sys::unix_millis() as i64;
    let now_hhmm = sys::local_hhmm();

    with_lock(|| {
        let mut notes = load_notes();
        let id = if req_id.is_empty() {
            now_ms.to_string()
        } else {
            req_id
        };
        let final_title = if title.is_empty() {
            "Untitled".to_string()
        } else {
            title
        };
        let mut found = false;
        for n in &mut notes {
            if n.get("id").and_then(|v| v.as_str()) == Some(id.as_str()) {
                let prev_pin = n.get("pinned").and_then(|v| v.as_bool()).unwrap_or(false);
                n.set("title", Json::Str(final_title.clone()));
                n.set("body", Json::Str(body.clone()));
                n.set("pinned", Json::Bool(pinned_opt.unwrap_or(prev_pin)));
                n.set("updated", Json::Str(now_hhmm.clone()));
                n.set("updatedMs", Json::Int(now_ms));
                found = true;
                break;
            }
        }
        if !found {
            notes.insert(
                0,
                Json::obj(vec![
                    ("id", Json::Str(id.clone())),
                    ("title", Json::Str(final_title)),
                    ("body", Json::Str(body)),
                    ("pinned", Json::Bool(pinned_opt.unwrap_or(false))),
                    ("updated", Json::Str(now_hhmm)),
                    ("updatedMs", Json::Int(now_ms)),
                ]),
            );
            if notes.len() > MAX_NOTES {
                notes.truncate(MAX_NOTES);
            }
        }
        sort_notes(&mut notes);
        save_notes(&notes);
        let out = Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("id", Json::Str(id)),
            ("notes", Json::Array(notes)),
        ]);
        println!("{}", out.to_string_compact());
    });
}

fn cmd_delete(id: &str) {
    with_lock(|| {
        let mut notes = load_notes();
        notes.retain(|n| n.get("id").and_then(|v| v.as_str()) != Some(id));
        if notes.is_empty() {
            notes = default_notes();
        }
        sort_notes(&mut notes);
        save_notes(&notes);
        let out = Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("notes", Json::Array(notes)),
        ]);
        println!("{}", out.to_string_compact());
    });
}

fn cmd_toggle_pin(id: &str) {
    with_lock(|| {
        let mut notes = load_notes();
        for n in &mut notes {
            if n.get("id").and_then(|v| v.as_str()) == Some(id) {
                let prev = n.get("pinned").and_then(|v| v.as_bool()).unwrap_or(false);
                n.set("pinned", Json::Bool(!prev));
                break;
            }
        }
        sort_notes(&mut notes);
        save_notes(&notes);
        let out = Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("notes", Json::Array(notes)),
        ]);
        println!("{}", out.to_string_compact());
    });
}

fn cmd_append(title_arg: &str) {
    let text = read_stdin_string();
    let clean = text.trim();
    if clean.is_empty() {
        println!("{{\"ok\":false,\"error\":\"Empty text\"}}");
        return;
    }
    let now_ms = sys::unix_millis() as i64;
    let now_hhmm = sys::local_hhmm();
    let title = if title_arg.trim().is_empty() {
        let first_line = clean.lines().next().unwrap_or("Saved Snippet").trim();
        trunc_chars(first_line, 36)
    } else {
        trunc_chars(title_arg.trim(), 60)
    };

    with_lock(|| {
        let mut notes = load_notes();
        let id = now_ms.to_string();
        notes.insert(
            0,
            Json::obj(vec![
                ("id", Json::Str(id.clone())),
                ("title", Json::Str(title)),
                ("body", Json::Str(trunc_chars(clean, MAX_BODY_CHARS))),
                ("pinned", Json::Bool(false)),
                ("updated", Json::Str(now_hhmm)),
                ("updatedMs", Json::Int(now_ms)),
            ]),
        );
        if notes.len() > MAX_NOTES {
            notes.truncate(MAX_NOTES);
        }
        sort_notes(&mut notes);
        save_notes(&notes);
        let _ = File::open(notes_file());
        println!(
            "{}",
            Json::obj(vec![("ok", Json::Bool(true)), ("id", Json::Str(id))]).to_string_compact()
        );
    });
}

pub fn run(args: &[String]) {
    let cmd = args.first().map(|s| s.as_str()).unwrap_or("list");
    match cmd {
        "list" => cmd_list(),
        "save" => cmd_save(),
        "delete" => {
            let id = args.get(1).map(|s| s.as_str()).unwrap_or("");
            cmd_delete(id);
        }
        "toggle-pin" => {
            let id = args.get(1).map(|s| s.as_str()).unwrap_or("");
            cmd_toggle_pin(id);
        }
        "append" => {
            let title = args.get(1).map(|s| s.as_str()).unwrap_or("");
            cmd_append(title);
        }
        _ => {
            eprintln!("Usage: metro-core notes <list|save|delete <id>|toggle-pin <id>|append [title]>");
            std::process::exit(1);
        }
    }
}
