use crate::json::{self, Json};
use crate::sha256::sha256_hex;
use crate::sys;
use std::collections::HashSet;
use std::fs::{self, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::os::unix::io::AsRawFd;
use std::path::{Path, PathBuf};

const MAX_ITEMS: usize = 40;
const MAX_ITEM_CHARS: usize = 16000;
const MAX_IMAGE_BYTES: usize = 20 * 1024 * 1024;

struct ClipPaths {
    cache_dir: PathBuf,
    img_dir: PathBuf,
    history_file: PathBuf,
    lock_file: PathBuf,
    pause_file: PathBuf,
}

impl ClipPaths {
    fn new() -> Self {
        let cache_dir = sys::home_dir().join(".cache/metro-clipboard");
        let img_dir = cache_dir.join("images");
        let history_file = cache_dir.join("history.json");
        let lock_file = cache_dir.join(".lock");
        let pause_file = cache_dir.join("paused");
        Self {
            cache_dir,
            img_dir,
            history_file,
            lock_file,
            pause_file,
        }
    }
}

fn is_word_byte(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

fn has_word_boundary_before(bytes: &[u8], idx: usize) -> bool {
    idx == 0 || !is_word_byte(bytes[idx - 1])
}

fn has_word_boundary_after(bytes: &[u8], idx: usize) -> bool {
    idx >= bytes.len() || !is_word_byte(bytes[idx])
}

fn count_while<F: Fn(u8) -> bool>(bytes: &[u8], start: usize, pred: F) -> usize {
    let mut i = start;
    while i < bytes.len() && pred(bytes[i]) {
        i += 1;
    }
    i - start
}

fn match_private_key_pem(s: &str) -> bool {
    let mut pos = 0;
    while let Some(idx) = s[pos..].find("-----BEGIN ") {
        let after = pos + idx + "-----BEGIN ".len();
        if let Some(end_rel) = s[after..].find("PRIVATE KEY-----") {
            let mid = &s[after..after + end_rel];
            if mid
                .bytes()
                .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit() || b == b' ')
            {
                return true;
            }
        }
        pos = after;
    }
    false
}

fn match_auth_bearer(s: &str) -> bool {
    let lower = s.to_lowercase();
    let bytes = lower.as_bytes();
    let needle = "authorization:";
    let mut pos = 0;
    while let Some(rel) = lower[pos..].find(needle) {
        let idx = pos + rel;
        if has_word_boundary_before(bytes, idx) {
            let mut i = idx + needle.len();
            while i < bytes.len() && bytes[i].is_ascii_whitespace() {
                i += 1;
            }
            if lower[i..].starts_with("bearer") {
                let mut j = i + "bearer".len();
                if j < bytes.len() && bytes[j].is_ascii_whitespace() {
                    while j < bytes.len() && bytes[j].is_ascii_whitespace() {
                        j += 1;
                    }
                    let token_len = count_while(bytes, j, |b| !b.is_ascii_whitespace());
                    if token_len >= 16 {
                        return true;
                    }
                }
            }
        }
        pos = idx + needle.len();
    }
    false
}

pub fn looks_sensitive_text(raw: &str) -> bool {
    let text = raw.trim();
    if text.is_empty() {
        return false;
    }
    if match_private_key_pem(text) || match_auth_bearer(text) {
        return true;
    }

    let bytes = text.as_bytes();
    let n = bytes.len();

    for i in 0..n {
        if !has_word_boundary_before(bytes, i) {
            continue;
        }
        let rest = &bytes[i..];

        // ghp_ / gho_ / ghu_ / ghs_ + [A-Za-z0-9]{20,}
        if rest.len() >= 24
            && (rest.starts_with(b"ghp_")
                || rest.starts_with(b"gho_")
                || rest.starts_with(b"ghu_")
                || rest.starts_with(b"ghs_"))
        {
            let k = count_while(bytes, i + 4, |b| b.is_ascii_alphanumeric());
            if k >= 20 && has_word_boundary_after(bytes, i + 4 + k) {
                return true;
            }
        }

        // github_pat_[A-Za-z0-9_]{20,}
        if rest.starts_with(b"github_pat_") {
            let k = count_while(bytes, i + 11, |b| b.is_ascii_alphanumeric() || b == b'_');
            if k >= 20 && has_word_boundary_after(bytes, i + 11 + k) {
                return true;
            }
        }

        // glpat-[A-Za-z0-9_-]{18,}
        if rest.starts_with(b"glpat-") {
            let k = count_while(bytes, i + 6, |b| {
                b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
            });
            if k >= 18 && has_word_boundary_after(bytes, i + 6 + k) {
                return true;
            }
        }

        // sk-(proj-|live-|test-)?[A-Za-z0-9_-]{20,}
        if rest.starts_with(b"sk-") {
            let mut off = i + 3;
            if bytes[off..].starts_with(b"proj-")
                || bytes[off..].starts_with(b"live-")
                || bytes[off..].starts_with(b"test-")
            {
                off += 5;
            }
            let k = count_while(bytes, off, |b| {
                b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
            });
            if k >= 20 && has_word_boundary_after(bytes, off + k) {
                return true;
            }
        }

        // AIza[0-9A-Za-z_-]{30,}
        if rest.starts_with(b"AIza") {
            let k = count_while(bytes, i + 4, |b| {
                b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
            });
            if k >= 30 && has_word_boundary_after(bytes, i + 4 + k) {
                return true;
            }
        }

        // AKIA[0-9A-Z]{16}
        if rest.starts_with(b"AKIA") {
            let k = count_while(bytes, i + 4, |b| {
                b.is_ascii_uppercase() || b.is_ascii_digit()
            });
            if k == 16 && has_word_boundary_after(bytes, i + 4 + k) {
                return true;
            }
        }

        // tskey-(auth|api|client)-[A-Za-z0-9_-]{10,}
        if rest.starts_with(b"tskey-") {
            let after = &bytes[i + 6..];
            let sub = if after.starts_with(b"auth-") {
                Some(5)
            } else if after.starts_with(b"api-") {
                Some(4)
            } else if after.starts_with(b"client-") {
                Some(7)
            } else {
                None
            };
            if let Some(sl) = sub {
                let off = i + 6 + sl;
                let k = count_while(bytes, off, |b| {
                    b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
                });
                if k >= 10 && has_word_boundary_after(bytes, off + k) {
                    return true;
                }
            }
        }

        // xox[baprs]-[A-Za-z0-9-]{15,}
        if rest.len() >= 20
            && rest.starts_with(b"xox")
            && matches!(rest[3], b'b' | b'a' | b'p' | b'r' | b's')
            && rest[4] == b'-'
        {
            let k = count_while(bytes, i + 5, |b| b.is_ascii_alphanumeric() || b == b'-');
            if k >= 15 && has_word_boundary_after(bytes, i + 5 + k) {
                return true;
            }
        }

        // npm_[A-Za-z0-9]{20,}
        if rest.starts_with(b"npm_") {
            let k = count_while(bytes, i + 4, |b| b.is_ascii_alphanumeric());
            if k >= 20 && has_word_boundary_after(bytes, i + 4 + k) {
                return true;
            }
        }

        // JWT: eyJ[A-Za-z0-9_-]{10,}.eyJ[A-Za-z0-9_-]{10,}.[A-Za-z0-9_-]{10,}
        if rest.starts_with(b"eyJ") {
            let p1 = count_while(bytes, i + 3, |b| {
                b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
            });
            let dot1 = i + 3 + p1;
            if p1 >= 10 && dot1 + 4 < n && &bytes[dot1..dot1 + 4] == b".eyJ" {
                let p2 = count_while(bytes, dot1 + 4, |b| {
                    b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
                });
                let dot2 = dot1 + 4 + p2;
                if p2 >= 10 && dot2 + 1 < n && bytes[dot2] == b'.' {
                    let p3 = count_while(bytes, dot2 + 1, |b| {
                        b.is_ascii_alphanumeric() || b == b'_' || b == b'-'
                    });
                    if p3 >= 10 && has_word_boundary_after(bytes, dot2 + 1 + p3) {
                        return true;
                    }
                }
            }
        }
    }

    false
}

fn is_url(s: &str) -> bool {
    let low = s.to_lowercase();
    (low.starts_with("http://") || low.starts_with("https://"))
        && !s.bytes().any(|b| b.is_ascii_whitespace())
        && s.len() > 8
}

fn is_paused(paths: &ClipPaths) -> bool {
    paths.pause_file.exists()
}

fn is_sensitive_clipboard() -> bool {
    let res = sys::run_cmd("wl-paste", &["--list-types"], None, 2000);
    if res.code == 0 && !res.stdout.is_empty() {
        let low = res.stdout.to_lowercase();
        if low.contains("x-kde-passwordmanagerhint") || low.contains("x-gnome-privacy-scope") {
            return true;
        }
    }
    false
}

fn png_dimensions(data: &[u8]) -> (u32, u32) {
    if data.len() >= 24 && &data[..8] == b"\x89PNG\r\n\x1a\n" {
        let w = u32::from_be_bytes([data[16], data[17], data[18], data[19]]);
        let h = u32::from_be_bytes([data[20], data[21], data[22], data[23]]);
        if w > 0 && h > 0 {
            return (w, h);
        }
    }
    (0, 0)
}

fn is_pinned(item: &Json) -> bool {
    item.get("pinned").and_then(|v| v.as_bool()).unwrap_or(false)
}

fn sort_pinned_first(items: Vec<Json>) -> Vec<Json> {
    let mut pinned = Vec::new();
    let mut unpinned = Vec::new();
    for it in items {
        if is_pinned(&it) {
            pinned.push(it);
        } else {
            unpinned.push(it);
        }
    }
    pinned.extend(unpinned);
    pinned
}

fn load_history(paths: &ClipPaths) -> Vec<Json> {
    let raw = match fs::read_to_string(&paths.history_file) {
        Ok(s) => s,
        Err(_) => return Vec::new(),
    };
    let parsed = match json::parse(&raw) {
        Ok(Json::Array(arr)) => arr,
        _ => return Vec::new(),
    };

    let mut cleaned = Vec::new();
    for mut it in parsed {
        if !matches!(it, Json::Object(_)) {
            continue;
        }
        let pin = is_pinned(&it);
        it.set("pinned", Json::Bool(pin));
        if it.get("type").and_then(|v| v.as_str()) == Some("image") {
            let p = it.get("imagePath").and_then(|v| v.as_str()).unwrap_or("");
            if !p.is_empty() && Path::new(p).is_file() {
                cleaned.push(it);
            }
        } else {
            if it.get("type").is_none() {
                it.set("type", Json::Str("text".into()));
            }
            cleaned.push(it);
        }
    }
    sort_pinned_first(cleaned)
}

fn ensure_private_dirs(paths: &ClipPaths) {
    let _ = fs::create_dir_all(&paths.cache_dir);
    let _ = fs::create_dir_all(&paths.img_dir);
    let _ = fs::set_permissions(&paths.cache_dir, fs::Permissions::from_mode(0o700));
    let _ = fs::set_permissions(&paths.img_dir, fs::Permissions::from_mode(0o700));
}

fn prune_orphan_images(paths: &ClipPaths, kept: &[Json]) {
    if !paths.img_dir.is_dir() {
        return;
    }
    let mut kept_paths: HashSet<PathBuf> = HashSet::new();
    for it in kept {
        if it.get("type").and_then(|v| v.as_str()) == Some("image") {
            if let Some(p) = it.get("imagePath").and_then(|v| v.as_str()) {
                if !p.is_empty() {
                    let pb = PathBuf::from(p);
                    kept_paths.insert(fs::canonicalize(&pb).unwrap_or(pb));
                }
            }
        }
    }
    if let Ok(rd) = fs::read_dir(&paths.img_dir) {
        for entry in rd.flatten() {
            let p = entry.path();
            let canon = fs::canonicalize(&p).unwrap_or_else(|_| p.clone());
            if !kept_paths.contains(&canon) {
                let _ = fs::remove_file(&p);
            }
        }
    }
}

fn save_history(paths: &ClipPaths, items: Vec<Json>) {
    ensure_private_dirs(paths);
    let mut pinned = Vec::new();
    let mut unpinned = Vec::new();
    for it in items {
        if is_pinned(&it) {
            pinned.push(it);
        } else if unpinned.len() < MAX_ITEMS {
            unpinned.push(it);
        }
    }
    pinned.extend(unpinned);

    let tmp_path = paths.cache_dir.join("history.json.tmp");
    let serialized = Json::Array(pinned.clone()).to_string_compact();
    if let Ok(mut f) = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp_path)
    {
        let _ = f.write_all(serialized.as_bytes());
        let _ = f.flush();
    }
    let _ = fs::rename(&tmp_path, &paths.history_file);
    prune_orphan_images(paths, &pinned);
}

