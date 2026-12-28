<div align="center">

# Desktop Metro UI

**A pure flat, Windows Phone / Metro-inspired Wayland desktop shell.**  
Built on **Hyprland 0.57+ (Lua)**, **Quickshell (QML)**, **IBM Carbon Icons**, and a **zero-crate Rust engine (`metro-core`)**.

<p>
  <img src="https://img.shields.io/badge/Hyprland-0.57%2B%20Lua-00aba9?style=flat-square" alt="Hyprland" />
  <img src="https://img.shields.io/badge/Shell-Quickshell%20QML-1e1e1e?style=flat-square" alt="Quickshell" />
  <img src="https://img.shields.io/badge/Engine-Rust%20metro--core-f0a30a?style=flat-square" alt="Rust metro-core" />
  <img src="https://img.shields.io/badge/Icons-IBM%20Carbon-0f62fe?style=flat-square" alt="IBM Carbon Icons" />
  <img src="https://img.shields.io/badge/Idle%20RAM-%3C%201%20GB-008a00?style=flat-square" alt="Idle RAM under 1 GB" />
  <img src="https://img.shields.io/badge/License-MITNC--1.1-333333?style=flat-square" alt="License" />
</p>

<p>
  <a href="#showcase">Showcase</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#rust-engine">Rust Engine</a> &nbsp;·&nbsp;
  <a href="#installation">Installation</a> &nbsp;·&nbsp;
  <a href="#documentation">Docs</a> &nbsp;·&nbsp;
  <a href="#credits">Credits</a>
</p>

<br />

<img src="docs/assets/metro-preview.svg" alt="Desktop Metro UI — Start Screen & Right Taskbar" width="100%" />

</div>

---

## Showcase

> Press **`Super + Shift + M`** anytime to toggle **High-Contrast Monochrome Mode** on the WM & shell while keeping all application windows in full color.

### Start Screen & Right Taskbar

| Color Mode | Monochrome Mode (`Super + Shift + M`) |
| :---: | :---: |
| ![Start Screen Color](docs/assets/metro-preview.svg) | ![Start Screen Monochrome](docs/assets/metro-monochrome-preview.svg) |

### Action Center & Workspace Overlay

| Color Mode | Monochrome Mode (`Super + Shift + M`) |
| :---: | :---: |
| ![Action Center Color](docs/assets/metro-actioncenter-preview.svg) | ![Action Center Monochrome](docs/assets/metro-actioncenter-monochrome-preview.svg) |

### Metro Settings (`Super + I`)

| Color Mode | Monochrome Mode (`Super + Shift + M`) |
| :---: | :---: |
| ![Settings Color](docs/assets/metro-settings-preview.svg) | ![Settings Monochrome](docs/assets/metro-settings-monochrome-preview.svg) |

<details>
<summary><strong>Boot &amp; Startup Pipeline</strong> (Power On → Silent Boot → Greeter → Desktop)</summary>
<br />
<img src="docs/assets/startup-flow.svg" alt="Boot and Startup Pipeline" width="100%" />
</details>

---

## Features

| Area | Highlights |
| :--- | :--- |
| **Pure Flat Metro Design** | `0px` corner radius, zero blur/shadow overhead, **100% verbatim IBM Carbon Icons (`32×32`)**, customizable shell opacity (`40–100%`), Dark/Light themes, custom accents, and shell-only Monochrome Mode. |
| **Right Vertical Taskbar** | `52px` auto-hide bar with Start button, **Windows-style hover window switcher** for grouped apps (`2+` windows), animated 3-sheet stacked workspace switcher, borderless red privacy/kill-switch icons (Cam, Remote, Rec, Mic), USB tray, and Carbon battery. |
| **Desktop Home & Lockscreen** | Minimalist click-through Desktop Home (clock, weather, media thumbnail — auto-hides whenever any window is open), Dolphin right-click *Set as Metro Wallpaper*, and a **2-stage Windows-style slide-up Lockscreen** (`WlSessionLock` + PAM + Fingerprint + Profile Photo). |
| **Action Center & Connectivity** | Merged Brightness ↔ Night Light slider, 150% headset volume boost, smart Wi-Fi auto-rescan, quiet Bluetooth known-device A2DP auto-connect, on-demand KDE Connect, AC ↔ Battery auto-power switching, and `400ms` touchscreen long-press everywhere. |
| **Hyprland 0.57+ Lua** | Directional workspace animations (`Super + 1/2` horizontal, `Super + 3/4` vertical), Auto Game Mode (iGPU boost + 0 gaps/animations + DND), Zen Mode, smart workspace compaction, and `cursor.no_warps = true`. |
| **Capture & Productivity** | Freeze Snip (`Super + Shift + S`) with annotation editor, scrolling stitcher, OCR (`Super + Shift + T`), Instant Screen Translate (`Super + Alt + T`), QR Reader, Pixel Ruler, Smart Clipboard (`Super + V`), Quick Notes (`Super + N`), File Drop QR, and Local Ports Monitor. |
| **Tailscale Remote Suite** | Zero open LAN ports: 30 FPS H.264 fMP4 Android PiP Screen View (`:8766`) with Prompt Bar, Stealth Lock (`0%` LCD + input lock), 2-way clipboard/upload, and 720p 2-way PipeWire Camera Intercom (`:8765`). |
| **Sub-1 GB Idle Footprint** | **~770–840 MB** fresh desktop stack — 100% Zero-Python runtime, lazy-loaded flyouts/shaders, native `udisks2` 1-click USB mount/eject, and warm `<5ms` Start Screen & Action Center. |

