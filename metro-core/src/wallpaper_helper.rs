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

    let picks = sys::pick_files(
        "Choose Workspace Wallpaper",
        &start_s,
        "Images",
        &["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp"],
        false,
    );
    if let Some(chosen) = picks.first() {
        if Path::new(chosen).is_file() {
            let _ = sys::run_cmd(
                "qs",
                &["ipc", "-c", "metro", "call", "metro", "setWallpaper", chosen],
                None,
                4000,
            );
        }
    }
}

fn pick_avatar() {
    let home = sys::home_dir();
    let pic_dir = home.join("Pictures");
    let start_dir = if pic_dir.is_dir() { pic_dir } else { home };
    let start_s = start_dir.to_string_lossy();

    let picks = sys::pick_files(
        "Choose Profile Photo",
        &start_s,
        "Images",
        &["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp"],
        false,
    );
    if let Some(chosen) = picks.first() {
        if Path::new(chosen).is_file() {
            let _ = sys::run_cmd(
                "qs",
                &["ipc", "-c", "metro", "call", "metro", "openAvatarCrop", chosen],
                None,
                4000,
            );
        }
    }
}

fn compute_crop_rect(img_w: u32, img_h: u32, nx: f64, ny: f64, nw: f64, nh: f64) -> (u32, u32, u32, u32) {
    let w_f = img_w.max(1) as f64;
    let h_f = img_h.max(1) as f64;
    let cw = ((nw.clamp(0.01, 1.0) * w_f).round() as u32).clamp(1, img_w.max(1));
    let ch = ((nh.clamp(0.01, 1.0) * h_f).round() as u32).clamp(1, img_h.max(1));
    let max_x = img_w.saturating_sub(cw);
    let max_y = img_h.saturating_sub(ch);
    let cx = ((nx.clamp(0.0, 1.0) * w_f).round() as u32).min(max_x);
    let cy = ((ny.clamp(0.0, 1.0) * h_f).round() as u32).min(max_y);
    (cx, cy, cw, ch)
}

fn crop_avatar(args: &[String]) {
    if args.len() < 5 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Usage: crop-avatar <path> <nx> <ny> <nw> <nh>".into())),
        ]));
        return;
    }
    let src = Path::new(&args[0]);
    if !src.is_file() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Image file not found".into())),
        ]));
        return;
    }
    let nx: f64 = args[1].parse().unwrap_or(0.0);
    let ny: f64 = args[2].parse().unwrap_or(0.0);
    let nw: f64 = args[3].parse().unwrap_or(1.0);
    let nh: f64 = args[4].parse().unwrap_or(1.0);

    let id_res = sys::run_cmd(
        "magick",
        &["identify", "-auto-orient", "-format", "%w %h", &args[0]],
        None,
        5000,
    );
    if id_res.code != 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Cannot read image dimensions".into())),
        ]));
        return;
    }
    let parts: Vec<&str> = id_res.stdout.split_whitespace().collect();
    if parts.len() < 2 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Invalid image metadata".into())),
        ]));
        return;
    }
    let img_w: u32 = parts[0].parse().unwrap_or(0);
    let img_h: u32 = parts[1].parse().unwrap_or(0);
    if img_w == 0 || img_h == 0 {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str("Empty image dimensions".into())),
        ]));
        return;
    }

    let (cx, cy, cw, ch) = compute_crop_rect(img_w, img_h, nx, ny, nw, nh);
    let out_dir = sys::home_dir().join(".local/share/metro-avatar");
    let _ = fs::create_dir_all(&out_dir);
    let ts = std::time::SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    let out_name = format!("avatar-{}.png", ts);
    let out_path = out_dir.join(&out_name);
    let out_s = out_path.to_string_lossy().into_owned();
    let crop_geom = format!("{}x{}+{}+{}", cw, ch, cx, cy);
    let png_target = format!("PNG:{}", out_s);

    let crop_res = sys::run_cmd(
        "magick",
        &[
            &args[0],
            "-auto-orient",
            "-crop",
            &crop_geom,
            "+repage",
            "-resize",
            "512x512!",
            "-strip",
            &png_target,
        ],
        None,
        10000,
    );
    if crop_res.code != 0 || !out_path.is_file() {
        json::emit(&Json::obj(vec![
            ("ok", Json::Bool(false)),
            ("error", Json::Str(if crop_res.stderr.trim().is_empty() { "Crop failed".into() } else { crop_res.stderr.trim().into() })),
        ]));
        return;
    }

    // Remove older cropped avatars after the new file is safely written
    if let Ok(rd) = fs::read_dir(&out_dir) {
        for entry in rd.flatten() {
            let p = entry.path();
            if p != out_path {
                if let Some(name) = p.file_name().and_then(|n| n.to_str()) {
                    if name.starts_with("avatar-") && name.ends_with(".png") {
                        let _ = fs::remove_file(p);
                    }
                }
            }
        }
    }

    json::emit(&Json::obj(vec![
        ("ok", Json::Bool(true)),
        ("path", Json::Str(out_s)),
    ]));
}

pub fn run(args: &[String]) {
    let action = args.first().map(|s| s.as_str()).unwrap_or("list");
    match action {
        "list" => json::emit(&Json::Array(list_wallpapers())),
        "pick" => pick_wallpaper(),
        "pick-avatar" => pick_avatar(),
        "crop-avatar" => crop_avatar(&args[1..]),
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_compute_crop_rect() {
        assert_eq!(compute_crop_rect(1000, 500, 0.25, 0.0, 0.5, 1.0), (250, 0, 500, 500));
        // Out-of-bounds clamping stays strictly inside image dimensions
        let (x, y, w, h) = compute_crop_rect(800, 600, 0.9, 0.9, 0.5, 0.5);
        assert!(x + w <= 800 && y + h <= 600);
        assert_eq!((w, h), (400, 300));
    }
}
