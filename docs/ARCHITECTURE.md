# Architecture Overview

![Boot and Startup Pipeline](assets/startup-flow.svg)

## 1. Boot & Login Layer (`system/` & `scripts/setup/`)

- **Silent Boot (`scripts/setup/setup-silent-boot.sh`)**: Early KMS (`i915` in `/etc/mkinitcpio.conf`), dual-boot GRUB with pixel-matched `1920×1080` `/boot/grub/cachyos-splash.png` (`gfxpayload=keep`, deferred `fbcon` takeover, silenced `10_linux` echo lines), Plymouth (`cachyos-bootanimation`, `ShowDelay=0`, `--retain-splash`), `ShowStatus=no`, `kernel.printk=0`, and zero-leak `/dev/tty1` handoff.
- **Metro Greeter (`system/greetd/metro-greeter/shell.qml` + `scripts/setup/setup-greeter-fp.sh`)**: 2-stage Windows-style Quickshell `greetd` login UI (Clock/Date curtain → Profile Photo, account name, boxless password squares & Carbon fingerprint icon) with `fprintd.service` pre-warmed and `pam_fprintd.so max-tries=3 timeout=10`.
- **System Polish & T490 Gaming Tuning (`scripts/setup/fix-system-polish.sh`, `setup-i915-gaming.sh`)**: Disables conflicting `thermald` when `throttled` is active, prevents mDNS port conflicts (`MulticastDNS=no` in `systemd-resolved`, keeping `avahi-daemon`), hardens `BAT0` udev rules, trims Snapper retention limits, enables ThinkPad Active Cooling (`thinkpad_acpi fan_control=1`), tunes `throttled` to Lenovo LITSSVC 27W AC / 15W Battery balance, sets `iwlwifi` / `iwlmvm` low-latency `power_scheme=1`, and deploys `metro-hotspot-ctl` with automatic 5 GHz → 2.4 GHz `P2P-GO` fallback.

## 2. Window Manager Layer (`config/hypr/`)

- **`hyprland.lua`** — Native Hyprland 0.57+ Lua configuration:
  - Monitor rules (`eDP-1` native 1080p + automatic external fallback) and lid-switch handlers (triggers `remote-control.sh lock` on close and unlocks stealth input/LCD on open).
  - Pure flat Metro look (`rounding = 0`, blur/shadow/wobble disabled, `cursor.no_warps = true`, `metro` cubic-bezier curves).
  - Autostarts Quickshell, `hypridle`, silent `remote-control.sh companion autostart`, and native Rust `wl-paste --watch ~/.local/bin/metro-core clip-store ...` (USB drives auto-mount via `metro-core hw-watch` + `udisks2`).
  - Custom `input.keyboard.key` handler for reliable solo Super tap and `Ctrl + Alt` terminal chord.
  - Auto Game Mode detector (`window.active`, `window.fullscreen`, `workspace.active`, `window.close`) with `_G.metroExitGameMode()` bridge for Quickshell sync.
  - Automatic workspace compaction on tiled window close (`compactAndFocusOnClose`).
- **`hypridle.conf`** — 5m dim → 10m lock (`remote-control.sh lock`) → 11m DPMS off → 30m suspend.
- **`hyprlock.conf`** — Metro-styled fallback lockscreen if Quickshell's `WlSessionLock` is unavailable.
- **`config/xdg-desktop-portal/hyprland-portals.conf`** — Lean portal routing (`default=hyprland;gtk`, unused D-Bus `Inhibit`/`Background` disabled) preventing `xdg-desktop-portal-kde` auto-spawn (~56 MB RAM saved).

## 3. Native Rust Engine (`metro-core/` → `~/.local/bin/metro-core`, v0.6.0)

Single LTO-stripped multi-call binary (**`1.5 MB`**, **26 subcommands**, **zero external crates**, **zero static OpenSSL linkage**, **0 `.py` files and 0 Python runtime calls** across the entire desktop shell):

- **Daemons & Realtime**:
  - `touch_gestures.rs` — Raw Linux `input_event` MT Protocol B frames from `/dev/input/event*` (ELAN touchscreen), edge & anti-pinch 2-finger swipes, auto-suppressed during Stealth Lock, guarded by `PR_SET_PDEATHSIG(SIGTERM)`.
  - `osk_kbd.rs` — On-demand Linux `/dev/uinput` virtual keyboard powering `MetroOsk.qml` (`0 MB` RAM when closed, `PR_SET_PDEATHSIG(SIGTERM)` + clean `UI_DEV_DESTROY` on exit).
  - `hw_watch.rs` — `/proc` webcam scanner, concurrent `pactl` mic capture detection, and removable USB drive mount/safe-eject.
  - `audio_spectrum.rs` — 16 kHz `s16le` `parec` monitor capture + 512-point radix-2 FFT with adaptive gain and 28 logarithmic bands.
