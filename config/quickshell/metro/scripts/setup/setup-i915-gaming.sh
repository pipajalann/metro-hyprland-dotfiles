#!/usr/bin/env bash
set -euo pipefail

# Desktop Metro UI — Intel i915 + ThinkPad Active Cooling, 27W Power Balance & Wi-Fi Latency Setup
# Safe & idempotent: hardware-guarded so non-ThinkPad / non-Intel systems skip inapplicable steps.

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo $0" >&2
    exit 1
fi

echo "[1/7] Checking GRUB for i915.enable_psr=0 i915.enable_fbc=0..."
GRUB_FILE="/etc/default/grub"
if [ -f "$GRUB_FILE" ]; then
    if [ ! -f "${GRUB_FILE}.bak-metro" ]; then
        cp -a "$GRUB_FILE" "${GRUB_FILE}.bak-metro"
        echo "      Backup saved to ${GRUB_FILE}.bak-metro"
    fi

    GRUB_CHANGED="$(python3 - "$GRUB_FILE" << 'PYEOF'
import re, sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
m = re.search(r"^(GRUB_CMDLINE_LINUX_DEFAULT=)([\"'])(.*?)\2\s*$", text, re.M)
if not m:
    raise SystemExit("Could not find GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub")

prefix, quote, vals = m.group(1), m.group(2), m.group(3)
orig_tokens = vals.split()
tokens = list(orig_tokens)
for flag in ("i915.enable_psr=0", "i915.enable_fbc=0"):
    key = flag.split("=")[0] + "="
    tokens = [t for t in tokens if not t.startswith(key)]
    tokens.append(flag)

new_line = f"{prefix}{quote}{' '.join(tokens)}{quote}"
new_text = text[:m.start()] + new_line + text[m.end():]
if new_text != text:
    with open(path, "w", encoding="utf-8") as f:
        f.write(new_text)
    print("changed")
else:
    print("unchanged")
PYEOF
)"

    if [ "$GRUB_CHANGED" = "changed" ]; then
        echo "[2/7] Regenerating /boot/grub/grub.cfg..."
        grub-mkconfig -o /boot/grub/grub.cfg
    else
        echo "[2/7] GRUB flags already up to date (skipping grub-mkconfig)."
    fi
else
    echo "[2/7] /etc/default/grub not found; skipping GRUB update."
fi

echo "[3/7] Installing udev & tmpfiles rules for wheel Game Mode control (iGPU clocks + CPU EPP + ThinkPad fan)..."
cat > /etc/udev/rules.d/99-i915-gamemode.rules << 'EOF'
# Intel i915 Gaming Stability & Metro Game Mode runtime clock / EPP control (wheel group)
ACTION=="add", SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTR{gt_min_freq_mhz}=="*", \
    RUN+="/bin/sh -c 'chgrp wheel /sys$devpath/gt_min_freq_mhz /sys$devpath/gt_boost_freq_mhz /sys$devpath/engine/rcs0/preempt_timeout_ms 2>/dev/null; chmod 664 /sys$devpath/gt_min_freq_mhz /sys$devpath/gt_boost_freq_mhz /sys$devpath/engine/rcs0/preempt_timeout_ms 2>/dev/null; printf 10000 > /sys$devpath/engine/rcs0/preempt_timeout_ms 2>/dev/null || true'"
ACTION=="add", SUBSYSTEM=="cpu", KERNEL=="cpu[0-9]*", \
    RUN+="/bin/sh -c 'chgrp wheel /sys$devpath/cpufreq/energy_performance_preference 2>/dev/null; chmod 664 /sys$devpath/cpufreq/energy_performance_preference 2>/dev/null || true'"
EOF
chmod 644 /etc/udev/rules.d/99-i915-gamemode.rules

