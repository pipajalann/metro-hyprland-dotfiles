#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID:-$(id -u)}" -eq 0 ]; then
    echo "[metro-get] Do not run as root. Run as your normal user (sudo will be used only if needed)." >&2
    exit 1
fi

REPO_URL="${METRO_REPO_URL:-https://github.com/pipajalann/metro-hyprland-dotfiles.git}"
TARGET_DIR="${METRO_DIR:-$HOME/Projects/metro-hyprland-dotfiles}"

if ! command -v git >/dev/null 2>&1; then
    echo "[metro-get] git is required. Install it first: sudo pacman -S git" >&2
    exit 1
fi

if [ -d "$TARGET_DIR/.git" ]; then
    echo "[metro-get] Updating existing repository in $TARGET_DIR..."
    git -C "$TARGET_DIR" pull --ff-only
else
    mkdir -p "$(dirname "$TARGET_DIR")"
    echo "[metro-get] Cloning Desktop Metro UI into $TARGET_DIR..."
    git clone "$REPO_URL" "$TARGET_DIR"
fi

chmod +x "$TARGET_DIR/install.sh"
exec "$TARGET_DIR/install.sh" "$@"
