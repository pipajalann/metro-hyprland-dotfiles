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
    visible: ThemeState.audioOpen

    WlrLayershell.namespace: "metro-audio"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property var sinks: []
    property var sources: []
    property var apps: []
    property bool micMuted: false
    property int micPercent: 100
    property real _micWheelAccum: 0
    property bool draggingAppSlider: false
    property int kbIndex: 0

    function totalKbRows() {
        return 2 + apps.length + sinks.length + sources.length;
    }

    function clampKbIndex() {
        const tot = totalKbRows();
        if (kbIndex >= tot) kbIndex = Math.max(0, tot - 1);
    }

    function ensureAudioRowVisible() {
        const maxY = Math.max(0, audioFlick.contentHeight - audioFlick.height);
        if (maxY <= 0) return;
        const tot = Math.max(1, totalKbRows());
        const ratio = tot > 1 ? (kbIndex / (tot - 1)) : 0;
        audioFlick.contentY = Math.round(maxY * ratio);
    }

    function handleAudioAdjust(delta) {
        if (kbIndex === 0) {
            SystemState.setVolumePercent(SystemState.volumePercent + delta);
        } else if (kbIndex === 1) {
            setMicVol(micPercent + delta);
        } else if (kbIndex >= 2 && kbIndex < 2 + apps.length) {
            const a = apps[kbIndex - 2];
            if (a) setAppVol(a.id, a.percent + delta);
        }
    }

    function handleAudioActivate() {
        if (kbIndex === 0) {
            SystemState.toggleMute();
        } else if (kbIndex === 1) {
            Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "toggle-mic"]);
            delayedRefresh.restart();
        } else if (kbIndex < 2 + apps.length) {
            const a = apps[kbIndex - 2];
            if (a) toggleAppMute(a.id);
        } else if (kbIndex < 2 + apps.length + sinks.length) {
            const s = sinks[kbIndex - 2 - apps.length];
            if (s) selectSink(s);
        } else {
            const src = sources[kbIndex - 2 - apps.length - sinks.length];
            if (src) selectSource(src);
        }
    }

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function refreshAudio() {
        if (!audioListProc.running) {
            audioListProc.running = true;
        }
    }

    function setMicVol(pct) {
        const clamped = SystemState.snapEven(pct, 0, 100);
        micPercent = clamped;
        Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "set-mic-vol", clamped + "%"]);
    }

    function stepMicBy2(wheelDeltaY) {
        if (wheelDeltaY === 0) return;
        if ((wheelDeltaY > 0 && _micWheelAccum < 0) || (wheelDeltaY < 0 && _micWheelAccum > 0)) {
            _micWheelAccum = 0;
        }
        _micWheelAccum += wheelDeltaY;
        const steps = Math.trunc(_micWheelAccum / 120);
        if (steps === 0) return;
        _micWheelAccum -= steps * 120;
        const cur = micPercent;
        const next = (cur % 2 !== 0)
            ? (steps > 0 ? (cur + 1 + (steps - 1) * 2) : (cur - 1 + (steps + 1) * 2))
            : (cur + steps * 2);
        setMicVol(next);
    }

    function selectSink(sinkObj) {
        Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "set-sink", sinkObj.name]);
        ThemeState.showToast("Output: " + sinkObj.desc);
        delayedRefresh.restart();
    }

    function selectSource(srcObj) {
        Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "set-source", srcObj.name]);
        ThemeState.showToast("Input: " + srcObj.desc);
        delayedRefresh.restart();
    }

    function setAppVol(appId, pct) {
        const clamped = SystemState.snapEven(pct, 0, 100);
        const next = [];
        for (let i = 0; i < panel.apps.length; i++) {
            const it = panel.apps[i];
            if (it.id === appId) {
                const copy = Object.assign({}, it, { percent: clamped });
                if (copy.muted && clamped > 0) {
                    copy.muted = false;
                    Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "toggle-app-mute", String(appId)]);
                }
                next.push(copy);
            } else {
                next.push(it);
            }
        }
        panel.apps = next;
        Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "set-app-vol", String(appId), clamped + "%"]);
    }

    function toggleAppMute(appId) {
        const next = [];
        for (let i = 0; i < panel.apps.length; i++) {
            const it = panel.apps[i];
            if (it.id === appId) {
                next.push(Object.assign({}, it, { muted: !it.muted }));
            } else {
                next.push(it);
            }
        }
        panel.apps = next;
        Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "toggle-app-mute", String(appId)]);
        delayedRefresh.restart();
    }

    function moveAppToSink(appObj, sinkObj) {
        Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "move-app", String(appObj.id), sinkObj.name]);
        ThemeState.showToast(appObj.app + " -> " + sinkObj.desc);
        delayedRefresh.restart();
    }

    Component.onCompleted: {
        if (visible) refreshAudio();
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            kbIndex = 0;
            refreshAudio();
        }
    }

    Process {
        id: audioListProc
        command: [ThemeState.metroCoreBin, "audio-helper", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (Array.isArray(parsed.sinks)) panel.sinks = parsed.sinks;
                    if (Array.isArray(parsed.sources)) panel.sources = parsed.sources;
                    if (Array.isArray(parsed.apps) && !panel.draggingAppSlider) panel.apps = parsed.apps;
                    if (typeof parsed.micMuted === "boolean") panel.micMuted = parsed.micMuted;
                    if (typeof parsed.micPercent === "number") panel.micPercent = parsed.micPercent;
                    panel.clampKbIndex();
                } catch (e) {}
            }
        }
    }

    Timer {
        interval: 2500
        running: panel.visible && !panel.draggingAppSlider && !audioListProc.running
        repeat: true
        onTriggered: panel.refreshAudio()
    }

    Timer {
        id: delayedRefresh
        interval: 220
        repeat: false
        onTriggered: panel.refreshAudio()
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
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                if (ctxMenu.isOpen) ctxMenu.close();
                else ThemeState.closeAudio();
                return;
            }
            if (ctxMenu.isOpen) return;
            const tot = panel.totalKbRows();
            if (event.key === Qt.Key_Up && tot > 0) {
                event.accepted = true;
                panel.kbIndex = (panel.kbIndex - 1 + tot) % tot;
                panel.ensureAudioRowVisible();
            } else if (event.key === Qt.Key_Down && tot > 0) {
                event.accepted = true;
                panel.kbIndex = (panel.kbIndex + 1) % tot;
                panel.ensureAudioRowVisible();
            } else if (event.key === Qt.Key_Left) {
                event.accepted = true;
                panel.handleAudioAdjust(-2);
            } else if (event.key === Qt.Key_Right) {
                event.accepted = true;
                panel.handleAudioAdjust(2);
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                event.accepted = true;
                panel.handleAudioActivate();
            } else if (event.key === Qt.Key_Backspace) {
                event.accepted = true;
                ThemeState.toggleActionCenter();
            }
        }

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
            spacing: 16

            // === HEADER ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    width: 34
                    height: 34
                    radius: 0
                    color: backM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 16
                        height: 16
                        sourceSize: Qt.size(16, 16)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (backM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="15 18 9 12 15 6"/></svg>'
                        )
                    }

                    MouseArea {
                        id: backM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.toggleActionCenter()
                    }
                }

                Text {
                    text: "audio"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 30
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === SINGLE FLEXIBLE SCROLLABLE BODY (NO ARTIFICIAL GAPS!) ===
            Flickable {
                id: audioFlick
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                flickableDirection: Flickable.VerticalFlick
                contentWidth: width
                contentHeight: Math.max(contentCol.height, contentCol.implicitHeight)
                boundsBehavior: Flickable.StopAtBounds

                WheelHandler {
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: function(ev) {
                        const maxY = Math.max(0, audioFlick.contentHeight - audioFlick.height);
                        if (maxY <= 0) return;
                        let dy = ev.pixelDelta.y;
                        if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 90.0;
                        audioFlick.contentY = Math.max(0, Math.min(maxY, audioFlick.contentY - dy));
                        ev.accepted = true;
                    }
                }

                ScrollBar.vertical: ScrollBar {
                    width: 4
                    policy: ScrollBar.AsNeeded
                    contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                }

                Column {
                    id: contentCol
                    width: audioFlick.width
                    spacing: 22

                    // 1. Output & Microphone Volume Sliders (Flat Borderless Metro)
                    Item {
                        width: parent.width
                        height: volCardCol.implicitHeight

                        ColumnLayout {
                            id: volCardCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            spacing: 18

                            // Output Volume
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    Image {
                                        width: 16
                                        height: 16
                                        sourceSize: Qt.size(32, 32)
                                        source: {
                                            const muted = SystemState.audioMuted;
                                            const vol = SystemState.volumePercent;
                                            const col = muted ? "#e51400" : (SystemState.volumeBoosted ? "#f0a30a" : ThemeState.text.toString());
                                            let waves = "";
                                            if (muted) {
                                                waves = '<line x1="16" y1="9" x2="22" y2="15"/><line x1="22" y1="9" x2="16" y2="15"/>';
                                            } else if (vol >= 50) {
                                                waves = '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/>';
                                            } else if (vol > 0) {
                                                waves = '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/>';
                                            }
                                            return panel.svgUri(
                                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                                col + '" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/>' + waves + '</svg>'
                                            );
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: SystemState.toggleMute()
                                        }
                                    }

                                    Text {
                                        text: "Output"
                                        color: panel.kbIndex === 0 ? ThemeState.accentColor : ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: panel.kbIndex === 0 ? Font.Bold : Font.Medium
                                        Layout.fillWidth: true
                                    }

                                    Text {
                                        text: SystemState.audioMuted ? "Muted" : (SystemState.volumePercent + "%")
                                        color: SystemState.audioMuted ? "#e51400" : (SystemState.volumeBoosted ? "#f0a30a" : ThemeState.text)
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    height: 22

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        height: 6
                                        color: ThemeState.flyoutCardBg

                                        Rectangle {
                                            id: outFill
                                            width: parent.width * Math.max(0, Math.min(1, SystemState.volumePercent / Math.max(100.0, SystemState.maxVolumePercent)))
                                            height: parent.height
                                            color: SystemState.audioMuted ? "#e51400" : (SystemState.volumeBoosted ? "#f0a30a" : ThemeState.accentColor)
                                        }

                                        Rectangle {
                                            visible: SystemState.maxVolumePercent > 100
                                            x: Math.round(parent.width * (100.0 / SystemState.maxVolumePercent))
                                            y: -3
                                            width: 1
                                            height: 12
                                            color: ThemeState.textMuted
                                        }
                                    }

                                    Rectangle {
                                        x: Math.max(0, Math.min(parent.width - width, outFill.width - width / 2))
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 6
                                        height: 16
                                        color: SystemState.audioMuted ? "#e51400" : (SystemState.volumeBoosted ? "#f0a30a" : ThemeState.text)
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        function applyAt(mx) {
                                            const ratio = Math.max(0.0, Math.min(1.0, mx / width));
                                            SystemState.setVolumePercent(ratio * SystemState.maxVolumePercent);
                                        }
                                        onPressed: function(mouse) { applyAt(mouse.x); }
                                        onPositionChanged: function(mouse) { if (pressed) applyAt(mouse.x); }
                                        onWheel: function(wheel) {
                                            if (wheel.angleDelta.y !== 0) {
                                                SystemState.stepVolumeBy2(wheel.angleDelta.y);
                                            }
                                        }
                                    }
                                }
                            }

                            // Microphone Volume
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 10

                                    Image {
                                        width: 16
                                        height: 16
                                        sourceSize: Qt.size(16, 16)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (panel.micMuted ? '#e51400' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><path d="M12 1a3 3 0 0 0-3 3v8a3 3 0 0 0 6 0V4a3 3 0 0 0-3-3z"/><path d="M19 10v2a7 7 0 0 1-14 0v-2"/><line x1="12" y1="19" x2="12" y2="23"/>' +
                                            (panel.micMuted ? '<line x1="2" y1="2" x2="22" y2="22"/>' : '') +
                                            '</svg>'
                                        )

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "toggle-mic"]);
                                                delayedRefresh.restart();
                                            }
                                        }
                                    }

                                    Text {
                                        text: "Input"
                                        color: panel.kbIndex === 1 ? ThemeState.accentColor : ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: panel.kbIndex === 1 ? Font.Bold : Font.Medium
                                        Layout.fillWidth: true
                                    }

                                    Text {
                                        text: panel.micMuted ? "Muted" : (panel.micPercent + "%")
                                        color: panel.micMuted ? "#e51400" : ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    height: 22

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        height: 6
                                        color: ThemeState.flyoutCardBg

                                        Rectangle {
                                            id: micFill
                                            width: parent.width * Math.max(0, Math.min(1, panel.micPercent / 100.0))
                                            height: parent.height
                                            color: panel.micMuted ? "#e51400" : ThemeState.accentColor
                                        }
                                    }

                                    Rectangle {
                                        x: Math.max(0, Math.min(parent.width - width, micFill.width - width / 2))
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 6
                                        height: 16
                                        color: panel.micMuted ? "#e51400" : ThemeState.text
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        function applyMic(mx) {
                                            const r = Math.max(0, Math.min(1, mx / width));
                                            panel.setMicVol(r * 100);
                                        }
                                        onPressed: function(mouse) { applyMic(mouse.x); }
                                        onPositionChanged: function(mouse) { if (pressed) applyMic(mouse.x); }
                                        onWheel: function(wheel) {
                                            if (wheel.angleDelta.y !== 0) {
                                                panel.stepMicBy2(wheel.angleDelta.y);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 2. Per-App Volume Mixer (PipeWire streams)
                    Column {
                        width: parent.width
                        spacing: 10

                        Text {
                            text: panel.apps.length > 0 ? ("APPS (" + panel.apps.length + ")") : "APPS"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.letterSpacing: 1.0
                            font.weight: Font.DemiBold
                        }

                        Repeater {
                            model: panel.apps

                            Rectangle {
                                id: appCard
                                required property var modelData
                                required property int index
                                readonly property bool kbSelected: panel.kbIndex === (2 + index)
                                property real wheelAccum: 0
                                width: contentCol.width
                                height: appCardCol.implicitHeight + 22
                                radius: 0
                                color: ThemeState.flyoutItemBg
                                border.width: kbSelected ? 2 : 1
                                border.color: kbSelected ? ThemeState.text : (appCardM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder)

                                MouseArea {
                                    id: appCardM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.RightButton
                                    onClicked: function(mouse) {
                                        if (mouse.button !== Qt.RightButton) return;
                                        const pt = appCard.mapToItem(rootRect, mouse.x, mouse.y);
                                        const a = appCard.modelData;
                                        const opts = [
                                            {
                                                label: a.muted ? "Unmute app" : "Mute app",
                                                action: function() { panel.toggleAppMute(a.id); }
                                            },
                                            {
                                                label: "Reset to 100%",
                                                action: function() { panel.setAppVol(a.id, 100); }
                                            }
                                        ];
                                        if (panel.sinks.length > 1) {
                                            opts.push({ separator: true });
                                            for (let i = 0; i < panel.sinks.length; i++) {
                                                const sk = panel.sinks[i];
                                                if (sk.index === a.sinkIndex) continue;
                                                opts.push({
                                                    label: "Move to " + sk.desc,
                                                    action: (function(appRef, sinkRef) {
                                                        return function() { panel.moveAppToSink(appRef, sinkRef); };
                                                    })(a, sk)
                                                });
                                            }
                                        }
                                        ctxMenu.open(pt.x, pt.y, opts);
                                    }
                                }

                                ColumnLayout {
                                    id: appCardCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.margins: 11
                                    spacing: 8

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10

                                        MetroAppIcon {
                                            iconName: appCard.modelData.icon
                                            appName: appCard.modelData.app
                                            iconSize: 18
                                            iconColor: appCard.modelData.muted ? ThemeState.textMuted : ThemeState.text
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 1

                                            Text {
                                                Layout.fillWidth: true
                                                text: appCard.modelData.app
                                                color: appCard.modelData.muted ? ThemeState.textMuted : ThemeState.text
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 13
                                                font.weight: Font.Medium
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                visible: appCard.modelData.media.length > 0
                                                Layout.fillWidth: true
                                                text: appCard.modelData.media
                                                color: ThemeState.textMuted
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                        }

                                        // Per-app mute toggle
                                        Rectangle {
                                            width: 26
                                            height: 24
                                            radius: 0
                                            color: appMuteM.containsMouse ? ThemeState.flyoutCardHover : "transparent"

                                            Image {
                                                anchors.centerIn: parent
                                                width: 14
                                                height: 14
                                                sourceSize: Qt.size(14, 14)
                                                source: panel.svgUri(
                                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                                    (appCard.modelData.muted ? '#e51400' : ThemeState.text.toString()) +
                                                    '" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/>' +
                                                    (appCard.modelData.muted
                                                        ? '<line x1="16" y1="9" x2="22" y2="15"/><line x1="22" y1="9" x2="16" y2="15"/>'
                                                        : '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/>') +
                                                    '</svg>'
                                                )
                                            }

                                            MouseArea {
                                                id: appMuteM
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: panel.toggleAppMute(appCard.modelData.id)
                                            }
                                        }

                                        Text {
                                            text: appCard.modelData.muted ? "Muted" : (appCard.modelData.percent + "%")
                                            color: appCard.modelData.muted ? "#e51400" : ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                        }
                                    }

                                    // Per-app Volume Slider (multiples of 2)
                                    Item {
                                        Layout.fillWidth: true
                                        height: 20

                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width
                                            height: 5
                                            color: ThemeState.flyoutCardBg

                                            Rectangle {
                                                id: appVolFill
                                                width: parent.width * Math.max(0, Math.min(1, appCard.modelData.percent / 100.0))
                                                height: parent.height
                                                color: appCard.modelData.muted ? "#e51400" : ThemeState.accentColor
                                            }
                                        }

                                        Rectangle {
                                            x: Math.max(0, Math.min(parent.width - width, appVolFill.width - width / 2))
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 5
                                            height: 14
                                            color: appCard.modelData.muted ? "#e51400" : ThemeState.text
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            function applyAppVol(mx) {
                                                const r = Math.max(0, Math.min(1, mx / width));
                                                panel.setAppVol(appCard.modelData.id, r * 100);
                                            }
                                            onPressed: function(mouse) {
                                                panel.draggingAppSlider = true;
                                                applyAppVol(mouse.x);
                                            }
                                            onPositionChanged: function(mouse) {
                                                if (pressed) applyAppVol(mouse.x);
                                            }
                                            onReleased: {
                                                panel.draggingAppSlider = false;
                                            }
                                            onCanceled: {
                                                panel.draggingAppSlider = false;
                                            }
                                            onWheel: function(wheel) {
                                                if (wheel.angleDelta.y === 0) return;
                                                if ((wheel.angleDelta.y > 0 && appCard.wheelAccum < 0) || (wheel.angleDelta.y < 0 && appCard.wheelAccum > 0)) {
                                                    appCard.wheelAccum = 0;
                                                }
                                                appCard.wheelAccum += wheel.angleDelta.y;
                                                const steps = Math.trunc(appCard.wheelAccum / 120);
                                                if (steps === 0) return;
                                                appCard.wheelAccum -= steps * 120;
                                                const cur = appCard.modelData.percent;
                                                const next = (cur % 2 !== 0)
                                                    ? (steps > 0 ? (cur + 1 + (steps - 1) * 2) : (cur - 1 + (steps + 1) * 2))
                                                    : (cur + steps * 2);
                                                panel.setAppVol(appCard.modelData.id, next);
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: panel.apps.length === 0
                            text: "No active audio apps"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            topPadding: 2
                        }
                    }

                    // 3. Output Devices (sizes dynamically to exact item count — zero dead space!)
                    Column {
                        width: parent.width
                        spacing: 8

                        Text {
                            text: "OUTPUT DEVICES"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.letterSpacing: 1.0
                            font.weight: Font.DemiBold
                        }

                        Repeater {
                            model: panel.sinks

                            Rectangle {
                                id: sinkRow
                                required property var modelData
                                required property int index
                                readonly property bool kbSelected: panel.kbIndex === (2 + panel.apps.length + index)
                                width: contentCol.width
                                height: 48
                                radius: 0
                                color: modelData.active
                                    ? ThemeState.accentColor
                                    : ((sinkM.containsMouse || kbSelected) ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                                border.width: kbSelected ? 2 : (modelData.active ? 0 : 1)
                                border.color: kbSelected ? ThemeState.text : (sinkM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder)

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    text: sinkRow.modelData.desc
                                    color: sinkRow.modelData.active ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 13
                                    font.weight: sinkRow.modelData.active ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                MouseArea {
                                    id: sinkM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        if (mouse.button === Qt.RightButton) {
                                            const pt = sinkRow.mapToItem(rootRect, mouse.x, mouse.y);
                                            const opts = [];
                                            if (!sinkRow.modelData.active) {
                                                opts.push({
                                                    label: "Set as default",
                                                    action: function() { panel.selectSink(sinkRow.modelData); }
                                                });
                                            }
                                            opts.push({
                                                label: SystemState.audioMuted ? "Unmute output" : "Mute output",
                                                action: function() { SystemState.toggleMute(); }
                                            });
                                            ctxMenu.open(pt.x, pt.y, opts);
                                        } else {
                                            panel.selectSink(sinkRow.modelData);
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: panel.sinks.length === 0
                            text: "No output devices"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            topPadding: 2
                        }
                    }

                    // 3. Input Devices (sits naturally right below Output Devices!)
                    Column {
                        width: parent.width
                        spacing: 8

                        Text {
                            text: "INPUT DEVICES"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.letterSpacing: 1.0
                            font.weight: Font.DemiBold
                        }

                        Repeater {
                            model: panel.sources

                            Rectangle {
                                id: srcRow
                                required property var modelData
                                required property int index
                                readonly property bool kbSelected: panel.kbIndex === (2 + panel.apps.length + panel.sinks.length + index)
                                width: contentCol.width
                                height: 48
                                radius: 0
                                color: modelData.active
                                    ? ThemeState.accentColor
                                    : ((srcM.containsMouse || kbSelected) ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                                border.width: kbSelected ? 2 : (modelData.active ? 0 : 1)
                                border.color: kbSelected ? ThemeState.text : (srcM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder)

                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    text: srcRow.modelData.desc
                                    color: srcRow.modelData.active ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 13
                                    font.weight: srcRow.modelData.active ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                MouseArea {
                                    id: srcM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        if (mouse.button === Qt.RightButton) {
                                            const pt = srcRow.mapToItem(rootRect, mouse.x, mouse.y);
                                            const opts = [];
                                            if (!srcRow.modelData.active) {
                                                opts.push({
                                                    label: "Set as default",
                                                    action: function() { panel.selectSource(srcRow.modelData); }
                                                });
                                            }
                                            opts.push({
                                                label: panel.micMuted ? "Unmute input" : "Mute input",
                                                action: function() {
                                                    Quickshell.execDetached([ThemeState.metroCoreBin, "audio-helper", "toggle-mic"]);
                                                    delayedRefresh.restart();
                                                }
                                            });
                                            ctxMenu.open(pt.x, pt.y, opts);
                                        } else {
                                            panel.selectSource(srcRow.modelData);
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: panel.sources.length === 0
                            text: "No input devices"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            topPadding: 2
                        }
                    }
                }
            }
        }

        MetroContextMenu {
            id: ctxMenu
        }
    }
}
