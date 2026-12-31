#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "[metro-sync] Pulling latest live configs into $REPO_DIR..."

mkdir -p \
    "$REPO_DIR/config/hypr" \
    "$REPO_DIR/config/quickshell/metro" \
    "$REPO_DIR/config/alacritty" \
    "$REPO_DIR/config/btop" \
    "$REPO_DIR/config/fastfetch" \
    "$REPO_DIR/config/fish" \
    "$REPO_DIR/config/pipewire/pipewire-pulse.conf.d" \
    "$REPO_DIR/config/xdg-desktop-portal" \
    "$REPO_DIR/system/greetd/metro-greeter"

# Hyprland
cp -a "$HOME/.config/hypr/hyprland.lua" "$REPO_DIR/config/hypr/"
cp -a "$HOME/.config/hypr/hypridle.conf" "$REPO_DIR/config/hypr/"
cp -a "$HOME/.config/hypr/hyprlock.conf" "$REPO_DIR/config/hypr/"

# Quickshell Metro (clean mirror excluding runtime secrets & bytecode)
rm -rf \
    "$REPO_DIR/config/quickshell/metro/components" \
    "$REPO_DIR/config/quickshell/metro/services" \
    "$REPO_DIR/config/quickshell/metro/icons" \
    "$REPO_DIR/config/quickshell/metro/scripts"

cp -a \
    "$HOME/.config/quickshell/metro/shell.qml" \
    "$HOME/.config/quickshell/metro/components" \
    "$HOME/.config/quickshell/metro/services" \
    "$HOME/.config/quickshell/metro/icons" \
    "$HOME/.config/quickshell/metro/scripts" \
    "$REPO_DIR/config/quickshell/metro/"

rm -rf "$REPO_DIR/config/quickshell/metro/scripts/__pycache__" "$REPO_DIR/config/quickshell/metro/certs"
rm -f \
    "$REPO_DIR/config/quickshell/metro/state.json" \
    "$REPO_DIR/config/quickshell/metro/cam-auth.json"
find "$REPO_DIR" \( -name "*.pyc" -o -name "*.bak" -o -name "*.tmp" -o -name "*.key" -o -name "*.crt" -o -name "*.pem" \) -delete

# Terminal & CLI configs
[ -f "$HOME/.config/alacritty/alacritty.toml" ] && cp -a "$HOME/.config/alacritty/alacritty.toml" "$REPO_DIR/config/alacritty/"
[ -f "$HOME/.config/btop/btop.conf" ] && cp -a "$HOME/.config/btop/btop.conf" "$REPO_DIR/config/btop/"
[ -f "$HOME/.config/fastfetch/config.jsonc" ] && cp -a "$HOME/.config/fastfetch/config.jsonc" "$REPO_DIR/config/fastfetch/"
[ -f "$HOME/.config/fish/config.fish" ] && cp -a "$HOME/.config/fish/config.fish" "$REPO_DIR/config/fish/"
[ -f "$HOME/.config/pipewire/pipewire-pulse.conf.d/50-metro-mic-guard.conf" ] && cp -a "$HOME/.config/pipewire/pipewire-pulse.conf.d/50-metro-mic-guard.conf" "$REPO_DIR/config/pipewire/pipewire-pulse.conf.d/"
[ -f "$HOME/.config/xdg-desktop-portal/hyprland-portals.conf" ] && cp -a "$HOME/.config/xdg-desktop-portal/hyprland-portals.conf" "$REPO_DIR/config/xdg-desktop-portal/"
if [ -f "$HOME/.local/share/kio/servicemenus/metro-wallpaper.desktop" ]; then
    mkdir -p "$REPO_DIR/config/kio/servicemenus"
    cp -a "$HOME/.local/share/kio/servicemenus/metro-wallpaper.desktop" "$REPO_DIR/config/kio/servicemenus/"
fi

# Optional greetd Metro Greeter, Hotspot controller & fprintd sleep hook
[ -r /etc/greetd/metro-greeter/shell.qml ] && cp -a /etc/greetd/metro-greeter/shell.qml "$REPO_DIR/system/greetd/metro-greeter/" || true
if [ -r /usr/local/bin/metro-hotspot-ctl ]; then
    mkdir -p "$REPO_DIR/system/bin"
    cp -a /usr/local/bin/metro-hotspot-ctl "$REPO_DIR/system/bin/"
fi
if [ -r /etc/systemd/system-sleep/metro-fprintd-sleep ]; then
    mkdir -p "$REPO_DIR/system/systemd/system-sleep"
    cp -a /etc/systemd/system-sleep/metro-fprintd-sleep "$REPO_DIR/system/systemd/system-sleep/"
fi

echo "[metro-sync] Done. Current git status:"
git -C "$REPO_DIR" status -s
