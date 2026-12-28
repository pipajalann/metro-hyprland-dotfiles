#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN=0
CHECK_ONLY=0
RESTORE_MODE=0

for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) DRY_RUN=1 ;;
        --check|-c) CHECK_ONLY=1 ;;
        --restore) RESTORE_MODE=1 ;;
        --help|-h)
            echo "Usage: ./install.sh [--dry-run | --check | --restore]"
            echo "Installs Desktop Metro UI (Hyprland 0.57+ Lua + Quickshell Metro + Rust metro-core)."
            echo "  --dry-run  Preview detected hardware/apps and planned changes (no files modified)."
            echo "  --check    Read-only health check for required & optional dependencies, fonts, and Tailscale."
            echo "  --restore  Restore the latest ~/.config-backup-* snapshot."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$HOME/.config-backup-$TS"
TARGET_HOME="$HOME"

log() { printf '[metro-install] %s\n' "$*"; }

if [ "$RESTORE_MODE" -eq 1 ]; then
    LATEST_BK="$(ls -1dt "$HOME"/.config-backup-* 2>/dev/null | head -n1 || true)"
    if [ -z "$LATEST_BK" ] || [ ! -d "$LATEST_BK" ]; then
        log "No backup directory found matching ~/.config-backup-*"
        exit 1
    fi
    log "Restoring configs from $LATEST_BK..."
    [ -d "$LATEST_BK/hypr" ] && cp -a "$LATEST_BK/hypr/." "$HOME/.config/hypr/" && log "Restored ~/.config/hypr"
    [ -d "$LATEST_BK/metro" ] && cp -a "$LATEST_BK/metro/." "$HOME/.config/quickshell/metro/" && log "Restored ~/.config/quickshell/metro"
    [ -f "$LATEST_BK/alacritty.toml" ] && cp -a "$LATEST_BK/alacritty.toml" "$HOME/.config/alacritty/"
    [ -f "$LATEST_BK/btop.conf" ] && cp -a "$LATEST_BK/btop.conf" "$HOME/.config/btop/"
    [ -f "$LATEST_BK/config.jsonc" ] && cp -a "$LATEST_BK/config.jsonc" "$HOME/.config/fastfetch/"
    [ -f "$LATEST_BK/config.fish" ] && cp -a "$LATEST_BK/config.fish" "$HOME/.config/fish/"
    log "Restore complete. Reload Hyprland with 'hyprctl reload'."
    exit 0
fi

