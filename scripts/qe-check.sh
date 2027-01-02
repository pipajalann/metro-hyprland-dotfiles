#!/usr/bin/env bash
# Desktop Metro UI — Automated QE Pre-Release Check (Stage 1: Static + Stage 2: Live Runtime)
# Usage:
#   ./scripts/qe-check.sh           # Run Stage 1 + Stage 2
#   ./scripts/qe-check.sh --static  # Run Stage 1 only (safe for headless/CI)
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATIC_ONLY=0
if [[ "${1:-}" == "--static" ]]; then
  STATIC_ONLY=1
fi

PASS=0
WARN=0
FAIL=0

ok()   { printf '  \033[32m[PASS]\033[0m %s\n' "$1"; PASS=$((PASS + 1)); }
warn() { printf '  \033[33m[WARN]\033[0m %s\n' "$1"; WARN=$((WARN + 1)); }
fail() { printf '  \033[31m[FAIL]\033[0m %s\n' "$1"; FAIL=$((FAIL + 1)); }
hdr()  { printf '\n\033[1m== %s ==\033[0m\n' "$1"; }

cd "$REPO_ROOT"

# ==============================================================================
# STAGE 1 — STATIC & BUILD CHECKS
# ==============================================================================
hdr "Stage 1: Static & Build Checks"

# 1.1 Bash syntax across all scripts
sh_err=0
sh_cnt=0
for f in install.sh sync.sh get.sh system/bin/metro-hotspot-ctl \
         system/systemd/system-sleep/* \
         scripts/*.sh \
         config/quickshell/metro/scripts/*.sh \
         config/quickshell/metro/scripts/setup/*.sh; do
  [ -f "$f" ] || continue
  sh_cnt=$((sh_cnt + 1))
  if ! bash -n "$f" 2>/dev/null; then
    fail "Bash syntax error in $f"
    sh_err=1
  fi
done
if [ "$sh_err" -eq 0 ]; then
  ok "Bash syntax valid across $sh_cnt scripts"
fi

# 1.2 Rust metro-core unit tests & release check
if command -v cargo >/dev/null 2>&1; then
  if cargo test --manifest-path "$REPO_ROOT/metro-core/Cargo.toml" --quiet >/dev/null 2>&1; then
    ok "metro-core unit tests passed"
  else
    fail "metro-core unit tests failed (run: cargo test --manifest-path metro-core/Cargo.toml)"
  fi
  if cargo check --release --manifest-path "$REPO_ROOT/metro-core/Cargo.toml" --quiet >/dev/null 2>&1; then
    ok "metro-core release check passed"
  else
    fail "metro-core release check failed"
  fi
else
  warn "cargo not installed; skipping Rust checks"
fi

# 1.3 QML hygiene checks (no Show/Hide text on password inputs, no ap0 alphabetical trap)
if grep -rnE 'text:.*"(Show|Hide|SHOW|HIDE)"' "$REPO_ROOT/config/quickshell/metro/components/" >/dev/null 2>&1; then
  fail "Found text Show/Hide label in QML components (use IBM Carbon eye icons instead)"
else
  ok "Password fields clean (no text Show/Hide labels)"
fi

ap0_hits="$(grep -rn '/sys/class/net/\*/wireless' "$REPO_ROOT/config/quickshell/metro/" 2>/dev/null | grep -v 'ap0' || true)"
if [ -n "$ap0_hits" ]; then
  fail "Found /sys/class/net/*/wireless scan without ap0 exclusion"
else
  ok "Wi-Fi interface detection safely excludes ap0"
fi

# 1.4 Lua syntax check (if luac available)
if command -v luac >/dev/null 2>&1 && [ -f "$REPO_ROOT/config/hypr/hyprland.lua" ]; then
  if luac -p "$REPO_ROOT/config/hypr/hyprland.lua" 2>/dev/null; then
    ok "hyprland.lua syntax valid"
  else
    fail "hyprland.lua syntax error"
  fi
fi

