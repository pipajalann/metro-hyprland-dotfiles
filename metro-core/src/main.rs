mod audio_spectrum;
mod cam_stream;
mod clip_store;
mod http_tls;
mod hw_watch;
mod json;
mod screen_stream;
mod sha256;
mod sys;
mod touch_gestures;

use std::env;

fn print_usage() {
    eprintln!(
        "metro-core v{}\n\
         Usage: metro-core <subcommand> [args...]\n\
         Subcommands:\n  \
           touch-gestures [--probe]\n  \
           hw-watch [status|toggle-mic|usb-open <dev>|usb-eject <dev>]\n  \
           audio-spectrum\n  \
           clip-store [store|store-image|store-image-stdin|list|status|toggle-pause|copy|toggle-pin|qr|share-phone|delete|clear]\n  \
           screen-stream [--ensure-auth|--unlock-input]\n  \
           cam-stream [--ensure-auth]",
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
        "--version" | "-V" => println!("metro-core {}", env!("CARGO_PKG_VERSION")),
        "--help" | "-h" => print_usage(),
        _ => {
            eprintln!("Unknown subcommand: {}", sub);
            print_usage();
            std::process::exit(1);
        }
    }
}
