use crate::json::{self, Json};
use crate::sys;
use std::env;
use std::fs;
use std::io::{self, BufRead};
use std::os::unix::io::{FromRawFd, RawFd};
use std::path::Path;
use std::process::{Command, Stdio};
use std::sync::atomic::Ordering;
use std::time::{Duration, Instant};

const GREETD_CONFIG: &str = "/etc/greetd/config.toml";

unsafe extern "C" {
    fn dup(oldfd: i32) -> i32;
}

fn is_valid_finger(f: &str) -> bool {
    matches!(
        f,
        "left-thumb"
            | "left-index-finger"
            | "left-middle-finger"
            | "left-ring-finger"
            | "left-little-finger"
            | "right-thumb"
            | "right-index-finger"
            | "right-middle-finger"
            | "right-ring-finger"
            | "right-little-finger"
    )
}

fn get_username() -> String {
    env::var("USER")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "pipa".to_string())
}

fn read_autologin_state(user: &str) -> bool {
    let txt = match fs::read_to_string(GREETD_CONFIG) {
        Ok(s) => s,
        Err(_) => return false,
    };
    let mut in_init = false;
    for ln in txt.lines() {
        let t = ln.trim();
        if t.starts_with('[') {
            in_init = t == "[initial_session]";
            continue;
        }
        if in_init {
            if let Some(rest) = t.strip_prefix("user") {
                if let Some(after_eq) = rest.trim_start().strip_prefix('=') {
                    let val = after_eq.trim().trim_matches('"');
                    if val == user {
                        return true;
                    }
                }
            }
        }
    }
    false
}

fn strip_initial_session_block(orig: &str) -> String {
    let mut out = String::new();
    let mut in_init = false;
    for ln in orig.lines() {
        let t = ln.trim();
        if t.starts_with('[') {
            if t == "[initial_session]" {
                in_init = true;
                continue;
            } else {
                in_init = false;
            }
        }
        if !in_init {
            out.push_str(ln);
            out.push('\n');
        }
    }
    format!("{}\n", out.trim_end())
}

fn cmd_status() {
    let user = get_username();
    let mut has_device = false;
    let mut device_name = String::new();
    let mut fingers: Vec<String> = Vec::new();

    let res = sys::run_cmd("fprintd-list", &[&user], None, 5000);
    let out = format!("{}\n{}", res.stdout, res.stderr);
    let low = out.to_lowercase();
    if !low.contains("found 0 devices") && !low.contains("no devices available") {
        if low.contains("device at ")
            || low.contains("using device ")
            || low.contains("fingerprints for user")
        {
            has_device = true;
        }
    }

    for ln in out.lines() {
        let t = ln.trim();
        if let Some(pos) = t.find(" on ") {
            if t.starts_with("Fingerprints for user ") && t.ends_with(':') {
                device_name = t[pos + 4..t.len() - 1].trim().to_string();
                has_device = true;
            }
        }
        if let Some(rest) = t.strip_prefix("- #") {
            if let Some((_, fname)) = rest.split_once(':') {
                let f = fname.trim().to_string();
                if !f.is_empty() && !fingers.contains(&f) {
                    fingers.push(f);
                }
            }
        }
    }

    json::emit(&Json::obj(vec![
        ("user", Json::Str(user.clone())),
        ("hasDevice", Json::Bool(has_device)),
        ("deviceName", Json::Str(device_name)),
        ("fingers", Json::Array(fingers.into_iter().map(Json::Str).collect())),
        ("autoLogin", Json::Bool(read_autologin_state(&user))),
    ]));
}

fn cmd_delete_finger(finger: &str) {
    if !is_valid_finger(finger) {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str("Invalid finger name".into())),
        ]));
        return;
    }
    let user = get_username();
    let r = sys::run_cmd("fprintd-delete", &[&user, "-f", finger], None, 30000);
    let out = format!("{} {}", r.stdout, r.stderr).trim().to_string();
    if r.code == 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("message", Json::Str("Fingerprint removed".into())),
        ]));
    } else {
        let low = out.to_lowercase();
        let msg = if low.contains("auth") || low.contains("dismiss") {
            "Cancelled or not authorized".to_string()
        } else if !out.is_empty() {
            out
        } else {
            "Failed to remove fingerprint".to_string()
        };
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str(msg)),
        ]));
    }
}

fn cmd_delete_all() {
    let user = get_username();
    let r = sys::run_cmd("fprintd-delete", &[&user], None, 30000);
    let out = format!("{} {}", r.stdout, r.stderr).trim().to_string();
    if r.code == 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("message", Json::Str("All fingerprints removed".into())),
        ]));
    } else {
        let low = out.to_lowercase();
        let msg = if low.contains("auth") || low.contains("dismiss") {
            "Cancelled or not authorized".to_string()
        } else if !out.is_empty() {
            out
        } else {
            "Failed to remove fingerprints".to_string()
        };
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str(msg)),
        ]));
    }
}

