#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRY_RUN=0

for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) DRY_RUN=1 ;;
        --help|-h)
            echo "Usage: ./install.sh [--dry-run]"
            echo "Installs Desktop Metro UI (Hyprland 0.57+ Lua + Quickshell Metro + terminal configs)."
            echo "Existing configs are backed up automatically to ~/.config-backup-<timestamp>."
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

# 1. Back up existing user configs before copying
backup_if_exists "$HOME/.config/hypr"
backup_if_exists "$HOME/.config/quickshell/metro"
backup_if_exists "$HOME/.config/alacritty/alacritty.toml"
backup_if_exists "$HOME/.config/btop/btop.conf"
backup_if_exists "$HOME/.config/fastfetch/config.jsonc"
backup_if_exists "$HOME/.config/fish/config.fish"

# 2. Preserve existing runtime state.json / cam-auth.json if present
TMP_STATE=""
TMP_CAM=""
if [ "$DRY_RUN" -eq 0 ]; then
    [ -f "$HOME/.config/quickshell/metro/state.json" ] && TMP_STATE="$(mktemp)" && cp -a "$HOME/.config/quickshell/metro/state.json" "$TMP_STATE"
    [ -f "$HOME/.config/quickshell/metro/cam-auth.json" ] && TMP_CAM="$(mktemp)" && cp -a "$HOME/.config/quickshell/metro/cam-auth.json" "$TMP_CAM"
fi

# 3. Install configs
install_tree "$REPO_DIR/config/hypr" "$HOME/.config/hypr"
install_tree "$REPO_DIR/config/quickshell/metro" "$HOME/.config/quickshell/metro"
install_tree "$REPO_DIR/config/alacritty/alacritty.toml" "$HOME/.config/alacritty/alacritty.toml"
install_tree "$REPO_DIR/config/btop/btop.conf" "$HOME/.config/btop/btop.conf"
install_tree "$REPO_DIR/config/fastfetch/config.jsonc" "$HOME/.config/fastfetch/config.jsonc"
install_tree "$REPO_DIR/config/fish/config.fish" "$HOME/.config/fish/config.fish"

# 4. Restore preserved runtime files and adapt hardcoded /home/pipa paths for other users
if [ "$DRY_RUN" -eq 0 ]; then
    [ -n "$TMP_STATE" ] && mv -f "$TMP_STATE" "$HOME/.config/quickshell/metro/state.json"
    [ -n "$TMP_CAM" ] && mv -f "$TMP_CAM" "$HOME/.config/quickshell/metro/cam-auth.json"

    if [ "$TARGET_HOME" != "/home/pipa" ]; then
        log "Adapting /home/pipa paths to $TARGET_HOME..."
        sed -i "s|/home/pipa|$TARGET_HOME|g" \
            "$HOME/.config/hypr/hyprland.lua" \
            "$HOME/.config/hypr/hypridle.conf" \
            "$HOME/.config/fish/config.fish" \
            "$HOME/.config/quickshell/metro/scripts/"*.sh 2>/dev/null || true
    fi

    chmod +x "$HOME/.config/quickshell/metro/scripts/"*.sh "$HOME/.config/quickshell/metro/scripts/"*.py 2>/dev/null || true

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
    fi
fi

# 5. Dependency check (informational)
MISSING=()
for bin in hyprland qs hypridle hyprlock hyprsunset brightnessctl wpctl pactl playerctl nmcli wl-copy wl-paste grim slurp alacritty; do
    command -v "$bin" >/dev/null 2>&1 || MISSING+=("$bin")
done

if [ "${#MISSING[@]}" -gt 0 ]; then
    log "Warning: missing binaries: ${MISSING[*]}"
    log "See README.md for installation commands."
else
    log "All core binaries detected."
fi

if [ "$DRY_RUN" -eq 1 ]; then
    log "Dry run complete. No files were changed."
else
    log "Done! Reload Hyprland with 'hyprctl reload' or log out and back in."
fi