fn make_preview(text: &str) -> String {
    let mut joined = String::new();
    for ln in text.trim().lines() {
        let t = ln.trim();
        if !t.is_empty() {
            if !joined.is_empty() {
                joined.push(' ');
            }
            joined.push_str(t);
        }
    }
    let char_count = joined.chars().count();
    if char_count > 140 {
        let mut out: String = joined.chars().take(140).collect();
        out.push('…');
        out
    } else {
        joined
    }
}

fn with_history_lock<F: FnOnce()>(paths: &ClipPaths, f: F) {
    ensure_private_dirs(paths);
    let lf = match OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&paths.lock_file)
    {
        Ok(file) => file,
        Err(_) => {
            f();
            return;
        }
    };
    let fd = lf.as_raw_fd();
    let locked = sys::flock_exclusive(fd);
    f();
    if locked {
        sys::flock_unlock(fd);
    }
}

fn cmd_store(paths: &ClipPaths) {
    if is_paused(paths) {
        return;
    }
    let mut raw = String::new();
    if io::stdin().read_to_string(&mut raw).is_err() {
        return;
    }
    if raw.trim().is_empty() {
        return;
    }
    if is_sensitive_clipboard() || looks_sensitive_text(&raw) {
        return;
    }
    if raw.chars().count() > MAX_ITEM_CHARS {
        raw = raw.chars().take(MAX_ITEM_CHARS).collect();
    }

    with_history_lock(paths, || {
        let mut items = load_history(paths);
        let was_pinned = items.iter().any(|it| {
            is_pinned(it)
                && it.get("type").and_then(|v| v.as_str()).unwrap_or("text") == "text"
                && it.get("text").and_then(|v| v.as_str()) == Some(raw.as_str())
        });
        items.retain(|it| {
            !(it.get("type").and_then(|v| v.as_str()).unwrap_or("text") == "text"
                && it.get("text").and_then(|v| v.as_str()) == Some(raw.as_str()))
        });
        let now_str = sys::local_hhmm();
        let id = sys::unix_millis().to_string();
        let preview = make_preview(&raw);
        items.insert(
            0,
            Json::obj(vec![
                ("id", Json::Str(id)),
                ("type", Json::Str("text".into())),
                ("text", Json::Str(raw)),
                ("preview", Json::Str(preview)),
                ("time", Json::Str(now_str)),
                ("pinned", Json::Bool(was_pinned)),
            ]),
        );
        save_history(paths, sort_pinned_first(items));
    });
}