fn spawn_on_pty(program: &str, args: &[&str]) -> Option<(RawFd, std::process::Child)> {
    let (mfd, sfd) = sys::open_pty().ok()?;
    let s_out = unsafe { dup(sfd) };
    let s_err = unsafe { dup(sfd) };
    if s_out < 0 || s_err < 0 {
        sys::close_fd(mfd);
        sys::close_fd(sfd);
        if s_out >= 0 {
            sys::close_fd(s_out);
        }
        if s_err >= 0 {
            sys::close_fd(s_err);
        }
        return None;
    }
    let child = match Command::new(program)
        .args(args)
        .env("LANG", "C")
        .env("LC_ALL", "C")
        .stdin(unsafe { Stdio::from_raw_fd(sfd) })
        .stdout(unsafe { Stdio::from_raw_fd(s_out) })
        .stderr(unsafe { Stdio::from_raw_fd(s_err) })
        .spawn()
    {
        Ok(c) => c,
        Err(_) => {
            sys::close_fd(mfd);
            return None;
        }
    };
    Some((mfd, child))
}

fn cmd_enroll(finger: &str) {
    if !is_valid_finger(finger) {
        json::emit(&Json::obj(vec![
            ("event", Json::Str("done".into())),
            ("ok", Json::Bool(false)),
            ("message", Json::Str("Invalid finger name".into())),
        ]));
        return;
    }
    sys::install_stop_handlers();
    let user = get_username();
    let (mfd, mut proc) = match spawn_on_pty("fprintd-enroll", &["-f", finger, &user]) {
        Some(x) => x,
        None => {
            json::emit(&Json::obj(vec![
                ("event", Json::Str("done".into())),
                ("ok", Json::Bool(false)),
                ("message", Json::Str("Failed to start fprintd-enroll".into())),
            ]));
            return;
        }
    };

    json::emit(&Json::obj(vec![
        ("event", Json::Str("start".into())),
        ("finger", Json::Str(finger.to_string())),
        ("stages", Json::Int(0)),
        (
            "message",
            Json::Str("Confirm password if prompted, then touch sensor".into()),
        ),
    ]));

    let mut buf = String::new();
    let mut stages = 0i64;
    let mut done_emitted = false;
    let mut watch_stdin = true;
    let mut tmp = [0u8; 1024];

    while !sys::STOP_REQUESTED.load(Ordering::SeqCst) {
        let (m_ready, in_ready) = sys::poll_two(mfd, if watch_stdin { Some(0) } else { None }, 250);

        if watch_stdin && in_ready {
            let n = sys::fd_read(0, &mut tmp[..256]);
            if n <= 0 {
                watch_stdin = false;
            } else {
                let s = String::from_utf8_lossy(&tmp[..n as usize]).to_lowercase();
                if s.contains("cancel") {
                    sys::terminate_pid(proc.id());
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("done".into())),
                        ("ok", Json::Bool(false)),
                        ("cancelled", Json::Bool(true)),
                        ("message", Json::Str("Enrollment cancelled".into())),
                    ]));
                    done_emitted = true;
                    break;
                }
            }
        }

        if m_ready {
            let n = sys::fd_read(mfd, &mut tmp);
            if n <= 0 {
                break;
            }
            buf.push_str(&String::from_utf8_lossy(&tmp[..n as usize]));
            while let Some(cut) = buf.find(|c| c == '\n' || c == '\r') {
                let ln = buf[..cut].trim().to_string();
                buf.drain(..=cut);
                if ln.is_empty() {
                    continue;
                }
                let low = ln.to_lowercase();
                if low.contains("enrolling ") {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("ready".into())),
                        ("stages", Json::Int(stages)),
                        ("message", Json::Str("Touch the fingerprint sensor now".into())),
                    ]));
                } else if low.contains("enroll-stage-passed") {
                    stages += 1;
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("stage".into())),
                        ("stages", Json::Int(stages)),
                        ("message", Json::Str(format!("Good! Lift and touch again ({})", stages))),
                    ]));
                } else if low.contains("enroll-completed") {
                    stages += 1;
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("done".into())),
                        ("ok", Json::Bool(true)),
                        ("stages", Json::Int(stages)),
                        ("message", Json::Str("Fingerprint enrolled successfully".into())),
                    ]));
                    done_emitted = true;
                } else if low.contains("enroll-finger-not-centered") {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("retry".into())),
                        ("stages", Json::Int(stages)),
                        ("message", Json::Str("Finger not centered — try again".into())),
                    ]));
                } else if low.contains("enroll-swipe-too-short") {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("retry".into())),
                        ("stages", Json::Int(stages)),
                        ("message", Json::Str("Touch a bit longer — try again".into())),
                    ]));
                } else if low.contains("enroll-remove-and-retry") {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("retry".into())),
                        ("stages", Json::Int(stages)),
                        ("message", Json::Str("Lift your finger and touch again".into())),
                    ]));
                } else if low.contains("enroll-retry-scan") {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("retry".into())),
                        ("stages", Json::Int(stages)),
                        ("message", Json::Str("Scan unclear — touch again".into())),
                    ]));
                } else if low.contains("enroll-data-full") {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("done".into())),
                        ("ok", Json::Bool(false)),
                        ("message", Json::Str("Sensor storage is full — delete an old finger first".into())),
                    ]));
                    done_emitted = true;
                } else if low.contains("enroll-failed")
                    || low.contains("enroll-unknown-error")
                    || low.contains("enroll-disconnected")
                {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("done".into())),
                        ("ok", Json::Bool(false)),
                        ("message", Json::Str("Enrollment failed — please try again".into())),
                    ]));
                    done_emitted = true;
                } else if low.contains("notauthorized")
                    || low.contains("permissiondenied")
                    || low.contains("not authorized")
                {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("done".into())),
                        ("ok", Json::Bool(false)),
                        ("message", Json::Str("Not authorized (Polkit cancelled)".into())),
                    ]));
                    done_emitted = true;
                } else if low.contains("already") && low.contains("claimed") {
                    json::emit(&Json::obj(vec![
                        ("event", Json::Str("done".into())),
                        ("ok", Json::Bool(false)),
                        ("message", Json::Str("Fingerprint sensor is currently busy".into())),
                    ]));
                    done_emitted = true;
                }
            }
        }

        if let Ok(Some(_)) = proc.try_wait() {
            if sys::poll_readable(mfd, 50) > 0 {
                continue;
            }
            break;
        }
    }

    sys::terminate_pid(proc.id());
    let _ = proc.kill();
    let status = proc.wait().ok();
    sys::close_fd(mfd);

    if !done_emitted {
        let ok = status.and_then(|s| s.code()) == Some(0);
        json::emit(&Json::obj(vec![
            ("event", Json::Str("done".into())),
            ("ok", Json::Bool(ok)),
            (
                "message",
                Json::Str(
                    if ok {
                        "Fingerprint enrolled successfully"
                    } else {
                        "Enrollment stopped or cancelled"
                    }
                    .into(),
                ),
            ),
        ]));
    }
}

