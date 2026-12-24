# Desktop Metro UI — Hyprland 0.57+ Lua & Quickshell Dotfiles

> **Windows Phone / Metro-inspired Wayland desktop shell** built on **CachyOS**, **Hyprland 0.57+ (native Lua config)**, and **Quickshell (QtQuick / QML)**.  
> Pure `0px` flat geometry, zero blur/shadow overhead, lazy-loaded overlays, and high-contrast monochrome mode.

![Hyprland](https://img.shields.io/badge/Hyprland-0.57%2B%20Lua-00aba9?style=flat-square)
![Quickshell](https://img.shields.io/badge/Shell-Quickshell%20QML-1e1e1e?style=flat-square)
![Wayland](https://img.shields.io/badge/Protocol-Wayland-0050ef?style=flat-square)
![OS](https://img.shields.io/badge/Distro-CachyOS%20%2F%20Arch-008a00?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-333333?style=flat-square)

---

## Highlights

### Design Language
- **Pure Flat Metro**: `0px` corner radius, zero blur, zero drop shadow, crisp `1px` borders, and snappy cubic-bezier `(0.1, 0.9, 0.2, 1.0)` animations.
- **High-Contrast Monochrome Mode (`Super + Shift + M`)**: Instantly switches the **WM & Metro Shell only** (Hyprland borders, taskbar, Start Screen, Action Center, flyouts, icons, wallpaper) into a stark **Black / Charcoal / Pure White** palette while keeping **all application windows 100% full color** and preserving real semantic alert colors (low battery, volume boost >100%, mute, high CPU temp, camera/mic privacy, `REC`, and destructive Power Menu confirmations).
- **Dark & Light Theme + Custom Accents**: Persistent theme state synced automatically with Hyprland borders and the optional `greetd` Metro greeter.

### Quickshell Metro Shell (`~/.config/quickshell/metro`)
- **Right Vertical Taskbar (52px, Auto-Hide)**: Single-panel layout with Start button, pinned/running apps, vertical workspace page indicator, live mic/camera privacy kill-switches, `REC`/`CAM`/`REM` stop badges, USB quick open/eject, unified system tray popout, and clock/notifications/timer trigger.
- **Start Screen & Live Tiles**: 3D flipping live tiles (RAM/CPU/Kernel, Weather + 3-day forecast, SSD usage, Battery wattage & runtime), real-time 28-bar PipeWire audio spectrum (auto-hides cleanly when paused/silent), customizable app tiles (right-click to change app/color), and instant search with built-in calculator, unit converter, and base converter (`hex`/`dec`/`bin`/`oct`).
- **Action Center (`4-finger swipe left` or taskbar click)**: Clock, Volume (with 150% headset boost) & Brightness sliders (2% steps), Night Light (`hyprsunset`, 0 MB RAM when off, 3500K–5000K presets), mini media player, removable USB manager, ThinkPad CPU temp/fan RPM readout, and 3×4 keyboard-navigable Quick Actions grid.
- **Built-in Capture & Productivity Suite**:
  - **Freeze Snip (`Super + Shift + S` / `Print`)**: Area screenshot + built-in annotation editor, scrolling screenshot stitcher, OCR text scanner (`Super + Shift + T`), screen recorder (`Super + Shift + R`), and hex color picker (`Super + Shift + C`).
  - **Clipboard Manager (`Super + V`)**: Text & image history with secret filtering, pinning, QR code generation, and send-to-phone via KDE Connect.
  - **File Drop QR (`Super + Shift + F`)**: Instant LAN file sharing between laptop and phone.
  - **Local Ports Monitor**: Detect and manage active local development servers.
  - **Safe Cache Cleaner (`Super + C`)**: Inspect and clean caches safely.
  - **Snap Layouts (`Super + Z`)**, **Universal Scratchpad / Kantong Aplikasi (`Super + ~` / `Super + Shift + ~`)**, **Windows-style Alt+Tab**, **Display / HDMI Switcher (`Super + P`)**, **Power Menu (`Super + Esc`)**, **Keybinds Cheat-Sheet (`Super + /`)**, **Native Lockscreen (`WlSessionLock` + PAM + Fingerprint)**, and **Polkit Agent**.

### Hyprland 0.57+ Lua Automation (`~/.config/hypr/hyprland.lua`)
- **Auto Game Mode** (`Super + Shift + G` manual or automatic for fullscreen games including Steam, Gamescope, Sober/Roblox, War Thunder, emulators): disables animations, gaps, borders, live tile flips, and enables DND + Keep Awake.
- **Zen / Focus Mode (`Super + Shift + Z`)**: `0` gaps, `0` border, quiet hours ON.
- **Smart Workspace Compaction**: Automatically compacts workspace numbers (`1, 2, 3...`) when tiled windows close, and opens core apps on fresh empty pages.
- **Solo Super Tap & `Ctrl + Alt` Terminal Chord**: Handled cleanly via `input.keyboard.key` without palm/touchpad inertia misfires.
- **Touchpad & Touchscreen Gestures**: 3-finger horizontal workspace swipe, 4-finger swipe down (Start Screen) / left (Action Center), plus optional zero-idle-CPU touchscreen edge/2-finger gesture daemon.

---

## Repository Structure

```text
.
├── README.md
├── LICENSE
├── .gitignore
├── install.sh                       # Safe installer (backs up existing configs & adapts $HOME)
├── sync.sh                          # Sync live ~/.config changes back into this repo
├── docs/
│   ├── KEYBINDS.md                  # Full keyboard shortcuts & gesture reference
│   └── ARCHITECTURE.md              # Shell services, components, and helper script map
├── config/
│   ├── hypr/
│   │   ├── hyprland.lua             # Hyprland 0.57+ native Lua configuration
│   │   ├── hypridle.conf            # Idle dim / lock / DPMS / suspend rules
│   │   └── hyprlock.conf            # Fallback Metro lockscreen
│   ├── quickshell/metro/
│   │   ├── shell.qml                # ShellRoot, IPC handlers, lazy-loaded windows
│   │   ├── services/                # ThemeState, SystemState, WeatherService, MetroIcons
│   │   ├── components/              # 35+ modular Metro QML components
│   │   ├── scripts/                 # Python & Bash helpers (audio, BT, Wi-Fi, HDMI, OCR, etc.)
│   │   ├── icons/                   # Local curated vector assets
│   │   └── state.example.json       # Sanitized example state (real state.json is gitignored)
│   ├── alacritty/alacritty.toml
│   ├── btop/btop.conf
│   ├── fastfetch/config.jsonc
│   └── fish/config.fish
└── system/
    └── greetd/metro-greeter/
        ├── shell.qml                # Optional Quickshell greetd login screen
        └── theme.example.json
```

> **Privacy & Security**: Personal runtime state (`state.json`, `cam-auth.json`, `fish_variables`, `theme.json`, and `__pycache__/`) is strictly excluded via `.gitignore`.

---

## Dependencies (Arch / CachyOS)

### Core Desktop
```bash
sudo pacman -S hyprland quickshell hypridle hyprlock hyprsunset hyprpicker \
  alacritty dolphin btop fastfetch fish
```

### Shell Utilities & Integrations
```bash
sudo pacman -S brightnessctl wireplumber pipewire-pulse playerctl networkmanager \
  power-profiles-daemon wl-clipboard grim slurp wf-recorder ffmpeg tesseract \
  kdeconnect udiskie iw python
```

### Fonts
- UI: `Selawik` / `Selawik Light` (Windows Phone / Metro typography)
- Monospace: `Hack`

---

## Installation

Clone the repository and run the installer (existing configs are automatically backed up to `~/.config-backup-<timestamp>`):

```bash
git clone https://github.com/pipajalann/metro-hyprland-dotfiles.git
cd metro-hyprland-dotfiles

# Preview what will be copied without modifying anything
./install.sh --dry-run

# Install configs (automatically adapts hardcoded $HOME paths)
./install.sh
```

Optional: copy `state.example.json` only if you want a clean starter state (your existing `state.json` is never overwritten):
```bash
cp config/quickshell/metro/state.example.json ~/.config/quickshell/metro/state.json
```

---

## Backing Up Live Changes (`sync.sh`)

Whenever you tweak your live Hyprland or Metro Shell configs, pull the latest changes cleanly into this repo:

```bash
cd ~/Projects/metro-hyprland-dotfiles
./sync.sh
git diff
git add -A && git commit -m "chore: sync desktop config" && git push
```

`sync.sh` automatically strips `__pycache__`, `*.pyc`, `*.bak`, `state.json`, `cam-auth.json`, and `fish_variables`.

---

## Documentation

- [Keybinds & Gestures Reference](docs/KEYBINDS.md)
- [Shell Architecture & Helper Scripts](docs/ARCHITECTURE.md)

---

## Hardware Notes (ThinkPad T490 Reference)
- Tuned for **1920×1080 @ 100% scale** (`eDP-1`) with automatic fallback for external HDMI/DisplayPort monitors via `Super + P`.
- Supports ThinkPad battery charge thresholds (`85%` Battery Care via `/sys/class/power_supply/BAT0/charge_control_*_threshold`), ThinkPad fan RPM telemetry, and `throttled` for Intel 8th-gen power-limit handling on Linux.

---

## License

Released under the [MIT License](LICENSE).
