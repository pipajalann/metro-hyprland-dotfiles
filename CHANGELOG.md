# Changelog

All notable changes to **Desktop Metro UI** are documented in this file.  
Versioning follows [Semantic Versioning](https://semver.org/) (`vMAJOR.MINOR.PATCH`).

## [v1.3.0] — 2026-12-29

### Added
- **Wireless Keyboard & Presentation Controls in Phone Remote Touchpad**:
  - Toggleable `KEY` drawer inside the AMOLED **Remote Touchpad** overlay (`companion.html`) featuring `ESC`, `←`, `→`, `SPACE`, `BKSP`, `ENT` quick/slide buttons and a direct text typing bar (`SEND` / `+ENT`).
  - Reuses the native zero-crate Linux `/dev/uinput` virtual keyboard (`osk_kbd::VirtualKeyboard`) lazily inside `metro-core companion` (`POST /api/touchpad` `key` & `text` events, with `wl-copy` + `Ctrl+V` fallback for non-ASCII Unicode).
- **Mirrored Left-Edge Touchscreen Swipes**:
  - `touch-gestures` now reads `taskbarPosition` from `state.json` on edge touches, mirroring right-edge Taskbar & Action Center swipes to the left edge when **Taskbar Side: LEFT** is active.
- **Project Changelog & Updated README**: Added `CHANGELOG.md` and refreshed `README.md` to showcase Left/Right mirroring, 1:1 Avatar Cropper, Zero-Idle Metro OSK, Touch PiP drag/pinch, and Wireless Touchpad+Keyboard.

---

## [v1.2.0] — 2026-12-29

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

## [v1.1.0] — 2026-12-29

### Added
- **Full Left / Right Taskbar & Flyout Mirroring** (`Settings → Shell → taskbar side`): mirrors the `52px` taskbar, auto-hide edge hotspot, hover window switcher, system tray, tooltips, margins, all 11 Quick Panel flyouts, and flips toasts/notifications to the opposite top corner.
- **Interactive 1:1 Profile Photo Cropper** (`AvatarCropModal.qml` + `metro-core wallpaper-helper crop-avatar`): drag-to-pan, wheel/slider/pinch zoom (`1.0×–4.0×`), EXIF auto-orient, `512×512` PNG export synced to Start Screen, Lockscreen, and `greetd` greeter.
- **Action Center Notifications & Mouse Back/Forward Navigation**: tap Clock/Date or 400ms long-press `Quiet hours` to open Notifications, `←` Back button in `NotificationsFlyout`, and transparent `FlyoutMouseNav` (`Qt.BackButton | Qt.ForwardButton`) across all 11 flyouts.

---

## [v1.0.0] — 2026-12-29

### Added
- Initial stable release of **Desktop Metro UI** on **Hyprland 0.57+ Lua**, **Quickshell (Qt 6 / QML)**, **100% verbatim IBM Carbon Icons**, and the single-binary zero-crate Rust engine **`metro-core`**.
- Pure flat `0px` Start Screen, Monochrome Mode (`Super + Shift + M`), Desktop Home (stays visible with pinned PiP), 2-stage Windows-style Lockscreen & matched `greetd` greeter, and custom startup sound.
- Single-origin Tailscale HTTPS **Metro Companion Phone PWA (`:8764`)** with Cookie Session Login, rate limiting, CSRF guard, Android `share_target`, Screen Live (`/screen/`), Camera Intercom (`/cam/`), and native `/dev/uinput` Remote Touchpad.
- Hardware-aware `get.sh` / `install.sh` (`--check`, `--dry-run`, `--restore`), swappable apps (`~/.config/hypr/user.lua`), and GitHub Actions CI.
