# Changelog

All notable changes to **Desktop Metro UI** are documented in this file.  
Versioning follows [Semantic Versioning](https://semver.org/) (`vMAJOR.MINOR.PATCH`).

## [v0.6.0] — 2026-12-31

### Added
- **Metro Companion Document Scanner (`companion.html`, `companion.rs`)**:
  - Fullscreen AMOLED rear-camera document scanner under **Transfer & Sync** with ~22 FPS live 4-corner paper detection, hardware flash toggle, and draggable 4-corner precision crop with an auto-dodging `2.2×` zoom loupe.
  - Pure-JS 3×3 homography perspective warp, `O(1)` sliding-window shadow-removal filters (**COLOR**, **MAGIC**, **B&W**), `90°` rotation, multi-page batching, and pure-JS PDF 1.4 export straight into **`~/Downloads/Scans/`** (or local phone download).
  - New authenticated `POST /api/doc-ocr` endpoint piping scanned pages to `tesseract` (`ind+eng` with `eng` fallback), copying extracted text directly to **Metro Clipboard** and displaying it on the phone.
- **Prebuilt `metro-core` Release Pipeline (`.github/workflows/release.yml`, `install.sh`)**:
  - Automatically builds and attaches `metro-core-linux-x86_64` + `.sha256` (built on `ubuntu-22.04` glibc 2.35 baseline) and extracts release notes directly from `CHANGELOG.md` on every `v*` tag push.
  - `install.sh` downloads and verifies the prebuilt `x86_64` binary first (eliminating the ~300 MB Rust toolchain requirement on standard installs), falling back seamlessly to local `cargo build --release` when offline, non-`x86_64`, `--build-local`, or when `main` is ahead of the latest release.
- **Full One-Command Installer & Third-Party Troubleshooting (`install.sh`, `README.md`)**:
  - Added `--deps` (auto-installs official `pacman` + AUR packages via `paru`/`yay`, conflict-safe with `rustup`, `quickshell-git`, and manual `Selawik` fonts) and `--full` (also configures `input` group, `/etc/udev/rules.d/99-metro-uinput.rules`, `metro-hotspot-ctl`, `metro-fprintd-sleep`, and core systemd services).
  - Expanded `--check` to verify `zbarimg`, `bluetoothctl`, `hostapd`, `dnsmasq`, `fprintd-verify`, `songrec`, `input` group, `/dev/uinput` permissions, and system helpers, plus structured third-party troubleshooting notes in `README.md`.
- **Interactive Start Screen Layout Editor (`ThemeState.qml`, `StartScreenView.qml`, `TileEditorModal.qml`)**:
  - Reorder tiles (`←` / `→`), swap tiles between `main & system` and `media & shortcuts` groups, resize between `Medium (1×1)` and `Wide (2×1)`, and restore defaults via **Reset Layout** (persisted in `state.json`).
  - Accessible both live on-tile via the chromeless **Edit Layout** icon in the Start Screen header (preserving Music right-click → Live Lyrics and Battery right-click → Power Profile) and inside `TileEditorModal` for App Slot tiles.
- **Live System Uptime Telemetry (`SystemState.qml`, `StartScreenView.qml`)**:
  - Reads `/proc/uptime` inside the existing `statsProc` poll (zero extra subprocesses) and displays compact uptime (`up 3h 18m` / `up 2d 5h`) directly on the CPU tile.

### Changed & Fixed
- **Split Static RAM & CPU Tiles (`StartScreenView.qml`, `ThemeState.qml`)**: Replaced the combined RAM/CPU FlipTile with two always-visible side-by-side static tiles (**RAM** in Teal + **CPU & Uptime** in Emerald), with automatic `state.json` migration from legacy `tile_monitor`.
- **Dynamic Single Empty Workspace Cap (`hyprland.lua`)**: Caps empty workspaces to at most one Desktop Home beyond the highest occupied workspace across keyboard binds, mouse scroll, 3-finger touchpad swipes, and 2-finger touchscreen swipes (ignoring pinned PiP windows).
- **Snappier Auto-Hide Taskbar Reveal (`RightTaskbar.qml`)**: Reduced edge dwell (`150ms → 45ms`), slide animation (`150ms → 110ms`), and click guard (`200ms → 90ms`), and widened the hidden edge trigger (`3px → 4px`).
- **Code Hygiene & Safety (`metro-core`, `companion.html`, Quickshell)**: Deduplicated shared Rust helpers (`sys::url_encode`, `sys::metro_toast`, `http_tls::read_accent_color`), resolved all `cargo clippy` warnings, made upload filename truncation UTF-8 char-boundary safe, removed dead code across `companion.html` and Quickshell, and synced live paper overlay fill with `--accent`.

---

## [v0.5.1] — 2026-12-30

### Changed
- **Continuous Metro Mosaic Search / All Apps (`StartScreenView.qml`)**:
  - Replaced the uniform search grid with a strict A–Z reading-order, zero-hole Metro Mosaic featuring interlocking `1×1` Small quads/trios, `2×1` Mini-Wide horizontal tiles, `2×2` Medium, `4×2` Wide, and edge-anchored `4×4` Large tiles.
  - Embedded `★`, `A`–`Z`, `#` directly inside the mosaic as `2×2` accent Letter Tiles; clicking any Letter Tile opens a Windows Phone-style A–Z Jump Overlay.
  - Added spatial keyboard navigation, Monochrome Mode adaptation, and hover label pills on `1×1` Small tiles.
- **Docs & Visual Previews**: Updated `metro-companion-preview.svg` with the full-width Remote Touchpad banner and refreshed `README.md`.

### Fixed
- **Color-Accurate Screen Recording (`screenrecord.sh`)**: Encodes `libx264` with explicit `yuv420p` and BT.709 color tags (+ even-dimension crop) to eliminate washed-out recordings.
- **Fingerprint Sleep Hook (`system/systemd/system-sleep/metro-fprintd-sleep`, `MetroLockscreen.qml`)**: Resets `fprintd` across suspend/resume and guards against `already claimed` sensor locks.
- **Mouse Back/Forward Without Blocking Touch (`FlyoutMouseNav.qml`)**: Switched from `TapHandler` to `MouseArea` (`Qt.BackButton | Qt.ForwardButton`, `hoverEnabled: false`) so mouse side buttons and touchscreen taps both work reliably across all 11 flyouts.
- **Startup Sound, Companion Autostart & Weather Tile (`ThemeState.qml`, `remote-control.sh`, `StartScreenView.qml`)**: Fixed `playStartupSound` `pkill -f` self-kill (`^ffplay -nodisp -autoexit`), added a 30s Wi-Fi + `tailscale0` wait-loop for `companion autostart` on boot, and removed a stale `cityInput` focus call on Weather tile right-click.

---

## [v0.5.0] — 2026-12-29

### Added
- **Metro Live Lyrics & Shazam Audio Recognition (`metro-core lyrics` + `MetroLyrics.qml`)** (replaces Party Mode):
  - Dedicated fullscreen Metro karaoke stage (right-click **Music Tile** on Start Screen, lazy-loaded `0 MB` idle).
  - Auto-detects MPRIS track metadata, cleans YouTube/Spotify title noise, prioritizes **synced LRC** over plain lyrics from **LRCLIB** (zero API key, cached locally in `~/.cache/metro-lyrics/`), and supports click-to-seek, manual search (`/`), copy lyrics, and timing offset nudge (`[` / `]`).
  - **Shazam-style audio recognition** (`Mic` button: left-click / `L` listens 5.5s to laptop audio; right-click / `M` listens to microphone via optional `songrec` + PipeWire `ffmpeg`), extracting title, artist, album, cover art, fallback lyrics, and auto-syncing playback offset for Music Videos and long YouTube playlists.
  - **SoundCloud-style Live Audio Visualizer Seekbar**: 1-node `Canvas` rendering ~120 fine `2px` FFT bars with 3-tap spatial smoothing, 30 FPS smooth decay, and 1-pixel accurate click/drag seeking.
- **Automated QE Pre-Release Checker (`scripts/qe-check.sh`)**: runs Stage 1 static/build/hygiene checks (`--static` for CI) and Stage 2 live config drift, Quickshell log error, Polkit registration, and daemon/RSS verification in one command; integrated into `.github/workflows/ci.yml`.

### Changed
- **Hybrid Metro Icon Grammar**: unified all 11 Quick Panel flyouts, `MetroLyrics`, `AvatarCropModal`, `SecurityModal`, and `MetroPolkitAgent` to chromeless boxless helper/navigation/eye icons (`30–38px` tap targets with accent hover), reserving solid accent blocks exclusively for Primary CTAs, Play/Pause, and Live Tiles.
- **Verbatim Carbon Battery Tile & Full-Color Avatar**: replaced Start Screen manual battery rectangle with verbatim IBM Carbon battery glyphs (showing charging bolt only when `isCharging` is true, fixing Battery Care `On AC` display) and kept profile photos in full color during Monochrome Mode on Start Screen and Lockscreen.
- **Settings Alignment**: reordered `taskbar side` to `LEFT | RIGHT` and `quiet hours` to `ON | OFF` (with matching keyboard arrow navigation).

### Fixed
- **Persistent Phone Screen Live PiP** (`companion.html`, `screen.html`, `http_tls.rs`): hosts `/screen/` inside a persistent same-origin overlay (`X-Frame-Options: SAMEORIGIN`) so Android Picture-in-Picture stays alive when returning to the Companion Hub (including Android gesture-back).
- **Touchscreen Flyout Taps** (`FlyoutMouseNav.qml`): restricted Mouse Back/Forward `TapHandler` to `PointerDevice.Mouse` so touchscreen taps work across all 11 flyouts.
- **Polkit Touch OSK** (`MetroPolkitAgent.qml`, `shell.qml`): auto-opens `MetroOsk` cleanly above Polkit when Touch Keyboard is enabled and auto-closes on submit/cancel without an inline keyboard box.
- **Wi-Fi & Hotspot Coexistence** (`SystemState.qml`, `WifiFlyout.qml`, `wifi_connect.rs`, `metro-hotspot-ctl`): skipped `ap0` in `/sys/class/net/*/wireless` scans so Wi-Fi never falsely shows Disconnected while Hotspot is active, reported clear Hotspot band-lock guidance on failed Wi-Fi switches, disabled `wlan0` power_save before AP bringup, waited briefly for reconnecting `wlan0` to avoid channel deadlocks, and removed stale KDE Connect iptables rules.

---

## [v0.4.0] — 2026-12-29

### Added
- **Wireless Keyboard & Presentation Controls in Phone Remote Touchpad**:
  - Toggleable `KEY` drawer inside the AMOLED **Remote Touchpad** overlay (`companion.html`) featuring `ESC`, `←`, `→`, `SPACE`, `BKSP`, `ENT` quick/slide buttons and a direct text typing bar (`SEND` / `+ENT`).
  - Reuses the native zero-crate Linux `/dev/uinput` virtual keyboard (`osk_kbd::VirtualKeyboard`) lazily inside `metro-core companion` (`POST /api/touchpad` `key` & `text` events, with `wl-copy` + `Ctrl+V` fallback for non-ASCII Unicode).
- **Mirrored Left-Edge Touchscreen Swipes**:
  - `touch-gestures` now reads `taskbarPosition` from `state.json` on edge touches, mirroring right-edge Taskbar & Action Center swipes to the left edge when **Taskbar Side: LEFT** is active.
- **Project Changelog & Updated README**: Added `CHANGELOG.md` and refreshed `README.md` to showcase Left/Right mirroring, 1:1 Avatar Cropper, Zero-Idle Metro OSK, Touch PiP drag/pinch, and Wireless Touchpad+Keyboard.

---

## [v0.3.0] — 2026-12-29

### Added
- **Zero-Idle Metro Virtual Keyboard (`metro-core osk-kbd` + `MetroOsk.qml`)**:
  - Pure flat `0px` on-screen keyboard backed directly by Linux `/dev/uinput` (`WlrKeyboardFocus.None`, works across browsers, terminals, Dolphin, and XWayland without stealing focus).
  - Lazy-loaded (`0 MB` idle when closed) with QWERTY, double-tap `CAPS`, `&123`/`#+=` symbol layers, auto-repeating `BKSP`/arrows, and `ESC`/`TAB`/`CTRL`/`ALT`/`ALL`/`COPY`/`PASTE`/`DEL` utility row.
  - Ergonomic triggers: swaps Action Center `Clipboard` tile to `Keyboard` (400ms hold/right-click opens Clipboard or hides Keyboard button) + adds a taskbar IBM Carbon `<Keyboard />` icon when `Touchscreen` and `Touch Keyboard` are enabled in `Settings → Shell`.
- **Touchscreen Picture-in-Picture Drag & Pinch-to-Resize (`touch_gestures.rs`)**:
  - 1-finger drag (`>= 16px` deadzone preserving Play/Pause/Close taps) moves floating PiP windows via Hyprland 0.57 Lua Unix socket IPC (`< 0.2ms`).
  - 2-finger pinch smoothly resizes PiP while preserving aspect ratio and clamping within monitor bounds.

### Fixed
- Added Linux kernel `PR_SET_PDEATHSIG(SIGTERM)` to `osk-kbd` and `touch-gestures` plus clean `Process` teardown in `MetroOsk.qml` to prevent orphan daemons.
- Automatically close `MetroOsk` and `AvatarCropModal` when locking the screen (`Super + L`).

---

## [v0.2.0] — 2026-12-29

### Added
- **Full Left / Right Taskbar & Flyout Mirroring** (`Settings → Shell → taskbar side`): mirrors the `52px` taskbar, auto-hide edge hotspot, hover window switcher, system tray, tooltips, margins, all 11 Quick Panel flyouts, and flips toasts/notifications to the opposite top corner.
- **Interactive 1:1 Profile Photo Cropper** (`AvatarCropModal.qml` + `metro-core wallpaper-helper crop-avatar`): drag-to-pan, wheel/slider/pinch zoom (`1.0×–4.0×`), EXIF auto-orient, `512×512` PNG export synced to Start Screen, Lockscreen, and `greetd` greeter.
- **Action Center Notifications & Mouse Back/Forward Navigation**: tap Clock/Date or 400ms long-press `Quiet hours` to open Notifications, `←` Back button in `NotificationsFlyout`, and transparent `FlyoutMouseNav` (`Qt.BackButton | Qt.ForwardButton`) across all 11 flyouts.

---

## [v0.1.0] — 2026-12-29

### Added
- Initial stable release of **Desktop Metro UI** on **Hyprland 0.57+ Lua**, **Quickshell (Qt 6 / QML)**, **100% verbatim IBM Carbon Icons**, and the single-binary zero-crate Rust engine **`metro-core`**.
- Pure flat `0px` Start Screen, Monochrome Mode (`Super + Shift + M`), Desktop Home (stays visible with pinned PiP), 2-stage Windows-style Lockscreen & matched `greetd` greeter, and custom startup sound.
- Single-origin Tailscale HTTPS **Metro Companion Phone PWA (`:8764`)** with Cookie Session Login, rate limiting, CSRF guard, Android `share_target`, Screen Live (`/screen/`), Camera Intercom (`/cam/`), and native `/dev/uinput` Remote Touchpad.
- Hardware-aware `get.sh` / `install.sh` (`--check`, `--dry-run`, `--restore`), swappable apps (`~/.config/hypr/user.lua`), and GitHub Actions CI.