# ==============================================================================
# STAGE 2 — LIVE RUNTIME, DRIFT & DAEMON CHECKS
# ==============================================================================
if [ "$STATIC_ONLY" -eq 0 ]; then
  hdr "Stage 2: Live Runtime, Sync Drift & Daemons"

  # 2.1 Repo <-> ~/.config/quickshell/metro drift
  if [ -d "$HOME/.config/quickshell/metro" ]; then
    qs_diff="$(diff -rq \
      -x state.json -x state.example.json -x cam-auth.json -x certs -x web \
      "$REPO_ROOT/config/quickshell/metro" "$HOME/.config/quickshell/metro" || true)"
    if [ -z "$qs_diff" ]; then
      ok "Quickshell live config in sync with repo"
    else
      warn "Quickshell config drift detected between repo and ~/.config/quickshell/metro:"
      printf '%s\n' "$qs_diff" | sed 's/^/         /'
    fi
  else
    warn "~/.config/quickshell/metro not found (skipping drift check)"
  fi

  # 2.2 Repo <-> Synced user configs drift
  check_cfg_pair() {
    local repo_f="$1" live_f="$2" label="$3"
    if [ -f "$live_f" ]; then
      if diff -q "$repo_f" "$live_f" >/dev/null 2>&1; then
        ok "$label in sync with repo"
      else
        warn "$label differs from $live_f"
      fi
    fi
  }
  check_cfg_pair "$REPO_ROOT/config/hypr/hyprland.lua" "$HOME/.config/hypr/hyprland.lua" "hyprland.lua"
  check_cfg_pair "$REPO_ROOT/config/hypr/hypridle.conf" "$HOME/.config/hypr/hypridle.conf" "hypridle.conf"
  check_cfg_pair "$REPO_ROOT/config/hypr/hyprlock.conf" "$HOME/.config/hypr/hyprlock.conf" "hyprlock.conf"
  check_cfg_pair "$REPO_ROOT/config/alacritty/alacritty.toml" "$HOME/.config/alacritty/alacritty.toml" "alacritty.toml"
  check_cfg_pair "$REPO_ROOT/config/btop/btop.conf" "$HOME/.config/btop/btop.conf" "btop.conf"
  check_cfg_pair "$REPO_ROOT/config/fastfetch/config.jsonc" "$HOME/.config/fastfetch/config.jsonc" "fastfetch config.jsonc"
  check_cfg_pair "$REPO_ROOT/config/fish/config.fish" "$HOME/.config/fish/config.fish" "fish config.fish"
  check_cfg_pair "$REPO_ROOT/config/pipewire/pipewire-pulse.conf.d/50-metro-mic-guard.conf" "$HOME/.config/pipewire/pipewire-pulse.conf.d/50-metro-mic-guard.conf" "50-metro-mic-guard.conf"
  check_cfg_pair "$REPO_ROOT/config/kio/servicemenus/metro-wallpaper.desktop" "$HOME/.local/share/kio/servicemenus/metro-wallpaper.desktop" "metro-wallpaper.desktop"

  # 2.3 Repo <-> System helpers & portal routing drift
  if [ -f "$HOME/.config/xdg-desktop-portal/hyprland-portals.conf" ]; then
    if diff -q "$REPO_ROOT/config/xdg-desktop-portal/hyprland-portals.conf" "$HOME/.config/xdg-desktop-portal/hyprland-portals.conf" >/dev/null 2>&1; then
      ok "hyprland-portals.conf in sync with repo"
    else
      warn "hyprland-portals.conf differs from ~/.config/xdg-desktop-portal/hyprland-portals.conf"
    fi
  else
    warn "~/.config/xdg-desktop-portal/hyprland-portals.conf not installed"
  fi

  if [ -f /usr/local/bin/metro-hotspot-ctl ]; then
    if diff -q "$REPO_ROOT/system/bin/metro-hotspot-ctl" /usr/local/bin/metro-hotspot-ctl >/dev/null 2>&1; then
      ok "/usr/local/bin/metro-hotspot-ctl in sync with repo"
    else
      warn "/usr/local/bin/metro-hotspot-ctl out of sync (run: sudo install -m 755 system/bin/metro-hotspot-ctl /usr/local/bin/)"
    fi
  else
    warn "/usr/local/bin/metro-hotspot-ctl not installed"
  fi

  if [ -f /etc/systemd/system-sleep/metro-fprintd-sleep ]; then
    if diff -q "$REPO_ROOT/system/systemd/system-sleep/metro-fprintd-sleep" /etc/systemd/system-sleep/metro-fprintd-sleep >/dev/null 2>&1; then
      ok "/etc/systemd/system-sleep/metro-fprintd-sleep in sync with repo"
    else
      warn "/etc/systemd/system-sleep/metro-fprintd-sleep out of sync"
    fi
  fi

  if [ -r /etc/greetd/metro-greeter/shell.qml ]; then
    if diff -q "$REPO_ROOT/system/greetd/metro-greeter/shell.qml" /etc/greetd/metro-greeter/shell.qml >/dev/null 2>&1; then
      ok "/etc/greetd/metro-greeter/shell.qml in sync with repo"
    else
      warn "/etc/greetd/metro-greeter/shell.qml differs from repo"
    fi
  fi

  # 2.4 Repo release binary <-> ~/.local/bin/metro-core freshness
  if [ -f "$REPO_ROOT/metro-core/target/release/metro-core" ] && [ -f "$HOME/.local/bin/metro-core" ]; then
    h1="$(sha256sum "$REPO_ROOT/metro-core/target/release/metro-core" | awk '{print $1}')"
    h2="$(sha256sum "$HOME/.local/bin/metro-core" | awk '{print $1}')"
    if [ "$h1" = "$h2" ]; then
      ok "~/.local/bin/metro-core matches latest release build"
    else
      warn "~/.local/bin/metro-core differs from metro-core/target/release/metro-core"
    fi
  fi

  # 2.5 Quickshell live log health
  if command -v qs >/dev/null 2>&1 && pgrep -x quickshell >/dev/null 2>&1; then
    qs_log="$(qs log -c metro 2>&1 || true)"
    qml_errs="$(printf '%s\n' "$qs_log" | grep -iE 'TypeError|ReferenceError|Cannot assign|is not a type|SyntaxError|ERROR:' || true)"
    if [ -n "$qml_errs" ]; then
      fail "QML runtime errors found in qs log -c metro:"
      printf '%s\n' "$qml_errs" | tail -n 10 | sed 's/^/         /'
    else
      ok "qs log -c metro has 0 QML runtime errors"
    fi
    if printf '%s\n' "$qs_log" | grep -q '\[metro-polkit\] registered: true'; then
      ok "Metro Polkit agent registered"
    else
      warn "Metro Polkit agent registration not seen in current log"
    fi
  else
    warn "quickshell not running (skipping live log check)"
  fi

  # 2.6 Process count & RSS check (no duplicates / orphan osk-kbd)
  qs_cnt="$(pgrep -cx quickshell 2>/dev/null || true)"; qs_cnt="${qs_cnt:-0}"
  tg_cnt="$(pgrep -cf 'metro-core touch-gestures' 2>/dev/null || true)"; tg_cnt="${tg_cnt:-0}"
  cp_cnt="$(pgrep -cf 'metro-core companion' 2>/dev/null || true)"; cp_cnt="${cp_cnt:-0}"
  osk_cnt="$(pgrep -cf 'metro-core osk-kbd' 2>/dev/null || true)"; osk_cnt="${osk_cnt:-0}"

  if [ "$qs_cnt" -eq 1 ]; then
    ok "quickshell running (1 instance)"
  elif [ "$qs_cnt" -gt 1 ]; then
    fail "Duplicate quickshell instances detected ($qs_cnt)"
  else
    warn "quickshell is not running"
  fi

  if [ "$tg_cnt" -le 1 ] && [ "$cp_cnt" -le 1 ]; then
    ok "metro-core daemons clean (companion=$cp_cnt, touch-gestures=$tg_cnt, osk-kbd=$osk_cnt)"
  else
    fail "Duplicate metro-core daemon detected (companion=$cp_cnt, touch-gestures=$tg_cnt)"
  fi

  total_kb="$(ps -eo rss,args | awk '/quickshell -c metro|metro-core (companion|touch-gestures|osk-kbd)/ && !/awk/ {s+=$1} END {print s+0}')"
  total_mb="$(awk -v kb="$total_kb" 'BEGIN {printf "%.1f", kb/1024}')"
  ok "Combined Metro shell + daemons RSS: ${total_mb} MB"
fi

# ==============================================================================
# SUMMARY
# ==============================================================================
hdr "Summary"
printf '  Passed: %d  |  Warnings: %d  |  Failed: %d\n' "$PASS" "$WARN" "$FAIL"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
