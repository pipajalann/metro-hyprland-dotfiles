#!/usr/bin/env bash
set -euo pipefail

# CachyOS Desktop Metro UI — Clean up minor boot log conflicts & race conditions
# 1) Disable unused thermald (ThinkPad T490 uses throttled + DYTC)
# 2) Disable duplicate mDNS in systemd-resolved so avahi-daemon runs cleanly without conflicts
# 3) Fix BAT0 Battery Care udev race condition before thinkpad_acpi attaches
# 4) Remove unused metro-boot-splash flag touch in /etc/greetd/start-session.sh

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo /home/pipa/.config/quickshell/metro/scripts/setup/fix-system-polish.sh"
    exit 1
fi

echo "[1/6] Disabling unused thermald.service (throttled is active)..."
systemctl disable --now thermald.service 2>/dev/null || true

echo "[2/6] Resolving mDNS conflict (systemd-resolved MulticastDNS=no, keeping avahi-daemon)..."
mkdir -p /etc/systemd/resolved.conf.d
cat > /etc/systemd/resolved.conf.d/no-mdns.conf << 'EOF'
[Resolve]
MulticastDNS=no
EOF
chmod 644 /etc/systemd/resolved.conf.d/no-mdns.conf
systemctl restart systemd-resolved.service 2>/dev/null || true
systemctl restart avahi-daemon.service 2>/dev/null || true

echo "[3/6] Fixing BAT0 Battery Care udev race condition..."
cat > /etc/udev/rules.d/99-thinkpad-battery-care.rules << 'EOF'
# ThinkPad T490 Battery Care: only run once thinkpad_acpi exposes charge_control_* attributes
ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="BAT0", ATTR{charge_control_end_threshold}=="*", \
    RUN+="/bin/sh -c 'chgrp wheel /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; chmod 664 /sys/class/power_supply/BAT0/charge_control_start_threshold /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 85 > /sys/class/power_supply/BAT0/charge_control_end_threshold 2>/dev/null; printf 75 > /sys/class/power_supply/BAT0/charge_control_start_threshold 2>/dev/null || true'"
EOF
chmod 644 /etc/udev/rules.d/99-thinkpad-battery-care.rules
udevadm control --reload-rules

echo "[4/6] Tidying /etc/greetd/start-session.sh..."
cat > /etc/greetd/start-session.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Clear VT1 and hide cursor so post-login DRM handoff is pure black with zero text flash
printf '\033[H\033[2J\033[?25l' >/dev/tty1 2>/dev/null || true

mkdir -p "$HOME/.cache"
exec /usr/bin/start-hyprland >"$HOME/.cache/hyprland-session.log" 2>&1
EOF
chmod 755 /etc/greetd/start-session.sh

echo "[5/6] Hardening /usr/local/bin/metro-hotspot-ctl (iwlwifi power_save off + KDE Connect / Tailscale direct on ap0)..."
HOTSPOT_CTL="/usr/local/bin/metro-hotspot-ctl"
if [ -f "$HOTSPOT_CTL" ]; then
    python3 - "$HOTSPOT_CTL" << 'PYEOF'
import sys

path = sys.argv[1]
txt = open(path, "r", encoding="utf-8").read()

# 1. Restore wlan power_save on stop_hotspot if saved
if "prev_wlan_ps" not in txt:
    txt = txt.replace(
        '  if [ -f "$RUN_DIR/prev_ip_forward" ]; then',
        '  if [ -f "$RUN_DIR/prev_wlan_ps" ] && [ -f "$RUN_DIR/wlan_if" ]; then\n'
        '    iw dev "$(cat "$RUN_DIR/wlan_if" 2>/dev/null)" set power_save "$(cat "$RUN_DIR/prev_wlan_ps" 2>/dev/null)" 2>/dev/null || true\n'
        '  fi\n\n'
        '  if [ -f "$RUN_DIR/prev_ip_forward" ]; then',
        1,
    )

# 2. Add ieee80211w=0 to hostapd.conf for reliable WPA2-PSK 4-way handshake with Android randomized MACs
if "ieee80211w=0" not in txt:
    txt = txt.replace(
        "rsn_pairwise=CCMP\nEOF",
        "rsn_pairwise=CCMP\nieee80211w=0\nEOF",
        1,
    )

# 3. Disable Wi-Fi power_save on wlan_if & ap0 while hotspot is active (prevents iwlwifi EAPOL PSK-MISMATCH timeouts)
if 'set power_save off' not in txt:
    txt = txt.replace(
        '  ip link set dev "$AP_IF" up\n',
        '  ip link set dev "$AP_IF" up\n'
        '  echo "$wlan_if" > "$RUN_DIR/wlan_if"\n'
        '  iw dev "$wlan_if" get power_save 2>/dev/null | awk \'/Power save:/{print tolower($3)}\' > "$RUN_DIR/prev_wlan_ps" || true\n'
        '  iw dev "$wlan_if" set power_save off 2>/dev/null || true\n'
        '  iw dev "$AP_IF" set power_save off 2>/dev/null || true\n',
        1,
    )

# 4. Allow KDE Connect (1714:1764) & Tailscale WireGuard direct (41641/udp) on ap0 through UFW
if "--dport 41641" not in txt:
    txt = txt.replace(
        '  iptables -t filter -I INPUT 1 -i "$AP_IF" -p tcp --dport 53 -m comment --comment "$COMMENT" -j ACCEPT\n',
        '  iptables -t filter -I INPUT 1 -i "$AP_IF" -p tcp --dport 53 -m comment --comment "$COMMENT" -j ACCEPT\n'
        '  iptables -t filter -I INPUT 1 -i "$AP_IF" -p udp --dport 41641 -m comment --comment "$COMMENT" -j ACCEPT\n'
        '  iptables -t filter -I INPUT 1 -i "$AP_IF" -p udp --dport 1714:1764 -m comment --comment "$COMMENT" -j ACCEPT\n'
        '  iptables -t filter -I INPUT 1 -i "$AP_IF" -p tcp --dport 1714:1764 -m comment --comment "$COMMENT" -j ACCEPT\n',
        1,
    )

with open(path, "w", encoding="utf-8") as f:
    f.write(txt)
PYEOF
    chmod 755 "$HOTSPOT_CTL"
    bash -n "$HOTSPOT_CTL"
fi

echo "[6/6] Trimming Btrfs Snapper snapshot limit (50 -> 10) & pruning old excess snapshots..."
SNAPPER_ROOT="/etc/snapper/configs/root"
if [ -f "$SNAPPER_ROOT" ]; then
    [ ! -f "${SNAPPER_ROOT}.bak-metro" ] && cp -a "$SNAPPER_ROOT" "${SNAPPER_ROOT}.bak-metro"
    sed -i \
        -e 's/^NUMBER_LIMIT=".*"/NUMBER_LIMIT="10"/' \
        -e 's/^NUMBER_LIMIT_IMPORTANT=".*"/NUMBER_LIMIT_IMPORTANT="5"/' \
        "$SNAPPER_ROOT"
    if command -v snapper >/dev/null 2>&1; then
        snapper -c root cleanup number || true
        snapper -c root cleanup empty-pre-post || true
    fi
fi

echo ""
echo "Done! System polish, Hotspot hardening, and Btrfs Snapper trim (10 latest snapshots) are applied."
df -h / | awk 'NR==1 || NR==2 {print "      " $0}'
