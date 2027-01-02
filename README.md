<div align="center">

# Desktop Metro UI

**Pure flat Windows Phone / Metro desktop shell for Wayland.**  
Hyprland 0.57+ Lua · Quickshell QML · IBM Carbon Icons · Rust `metro-core`

<p>
  <a href="https://github.com/pipajalann/metro-hyprland-dotfiles/actions/workflows/ci.yml"><img src="https://github.com/pipajalann/metro-hyprland-dotfiles/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <img src="https://img.shields.io/badge/Hyprland-0.57%2B%20Lua-00aba9?style=flat-square" alt="Hyprland" />
  <img src="https://img.shields.io/badge/Shell-Quickshell%20QML-1e1e1e?style=flat-square" alt="Quickshell" />
  <img src="https://img.shields.io/badge/Engine-Rust%20metro--core-f0a30a?style=flat-square" alt="Rust metro-core" />
  <img src="https://img.shields.io/badge/Icons-IBM%20Carbon-0f62fe?style=flat-square" alt="IBM Carbon Icons" />
  <img src="https://img.shields.io/badge/Idle%20RAM-%3C%201%20GB-008a00?style=flat-square" alt="Idle RAM under 1 GB" />
  <img src="https://img.shields.io/badge/License-MITNC--1.1-333333?style=flat-square" alt="License" />
</p>

<p>
  <a href="#showcase">Showcase</a> &nbsp;·&nbsp;
  <a href="#metro-companion-phone-pwa">Companion PWA</a> &nbsp;·&nbsp;
  <a href="#features">Features</a> &nbsp;·&nbsp;
  <a href="#requirements">Install</a> &nbsp;·&nbsp;
  <a href="#troubleshooting">Troubleshooting</a> &nbsp;·&nbsp;
  <a href="#credits--license">Credits</a>
</p>

<br />

<img src="docs/assets/desktop-start.png" alt="Desktop Metro UI — Start Screen & Right Taskbar" width="100%" />

</div>

---

## Showcase

> Press **`Super + Shift + M`** anytime to toggle **High-Contrast Monochrome Mode** on the WM & shell while keeping all application windows in full color.

### Start Screen — Monochrome (`Super + Shift + M`)

<img src="docs/assets/desktop-start-mono.png" alt="Start Screen Monochrome" width="100%" />

### Desktop Home

<img src="docs/assets/desktop-home.png" alt="Desktop Home" width="100%" />

### Continuous Metro Mosaic Search (`Super + S`)

| Color | Monochrome |
| :---: | :---: |
| <img src="docs/assets/desktop-search.png" alt="Metro Mosaic Search Color" width="100%" /> | <img src="docs/assets/desktop-search-mono.png" alt="Metro Mosaic Search Monochrome" width="100%" /> |

### Action Center & Quick Panel

| Color | Monochrome |
| :---: | :---: |
| <img src="docs/assets/desktop-actioncenter.png" alt="Action Center Color" width="100%" /> | <img src="docs/assets/desktop-actioncenter-mono.png" alt="Action Center Monochrome" width="100%" /> |

### Metro Settings (`Super + I`)

| Color | Monochrome |
| :---: | :---: |
| <img src="docs/assets/desktop-settings.png" alt="Settings Color" width="100%" /> | <img src="docs/assets/desktop-settings-mono.png" alt="Settings Monochrome" width="100%" /> |

<details>
<summary><strong>Boot &amp; Startup Pipeline</strong> (Power On → Silent Boot → Greeter → Desktop)</summary>
<br />
<img src="docs/assets/startup-flow.svg" alt="Boot and Startup Pipeline" width="100%" />
</details>

---

## Metro Companion (Phone PWA)

Unlike traditional desktop rices that stop at the laptop screen, **Desktop Metro UI** ships with a built-in **installable phone companion app** powered by `metro-core companion` (`:8764`) over free **Tailscale HTTPS** — **no APK, no Play Store, no third-party cloud, and no open LAN ports**.

<div align="center">

| Companion Hub (Hybrid Metro UI) | Screen Live (30 FPS + Low-Latency Audio) |
| :---: | :---: |
| <img src="docs/assets/mobile-companion.jpg" alt="Metro Companion — Phone PWA Hub" width="290" /> | <img src="docs/assets/mobile-screenlive.png" alt="Metro Companion — Screen Live & Audio" width="290" /> |

</div>

