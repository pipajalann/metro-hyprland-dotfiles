import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Bluetooth
import "../../services"
import "../common"

PanelWindow {
    id: panel

    anchors {
        top: true
        bottom: true
        left: ThemeState.taskbarOnLeft
        right: !ThemeState.taskbarOnLeft
    }
    margins.top: 0
    margins.bottom: 0
    margins.left: 0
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
        else if (t === 7) { if (openSub) ThemeState.toggleNotifications(); else ThemeState.toggleDnd(); }
        else if (t === 8) {
            if (ThemeState.showTouchKeyboard) {
                if (openSub) ThemeState.toggleClipboard();
                else ThemeState.toggleOsk();
            } else {
                ThemeState.toggleClipboard();
            }
        }
        else if (t === 9) ThemeState.toggleConnect();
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
            ThemeState.refreshCompanionStatus();
        }
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            kbFocus = 2;
            refreshState();
            ThemeState.checkHotspot();
            ThemeState.refreshCompanionStatus();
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
        property string glyphName: ""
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
            anchors.topMargin: 10
            anchors.leftMargin: 11
            width: 20
            height: 20
            sourceSize: Qt.size(40, 40)
            fillMode: Image.PreserveAspectFit
            smooth: true
            source: qtRoot.glyphName.length > 0
                ? MetroIcons.glyph(qtRoot.glyphName, qtRoot.fgHex)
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
            x: panel.visible ? 0 : (ThemeState.taskbarOnLeft ? -24 : 24)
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
            x: ThemeState.taskbarOnLeft ? (parent.width - 1) : 0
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
            // 1. TOP SECTION: CLEAN METRO CLOCK & DATE (TAP TO OPEN NOTIFICATIONS)
            // =========================================================
            Item {
                Layout.fillWidth: true
                implicitHeight: clockDateCol.implicitHeight

                ColumnLayout {
                    id: clockDateCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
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

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ThemeState.toggleNotifications()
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
                                            const g = muted ? "volume-mute" : (vol >= 50 ? "volume-up" : "volume-down");
                                            return MetroIcons.glyph(g, col);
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
                                        source: MetroIcons.glyph("sun", ThemeState.text)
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
                                        source: MetroIcons.glyph("moon", ThemeState.nightLightEnabled ? ThemeState.hiAccent : ThemeState.text)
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
                            sourceSize: Qt.size(40, 40)
                            source: MetroIcons.glyph("music", ThemeState.accentColor)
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
                                width: 15
                                height: 15
                                sourceSize: Qt.size(30, 30)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                source: MetroIcons.glyph("prev", ThemeState.text)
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
                                width: 15
                                height: 15
                                sourceSize: Qt.size(30, 30)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                source: MetroIcons.glyph(
                                    SystemState.isPlaying ? "pause" : "play",
                                    (SystemState.isPlaying || playM.containsMouse) ? ThemeState.hiAccentText : ThemeState.text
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
                                width: 15
                                height: 15
                                sourceSize: Qt.size(30, 30)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                source: MetroIcons.glyph("next", ThemeState.text)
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
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                sourceSize: Qt.size(32, 32)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                source: MetroIcons.glyph("usb", ThemeState.hiAccent)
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
                        glyphName: panel.wifiEnabled ? "wifi" : "wifi-off"
                        onClicked: panel.toggleWifiRadio()
                        onRightClicked: ThemeState.toggleWifi()
                    }

                    QuickTile {
                        title: "Bluetooth"
                        keyFocused: panel.kbFocus === 3
                        subTitle: panel.btConnectedLabel.length > 0 ? panel.btConnectedLabel : (panel.btEnabled ? "On" : "Off")
                        active: panel.btEnabled
                        glyphName: "bluetooth"
                        onClicked: panel.toggleBtPower()
                        onRightClicked: ThemeState.toggleBluetooth()
                    }

                    QuickTile {
                        title: "Hotspot"
                        keyFocused: panel.kbFocus === 4
                        subTitle: ThemeState.hotspotBusy ? "Starting..." : (ThemeState.hotspotActive ? ThemeState.hotspotSsid : "Off")
                        active: ThemeState.hotspotActive
                        glyphName: "hotspot"
                        onClicked: ThemeState.toggleHotspot()
                        onRightClicked: ThemeState.toggleHotspotPanel()
                    }

                    QuickTile {
                        title: "Flight mode"
                        keyFocused: panel.kbFocus === 5
                        subTitle: panel.airplaneOn ? "On" : "Off"
                        active: panel.airplaneOn
                        glyphName: "airplane"
                        onClicked: panel.toggleAirplane()
                    }

                    QuickTile {
                        title: SystemState.audioMuted ? "Muted" : "Audio"
                        keyFocused: panel.kbFocus === 6
                        subTitle: SystemState.audioMuted ? "Off" : (SystemState.volumePercent + "%")
                        active: !SystemState.audioMuted
                        glyphName: SystemState.audioMuted ? "volume-mute" : (SystemState.volumePercent >= 50 ? "volume-up" : "volume-down")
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
                        glyphName: "coffee"
                        onClicked: SystemState.toggleKeepAwake()
                    }

                    QuickTile {
                        title: "Power mode"
                        keyFocused: panel.kbFocus === 8
                        subTitle: SystemState.powerProfile === "performance"
                            ? "Performance"
                            : (SystemState.powerProfile === "power-saver" ? "Power Saver" : "Balanced")
                        active: SystemState.powerProfile === "performance" || SystemState.powerProfile === "power-saver"
                        glyphName: "flash"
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
                        glyphName: "notifications-paused"
                        onClicked: ThemeState.toggleDnd()
                        onRightClicked: ThemeState.toggleNotifications()
                    }

                    QuickTile {
                        title: ThemeState.showTouchKeyboard ? "Keyboard" : "Clipboard"
                        keyFocused: panel.kbFocus === 10
                        subTitle: ThemeState.showTouchKeyboard ? (ThemeState.oskOpen ? "Open" : "Touch") : ""
                        active: ThemeState.showTouchKeyboard ? ThemeState.oskOpen : false
                        glyphName: ThemeState.showTouchKeyboard ? "keyboard" : "clipboard"
                        onClicked: {
                            if (ThemeState.showTouchKeyboard) ThemeState.toggleOsk();
                            else ThemeState.toggleClipboard();
                        }
                        onRightClicked: function(gx, gy) {
                            if (ThemeState.showTouchKeyboard) {
                                ctxMenu.open(gx, gy, [
                                    {
                                        label: "Open Clipboard",
                                        action: function() { ThemeState.toggleClipboard(); }
                                    },
                                    {
                                        label: "Disable Keyboard button",
                                        action: function() { ThemeState.setTouchKeyboardEnabled(false); }
                                    }
                                ]);
                            } else if (ThemeState.touchscreenEnabled) {
                                ctxMenu.open(gx, gy, [
                                    {
                                        label: "Open Clipboard",
                                        action: function() { ThemeState.toggleClipboard(); }
                                    },
                                    {
                                        label: "Enable Keyboard button",
                                        action: function() { ThemeState.setTouchKeyboardEnabled(true); }
                                    }
                                ]);
                            } else {
                                ThemeState.toggleClipboard();
                            }
                        }
                    }

                    QuickTile {
                        title: "Connect"
                        keyFocused: panel.kbFocus === 11
                        subTitle: ThemeState.companionRunning ? "Phone Ready" : "Phone / Share"
                        active: ThemeState.companionRunning
                        glyphName: "mobile-view"
                        onClicked: ThemeState.toggleConnect()
                        onRightClicked: function(gx, gy) {
                            ctxMenu.open(gx, gy, [
                                {
                                    label: "Metro Companion",
                                    action: function() { ThemeState.toggleConnect(); }
                                },
                                {
                                    label: "File Drop QR",
                                    action: function() { ThemeState.toggleFileShare(); }
                                }
                            ]);
                        }
                    }

                    QuickTile {
                        title: "Local Ports"
                        keyFocused: panel.kbFocus === 12
                        subTitle: ThemeState.activeDevPortCount > 0 ? (ThemeState.activeDevPortCount + " active") : "Idle"
                        active: ThemeState.activeDevPortCount > 0
                        glyphName: "ports"
                        onClicked: ThemeState.togglePorts()
                        onRightClicked: ThemeState.togglePorts()
                    }

                    QuickTile {
                        title: "All settings"
                        keyFocused: panel.kbFocus === 13
                        active: false
                        glyphName: "settings"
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

        FlyoutMouseNav {}
    }
}
