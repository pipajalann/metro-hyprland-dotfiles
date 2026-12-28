#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo /home/pipa/.config/quickshell/metro/scripts/setup/setup-i915-gaming.sh"
    exit 1
fi

echo "[1/4] Updating GRUB with i915.enable_psr=0 i915.enable_fbc=0..."
GRUB_FILE="/etc/default/grub"
if [ ! -f "$GRUB_FILE" ]; then
    echo "Error: $GRUB_FILE not found." >&2
    exit 1
fi

if [ ! -f "${GRUB_FILE}.bak-metro" ]; then
    cp -a "$GRUB_FILE" "${GRUB_FILE}.bak-metro"
    echo "      Backup saved to ${GRUB_FILE}.bak-metro"
fi

python3 - "$GRUB_FILE" << 'PYEOF'
import re, sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
m = re.search(r"^(GRUB_CMDLINE_LINUX_DEFAULT=)([\"'])(.*?)\2\s*$", text, re.M)
if not m:
    raise SystemExit("Could not find GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub")

prefix, quote, vals = m.group(1), m.group(2), m.group(3)
tokens = vals.split()
for flag in ("i915.enable_psr=0", "i915.enable_fbc=0"):
    key = flag.split("=")[0] + "="
    tokens = [t for t in tokens if not t.startswith(key)]
    tokens.append(flag)

new_line = f"{prefix}{quote}{' '.join(tokens)}{quote}"
new_text = text[:m.start()] + new_line + text[m.end():]
with open(path, "w", encoding="utf-8") as f:
    f.write(new_text)
print("      GRUB_CMDLINE_LINUX_DEFAULT ->", new_line)
PYEOF

echo "[2/4] Regenerating /boot/grub/grub.cfg..."
grub-mkconfig -o /boot/grub/grub.cfg

echo "[3/4] Installing udev rule for wheel access to iGPU clock & 10s rcs0 preempt timeout..."
cat > /etc/udev/rules.d/99-i915-gamemode.rules << 'EOF'
# Intel i915 Gaming Stability & Metro Game Mode runtime clock control (wheel group)
ACTION=="add", SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTR{gt_min_freq_mhz}=="*", \
    RUN+="/bin/sh -c 'chgrp wheel /sys$devpath/gt_min_freq_mhz /sys$devpath/engine/rcs0/preempt_timeout_ms 2>/dev/null; chmod 664 /sys$devpath/gt_min_freq_mhz /sys$devpath/engine/rcs0/preempt_timeout_ms 2>/dev/null; printf 10000 > /sys$devpath/engine/rcs0/preempt_timeout_ms 2>/dev/null || true'"
EOF
chmod 644 /etc/udev/rules.d/99-i915-gamemode.rules
udevadm control --reload-rules

echo "[4/4] Applying runtime permissions & 10s rcs0 timeout immediately..."
for c in /sys/class/drm/card[0-9]*; do
    if [ -f "$c/gt_min_freq_mhz" ]; then
        chgrp wheel "$c/gt_min_freq_mhz" 2>/dev/null || true
        chmod 664 "$c/gt_min_freq_mhz" 2>/dev/null || true
    fi
    if [ -f "$c/engine/rcs0/preempt_timeout_ms" ]; then
        chgrp wheel "$c/engine/rcs0/preempt_timeout_ms" 2>/dev/null || true
        chmod 664 "$c/engine/rcs0/preempt_timeout_ms" 2>/dev/null || true
        printf '10000' > "$c/engine/rcs0/preempt_timeout_ms" 2>/dev/null || true
        echo "      $c/engine/rcs0/preempt_timeout_ms = $(cat "$c/engine/rcs0/preempt_timeout_ms")"
    fi
done

echo ""
echo "Done! GPU Game Mode clock & 10s timeout are active NOW."
echo "Reboot once so i915.enable_psr=0 and i915.enable_fbc=0 take effect."