- **Works from Anywhere** — Runs over free Tailscale Personal (WireGuard TLS 1.3), so you can control your laptop from mobile data or another Wi-Fi network.
- **Single-Origin Fullscreen Remote** — Tap **Screen Live** (`/screen/`) for 30 FPS H.264 PiP + on-demand low-latency PipeWire desktop audio (`parec` → Web Audio API, `0%` CPU when muted) + Prompt Bar + Stealth Lock, **Camera** (`/cam/`) for 720p + 2-way PipeWire Intercom, or **Remote Touchpad** (native `/dev/uinput` cursor movement, taps, 2-finger scroll, plus wireless **Keyboard & Slide Controls** `ESC / ← / → / SPACE / ENTER` + text input with zero extra tools) — all inside the same PWA with **one login**.
- **Built-in Document Scanner (PDF/JPG + OCR)** — Tap **Document Scanner** under *Transfer & Sync* to scan paper with your phone's rear HD camera: live 4-corner paper detection, precision draggable corners with a `2.2×` zoom loupe, perspective warp, shadow-removing **Magic / Color / B&W** filters, pure-JS multi-page PDF export straight to `~/Downloads/Scans/`, and one-tap **Indonesian + English OCR** directly to Metro Clipboard (`tesseract`).
- **Native Android Share Sheet (`share_target`)** — Share links, text, or files from any Android app directly to your laptop's clipboard or `~/Downloads/`.
- **Live Theme Sync & Zero-Rebuild Custom UI** — Automatically inherits your laptop's Metro accent color from `state.json`. Want your own phone layout? Copy `metro-core/src/assets/{companion,screen,cam}.html` to `~/.config/quickshell/metro/web/` and refresh on your phone — no Rust rebuild required.
- **1-Minute Guided Setup** — Open **Action Center → Connect**, click **CONNECT TAILSCALE** → **ENABLE HTTPS (PWA)** → tap **QR**, scan in Chrome Android, and tap **INSTALL**.

---

## Features

- **Pure Flat Metro Design** — `0px` corner radius, zero blur/shadow overhead, **100% verbatim IBM Carbon Icons (`32×32`)** with chromeless Hybrid Metro helper icons, customizable shell opacity (`40–100%`), Dark/Light themes, custom accents, and shell-only Monochrome Mode (preserving full-color profile photo).
- **Vertical Taskbar (Right / Left)** — `52px` auto-hide bar (switchable **Right / Left** in Settings for left-handed ergonomics, mirroring all 11 flyouts and opposing toast corners) with Start button, **Windows-style hover window switcher** for grouped apps (`2+` windows), animated 3-sheet stacked workspace switcher, borderless red privacy/kill-switch icons (Cam, Remote, Rec, Mic), USB tray, optional Touch Keyboard toggle, and Carbon battery.
- **Desktop Home, Lockscreen & Avatar Cropper** — Minimalist click-through Desktop Home (clock, date, weather, media thumbnail — auto-hides behind normal windows while staying visible with floating pinned PiP), Dolphin right-click *Set as Metro Wallpaper*, built-in **1:1 Interactive Avatar Cropper** (drag, scroll/pinch zoom, auto-synced to Start/Lockscreen/Greeter), and a **2-stage Windows-style slide-up Lockscreen** (`WlSessionLock` + PAM + Fingerprint) matched 1:1 with the `greetd` boot greeter.
- **Touchscreen & Action Center** — Zero-idle native `/dev/uinput` **Metro Virtual Keyboard (`MetroOsk`)**, 1-finger drag & 2-finger pinch-to-resize for **Picture-in-Picture**, mirrored Left/Right edge-swipes, Mouse Back/Forward navigation across all 11 flyouts, merged Brightness ↔ Night Light slider, 150% headset volume boost, smart Wi-Fi/BT/Tailscale onboarding, AC ↔ Battery auto-power, custom startup sound, and `400ms` long-press everywhere.
- **Hyprland 0.57+ Lua** — Directional workspace animations (`Super + 1/2` horizontal, `Super + 3/4` vertical), Auto Game Mode (iGPU boost + 0 gaps/animations + DND), Zen Mode, smart workspace compaction, and `cursor.no_warps = true`.
- **Capture & Productivity** — Freeze Snip (`Super + Shift + S`) with annotation editor, scrolling stitcher, OCR (`Super + Shift + T`), Instant Screen Translate (`Super + Alt + T`), QR Reader, Pixel Ruler, Smart Clipboard (`Super + V`), Quick Notes (`Super + N`), File Drop QR, and Local Ports Monitor.
- **Tailscale Remote Suite & Phone PWA** — Zero open LAN ports: installable single-origin **Metro Companion PWA (`:8764`)** with Android Share Sheet (`share_target`), Now Playing + Volume, Clipboard, File Upload, Open URL, Quick Actions, native `/dev/uinput` Remote Touchpad + Wireless Keyboard, and live zero-rebuild HTML overrides (`~/.config/quickshell/metro/web/`), plus integrated persistent-PiP 30 FPS H.264 Screen View (`/screen/`) and 720p 2-way Camera Intercom (`/cam/`).
- **Sub-1 GB Idle Footprint** — **~770–840 MB** fresh desktop stack — 100% Zero-Python runtime, lazy-loaded flyouts/shaders, native `udisks2` 1-click USB mount/eject, and warm `<5ms` Start Screen & Action Center.