cat > /etc/tmpfiles.d/99-metro-gamemode.conf << 'EOF'
# Allow wheel users (Metro Game Mode) to balance CPU EPP & ThinkPad Active Cooling without sudo
z /proc/acpi/ibm/fan 0664 root wheel -
z /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference 0664 root wheel -
EOF
chmod 644 /etc/tmpfiles.d/99-metro-gamemode.conf
udevadm control --reload-rules

for c in /sys/class/drm/card[0-9]*; do
    for attr in gt_min_freq_mhz gt_boost_freq_mhz engine/rcs0/preempt_timeout_ms; do
        if [ -f "$c/$attr" ]; then
            chgrp wheel "$c/$attr" 2>/dev/null || true
            chmod 664 "$c/$attr" 2>/dev/null || true
        fi
    done
    if [ -f "$c/engine/rcs0/preempt_timeout_ms" ]; then
        printf '10000' > "$c/engine/rcs0/preempt_timeout_ms" 2>/dev/null || true
    fi
done
for epp in /sys/devices/system/cpu/cpu[0-9]*/cpufreq/energy_performance_preference; do
    if [ -f "$epp" ]; then
        chgrp wheel "$epp" 2>/dev/null || true
        chmod 664 "$epp" 2>/dev/null || true
    fi
done

echo "[4/7] Configuring ThinkPad Active Cooling (thinkpad_acpi fan_control=1)..."
if [ -e /proc/acpi/ibm/fan ]; then
    mkdir -p /etc/modprobe.d
    cat > /etc/modprobe.d/99-thinkpad-fan.conf << 'EOF'
# Enable user-space Game Mode Active Cooling override when ThinkPad dytc_lapmode falsely triggers
options thinkpad_acpi fan_control=1
EOF
    chmod 644 /etc/modprobe.d/99-thinkpad-fan.conf

    if [ "$(cat /sys/module/thinkpad_acpi/parameters/fan_control 2>/dev/null || echo N)" != "Y" ]; then
        PPD_WAS_ACTIVE=0
        systemctl is-active --quiet power-profiles-daemon.service && PPD_WAS_ACTIVE=1 || true
        [ "$PPD_WAS_ACTIVE" -eq 1 ] && systemctl stop power-profiles-daemon.service 2>/dev/null || true
        if modprobe -r thinkpad_acpi 2>/dev/null && modprobe thinkpad_acpi fan_control=1 2>/dev/null; then
            echo "      Reloaded thinkpad_acpi live with fan_control=1!"
        else
            modprobe thinkpad_acpi 2>/dev/null || true
            echo "      thinkpad_acpi is in use; fan_control=1 will activate cleanly on next reboot."
        fi
        [ "$PPD_WAS_ACTIVE" -eq 1 ] && systemctl start power-profiles-daemon.service 2>/dev/null || true
    fi
    chgrp wheel /proc/acpi/ibm/fan 2>/dev/null || true
    chmod 664 /proc/acpi/ibm/fan 2>/dev/null || true
else
    echo "      Non-ThinkPad system detected; skipping thinkpad_acpi fan_control."
fi

echo "[5/7] Tuning /etc/throttled.conf to Lenovo LITSSVC sweet spot (27W AC / 15W Battery)..."
THROTTLED_CONF="/etc/throttled.conf"
if [ -f "$THROTTLED_CONF" ]; then
    [ ! -f "${THROTTLED_CONF}.bak-metro" ] && cp -a "$THROTTLED_CONF" "${THROTTLED_CONF}.bak-metro"
    python3 - "$THROTTLED_CONF" << 'PYEOF'
import re, sys

