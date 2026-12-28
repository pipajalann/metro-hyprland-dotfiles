# Desktop Metro UI — Hyprland 0.57+ Lua, Quickshell & Rust (`metro-core`)

> **Windows Phone / Metro-inspired Wayland desktop shell** built on **CachyOS**, **Hyprland 0.57+ (native Lua config)**, **Quickshell (QtQuick / QML)**, and a **zero-dependency native Rust engine (`metro-core v1.3.0`)**.  
> Pure `0px` flat geometry, zero blur/shadow overhead, **100% Zero-Python runtime** (all 25 daemons, utilities & streaming servers in one 1.3 MB Rust binary), silent boot, and Tailscale HTTPS remote control.

![Hyprland](https://img.shields.io/badge/Hyprland-0.57%2B%20Lua-00aba9?style=flat-square)
![Quickshell](https://img.shields.io/badge/Shell-Quickshell%20QML-1e1e1e?style=flat-square)
![Rust](https://img.shields.io/badge/Engine-Rust%20metro--core-f0a30a?style=flat-square)
![Wayland](https://img.shields.io/badge/Protocol-Wayland-0050ef?style=flat-square)
![OS](https://img.shields.io/badge/Distro-CachyOS%20%2F%20Arch-008a00?style=flat-square)
![License](https://img.shields.io/badge/License-MITNC--1.1-333333?style=flat-square)

---

## Visual Overview

### Start Screen & 52px Right Taskbar (Live Borderless Privacy Icons)

| Color Mode | High-Contrast Monochrome (`Super + Shift + M`) |
| :---: | :---: |
| ![Start Screen Color](docs/assets/metro-preview.svg) | ![Start Screen Monochrome](docs/assets/metro-monochrome-preview.svg) |

### Settings (`Super + I`)

| Color Mode | High-Contrast Monochrome (`Super + Shift + M`) |
| :---: | :---: |
| ![Settings Color](docs/assets/metro-settings-preview.svg) | ![Settings Monochrome](docs/assets/metro-settings-monochrome-preview.svg) |

### Action Center & Right Taskbar (Workspace Overlay)

| Color Mode | High-Contrast Monochrome (`Super + Shift + M`) |
| :---: | :---: |
| ![Action Center Color](docs/assets/metro-actioncenter-preview.svg) | ![Action Center Monochrome](docs/assets/metro-actioncenter-monochrome-preview.svg) |

### Boot & Startup Pipeline (Power On → Desktop)
![Boot and Startup Pipeline](docs/assets/startup-flow.svg)

---

## Native Rust Engine (`metro-core v1.3.0`)

Every always-on daemon, UI helper, flyout backend, capture stitcher, hotspot helper, notes store, translator, QR reader, and remote streaming server in Desktop Metro is compiled into **one `1.3 MB` zero-crate Rust binary** (`~/.local/bin/metro-core`) covering **25 subcommands** — **0 `.py` files and 0 Python runtime calls** across the entire desktop shell:

| Category | Subcommands | Highlights & Verified Benchmarks (ThinkPad T490) |
| :--- | :--- | :--- |
| **Always-On Daemons** | `touch-gestures`, `hw-watch`, `audio-spectrum` | Raw evdev MT Protocol B (**19.6×** faster, ~1–2 MB RSS), parallel PipeWire/USB scanner (**7.5×** faster), 512-pt radix-2 FFT visualizer |
| **Clipboard, Notes & Capture** | `clip-store`, `notes`, `translate`, `qr-scan`, `album-colors`, `scroll-stitch` | `clip-store` (**30–51×** faster, 1.4–7 ms), atomic Quick Notes + checklists, bidirectional EN ↔ ID Translate, screen QR Reader (URL/Wi-Fi/Text), `album-colors` (**56.3×** faster, **6 ms**), raw PPM scroll stitcher |
| **Tailscale Remote Suite** | `screen-stream`, `cam-stream`, `file-share` | Zero-copy `Arc<Vec<u8>>` 30 FPS H.264 fMP4 PiP + Prompt Bar + Stealth Lock + `CLIP`/`UPLOAD`, 720p MJPEG + 2-way PipeWire Intercom, 4 GB streaming File Drop QR |
| **Connectivity & Audio** | `wifi-connect`, `bt-helper`, `hotspot-helper`, `kdeconnect-helper`, `audio-helper`, `ports-helper` | `audio-helper` (**4.4×** faster, 51 ms), `ports-helper` (**5.3–6.8×** faster, 18–22 ms), POSIX PTY Bluetooth agent (`auto-connect` + `--repair`), Wi-Fi Hotspot client telemetry & QR, safe stdin Wi-Fi connect |
| **System & Desktop** | `display-helper`, `security-helper`, `cache-cleaner`, `wallpaper-helper`, `weather`, `notif-focus`, `agy-notify` | `wallpaper-helper` (**25.6×** faster, **5 ms**), `security-helper` (**7.1×** faster, **22 ms**), `display-helper` (**2.8×** faster), fprintd PTY enrollment, Open-Meteo + BeaconDB weather |

> **Rolling-Release Resilient:** `metro-core` links **only** against `libc`, `libm`, and `libgcc_s` (**0 external crates**). OpenSSL (`libssl.so`) is loaded dynamically at runtime via `dlopen` only when TLS is active, so Arch/CachyOS OpenSSL soname bumps never break the binary.

---

## Highlights

### Design Language
- **Pure Flat Metro**: `0px` corner radius, zero blur, zero drop shadow, crisp `1px` borders, and snappy cubic-bezier `(0.1, 0.9, 0.2, 1.0)` animations.
- **High-Contrast Monochrome Mode (`Super + Shift + M`)**: Switches the **WM & Metro Shell only** into stark **Black / Charcoal / Pure White** while keeping **all application windows 100% full color** and preserving real semantic alert colors (`#e51400` / `#f0a30a`).
- **Dark & Light Theme + Custom Accents**: Persistent theme state synced automatically with Hyprland borders and the `greetd` Metro Greeter.

### Quickshell Metro Shell (`~/.config/quickshell/metro`)
- **Right Vertical Taskbar (52px, Auto-Hide)**: Start button, pinned/running apps, vertical workspace page indicator, **borderless red outline status/kill-switch icons** (Camera, Remote Screen, Recording, Mic with mute slash), USB quick open/eject, system tray popout, and clock/notifications/timer.
- **Start Screen & Live Tiles**: 3D flipping live tiles (RAM/CPU/Kernel, Weather + 3-day forecast, SSD usage, Battery wattage & runtime), real-time 28-bar PipeWire audio spectrum (`metro-core`), customizable app tiles, and instant search with built-in calculator, unit converter, and base converter.
- **Action Center & Smart Connectivity**:
  - **Smart Wi-Fi Flyout**: Instant cached list + automatic live rescan on open and every 12s (pauses automatically while typing a password).
  - **Smart Bluetooth Flyout**: Quietly probes and auto-connects reachable known paired devices (prioritizing A2DP audio + PipeWire sink verification) before scanning nearby devices, avoiding Intel BT/Wi-Fi combo paging conflicts.
  - **AC ↔ Battery Auto-Power**: Automatically switches to `Power Saver` + gentle LCD dim (`44%`) on battery unplug, and restores `Balanced` + previous brightness on AC plug (respects Game Mode; toggleable in Settings → Shell).
  - Clock, Volume (with 150% headset boost) & Brightness sliders (2% steps), Night Light (`hyprsunset`), mini media player, USB manager, ThinkPad CPU temp/fan RPM, and 3×4 Quick Actions grid.
- **Tailscale Remote Suite (Mobile-First, Zero Open LAN Ports)**:
  - **Screen View (`:8766`, Tailscale HTTPS)**: 30 FPS H.264 fMP4 over chunked HTTP/MSE for silky **Android Floating PiP**, collapsible **Prompt Bar (`TYPE`)** with quick keys (eliminates Gboard double-typing), **Stealth Lock (`LOCK INPUT`)** that locks built-in keyboard/touchpad/trackpoint/touchscreen + dims physical LCD to `0%` with automatic failsafe unlock, **2-way `CLIP`**, and **`UPLOAD`** to `~/Downloads/From-Phone/`.
  - **2-Way Camera Intercom (`:8765`, Tailscale HTTPS)**: Live 720p webcam + phone mic → laptop speaker (`HOLD TO TALK` / `LIVE MIC`) + optional on-demand laptop mic → phone speaker (`LISTEN` with auto-duck), plus monthly systemd auto-renew timer for Tailscale HTTPS certificates.
- **Capture & Productivity Suite**:
  - **Freeze Snip (`Super + Shift + S` / `Print`)**: Area screenshot + annotation editor, scrolling screenshot stitcher, OCR scanner (`Super + Shift + T`), **Instant Screen Translate (`Super + Alt + T` / EN ↔ ID)**, **Screen QR Reader (`QR` button — URL, Wi-Fi auto-connect, & text)**, **Pixel Screen Ruler (`Ruler` — live ticks, aspect ratio, diagonal & CSS copy)**, screen recorder (`Super + Shift + R`), and color picker (`Super + Shift + C`).
  - **Smart Clipboard (`Super + V`)**: Native Rust `clip-store` with text/PNG history, automatic secret/token filtering, **inline color swatches, URL tracking cleaner & 1-click open, instant translate, save to Notes/`.txt`**, pinning, QR generation, and KDE Connect sharing.
  - **Quick Notes & Checklists (`Super + N`)**: Multi-note auto-saved Metro flyout with interactive `- [ ]` checkboxes and pinning.
  - **Start Screen Instant Tools**: Built-in calculator, unit/base converter, and live **`tr: <text>`** bidirectional translation.
  - **File Drop QR (`Super + Shift + F`)**, **Local Ports Monitor**, **Safe Cache Cleaner (`Super + C`)**, **Snap Layouts (`Super + Z`)**, **Universal Scratchpad (`Super + ~`)**, **Display Switcher (`Super + P`)**, **Power Menu (`Super + Esc`)**, **Native Lockscreen (`WlSessionLock` + PAM + Fingerprint)**, and **Polkit Agent**.

### Hyprland 0.57+ Lua Automation (`~/.config/hypr/hyprland.lua`)
- **Auto Game Mode** (`Super + Shift + G` or automatic on fullscreen games): disables animations/gaps/borders/live flips, activates Intel iGPU min-clock boost + `performance` profile, and enables DND + Keep Awake.
- **Zen Mode (`Super + Shift + Z`)**, **Smart Workspace Compaction**, **Solo Super Tap & `Ctrl + Alt` Terminal Chord**, and **Lid-Switch Lock / Stealth-Lock Auto-Recovery**.

---

## Repository Structure

```text
.
├── README.md
├── LICENSE
├── .gitignore
├── install.sh                       # Hardware-aware installer (auto-detects monitor, GPU, chassis, browser; builds metro-core)
├── sync.sh                          # Pull live ~/.config changes back into this repo cleanly
├── metro-core/                      # Zero-dependency native Rust engine v1.3.0 (25 subcommands, 1.3 MB)
│   ├── Cargo.toml
│   └── src/
│       ├── main.rs                  # Multi-call CLI dispatcher (25 subcommands)
│       ├── touch_gestures.rs        # Raw evdev MT Protocol B gesture daemon
│       ├── hw_watch.rs              # Mic/cam privacy + USB drive manager
│       ├── audio_spectrum.rs        # 512-pt radix-2 FFT PipeWire visualizer
│       ├── clip_store.rs            # Locked atomic clipboard + secret filter
│       ├── screen_stream.rs         # H.264 fMP4 PiP streamer + Prompt Bar + Stealth Lock + CLIP/UPLOAD
│       ├── cam_stream.rs            # MJPEG webcam + 2-way PipeWire intercom
│       ├── file_share.rs            # 4 GB streaming LAN File Drop QR server
│       ├── album_colors.rs          # ImageMagick + HLS dominant palette extractor
│       ├── scroll_stitch.rs         # Raw PPM MAD + NCC scrolling screenshot stitcher
│       ├── wifi_connect.rs / bt_helper.rs / hotspot_helper.rs / kdeconnect_helper.rs / audio_helper.rs / ports_helper.rs
│       ├── display_helper.rs / security_helper.rs / cache_cleaner.rs / wallpaper_helper.rs / weather.rs / notif_focus.rs / agy_notify.rs
│       ├── http_tls.rs / json.rs / sha256.rs / sys.rs
│       └── assets/                  # Embedded screen.html & cam.html web UIs
├── docs/
│   ├── assets/
│   │   ├── metro-preview.svg                       # Start Screen & Taskbar (Color Mode)
│   │   ├── metro-monochrome-preview.svg            # Start Screen & Taskbar (Monochrome Mode)
│   │   ├── metro-settings-preview.svg              # Settings View & Taskbar (Color Mode)
│   │   ├── metro-settings-monochrome-preview.svg   # Settings View & Taskbar (Monochrome Mode)
│   │   ├── metro-actioncenter-preview.svg          # Action Center & Taskbar over Workspace (Color)
│   │   ├── metro-actioncenter-monochrome-preview.svg # Action Center & Taskbar over Workspace (Monochrome)
│   │   └── startup-flow.svg                        # Boot & startup pipeline diagram
│   ├── KEYBINDS.md                  # Full keyboard shortcuts & gesture reference
│   └── ARCHITECTURE.md              # Detailed layer, service & script reference
├── config/
│   ├── hypr/                        # hyprland.lua, hypridle.conf, hyprlock.conf
│   ├── quickshell/metro/            # shell.qml, services/, components/, scripts/, icons/
│   ├── alacritty/alacritty.toml
│   ├── btop/btop.conf
│   ├── fastfetch/config.jsonc
│   └── fish/config.fish
└── system/
    ├── bin/metro-hotspot-ctl        # Optional AP hotspot helper
    └── greetd/metro-greeter/        # Minimal fingerprint / password-squares greetd login screen
```

> **Privacy & Security**: All runtime state, credentials, and personal certificates (`state.json`, `cam-auth.json`, `kdeconnect-device.txt`, `certs/`, `*.key`, `*.crt`, `*.pem`, `fish_variables`, `theme.json`, and `metro-core/target/`) are excluded via `.gitignore` and stripped by `sync.sh`.

---

## Dependencies (Arch / CachyOS)

### Core Desktop & Build Toolchain
```bash
sudo pacman -S hyprland quickshell hypridle hyprlock hyprsunset hyprpicker \
  alacritty dolphin btop fastfetch fish rust
```

### Shell Utilities & Integrations
```bash
sudo pacman -S brightnessctl wireplumber pipewire-pulse playerctl networkmanager \
  power-profiles-daemon wl-clipboard grim slurp wf-recorder ffmpeg tesseract \
  kdeconnect udiskie iw imagemagick tailscale qrencode
```

### Fonts
- UI: `Selawik` / `Selawik Light`
- Monospace: `Hack`

---

## Installation

Clone the repository and run the hardware-aware installer — it automatically backs up existing configs to `~/.config-backup-<timestamp>`, adapts `$HOME` paths, **auto-detects your primary monitor, GPU (Intel / AMD / NVIDIA), chassis (ThinkPad / Laptop / Desktop), Wi-Fi interface, and default browser**, and compiles `metro-core` to `~/.local/bin/metro-core`:

```bash
git clone https://github.com/pipajalann/metro-hyprland-dotfiles.git
cd metro-hyprland-dotfiles

# Preview detected hardware profile & planned changes without modifying anything
./install.sh --dry-run

# Install configs and build native Rust metro-core
./install.sh
```

Optional one-time system tuning scripts (inspect before running with `sudo`):
- **Silent Boot + Early KMS + Plymouth**: `sudo ~/.config/quickshell/metro/scripts/setup-silent-boot.sh`
- **Fingerprint Greeter Pre-Warm**: `sudo ~/.config/quickshell/metro/scripts/setup-greeter-fp.sh`
- **Intel i915 Gaming Boost** *(Intel GPU only)*: `sudo ~/.config/quickshell/metro/scripts/setup-i915-gaming.sh`
- **Tailscale HTTPS Certs & Monthly Auto-Renew**:
  ```bash
  sudo ~/.config/quickshell/metro/scripts/remote-control.sh https-setup
  sudo ~/.config/quickshell/metro/scripts/remote-control.sh https-timer
  ```

---

## Documentation

- [Keybinds & Gestures Reference](docs/KEYBINDS.md)
- [Shell Architecture & Helper Scripts](docs/ARCHITECTURE.md)

---

## Hardware Portability & Reference System
- **Works on any Arch / CachyOS laptop or desktop**: `install.sh` auto-detects primary monitor output (`hyprctl` / DRM sysfs), GPU vendor (`Intel`, `AMD`, or `NVIDIA` with automatic Wayland env vars), and installed browser; Metro Shell dynamically discovers `BAT*`, wireless interface (`wlan0`/`wlp*`), Intel (`coretemp`) & AMD (`k10temp`/`zenpower`) CPU temps, and fan sensors at runtime.
- **Reference hardware (ThinkPad T490)**: Tuned out of the box for `1920×1080 @ 100%` (`eDP-1`, Intel i5-8365U / UHD 620) with ThinkPad Battery Care (`85%`), fan RPM telemetry, and optional `throttled` support (automatically skipped on non-ThinkPad systems).

---

## Credits

- **UI Icons** — [IBM Carbon Icons](https://carbondesignsystem.com/elements/icons/library/) (`@carbon/icons` v11.94.0, [carbon-design-system/carbon](https://github.com/carbon-design-system/carbon)), Copyright IBM Corp., licensed under [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0).

## License

Released under the [MIT + No Capture License (MITNC-1.1)](LICENSE) (`LicenseRef-MITNC-1.1`, Source-Available).