fn cmd_passwd() {
    let mut raw = String::new();
    let _ = io::stdin().lock().read_line(&mut raw);
    let data = match json::parse(&raw) {
        Ok(v) => v,
        Err(_) => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str("Invalid input".into())),
            ]));
            return;
        }
    };
    let cur_pw = data.get("current").and_then(|v| v.as_str()).unwrap_or("");
    let new_pw = data.get("new").and_then(|v| v.as_str()).unwrap_or("");
    if cur_pw.is_empty() || new_pw.is_empty() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str("Current and new password are required".into())),
        ]));
        return;
    }
    if new_pw.chars().count() < 4 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str("New password must be at least 4 characters".into())),
        ]));
        return;
    }

    let (mfd, mut proc) = match spawn_on_pty("passwd", &[]) {
        Some(x) => x,
        None => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str("Failed to start passwd".into())),
            ]));
            return;
        }
    };

    let mut sent_cur = false;
    let mut sent_new = false;
    let mut sent_retype = false;
    let mut accum = String::new();
    let mut all_lines: Vec<String> = Vec::new();
    let deadline = Instant::now() + Duration::from_secs(18);
    let mut tmp = [0u8; 1024];

    while Instant::now() < deadline {
        if sys::poll_readable(mfd, 200) > 0 {
            let n = sys::fd_read(mfd, &mut tmp);
            if n <= 0 {
                break;
            }
            accum.push_str(&String::from_utf8_lossy(&tmp[..n as usize]));
            let low = accum.to_lowercase();
            if !sent_cur
                && (low.contains("current password:") || low.contains("(current) unix password:"))
            {
                sys::fd_write_all(mfd, format!("{}\n", cur_pw).as_bytes());
                sent_cur = true;
                all_lines.push(accum.trim().to_string());
                accum.clear();
            } else if sent_cur
                && !sent_new
                && low.contains("new password:")
                && !low.contains("retype")
            {
                sys::fd_write_all(mfd, format!("{}\n", new_pw).as_bytes());
                sent_new = true;
                all_lines.push(accum.trim().to_string());
                accum.clear();
            } else if sent_new
                && !sent_retype
                && (low.contains("retype new password:") || low.contains("confirm new password:"))
            {
                sys::fd_write_all(mfd, format!("{}\n", new_pw).as_bytes());
                sent_retype = true;
                all_lines.push(accum.trim().to_string());
                accum.clear();
            } else if sent_new
                && !sent_retype
                && (low.contains("bad password:")
                    || (low.contains("new password:") && !low.contains("retype")))
            {
                all_lines.push(accum.trim().to_string());
                accum.clear();
                sys::terminate_pid(proc.id());
                break;
            }
        } else if let Ok(Some(_)) = proc.try_wait() {
            break;
        }
    }

    if !accum.trim().is_empty() {
        all_lines.push(accum.trim().to_string());
    }
    sys::terminate_pid(proc.id());
    let _ = proc.kill();
    let rc = proc.wait().ok().and_then(|s| s.code()).unwrap_or(1);
    sys::close_fd(mfd);

    let full_out = all_lines.join("\n");
    let low_all = full_out.to_lowercase();
    if rc == 0 || low_all.contains("password updated successfully") {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("message", Json::Str("Password updated successfully".into())),
        ]));
        return;
    }

    let msg = if low_all.contains("authentication token manipulation error")
        || low_all.contains("authentication failure")
        || low_all.contains("incorrect")
    {
        "Current password is incorrect".to_string()
    } else if let Some(pos) = low_all.find("bad password:") {
        let detail = full_out[pos + "bad password:".len()..]
            .lines()
            .next()
            .unwrap_or("")
            .trim();
        if detail.is_empty() {
            "Password rejected by system policy".to_string()
        } else {
            detail.to_string()
        }
    } else if low_all.contains("unchanged") {
        "Password unchanged".to_string()
    } else {
        "Failed to update password".to_string()
    };
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(false)),
        ("message", Json::Str(msg)),
    ]));
}

