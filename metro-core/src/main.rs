mod agy_notify;
mod album_colors;
mod audio_helper;
mod audio_spectrum;
mod bt_helper;
mod cache_cleaner;
mod cam_stream;
mod clip_store;
mod companion;
mod display_helper;
mod file_share;
mod hotspot_helper;
mod http_tls;
mod hw_watch;
mod json;
mod lyrics;
mod notes_store;
mod notif_focus;
mod osk_kbd;
mod ports_helper;
mod qr_scan;
mod screen_stream;
mod scroll_stitch;
mod security_helper;
mod sha256;
mod sys;
mod touch_gestures;
mod translate;
mod wallpaper_helper;
mod weather;
mod wifi_connect;

use std::env;

fn print_usage() {
    eprintln!(
        "metro-core v{} (100% Zero-Python Native Rust Engine)\n\
         Usage: metro-core <subcommand> [args...]\n\
         Subcommands:\n  \
           touch-gestures   hw-watch          audio-spectrum    clip-store\n  \
           screen-stream    cam-stream        audio-helper      ports-helper\n  \
           notif-focus      cache-cleaner     wallpaper-helper  agy-notify\n  \
           wifi-connect     bt-helper         display-helper    security-helper\n  \
           weather          file-share        album-colors      scroll-stitch\n  \
           hotspot-helper   notes             translate         qr-scan\n  \
           companion        osk-kbd           lyrics",
        env!("CARGO_PKG_VERSION")
    );
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() < 2 {
        print_usage();
        std::process::exit(1);
    }

    let sub = args[1].as_str();
    let rest = &args[2..];

    match sub {
        "touch-gestures" => touch_gestures::run(rest),
        "hw-watch" => hw_watch::run(rest),
        "audio-spectrum" => audio_spectrum::run(),
        "clip-store" => clip_store::run(rest),
        "screen-stream" => screen_stream::run(rest),
        "cam-stream" => cam_stream::run(rest),
        "audio-helper" => audio_helper::run(rest),
        "ports-helper" => ports_helper::run(rest),
        "notif-focus" => notif_focus::run(rest),
        "cache-cleaner" => cache_cleaner::run(rest),
        "wallpaper-helper" => wallpaper_helper::run(rest),
        "agy-notify" => agy_notify::run(rest),
        "wifi-connect" => wifi_connect::run(),
        "bt-helper" => bt_helper::run(rest),
        "display-helper" => display_helper::run(rest),
        "security-helper" => security_helper::run(rest),
        "weather" => weather::run(rest),
        "file-share" => file_share::run(),
        "album-colors" => album_colors::run(rest),
        "scroll-stitch" => scroll_stitch::run(rest),
        "hotspot-helper" => hotspot_helper::run(rest),
        "notes" => notes_store::run(rest),
        "translate" => translate::run(rest),
        "qr-scan" => qr_scan::run(rest),
        "companion" => companion::run(rest),
        "osk-kbd" => osk_kbd::run(rest),
        "lyrics" => lyrics::run(rest),
        "--version" | "-V" => println!("metro-core {}", env!("CARGO_PKG_VERSION")),
        "--help" | "-h" => print_usage(),
        _ => {
            eprintln!("Unknown subcommand: {}", sub);
            print_usage();
            std::process::exit(1);
        }
    }
}