- **Remote, Phone PWA & Transfer Servers**:
  - `companion.rs` — Tailscale-only HTTPS installable single-origin **Metro Companion PWA (`:8764`)** with Cookie Session Login (`HttpOnly; Secure; SameSite=Lax`), brute-force rate limiting, CSRF protection, `manifest.json`, stream-bypass `sw.js`, Android `share_target` (text/URL/files), Now Playing & PipeWire volume, 2-way clipboard, 50 MB upload, rear-camera Document Scanner + `POST /api/doc-ocr` (`~/Downloads/Scans/`), Open URL, native `/dev/uinput` **Remote Touchpad & Wireless Keyboard** (`/api/touchpad`), Quick Actions (Lock, audible Ring with volume/mute restore, Screenshot, Power Mode, Keep Awake), streaming loopback proxy to Screen Live (`/screen/`) & Camera Intercom (`/cam/`), 4-stage Tailscale/HTTPS guided setup detector, and zero-rebuild disk HTML overrides (`~/.config/quickshell/metro/web/{companion,screen,cam}.html`).
  - `screen_stream.rs` — Tailscale-only HTTP/HTTPS 30 FPS H.264 fMP4 screen streamer (`grim` seed + `wf-recorder --no-dmabuf` → zero-copy `Arc<Vec<u8>>` → `ffmpeg libx264` → Android PiP MSE), on-demand low-latency PipeWire desktop audio (`/audio` `parec` 32 kHz PCM, `0%` CPU when off), Prompt Bar, Stealth Lock + LCD blackout + failsafe unlock, 2-way `/clip`, and 50 MB `/upload`.
  - `cam_stream.rs` — Tailscale-only HTTP/HTTPS 720p MJPEG webcam streamer + 2-way PipeWire Intercom (`pw-cat` talk-chunk + `ffmpeg -f pulse` listen).
  - `file_share.rs` — Multi-threaded LAN File Drop QR server (`ports 1755..1764`) streaming downloads and multipart uploads up to 4 GB directly to/from disk.
  - `http_tls.rs` — HTTP/1.1 keep-alive parser with strict `413` protection, constant-time Basic Auth, and runtime `dlopen` OpenSSL TLS 1.3 (`libssl.so` → `.4` → `.3` → `.1.1`).
- **Capture, Clipboard, Notes & Visuals**:
  - `clip_store.rs` — Exclusive `flock` + atomic `0o600` JSON history, SHA-256 PNG deduplication, 12 secret/token matchers, and QR generation.
  - `notes_store.rs` — Exclusive `flock` + atomic `0o600` multi-note store (`~/.local/share/metro-notes/notes.json`) for Quick Notes (`Super + N`) with pinning and instant snippet append.
  - `translate.rs` — Bidirectional EN ↔ ID translator (`--to auto|id|en|...`) powering Screen Translate (`Super + Alt + T`), Clipboard Translate, and Start Screen `tr:` search.
  - `qr_scan.rs` — QR & barcode decoder (`ZXingReader` + `zbarimg` + upscaled high-contrast retry) classifying URLs, Wi-Fi QR credentials, and plain text for `QrScanModal`.
  - `lyrics.rs` — Synced LRC & plain lyrics fetcher (LRCLIB, cached in `~/.cache/metro-lyrics/`) plus Shazam-style audio recognition (`songrec` + PipeWire `ffmpeg`) powering `MetroLyrics`.
  - `scroll_stitch.rs` — Raw PPM (`grim -t ppm`) scrolling screenshot stitcher using coarse+fine MAD, NCC verification, sticky header/footer detection, and `magick` PNG output.