fn store_image_bytes(paths: &ClipPaths, data: &[u8], label: &str) {
    if data.len() < 32 || data.len() > MAX_IMAGE_BYTES {
        return;
    }
    let full_hex = sha256_hex(data);
    let digest = &full_hex[..20];
    ensure_private_dirs(paths);

    with_history_lock(paths, || {
        let mut items = load_history(paths);
        let was_pinned = items.iter().any(|it| {
            is_pinned(it)
                && it.get("type").and_then(|v| v.as_str()) == Some("image")
                && it.get("hash").and_then(|v| v.as_str()) == Some(digest)
        });
        items.retain(|it| {
            !(it.get("type").and_then(|v| v.as_str()) == Some("image")
                && it.get("hash").and_then(|v| v.as_str()) == Some(digest))
        });

        let item_id = sys::unix_millis().to_string();
        let dest = paths
            .img_dir
            .join(format!("img-{}-{}.png", item_id, &digest[..8]));
        if let Ok(mut f) = OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&dest)
        {
            if f.write_all(data).is_err() {
                return;
            }
        } else {
            return;
        }

        let (w, h) = png_dimensions(data);
        let preview = if w > 0 && h > 0 {
            format!("{} ({}×{})", label, w, h)
        } else {
            label.to_string()
        };
        let now_str = sys::local_hhmm();
        items.insert(
            0,
            Json::obj(vec![
                ("id", Json::Str(item_id)),
                ("type", Json::Str("image".into())),
                ("imagePath", Json::Str(dest.to_string_lossy().into_owned())),
                ("hash", Json::Str(digest.to_string())),
                ("text", Json::Str(String::new())),
                ("preview", Json::Str(preview)),
                ("time", Json::Str(now_str)),
                ("pinned", Json::Bool(was_pinned)),
            ]),
        );
        save_history(paths, sort_pinned_first(items));
    });
}

