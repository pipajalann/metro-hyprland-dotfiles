#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-}"
SSID="${2:-CachyOS-Hotspot}"
PASS="${3:-12345678}"
AUTO_OFF="${4:-1}"
CTL="/usr/local/bin/metro-hotspot-ctl"
METRO_CORE="$HOME/.local/bin/metro-core"

is_active() {
  local mode act_if hpid
  mode="$(cat /run/metro-hotspot/mode 2>/dev/null || true)"
  act_if="$(cat /run/metro-hotspot/iface 2>/dev/null || echo ap0)"
  if [ "$mode" = "p2p-go" ] && [ -n "$act_if" ] && [ -e "/sys/class/net/$act_if" ]; then
    return 0
  fi
  if [ -f /run/metro-hotspot/hostapd.pid ] && [ -e "/sys/class/net/$act_if" ]; then
    hpid="$(cat /run/metro-hotspot/hostapd.pid 2>/dev/null || true)"
    if [ -n "$hpid" ] && [ -r "/proc/$hpid/comm" ] && [ "$(cat "/proc/$hpid/comm" 2>/dev/null || true)" = "hostapd" ]; then
      return 0
    fi
  fi
  return 1
}

case "$ACTION" in
  status)
    if is_active; then
      echo "active"
      exit 0
    fi
    echo "inactive"
    exit 1
    ;;
  info)
    exec "$METRO_CORE" hotspot-helper info
    ;;
  qr)
    exec "$METRO_CORE" hotspot-helper qr
    ;;
  start)
    nmcli radio wifi on >/dev/null 2>&1 || true
    printf '%s\n%s\n%s\n' "$SSID" "$PASS" "$AUTO_OFF" | pkexec "$CTL" start
    ;;
  kick)
    pkexec "$CTL" kick "${2:-}"
    ;;
  stop)
    if is_active || [ -e /sys/class/net/ap0 ] || [ -d /run/metro-hotspot ]; then
      pkexec "$CTL" stop
    fi
    nmcli connection down Hotspot >/dev/null 2>&1 || true
    ;;
  *)
    echo "Usage: $0 {status|info|qr|start <ssid> <pass> [autoOff]|kick <mac>|stop}" >&2
    exit 1
    ;;
esac
