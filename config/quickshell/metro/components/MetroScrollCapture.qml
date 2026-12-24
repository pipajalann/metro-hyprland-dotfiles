import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../services"

PanelWindow {
    id: win

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "transparent"
    visible: ThemeState.scrollCaptureOpen

    WlrLayershell.namespace: "metro-scroll-capture"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // Only hudBar receives pointer events; the entire capture frame is 100% click-through & scroll-through!
    mask: Region {
        item: hudBar
    }

    readonly property string stitchScript: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/scroll-stitch.py"
    readonly property int capX: ThemeState.scrollX
    readonly property int capY: ThemeState.scrollY
    readonly property int capW: ThemeState.scrollW
    readonly property int capH: ThemeState.scrollH

    property int frameCount: 1
    property int stitchedW: capW
    property int stitchedH: capH
    property string captureStatus: "starting" // "starting" | "ready" | "ok" | "too_fast" | "limit"
    property bool finishing: false
    property bool pulseFlash: false

    Timer {
        id: pulseTimer
        interval: 220
        repeat: false
        onTriggered: win.pulseFlash = false
    }

    Timer {
        id: warnClearTimer
        interval: 1600
        repeat: false
        onTriggered: {
            if (win.captureStatus === "too_fast") {
                win.captureStatus = "ok";
            }
        }
    }

    function sendCommand(cmd) {
        if (finishing) return;
        finishing = true;
        if (stitchProc.running) {
            stitchProc.write(cmd + "\n");
        } else {
            ThemeState.closeScrollCapture();
        }
    }

    function cancelCapture() {
        if (stitchProc.running) {
            finishing = true;
            stitchProc.write("cancel\n");
            cancelFallbackTimer.restart();
        } else {
            ThemeState.closeScrollCapture();
        }
    }

    Timer {
        id: cancelFallbackTimer
        interval: 600
        repeat: false
        onTriggered: {
            if (stitchProc.running) stitchProc.running = false;
            ThemeState.closeScrollCapture();
        }
    }

    Component.onDestruction: {
        if (stitchProc.running) {
            try { stitchProc.write("cancel\n"); } catch (e) {}
            stitchProc.running = false;
        }
    }

    Process {
        id: stitchProc
        stdinEnabled: true
        running: ThemeState.scrollCaptureOpen && win.capW >= 20 && win.capH >= 20
        command: [
            "python3",
            win.stitchScript,
            "--x", String(win.capX),
            "--y", String(win.capY),
            "--w", String(win.capW),
            "--h", String(win.capH),
            "--max-height", "25000"
        ]

        stdout: SplitParser {
            onRead: function(line) {
                const raw = (line || "").trim();
                if (!raw) return;
                let msg = null;
                try {
                    msg = JSON.parse(raw);
                } catch (e) {
                    return;
                }
                if (msg.done) {
                    cancelFallbackTimer.stop();
                    win.finishing = false;
                    ThemeState.closeScrollCapture();
                    if (!msg.ok) {
                        if (msg.error) ThemeState.showToast("Scroll capture failed");
                        return;
                    }
                    const dims = (msg.width && msg.height) ? (" (" + msg.width + "×" + msg.height + ")") : "";
                    if (msg.action === "save") {
                        ThemeState.showToast("Saved scroll screenshot" + dims);
                    } else if (msg.action === "edit" && msg.path) {
                        ThemeState.openScreenshotEditor(msg.path);
                    } else {
                        ThemeState.showToast("Copied scroll screenshot" + dims);
                    }
                    return;
                }

                if (typeof msg.frames === "number") win.frameCount = msg.frames;
                if (typeof msg.width === "number" && msg.width > 0) win.stitchedW = msg.width;
                if (typeof msg.height === "number" && msg.height > 0) win.stitchedH = msg.height;
                if (msg.status) {
                    win.captureStatus = msg.status;
                    if (msg.status === "ok") {
                        win.pulseFlash = true;
                        pulseTimer.restart();
                    } else if (msg.status === "too_fast") {
                        warnClearTimer.restart();
                    }
                }
            }
        }

        onExited: function() {
            cancelFallbackTimer.stop();
            if (ThemeState.scrollCaptureOpen) {
                ThemeState.closeScrollCapture();
            }
        }
    }

    // Outer 2px border strictly OUTSIDE [capX, capY, capW, capH] so grim never captures the border
    Rectangle {
        x: Math.max(0, win.capX - 2)
        y: Math.max(0, win.capY - 2)
        width: Math.min(win.width - x, win.capW + 4)
        height: Math.min(win.height - y, win.capH + 4)
        radius: 0
        color: "transparent"
        border.width: 2
        border.color: win.captureStatus === "too_fast"
            ? "#f0a30a"
            : (win.captureStatus === "limit"
                ? "#e51400"
                : (win.pulseFlash ? "#ffffff" : ThemeState.accentColor))
    }

    // Compact Floating Metro HUD Bar (positioned outside capture area whenever space permits)
    Rectangle {
        id: hudBar
        width: hudRow.implicitWidth + 20
        height: 44
        radius: 0
        color: ThemeState.flyoutBg
        border.width: 1
        border.color: win.captureStatus === "too_fast"
            ? "#f0a30a"
            : (win.captureStatus === "limit" ? "#e51400" : ThemeState.accentColor)

        x: {
            const centered = Math.round(win.capX + (win.capW - width) / 2);
            return Math.max(10, Math.min(win.width - width - 10, centered));
        }
        y: {
            const above = win.capY - height - 10;
            if (above >= 10) return above;
            const below = win.capY + win.capH + 10;
            if (below + height <= win.height - 10) return below;
            return 12;
        }

        Row {
            id: hudRow
            anchors.centerIn: parent
            spacing: 10

            // Live status indicator square
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 9
                height: 9
                radius: 0
                color: win.captureStatus === "too_fast"
                    ? "#f0a30a"
                    : (win.captureStatus === "limit"
                        ? "#e51400"
                        : (win.pulseFlash ? "#ffffff" : ThemeState.accentColor))
            }

            // Live stitched dimensions & status
            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 1

                Text {
                    text: win.finishing
                        ? "Stitching..."
                        : (win.captureStatus === "too_fast"
                            ? "Scroll slower"
                            : (win.captureStatus === "limit"
                                ? "Max height reached"
                                : (win.stitchedW + " × " + win.stitchedH + " px")))
                    color: win.captureStatus === "too_fast"
                        ? "#f0a30a"
                        : (win.captureStatus === "limit" ? "#e51400" : ThemeState.text)
                    font.family: ThemeState.fontMono
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }

                Text {
                    text: win.frameCount + (win.frameCount === 1 ? " frame" : " frames")
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 10
                }
            }

            // Divider
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: 22
                color: ThemeState.flyoutSubBorder
            }

            // Copy (Default — zero clutter in Pictures/Screenshots)
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: scCopyLbl.implicitWidth + 20
                height: 30
                radius: 0
                opacity: win.finishing ? 0.5 : 1.0
                color: scCopyM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                Text {
                    id: scCopyLbl
                    anchors.centerIn: parent
                    text: "Copy"
                    color: "#ffffff"
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                }

                MouseArea {
                    id: scCopyM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.sendCommand("finish copy")
                }
            }

            // Save to Pictures/Screenshots
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: scSaveLbl.implicitWidth + 18
                height: 30
                radius: 0
                opacity: win.finishing ? 0.5 : 1.0
                color: scSaveM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                Text {
                    id: scSaveLbl
                    anchors.centerIn: parent
                    text: "Save"
                    color: scSaveM.containsMouse ? "#ffffff" : ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: scSaveM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.sendCommand("finish save")
                }
            }

            // Edit in MetroScreenshotEditor (uses /tmp, zero clutter unless explicitly Saved)
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: scEditLbl.implicitWidth + 18
                height: 30
                radius: 0
                opacity: win.finishing ? 0.5 : 1.0
                color: scEditM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                Text {
                    id: scEditLbl
                    anchors.centerIn: parent
                    text: "Edit"
                    color: scEditM.containsMouse ? "#ffffff" : ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: scEditM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.sendCommand("finish edit")
                }
            }

            // Cancel
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 30
                height: 30
                radius: 0
                color: scCancelM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                Text {
                    anchors.centerIn: parent
                    text: "✕"
                    color: scCancelM.containsMouse ? "#ffffff" : ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 12
                }

                MouseArea {
                    id: scCancelM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.cancelCapture()
                }
            }
        }
    }
}
