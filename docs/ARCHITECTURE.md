# Architecture Overview

## 1. Window Manager Layer (`config/hypr/`)

- **`hyprland.lua`** — Native Hyprland 0.57+ Lua configuration:
  - Monitor rules (`eDP-1` native 1080p + automatic external fallback) and clamshell lid-switch handlers.
  - Pure flat Metro look (`rounding = 0`, blur/shadow/wobble disabled, `metro` cubic-bezier curves).
  - Custom `input.keyboard.key` handler for reliable solo Super tap and `Ctrl + Alt` terminal chord.
  - Auto Game Mode detector (`window.active`, `window.fullscreen`, `workspace.active`, `window.close`) with `_G.metroExitGameMode()` bridge for Quickshell Action Center sync.
  - Automatic workspace compaction on tiled window close (`compactAndFocusOnClose`).
- **`hypridle.conf`** — 5m dim → 10m lock → 11m DPMS off → 30m suspend.
- **`hyprlock.conf`** — Metro-styled fallback lockscreen if Quickshell's `WlSessionLock` is unavailable.

## 2. Quickshell Metro Layer (`config/quickshell/metro/`)

### Entrypoint (`shell.qml`)
- Registers the `metro` IPC target (`qs ipc -c metro call metro <fn>`).
- Listens to Hyprland raw events (`workspace`, `monitoradded`, `monitorremoved`, `configreloaded`).
- Lazy-loads heavy panels via `Loader` (Start Screen overlay, flyouts, modals, screenshot tools, wallpaper) to keep idle RAM usage low.
- Manages top-level overlay surfaces: `RightTaskbar`, `MetroLockscreen`, `MetroNotifications`, `MetroPolkitAgent`, `AltTabSwitcher`, Toast, OSD, Low Battery popup, and Taskbar Tooltip.

### Core Singletons (`services/`)
- **`ThemeState.qml`**: Design tokens, Dark/Light theme, high-contrast Monochrome Mode (`hiAccent` / `hiAccentText` + preserved semantic alert colors), debounced atomic persistence to `state.json`, Hyprland border/touchscreen sync via `hyprctl eval`, Night Light (`hyprsunset`), hotspot/KDE Connect/notification/timer state, and tile overrides.
- **`SystemState.qml`**: Clock, native PipeWire audio & 150% headset boost, brightnessctl (2% steps), UPower + sysfs ThinkPad battery/wattage/fan telemetry, Battery Care 85%, power profiles, guarded native MPRIS media state, Keep Awake (`keep-awake.sh`), and mic/camera/USB privacy watcher.
- **`WeatherService.qml`**: Periodic weather + 3-day forecast fetcher.
- **`MetroIcons.qml`**: Curated monochrome vector icons for core desktop apps.

### Helper Scripts (`scripts/`)
- **Display & Hardware**: `display-helper.py` (Hyprland 0.57 Lua `hl.monitor` switcher & HDMI audio), `gpu-gamemode.sh` (auto power profile + Intel iGPU min clock boost during Game Mode), `hw-watch.py` (mic/cam/USB), `step-level.sh`, `keep-awake.sh`, `touch-gestures.py`, `fix-touchpad.sh`.
- **System Setup & Tuning (one-time `sudo` scripts)**: `setup-daily-essentials.sh` (packages + ThinkPad Battery Care 85%), `setup-i915-gaming.sh` (GRUB `i915.enable_psr=0/fbc=0` + `wheel` GPU clock & 10s `rcs0` timeout udev rule), `setup-silent-boot.sh` (silent GRUB, Early KMS `i915`, Plymouth `ShowDelay=0` & `--retain-splash`, silent Greetd), `setup-greeter-fp.sh` (boot fingerprint pre-warm & minimal Greeter UI), `fix-system-polish.sh` (mDNS/thermald/BAT0 cleanup).
- **Networking & Sharing**: `wifi-connect.py`, `bt-helper.py`, `bt-connect.sh`, `hotspot.sh`, `kdeconnect-helper.py`, `file-share-server.py`, `ports-helper.py`, `remote-control.sh`, `cam-stream.py`, `mirror-phone.sh`.
- **Capture & Productivity**: `screenshot.sh`, `screenrecord.sh`, `scroll-stitch.py`, `ocr-screen.sh`, `color-picker.sh`, `clip-store.py` (locked atomic JSON history with secret filtering), `cache-cleaner.py`, `security-helper.py`, `wallpaper-helper.py`, `audio-helper.py`, `audio-spectrum.py`, `notif-focus.py`, `ensure-empty-ws.sh`.
