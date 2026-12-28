#!/usr/bin/env bash
set -euo pipefail

# Metro Greeter: Fix boot fingerprint reliability + minimal fingerprint-only / password-squares-only UI

if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    echo "Run with sudo: sudo /home/pipa/.config/quickshell/metro/scripts/setup/setup-greeter-fp.sh"
    exit 1
fi

echo "[1/3] Tuning /etc/pam.d/greetd (max-tries=3 timeout=10 so typed password never deadlocks behind fprintd)..."
PAM_GREETD="/etc/pam.d/greetd"
[ ! -f "${PAM_GREETD}.bak-fp" ] && cp -a "$PAM_GREETD" "${PAM_GREETD}.bak-fp"
sed -i 's|pam_fprintd\.so.*|pam_fprintd.so max-tries=3 timeout=10|' "$PAM_GREETD"
grep "pam_fprintd" "$PAM_GREETD"

echo "[2/3] Pre-warming fprintd.service alongside greetd.service..."
mkdir -p /etc/systemd/system/greetd.service.d
cat > /etc/systemd/system/greetd.service.d/silent.conf << 'EOF'
[Unit]
Wants=fprintd.service

[Service]
StandardOutput=null
StandardError=null
EOF
chmod 644 /etc/systemd/system/greetd.service.d/silent.conf
systemctl daemon-reload

echo "[3/3] Updating /etc/greetd/metro-greeter/shell.qml to minimal fingerprint-only / password-squares-only UI..."
GREETER_QML="/etc/greetd/metro-greeter/shell.qml"
[ ! -f "${GREETER_QML}.bak-fp" ] && cp -a "$GREETER_QML" "${GREETER_QML}.bak-fp"

python3 - "$GREETER_QML" << 'PYEOF'
import sys

path = sys.argv[1]
text = open(path, "r", encoding="utf-8").read()

# 1. Add auto-clear timer for errorText so UI stays minimal
old_err = '    property string errorText: ""'
new_err = '''    property string errorText: ""

    onErrorTextChanged: {
        if (errorText.length > 0) errorClearTimer.restart();
        else errorClearTimer.stop();
    }

    Timer {
        id: errorClearTimer
        interval: 2600
        repeat: false
        onTriggered: root.errorText = ""
    }'''

if "id: errorClearTimer" not in text:
    assert old_err in text, "errorText property not found"
    text = text.replace(old_err, new_err, 1)

# 2. Mark fpPromptActive = true immediately when PAM session starts (cleared once PAM moves to password prompt)
old_start = '''        if (Greetd.state === GreetdState.Inactive && !sessionRestartTimer.running) {
            cancellingIntentionally = false;
            waitingForResponse = false;
            Greetd.createSession(root.targetUser);
        }'''
new_start = '''        if (Greetd.state === GreetdState.Inactive && !sessionRestartTimer.running) {
            cancellingIntentionally = false;
            waitingForResponse = false;
            fpPromptActive = true;
            Greetd.createSession(root.targetUser);
        }'''
if old_start in text:
    text = text.replace(old_start, new_start, 1)

old_timer_start = '''            if (Greetd.state === GreetdState.Inactive) {
                root.cancellingIntentionally = false;
                root.waitingForResponse = false;
                Greetd.createSession(root.targetUser);
            }'''
new_timer_start = '''            if (Greetd.state === GreetdState.Inactive) {
                root.cancellingIntentionally = false;
                root.waitingForResponse = false;
                root.fpPromptActive = true;
                Greetd.createSession(root.targetUser);
            }'''
if old_timer_start in text:
    text = text.replace(old_timer_start, new_timer_start, 1)

# 2b. Ensure authWatchdog is 30s (> pam_fprintd timeout=10s) so typing password immediately on boot never aborts prematurely
text = text.replace(
    "    // 15s safety watchdog\n    Timer {\n        id: authWatchdog\n        interval: 15000",
    "    // 30s safety watchdog (exceeds pam_fprintd timeout so early password entry never aborts)\n    Timer {\n        id: authWatchdog\n        interval: 30000",
)

# 3. Replace bottom-center prompt block with minimal fingerprint-only / password-squares-only UI
marker = "                // === BOTTOM CENTER: BORDERLESS PASSWORD / FINGERPRINT PROMPT ==="
idx = text.find(marker)
if idx < 0:
    marker = "                // === BOTTOM CENTER: MINIMAL FINGERPRINT-ONLY / PASSWORD SQUARES-ONLY ==="
    idx = text.find(marker)
assert idx >= 0, "Bottom center prompt marker not found"

new_bottom = '''                // === BOTTOM CENTER: MINIMAL FINGERPRINT-ONLY / PASSWORD SQUARES-ONLY ===
                Item {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 92
                    width: 420
                    height: 44

                    // Mode 1: Typing password -> ONLY password sensor squares
                    Row {
                        anchors.centerIn: parent
                        spacing: 10
                        visible: root.typedPassword.length > 0

                        Repeater {
                            model: Math.min(20, root.typedPassword.length)
                            Rectangle {
                                width: 10
                                height: 10
                                radius: 0
                                color: root.authenticating ? root.accentColor : root.textColor
                            }
                        }
                    }

                    // Mode 2: Idle (no password typed) -> ONLY fingerprint icon (tap to rescan if timed out)
                    Item {
                        anchors.centerIn: parent
                        width: parent.width
                        height: 44
                        visible: root.typedPassword.length === 0

                        Text {
                            visible: root.errorText.length > 0
                            anchors.centerIn: parent
                            text: root.errorText
                            color: "#e51400"
                            font.family: root.fontFamily
                            font.pixelSize: 15
                            font.weight: Font.Medium
                        }

                        Item {
                            visible: root.errorText.length === 0
                            anchors.centerIn: parent
                            width: 44
                            height: 44

                            Image {
                                anchors.centerIn: parent
                                width: 32
                                height: 32
                                sourceSize: Qt.size(64, 64)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: root.authenticating ? 0.45 : (root.fpPromptActive ? 1.0 : 0.42)
                                Behavior on opacity { NumberAnimation { duration: 180 } }
                                source: "data:image/svg+xml;utf8," + encodeURIComponent(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (root.fpPromptActive ? root.accentColor.toString() : root.textMuted.toString()) +
                                    '" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">' +
                                    '<path d="M12 10a2 2 0 0 0-2 2c0 1.02-.1 2.51-.26 4"/>' +
                                    '<path d="M14 13.12c0 2.38 0 6.38-1 8.88"/>' +
                                    '<path d="M17.29 21.02c.12-.6.43-2.3.5-3.02"/>' +
                                    '<path d="M2 12a10 10 0 0 1 18-6"/>' +
                                    '<path d="M2 16h.01"/>' +
                                    '<path d="M21.8 16c.2-2 .131-5.354 0-6"/>' +
                                    '<path d="M5 19.5C5.5 18 6 15 6 12a6 6 0 0 1 .34-2"/>' +
                                    '<path d="M8.65 22c.21-.66.45-1.32.57-2"/>' +
                                    '<path d="M9 6.8a6 6 0 0 1 9 5.2v2"/>' +
                                    '</svg>'
                                )
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.rescanFingerprint();
                                    keyCatcher.forceActiveFocus();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
'''

text = text[:idx] + new_bottom
with open(path, "w", encoding="utf-8") as f:
    f.write(text)
print("      Updated Metro Greeter UI cleanly.")
PYEOF

echo ""
echo "Done! Both MetroLockscreen (Super+L) and Metro Greeter (boot login) now use the minimal fingerprint-only / password-squares-only UI."
