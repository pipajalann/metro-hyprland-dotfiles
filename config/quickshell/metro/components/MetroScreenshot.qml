import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../services"

PanelWindow {
    id: bar

    anchors {
        top: true
    }
    margins.top: 8
    exclusiveZone: -1
    implicitWidth: Math.ceil(rowContent.implicitWidth) + 20
    implicitHeight: 46
    color: "transparent"
    visible: ThemeState.screenshotOpen

    WlrLayershell.namespace: "metro-screenshot"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property int delaySec: 0

    readonly property string scriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/screenshot.sh"
    readonly property string ocrScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/ocr-screen.sh"
    readonly property string colorScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/color-picker.sh"
    readonly property string recScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/screenrecord.sh"

    function capture(mode) {
        const d = bar.delaySec;
        ThemeState.closeScreenshot();
        if (mode === "ocr") {
            Quickshell.execDetached([bar.ocrScriptPath, "area"]);
            return;
        }
        if (mode === "color") {
            Quickshell.execDetached([bar.colorScriptPath]);
            return;
        }
        if (d > 0) {
            ThemeState.showToast("Screenshot in " + d + "s...");
        }
        Quickshell.execDetached([bar.scriptPath, mode, String(d)]);
    }

    function toggleRecord(mode) {
        ThemeState.closeScreenshot();
        if (ThemeState.isRecording) {
            Quickshell.execDetached([bar.recScriptPath, "stop"]);
        } else {
            Quickshell.execDetached([bar.recScriptPath, "start", mode]);
        }
    }

    Rectangle {
        anchors.fill: parent
        color: ThemeState.flyoutBg
        border.width: 1
        border.color: ThemeState.flyoutBorder
        radius: 0
        focus: true
        opacity: bar.visible ? 1.0 : 0.0
        transform: Translate {
            y: bar.visible ? 0 : -10
            Behavior on y { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

        Component.onCompleted: if (ThemeState.screenshotOpen) forceActiveFocus()

        Connections {
            target: ThemeState
            function onScreenshotOpenChanged() {
                if (ThemeState.screenshotOpen) {
                    focusTimer.restart();
                }
            }
        }

        Timer {
            id: focusTimer
            interval: 30
            repeat: false
            onTriggered: parent.forceActiveFocus()
        }

        Keys.onEscapePressed: ThemeState.closeScreenshot()

        RowLayout {
            id: rowContent
            anchors.centerIn: parent
            spacing: 6

            // === PILIHAN MODE TANGKAP LAYAR ===
            Repeater {
                model: [
                    {
                        mode: "area",
                        label: "Area",
                        paths: '<rect x="3" y="3" width="18" height="18" stroke-dasharray="4 3"/><line x1="9" y1="3" x2="9" y2="21" stroke-opacity="0.35"/>'
                    },
                    {
                        mode: "window",
                        label: "Window",
                        paths: '<rect x="3" y="4" width="18" height="16"/><line x1="3" y1="9" x2="21" y2="9"/>'
                    },
                    {
                        mode: "screen",
                        label: "Full Screen",
                        paths: '<rect x="2" y="3" width="20" height="14"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/>'
                    },
                    {
                        mode: "ocr",
                        label: "OCR",
                        paths: '<polyline points="4 8 4 4 8 4"/><polyline points="16 4 20 4 20 8"/><polyline points="20 16 20 20 16 20"/><polyline points="8 20 4 20 4 16"/><line x1="8" y1="10" x2="16" y2="10"/><line x1="8" y1="14" x2="13" y2="14"/>'
                    },
                    {
                        mode: "color",
                        label: "Color",
                        paths: '<path d="M12 2.7l5.7 5.7a8 8 0 1 1-11.4 0L12 2.7z"/>'
                    }
                ]

                Rectangle {
                    id: capBtn
                    required property var modelData
                    Layout.preferredWidth: capRow.implicitWidth + 20
                    Layout.preferredHeight: 38
                    radius: 0
                    color: capMa.containsMouse ? ThemeState.accentColor : ThemeState.surface2
                    border.width: 1
                    border.color: capMa.containsMouse ? ThemeState.accentColor : ThemeState.border

                    Row {
                        id: capRow
                        anchors.centerIn: parent
                        spacing: 8

                        Image {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 16
                            height: 16
                            sourceSize: Qt.size(32, 32)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            source: "data:image/svg+xml;utf8," + encodeURIComponent(
                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                (capMa.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                '" stroke-width="1.9" stroke-linecap="square" stroke-linejoin="miter">' +
                                capBtn.modelData.paths + '</svg>'
                            )
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: capBtn.modelData.label
                            color: capMa.containsMouse ? "#ffffff" : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }
                    }

                    MouseArea {
                        id: capMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: bar.capture(capBtn.modelData.mode)
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 1
                Layout.preferredHeight: 26
                color: ThemeState.border
            }

            // === TOGGLE DELAY 3 DETIK ===
            Rectangle {
                Layout.preferredWidth: delayRow.implicitWidth + 18
                Layout.preferredHeight: 38
                radius: 0
                color: bar.delaySec > 0 ? ThemeState.accentColor : (delayMa.containsMouse ? ThemeState.surface2 : "transparent")
                border.width: 1
                border.color: bar.delaySec > 0 ? ThemeState.accentColor : ThemeState.border

                Row {
                    id: delayRow
                    anchors.centerIn: parent
                    spacing: 6

                    Image {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 15
                        height: 15
                        sourceSize: Qt.size(30, 30)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: "data:image/svg+xml;utf8," + encodeURIComponent(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (bar.delaySec > 0 ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="1.9" stroke-linecap="square" stroke-linejoin="miter">' +
                            '<circle cx="12" cy="13" r="8"/><polyline points="12 9 12 13 15 15"/><line x1="9" y1="2" x2="15" y2="2"/>' +
                            '</svg>'
                        )
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: bar.delaySec > 0 ? (bar.delaySec + "s") : "Delay"
                        color: bar.delaySec > 0 ? "#ffffff" : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
                    }
                }

                MouseArea {
                    id: delayMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: bar.delaySec = (bar.delaySec === 0) ? 3 : 0
                }
            }

            // === REKAM LAYAR / STOP REKAM ===
            Rectangle {
                Layout.preferredWidth: recRow.implicitWidth + 20
                Layout.preferredHeight: 38
                radius: 0
                color: ThemeState.isRecording ? "#e51400" : (recMa.containsMouse ? "#e51400" : "transparent")
                border.width: 1
                border.color: (ThemeState.isRecording || recMa.containsMouse) ? "#e51400" : ThemeState.border

                Row {
                    id: recRow
                    anchors.centerIn: parent
                    spacing: 7

                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 8
                        height: 8
                        radius: 0
                        color: (ThemeState.isRecording || recMa.containsMouse) ? "#ffffff" : "#e51400"
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: ThemeState.isRecording ? "Stop Rec" : "Record"
                        color: (ThemeState.isRecording || recMa.containsMouse) ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
                        font.weight: ThemeState.isRecording ? Font.DemiBold : Font.Normal
                    }
                }

                MouseArea {
                    id: recMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: bar.toggleRecord("screen")
                }
            }

            // === TUTUP ===
            Rectangle {
                Layout.preferredWidth: 38
                Layout.preferredHeight: 38
                radius: 0
                color: closeMa.containsMouse ? "#e51400" : "transparent"
                border.width: 1
                border.color: closeMa.containsMouse ? "#e51400" : ThemeState.border

                Text {
                    anchors.centerIn: parent
                    text: "✕"
                    color: closeMa.containsMouse ? "#ffffff" : ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                }

                MouseArea {
                    id: closeMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ThemeState.closeScreenshot()
                }
            }
        }
    }
}
