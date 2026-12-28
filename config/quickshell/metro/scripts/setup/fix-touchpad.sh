#!/usr/bin/env bash
set -euo pipefail

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Jalankan dengan sudo: sudo /home/pipa/.config/quickshell/metro/scripts/setup/fix-touchpad.sh"
    exit 1
fi

echo "[1/2] Memasang kalibrasi sensitivitas tekanan touchpad ThinkPad T490 (Synaptics TM3471-020)..."
mkdir -p /etc/libinput
cat > /etc/libinput/local-overrides.quirks << 'EOF'
[Lenovo ThinkPad T490 Synaptics TM3471-020 Touchpad]
MatchName=*Synaptics TM3471-020*
MatchUdevType=touchpad
AttrPressureRange=10:6
AttrPalmPressureThreshold=250
AttrThumbPressureThreshold=220
AttrEventCode=-ABS_MT_TOOL_TYPE
EOF
chmod 644 /etc/libinput/local-overrides.quirks

echo "[2/2] Me-reload driver touchpad rmi_smbus secara live (tanpa reboot)..."
modprobe -r rmi_smbus
sleep 0.3
modprobe rmi_smbus

echo "Selesai! Silakan langsung tes scroll 2 jari di YouTube & swipe 3 jari pindah halaman."
