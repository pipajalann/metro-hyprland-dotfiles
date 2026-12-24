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
    visible: ThemeState.cacheCleanerOpen

    WlrLayershell.namespace: "metro-cache-cleaner"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: (win.cleaning || win.autoBusy) ? WlrKeyboardFocus.None : WlrKeyboardFocus.Exclusive

    property bool loading: true
    property bool cleaning: false
    property bool autoBusy: false
    property bool autoEnabled: false
    property real pacmanReclaim: 0
    property real journalReclaim: 0
    property real aurReclaim: 0
    property real thumbReclaim: 0
    property real totalReclaim: 0
    property string resultMsg: ""
    property bool resultIsErr: false

    readonly property string scriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/cache-cleaner.py"

    function formatBytes(b) {
        const n = Number(b) || 0;
        if (n <= 0) return "0 MB";
        if (n < 1024 * 1024) return Math.max(1, Math.round(n / 1024)) + " KB";
        if (n < 1024 * 1024 * 1024) return (n / (1024 * 1024)).toFixed(1) + " MB";
        return (n / (1024 * 1024 * 1024)).toFixed(2) + " GB";
    }

    function refreshStatus() {
        loading = true;
        statusProc.running = false;
        statusProc.running = true;
    }

    function runClean() {
        if (cleaning || autoBusy) return;
        if (totalReclaim <= 0) {
            resultIsErr = false;
            resultMsg = "Already clean — nothing to remove";
            return;
        }
        cleaning = true;
        resultMsg = "";
        cleanProc.running = false;
        cleanProc.running = true;
    }

    function toggleAuto() {
        if (autoBusy || cleaning) return;
        autoBusy = true;
        autoProc.command = ["python3", scriptPath, "auto", autoEnabled ? "off" : "on"];
        autoProc.running = false;
        autoProc.running = true;
    }

    Component.onCompleted: {
        if (visible) {
            refreshStatus();
            keyScope.forceActiveFocus();
        }
    }

    onVisibleChanged: {
        if (visible) {
            resultMsg = "";
            resultIsErr = false;
            refreshStatus();
            keyScope.forceActiveFocus();
        }
    }

    Process {
        id: statusProc
        command: ["python3", win.scriptPath, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                win.loading = false;
                try {
                    const d = JSON.parse((text || "").trim() || "{}");
                    win.pacmanReclaim = Number(d.pacmanReclaim) || 0;
                    win.journalReclaim = Number(d.journalReclaim) || 0;
                    win.aurReclaim = Number(d.aurReclaim) || 0;
                    win.thumbReclaim = Number(d.thumbReclaim) || 0;
                    win.totalReclaim = Number(d.totalReclaim) || 0;
                    win.autoEnabled = !!d.autoEnabled;
                } catch (e) {}
            }
        }
        onExited: win.loading = false
    }

    Process {
        id: cleanProc
        command: ["python3", win.scriptPath, "clean"]
        stdout: StdioCollector {
            onStreamFinished: {
                win.cleaning = false;
                try {
                    const d = JSON.parse((text || "").trim() || "{}");
                    const freed = Number(d.freedTotal) || 0;
                    if (d.sysCancelled) {
                        win.resultIsErr = true;
                        win.resultMsg = freed > 0
                            ? ("User cache freed " + win.formatBytes(freed) + " (system clean cancelled)")
                            : "System clean cancelled";
                    } else {
                        win.resultIsErr = false;
                        win.resultMsg = freed > 0
                            ? ("Freed " + win.formatBytes(freed) + " safely")
                            : "Already clean";
                        ThemeState.showToast(freed > 0 ? ("Cache cleaned: " + win.formatBytes(freed)) : "Cache already clean");
                    }
                } catch (e) {
                    win.resultIsErr = true;
                    win.resultMsg = "Clean failed";
                }
                win.refreshStatus();
                keyScope.forceActiveFocus();
            }
        }
        onExited: {
            if (win.cleaning) {
                win.cleaning = false;
                win.refreshStatus();
                keyScope.forceActiveFocus();
            }
        }
    }

    Process {
        id: autoProc
        stdout: StdioCollector {
            onStreamFinished: {
                win.autoBusy = false;
                try {
                    const d = JSON.parse((text || "").trim() || "{}");
                    if (d.ok) {
                        win.autoEnabled = !!d.autoEnabled;
                        ThemeState.showToast(win.autoEnabled ? "Weekly auto-clean ON" : "Weekly auto-clean OFF");
                    } else {
                        win.resultIsErr = true;
                        win.resultMsg = d.message || "Auto-clean update cancelled";
                    }
                } catch (e) {}
                keyScope.forceActiveFocus();
            }
        }
        onExited: {
            if (win.autoBusy) {
                win.autoBusy = false;
                keyScope.forceActiveFocus();
            }
        }
    }

    Rectangle {
        id: keyScope
        anchors.fill: parent
        color: ThemeState.darkTheme ? Qt.rgba(0, 0, 0, 0.72) : Qt.rgba(0, 0, 0, 0.36)
        focus: true

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                if (!win.cleaning && !win.autoBusy) ThemeState.closeCacheCleaner();
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                win.runClean();
            } else if (event.key === Qt.Key_Space) {
                event.accepted = true;
                win.toggleAuto();
            } else if (event.key === Qt.Key_R) {
                event.accepted = true;
                win.refreshStatus();
            }
        }

        MouseArea {
            anchors.fill: parent
            z: -1
            onClicked: {
                if (!win.cleaning && !win.autoBusy) ThemeState.closeCacheCleaner();
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: 480
            height: bodyCol.implicitHeight + 48
            radius: 0
            color: ThemeState.flyoutBg
            border.width: 1
            border.color: ThemeState.flyoutBorder

            ColumnLayout {
                id: bodyCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 24
                spacing: 16

                // Header
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    Text {
                        Layout.fillWidth: true
                        text: "cache cleaner"
                        color: ThemeState.text
                        font.family: ThemeState.fontLight
                        font.pixelSize: 28
                        font.weight: Font.Light
                    }

                    Text {
                        text: "SUPER + C"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontMono
                        font.pixelSize: 10
                    }

                    Rectangle {
                        Layout.preferredWidth: 32
                        Layout.preferredHeight: 32
                        radius: 0
                        color: closeM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: closeM.containsMouse ? "#ffffff" : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                        }

                        MouseArea {
                            id: closeM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (!win.cleaning && !win.autoBusy) ThemeState.closeCacheCleaner()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: ThemeState.flyoutSubBorder
                }

                // Whitelisted targets summary
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Repeater {
                        model: [
                            { label: "Pacman old packages (keeps latest 2)", val: win.pacmanReclaim },
                            { label: "Systemd journal logs (keeps 150 MB)", val: win.journalReclaim },
                            { label: "AUR built package archives", val: win.aurReclaim },
                            { label: "Image thumbnails cache", val: win.thumbReclaim }
                        ]

                        RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 12

                            Text {
                                Layout.fillWidth: true
                                text: modelData.label
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                elide: Text.ElideRight
                            }

                            Text {
                                text: win.loading ? "..." : win.formatBytes(modelData.val)
                                color: modelData.val > 0 ? ThemeState.accentColor : ThemeState.textMuted
                                font.family: ThemeState.fontMono
                                font.pixelSize: 12
                                font.weight: modelData.val > 0 ? Font.DemiBold : Font.Normal
                            }
                        }
                    }
                }

                Text {
                    Layout.fillWidth: true
                    text: "Strict whitelist: personal files, configs, and browser logins are never touched."
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: ThemeState.flyoutSubBorder
                }

                // Weekly auto-clean toggle
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: "Weekly auto-clean"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }

                        Text {
                            text: "Safe paccache + thumbnail timer (0 MB idle)"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }
                    }

                    MetroSwitch {
                        checked: win.autoEnabled
                        busy: win.autoBusy
                        onToggled: win.toggleAuto()
                    }
                }

                Text {
                    visible: win.resultMsg.length > 0
                    Layout.fillWidth: true
                    text: win.resultMsg
                    color: win.resultIsErr ? "#f0a30a" : ThemeState.accentColor
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                // Action buttons
                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 10

                    Text {
                        Layout.fillWidth: true
                        text: win.loading
                            ? "Scanning..."
                            : ("Reclaimable: " + win.formatBytes(win.totalReclaim))
                        color: ThemeState.text
                        font.family: ThemeState.fontMono
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        Layout.preferredWidth: 116
                        Layout.preferredHeight: 36
                        radius: 0
                        color: (win.cleaning || win.loading || win.totalReclaim <= 0)
                            ? ThemeState.flyoutCardBg
                            : ThemeState.accentColor

                        Text {
                            anchors.centerIn: parent
                            text: win.cleaning ? "CLEANING..." : "CLEAN NOW"
                            color: (win.cleaning || win.loading || win.totalReclaim <= 0) ? ThemeState.textMuted : "#ffffff"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            font.letterSpacing: 0.6
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            enabled: !win.cleaning && !win.loading && win.totalReclaim > 0
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.runClean()
                        }
                    }
                }
            }
        }
    }
}