fn cmd_store_image(paths: &ClipPaths, path: &str) {
    if is_paused(paths) || path.is_empty() || !Path::new(path).is_file() {
        return;
    }
    if let Ok(f) = fs::File::open(path) {
        let mut data = Vec::new();
        if f.take((MAX_IMAGE_BYTES + 1) as u64).read_to_end(&mut data).is_ok()
            && data.len() <= MAX_IMAGE_BYTES
        {
            store_image_bytes(paths, &data, "Screenshot");
        }
    }
}

fn cmd_store_image_stdin(paths: &ClipPaths) {
    if is_paused(paths) || is_sensitive_clipboard() {
        return;
    }
    let mut data = Vec::new();
    if io::stdin()
        .take((MAX_IMAGE_BYTES + 1) as u64)
        .read_to_end(&mut data)
        .is_ok()
        && data.len() <= MAX_IMAGE_BYTES
    {
        store_image_bytes(paths, &data, "Image");
    }
}

fn find_item_by_id<'a>(items: &'a [Json], item_id: &str) -> Option<&'a Json> {
    items.iter().find(|it| {
        it.get("id")
            .map(|v| match v {
                Json::Str(s) => s == item_id,
                Json::Int(n) => n.to_string() == item_id,
                _ => false,
            })
            .unwrap_or(false)
    })
}

