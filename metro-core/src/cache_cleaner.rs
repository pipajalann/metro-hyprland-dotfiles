use crate::json::{self, Json};
use crate::sys;
use std::fs;
use std::path::{Path, PathBuf};

const SYSTEM_HELPER: &str = "/usr/local/bin/metro-cache-clean";
const JOURNAL_LIMIT_BYTES: i64 = 150 * 1024 * 1024;

fn parse_size_str(val_str: &str, unit_str: &str) -> i64 {
    let v = match val_str.parse::<f64>() {
        Ok(n) => n,
        Err(_) => return 0,
    };
    let mult: f64 = match unit_str.to_lowercase().as_str() {
        "b" => 1.0,
        "kib" | "k" => 1024.0,
        "kb" => 1000.0,
        "mib" | "m" => 1024.0 * 1024.0,
        "mb" => 1000.0 * 1000.0,
        "gib" | "g" => 1024.0 * 1024.0 * 1024.0,
        "gb" => 1000.0 * 1000.0 * 1000.0,
        "tib" | "t" => 1024.0 * 1024.0 * 1024.0 * 1024.0,
        "tb" => 1000.0 * 1000.0 * 1000.0 * 1000.0,
        _ => 1.0,
    };
    (v * mult).round() as i64
}

fn paccache_reclaimable() -> i64 {
    let mut total = 0i64;
    for flag in ["-dk2", "-duk0"] {
        let res = sys::run_cmd("paccache", &[flag], None, 6000);
        let combined = format!("{}\n{}", res.stdout, res.stderr);
        if let Some(pos) = combined.find("disk space saved:") {
            let rest = combined[pos + "disk space saved:".len()..].trim_start();
            let mut parts = rest.split_whitespace();
            if let (Some(val), Some(unit)) = (parts.next(), parts.next()) {
                let clean_unit: String = unit.chars().take_while(|c| c.is_ascii_alphabetic()).collect();
                total += parse_size_str(val, &clean_unit);
            }
        }
    }
    total
}

fn dir_size(path: &str) -> i64 {
    if !Path::new(path).is_dir() {
        return 0;
    }
    let res = sys::run_cmd("du", &["-sb", path], None, 5000);
    if res.code == 0 {
        res.stdout
            .split_whitespace()
            .next()
            .and_then(|s| s.parse::<i64>().ok())
            .unwrap_or(0)
    } else {
        0
    }
}

fn cache_root() -> PathBuf {
    let p = sys::home_dir().join(".cache");
    fs::canonicalize(&p).unwrap_or(p)
}