---

## Rust Engine

All always-on daemons, flyout helpers, capture stitchers, and Tailscale streaming servers compile into a **single `1.3 MB` zero-crate Rust binary** (`~/.local/bin/metro-core`) with **25 subcommands** and **zero Python runtime dependencies**.

It links only against `libc`, `libm`, and `libgcc_s`, loading OpenSSL dynamically via `dlopen` when TLS is active so Arch/CachyOS rolling updates never break the binary.

<details>
<summary><strong>View all 25 subcommands &amp; verified benchmarks (ThinkPad T490)</strong></summary>

<br />

| Category | Subcommands | Highlights & Verified Benchmarks |
| :--- | :--- | :--- |
| **Always-On Daemons** | `touch-gestures`, `hw-watch`, `audio-spectrum` | Raw evdev MT Protocol B (**19.6×** faster, ~1–2 MB RSS), parallel PipeWire/USB scanner (**7.5×** faster), 512-pt radix-2 FFT visualizer |
| **Clipboard, Notes & Capture** | `clip-store`, `notes`, `translate`, `qr-scan`, `album-colors`, `scroll-stitch` | `clip-store` (**30–51×** faster, 1.4–7 ms), atomic Quick Notes + checklists, EN ↔ ID Translate, screen QR Reader, `album-colors` (**56.3×** faster, 6 ms), raw PPM scroll stitcher |
| **Tailscale Remote Suite** | `screen-stream`, `cam-stream`, `file-share` | Zero-copy `Arc<Vec<u8>>` 30 FPS H.264 fMP4 PiP + Prompt Bar + Stealth Lock + `CLIP`/`UPLOAD`, 720p MJPEG + 2-way Intercom, 4 GB File Drop QR |
| **Connectivity & Audio** | `wifi-connect`, `bt-helper`, `hotspot-helper`, `kdeconnect-helper`, `audio-helper`, `ports-helper` | `audio-helper` (**4.4×** faster, 51 ms), `ports-helper` (**5.3–6.8×** faster, 18–22 ms), POSIX PTY Bluetooth agent (`auto-connect` + `--repair`), Hotspot telemetry & QR |
| **System & Desktop** | `display-helper`, `security-helper`, `cache-cleaner`, `wallpaper-helper`, `weather`, `notif-focus`, `agy-notify` | `wallpaper-helper` (**25.6×** faster, 5 ms), `security-helper` (**7.1×** faster, 22 ms), `display-helper` (**2.8×** faster), fprintd PTY enrollment, Open-Meteo + BeaconDB weather |

</details>

---

## Installation

Works on any **Arch / CachyOS** laptop or desktop. `install.sh` backs up existing configs to `~/.config-backup-<timestamp>`, adapts `$HOME` paths, **auto-detects your primary monitor, GPU (Intel / AMD / NVIDIA), chassis (ThinkPad / Laptop / Desktop), Wi-Fi interface, and default browser**, and builds `metro-core` to `~/.local/bin/metro-core`.

```bash
git clone https://github.com/pipajalann/metro-hyprland-dotfiles.git
cd metro-hyprland-dotfiles

# Preview detected hardware profile & planned changes (no files modified)
./install.sh --dry-run

# Install configs and compile native Rust metro-core
./install.sh
```

<details>
<summary><strong>Dependencies (Arch / CachyOS)</strong></summary>

```bash
# Core desktop & Rust toolchain
sudo pacman -S hyprland quickshell hypridle hyprlock hyprsunset hyprpicker \
  alacritty dolphin btop fastfetch fish rust

# Shell utilities & integrations
sudo pacman -S brightnessctl wireplumber pipewire-pulse playerctl networkmanager \
  power-profiles-daemon wl-clipboard grim slurp wf-recorder ffmpeg tesseract \
  kdeconnect udisks2 iw imagemagick tailscale qrencode
```

