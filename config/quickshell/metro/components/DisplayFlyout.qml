import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../services"

PanelWindow {
    id: panel

    anchors {
        top: true
        bottom: true
        right: true
    }
    margins.top: 0
    margins.bottom: 0
    margins.right: 0
    exclusiveZone: 0
    implicitWidth: 396
    color: "transparent"
    visible: ThemeState.displayOpen

    WlrLayershell.namespace: "metro-display"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    readonly property string scriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/display-helper.py"
    property bool hasExternal: false
    property string activeMode: "laptop"
    property var internalMon: null
    property var externalMons: []
    property var audioSinks: []
    property bool hasHdmiAudio: false
    property bool busy: false
    property int focusedIdx: 0

    readonly property var displayModes: [
        {
            id: "mirror",
            title: "Duplicate (Mirror)",
            sub: "Same screen on laptop & projector",
            needsExt: true,
            icon: '<rect x="2" y="5" width="13" height="10"/><rect x="9" y="9" width="13" height="10" fill="none"/>'
        },
        {
            id: "extend-right",
            title: "Extend Right",
            sub: "Projector on the right (Presenter View)",
            needsExt: true,
            icon: '<rect x="1.5" y="6" width="9" height="10"/><rect x="13.5" y="6" width="9" height="10"/><line x1="6" y1="19" x2="18" y2="19"/>'
        },
        {
            id: "extend-left",
            title: "Extend Left",
            sub: "Projector on the left",
            needsExt: true,
            icon: '<rect x="13.5" y="6" width="9" height="10"/><rect x="1.5" y="6" width="9" height="10"/><polyline points="8 19 4 19"/>'
        },
        {
            id: "external",
            title: "Second Screen Only",
            sub: "Display on HDMI / Projector only",
            needsExt: true,
            icon: '<rect x="3" y="4" width="18" height="12"/><line x1="8" y1="20" x2="16" y2="20"/><line x1="12" y1="16" x2="12" y2="20"/>'
        },
        {
            id: "laptop",
            title: "Laptop Screen Only",
            sub: "Use internal ThinkPad display only",
            needsExt: false,
            icon: '<rect x="4" y="5" width="16" height="11"/><line x1="2" y1="19" x2="22" y2="19"/>'
        }
    ]

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function refreshStatus() {
        if (!statusProc.running) statusProc.running = true;
    }

    function applyMode(modeId) {
        if (busy) return;
        if (modeId !== "laptop" && !hasExternal) {
            ThemeState.showToast("Plug in an HDMI / USB-C display first");
            return;
        }
        busy = true;
        applyProc.outJson = "";
        applyProc.streamDone = false;
        applyProc.exitDone = false;
        const extName = (externalMons.length > 0 && externalMons[0].name) ? externalMons[0].name : "";
        const cmd = ["python3", panel.scriptPath, "apply", modeId];
        if (extName.length > 0) cmd.push(extName);
        applyProc.command = cmd;
        applyProc.running = true;
    }

    function switchAudioSink(sinkObj) {
        if (!sinkObj || !sinkObj.name) return;
        Quickshell.execDetached(["python3", panel.scriptPath, "set-audio", sinkObj.name]);
        ThemeState.showToast("Audio: " + (sinkObj.shortLabel || sinkObj.desc));
        audioRefreshDelay.restart();
    }

    Component.onCompleted: {
        if (visible) refreshStatus();
    }

    onVisibleChanged: {
        if (visible) {
            refreshStatus();
            rootRect.forceActiveFocus();
        }
    }

    Timer {
        id: audioRefreshDelay
        interval: 260
        repeat: false
        onTriggered: panel.refreshStatus()
    }

    Process {
        id: statusProc
        command: ["python3", panel.scriptPath, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    panel.hasExternal = !!parsed.hasExternal;
                    panel.activeMode = parsed.mode || "laptop";
                    panel.internalMon = parsed.internal || null;
                    panel.externalMons = Array.isArray(parsed.externals) ? parsed.externals : [];
                    panel.audioSinks = Array.isArray(parsed.sinks) ? parsed.sinks : [];
                    panel.hasHdmiAudio = !!parsed.hasHdmiAudio;
                    for (let i = 0; i < panel.displayModes.length; i++) {
                        if (panel.displayModes[i].id === panel.activeMode) {
                            panel.focusedIdx = i;
                            break;
                        }
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: applyProc
        property string outJson: ""
        property bool streamDone: false
        property bool exitDone: false

        function finalizeIfReady() {
            if (!streamDone || !exitDone) return;
            streamDone = false;
            exitDone = false;
            panel.busy = false;
            try {
                const parsed = JSON.parse(applyProc.outJson || "{}");
                if (parsed && parsed.mode) panel.activeMode = parsed.mode;
                if (parsed && parsed.message) ThemeState.showToast(String(parsed.message));
            } catch (e) {}
            applyProc.outJson = "";
            panel.refreshStatus();
        }

        stdout: StdioCollector {
            onStreamFinished: {
                applyProc.outJson = (text || "").trim();
                applyProc.streamDone = true;
                applyProc.finalizeIfReady();
            }
        }
        onExited: {
            applyProc.exitDone = true;
            applyProc.finalizeIfReady();
        }
    }

    Rectangle {
        id: rootRect
        anchors.fill: parent
        color: ThemeState.flyoutBg
        radius: 0
        focus: true
        opacity: panel.visible ? 1.0 : 0.0
        transform: Translate {
            x: panel.visible ? 0 : 24
            Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        Component.onCompleted: if (panel.visible) forceActiveFocus()

        Keys.onEscapePressed: ThemeState.closeDisplay()
        Keys.onUpPressed: panel.focusedIdx = (panel.focusedIdx + panel.displayModes.length - 1) % panel.displayModes.length
        Keys.onDownPressed: panel.focusedIdx = (panel.focusedIdx + 1) % panel.displayModes.length
        Keys.onReturnPressed: panel.applyMode(panel.displayModes[panel.focusedIdx].id)
        Keys.onEnterPressed: panel.applyMode(panel.displayModes[panel.focusedIdx].id)

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: ThemeState.flyoutBorder
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            anchors.topMargin: 28
            anchors.bottomMargin: 24
            spacing: 14

            // === HEADER ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Text {
                    text: "project"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 30
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                Rectangle {
                    width: 34
                    height: 32
                    radius: 0
                    color: refDispM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (refDispM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/></svg>'
                        )
                    }

                    MouseArea {
                        id: refDispM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.refreshStatus()
                    }
                }
            }

            // Connected monitor summary bar
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 42
                radius: 0
                color: ThemeState.flyoutListBg
                border.width: 1
                border.color: panel.hasExternal ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 10

                    Rectangle {
                        width: 8
                        height: 8
                        radius: 0
                        color: panel.hasExternal ? ThemeState.accentColor : ThemeState.textMuted
                    }

                    Text {
                        Layout.fillWidth: true
                        text: panel.hasExternal
                            ? (panel.externalMons[0].name + (panel.externalMons[0].res ? ("  " + panel.externalMons[0].res) : "  Connected"))
                            : "No HDMI / External Display"
                        color: panel.hasExternal ? ThemeState.text : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: panel.hasExternal ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                    }
                }
            }

            // === PRESENTATION MODE 1-CLICK SHIELD (DND + KEEP AWAKE) ===
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 56
                radius: 0
                color: ThemeState.presentationModeActive
                    ? ThemeState.accentColor
                    : (presM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                border.width: ThemeState.presentationModeActive ? 0 : 1
                border.color: presM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 12

                    Image {
                        width: 18
                        height: 18
                        sourceSize: Qt.size(18, 18)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (ThemeState.presentationModeActive ? '#ffffff' : ThemeState.accentColor.toString()) +
                            '" stroke-width="2"><rect x="2" y="3" width="20" height="14"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>'
                        )
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            text: "Presentation Mode"
                            color: ThemeState.presentationModeActive ? "#ffffff" : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                        }

                        Text {
                            text: ThemeState.presentationModeActive
                                ? "Quiet Hours ON  Keep Awake ON"
                                : "Block pop-ups & prevent screen sleep"
                            color: ThemeState.presentationModeActive ? Qt.rgba(1, 1, 1, 0.88) : ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }
                    }

                    MetroSwitch {
                        checked: ThemeState.presentationModeActive
                        onAccent: true
                        onToggled: ThemeState.togglePresentationMode()
                    }
                }

                MouseArea {
                    id: presM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ThemeState.togglePresentationMode()
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === DISPLAY PROJECTION MODES ===
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 8

                Repeater {
                    model: panel.displayModes

                    Rectangle {
                        id: modeCard
                        required property var modelData
                        required property int index
                        readonly property bool isActive: panel.activeMode === modelData.id
                        readonly property bool isDisabled: modelData.needsExt && !panel.hasExternal
                        readonly property bool isKeyFocus: panel.focusedIdx === index && !isDisabled

                        Layout.fillWidth: true
                        implicitHeight: 60
                        radius: 0
                        opacity: isDisabled ? 0.42 : 1.0
                        color: isActive
                            ? ThemeState.accentColor
                            : (modeM.containsMouse && !isDisabled ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                        border.width: isActive ? 0 : 1
                        border.color: (isKeyFocus || (modeM.containsMouse && !isDisabled))
                            ? ThemeState.accentColor
                            : ThemeState.flyoutSubBorder

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            spacing: 14

                            Image {
                                width: 22
                                height: 22
                                sourceSize: Qt.size(22, 22)
                                source: panel.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (modeCard.isActive ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="1.8">' + modeCard.modelData.icon + '</svg>'
                                )
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: modeCard.modelData.title
                                    color: modeCard.isActive ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 14
                                    font.weight: modeCard.isActive ? Font.DemiBold : Font.Medium
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: modeCard.modelData.sub
                                    color: modeCard.isActive ? Qt.rgba(1, 1, 1, 0.86) : ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        MouseArea {
                            id: modeM
                            anchors.fill: parent
                            enabled: !modeCard.isDisabled && !panel.busy
                            hoverEnabled: true
                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: {
                                panel.focusedIdx = modeCard.index;
                                panel.applyMode(modeCard.modelData.id);
                            }
                        }
                    }
                }
            }

            // === QUICK AUDIO OUTPUT SWITCHER (VISIBLE WHEN HDMI AUDIO OR MULTIPLE SINKS EXIST) ===
            ColumnLayout {
                visible: panel.audioSinks.length > 1
                Layout.fillWidth: true
                Layout.topMargin: 4
                spacing: 8

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: ThemeState.flyoutSubBorder
                }

                Text {
                    text: "AUDIO OUTPUT"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.letterSpacing: 0.9
                    font.weight: Font.DemiBold
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: panel.audioSinks

                        Rectangle {
                            id: sinkChip
                            required property var modelData
                            width: Math.min(panel.implicitWidth - 48, sinkTxt.implicitWidth + 20)
                            height: 30
                            radius: 0
                            color: sinkChip.modelData.active
                                ? ThemeState.accentColor
                                : (sinkM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)
                            border.width: sinkChip.modelData.active ? 0 : 1
                            border.color: ThemeState.flyoutSubBorder

                            Text {
                                id: sinkTxt
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, sinkChip.width - 12)
                                text: sinkChip.modelData.shortLabel || sinkChip.modelData.desc
                                color: sinkChip.modelData.active ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 11
                                font.weight: sinkChip.modelData.active ? Font.DemiBold : Font.Normal
                                elide: Text.ElideRight
                            }

                            MouseArea {
                                id: sinkM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.switchAudioSink(sinkChip.modelData)
                            }
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }
        }
    }
}
