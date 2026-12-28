import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Bluetooth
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
    visible: ThemeState.actionCenterOpen

    WlrLayershell.namespace: "metro-actioncenter"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: ThemeState.actionCenterOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    property bool wifiEnabled: SystemState.wifiConnected
    property bool airplaneOn: false
    property int kbFocus: 2 // 0=Vol, 1=Bright, 2..13=QuickTiles(0..11)

    function triggerTile(t, openSub) {
        if (t === 0) { if (openSub) ThemeState.toggleWifi(); else panel.toggleWifiRadio(); }
        else if (t === 1) { if (openSub) ThemeState.toggleBluetooth(); else panel.toggleBtPower(); }
        else if (t === 2) { if (openSub) ThemeState.toggleHotspotPanel(); else ThemeState.toggleHotspot(); }
        else if (t === 3) panel.toggleAirplane();
        else if (t === 4) { if (openSub) ThemeState.toggleAudio(); else SystemState.toggleMute(); }
        else if (t === 5) SystemState.toggleKeepAwake();
        else if (t === 6) SystemState.cyclePowerProfile();
        else if (t === 7) ThemeState.toggleDnd();
        else if (t === 8) ThemeState.toggleClipboard();
        else if (t === 9) ThemeState.toggleKdeConnect();
        else if (t === 10) ThemeState.togglePorts();
        else if (t === 11) { ThemeState.closeActionCenter(); ThemeState.openTheme(); }
    }
    readonly property int brightnessPercent: SystemState.brightnessPercent
    readonly property bool btEnabled: Bluetooth.defaultAdapter ? Bluetooth.defaultAdapter.enabled : false
    readonly property string btConnectedLabel: {
        const devs = Bluetooth.devices ? Bluetooth.devices.values : [];
        for (let i = 0; i < devs.length; i++) {
            const d = devs[i];
            if (d && d.connected) {
                const nm = (d.name || d.deviceName || "Connected").trim();
                if (d.batteryAvailable) {
                    const raw = Number(d.battery);
                    const pct = (raw > 0 && raw <= 1.0) ? Math.round(raw * 100) : Math.round(raw);
                    if (!isNaN(pct) && pct >= 0 && pct <= 100) return nm + "  " + pct + "%";
                }
                return nm;
            }
        }
        return "";
    }

    Component.onCompleted: {
        if (visible) {
            refreshState();
            ThemeState.checkHotspot();
            ThemeState.refreshKdeConnectStatus();
        }
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            kbFocus = 2;
            refreshState();
            ThemeState.checkHotspot();
            ThemeState.refreshKdeConnectStatus();
        }
    }

    function refreshState() {
        if (!radioProc.running) radioProc.running = true;
        SystemState.refreshBrightness();
        SystemState.refreshKeepAwake();
        SystemState.refreshStats();
        SystemState.refreshHardwarePrivacy();
        ThemeState.refreshPortCount();
    }


    function toggleAirplane() {
        const next = !airplaneOn;
        airplaneOn = next;
        Quickshell.execDetached(["nmcli", "radio", "all", next ? "off" : "on"]);
        delayedRefresh.restart();
    }

    function toggleWifiRadio() {
        const next = wifiEnabled ? "off" : "on";
        wifiEnabled = !wifiEnabled;
        Quickshell.execDetached(["nmcli", "radio", "wifi", next]);
        delayedRefresh.restart();
    }

    function toggleBtPower() {
        if (Bluetooth.defaultAdapter) {
            Bluetooth.defaultAdapter.enabled = !Bluetooth.defaultAdapter.enabled;
        }
    }

    Timer {
        id: delayedRefresh
        interval: 900
        repeat: false
        onTriggered: panel.refreshState()
    }

    Process {
        id: radioProc
        command: ["nmcli", "-t", "-f", "WIFI,WWAN", "radio"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.trim().split(":");
                const w = parts[0] === "enabled";
                panel.wifiEnabled = w;
                panel.airplaneOn = !w && !panel.btEnabled;
            }
        }
    }

    component QuickTile: Rectangle {
        id: qtRoot
        property string title: ""
        property string subTitle: ""
        property string iconSvg: ""
        property bool active: false
        property bool keyFocused: false
        signal clicked()
        signal rightClicked(real gx, real gy)
        signal wheelMoved(int deltaY)

        readonly property string fgHex: active ? ThemeState.hiAccentText : ThemeState.text.toString()

        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 0
        scale: tileM.pressed ? 0.97 : 1.0
        border.width: keyFocused ? 2 : (active ? 0 : (ThemeState.shellOpacity < 0.99 ? 0 : 1))
        border.color: keyFocused ? ThemeState.text : (tileM.containsMouse ? ThemeState.hiAccent : ThemeState.flyoutSubBorder)
        color: active
            ? ThemeState.hiAccent
            : (tileM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

        Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutQuad } }

        Image {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.topMargin: 11
            anchors.leftMargin: 12
            width: 17
            height: 17
            sourceSize: Qt.size(17, 17)
            source: qtRoot.iconSvg.length > 0
                ? MetroIcons.uri(qtRoot.iconSvg.replace(/#ffffff/gi, qtRoot.fgHex))
                : ""
        }

        Column {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottomMargin: 9
            anchors.leftMargin: 12
            anchors.rightMargin: 10
            spacing: 1

            Text {
                width: parent.width
                text: qtRoot.title
                color: qtRoot.active ? ThemeState.hiAccentText : ThemeState.text
                font.family: ThemeState.fontFamily
                font.pixelSize: 12
                font.weight: Font.Medium
                elide: Text.ElideRight
            }

            Text {
                visible: qtRoot.subTitle.length > 0
                width: parent.width
                text: qtRoot.subTitle
                color: qtRoot.active ? ThemeState.hiAccentSubText : ThemeState.textMuted
                font.family: ThemeState.fontFamily
                font.pixelSize: 10
                elide: Text.ElideRight
            }
        }

        Timer {
            id: holdTimer
            interval: 400
            repeat: false
            onTriggered: {
                if (tileM.pressed && !tileM.holdFired) {
                    tileM.holdFired = true;
                    const pt = qtRoot.mapToItem(rootRect, tileM.holdX, tileM.holdY);
                    qtRoot.rightClicked(pt.x, pt.y);
                }
            }
        }

        MouseArea {
            id: tileM
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.PointingHandCursor
            property bool holdFired: false
            property real holdX: 0
            property real holdY: 0

            onPressed: function(mouse) {
                holdFired = false;
                if (mouse.button === Qt.LeftButton) {
                    holdX = mouse.x;
                    holdY = mouse.y;
                    holdTimer.restart();
                }
            }
            onReleased: {
                holdTimer.stop();
            }
            onCanceled: {
                holdTimer.stop();
                holdFired = false;
            }
            onExited: {
                if (pressed) {
                    holdTimer.stop();
                }
            }
            onClicked: function(mouse) {
                holdTimer.stop();
                if (holdFired) {
                    holdFired = false;
                    return;
                }
                if (mouse.button === Qt.RightButton) {
                    const pt = qtRoot.mapToItem(rootRect, mouse.x, mouse.y);
                    qtRoot.rightClicked(pt.x, pt.y);
                } else {
                    qtRoot.clicked();
                }
            }
            onWheel: function(wheel) {
                if (wheel.angleDelta.y !== 0) {
                    qtRoot.wheelMoved(wheel.angleDelta.y);
                }
            }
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
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                if (ctxMenu.isOpen) {
                    ctxMenu.close();
                } else {
                    ThemeState.closeActionCenter();
                }
                return;
            }
            if (ctxMenu.isOpen) return;

            if (panel.kbFocus === 0) {
                if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) { event.accepted = true; panel.kbFocus = 1; }
                else if (event.key === Qt.Key_Left) { event.accepted = true; SystemState.setVolumePercent(SystemState.volumePercent - 2); }
                else if (event.key === Qt.Key_Right) {
                    event.accepted = true;
                    if (event.modifiers & Qt.ShiftModifier) ThemeState.toggleAudio();
                    else SystemState.setVolumePercent(SystemState.volumePercent + 2);
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    event.accepted = true;
                    if (event.modifiers & Qt.ShiftModifier) ThemeState.toggleAudio();
                    else SystemState.toggleMute();
                }
                return;
            }
            if (panel.kbFocus === 1) {
                if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) { event.accepted = true; panel.kbFocus = 0; }
                else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) { event.accepted = true; panel.kbFocus = 2; }
                else if (event.key === Qt.Key_Left) { event.accepted = true; SystemState.setBrightness(panel.brightnessPercent - 2); }
                else if (event.key === Qt.Key_Right) { event.accepted = true; SystemState.setBrightness(panel.brightnessPercent + 2); }
                return;
            }

            // 3x4 QuickTiles grid (kbFocus 2..13 -> t = 0..11)
            const t = panel.kbFocus - 2;
            const col = t % 3;
            const row = Math.floor(t / 3);
            if (event.key === Qt.Key_Left) {
                event.accepted = true;
                panel.kbFocus = 2 + row * 3 + ((col + 2) % 3);
            } else if (event.key === Qt.Key_Right) {
                event.accepted = true;
                panel.kbFocus = 2 + row * 3 + ((col + 1) % 3);
            } else if (event.key === Qt.Key_Up) {
                event.accepted = true;
                if (row === 0) panel.kbFocus = 1;
                else panel.kbFocus = 2 + (row - 1) * 3 + col;
            } else if (event.key === Qt.Key_Down) {
                event.accepted = true;
                if (row < 3) panel.kbFocus = 2 + (row + 1) * 3 + col;
            } else if (event.key === Qt.Key_Tab) {
                event.accepted = true;
                panel.kbFocus = (panel.kbFocus + 1) % 14;
            } else if (event.key === Qt.Key_Backtab) {
                event.accepted = true;
                panel.kbFocus = (panel.kbFocus + 13) % 14;
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                event.accepted = true;
                panel.triggerTile(t, !!(event.modifiers & Qt.ShiftModifier));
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
            anchors.topMargin: 32
            anchors.bottomMargin: 24
            spacing: 24

            // =========================================================
            // 1. TOP SECTION: CLEAN METRO CLOCK & DATE (NO BATTERY %)
            // =========================================================
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4

                Text {
                    text: SystemState.timeStr
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 80
                    font.weight: Font.ExtraLight
                    topPadding: -12
                    bottomPadding: -8
                }

                Text {
                    text: SystemState.dateStr
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontLight
                    font.pixelSize: 18
                    font.weight: Font.Light
                    elide: Text.ElideRight
                    Layout.fillWidth: true
                }
            }

            // =========================================================
            // 2. VOLUME & BRIGHTNESS SLIDERS (FLAT BORDERLESS METRO)
            // =========================================================
            Item {
                Layout.fillWidth: true
                Layout.topMargin: 4
                implicitHeight: slidersCol.implicitHeight

                ColumnLayout {
                    id: slidersCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    spacing: 18

                    // Volume Slider
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            // Combined Volume header (tap = Mute/Unmute, hold/right-click = Audio panel)
                            Item {
                                id: volHeaderBtn
                                Layout.fillWidth: true
                                implicitHeight: 22

                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 10

                                    Image {
                                        Layout.preferredWidth: 18
                                        Layout.preferredHeight: 18
                                        Layout.alignment: Qt.AlignVCenter
                                        sourceSize: Qt.size(36, 36)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        source: {
                                            const muted = SystemState.audioMuted;
                                            const vol = SystemState.volumePercent;
                                            const col = muted ? ThemeState.dangerColor : (SystemState.volumeBoosted ? ThemeState.warningColor : ThemeState.text.toString());
                                            let waves = "";
                                            if (muted) {
                                                waves = '<line x1="16" y1="9" x2="22" y2="15"/><line x1="22" y1="9" x2="16" y2="15"/>';
                                            } else if (vol >= 50) {
                                                waves = '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/>';
                                            } else if (vol > 0) {
                                                waves = '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/>';
                                            }
                                            return MetroIcons.uri(
                                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                                col + '" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/>' + waves + '</svg>'
                                            );
                                        }
                                    }

                                    Text {
                                        text: SystemState.audioMuted ? "Muted" : "Volume"
                                        color: SystemState.audioMuted ? ThemeState.dangerColor : (panel.kbFocus === 0 ? ThemeState.hiAccent : ThemeState.text)
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: (panel.kbFocus === 0 || SystemState.audioMuted) ? Font.Bold : Font.Medium
                                        Layout.fillWidth: true
                                    }
                                }

                                Timer {
                                    id: volHoldTimer
                                    interval: 400
                                    repeat: false
                                    onTriggered: {
                                        if (volHeaderM.pressed && !volHeaderM.holdFired) {
                                            volHeaderM.holdFired = true;
                                            ThemeState.toggleAudio();
                                        }
                                    }
                                }

                                MouseArea {
                                    id: volHeaderM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    property bool holdFired: false
                                    onPressed: function(mouse) {
                                        holdFired = false;
                                        if (mouse.button === Qt.LeftButton) volHoldTimer.restart();
                                    }
                                    onReleased: volHoldTimer.stop()
                                    onCanceled: { volHoldTimer.stop(); holdFired = false; }
                                    onClicked: function(mouse) {
                                        volHoldTimer.stop();
                                        if (holdFired) { holdFired = false; return; }
                                        if (mouse.button === Qt.RightButton) ThemeState.toggleAudio();
                                        else SystemState.toggleMute();
                                    }
                                }
                            }

                            Text {
                                text: SystemState.audioMuted ? "Muted" : (SystemState.volumePercent + "%")
                                color: SystemState.audioMuted ? ThemeState.dangerColor : (SystemState.volumeBoosted ? ThemeState.warningColor : ThemeState.text)
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.DemiBold

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ThemeState.toggleAudio()
                                }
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
                                radius: 0

                                Rectangle {
                                    id: volFill
                                    width: parent.width * Math.max(0, Math.min(1, SystemState.volumePercent / Math.max(100.0, SystemState.maxVolumePercent)))
                                    height: parent.height
                                    color: SystemState.audioMuted ? ThemeState.dangerColor : (SystemState.volumeBoosted ? ThemeState.warningColor : ThemeState.hiAccent)
                                    radius: 0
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
                                x: Math.max(0, Math.min(parent.width - width, volFill.width - width / 2))
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6
                                height: 16
                                color: SystemState.audioMuted ? ThemeState.dangerColor : (SystemState.volumeBoosted ? ThemeState.warningColor : ThemeState.text)
                                radius: 0
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                function applyVol(mx) {
                                    const r = Math.max(0, Math.min(1, mx / width));
                                    SystemState.setVolumePercent(r * SystemState.maxVolumePercent);
                                }
                                onPressed: function(mouse) { applyVol(mouse.x); }
                                onPositionChanged: function(mouse) { if (pressed) applyVol(mouse.x); }
                                onWheel: function(wheel) {
                                    if (wheel.angleDelta.y !== 0) {
                                        SystemState.stepVolumeBy2(wheel.angleDelta.y);
                                    }
                                }
                            }
                        }
                    }

                    // Brightness Slider (scroll wheel steps by multiples of 2)
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            // Combined Brightness / Night Light header (alternates every 3.5s while open; tap = toggle Night Light, hold/right-click = warmth)
                            Item {
                                id: brightNightBtn
                                Layout.fillWidth: true
                                implicitHeight: 22
                                property bool showNightPhase: false

                                function openNightMenu(mx, my) {
                                    const pt = brightNightBtn.mapToItem(rootRect, mx, my);
                                    ctxMenu.open(pt.x, pt.y, [
                                        { label: (ThemeState.nightLightEnabled && ThemeState.nightLightTemp === 3500 ? "✓ " : "") + "Warm 3500K", action: function() { ThemeState.setNightLightTemp(3500); } },
                                        { label: (ThemeState.nightLightEnabled && ThemeState.nightLightTemp === 4000 ? "✓ " : "") + "Balanced 4000K", action: function() { ThemeState.setNightLightTemp(4000); } },
                                        { label: (ThemeState.nightLightEnabled && ThemeState.nightLightTemp === 4500 ? "✓ " : "") + "Soft 4500K", action: function() { ThemeState.setNightLightTemp(4500); } },
                                        { label: (ThemeState.nightLightEnabled && ThemeState.nightLightTemp === 5000 ? "✓ " : "") + "Mild 5000K", action: function() { ThemeState.setNightLightTemp(5000); } },
                                        { label: ThemeState.nightLightEnabled ? "Turn off Night Light" : "Turn on Night Light", action: function() { ThemeState.toggleNightLight(); } }
                                    ]);
                                }

                                Timer {
                                    id: nightCycleTimer
                                    interval: 3500
                                    repeat: true
                                    running: panel.visible
                                    onTriggered: brightNightBtn.showNightPhase = !brightNightBtn.showNightPhase
                                }

                                Connections {
                                    target: panel
                                    function onVisibleChanged() {
                                        if (panel.visible) brightNightBtn.showNightPhase = false;
                                    }
                                }

                                RowLayout {
                                    id: brightPhaseRow
                                    anchors.fill: parent
                                    spacing: 10
                                    opacity: brightNightBtn.showNightPhase ? 0.0 : 1.0
                                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                                    Image {
                                        Layout.preferredWidth: 18
                                        Layout.preferredHeight: 18
                                        Layout.alignment: Qt.AlignVCenter
                                        sourceSize: Qt.size(36, 36)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        source: MetroIcons.uri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            ThemeState.text.toString() +
                                            '" stroke-width="2"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/></svg>'
                                        )
                                    }

                                    Text {
                                        text: "Brightness"
                                        color: panel.kbFocus === 1 ? ThemeState.hiAccent : ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: panel.kbFocus === 1 ? Font.Bold : Font.Medium
                                        Layout.fillWidth: true
                                    }
                                }

                                RowLayout {
                                    id: nightPhaseRow
                                    anchors.fill: parent
                                    spacing: 10
                                    opacity: brightNightBtn.showNightPhase ? 1.0 : 0.0
                                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                                    Image {
                                        Layout.preferredWidth: 18
                                        Layout.preferredHeight: 18
                                        Layout.alignment: Qt.AlignVCenter
                                        sourceSize: Qt.size(36, 36)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        source: MetroIcons.uri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (ThemeState.nightLightEnabled ? ThemeState.hiAccent.toString() : ThemeState.text.toString()) +
                                            '" stroke-width="2"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg>'
                                        )
                                    }

                                    Text {
                                        text: ThemeState.nightLightEnabled ? ("Night " + ThemeState.nightLightTemp + "K") : "Night Light"
                                        color: ThemeState.nightLightEnabled ? ThemeState.hiAccent : (panel.kbFocus === 1 ? ThemeState.hiAccent : ThemeState.text)
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: (panel.kbFocus === 1 || ThemeState.nightLightEnabled) ? Font.Bold : Font.Medium
                                        Layout.fillWidth: true
                                    }
                                }

                                Timer {
                                    id: nlHoldTimer
                                    interval: 400
                                    repeat: false
                                    onTriggered: {
                                        if (nlM.pressed && !nlM.holdFired) {
                                            nlM.holdFired = true;
                                            brightNightBtn.openNightMenu(nlM.holdX, nlM.holdY);
                                        }
                                    }
                                }

                                MouseArea {
                                    id: nlM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    property bool holdFired: false
                                    property real holdX: 0
                                    property real holdY: 0
                                    onPressed: function(mouse) {
                                        holdFired = false;
                                        if (mouse.button === Qt.LeftButton) {
                                            holdX = mouse.x;
                                            holdY = mouse.y;
                                            nlHoldTimer.restart();
                                        }
                                    }
                                    onReleased: nlHoldTimer.stop()
                                    onCanceled: { nlHoldTimer.stop(); holdFired = false; }
                                    onClicked: function(mouse) {
                                        nlHoldTimer.stop();
                                        if (holdFired) { holdFired = false; return; }
                                        if (mouse.button === Qt.RightButton) {
                                            brightNightBtn.openNightMenu(mouse.x, mouse.y);
                                        } else {
                                            ThemeState.toggleNightLight();
                                            brightNightBtn.showNightPhase = true;
                                            nightCycleTimer.restart();
                                        }
                                    }
                                }
                            }

                            Text {
                                text: panel.brightnessPercent + "%"
                                color: ThemeState.text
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
                                radius: 0

                                Rectangle {
                                    id: brtFill
                                    width: parent.width * Math.max(0, Math.min(1, panel.brightnessPercent / 100.0))
                                    height: parent.height
                                    color: ThemeState.hiAccent
                                    radius: 0
                                }
                            }

                            Rectangle {
                                x: Math.max(0, Math.min(parent.width - width, brtFill.width - width / 2))
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6
                                height: 16
                                color: ThemeState.text
                                radius: 0
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                function applyBrt(mx) {
                                    const r = Math.max(0.02, Math.min(1, mx / width));
                                    SystemState.setBrightness(r * 100);
                                }
                                onPressed: function(mouse) { applyBrt(mouse.x); }
                                onPositionChanged: function(mouse) { if (pressed) applyBrt(mouse.x); }
                                onWheel: function(wheel) {
                                    if (wheel.angleDelta.y !== 0) {
                                        SystemState.stepBrightnessBy2(wheel.angleDelta.y);
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // =========================================================
            // 2b. NOW PLAYING MINI-PLAYER (AUTO-HIDDEN WHEN NO MEDIA)
            // =========================================================
            Rectangle {
                visible: SystemState.hasPlayer
                Layout.fillWidth: true
                implicitHeight: 74
                color: ThemeState.flyoutListBg
                border.width: 1
                border.color: ThemeState.flyoutSubBorder
                radius: 0

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12
                    spacing: 12

                    // Album Art / Fallback Note Icon
                    Rectangle {
                        Layout.preferredWidth: 46
                        Layout.preferredHeight: 46
                        radius: 0
                        color: ThemeState.flyoutCardBg
                        clip: true

                        Image {
                            id: acArtImg
                            anchors.fill: parent
                            source: SystemState.musicArtUrl
                            fillMode: Image.PreserveAspectCrop
                            smooth: true
                            visible: status === Image.Ready && !ThemeState.monochromeMode
                        }

                        MultiEffect {
                            anchors.fill: acArtImg
                            source: acArtImg
                            saturation: -1.0
                            visible: acArtImg.status === Image.Ready && ThemeState.monochromeMode
                        }

                        Image {
                            visible: acArtImg.status !== Image.Ready
                            anchors.centerIn: parent
                            width: 20
                            height: 20
                            sourceSize: Qt.size(20, 20)
                            source: MetroIcons.uri(
                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                ThemeState.accentColor.toString() +
                                '" stroke-width="2"><path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/></svg>'
                            )
                        }
                    }

                    // Track Title & Artist
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        Text {
                            Layout.fillWidth: true
                            text: SystemState.musicTrackTitle
                            textFormat: Text.PlainText
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: SystemState.musicArtist.length > 0
                            Layout.fillWidth: true
                            text: SystemState.musicArtist
                            textFormat: Text.PlainText
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }

                    // Transport Controls (Prev / Play-Pause / Next)
                    Row {
                        spacing: 4

                        Rectangle {
                            width: 28
                            height: 28
                            radius: 0
                            color: prevM.containsMouse ? ThemeState.flyoutCardHover : "transparent"

                            Image {
                                anchors.centerIn: parent
                                width: 14
                                height: 14
                                sourceSize: Qt.size(14, 14)
                                source: MetroIcons.uri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                    ThemeState.text.toString() +
                                    '"><polygon points="19 20 9 12 19 4 19 20"/><rect x="5" y="4" width="2.5" height="16"/></svg>'
                                )
                            }

                            MouseArea {
                                id: prevM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: SystemState.mediaPrevious()
                            }
                        }

                        Rectangle {
                            width: 30
                            height: 28
                            radius: 0
                            color: SystemState.isPlaying
                                ? ThemeState.hiAccent
                                : (playM.containsMouse ? ThemeState.hiAccent : ThemeState.flyoutCardBg)

                            Image {
                                anchors.centerIn: parent
                                width: 14
                                height: 14
                                sourceSize: Qt.size(14, 14)
                                source: MetroIcons.uri(
                                    SystemState.isPlaying
                                        ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' + ThemeState.hiAccentText + '"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>'
                                        : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                          (playM.containsMouse ? ThemeState.hiAccentText : ThemeState.text.toString()) +
                                          '"><polygon points="6 4 20 12 6 20 6 4"/></svg>'
                                )
                            }

                            MouseArea {
                                id: playM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: SystemState.toggleMediaPlay()
                            }
                        }

                        Rectangle {
                            width: 28
                            height: 28
                            radius: 0
                            color: nextM.containsMouse ? ThemeState.flyoutCardHover : "transparent"

                            Image {
                                anchors.centerIn: parent
                                width: 14
                                height: 14
                                sourceSize: Qt.size(14, 14)
                                source: MetroIcons.uri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                    ThemeState.text.toString() +
                                    '"><polygon points="5 4 15 12 5 20 5 4"/><rect x="16.5" y="4" width="2.5" height="16"/></svg>'
                                )
                            }

                            MouseArea {
                                id: nextM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: SystemState.mediaNext()
                            }
                        }
                    }
                }
            }

            // =========================================================
            // 2c. REMOVABLE USB / EXTERNAL DRIVES (AUTO-HIDDEN WHEN NO USB)
            // =========================================================
            Rectangle {
                visible: SystemState.usbDrives.length > 0
                Layout.fillWidth: true
                implicitHeight: usbListCol.implicitHeight + 20
                color: ThemeState.flyoutListBg
                border.width: 1
                border.color: ThemeState.flyoutSubBorder
                radius: 0

                ColumnLayout {
                    id: usbListCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 6

                    Repeater {
                        model: SystemState.usbDrives

                        RowLayout {
                            id: usbRow
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 8

                            Image {
                                width: 15
                                height: 15
                                sourceSize: Qt.size(15, 15)
                                source: MetroIcons.uri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    ThemeState.accentColor.toString() +
                                    '" stroke-width="2"><line x1="12" y1="2" x2="12" y2="19"/><polyline points="9 5 12 2 15 5"/><circle cx="12" cy="20" r="2"/><path d="M12 14l5-3V8"/><rect x="15.5" y="5.5" width="3" height="3"/><path d="M12 16l-5-3v-2"/><circle cx="7" cy="9.5" r="1.5"/></svg>'
                                )
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    Layout.fillWidth: true
                                    text: usbRow.modelData.label || "USB Drive"
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (usbRow.modelData.size || "") + (usbRow.modelData.mounted ? "  Mounted" : "  Unmounted")
                                    color: ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                width: 52
                                height: 26
                                radius: 0
                                opacity: SystemState.usbBusy ? 0.5 : 1.0
                                color: usbOpenM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                Text {
                                    anchors.centerIn: parent
                                    text: "Open"
                                    color: usbOpenM.containsMouse ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: usbOpenM
                                    anchors.fill: parent
                                    enabled: !SystemState.usbBusy
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        SystemState.openUsbDrive(usbRow.modelData.dev);
                                        ThemeState.closeActionCenter();
                                    }
                                }
                            }

                            Rectangle {
                                width: 54
                                height: 26
                                radius: 0
                                opacity: SystemState.usbBusy ? 0.5 : 1.0
                                color: usbEjM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg

                                Text {
                                    anchors.centerIn: parent
                                    text: "Eject"
                                    color: usbEjM.containsMouse ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: usbEjM
                                    anchors.fill: parent
                                    enabled: !SystemState.usbBusy
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SystemState.ejectUsbDrive(usbRow.modelData.dev, usbRow.modelData.label)
                                }
                            }
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // =========================================================
            // 3. BOTTOM SECTION: 3x4 METRO QUICK ACTIONS GRID
            // =========================================================
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        text: "QUICK ACTIONS"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        font.letterSpacing: 1.0
                        font.weight: Font.DemiBold
                        Layout.fillWidth: true
                    }

                    // Active Game Mode indicator badge (click to turn off if needed)
                    Rectangle {
                        visible: ThemeState.gameModeActive
                        implicitWidth: gmBadgeLbl.implicitWidth + 12
                        implicitHeight: 18
                        radius: 0
                        color: ThemeState.accentColor

                        Text {
                            id: gmBadgeLbl
                            anchors.centerIn: parent
                            text: "GAME MODE"
                            color: "#ffffff"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 9
                            font.letterSpacing: 0.7
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.setGameMode(false, true)
                        }
                    }

                    // Live ThinkPad CPU Temp & Fan RPM readout
                    Text {
                        text: "CPU " + SystemState.cpuTempC + "°C" + (SystemState.cpuFanRpm > 0 ? ("  " + SystemState.cpuFanRpm + " RPM") : "")
                        color: SystemState.cpuTempC >= 80
                            ? ThemeState.dangerColor
                            : (SystemState.cpuTempC >= 65 ? ThemeState.warningColor : ThemeState.textMuted)
                        font.family: ThemeState.fontMono
                        font.pixelSize: 11
                        font.weight: SystemState.cpuTempC >= 65 ? Font.DemiBold : Font.Normal
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 326
                    columns: 3
                    rows: 4
                    columnSpacing: 10
                    rowSpacing: 10
                    uniformCellWidths: true
                    uniformCellHeights: true

                    QuickTile {
                        title: "Wi-Fi"
                        keyFocused: panel.kbFocus === 2
                        subTitle: (panel.wifiEnabled && SystemState.wifiConnected) ? SystemState.wifiSsid : (panel.wifiEnabled ? "On" : "Off")
                        active: panel.wifiEnabled
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><path d="M5 12.55a11 11 0 0 1 14.08 0"/><path d="M8.53 16.11a6 6 0 0 1 6.95 0"/><circle cx="12" cy="19.5" r="1" fill="#ffffff"/></svg>'
                        onClicked: panel.toggleWifiRadio()
                        onRightClicked: ThemeState.toggleWifi()
                    }

                    QuickTile {
                        title: "Bluetooth"
                        keyFocused: panel.kbFocus === 3
                        subTitle: panel.btConnectedLabel.length > 0 ? panel.btConnectedLabel : (panel.btEnabled ? "On" : "Off")
                        active: panel.btEnabled
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><polyline points="6.5 6.5 17.5 17.5 12 23 12 1 17.5 6.5 6.5 17.5"/></svg>'
                        onClicked: panel.toggleBtPower()
                        onRightClicked: ThemeState.toggleBluetooth()
                    }

                    QuickTile {
                        title: "Hotspot"
                        keyFocused: panel.kbFocus === 4
                        subTitle: ThemeState.hotspotBusy ? "Starting..." : (ThemeState.hotspotActive ? ThemeState.hotspotSsid : "Off")
                        active: ThemeState.hotspotActive
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><circle cx="12" cy="12" r="2" fill="#ffffff"/><path d="M16.24 7.76a6 6 0 0 1 0 8.49"/><path d="M7.76 16.24a6 6 0 0 1 0-8.49"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/><path d="M4.93 19.07a10 10 0 0 1 0-14.14"/></svg>'
                        onClicked: ThemeState.toggleHotspot()
                        onRightClicked: ThemeState.toggleHotspotPanel()
                    }

                    QuickTile {
                        title: "Flight mode"
                        keyFocused: panel.kbFocus === 5
                        subTitle: panel.airplaneOn ? "On" : "Off"
                        active: panel.airplaneOn
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><path d="M17.8 19.2 16 11l3.5-3.5C21 6 21.5 4 21 3c-1-.5-3 0-4.5 1.5L13 8 4.8 6.2c-.5-.1-.9.1-1.1.5l-.3.5c-.2.5-.1 1 .3 1.3L9 12l-2 3H4l-1 1 3 2 2 3 1-1v-3l3-2 3.5 5.3c.3.4.8.5 1.3.3l.5-.2c.4-.3.6-.7.5-1.2z"/></svg>'
                        onClicked: panel.toggleAirplane()
                    }

                    QuickTile {
                        title: SystemState.audioMuted ? "Muted" : "Audio"
                        keyFocused: panel.kbFocus === 6
                        subTitle: SystemState.audioMuted ? "Off" : (SystemState.volumePercent + "%")
                        active: !SystemState.audioMuted
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/>' + (SystemState.audioMuted ? '<line x1="16" y1="9" x2="22" y2="15"/><line x1="22" y1="9" x2="16" y2="15"/>' : '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/>') + '</svg>'
                        onClicked: SystemState.toggleMute()
                        onRightClicked: ThemeState.toggleAudio()
                        onWheelMoved: function(dy) {
                            SystemState.stepVolumeBy2(dy);
                        }
                    }

                    QuickTile {
                        title: "Keep awake"
                        keyFocused: panel.kbFocus === 7
                        subTitle: SystemState.manualKeepAwake
                            ? "On"
                            : (SystemState.autoKeepAwake ? ("Auto: " + SystemState.autoKeepAwakeReason) : (SystemState.keepAwake ? "On" : "Off"))
                        active: SystemState.keepAwakeEffective || SystemState.keepAwake
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><path d="M18 8h1a4 4 0 0 1 0 8h-1"/><path d="M2 8h16v9a4 4 0 0 1-4 4H6a4 4 0 0 1-4-4V8z"/><line x1="6" y1="2" x2="6" y2="5"/><line x1="10" y1="2" x2="10" y2="5"/><line x1="14" y1="2" x2="14" y2="5"/></svg>'
                        onClicked: SystemState.toggleKeepAwake()
                    }

                    QuickTile {
                        title: "Power mode"
                        keyFocused: panel.kbFocus === 8
                        subTitle: SystemState.powerProfile === "performance"
                            ? "Performance"
                            : (SystemState.powerProfile === "power-saver" ? "Power Saver" : "Balanced")
                        active: SystemState.powerProfile === "performance" || SystemState.powerProfile === "power-saver"
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"/></svg>'
                        onClicked: SystemState.cyclePowerProfile()
                        onRightClicked: function(gx, gy) {
                            ctxMenu.open(gx, gy, [
                                {
                                    label: (SystemState.powerProfile === "performance" ? "✓ " : "") + "Performance",
                                    action: function() { SystemState.setPowerProfile("performance", true); }
                                },
                                {
                                    label: (SystemState.powerProfile === "balanced" ? "✓ " : "") + "Balanced",
                                    action: function() { SystemState.setPowerProfile("balanced", true); }
                                },
                                {
                                    label: (SystemState.powerProfile === "power-saver" ? "✓ " : "") + "Power Saver",
                                    action: function() { SystemState.setPowerProfile("power-saver", true); }
                                }
                            ]);
                        }
                    }

                    QuickTile {
                        title: "Quiet hours"
                        keyFocused: panel.kbFocus === 9
                        subTitle: ThemeState.dndEnabled ? "On" : "Off"
                        active: ThemeState.dndEnabled
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg>'
                        onClicked: ThemeState.toggleDnd()
                    }

                    QuickTile {
                        title: "Clipboard"
                        keyFocused: panel.kbFocus === 10
                        active: false
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><rect x="8" y="2" width="8" height="4" rx="1"/><path d="M16 4h2a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2h2"/></svg>'
                        onClicked: ThemeState.toggleClipboard()
                        onRightClicked: ThemeState.toggleClipboard()
                    }

                    QuickTile {
                        title: "Connect"
                        keyFocused: panel.kbFocus === 11
                        subTitle: ThemeState.kdeConnectConnected ? (ThemeState.kdeConnectSummary || "Connected") : "Share / Phone"
                        active: ThemeState.kdeConnectConnected
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><rect x="7" y="2" width="10" height="20" rx="1"/><line x1="11" y1="18" x2="13" y2="18"/></svg>'
                        onClicked: ThemeState.toggleKdeConnect()
                        onRightClicked: function(gx, gy) {
                            ctxMenu.open(gx, gy, [
                                {
                                    label: "File Drop",
                                    action: function() { ThemeState.toggleFileShare(); }
                                },
                                {
                                    label: "KDE Connect",
                                    action: function() { ThemeState.toggleKdeConnect(); }
                                }
                            ]);
                        }
                    }

                    QuickTile {
                        title: "Local Ports"
                        keyFocused: panel.kbFocus === 12
                        subTitle: ThemeState.activeDevPortCount > 0 ? (ThemeState.activeDevPortCount + " active") : "Idle"
                        active: ThemeState.activeDevPortCount > 0
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><rect x="3" y="4" width="18" height="6"/><rect x="3" y="14" width="18" height="6"/><line x1="7" y1="7" x2="7.01" y2="7"/><line x1="7" y1="17" x2="7.01" y2="17"/></svg>'
                        onClicked: ThemeState.togglePorts()
                        onRightClicked: ThemeState.togglePorts()
                    }

                    QuickTile {
                        title: "All settings"
                        keyFocused: panel.kbFocus === 13
                        active: false
                        iconSvg: '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 0 1 0 2.83 2 2 0 0 1-2.83 0l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 0 1-2.83 0 2 2 0 0 1 0-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 0 1 0-2.83 2 2 0 0 1 2.83 0l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 0 1 2.83 0 2 2 0 0 1 0 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"/></svg>'
                        onClicked: {
                            ThemeState.closeActionCenter();
                            ThemeState.openTheme();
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