> **Easter Egg** — Playing a song? Try **right-clicking the Music tile** on the Start Screen… *(bonus secret if `songrec` is installed: click the mic icon to see what happens).*

---

## Rust Engine

All always-on daemons, flyout helpers, capture stitchers, virtual input backends, and Tailscale streaming servers compile into a **single `1.5 MB` zero-crate Rust binary** (`~/.local/bin/metro-core`) with **26 subcommands** and **zero Python runtime dependencies**.

It links only against `libc`, `libm`, and `libgcc_s`, loading OpenSSL dynamically via `dlopen` when TLS is active so Arch/CachyOS rolling updates never break the binary.

<details>
<summary><strong>View all 26 subcommands &amp; verified benchmarks (ThinkPad T490)</strong></summary>

<br />

- **Always-On Daemons &amp; Virtual Input** (`touch-gestures`, `osk-kbd`, `hw-watch`, `audio-spectrum`) — Raw evdev MT Protocol B (**19.6×** faster, ~1–2 MB RSS), on-demand `/dev/uinput` **Metro Virtual Keyboard** (`0 MB` idle when closed), parallel PipeWire/USB scanner (**7.5×** faster), 512-pt radix-2 FFT visualizer.
- **Clipboard, Notes & Capture** (`clip-store`, `notes`, `translate`, `qr-scan`, `scroll-stitch`, `lyrics`) — `clip-store` (**30–51×** faster, 1.4–7 ms), atomic Quick Notes + checklists, EN ↔ ID Translate, screen QR Reader, raw PPM scroll stitcher, plus a hidden music surprise.
- **Tailscale Remote & Phone PWA** (`companion`, `screen-stream`, `cam-stream`, `file-share`) — Installable single-origin HTTPS **Metro Companion PWA (`:8764`)** with Android `share_target`, Media/Volume, Clipboard, Upload, Open URL, Quick Actions, and zero-login proxy to 30 FPS H.264 fMP4 PiP Screen View (`/screen/`) & 720p 2-way Intercom (`/cam/`); 4 GB LAN File Drop QR.
- **Connectivity & Audio** (`wifi-connect`, `bt-helper`, `hotspot-helper`, `audio-helper`, `ports-helper`) — `audio-helper` (**4.4×** faster, 51 ms), `ports-helper` (**5.3–6.8×** faster, 18–22 ms), POSIX PTY Bluetooth agent (`auto-connect` + `--repair`), Hotspot telemetry & QR.
- **System & Desktop** (`display-helper`, `security-helper`, `cache-cleaner`, `wallpaper-helper`, `weather`, `notif-focus`, `agy-notify`) — `wallpaper-helper` (**25.6×** faster, 5 ms), `security-helper` (**7.1×** faster, 22 ms), `display-helper` (**2.8×** faster), fprintd PTY enrollment, Open-Meteo + BeaconDB weather.

</details>

---

## Requirements

- **Arch-based distro** — Arch Linux, CachyOS, or EndeavourOS (`pacman`).
- **Hyprland 0.57+ (Lua)** — Config is written in native `hyprland.lua`; older `.conf`-only versions cannot load it.
- **Quickshell (Qt 6)** — Powers the taskbar, Start Screen, Action Center, Settings, lockscreen, and greeter.
- **Rust (`cargo`)** *(optional on `x86_64`)* — `install.sh` automatically downloads the SHA256-verified prebuilt `metro-core` binary from GitHub Releases; Rust is only needed for `--build-local`, unreleased `main` builds, or non-`x86_64`.
- **Fonts** — `Selawik` / `Selawik Light` (UI) and `Hack` (Monospace).
- **Normal user with `sudo`** — Run `./install.sh` as your regular user, not `root`.