path = sys.argv[1]
lines = open(path, "r", encoding="utf-8").read().splitlines(True)
sec = ""
out = []
targets = {
    "BATTERY": {"PL1_Tdp_W": "15", "PL2_Tdp_W": "29", "Trip_Temp_C": "80"},
    "AC":      {"PL1_Tdp_W": "27", "PL2_Tdp_W": "44", "Trip_Temp_C": "93"},
}
for ln in lines:
    m_sec = re.match(r"^\s*\[([^\]]+)\]\s*$", ln)
    if m_sec:
        sec = m_sec.group(1).strip().upper()
        out.append(ln)
        continue
    if sec in targets:
        m_kv = re.match(r"^(\s*)([A-Za-z0-9_]+)(\s*:\s*)([^#\r\n]+)(.*)$", ln)
        if m_kv and m_kv.group(2) in targets[sec]:
            key = m_kv.group(2)
            ln = f"{m_kv.group(1)}{key}{m_kv.group(3)}{targets[sec][key]}{m_kv.group(5)}\n"
    out.append(ln)

with open(path, "w", encoding="utf-8") as f:
    f.writelines(out)
print("      Updated throttled.conf -> AC: PL1=27W PL2=44W Trip=93C | BATTERY: PL1=15W PL2=29W Trip=80C")
PYEOF
    systemctl restart throttled.service 2>/dev/null || true
else
    echo "      /etc/throttled.conf not found; skipping throttled tuning."
fi

echo "[6/7] Configuring Intel iwlwifi / iwlmvm maximum stability (power_save=0, power_scheme=1) & P2P Hotspot rules..."
if [ -d /sys/module/iwlwifi ]; then
    mkdir -p /etc/modprobe.d
    cat > /etc/modprobe.d/99-iwlwifi-metro.conf << 'EOF'
# Prevent Intel Wi-Fi micro-sleep latency spikes in online games & concurrent Hotspot/P2P-GO
options iwlwifi power_save=0
options iwlmvm power_scheme=1
EOF
    chmod 644 /etc/modprobe.d/99-iwlwifi-metro.conf
    for wdir in /sys/class/net/*/wireless; do # skip ap0 & p2p-*
        [ -e "$wdir" ] || continue
        wif="$(basename "$(dirname "$wdir")")"
        case "$wif" in ap0|p2p-*) continue ;; esac
        iw dev "$wif" set power_save off 2>/dev/null || true
    done
fi
if [ -d /etc/NetworkManager ]; then
    mkdir -p /etc/NetworkManager/conf.d
    cat > /etc/NetworkManager/conf.d/90-unmanage-ap0.conf << 'EOF'
[keyfile]
unmanaged-devices=interface-name:ap0;interface-name:p2p-wl*
EOF
    chmod 644 /etc/NetworkManager/conf.d/90-unmanage-ap0.conf
    command -v nmcli >/dev/null 2>&1 && nmcli general reload conf >/dev/null 2>&1 || true
fi

echo "[7/7] Syncing canonical /usr/local/bin/metro-hotspot-ctl (with 5GHz -> 2.4GHz P2P-GO support)..."
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_HOTSPOT="$SCRIPT_DIR/../../../../../system/bin/metro-hotspot-ctl"
if [ ! -f "$REPO_HOTSPOT" ] && [ -n "${SUDO_USER:-}" ]; then
    USER_HOME="$(getent passwd "$SUDO_USER" | cut -d: -f6 || true)"
    [ -n "$USER_HOME" ] && REPO_HOTSPOT="$USER_HOME/Projects/metro-hyprland-dotfiles/system/bin/metro-hotspot-ctl"
fi
if [ -f "$REPO_HOTSPOT" ]; then
    install -Dm755 "$REPO_HOTSPOT" /usr/local/bin/metro-hotspot-ctl
    bash -n /usr/local/bin/metro-hotspot-ctl
    echo "      Synced /usr/local/bin/metro-hotspot-ctl"
fi

echo ""
echo "Done! 27W throttled balance, iGPU/CPU EPP Game Mode, Wi-Fi low-latency config, and Dual-Band P2P-GO Hotspot are ready."
echo "Note: Reboot once if thinkpad_acpi or iwlmvm was busy so fan_control=1 & power_scheme=1 load into the kernel."
