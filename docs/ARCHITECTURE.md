# Architecture Overview

![Boot and Startup Pipeline](assets/startup-flow.svg)

## 1. Boot & Login Layer (`system/` & `setup-*.sh`)

- **Silent Boot (`setup-silent-boot.sh`)**: Early KMS (`i915` in `/etc/mkinitcpio.conf`), silent GRUB (`fbcon=nodefer console=tty3 quiet splash` + silenced `10_linux` echo lines), Plymouth (`cachyos-bootanimation`, `ShowDelay=0`, `--retain-splash`), and clean `/dev/tty1` handoff.
- **Metro Greeter (`system/greetd/metro-greeter/shell.qml` + `setup-greeter-fp.sh`)**: Minimal Quickshell `greetd` login UI displaying only a clean fingerprint icon at idle and password sensor squares while typing, with `fprintd.service` pre-warmed and `pam_fprintd.so max-tries=3 timeout=10`.
- **System Polish (`fix-system-polish.sh`)**: Disables conflicting `thermald` when `throttled` is active, prevents mDNS port conflicts (`MulticastDNS=no` in `systemd-resolved`, keeping `avahi-daemon`), hardens `BAT0` udev rules, trims Snapper retention limits, and hardens `metro-hotspot-ctl` (disables Intel `iwlwifi` power-save during AP mode, opens KDE Connect + Tailscale direct ports).

## 2. Window Manager Layer (`config/hypr/`)

- **`hyprland.lua`** — Native Hyprland 0.57+ Lua configuration:
  - Monitor rules (`eDP-1` native 1080p + automatic external fallback) and lid-switch handlers (triggers `remote-control.sh lock` on close and unlocks stealth input/LCD on open).
  - Pure flat Metro look (`rounding = 0`, blur/shadow/wobble disabled, `metro` cubic-bezier curves).
  - Autostarts Quickshell, `hypridle`, `kdeconnectd`, `udiskie`, and native Rust `wl-paste --watch ~/.local/bin/metro-core clip-store ...`.
  - Custom `input.keyboard.key` handler for reliable solo Super tap and `Ctrl + Alt` terminal chord.
  - Auto Game Mode detector (`window.active`, `window.fullscreen`, `workspace.active`, `window.close`) with `_G.metroExitGameMode()` bridge for Quickshell sync.
  - Automatic workspace compaction on tiled window close (`compactAndFocusOnClose`).
- **`hypridle.conf`** — 5m dim → 10m lock (`remote-control.sh lock`) → 11m DPMS off → 30m suspend.
- **`hyprlock.conf`** — Metro-styled fallback lockscreen if Quickshell's `WlSessionLock` is unavailable.

## 3. Native Rust Engine (`metro-core/` → `~/.local/bin/metro-core`)

Single LTO-stripped multi-call binary (`~780 KB`, zero external crates, zero static OpenSSL linkage):

- **`touch_gestures.rs`** — Reads raw Linux `input_event` MT Protocol B frames directly from `/dev/input/event*` (ELAN touchscreen), emits edge & anti-pinch 2-finger swipes as JSON, and suppresses gestures while Stealth Lock (`/tmp/metro-locked-devices.json`) is active.
- **`hw_watch.rs`** — Scans `/proc` for active webcam descriptors, runs concurrent `pactl` mic capture detection, and manages removable USB drives via fast `/sys/block` pre-check + `lsblk` / `udisksctl` (`status`, `toggle-mic`, `usb-open`, `usb-eject`).
- **`audio_spectrum.rs`** — Captures 16 kHz `s16le` PCM from `parec` monitor sink and runs a 512-point radix-2 FFT with adaptive gain and 28 logarithmic bands.
- **`clip_store.rs`** — Exclusive `flock` + atomic `0o600` JSON history, SHA-256 PNG deduplication, 12 built-in secret/API-key regex-free matchers + Wayland password-manager hint detection, QR generation, and KDE Connect sharing.
- **`screen_stream.rs`** — Tailscale-only HTTP/HTTPS H.264 fMP4 screen streamer (`grim` instant seed + damage-tracked `wf-recorder --no-dmabuf -c rawvideo` → zero-copy `Arc<Vec<u8>>` feeder → `ffmpeg libx264 ultrafast zerolatency` → chunked MSE for Android PiP), Prompt Bar (`/type`, `/key`), Stealth Lock (`/input-lock` + LCD blackout + failsafe auto-unlock), 2-way `/clip`, and 50 MB `/upload` (`~/Downloads/From-Phone/`).
- **`cam_stream.rs`** — Tailscale-only HTTP/HTTPS 720p MJPEG webcam streamer + 2-way PipeWire Intercom (`POST /talk-chunk` → on-demand `pw-cat` 16 kHz s16le with auto-unmute & 1.8s idle reaper; `GET /audio` → on-demand `ffmpeg -f pulse` MP3 with client-side auto-duck).
- **`http_tls.rs`** — HTTP/1.1 keep-alive parser with strict `413 Payload Too Large` protection, constant-time Basic Auth, and runtime `dlopen` OpenSSL TLS 1.3 (`libssl.so` → `.4` → `.3` → `.1.1`).