> [!IMPORTANT]
> GPU drivers are never modified by `install.sh`. Make sure your Intel, AMD, or NVIDIA Wayland drivers are installed before starting Hyprland.

---

## Installation

Works on any **Arch / CachyOS** laptop or desktop. `install.sh` backs up existing configs to `~/.config-backup-<timestamp>`, adapts `$HOME` paths, **auto-detects your primary monitor, GPU (Intel / AMD / NVIDIA), chassis (ThinkPad / Laptop / Desktop), Wi-Fi interface, and default apps**, and installs `metro-core` to `~/.local/bin/metro-core` (using the SHA256-verified prebuilt `x86_64` release binary first, with automatic local Cargo build fallback).

### One-Line Install

```bash
# Full install: auto-installs packages (pacman + AUR), configs, metro-core & system helpers
curl -fsSL https://raw.githubusercontent.com/pipajalann/metro-hyprland-dotfiles/main/get.sh | bash -s -- --full

# Configs + Rust metro-core only (if you prefer managing packages & system helpers yourself)
curl -fsSL https://raw.githubusercontent.com/pipajalann/metro-hyprland-dotfiles/main/get.sh | bash

# Preview everything --full would touch first (read-only, no files modified)
curl -fsSL https://raw.githubusercontent.com/pipajalann/metro-hyprland-dotfiles/main/get.sh | bash -s -- --dry-run --full

# Read-only health check (binaries, fonts, input/uinput permissions, helpers, Tailscale)
curl -fsSL https://raw.githubusercontent.com/pipajalann/metro-hyprland-dotfiles/main/get.sh | bash -s -- --check
```

<details>
<summary><strong>Or clone manually</strong></summary>

```bash
git clone https://github.com/pipajalann/metro-hyprland-dotfiles.git
cd metro-hyprland-dotfiles

# Read-only health check (binaries, fonts, permissions, Rust engine, Tailscale)
./install.sh --check

# Preview detected hardware & planned actions (no files modified)
./install.sh --dry-run --full

# Recommended: full setup (pacman + AUR deps, configs, metro-core, uinput/hotspot/fprintd helpers)
./install.sh --full

# Or install only configs + Rust metro-core (use --deps to install packages without sudo system hooks)
./install.sh

# Roll back to your latest ~/.config-backup-* snapshot anytime
./install.sh --restore
```

</details>

<details>
<summary><strong>Dependencies (Arch / CachyOS — Manual Reference)</strong></summary>

```bash
# Core desktop, portals, file picker & Rust toolchain
sudo pacman -S --needed hyprland hypridle hyprlock hyprsunset hyprpicker \
  xdg-utils xdg-desktop-portal-hyprland xdg-desktop-portal-gtk \
  alacritty dolphin kdialog btop fastfetch fish rust ttf-hack

# Shell utilities, connectivity, capture, hotspot & fingerprint
sudo pacman -S --needed brightnessctl wireplumber pipewire-pulse playerctl \
  networkmanager bluez bluez-utils power-profiles-daemon udisks2 \
  wl-clipboard grim slurp wf-recorder ffmpeg tesseract iw imagemagick \
  qrencode zbar hostapd dnsmasq fprintd tailscale

# AUR / third-party packages (quickshell is already in CachyOS official repos)
paru -S --needed quickshell ttf-selawik songrec
```