fn list_safe_aur_archives() -> Vec<PathBuf> {
    let root = cache_root();
    let mut files = Vec::new();
    for rel in ["paru/clone", "yay"] {
        let base_raw = root.join(rel);
        let base = match fs::canonicalize(&base_raw) {
            Ok(b) if b.is_dir() && b.starts_with(&root) => b,
            _ => continue,
        };
        if let Ok(rd) = fs::read_dir(&base) {
            for pkg_dir in rd.flatten() {
                if !pkg_dir.path().is_dir() {
                    continue;
                }
                if let Ok(inner) = fs::read_dir(pkg_dir.path()) {
                    for f in inner.flatten() {
                        let p = f.path();
                        let meta = match fs::symlink_metadata(&p) {
                            Ok(m) => m,
                            Err(_) => continue,
                        };
                        if meta.file_type().is_symlink() || !meta.is_file() {
                            continue;
                        }
                        let fname = f.file_name();
                        let s = fname.to_string_lossy();
                        if s.contains(".pkg.tar.") || s.ends_with(".pkg.tar") {
                            if let Ok(rp) = fs::canonicalize(&p) {
                                if rp.starts_with(&base) {
                                    files.push(rp);
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    files
}

fn walk_safe_thumbnails(dir: &Path, thumb_root: &Path, out: &mut Vec<PathBuf>) {
    let canon = match fs::canonicalize(dir) {
        Ok(c) if c == thumb_root || c.starts_with(thumb_root) => c,
        _ => return,
    };
    if let Ok(rd) = fs::read_dir(&canon) {
        for entry in rd.flatten() {
            let p = entry.path();
            let meta = match fs::symlink_metadata(&p) {
                Ok(m) => m,
                Err(_) => continue,
            };
            if meta.file_type().is_symlink() {
                continue;
            }
            if meta.is_dir() {
                walk_safe_thumbnails(&p, thumb_root, out);
            } else if meta.is_file() {
                out.push(p);
            }
        }
    }
}

fn list_safe_thumbnails() -> Vec<PathBuf> {
    let root = cache_root();
    let thumb_raw = root.join("thumbnails");
    let thumb = match fs::canonicalize(&thumb_raw) {
        Ok(t) if t.is_dir() && t.starts_with(&root) => t,
        _ => return Vec::new(),
    };
    let mut files = Vec::new();
    walk_safe_thumbnails(&thumb, &thumb, &mut files);
    files
}

fn sum_files(paths: &[PathBuf]) -> i64 {
    paths
        .iter()
        .filter_map(|p| fs::metadata(p).ok().map(|m| m.len() as i64))
        .sum()
}

fn auto_clean_enabled() -> bool {
    let res = sys::run_cmd("systemctl", &["is-enabled", "paccache.timer"], None, 3000);
    res.code == 0 && res.stdout.to_lowercase().contains("enabled")
}

fn cmd_status() {
    let pac_total = dir_size("/var/cache/pacman/pkg");
    let pac_reclaim = paccache_reclaimable();
    let jrn_total = dir_size("/var/log/journal");
    let jrn_reclaim = (jrn_total - JOURNAL_LIMIT_BYTES).max(0);
    let aur_bytes = sum_files(&list_safe_aur_archives());
    let thumb_bytes = sum_files(&list_safe_thumbnails());
    let total_reclaim = pac_reclaim + jrn_reclaim + aur_bytes + thumb_bytes;

    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("pacmanTotal", Json::Int(pac_total)),
        ("pacmanReclaim", Json::Int(pac_reclaim)),
        ("journalTotal", Json::Int(jrn_total)),
        ("journalReclaim", Json::Int(jrn_reclaim)),
        ("aurReclaim", Json::Int(aur_bytes)),
        ("thumbReclaim", Json::Int(thumb_bytes)),
        ("totalReclaim", Json::Int(total_reclaim)),
        ("autoEnabled", Json::Bool(auto_clean_enabled())),
    ]));
}

fn clean_user_caches() -> (i64, i64) {
    let mut freed_aur = 0i64;
    for p in list_safe_aur_archives() {
        let sz = fs::metadata(&p).map(|m| m.len() as i64).unwrap_or(0);
        if fs::remove_file(&p).is_ok() {
            freed_aur += sz;
        }
    }
    let mut freed_thumb = 0i64;
    for p in list_safe_thumbnails() {
        let sz = fs::metadata(&p).map(|m| m.len() as i64).unwrap_or(0);
        if fs::remove_file(&p).is_ok() {
            freed_thumb += sz;
        }
    }
    (freed_aur, freed_thumb)
}

fn sync_user_weekly_timer(enable: bool) {
    let unit_dir = sys::home_dir().join(".config/systemd/user");
    let svc_path = unit_dir.join("metro-cache-clean.service");
    let tmr_path = unit_dir.join("metro-cache-clean.timer");
    let exe_path = std::env::current_exe()
        .unwrap_or_else(|_| sys::home_dir().join(".local/bin/metro-core"));

    if enable {
        let _ = fs::create_dir_all(&unit_dir);
        let svc = format!(
            "[Unit]\n\
             Description=Metro Safe User Cache Cleaner (thumbnails + AUR pkg archives)\n\n\
             [Service]\n\
             Type=oneshot\n\
             ExecStart={} cache-cleaner clean-user\n",
            exe_path.to_string_lossy()
        );
        let tmr = "[Unit]\n\
                   Description=Weekly Metro Safe User Cache Cleanup\n\n\
                   [Timer]\n\
                   OnCalendar=weekly\n\
                   Persistent=true\n\n\
                   [Install]\n\
                   WantedBy=timers.target\n";
        let _ = fs::write(&svc_path, svc);
        let _ = fs::write(&tmr_path, tmr);
        let _ = sys::run_cmd("systemctl", &["--user", "daemon-reload"], None, 5000);
        let _ = sys::run_cmd(
            "systemctl",
            &["--user", "enable", "--now", "metro-cache-clean.timer"],
            None,
            5000,
        );
    } else {
        let _ = sys::run_cmd(
            "systemctl",
            &["--user", "disable", "--now", "metro-cache-clean.timer"],
            None,
            5000,
        );
    }
}

fn cmd_clean_all() {
    let (freed_aur, freed_thumb) = clean_user_caches();
    let mut freed_pkg = 0i64;
    let mut freed_jrn = 0i64;
    let mut sys_cancelled = false;

    let need_sys =
        paccache_reclaimable() > 0 || dir_size("/var/log/journal") > JOURNAL_LIMIT_BYTES;
    if need_sys && Path::new(SYSTEM_HELPER).is_file() {
        let res = sys::run_cmd("pkexec", &[SYSTEM_HELPER, "clean"], None, 120000);
        if res.code == 0 && !res.stdout.trim().is_empty() {
            if let Some(last) = res.stdout.trim().lines().last() {
                if let Ok(parsed) = json::parse(last) {
                    freed_pkg = parsed.get("freedPkg").and_then(|v| v.as_i64()).unwrap_or(0);
                    freed_jrn = parsed
                        .get("freedJournal")
                        .and_then(|v| v.as_i64())
                        .unwrap_or(0);
                }
            }
        } else {
            sys_cancelled = true;
        }
    }

    let total = freed_aur + freed_thumb + freed_pkg + freed_jrn;
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("freedTotal", Json::Int(total)),
        ("freedPkg", Json::Int(freed_pkg)),
        ("freedJournal", Json::Int(freed_jrn)),
        ("freedAur", Json::Int(freed_aur)),
        ("freedThumb", Json::Int(freed_thumb)),
        ("sysCancelled", Json::Bool(sys_cancelled)),
    ]));
}

fn cmd_auto(mode: &str) {
    let enable = mode == "on";
    if !Path::new(SYSTEM_HELPER).is_file() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            (
                "message",
                Json::Str("System cleaner helper not installed".into()),
            ),
        ]));
        return;
    }
    let arg = if enable { "auto-on" } else { "auto-off" };
    let res = sys::run_cmd("pkexec", &[SYSTEM_HELPER, arg], None, 60000);
    if res.code != 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("autoEnabled", Json::Bool(auto_clean_enabled())),
            ("message", Json::Str("Cancelled or not authorized".into())),
        ]));
        return;
    }
    sync_user_weekly_timer(enable);
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("autoEnabled", Json::Bool(auto_clean_enabled())),
    ]));
}

pub fn run(args: &[String]) {
    let cmd = args.first().map(|s| s.as_str()).unwrap_or("status");
    match cmd {
        "status" => cmd_status(),
        "clean-user" => {
            let (fa, ft) = clean_user_caches();
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("freedAur", Json::Int(fa)),
                ("freedThumb", Json::Int(ft)),
                ("freedTotal", Json::Int(fa + ft)),
            ]));
        }
        "clean" => cmd_clean_all(),
        "auto" if args.len() >= 2 => cmd_auto(&args[1]),
        _ => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("message", Json::Str("Unknown command".into())),
            ]));
            std::process::exit(1);
        }
    }
}