if [ "$CHECK_ONLY" -eq 1 ]; then
    log "Read-only system health check:"
    CORE_MISS=()
    for bin in hyprland qs hypridle hyprlock hyprsunset brightnessctl wpctl pactl playerctl nmcli wl-copy wl-paste xdg-open udisksctl; do
        command -v "$bin" >/dev/null 2>&1 || CORE_MISS+=("$bin")
    done
    OPT_MISS=()
    for bin in cargo grim slurp magick wf-recorder ffmpeg tesseract hyprpicker qrencode tailscale scrcpy; do
        command -v "$bin" >/dev/null 2>&1 || OPT_MISS+=("$bin")
    done
    PICKER_FOUND="none"
    command -v kdialog >/dev/null 2>&1 && PICKER_FOUND="kdialog"
    [ "$PICKER_FOUND" = "none" ] && command -v zenity >/dev/null 2>&1 && PICKER_FOUND="zenity"
    log "  Core binaries:     $([ "${#CORE_MISS[@]}" -eq 0 ] && echo 'OK' || echo "missing: ${CORE_MISS[*]}")"
    log "  Optional binaries: $([ "${#OPT_MISS[@]}" -eq 0 ] && echo 'OK' || echo "missing: ${OPT_MISS[*]}")"
    log "  File picker:       $PICKER_FOUND"
    if command -v fc-list >/dev/null 2>&1; then
        FC_FAMILIES="$(fc-list : family 2>/dev/null || true)"
        SELAWIK_OK="$(printf '%s\n' "$FC_FAMILIES" | grep -iq 'Selawik' && echo 'OK' || echo 'missing')"
        HACK_OK="$(printf '%s\n' "$FC_FAMILIES" | grep -iq 'Hack' && echo 'OK' || echo 'missing')"
        log "  Fonts:             Selawik ($SELAWIK_OK), Hack ($HACK_OK)"
    fi
    if [ -x "$HOME/.local/bin/metro-core" ]; then
        log "  Rust engine:       $("$HOME/.local/bin/metro-core" --version 2>/dev/null || echo 'installed')"
    else
        log "  Rust engine:       not compiled yet (~/.local/bin/metro-core)"
    fi
    if command -v tailscale >/dev/null 2>&1 && tailscale ip -4 >/dev/null 2>&1; then
        log "  Tailscale:         connected ($(tailscale ip -4 2>/dev/null | head -n1))"
    else
        log "  Tailscale:         offline / not configured (optional for Phone PWA)"
    fi
    exit 0
fi

# ============================================================================
# Hardware Auto-Detection (Monitor, GPU, Chassis/ThinkPad, Battery, Wi-Fi, Browser)
# ============================================================================
SYS_VENDOR="$(cat /sys/devices/virtual/dmi/id/sys_vendor 2>/dev/null | tr -d '\0\r\n' || true)"
PROD_NAME="$(cat /sys/devices/virtual/dmi/id/product_name 2>/dev/null | tr -d '\0\r\n' || true)"
PROD_VER="$(cat /sys/devices/virtual/dmi/id/product_version 2>/dev/null | tr -d '\0\r\n' || true)"
MODEL_LABEL="${PROD_VER:-$PROD_NAME}"
[ -n "$SYS_VENDOR" ] && [ -n "$MODEL_LABEL" ] && MODEL_LABEL="$SYS_VENDOR $MODEL_LABEL"
[ -z "$MODEL_LABEL" ] && MODEL_LABEL="Generic Linux PC"

IS_THINKPAD=0
if printf '%s %s' "$PROD_NAME" "$PROD_VER" | grep -qi "thinkpad" || [ -d /proc/acpi/ibm ]; then
    IS_THINKPAD=1
fi

BAT_DEV=""
for b in /sys/class/power_supply/BAT*; do
    if [ -d "$b" ]; then
        BAT_DEV="$b"
        break
    fi
done
HAS_BATTERY=0
HAS_CHARGE_LIMIT=0
if [ -n "$BAT_DEV" ]; then
    HAS_BATTERY=1
    [ -e "$BAT_DEV/charge_control_end_threshold" ] && HAS_CHARGE_LIMIT=1
fi

if [ "$IS_THINKPAD" -eq 1 ]; then
    CHASSIS_KIND="ThinkPad Laptop"
elif [ "$HAS_BATTERY" -eq 1 ]; then
    CHASSIS_KIND="Laptop"
else
    CHASSIS_KIND="Desktop"
fi

# GPU Vendor detection via DRM sysfs (+ lspci fallback)
GPU_INTEL=0
GPU_AMD=0
GPU_NVIDIA=0
for vfile in /sys/class/drm/card[0-9]*/device/vendor; do
    [ -r "$vfile" ] || continue
    v="$(tr -d '[:space:]' < "$vfile" 2>/dev/null || true)"
    case "$v" in
        0x8086) GPU_INTEL=1 ;;
        0x1002) GPU_AMD=1 ;;
        0x10de) GPU_NVIDIA=1 ;;
    esac
done
if [ "$GPU_INTEL" -eq 0 ] && [ "$GPU_AMD" -eq 0 ] && [ "$GPU_NVIDIA" -eq 0 ] && command -v lspci >/dev/null 2>&1; then
    VGA_OUT="$(lspci -nn 2>/dev/null | grep -iE 'VGA|3D|Display' || true)"
    printf '%s' "$VGA_OUT" | grep -qi '8086:' && GPU_INTEL=1
    printf '%s' "$VGA_OUT" | grep -qi '1002:' && GPU_AMD=1
    printf '%s' "$VGA_OUT" | grep -qi '10de:' && GPU_NVIDIA=1