- **Fonts**: `Selawik` / `Selawik Light` (UI) · `Hack` (Monospace)

</details>

<details>
<summary><strong>Optional One-Time System Tuning</strong> (inspect before running with <code>sudo</code>)</summary>

- **Silent Boot + Early KMS + Plymouth**: `sudo ~/.config/quickshell/metro/scripts/setup/setup-silent-boot.sh`
- **Fingerprint Greeter Pre-Warm**: `sudo ~/.config/quickshell/metro/scripts/setup/setup-greeter-fp.sh`
- **Intel i915 Gaming Boost** *(Intel GPU only)*: `sudo ~/.config/quickshell/metro/scripts/setup/setup-i915-gaming.sh`
- **Tailscale HTTPS Certs & Monthly Auto-Renew**:
  ```bash
  sudo ~/.config/quickshell/metro/scripts/remote-control.sh https-setup
  sudo ~/.config/quickshell/metro/scripts/remote-control.sh https-timer
  ```

</details>

<details>
<summary><strong>Repository Structure</strong></summary>

```text
.
├── install.sh                    # Hardware-aware installer & Rust builder
├── sync.sh                       # Pull sanitized live ~/.config into repo
├── metro-core/                   # Zero-crate Rust engine v1.3.0 (25 subcommands)
│   ├── Cargo.toml
│   └── src/                      # Daemons, helpers, streaming servers & web UIs
├── config/
│   ├── hypr/                     # hyprland.lua, hypridle.conf, hyprlock.conf
│   ├── quickshell/metro/         # Quickshell Metro UI
│   │   ├── shell.qml             # Root IPC, overlays & lazy loaders
│   │   ├── services/             # ThemeState, SystemState, Weather, IBM Carbon Icons
│   │   ├── components/
│   │   │   ├── common/           # Reusable Metro primitives (tiles, switches, menus)
│   │   │   ├── shell/            # Taskbar, Start Screen, Settings, Lockscreen, Desktop Home
│   │   │   ├── flyouts/          # Action Center, Wi-Fi, Bluetooth, Audio, Clipboard, Notes
│   │   │   └── modals/           # Power, Keybinds, Snip/Editor, Party Mode, Security, QR
│   │   ├── scripts/              # Daily runtime wrappers
│   │   │   └── setup/            # Optional one-time root tuning & boot scripts
│   │   └── icons/                # Curated monochrome brand SVGs
│   ├── alacritty/                # alacritty.toml
│   ├── btop/                     # btop.conf
│   ├── fastfetch/                # config.jsonc
│   ├── fish/                     # config.fish
│   ├── kio/servicemenus/         # Dolphin "Set as Metro Wallpaper" action
│   └── pipewire/                 # Mic guard config
├── system/
│   ├── bin/metro-hotspot-ctl     # Optional AP hotspot helper
│   └── greetd/metro-greeter/     # Minimal fingerprint / password-squares greeter
└── docs/
    ├── KEYBINDS.md               # Full keyboard & gesture reference
    ├── ARCHITECTURE.md           # Layer, service & script architecture
    └── assets/                   # Color & Monochrome preview SVGs
```

> **Privacy & Security**: Runtime state, credentials, and personal TLS certificates (`state.json`, `cam-auth.json`, `certs/`, `*.key`, `*.crt`, `*.pem`, `fish_variables`, `theme.json`, `metro-core/target/`) are excluded via `.gitignore` and stripped by `sync.sh`.

</details>

---

## Documentation

- [**Keybinds & Gestures Reference**](docs/KEYBINDS.md) — Shortcuts, directional workspaces, touchpad & touchscreen gestures.
- [**Architecture Overview**](docs/ARCHITECTURE.md) — Boot pipeline, Hyprland Lua, Rust `metro-core`, and Quickshell layers.

> **Reference System**: Tuned out of the box on a **ThinkPad T490** (`1920×1080`, Intel i5-8365U / UHD 620, Battery Care 85%, fan telemetry), while dynamically adapting monitor, GPU, battery, thermal sensors, and browser on any Arch/CachyOS machine.

---

## Credits

- **UI Icons** — [IBM Carbon Icons](https://carbondesignsystem.com/elements/icons/library/) (`@carbon/icons` v11.94.0, [carbon-design-system/carbon](https://github.com/carbon-design-system/carbon)), Copyright IBM Corp., licensed under [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0).

## License

Released under the [MIT + No Capture License (MITNC-1.1)](LICENSE) (`LicenseRef-MITNC-1.1`, Source-Available).
