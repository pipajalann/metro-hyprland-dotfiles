use crate::json::{self, Json};
use crate::sys;
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

fn is_image_ext(path: &Path) -> bool {
    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_lowercase())
        .unwrap_or_default();
    matches!(ext.as_str(), "png" | "jpg" | "jpeg" | "webp" | "bmp")
}

fn list_wallpapers() -> Vec<Json> {
    let home = sys::home_dir();
    let wall_dir = home.join("Pictures/Wallpapers");
    let pic_dir = home.join("Pictures");
    let _ = fs::create_dir_all(&wall_dir);

    let mut seen: HashSet<PathBuf> = HashSet::new();
    let mut items: Vec<(u128, String, String)> = Vec::new();

    for dir in [&wall_dir, &pic_dir] {
        if !dir.is_dir() {
            continue;
        }
        if let Ok(rd) = fs::read_dir(dir) {
            for entry in rd.flatten() {
                let p = entry.path();
                if !p.is_file() || !is_image_ext(&p) {
                    continue;
                }
                let abs = fs::canonicalize(&p).unwrap_or(p);
                if !seen.insert(abs.clone()) {
                    continue;
                }
                let mtime = fs::metadata(&abs)
                    .and_then(|m| m.modified())
                    .ok()
                    .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                    .map(|d| d.as_millis())
                    .unwrap_or(0);
                let name = abs
                    .file_name()
                    .and_then(|n| n.to_str())
                    .unwrap_or("")
                    .to_string();
                items.push((mtime, abs.to_string_lossy().into_owned(), name));
            }
        }
    }

    items.sort_by_key(|a| std::cmp::Reverse(a.0));
    items
        .into_iter()
        .take(30)
        .map(|(_, path, name)| {
            Json::obj(vec![
                ("path", Json::Str(path)),
                ("name", Json::Str(name)),
            ])
        })
        .collect()
}

fn pick_wallpaper() {
    let home = sys::home_dir();
    let wall_dir = home.join("Pictures/Wallpapers");
    let pic_dir = home.join("Pictures");
    let _ = fs::create_dir_all(&wall_dir);

    let has_wall = fs::read_dir(&wall_dir)
        .map(|mut rd| rd.next().is_some())
        .unwrap_or(false);
    let start_dir = if has_wall { wall_dir } else { pic_dir };
    let start_s = start_dir.to_string_lossy();

    let res = sys::run_cmd(
        "kdialog",
        &[
            "--title",
            "Choose Workspace Wallpaper",
            "--getopenfilename",
            &start_s,
            "Images (*.png *.jpg *.jpeg *.webp *.bmp)",
        ],
        None,
        300000,
    );
    let chosen = res.stdout.trim();
    if res.code == 0 && !chosen.is_empty() && Path::new(chosen).is_file() {
        let _ = sys::run_cmd(
            "qs",
            &["ipc", "-c", "metro", "call", "metro", "setWallpaper", chosen],
            None,
            4000,
        );
    }
}

pub fn run(args: &[String]) {
    let action = args.first().map(|s| s.as_str()).unwrap_or("list");
    match action {
        "list" => json::emit(&Json::Array(list_wallpapers())),
        "pick" => pick_wallpaper(),
        _ => {}
    }
}