fi
GPU_LIST=()
[ "$GPU_INTEL" -eq 1 ] && GPU_LIST+=("Intel")
[ "$GPU_AMD" -eq 1 ] && GPU_LIST+=("AMD")
[ "$GPU_NVIDIA" -eq 1 ] && GPU_LIST+=("NVIDIA")
if [ "${#GPU_LIST[@]}" -gt 0 ]; then
    GPU_LABEL="$(IFS=' + '; echo "${GPU_LIST[*]}")"
else
    GPU_LABEL="Unknown / Generic"
fi

# Primary Monitor detection (Hyprland live -> DRM connected sysfs -> fallback)
PRIMARY_MONITOR=""
if command -v hyprctl >/dev/null 2>&1 && [ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]; then
    MON_NAMES="$(hyprctl monitors 2>/dev/null | awk '/^Monitor /{print $2}' || true)"
    PRIMARY_MONITOR="$(printf '%s\n' "$MON_NAMES" | grep -E '^(eDP|LVDS|DSI)-' | head -n1 || true)"
    [ -z "$PRIMARY_MONITOR" ] && PRIMARY_MONITOR="$(printf '%s\n' "$MON_NAMES" | head -n1 || true)"
fi
if [ -z "$PRIMARY_MONITOR" ]; then
    FIRST_CONN=""
    for sfile in /sys/class/drm/card*-*/status; do
        [ -r "$sfile" ] || continue
        if [ "$(cat "$sfile" 2>/dev/null || true)" = "connected" ]; then
            conn="$(basename "$(dirname "$sfile")" | sed 's/^card[0-9]*-//')"
            [ -z "$FIRST_CONN" ] && FIRST_CONN="$conn"
            case "$conn" in
                eDP-*|LVDS-*|DSI-*)
                    PRIMARY_MONITOR="$conn"
                    break
                    ;;
            esac
        fi
    done
    [ -z "$PRIMARY_MONITOR" ] && PRIMARY_MONITOR="$FIRST_CONN"
fi
[ -z "$PRIMARY_MONITOR" ] && [ "$HAS_BATTERY" -eq 1 ] && PRIMARY_MONITOR="eDP-1"

