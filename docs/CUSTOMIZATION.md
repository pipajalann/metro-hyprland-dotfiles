# Customization & Third-Party Apps Guide

Desktop Metro UI is designed to be **app-agnostic** and **safe to tweak** without losing your personal changes on updates.

---

## 1. Where to Tweak Everything

| What you want to change | Where to edit | Safe on update? |
| :--- | :--- | :--- |
| **Theme, Accent, Opacity, Wallpaper, Avatar, Startup Sound** | **Metro Settings (`Super + I`)** or `~/.config/quickshell/metro/state.json` | Yes (preserved by `install.sh`) |
| **Start Screen Tiles** | Right-click (or long-press) any tile → **Edit tile** | Yes (`state.json`) |
| **Hyprland Keybinds, Monitors, Gaps, Autostart** | Create **`~/.config/hypr/user.lua`** (loaded automatically at end of `hyprland.lua`) | Yes (never overwritten by `install.sh`) |
| **Phone Companion Web UI (`:8764`, `/screen/`, `/cam/`)** | Run `~/.config/quickshell/metro/scripts/remote-control.sh companion init-web` and edit `~/.config/quickshell/metro/web/*.html` | Yes (live reload on phone refresh — zero Rust rebuild!) |
| **Shell QML Components** | `~/.config/quickshell/metro/components/{common,shell,flyouts,modals}/` | Modular 4-folder layout |

---

## 2. Swapping Default Apps (Terminal, File Manager, Browser, Picker)

`install.sh` automatically detects your installed **Terminal**, **File Manager**, and **Browser**. You can also switch them anytime:

- **Hyprland shortcuts**: Override `terminal`, `fileManager`, or `browser` at the top of `~/.config/hypr/hyprland.lua` (or add custom `hl.bind(...)` lines in `~/.config/hypr/user.lua`).
  - Scratchpad (`Super + ~`) automatically adapts class flags for **`alacritty`**, **`kitty`**, **`foot`**, **`ghostty`**, and **`wezterm`**.
- **Metro Shell tiles & folders**:
  - Opening folders (Wallpapers, Gallery, File Drop uploads, mounted USB drives) uses **`xdg-open`**, automatically respecting your preferred file manager (`dolphin`, `thunar`, `nautilus`, `nemo`, `pcmanfm-qt`, `pcmanfm`).
  - Set `"defaultTerminal"` and `"defaultFileManager"` in `~/.config/quickshell/metro/state.json` if you want Start Screen's Terminal/Monitor tiles to launch e.g. `"kitty"` or `"foot"`.
- **File Picker dialogs**: Automatically uses **`kdialog`** if installed and falls back transparently to **`zenity`** (so pure GTK / non-KDE setups work with zero KDE packages!).

### Example `~/.config/hypr/user.lua`
```lua
-- Loaded automatically at the end of hyprland.lua (preserved across updates)
hl.config({
    general = {
        gaps_in  = 6,
        gaps_out = 10,
    },
})

-- Add your own shortcuts
hl.bind("SUPER + SHIFT + B", hl.dsp.exec_cmd("firefox"))
```

---

## 3. Customizing the Phone Companion PWA Live

Want to redesign the phone dashboard, add buttons, or tweak CSS without touching Rust?

```bash
~/.config/quickshell/metro/scripts/remote-control.sh companion init-web
```

This exports editable copies of `companion.html`, `screen.html`, and `cam.html` into `~/.config/quickshell/metro/web/` (never overwriting files you already edited). Edit any file and refresh on your phone — `metro-core` serves your live edits immediately.

---

## 4. Third-Party Package Tiers (Daily Use Reference)

Run `./install.sh --check` anytime for a read-only audit of what is installed or missing.

### Tier 1 — Core Shell (Required)
`hyprland` (0.57+ Lua), `quickshell`, `rust`, `wireplumber`, `pipewire-pulse`, `networkmanager`, `wl-clipboard`, `brightnessctl`, `hypridle`, `hyprlock`, `hyprsunset`, `udisks2`, `power-profiles-daemon`, `xdg-utils`

### Tier 2 — Swappable Daily Apps (Pick Your Favorites)
- **Terminal**: `alacritty` *(default)*, `kitty`, `foot`, `ghostty`, `wezterm`, or `konsole`
- **File Manager**: `dolphin` *(default)*, `thunar`, `nautilus`, `nemo`, `pcmanfm-qt`, or `pcmanfm`
- **Browser**: `zen-browser` *(default)*, `firefox`, `brave`, `chromium`, `vivaldi`, or `librewolf`
- **File Picker**: `kdialog` or `zenity`
- **System Monitor & Shell**: `btop`, `fastfetch`, `fish` (or `zsh`/`bash`)

### Tier 3 — Capture, Media & Productivity
`grim`, `slurp`, `imagemagick`, `wf-recorder`, `ffmpeg`, `tesseract`, `hyprpicker`, `playerctl`, `qrencode`, `zbar` / `zxing-cpp`

### Tier 4 — Optional Power Features (0 MB Idle When Unused)
- **`tailscale`**: Metro Companion Phone PWA (`:8764`), Screen Live PiP, Camera Intercom
- **`scrcpy` + `android-tools`**: USB Phone Screen Mirror (`Action Center → Connect`)
- **`hostapd` + `dnsmasq` + `iw`**: Wi-Fi AP Hotspot
- **`fprintd`**: Fingerprint unlock on Lockscreen & Greeter