fn cmd_list(paths: &ClipPaths) {
    json::emit(&Json::Array(load_history(paths)));
}

fn cmd_copy(paths: &ClipPaths, item_id: &str) {
    let items = load_history(paths);
    let target = match find_item_by_id(&items, item_id) {
        Some(t) => t,
        None => return,
    };
    if target.get("type").and_then(|v| v.as_str()) == Some("image") {
        let p = target.get("imagePath").and_then(|v| v.as_str()).unwrap_or("");
        if !p.is_empty() && Path::new(p).is_file() {
            if let Ok(data) = fs::read(p) {
                let _ = sys::run_cmd("wl-copy", &["--type", "image/png"], Some(&data), 4000);
            }
        }
    } else {
        let txt = target.get("text").and_then(|v| v.as_str()).unwrap_or("");
        let _ = sys::run_cmd("wl-copy", &[], Some(txt.as_bytes()), 4000);
    }
}

fn cmd_toggle_pin(paths: &ClipPaths, item_id: &str) {
    with_history_lock(paths, || {
        let mut items = load_history(paths);
        let mut new_pin = false;
        let mut found = false;
        for it in items.iter_mut() {
            let matches = it
                .get("id")
                .map(|v| match v {
                    Json::Str(s) => s == item_id,
                    Json::Int(n) => n.to_string() == item_id,
                    _ => false,
                })
                .unwrap_or(false);
            if matches {
                new_pin = !is_pinned(it);
                it.set("pinned", Json::Bool(new_pin));
                found = true;
                break;
            }
        }
        if found {
            save_history(paths, sort_pinned_first(items));
        }
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(found)),
            ("pinned", Json::Bool(new_pin)),
        ]));
    });
}