# Wi-Fi interface detection
WIFI_IFACE=""
for wdir in /sys/class/net/*/wireless; do
    if [ -e "$wdir" ]; then
        WIFI_IFACE="$(basename "$(dirname "$wdir")")"
        break
    fi
done

# Terminal detection (preserves alacritty if installed)
DETECTED_TERMINAL="alacritty"
if ! command -v alacritty >/dev/null 2>&1; then
    for cand in kitty foot ghostty wezterm konsole; do
        if command -v "$cand" >/dev/null 2>&1; then
            DETECTED_TERMINAL="$cand"
            break
        fi
    done
fi

# File Manager detection (preserves dolphin if installed)
DETECTED_FM="dolphin"
if ! command -v dolphin >/dev/null 2>&1; then
    for cand in thunar nautilus nemo pcmanfm-qt pcmanfm; do
        if command -v "$cand" >/dev/null 2>&1; then
            DETECTED_FM="$cand"
            break
        fi
    done
fi

# Browser detection (preserves zen-browser if installed)
DETECTED_BROWSER="zen-browser"
if ! command -v zen-browser >/dev/null 2>&1; then
    for cand in firefox brave chromium google-chrome-stable vivaldi librewolf; do
        if command -v "$cand" >/dev/null 2>&1; then
            DETECTED_BROWSER="$cand"
            break
        fi
    done
fi

backup_if_exists() {
    local dst="$1"
    if [ -e "$dst" ]; then
        if [ "$DRY_RUN" -eq 1 ]; then
            log "[dry-run] Would back up $dst -> $BACKUP_DIR/"
        else
            mkdir -p "$BACKUP_DIR"
            cp -a "$dst" "$BACKUP_DIR/"
            log "Backed up $dst -> $BACKUP_DIR/"
        fi
    fi
}

install_tree() {
    local src="$1"
    local dst="$2"
    if [ "$DRY_RUN" -eq 1 ]; then
        log "[dry-run] Would install $src -> $dst"
        return
    fi
    mkdir -p "$(dirname "$dst")"
    if [ -d "$src" ]; then
        mkdir -p "$dst"
        cp -a "$src/." "$dst/"
    else
        cp -a "$src" "$dst"
    fi
}

log "Source repository: $REPO_DIR"
log "Target home:       $TARGET_HOME"
log "------------------------------------------------------------"
log "Detected Hardware Profile:"
log "  Machine:         $MODEL_LABEL ($CHASSIS_KIND)"
log "  GPU(s):          $GPU_LABEL"
log "  Primary Monitor: ${PRIMARY_MONITOR:-auto (fallback)}"
log "  Battery:         $([ "$HAS_BATTERY" -eq 1 ] && printf '%s (charge limit: %s)' "$(basename "$BAT_DEV")" "$([ "$HAS_CHARGE_LIMIT" -eq 1 ] && echo yes || echo no)" || echo 'none (desktop)')"
log "  Wi-Fi Interface: ${WIFI_IFACE:-none}"
log "  Terminal:        $DETECTED_TERMINAL"
log "  File Manager:    $DETECTED_FM"
log "  Default Browser: $DETECTED_BROWSER"
log "------------------------------------------------------------"

# 1. Back up existing user configs before copying
backup_if_exists "$HOME/.config/hypr"
backup_if_exists "$HOME/.config/quickshell/metro"
backup_if_exists "$HOME/.config/alacritty/alacritty.toml"
backup_if_exists "$HOME/.config/btop/btop.conf"
backup_if_exists "$HOME/.config/fastfetch/config.jsonc"
backup_if_exists "$HOME/.config/fish/config.fish"
backup_if_exists "$HOME/.config/pipewire/pipewire-pulse.conf.d/50-metro-mic-guard.conf"

# 2. Preserve existing runtime state.json / cam-auth.json / hypr user.lua if present
TMP_STATE=""
TMP_CAM=""
TMP_USER_LUA=""
if [ "$DRY_RUN" -eq 0 ]; then
    [ -f "$HOME/.config/quickshell/metro/state.json" ] && TMP_STATE="$(mktemp)" && cp -a "$HOME/.config/quickshell/metro/state.json" "$TMP_STATE"
    [ -f "$HOME/.config/quickshell/metro/cam-auth.json" ] && TMP_CAM="$(mktemp)" && cp -a "$HOME/.config/quickshell/metro/cam-auth.json" "$TMP_CAM"
    [ -f "$HOME/.config/hypr/user.lua" ] && TMP_USER_LUA="$(mktemp)" && cp -a "$HOME/.config/hypr/user.lua" "$TMP_USER_LUA"
fi

# 3. Install configs
install_tree "$REPO_DIR/config/hypr" "$HOME/.config/hypr"
install_tree "$REPO_DIR/config/quickshell/metro" "$HOME/.config/quickshell/metro"
install_tree "$REPO_DIR/config/alacritty/alacritty.toml" "$HOME/.config/alacritty/alacritty.toml"
install_tree "$REPO_DIR/config/btop/btop.conf" "$HOME/.config/btop/btop.conf"
install_tree "$REPO_DIR/config/fastfetch/config.jsonc" "$HOME/.config/fastfetch/config.jsonc"
install_tree "$REPO_DIR/config/fish/config.fish" "$HOME/.config/fish/config.fish"
install_tree "$REPO_DIR/config/pipewire/pipewire-pulse.conf.d/50-metro-mic-guard.conf" "$HOME/.config/pipewire/pipewire-pulse.conf.d/50-metro-mic-guard.conf"
if [ -f "$REPO_DIR/config/kio/servicemenus/metro-wallpaper.desktop" ]; then
    install_tree "$REPO_DIR/config/kio/servicemenus/metro-wallpaper.desktop" "$HOME/.local/share/kio/servicemenus/metro-wallpaper.desktop"
    [ "$DRY_RUN" -eq 0 ] && chmod +x "$HOME/.local/share/kio/servicemenus/metro-wallpaper.desktop"
fi

# 4. Adapt configs for detected user & hardware
HYPR_LUA="$HOME/.config/hypr/hyprland.lua"

if [ "$DRY_RUN" -eq 1 ]; then
    [ "$TARGET_HOME" != "/home/pipa" ] && log "[dry-run] Would adapt /home/pipa paths -> $TARGET_HOME"
    if [ -n "$PRIMARY_MONITOR" ] && [ "$PRIMARY_MONITOR" != "eDP-1" ]; then
        log "[dry-run] Would adapt primary monitor eDP-1 -> $PRIMARY_MONITOR in hyprland.lua"
    fi
    if [ "$DETECTED_TERMINAL" != "alacritty" ]; then
        log "[dry-run] Would set default terminal -> $DETECTED_TERMINAL in hyprland.lua"
    fi
    if [ "$DETECTED_FM" != "dolphin" ]; then
        log "[dry-run] Would set default file manager -> $DETECTED_FM in hyprland.lua"
    fi
    if [ "$DETECTED_BROWSER" != "zen-browser" ]; then
        log "[dry-run] Would set default browser -> $DETECTED_BROWSER in hyprland.lua"
    fi
    if [ "$GPU_NVIDIA" -eq 1 ]; then
        log "[dry-run] Would append NVIDIA Wayland env vars to hyprland.lua"
    fi
    log "[dry-run] Would compile & install metro-core -> $HOME/.local/bin/metro-core"
else
    [ -n "$TMP_STATE" ] && mv -f "$TMP_STATE" "$HOME/.config/quickshell/metro/state.json"
    [ -n "$TMP_CAM" ] && mv -f "$TMP_CAM" "$HOME/.config/quickshell/metro/cam-auth.json"
    [ -n "$TMP_USER_LUA" ] && mv -f "$TMP_USER_LUA" "$HOME/.config/hypr/user.lua"

    if [ "$TARGET_HOME" != "/home/pipa" ]; then
        log "Adapting /home/pipa paths to $TARGET_HOME..."
        sed -i "s|/home/pipa|$TARGET_HOME|g" \
            "$HYPR_LUA" \
            "$HOME/.config/hypr/hypridle.conf" \
            "$HOME/.config/fish/config.fish" \
            "$HOME/.config/quickshell/metro/scripts/"*.sh \
            "$HOME/.config/quickshell/metro/scripts/setup/"*.sh 2>/dev/null || true
    fi

    if [ -n "$PRIMARY_MONITOR" ] && [ "$PRIMARY_MONITOR" != "eDP-1" ]; then
        log "Adapting primary monitor in hyprland.lua (eDP-1 -> $PRIMARY_MONITOR)..."
        sed -i "s|output   = \"eDP-1\"|output   = \"$PRIMARY_MONITOR\"|g; s|output = \"eDP-1\"|output = \"$PRIMARY_MONITOR\"|g" "$HYPR_LUA"
    fi

    if [ "$DETECTED_TERMINAL" != "alacritty" ]; then
        log "Setting default terminal in hyprland.lua -> $DETECTED_TERMINAL..."
        sed -i "s|local terminal    = \"alacritty\"|local terminal    = \"$DETECTED_TERMINAL\"|" "$HYPR_LUA"
    fi

    if [ "$DETECTED_FM" != "dolphin" ]; then
        log "Setting default file manager in hyprland.lua -> $DETECTED_FM..."
        sed -i "s|local fileManager = \"dolphin\"|local fileManager = \"$DETECTED_FM\"|" "$HYPR_LUA"
    fi

    if [ "$DETECTED_BROWSER" != "zen-browser" ]; then
        log "Setting default browser in hyprland.lua -> $DETECTED_BROWSER..."
        sed -i "s|local browser     = \"zen-browser\"|local browser     = \"$DETECTED_BROWSER\"|" "$HYPR_LUA"
    fi

    if [ "$GPU_NVIDIA" -eq 1 ] && ! grep -q "LIBVA_DRIVER_NAME" "$HYPR_LUA" 2>/dev/null; then
        log "NVIDIA GPU detected — adding NVIDIA Wayland env vars to hyprland.lua..."
        {
            echo ""
            echo "-- Auto-added by install.sh for NVIDIA Wayland compatibility"
            echo 'hl.env("LIBVA_DRIVER_NAME", "nvidia")'
            echo 'hl.env("NVD_BACKEND", "direct")'
            echo 'hl.env("ELECTRON_OZONE_PLATFORM_HINT", "auto")'
            if [ "$GPU_INTEL" -eq 0 ] && [ "$GPU_AMD" -eq 0 ]; then
                echo 'hl.env("GBM_BACKEND", "nvidia-drm")'
                echo 'hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")'
            fi
        } >> "$HYPR_LUA"
    fi

    chmod +x \
        "$HOME/.config/quickshell/metro/scripts/"*.sh \
        "$HOME/.config/quickshell/metro/scripts/setup/"*.sh 2>/dev/null || true

    # Build and install native Rust metro-core engine if Cargo is available
    CARGO_BIN="$(command -v cargo 2>/dev/null || true)"
    [ -z "$CARGO_BIN" ] && [ -x "$HOME/.cargo/bin/cargo" ] && CARGO_BIN="$HOME/.cargo/bin/cargo"
    if [ -n "$CARGO_BIN" ] && [ -f "$REPO_DIR/metro-core/Cargo.toml" ]; then
        log "Building native Rust engine (metro-core)..."
        if (cd "$REPO_DIR/metro-core" && "$CARGO_BIN" build --release); then
            install -Dm755 "$REPO_DIR/metro-core/target/release/metro-core" "$HOME/.local/bin/metro-core"
            log "Installed $HOME/.local/bin/metro-core"
        else
            log "Warning: metro-core build failed; check Rust toolchain."
        fi
    else
        log "Warning: cargo not found — install Rust (sudo pacman -S rust) then rebuild metro-core."
    fi
fi

# 5. Dependency check (informational)
MISSING=()
for bin in hyprland qs hypridle hyprlock hyprsunset brightnessctl wpctl pactl playerctl nmcli wl-copy wl-paste grim slurp alacritty magick; do
    command -v "$bin" >/dev/null 2>&1 || MISSING+=("$bin")
done

if [ "${#MISSING[@]}" -gt 0 ]; then
    log "Warning: missing binaries: ${MISSING[*]}"
    log "See README.md for installation commands."
else
    log "All core binaries detected."
fi

# 6. Hardware-tailored optional recommendations
log "------------------------------------------------------------"
log "Hardware-Tailored Notes:"
if [ "$IS_THINKPAD" -eq 1 ]; then
    log "  [ThinkPad] Battery Care 85% & fan telemetry are supported natively."
    log "             Optional: sudo ~/.config/quickshell/metro/scripts/setup/fix-system-polish.sh"
else
    log "  [Non-ThinkPad] Skipping ThinkPad-only throttled / BAT0 Battery Care tweaks."
    if [ "$HAS_CHARGE_LIMIT" -eq 1 ]; then
        log "  [Battery] Charge limit sysfs detected on $(basename "$BAT_DEV") — Battery Care toggle works!"
    fi
fi
if [ "$GPU_INTEL" -eq 1 ]; then
    log "  [Intel GPU] Optional i915 gaming boost: sudo ~/.config/quickshell/metro/scripts/setup/setup-i915-gaming.sh"
fi
if [ "$GPU_AMD" -eq 1 ]; then
    log "  [AMD GPU] Native amdgpu detected (no i915 tuning needed; works out of the box)."
fi
if [ "$GPU_NVIDIA" -eq 1 ]; then
    log "  [NVIDIA GPU] Ensure nvidia_drm.modeset=1 is in your kernel cmdline for Wayland."
fi
log "------------------------------------------------------------"

if [ "$DRY_RUN" -eq 1 ]; then
    log "Dry run complete. No files were changed."
else
    log "Done! Reload Hyprland with 'hyprctl reload' or log out and back in."
fi
