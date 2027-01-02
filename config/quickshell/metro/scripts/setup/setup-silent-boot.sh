#!/usr/bin/env bash
set -euo pipefail

# CachyOS Desktop Metro UI — Seamless Silent Boot, Early KMS, Shutdown Splash & Clean Post-Login
# Safe & idempotent: creates .bak-silent-boot backups before modifying system files.

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo $0" >&2
    exit 1
fi

echo "[1/7] Configuring silent boot kernel flags in /etc/default/grub (keeping 5s GRUB menu)..."
GRUB_FILE="/etc/default/grub"
if [ ! -f "$GRUB_FILE" ]; then
    echo "Error: $GRUB_FILE not found." >&2
    exit 1
fi
[ ! -f "${GRUB_FILE}.bak-silent-boot" ] && cp -a "$GRUB_FILE" "${GRUB_FILE}.bak-silent-boot"

python3 - "$GRUB_FILE" << 'PYEOF'
import re, sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
m = re.search(r"^(GRUB_CMDLINE_LINUX_DEFAULT=)([\"'])(.*?)\2\s*$", text, re.M)
if not m:
    raise SystemExit("Could not find GRUB_CMDLINE_LINUX_DEFAULT in /etc/default/grub")

prefix, quote, vals = m.group(1), m.group(2), m.group(3)
tokens = vals.split()

desired = [
    ("quiet", None),
    ("splash", None),
    ("loglevel", "3"),
    ("systemd.show_status", "false"),
    ("rd.systemd.show_status", "false"),
    ("udev.log_level", "3"),
    ("rd.udev.log_level", "3"),
    ("vt.global_cursor_default", "0"),
]

# Remove console=tty* (forces Plymouth text details) and fbcon=nodefer (wipes GRUB splash before Plymouth!)
tokens = [t for t in tokens if not t.startswith("console=") and t != "fbcon=nodefer"]

for key, val in desired:
    if val is None:
        if key not in tokens:
            tokens.append(key)
    else:
        kprefix = key + "="
        tokens = [t for t in tokens if not t.startswith(kprefix)]
        tokens.append(f"{key}={val}")

new_line = f"{prefix}{quote}{' '.join(tokens)}{quote}"
new_text = text[:m.start()] + new_line + text[m.end():]
# Lock GRUB_GFXMODE=1920x1080,auto & GRUB_GFXPAYLOAD_LINUX=keep (keeps Windows dual-boot menu intact!)
if re.search(r"^GRUB_GFXMODE=", new_text, re.M):
    new_text = re.sub(r"^GRUB_GFXMODE=.*$", "GRUB_GFXMODE=1920x1080,auto", new_text, flags=re.M)
else:
    new_text += "\nGRUB_GFXMODE=1920x1080,auto\n"
if re.search(r"^GRUB_GFXPAYLOAD_LINUX=", new_text, re.M):
    new_text = re.sub(r"^GRUB_GFXPAYLOAD_LINUX=.*$", "GRUB_GFXPAYLOAD_LINUX=keep", new_text, flags=re.M)
else:
    new_text += "\nGRUB_GFXPAYLOAD_LINUX=keep\n"
with open(path, "w", encoding="utf-8") as f:
    f.write(new_text)
print("      GRUB_CMDLINE_LINUX_DEFAULT ->", new_line)
PYEOF

# Generate 1920x1080 pixel-matched CachyOS splash PNG for seamless GRUB -> Kernel -> Plymouth handoff
SPLASH_PNG="/boot/grub/cachyos-splash.png"
PLYM_LOGO="/usr/share/plymouth/themes/cachyos-bootanimation/throbber-25.png"
if [ -f "$PLYM_LOGO" ] && command -v magick >/dev/null 2>&1; then
    magick -size 1920x1080 xc:"#000000" "$PLYM_LOGO" -gravity center -composite -depth 8 -strip "PNG24:$SPLASH_PNG"
    chmod 644 "$SPLASH_PNG"
    echo "      Generated 1:1 8-bit CachyOS boot splash -> $SPLASH_PNG"
fi

GRUB_LINUX="/etc/grub.d/10_linux"
if [ -f "$GRUB_LINUX" ]; then
    [ -f "${GRUB_LINUX}.bak-silent-boot" ] && mv -f "${GRUB_LINUX}.bak-silent-boot" /etc/default/grub-10_linux.bak-silent-boot && chmod 644 /etc/default/grub-10_linux.bak-silent-boot
    [ ! -f /etc/default/grub-10_linux.bak-silent-boot ] && cp "$GRUB_LINUX" /etc/default/grub-10_linux.bak-silent-boot && chmod 644 /etc/default/grub-10_linux.bak-silent-boot
    sed -i '/^[[:space:]]*echo[[:space:]]\+.\$(echo "\$message" | grub_quote).$/d' "$GRUB_LINUX"
    python3 - "$GRUB_LINUX" << 'PYEOF'
import sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
marker = "background_image ${rel_dirname}/grub/cachyos-splash.png"
anchor = '  message="$(gettext_printf "Loading Linux %s ..." ${version})"'
snippet = """  if [ -f /boot/grub/cachyos-splash.png ]; then
    sed "s/^/$submenu_indentation/" << EOF
\tinsmod png
\tbackground_image ${rel_dirname}/grub/cachyos-splash.png
EOF
  fi
"""
if marker not in text and anchor in text:
    text = text.replace(anchor, snippet + anchor, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print("      Injected seamless CachyOS GRUB splash into", path)
elif marker in text:
    print("      Seamless CachyOS GRUB splash already present in", path)
PYEOF
    echo "      Silenced 'Loading Linux / Loading initial ramdisk' messages in $GRUB_LINUX"
fi

grub-mkconfig -o /boot/grub/grub.cfg

echo "[2/7] Checking Early KMS (i915) in /etc/mkinitcpio.conf..."
MKINIT_FILE="/etc/mkinitcpio.conf"
if [ -f "$MKINIT_FILE" ] && grep -qi '0x8086' /sys/class/drm/card*/device/vendor 2>/dev/null; then
    [ ! -f "${MKINIT_FILE}.bak-silent-boot" ] && cp -a "$MKINIT_FILE" "${MKINIT_FILE}.bak-silent-boot"
    python3 - "$MKINIT_FILE" << 'PYEOF'
import re, sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
m = re.search(r"^MODULES=\(([^)]*)\)\s*$", text, re.M)
if not m:
    raise SystemExit("Could not find MODULES=(...) in /etc/mkinitcpio.conf")

mods = m.group(1).split()
if "i915" not in mods:
    mods.insert(0, "i915")
new_line = f"MODULES=({' '.join(mods)})"
new_text = text[:m.start()] + new_line + text[m.end():]
with open(path, "w", encoding="utf-8") as f:
    f.write(new_text)
print("      /etc/mkinitcpio.conf ->", new_line)
PYEOF
else
    echo "      Non-Intel GPU detected (or /etc/mkinitcpio.conf missing); skipping i915 Early KMS injection."
fi

echo "[3/7] Configuring Plymouth (cachyos-bootanimation, ShowDelay=0)..."
PLYM_CONF="/etc/plymouth/plymouthd.conf"
if [ -f "$PLYM_CONF" ]; then
    [ ! -f "${PLYM_CONF}.bak-silent-boot" ] && cp -a "$PLYM_CONF" "${PLYM_CONF}.bak-silent-boot"
    python3 - "$PLYM_CONF" << 'PYEOF'
import re, sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
# Remove UseSimpledrm=1 so Plymouth attaches cleanly to native i915 Early KMS instead of ephemeral simpledrm
text = re.sub(r"^UseSimpledrm=.*\n?", "", text, flags=re.M)
if re.search(r"^ShowDelay=", text, re.M):
    text = re.sub(r"^ShowDelay=.*$", "ShowDelay=0", text, flags=re.M)
else:
    text = re.sub(r"^(\[Daemon\]\s*)$", r"\1\nShowDelay=0", text, count=1, flags=re.M)
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
PYEOF
fi
plymouth-set-default-theme cachyos-bootanimation

echo "[4/7] Rebuilding initramfs (bakes Early KMS i915 + ShowDelay=0 into boot image)..."
mkinitcpio -P

echo "[5/7] Configuring seamless Plymouth -> Greetd handoff (--retain-splash & silent VT1)..."
mkdir -p /etc/systemd/system/plymouth-quit.service.d
cat > /etc/systemd/system/plymouth-quit.service.d/retain-splash.conf << 'EOF'
[Service]
ExecStart=
ExecStart=-/usr/bin/plymouth quit --retain-splash
EOF
chmod 644 /etc/systemd/system/plymouth-quit.service.d/retain-splash.conf

mkdir -p /etc/systemd/system.conf.d
cat > /etc/systemd/system.conf.d/99-silent-boot.conf << 'EOF'
[Manager]
ShowStatus=no
DefaultTimeoutStopSec=10s
EOF
chmod 644 /etc/systemd/system.conf.d/99-silent-boot.conf

mkdir -p /etc/sysctl.d
cat > /etc/sysctl.d/99-silent-printk.conf << 'EOF'
kernel.printk = 0 0 0 0
EOF
chmod 644 /etc/sysctl.d/99-silent-printk.conf
sysctl -q -p /etc/sysctl.d/99-silent-printk.conf || true

systemctl disable getty@tty1.service >/dev/null 2>&1 || true

mkdir -p /etc/systemd/system/greetd.service.d
cat > /etc/systemd/system/greetd.service.d/silent.conf << 'EOF'
[Unit]
Wants=fprintd.service

[Service]
StandardOutput=null
StandardError=null
TTYVTDisallocate=yes
ExecStartPre=-/usr/bin/sh -c "printf '\033[H\033[2J\033[3J\033[?25l' > /dev/tty1 2>/dev/null || true"
ExecStopPost=-/usr/bin/sh -c "printf '\033[H\033[2J\033[3J\033[?25l' > /dev/tty1 2>/dev/null || true"
EOF
chmod 644 /etc/systemd/system/greetd.service.d/silent.conf

for unit in plymouth-poweroff.service plymouth-reboot.service; do
    mkdir -p "/etc/systemd/system/${unit}.d"
    cat > "/etc/systemd/system/${unit}.d/silent-tty1.conf" << 'EOF'
[Service]
ExecStartPre=-/usr/bin/sh -c "printf '\033[H\033[2J\033[3J\033[?25l' > /dev/tty1 2>/dev/null || true"
EOF
    chmod 644 "/etc/systemd/system/${unit}.d/silent-tty1.conf"
done
systemctl daemon-reload

echo "[6/7] Writing zero-leak /etc/greetd/start-greeter.sh & /etc/greetd/start-session.sh..."
mkdir -p /var/lib/greeter/.cache /var/lib/greeter/.config /var/lib/greeter/.local/state /var/lib/greeter/runtime
chown -R greeter:greeter /var/lib/greeter 2>/dev/null || true
chmod 700 /var/lib/greeter /var/lib/greeter/.cache /var/lib/greeter/.config /var/lib/greeter/.local/state /var/lib/greeter/runtime 2>/dev/null || true
usermod -d /var/lib/greeter greeter 2>/dev/null || true

GREETER_SH="/etc/greetd/start-greeter.sh"
if [ -f "$GREETER_SH" ]; then
    [ ! -f "${GREETER_SH}.bak-silent-boot" ] && cp -a "$GREETER_SH" "${GREETER_SH}.bak-silent-boot"
fi
cat > "$GREETER_SH" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Clear active VT via already-open stdout fd (never reopen /dev/tty1 by path!)
printf '\033[H\033[2J\033[3J\033[?25l' 2>/dev/null || true
exec >/var/lib/greeter/hyprland.log 2>&1

export PATH="/usr/local/sbin:/usr/local/bin:/usr/bin"
export HOME="/var/lib/greeter"
export XDG_CACHE_HOME="/var/lib/greeter/.cache"
export XDG_CONFIG_HOME="/var/lib/greeter/.config"
export XDG_STATE_HOME="/var/lib/greeter/.local/state"

mkdir -p "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"
chmod 700 "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"

if [ -z "${XDG_RUNTIME_DIR:-}" ] || [ ! -w "${XDG_RUNTIME_DIR:-}" ]; then
    export XDG_RUNTIME_DIR="/var/lib/greeter/runtime"
    mkdir -p "$XDG_RUNTIME_DIR"
    chmod 700 "$XDG_RUNTIME_DIR"
fi

if [ -f /etc/greetd/hyprland.lua ]; then
    exec /usr/bin/Hyprland --config /etc/greetd/hyprland.lua
else
    exec /usr/bin/start-hyprland
fi
EOF
chmod 755 "$GREETER_SH"

cat > /etc/greetd/start-session.sh << 'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Clear active VT via already-open stdout fd (never reopen /dev/tty1 by path!)
printf '\033[H\033[2J\033[3J\033[?25l' 2>/dev/null || true

mkdir -p "$HOME/.cache" 2>/dev/null || true
exec >"$HOME/.cache/hyprland-session.log" 2>&1

exec /usr/bin/start-hyprland
EOF
chmod 755 /etc/greetd/start-session.sh

echo "[7/7] Verifying Metro Greeter sessionCmd -> /etc/greetd/start-session.sh..."
GREETER_QML="/etc/greetd/metro-greeter/shell.qml"
if [ -f "$GREETER_QML" ]; then
    [ ! -f "${GREETER_QML}.bak-silent-boot" ] && cp -a "$GREETER_QML" "${GREETER_QML}.bak-silent-boot"
    python3 - "$GREETER_QML" << 'PYEOF'
import sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()
old = 'readonly property var sessionCmd: ["/usr/bin/start-hyprland"]'
new = 'readonly property var sessionCmd: ["/etc/greetd/start-session.sh"]'
if old in text:
    text = text.replace(old, new, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print("      Updated sessionCmd -> /etc/greetd/start-session.sh")
elif new in text:
    print("      sessionCmd already wired to /etc/greetd/start-session.sh")
else:
    raise SystemExit("Warning: unexpected sessionCmd format in " + path)
PYEOF
fi

echo ""
echo "Done! Early KMS (i915) + ShowDelay=0 are now baked into initramfs and Plymouth uses --retain-splash."
echo "Reboot to test the seamless boot -> CachyOS logo -> Metro Greeter -> Metro Loading Screen flow!"