fn cmd_delete(paths: &ClipPaths, item_id: &str) {
    with_history_lock(paths, || {
        let items: Vec<Json> = load_history(paths)
            .into_iter()
            .filter(|it| {
                !it.get("id")
                    .map(|v| match v {
                        Json::Str(s) => s == item_id,
                        Json::Int(n) => n.to_string() == item_id,
                        _ => false,
                    })
                    .unwrap_or(false)
            })
            .collect();
        save_history(paths, items);
    });
}

fn cmd_qr(paths: &ClipPaths, item_id: &str) {
    let items = load_history(paths);
    let target = match find_item_by_id(&items, item_id) {
        Some(t) if t.get("type").and_then(|v| v.as_str()) != Some("image") => t,
        _ => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("Text item not found".into())),
            ]));
            return;
        }
    };
    let text = target.get("text").and_then(|v| v.as_str()).unwrap_or("");
    if text.is_empty() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Empty text".into())),
        ]));
        return;
    }
    if text.chars().count() > 1800 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            (
                "error",
                Json::Str("Text too long for QR (use Send to Phone icon instead)".into()),
            ),
        ]));
        return;
    }

    let nonce = sys::unix_millis() as i64;
    let uid = sys::current_uid();
    let prefix = format!("metro-qr-{}", uid);
    if let Ok(rd) = fs::read_dir("/tmp") {
        for entry in rd.flatten() {
            if let Some(name) = entry.file_name().to_str() {
                if name.starts_with(&prefix) {
                    let _ = fs::remove_file(entry.path());
                }
            }
        }
    }

    let qr_path = format!("/tmp/metro-qr-{}-{}.png", uid, nonce);
    let res = sys::run_cmd(
        "qrencode",
        &["-t", "PNG", "-s", "10", "-m", "2", "-l", "M", "-o", &qr_path],
        Some(text.as_bytes()),
        4000,
    );
    if res.code != 0 || !Path::new(&qr_path).is_file() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Failed to generate QR".into())),
        ]));
        return;
    }
    let _ = fs::set_permissions(&qr_path, fs::Permissions::from_mode(0o600));
    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("itemId", Json::Str(item_id.to_string())),
        ("path", Json::Str(qr_path)),
        ("preview", Json::Str(make_preview(text))),
        ("nonce", Json::Int(nonce)),
    ]));
}

fn get_reachable_phone() -> Option<(String, String)> {
    let r_id = sys::run_cmd("kdeconnect-cli", &["-a", "--id-only"], None, 3000);
    let dev_id = r_id
        .stdout
        .lines()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())?
        .to_string();
    let r_nm = sys::run_cmd("kdeconnect-cli", &["-a", "--name-only"], None, 3000);
    let dev_name = r_nm
        .stdout
        .lines()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())
        .unwrap_or("Phone")
        .to_string();
    Some((dev_id, dev_name))
}