## 4. Quickshell Metro Layer (`config/quickshell/metro/`)

### Entrypoint (`shell.qml`)
- Registers the `metro` IPC target (`qs ipc -c metro call metro <fn>`).
- Syncs remote `CAM`/`REM` indicators on startup via `remote-control.sh sync`.
- Runs `metro-core touch-gestures` when Touchscreen is enabled (0 MB RAM when OFF).
- Lazy-loads heavy panels via `Loader` (Start Screen overlay, flyouts, modals, screenshot tools, wallpaper) to keep idle RAM minimal.

### Core Singletons (`services/`)
- **`ThemeState.qml`**: Design tokens, Dark/Light theme, high-contrast Monochrome Mode, debounced atomic `state.json` persistence, Hyprland border/touchscreen sync, Night Light, AC/Battery auto-power preference (`autoPowerSwitch`), and remote/recording state.
- **`SystemState.qml`**: Native PipeWire audio & 150% boost, `brightnessctl`, ThinkPad battery/wattage/fan telemetry, Battery Care 85%, AC ↔ Battery auto-switch (`power-saver` + gentle dim on battery; `balanced` + brightness restore on AC), guarded MPRIS media state, Keep Awake (auto-armed for Game Mode, Recording, and Remote Screen), and `metro-core hw-watch` integration.
- **`WeatherService.qml`** & **`MetroIcons.qml`**: Periodic weather forecast + curated flat monochrome vector icons.

### Key UI Components (`components/`)
- **`RightTaskbar.qml`**: 52px auto-hide bar with uniform `38×24` active status badges (`CAM`, `REM`, `REC`, `MIC`), app switcher, workspace bars, USB tray, and clock.
- **`WifiFlyout.qml` & `BluetoothFlyout.qml`**: Auto-rescanning Wi-Fi panel (pauses during password entry) and Bluetooth panel with quiet known-device A2DP auto-connect before scanning.
- **Productivity & Modals**: `StartScreenView`, `SettingsView`, `ActionCenter`, `ClipboardFlyout`, `MetroSnipFreeze`, `MetroScreenshotEditor`, `MetroScrollCapture`, `MetroPartyMode`, `PortsFlyout`, `KdeConnectFlyout`, `FileShareFlyout`, `CacheCleanerModal`, `SecurityModal`, `MetroLockscreen`, `MetroPolkitAgent`.

### On-Demand Helper Scripts (`scripts/`)
All remaining Python/Bash scripts are strictly **on-demand (0 MB RAM at idle)**:
- **Remote & Networking**: `remote-control.sh` (systemd user units `metro-screen` / `metro-cam` with `ExecStopPost=`, Tailscale HTTPS cert setup & monthly auto-renew timer), `wifi-connect.py`, `bt-helper.py` (`connect`, `--repair`, `auto-connect`), `hotspot.sh`, `kdeconnect-helper.py`, `file-share-server.py`, `ports-helper.py`.
- **Display & System**: `display-helper.py`, `gpu-gamemode.sh`, `keep-awake.sh`, `step-level.sh`, `security-helper.py`, `cache-cleaner.py`, `wallpaper-helper.py`, `audio-helper.py`, `notif-focus.py`, `weather.py`, `album-colors.py`, `screenshot.sh`, `screenrecord.sh`, `scroll-stitch.py`, `ocr-screen.sh`, `color-picker.sh`.