> **Note**: `install.sh --full` installs all packages above automatically (checking `pacman` first, then `paru`/`yay` for AUR). Third-party package failures never abort config installation — see [Troubleshooting](#troubleshooting) below.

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
├── get.sh                        # One-line curl bootstrapper (clones & runs install.sh)
├── install.sh                    # Hardware-aware installer & Rust builder
├── sync.sh                       # Pull sanitized live ~/.config into repo
├── .github/workflows/
│   ├── ci.yml                    # GitHub Actions CI (cargo test/build + qe-check --static)
│   └── release.yml               # Prebuilt x86_64 metro-core & CHANGELOG release workflow
├── metro-core/                   # Zero-crate Rust engine v0.6.0 (26 subcommands)
│   ├── Cargo.toml
│   └── src/                      # Daemons, helpers, streaming servers & web UIs
├── scripts/
│   └── qe-check.sh               # Automated static + live runtime QE gate
├── config/
│   ├── hypr/                     # hyprland.lua, hypridle.conf, hyprlock.conf
│   ├── quickshell/metro/         # Quickshell Metro UI
│   │   ├── shell.qml             # Root IPC, overlays & lazy loaders
│   │   ├── services/             # ThemeState, SystemState, Weather, IBM Carbon Icons
│   │   ├── components/
│   │   │   ├── common/           # Reusable Metro primitives (tiles, switches, menus)
│   │   │   ├── shell/            # Taskbar, Start Screen, Settings, Lockscreen, Desktop Home
│   │   │   ├── flyouts/          # Action Center, Wi-Fi, Bluetooth, Audio, Clipboard, Notes
│   │   │   └── modals/           # Power, Keybinds, Snip/Editor, Live Lyrics, Security, QR
│   │   ├── scripts/              # Daily runtime wrappers
│   │   │   └── setup/            # Optional one-time root tuning & boot scripts
│   │   └── icons/                # Curated monochrome brand SVGs
│   ├── alacritty/                # alacritty.toml
│   ├── btop/                     # btop.conf
│   ├── fastfetch/                # config.jsonc
│   ├── fish/                     # config.fish
│   ├── kio/servicemenus/         # Dolphin "Set as Metro Wallpaper" action
│   ├── pipewire/                 # Mic guard config
│   └── xdg-desktop-portal/       # Lean Hyprland/GTK portal routing (hyprland-portals.conf)
├── system/
│   ├── bin/metro-hotspot-ctl     # Dual-band AP / P2P-GO hotspot controller
│   ├── greetd/metro-greeter/     # Minimal fingerprint / password-squares greeter
│   └── systemd/system-sleep/     # fprintd suspend/resume hook
└── docs/
    ├── CUSTOMIZATION.md          # Swappable apps, user.lua & PWA live HTML guide
    ├── KEYBINDS.md               # Full keyboard & gesture reference
    ├── ARCHITECTURE.md           # Layer, service & script architecture
    └── assets/                   # 1440p desktop & mobile showcase + architecture SVG
```

> **Privacy & Security**: Runtime state, credentials, and personal TLS certificates (`state.json`, `cam-auth.json`, `certs/`, `*.key`, `*.crt`, `*.pem`, `fish_variables`, `theme.json`, `metro-core/target/`) are excluded via `.gitignore` and stripped by `sync.sh`.

</details>

---

## Documentation

- [**Changelog**](CHANGELOG.md) — Version history from `v0.1.0` through `v0.6.0`.
- [**Customization & Swappable Apps Guide**](docs/CUSTOMIZATION.md) — Swap Terminal/File Manager/Browser, `~/.config/hypr/user.lua`, live Phone PWA HTML editing, and tiered package list.
- [**Keybinds & Gestures Reference**](docs/KEYBINDS.md) — Shortcuts, directional workspaces, touchpad & touchscreen gestures.
- [**Architecture Overview**](docs/ARCHITECTURE.md) — Boot pipeline, Hyprland Lua, Rust `metro-core`, and Quickshell layers.

> **Reference System**: Tuned out of the box on a **ThinkPad T490** (`1920×1080`, Intel i5-8365U / UHD 620, Battery Care 85%, fan telemetry), while dynamically adapting monitor, GPU, battery, thermal sensors, and browser on any Arch/CachyOS machine.

---

## Troubleshooting

Because several features rely on third-party Arch/AUR packages and Linux kernel subsystems, `install.sh --full` treats third-party errors as **non-fatal** and prints a summary at the end. Run `./install.sh --check` anytime to pinpoint what is missing.

### Shell & Quickshell

- **Shell does not start or fails after an update** — Check logs with `qs log -c metro --tail 40`, then do a clean restart: `pkill -x quickshell; sleep 0.4; hyprctl eval 'hl.exec_cmd("quickshell -c metro")'`.
- **Quickshell warns about Qt version mismatch** — Arch/CachyOS updated Qt 6 before `quickshell` was rebuilt. Rebuild it cleanly: `paru -S quickshell --rebuild` (or `yay -S quickshell --rebuild`).
- **Laptop keyboard/touchpad stays locked after Stealth Lock** — Close and reopen the lid, or run `~/.config/quickshell/metro/scripts/remote-control.sh input unlock`.

### Third-Party AUR & Optional Packages

- **No AUR helper (`paru` / `yay`) or AUR build fails (`quickshell`, `ttf-selawik`, `songrec`)** — Install `paru` (or `yay`) first, then install each third-party package individually so one broken PKGBUILD does not block the rest:
  ```bash
  paru -S --needed quickshell
  paru -S --needed ttf-selawik
  paru -S --needed songrec
  ```
  - If `ttf-selawik` is temporarily down on AUR, the shell still works using your system sans-serif font; run `fc-cache -f` after installing `Selawik` + `ttf-hack`.
  - If `songrec` fails to build, **Live Lyrics (LRCLIB)** still works normally — only microphone/audio fingerprinting (Shazam) requires `songrec`.
- **File picker ("Choose" button) does nothing, or QR Scanner / Recording fails** — Install the missing utility directly: `sudo pacman -S --needed kdialog zbar wf-recorder ffmpeg` (`zenity` also works as a file picker fallback).

### Permissions, Hardware & Services

- **Touchscreen gestures, Virtual Keyboard (OSK), or Phone Remote Touchpad do not respond** — All three require `input` group membership and write access to `/dev/uinput`:
  1. Verify with `groups | grep input` and `ls -l /dev/uinput` (should show `crw-rw---- ... input`).
  2. If missing, apply manually and **log out & log back in once** (group changes do not apply to the current session):
     ```bash
     sudo usermod -aG input "$USER"
     printf 'KERNEL=="uinput", MODE="0660", GROUP="input", OPTIONS+="static_node=uinput"\n' | sudo tee /etc/udev/rules.d/99-metro-uinput.rules
     sudo modprobe uinput && sudo udevadm control --reload-rules && sudo udevadm trigger --name-match=uinput
     ```
- **Wi-Fi Hotspot fails to start or drops Wi-Fi** — Requires `hostapd`, `dnsmasq`, and `/usr/local/bin/metro-hotspot-ctl` (installed by `./install.sh --full`). On single-radio Intel cards (e.g. Intel AC-9560) connected to 5 GHz Wi-Fi where AP mode is blocked by firmware `NO-IR`, `metro-hotspot-ctl` automatically falls back to a 2.4 GHz Wi-Fi Direct `P2P-GO` hotspot (`DIRECT-ME-*`) via `wpa_supplicant` (the QR code in Hotspot Flyout updates automatically); if your adapter lacks dual-channel P2P-GO support, connect Wi-Fi to 2.4 GHz or turn Wi-Fi off before starting the hotspot.
- **Fingerprint stops working after sleep/suspend or won't enroll** — Check sensor support with `fprintd-list "$USER"` (not all laptop readers have Linux `libfprint` drivers). If it works on boot but hangs after suspend, ensure `/etc/systemd/system-sleep/metro-fprintd-sleep` is installed (`./install.sh --full`) and restart `sudo systemctl restart fprintd`.
- **Phone PWA does not show "Install app" or Camera mic fails** — Android Chrome requires valid HTTPS. Run `sudo tailscale up`, enable **MagicDNS** and **HTTPS Certificates** at `https://login.tailscale.com/admin/dns`, then click **ENABLE HTTPS (PWA)** inside **Action Center → Connect**.

---

## Credits & License

### Credits

- **Core Stack** — [Hyprland](https://hyprland.org) (Wayland compositor), [Quickshell](https://quickshell.outfoxxed.me) (Qt 6 / QML shell toolkit), and [Tailscale](https://tailscale.com) (WireGuard mesh & Let's Encrypt HTTPS).
- **UI Icons** — [IBM Carbon Icons](https://carbondesignsystem.com/elements/icons/library/) (`@carbon/icons` v11.94.0, [carbon-design-system/carbon](https://github.com/carbon-design-system/carbon)), Copyright IBM Corp., licensed under [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0).
- **Weather & Geolocation** — [Open-Meteo](https://open-meteo.com) and [BeaconDB](https://beacondb.net) (keyless, privacy-friendly).
- **Design Inspiration** — Windows Phone 8 / Metro pure flat typography and live-tile language.
- **Showcase Wallpaper** — Background artwork shown in README screenshots was sourced from [Backiee](https://backiee.com) (*"Monochrome Anime Sketch Girl"*, not bundled in this repository); all artwork rights belong to the original artist — please open an issue for attribution or removal.

### License

Released under the [MIT + No Capture License (MITNC-1.1)](LICENSE) (`LicenseRef-MITNC-1.1`, Source-Available).  
Free to use, copy, modify, and redistribute for personal or commercial use, subject to preserving the copyright/license notice and Section 2 No-Capture terms.