fn cmd_share_phone(paths: &ClipPaths, item_id: &str) {
    let items = load_history(paths);
    let target = match find_item_by_id(&items, item_id) {
        Some(t) => t,
        None => {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("Clipboard item not found".into())),
            ]));
            return;
        }
    };

    let is_img = target.get("type").and_then(|v| v.as_str()) == Some("image");
    let text = target
        .get("text")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();

    let (dev_id, dev_name) = match get_reachable_phone() {
        Some(p) => p,
        None => {
            if !is_img && !text.is_empty() && text.chars().count() <= 1800 {
                json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("fallbackQr", Json::Bool(true)),
                    ("itemId", Json::Str(item_id.to_string())),
                    (
                        "error",
                        Json::Str("Phone offline on KDE Connect — opened QR instead".into()),
                    ),
                ]));
            } else {
                json::emit(&Json::obj(vec![
                    ("ok", Json::Bool(false)),
                    ("fallbackQr", Json::Bool(false)),
                    ("error", Json::Str("No phone connected on KDE Connect".into())),
                ]));
            }
            return;
        }
    };

    if is_img {
        let p = target.get("imagePath").and_then(|v| v.as_str()).unwrap_or("");
        if p.is_empty() || !Path::new(p).is_file() {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                ("error", Json::Str("Image file missing".into())),
            ]));
            return;
        }
        let r = sys::run_cmd("kdeconnect-cli", &["-d", &dev_id, "--share", p], None, 8000);
        if r.code == 0 {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(true)),
                ("message", Json::Str(format!("Image sent to {}", dev_name))),
            ]));
        } else {
            json::emit(&Json::obj(vec![
                ("ok", Json::Bool(false)),
                (
                    "error",
                    Json::Str(format!("Failed sending image to {}", dev_name)),
                ),
            ]));
        }
        return;
    }

    let r = if is_url(text) {
        sys::run_cmd(
            "kdeconnect-cli",
            &["-d", &dev_id, "--share", text],
            None,
            6000,
        )
    } else {
        sys::run_cmd(
            "kdeconnect-cli",
            &["-d", &dev_id, "--share-text", text],
            None,
            6000,
        )
    };
    if r.code == 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("message", Json::Str(format!("Sent to {}", dev_name))),
        ]));
    } else {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str(format!("Failed sending to {}", dev_name))),
        ]));
    }
}

fn cmd_clear(paths: &ClipPaths) {
    with_history_lock(paths, || {
        let kept: Vec<Json> = load_history(paths)
            .into_iter()
            .filter(|it| is_pinned(it))
            .collect();
        let kept_len = kept.len() as i64;
        save_history(paths, kept);
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(true)),
            ("keptPinned", Json::Int(kept_len)),
        ]));
    });
}

fn cmd_status(paths: &ClipPaths) {
    json::emit(&Json::obj(vec![("paused", Json::Bool(is_paused(paths)))]));
}

fn cmd_toggle_pause(paths: &ClipPaths) {
    ensure_private_dirs(paths);
    if is_paused(paths) {
        let _ = fs::remove_file(&paths.pause_file);
    } else if let Ok(mut f) = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&paths.pause_file)
    {
        let _ = f.write_all(b"1\n");
    }
    json::emit(&Json::obj(vec![("paused", Json::Bool(is_paused(paths)))]));
}

pub fn run(args: &[String]) {
    let paths = ClipPaths::new();
    let action = args.first().map(|s| s.as_str()).unwrap_or("list");
    match action {
        "store" => cmd_store(&paths),
        "store-image" if args.len() >= 2 => cmd_store_image(&paths, &args[1]),
        "store-image-stdin" => cmd_store_image_stdin(&paths),
        "list" => cmd_list(&paths),
        "status" => cmd_status(&paths),
        "toggle-pause" => cmd_toggle_pause(&paths),
        "copy" if args.len() >= 2 => cmd_copy(&paths, &args[1]),
        "toggle-pin" if args.len() >= 2 => cmd_toggle_pin(&paths, &args[1]),
        "qr" if args.len() >= 2 => cmd_qr(&paths, &args[1]),
        "share-phone" if args.len() >= 2 => cmd_share_phone(&paths, &args[1]),
        "delete" if args.len() >= 2 => cmd_delete(&paths, &args[1]),
        "clear" => cmd_clear(&paths),
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_secret_detection() {
        assert!(looks_sensitive_text("-----BEGIN OPENSSH PRIVATE KEY-----\nabc"));
        assert!(looks_sensitive_text("token=ghp_1234567890abcdefghij"));
        assert!(looks_sensitive_text("sk-proj-abcdefghijklmnopqrstuvwxyz12"));
        assert!(looks_sensitive_text("AKIAIOSFODNN7EXAMPLE"));
        assert!(looks_sensitive_text("Authorization: Bearer supersecrettoken123456"));
        assert!(looks_sensitive_text("tskey-auth-k1234567890CNTRL"));
        assert!(looks_sensitive_text("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"));
        assert!(!looks_sensitive_text("hello world normal clipboard text"));
        assert!(!looks_sensitive_text("https://github.com/pipajalann/metro-hyprland-dotfiles"));
    }
}