fn cmd_autologin(mode: &str) {
    let want = matches!(mode.to_lowercase().as_str(), "on" | "true" | "1" | "enable");
    let user = get_username();
    if user.is_empty()
        || !user
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
    {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("autoLogin", Json::Bool(false)),
            ("message", Json::Str("Invalid username".into())),
        ]));
        return;
    }

    let orig = match fs::read_to_string(GREETD_CONFIG) {
        Ok(s) => s,
        Err(e) => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("autoLogin", Json::Bool(false)),
                ("message", Json::Str(format!("Cannot read greetd config: {}", e))),
            ]));
            return;
        }
    };

    let cleaned = strip_initial_session_block(&orig);
    let session_cmd = if Path::new("/etc/greetd/start-session.sh").is_file() {
        "/etc/greetd/start-session.sh"
    } else {
        "/usr/bin/start-hyprland"
    };

    let new_cfg = if want {
        format!(
            "{}\n[initial_session]\ncommand = \"{}\"\nuser = \"{}\"\n",
            cleaned, session_cmd, user
        )
    } else {
        cleaned
    };

    // Pure `pkexec tee` — zero Python needed!
    let r = sys::run_cmd(
        "pkexec",
        &["tee", GREETD_CONFIG],
        Some(new_cfg.as_bytes()),
        45000,
    );
    let actual = read_autologin_state(&user);
    if r.code == 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("autoLogin", Json::Bool(actual)),
            (
                "message",
                Json::Str(
                    if actual {
                        "Auto-login on boot enabled"
                    } else {
                        "Auto-login on boot disabled"
                    }
                    .into(),
                ),
            ),
        ]));
    } else {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("autoLogin", Json::Bool(actual)),
            ("message", Json::Str("Cancelled or not authorized".into())),
        ]));
    }
}

pub fn run(args: &[String]) {
    let sub = args
        .first()
        .map(|s| s.to_lowercase())
        .unwrap_or_else(|| "status".to_string());
    match sub.as_str() {
        "status" => cmd_status(),
        "enroll" if args.len() >= 2 => cmd_enroll(&args[1].trim().to_lowercase()),
        "delete-finger" if args.len() >= 2 => cmd_delete_finger(&args[1].trim().to_lowercase()),
        "delete-all" => cmd_delete_all(),
        "passwd" => cmd_passwd(),
        "autologin" if args.len() >= 2 => cmd_autologin(&args[1].trim().to_lowercase()),
        _ => json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("message", Json::Str("Unknown command".into())),
        ])),
    }
}
