import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"

// =========================================================================
// METRO VIRTUAL KEYBOARD (OSK) — 0px Pure Flat Metro + Native /dev/uinput
// Lazy-loaded (0 MB RAM when closed), WlrKeyboardFocus.None (never steals focus)
// =========================================================================
PanelWindow {
    id: oskWin

    anchors {
        bottom: true
    }
    margins.bottom: 0
    exclusiveZone: 0
    implicitWidth: Math.min((screen ? screen.width : 1920) - 108, 980)
    implicitHeight: 282
    color: "transparent"
    visible: ThemeState.oskOpen

    WlrLayershell.namespace: "metro-osk"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Layout mode: "abc" | "sym1" | "sym2"
    property string mode: "abc"
    property bool shiftOn: false
    property bool capsLock: false
    property bool ctrlOn: false
    property bool altOn: false
    property double lastShiftTapMs: 0
    property bool kbdReady: false
    property string repeatCmd: ""

    function sendRaw(line) {
        if (!kbdProc.running) return;
        kbdProc.write(line + "\n");
    }

    function sendKey(code, shifted) {
        if (!code) return;
        const useShift = !!shifted || (oskWin.mode === "abc" && (oskWin.shiftOn || oskWin.capsLock));
        if (oskWin.ctrlOn && oskWin.altOn) {
            sendRaw("combo2 CTRL ALT " + code);
            oskWin.ctrlOn = false;
            oskWin.altOn = false;
        } else if (oskWin.ctrlOn) {
            sendRaw(useShift ? ("combo2 CTRL SHIFT " + code) : ("combo CTRL " + code));
            oskWin.ctrlOn = false;
        } else if (oskWin.altOn) {
            sendRaw(useShift ? ("combo2 ALT SHIFT " + code) : ("combo ALT " + code));
            oskWin.altOn = false;
        } else if (useShift) {
            sendRaw("shift_tap " + code);
        } else {
            sendRaw("tap " + code);
        }

        if (oskWin.shiftOn && !oskWin.capsLock) {
            oskWin.shiftOn = false;
        }
    }

    function sendSpecial(code) {
        if (!code) return;
        if (oskWin.ctrlOn) {
            sendRaw("combo CTRL " + code);
            oskWin.ctrlOn = false;
        } else if (oskWin.altOn) {
            sendRaw("combo ALT " + code);
            oskWin.altOn = false;
        } else {
            sendRaw("tap " + code);
        }
    }

    function tapShift() {
        const now = Date.now();
        if (oskWin.capsLock) {
            oskWin.capsLock = false;
            oskWin.shiftOn = false;
        } else if (oskWin.shiftOn && (now - oskWin.lastShiftTapMs) < 380) {
            oskWin.capsLock = true;
            oskWin.shiftOn = true;
        } else {
            oskWin.shiftOn = !oskWin.shiftOn;
        }
        oskWin.lastShiftTapMs = now;
    }

    function startRepeat(cmd) {
        repeatCmd = cmd;
        repeatDelayTimer.restart();
    }

    function stopRepeat() {
        repeatDelayTimer.stop();
        repeatTickTimer.stop();
        repeatCmd = "";
    }

    Timer {
        id: repeatDelayTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (oskWin.repeatCmd.length > 0) repeatTickTimer.start();
        }
    }

    Timer {
        id: repeatTickTimer
        interval: 55
        repeat: true
        onTriggered: {
            if (oskWin.repeatCmd.length > 0) oskWin.sendRaw(oskWin.repeatCmd);
        }
    }

    Process {
        id: kbdProc
        stdinEnabled: true
        running: oskWin.visible
        command: [ThemeState.metroCoreBin, "osk-kbd"]
        stdout: SplitParser {
            onRead: function(line) {
                try {
                    const msg = JSON.parse((line || "").trim() || "{}");
                    if (msg.ready) oskWin.kbdReady = true;
                } catch (e) {}
            }
        }
        onExited: {
            oskWin.kbdReady = false;
        }
    }

    Component.onDestruction: {
        stopRepeat();
        if (kbdProc.running) {
            kbdProc.write("quit\n");
            kbdProc.stdinEnabled = false;
            kbdProc.running = false;
        }
    }

    readonly property var row1Keys: {
        if (mode === "abc") return [
            { l: "q", u: "Q", k: "Q" }, { l: "w", u: "W", k: "W" }, { l: "e", u: "E", k: "E" },
            { l: "r", u: "R", k: "R" }, { l: "t", u: "T", k: "T" }, { l: "y", u: "Y", k: "Y" },
            { l: "u", u: "U", k: "U" }, { l: "i", u: "I", k: "I" }, { l: "o", u: "O", k: "O" },
            { l: "p", u: "P", k: "P" }
        ];
        if (mode === "sym1") return [
            { l: "1", k: "1" }, { l: "2", k: "2" }, { l: "3", k: "3" }, { l: "4", k: "4" }, { l: "5", k: "5" },
            { l: "6", k: "6" }, { l: "7", k: "7" }, { l: "8", k: "8" }, { l: "9", k: "9" }, { l: "0", k: "0" }
        ];
        return [
            { l: "!", k: "1", s: true }, { l: "@", k: "2", s: true }, { l: "#", k: "3", s: true },
            { l: "$", k: "4", s: true }, { l: "%", k: "5", s: true }, { l: "^", k: "6", s: true },
            { l: "&", k: "7", s: true }, { l: "*", k: "8", s: true }, { l: "(", k: "9", s: true },
            { l: ")", k: "0", s: true }
        ];
    }

    readonly property var row2Keys: {
        if (mode === "abc") return [
            { l: "a", u: "A", k: "A" }, { l: "s", u: "S", k: "S" }, { l: "d", u: "D", k: "D" },
            { l: "f", u: "F", k: "F" }, { l: "g", u: "G", k: "G" }, { l: "h", u: "H", k: "H" },
            { l: "j", u: "J", k: "J" }, { l: "k", u: "K", k: "K" }, { l: "l", u: "L", k: "L" }
        ];
        if (mode === "sym1") return [
            { l: "-", k: "MINUS" }, { l: "/", k: "SLASH" }, { l: ":", k: "SEMICOLON", s: true },
            { l: ";", k: "SEMICOLON" }, { l: "(", k: "9", s: true }, { l: ")", k: "0", s: true },
            { l: "@", k: "2", s: true }, { l: "\"", k: "APOSTROPHE", s: true }, { l: "'", k: "APOSTROPHE" }
        ];
        return [
            { l: "_", k: "MINUS", s: true }, { l: "+", k: "EQUAL", s: true }, { l: "=", k: "EQUAL" },
            { l: "[", k: "LEFTBRACE" }, { l: "]", k: "RIGHTBRACE" }, { l: "{", k: "LEFTBRACE", s: true },
            { l: "}", k: "RIGHTBRACE", s: true }, { l: "\\", k: "BACKSLASH" }, { l: "|", k: "BACKSLASH", s: true }
        ];
    }

    readonly property var row3Keys: {
        if (mode === "abc") return [
            { l: "z", u: "Z", k: "Z" }, { l: "x", u: "X", k: "X" }, { l: "c", u: "C", k: "C" },
            { l: "v", u: "V", k: "V" }, { l: "b", u: "B", k: "B" }, { l: "n", u: "N", k: "N" },
            { l: "m", u: "M", k: "M" }
        ];
        if (mode === "sym1") return [
            { l: ".", k: "DOT" }, { l: ",", k: "COMMA" }, { l: "?", k: "SLASH", s: true },
            { l: "!", k: "1", s: true }, { l: "_", k: "MINUS", s: true }, { l: "=", k: "EQUAL" },
            { l: "+", k: "EQUAL", s: true }
        ];
        return [
            { l: "~", k: "GRAVE", s: true }, { l: "`", k: "GRAVE" }, { l: "<", k: "COMMA", s: true },
            { l: ">", k: "DOT", s: true }, { l: "?", k: "SLASH", s: true }, { l: ":", k: "SEMICOLON", s: true },
            { l: "/", k: "SLASH" }
        ];
    }

    component KeyCap: Rectangle {
        id: cap
        property string label: ""
        property string glyphName: ""
        property bool active: false
        property bool accent: false
        property bool muted: false
        property real keyWeight: 1.0
        property int keyHeight: 46
        property int fontSize: 16
        property string repeatCommand: ""
        signal triggered()

        Layout.fillWidth: true
        Layout.preferredWidth: Math.round(keyWeight * 64)
        Layout.preferredHeight: keyHeight
        radius: 0
        color: capM.pressed
            ? ThemeState.hiAccent
            : (active || accent
                ? ThemeState.hiAccent
                : (capM.containsMouse
                    ? ThemeState.flyoutCardHover
                    : (muted ? ThemeState.flyoutListBg : ThemeState.flyoutCardBg)))
        border.width: 1
        border.color: (capM.pressed || active || accent) ? ThemeState.hiAccent : ThemeState.flyoutSubBorder

        readonly property color fgCol: (capM.pressed || active || accent)
            ? ThemeState.hiAccentText
            : (muted ? ThemeState.textMuted : ThemeState.text)

        Image {
            visible: cap.glyphName.length > 0
            anchors.centerIn: parent
            width: 16
            height: 16
            sourceSize: Qt.size(32, 32)
            fillMode: Image.PreserveAspectFit
            smooth: true
            source: cap.glyphName.length > 0 ? MetroIcons.glyph(cap.glyphName, cap.fgCol) : ""
        }

        Text {
            visible: cap.glyphName.length === 0
            anchors.centerIn: parent
            text: cap.label
            color: cap.fgCol
            font.family: ThemeState.fontFamily
            font.pixelSize: cap.fontSize
            font.weight: (cap.active || cap.accent) ? Font.Bold : Font.Medium
        }

        MouseArea {
            id: capM
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onPressed: {
                cap.triggered();
                if (cap.repeatCommand.length > 0) oskWin.startRepeat(cap.repeatCommand);
            }
            onReleased: oskWin.stopRepeat()
            onCanceled: oskWin.stopRepeat()
            onExited: if (pressed) oskWin.stopRepeat()
        }
    }

    Rectangle {
        id: oskPanel
        anchors.fill: parent
        radius: 0
        color: ThemeState.flyoutBg
        border.width: 1
        border.color: ThemeState.flyoutBorder
        opacity: oskWin.visible ? 1.0 : 0.0
        transform: Translate {
            y: oskWin.visible ? 0 : 28
            Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 8
            anchors.bottomMargin: 10
            spacing: 6

            // === UTILITY ROW: Esc, Tab, Ctrl, Alt, Arrows, Quick Edit, Hide ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                KeyCap { label: "ESC"; muted: true; keyHeight: 32; fontSize: 11; keyWeight: 0.9; onTriggered: oskWin.sendSpecial("ESC") }
                KeyCap { label: "TAB"; muted: true; keyHeight: 32; fontSize: 11; keyWeight: 0.9; onTriggered: oskWin.sendSpecial("TAB") }
                KeyCap { label: "CTRL"; muted: true; active: oskWin.ctrlOn; keyHeight: 32; fontSize: 11; keyWeight: 0.95; onTriggered: oskWin.ctrlOn = !oskWin.ctrlOn }
                KeyCap { label: "ALT"; muted: true; active: oskWin.altOn; keyHeight: 32; fontSize: 11; keyWeight: 0.85; onTriggered: oskWin.altOn = !oskWin.altOn }

                KeyCap { glyphName: "chevron-left"; muted: true; keyHeight: 32; keyWeight: 0.7; repeatCommand: "tap LEFT"; onTriggered: oskWin.sendSpecial("LEFT") }
                KeyCap { glyphName: "chevron-up"; muted: true; keyHeight: 32; keyWeight: 0.7; repeatCommand: "tap UP"; onTriggered: oskWin.sendSpecial("UP") }
                KeyCap { glyphName: "chevron-down"; muted: true; keyHeight: 32; keyWeight: 0.7; repeatCommand: "tap DOWN"; onTriggered: oskWin.sendSpecial("DOWN") }
                KeyCap { glyphName: "chevron-right"; muted: true; keyHeight: 32; keyWeight: 0.7; repeatCommand: "tap RIGHT"; onTriggered: oskWin.sendSpecial("RIGHT") }

                Item { Layout.fillWidth: true; Layout.minimumWidth: 8 }

                KeyCap { label: "ALL"; muted: true; keyHeight: 32; fontSize: 10; keyWeight: 0.8; onTriggered: oskWin.sendRaw("combo CTRL A") }
                KeyCap { label: "COPY"; muted: true; keyHeight: 32; fontSize: 10; keyWeight: 0.85; onTriggered: oskWin.sendRaw("combo CTRL C") }
                KeyCap { label: "PASTE"; muted: true; keyHeight: 32; fontSize: 10; keyWeight: 0.95; onTriggered: oskWin.sendRaw("combo CTRL V") }
                KeyCap { label: "DEL"; muted: true; keyHeight: 32; fontSize: 10; keyWeight: 0.8; repeatCommand: "tap DELETE"; onTriggered: oskWin.sendSpecial("DELETE") }

                Rectangle {
                    Layout.preferredWidth: 38
                    Layout.preferredHeight: 32
                    radius: 0
                    color: hideM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg
                    border.width: 1
                    border.color: hideM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutSubBorder

                    Image {
                        anchors.centerIn: parent
                        width: 14
                        height: 14
                        sourceSize: Qt.size(28, 28)
                        source: MetroIcons.glyph("close", hideM.containsMouse ? "#ffffff" : ThemeState.text)
                    }

                    MouseArea {
                        id: hideM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.closeOsk()
                    }
                }
            }

            // === ROW 1 (10 keys) ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: oskWin.row1Keys
                    KeyCap {
                        required property var modelData
                        label: (oskWin.mode === "abc" && (oskWin.shiftOn || oskWin.capsLock) && modelData.u) ? modelData.u : modelData.l
                        onTriggered: oskWin.sendKey(modelData.k, !!modelData.s)
                    }
                }
            }

            // === ROW 2 (9 keys, subtle half-key indent) ===
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 24
                Layout.rightMargin: 24
                spacing: 6

                Repeater {
                    model: oskWin.row2Keys
                    KeyCap {
                        required property var modelData
                        label: (oskWin.mode === "abc" && (oskWin.shiftOn || oskWin.capsLock) && modelData.u) ? modelData.u : modelData.l
                        onTriggered: oskWin.sendKey(modelData.k, !!modelData.s)
                    }
                }
            }

            // === ROW 3 (Shift/Sym2 + 7 keys + Backspace) ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                KeyCap {
                    label: oskWin.mode === "abc"
                        ? (oskWin.capsLock ? "CAPS" : "SHIFT")
                        : (oskWin.mode === "sym1" ? "#+=" : "123")
                    muted: oskWin.mode === "abc" && !oskWin.shiftOn && !oskWin.capsLock
                    active: oskWin.mode === "abc" && (oskWin.shiftOn || oskWin.capsLock)
                    fontSize: 12
                    keyWeight: 1.5
                    onTriggered: {
                        if (oskWin.mode === "abc") oskWin.tapShift();
                        else oskWin.mode = (oskWin.mode === "sym1") ? "sym2" : "sym1";
                    }
                }

                Repeater {
                    model: oskWin.row3Keys
                    KeyCap {
                        required property var modelData
                        label: (oskWin.mode === "abc" && (oskWin.shiftOn || oskWin.capsLock) && modelData.u) ? modelData.u : modelData.l
                        onTriggered: oskWin.sendKey(modelData.k, !!modelData.s)
                    }
                }

                KeyCap {
                    label: "BKSP"
                    muted: true
                    fontSize: 12
                    keyWeight: 1.5
                    repeatCommand: "tap BACKSPACE"
                    onTriggered: oskWin.sendSpecial("BACKSPACE")
                }
            }

            // === ROW 4 (123/ABC + , + SPACE + . + ENTER) ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                KeyCap {
                    label: oskWin.mode === "abc" ? "&123" : "ABC"
                    muted: true
                    fontSize: 12
                    keyWeight: 1.4
                    onTriggered: {
                        oskWin.mode = (oskWin.mode === "abc") ? "sym1" : "abc";
                        oskWin.shiftOn = false;
                        oskWin.capsLock = false;
                    }
                }

                KeyCap {
                    label: ","
                    muted: true
                    keyWeight: 0.9
                    onTriggered: oskWin.sendKey("COMMA", false)
                }

                KeyCap {
                    label: oskWin.kbdReady ? "SPACE" : "STARTING..."
                    fontSize: 11
                    keyWeight: 5.2
                    onTriggered: oskWin.sendSpecial("SPACE")
                }

                KeyCap {
                    label: "."
                    muted: true
                    keyWeight: 0.9
                    onTriggered: oskWin.sendKey("DOT", false)
                }

                KeyCap {
                    label: "ENTER"
                    accent: true
                    fontSize: 12
                    keyWeight: 1.8
                    onTriggered: oskWin.sendSpecial("ENTER")
                }
            }
        }
    }
}