- **Connectivity, Audio & System Helpers**:
  - `wifi_connect.rs`, `bt_helper.rs` (POSIX PTY `bluetoothctl` agent + A2DP auto-connect + `--repair`), `hotspot_helper.rs` (AP station/lease telemetry, Wi-Fi QR data URI, and Tailscale MagicDNS FQDN lookup), `audio_helper.rs`, `ports_helper.rs` (native `/proc/net/tcp*` + inode→PID scanner).
  - `display_helper.rs` (Hyprland monitor modes + HDMI audio + `recover-internal`), `security_helper.rs` (POSIX PTY `fprintd-enroll` & `passwd` + `pkexec tee` greetd autologin), `cache_cleaner.rs`, `wallpaper_helper.rs`, `weather.rs` (BeaconDB + Open-Meteo), `notif_focus.rs`, `agy_notify.rs`.

## 4. Quickshell Metro Layer (`config/quickshell/metro/`)

### Entrypoint (`shell.qml`)
- Registers the `metro` IPC target (`qs ipc -c metro call metro <fn>`).
- Syncs remote `CAM`/`REM` indicators on startup via `remote-control.sh sync`.
- Runs `metro-core touch-gestures` when Touchscreen is enabled (0 MB RAM when OFF).
- Lazy-loads heavy panels via `Loader` (Start Screen overlay, flyouts, modals, screenshot tools, wallpaper) to keep idle RAM minimal.

### Core Singletons (`services/`)
- **`ThemeState.qml`**: Design tokens, Dark/Light theme, high-contrast Monochrome Mode, debounced atomic `state.json` persistence, Hyprland border/touchscreen sync, Night Light, AC/Battery auto-power preference (`autoPowerSwitch`), and remote/recording state.
- **`SystemState.qml`**: Native PipeWire audio & 150% boost, `brightnessctl`, ThinkPad battery/wattage/fan telemetry, Battery Care 85%, AC ↔ Battery auto-switch (`power-saver` + gentle dim on battery; `balanced` + brightness restore on AC), guarded MPRIS media state, Keep Awake (auto-armed for Game Mode, Recording, and Remote Screen), and `metro-core hw-watch` integration.
- **`WeatherService.qml`** & **`MetroIcons.qml`**: Periodic weather forecast + 100% verbatim IBM Carbon Icons (`@carbon/icons` v11.94.0, Apache-2.0) and curated monochrome app logos.

### Modular UI Components (`components/`)
- **`components/common/`**: Reusable 0px Metro primitives (`MetroTile`, `FlipTile`, `AppSlotTile`, `MetroAppIcon`, `MetroSwitch`, `MetroContextMenu`).
- **`components/shell/`**: Always-ready desktop surfaces (`RightTaskbar`, `TaskbarWindowPopup`, `StartScreenView`, `SettingsView`, `MetroDesktopHome`, `MetroLockscreen`, `MetroNotifications`, `MetroPolkitAgent`, `AltTabSwitcher`).
- **`components/flyouts/`**: Right-edge panels (`ActionCenter`, `WifiFlyout`, `BluetoothFlyout`, `HotspotFlyout`, `AudioFlyout`, `ClipboardFlyout`, `NotesFlyout`, `NotificationsFlyout`, `PortsFlyout`, `DisplayFlyout`, `CompanionFlyout`, `SystemTrayFlyout`).
- **`components/modals/`**: Modals & capture overlays (`PowerMenuModal`, `KeybindsModal`, `SecurityModal`, `CacheCleanerModal`, `SnapLayoutModal`, `FileShareModal`, `TranslateModal`, `QrScanModal`, `TileEditorModal`, `AvatarCropModal`, `MetroOsk`, `MetroSnipFreeze`, `MetroScreenshotEditor`, `MetroScrollCapture`, `MetroLyrics`).

### Shell Wrapper Scripts (`scripts/`)
All runtime QML flyouts, services, and modals call `metro-core` directly (**zero `.py` scripts, zero Python runtime calls**). Thin Bash wrappers handle systemd/Hyprland/CLI glue:
- **Daily Runtime (`scripts/`)**: `remote-control.sh` (systemd user units `metro-screen` / `metro-cam` with `ExecStopPost=`, Tailscale HTTPS cert setup & monthly auto-renew timer), `hotspot.sh`, `mirror-phone.sh`, `gpu-gamemode.sh`, `keep-awake.sh`, `step-level.sh`, `ensure-empty-ws.sh`, `screenshot.sh`, `screenrecord.sh`, `ocr-screen.sh`, `color-picker.sh`.
- **One-Time System Setup (`scripts/setup/`)**: Optional root provisioning & tuning scripts (`setup-silent-boot.sh`, `setup-greeter-fp.sh`, `setup-i915-gaming.sh`, `setup-daily-essentials.sh`, `fix-system-polish.sh`, `fix-touchpad.sh`).
