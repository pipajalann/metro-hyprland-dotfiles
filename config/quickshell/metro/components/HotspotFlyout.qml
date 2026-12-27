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
    visible: ThemeState.hotspotOpen

    WlrLayershell.namespace: "metro-hotspot"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property bool refreshing: false
    property bool editOpen: false
    property bool qrOpen: false
    property bool showPass: false
    property bool editShowPass: false
    property string qrSvgData: ""
    property string _pendingQrPayload: ""

    property string liveSsid: ""
    property string liveBand: ""
    property int liveChannel: 0
    property string liveIp: "10.42.0.1"
    property string upstreamType: ""
    property string upstreamName: ""
    property var clients: []
    property int selectedIndex: -1

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function eyeSvg(shown, col) {
        if (shown) {
            return panel.svgUri(
                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + col + '" stroke-width="2" stroke-linecap="square">' +
                '<path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94"/>' +
                '<path d="M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19"/>' +
                '<line x1="1" y1="1" x2="23" y2="23"/>' +
                '</svg>'
            );
        }
        return panel.svgUri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + col + '" stroke-width="2" stroke-linecap="square">' +
            '<path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/>' +
            '<circle cx="12" cy="12" r="3"/>' +
            '</svg>'
        );
    }

    function signalSvg(pct, col) {
        const o2 = pct >= 25 ? "1" : "0.24";
        const o3 = pct >= 50 ? "1" : "0.24";
        const o4 = pct >= 75 ? "1" : "0.24";
        return panel.svgUri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + col + '" stroke-width="2" stroke-linecap="square">' +
            '<path d="M1.5 8.5a16 16 0 0 1 21 0" opacity="' + o4 + '"/>' +
            '<path d="M5 12.2a11 11 0 0 1 14 0" opacity="' + o3 + '"/>' +
            '<path d="M8.6 15.8a6 6 0 0 1 6.8 0" opacity="' + o2 + '"/>' +
            '<circle cx="12" cy="19.5" r="1.4" fill="' + col + '" stroke="none"/>' +
            '</svg>'
        );
    }

    function formatBytes(b) {
        const n = Number(b) || 0;
        if (n < 1024) return n + " B";
        if (n < 1024 * 1024) return (n / 1024).toFixed(1) + " KB";
        if (n < 1024 * 1024 * 1024) return (n / (1024 * 1024)).toFixed(1) + " MB";
        return (n / (1024 * 1024 * 1024)).toFixed(2) + " GB";
    }

    function formatDuration(sec) {
        const s = Math.max(0, Math.floor(Number(sec) || 0));
        const h = Math.floor(s / 3600);
        const m = Math.floor((s % 3600) / 60);
        const rem = s % 60;
        if (h > 0) return h + "h " + (m < 10 ? "0" : "") + m + "m";
        if (m > 0) return m + "m " + (rem < 10 ? "0" : "") + rem + "s";
        return rem + "s";
    }

    function clientDisplayName(c) {
        if (!c) return "Device";
        const nm = String(c.name || "").trim();
        if (nm.length > 0) return nm;
        const mac = String(c.mac || "");
        return mac.length >= 5 ? ("Device " + mac.slice(-5).toUpperCase()) : "Connected device";
    }

    function copyText(val, label) {
        const clean = String(val || "").trim();
        if (!clean) return;
        Quickshell.execDetached(["wl-copy", clean]);
        ThemeState.showToast("Copied " + label);
    }

    function refreshInfo() {
        if (infoProc.running) return;
        refreshing = true;
        infoProc.running = true;
    }

    function regenerateQr() {
        const ssid = (ThemeState.hotspotSsid || "").trim();
        const pass = ThemeState.hotspotPassword || "";
        if (!ssid || pass.length < 8) {
            qrSvgData = "";
            return;
        }
        _pendingQrPayload = ssid + "\n" + pass + "\n";
        qrProc.running = false;
        qrProc.running = true;
    }

    function toggleQr() {
        qrOpen = !qrOpen;
        if (qrOpen) {
            editOpen = false;
            regenerateQr();
        }
        rootRect.forceActiveFocus();
    }

    function openEditor() {
        qrOpen = false;
        editOpen = true;
        editShowPass = false;
        ssidField.text = ThemeState.hotspotSsid;
        passField.text = ThemeState.hotspotPassword;
        editFocusTimer.restart();
    }

    function closeEditor() {
        editOpen = false;
        rootRect.forceActiveFocus();
    }

    function saveSettings() {
        const s = ssidField.text.trim();
        const p = passField.text;
        if (s.length === 0 || s.length > 32) {
            ThemeState.showToast("Hotspot name must be 1-32 chars");
            ssidField.forceActiveFocus();
            return;
        }
        if (p.length < 8 || p.length > 63) {
            ThemeState.showToast("Password must be 8-63 chars");
            passField.forceActiveFocus();
            return;
        }
        ThemeState.setHotspotConfig(s, p);
        editOpen = false;
        rootRect.forceActiveFocus();
        if (qrOpen) regenerateQr();
        if (ThemeState.hotspotActive) {
            ThemeState.restartHotspot();
        }
    }

    function ensureClientVisible() {
        if (selectedIndex < 0) return;
        const yTop = selectedIndex * 64;
        const yBot = yTop + 58;
        if (yTop < clientFlick.contentY) {
            clientFlick.contentY = Math.max(0, yTop);
        } else if (yBot > clientFlick.contentY + clientFlick.height) {
            clientFlick.contentY = Math.min(Math.max(0, clientFlick.contentHeight - clientFlick.height), yBot - clientFlick.height);
        }
    }

    Component.onCompleted: {
        if (visible) refreshInfo();
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            editOpen = false;
            qrOpen = false;
            showPass = false;
            selectedIndex = -1;
            refreshInfo();
            rootRect.forceActiveFocus();
        }
    }

    Connections {
        target: ThemeState
        function onHotspotActiveChanged() {
            if (panel.visible) panel.refreshInfo();
        }
        function onHotspotBusyChanged() {
            if (panel.visible && !ThemeState.hotspotBusy) {
                panel.refreshInfo();
                rootRect.forceActiveFocus();
            }
        }
    }

    Timer {
        id: editFocusTimer
        interval: 40
        repeat: false
        onTriggered: if (panel.editOpen) ssidField.forceActiveFocus()
    }

    Timer {
        id: livePollTimer
        interval: 3000
        repeat: true
        running: panel.visible && ThemeState.hotspotActive && !ThemeState.hotspotBusy
        onTriggered: panel.refreshInfo()
    }

    Timer {
        id: kickRefreshTimer
        interval: 900
        repeat: false
        onTriggered: panel.refreshInfo()
    }

    Process {
        id: infoProc
        command: ["bash", ThemeState.hotspotScript, "info"]
        stdout: StdioCollector {
            onStreamFinished: {
                panel.refreshing = false;
                try {
                    const d = JSON.parse((text || "").trim() || "{}");
                    const act = !!d.active;
                    if (!ThemeState.hotspotBusy) {
                        ThemeState.hotspotActive = act;
                    }
                    panel.liveSsid = String(d.ssid || "");
                    panel.liveBand = String(d.band || "");
                    panel.liveChannel = Number(d.channel) || 0;
                    panel.liveIp = String(d.ip || "10.42.0.1");
                    panel.upstreamType = String(d.upstreamType || "");
                    panel.upstreamName = String(d.upstreamName || "");
                    const list = Array.isArray(d.clients) ? d.clients : [];
                    panel.clients = list;
                    if (panel.selectedIndex >= list.length) {
                        panel.selectedIndex = list.length - 1;
                    }
                } catch (e) {}
            }
        }
        onExited: panel.refreshing = false
    }

    Process {
        id: qrProc
        stdinEnabled: true
        command: ["bash", ThemeState.hotspotScript, "qr"]
        onStarted: {
            if (panel._pendingQrPayload.length > 0) {
                const p = panel._pendingQrPayload;
                panel._pendingQrPayload = "";
                qrProc.write(p);
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const uri = (text || "").trim();
                panel.qrSvgData = uri.indexOf("data:image/") === 0 ? uri : "";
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
                } else if (panel.editOpen) {
                    panel.closeEditor();
                } else if (panel.qrOpen) {
                    panel.qrOpen = false;
                } else {
                    ThemeState.closeHotspotPanel();
                }
                return;
            }
            if (panel.editOpen || ctxMenu.isOpen) return;

            if (event.key === Qt.Key_Backspace) {
                event.accepted = true;
                ThemeState.toggleActionCenter();
            } else if (event.key === Qt.Key_Space) {
                event.accepted = true;
                ThemeState.toggleHotspot();
            } else if (event.key === Qt.Key_E) {
                event.accepted = true;
                panel.openEditor();
            } else if (event.key === Qt.Key_Q) {
                event.accepted = true;
                panel.toggleQr();
            } else if (event.key === Qt.Key_R) {
                event.accepted = true;
                panel.refreshInfo();
            } else if (event.key === Qt.Key_Up && panel.clients.length > 0) {
                event.accepted = true;
                panel.selectedIndex = panel.selectedIndex <= 0 ? (panel.clients.length - 1) : (panel.selectedIndex - 1);
                panel.ensureClientVisible();
            } else if (event.key === Qt.Key_Down && panel.clients.length > 0) {
                event.accepted = true;
                panel.selectedIndex = (panel.selectedIndex + 1) % panel.clients.length;
                panel.ensureClientVisible();
            } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && panel.selectedIndex >= 0 && panel.selectedIndex < panel.clients.length) {
                event.accepted = true;
                const c = panel.clients[panel.selectedIndex];
                if (c && c.ip) panel.copyText(c.ip, "IP " + c.ip);
                else if (c && c.mac) panel.copyText(c.mac, "MAC");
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

            // === HEADER (EXACT SAME GRAMMAR AS WI-FI & BLUETOOTH) ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Rectangle {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34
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
                    text: "hotspot"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 30
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // Refresh button (matches Wi-Fi & Bluetooth refresh button)
                Rectangle {
                    visible: ThemeState.hotspotActive
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 32
                    radius: 0
                    color: (panel.refreshing || refM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(30, 30)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            ((panel.refreshing || refM.containsMouse) ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/></svg>'
                        )
                    }

                    MouseArea {
                        id: refM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.refreshInfo()
                    }
                }

                MetroSwitch {
                    checked: ThemeState.hotspotActive
                    busy: ThemeState.hotspotBusy
                    onToggled: ThemeState.toggleHotspot()
                }
            }

            // Busy status banner (same position as Wi-Fi / Bluetooth status banner)
            Text {
                visible: ThemeState.hotspotBusy
                Layout.fillWidth: true
                text: ThemeState.hotspotActive ? "Stopping hotspot..." : "Starting hotspot..."
                color: ThemeState.accentColor
                font.family: ThemeState.fontFamily
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === CONNECTED DEVICES SECTION ===
            RowLayout {
                visible: ThemeState.hotspotActive
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "CONNECTED DEVICES"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.letterSpacing: 1.0
                    font.weight: Font.DemiBold
                    Layout.fillWidth: true
                }

                Text {
                    text: String(panel.clients.length)
                    color: panel.clients.length > 0 ? ThemeState.accentColor : ThemeState.textMuted
                    font.family: ThemeState.fontMono
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                }
            }

            // === CONNECTED DEVICES LIST ===
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Flickable {
                    id: clientFlick
                    anchors.fill: parent
                    flickableDirection: Flickable.VerticalFlick
                    contentWidth: width
                    contentHeight: Math.max(clientCol.height, clientCol.implicitHeight)
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    visible: ThemeState.hotspotActive && panel.clients.length > 0

                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: function(ev) {
                            const maxY = Math.max(0, clientFlick.contentHeight - clientFlick.height);
                            if (maxY <= 0) return;
                            let dy = ev.pixelDelta.y;
                            if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 84.0;
                            clientFlick.contentY = Math.max(0, Math.min(maxY, clientFlick.contentY - dy));
                            ev.accepted = true;
                        }
                    }

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    Column {
                        id: clientCol
                        width: parent.width
                        spacing: 6

                        Repeater {
                            model: panel.clients

                            delegate: Rectangle {
                                id: cCard
                                required property var modelData
                                required property int index
                                readonly property bool kbSelected: panel.selectedIndex === index

                                width: clientCol.width
                                height: 60
                                radius: 0
                                color: (cMouse.containsMouse || cCard.kbSelected)
                                    ? ThemeState.flyoutCardHover
                                    : ThemeState.flyoutItemBg
                                border.width: cCard.kbSelected ? 2 : 0
                                border.color: ThemeState.text

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    spacing: 12

                                    Image {
                                        Layout.preferredWidth: 17
                                        Layout.preferredHeight: 17
                                        sourceSize: Qt.size(34, 34)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            ThemeState.text.toString() +
                                            '" stroke-width="2" stroke-linecap="square">' +
                                            '<rect x="6" y="2" width="12" height="20"/><line x1="11" y1="18" x2="13" y2="18"/>' +
                                            '</svg>'
                                        )
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Text {
                                            Layout.fillWidth: true
                                            text: panel.clientDisplayName(cCard.modelData)
                                            textFormat: Text.PlainText
                                            color: ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 14
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: (cCard.modelData.ip ? (cCard.modelData.ip + "   ") : "") +
                                                  "↓ " + panel.formatBytes(cCard.modelData.downBytes) + "  " +
                                                  "↑ " + panel.formatBytes(cCard.modelData.upBytes) + "   " +
                                                  panel.formatDuration(cCard.modelData.connectedSec)
                                            textFormat: Text.PlainText
                                            color: ThemeState.textMuted
                                            font.family: ThemeState.fontMono
                                            font.pixelSize: 10
                                            elide: Text.ElideRight
                                        }
                                    }

                                    Image {
                                        Layout.preferredWidth: 16
                                        Layout.preferredHeight: 16
                                        sourceSize: Qt.size(32, 32)
                                        source: panel.signalSvg(cCard.modelData.signalPct || 0, ThemeState.text.toString())
                                    }
                                }

                                MouseArea {
                                    id: cMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: function(mouse) {
                                        panel.selectedIndex = cCard.index;
                                        if (mouse.button === Qt.RightButton) {
                                            const pt = mapToItem(rootRect, mouse.x, mouse.y);
                                            const items = [];
                                            if (cCard.modelData.ip) {
                                                items.push({
                                                    label: "Copy IP (" + cCard.modelData.ip + ")",
                                                    action: function() { panel.copyText(cCard.modelData.ip, "IP"); }
                                                });
                                            }
                                            if (cCard.modelData.mac) {
                                                items.push({
                                                    label: "Copy MAC (" + String(cCard.modelData.mac).toUpperCase() + ")",
                                                    action: function() { panel.copyText(String(cCard.modelData.mac).toUpperCase(), "MAC"); }
                                                });
                                            }
                                            items.push({
                                                label: "Copy name",
                                                action: function() { panel.copyText(panel.clientDisplayName(cCard.modelData), "device name"); }
                                            });
                                            if (cCard.modelData.mac) {
                                                items.push({
                                                    label: "Disconnect / Kick",
                                                    action: function() {
                                                        ThemeState.kickHotspotClient(cCard.modelData.mac);
                                                        kickRefreshTimer.restart();
                                                    }
                                                });
                                            }
                                            ctxMenu.open(pt.x, pt.y, items);
                                        } else {
                                            if (cCard.modelData.ip) {
                                                panel.copyText(cCard.modelData.ip, "IP " + cCard.modelData.ip);
                                            } else if (cCard.modelData.mac) {
                                                panel.copyText(String(cCard.modelData.mac).toUpperCase(), "MAC");
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Column {
                    visible: ThemeState.hotspotActive && panel.clients.length === 0
                    anchors.centerIn: parent
                    width: parent.width - 24
                    spacing: 6

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "No devices connected"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 17
                        font.weight: Font.Light
                    }
                }

                Column {
                    visible: !ThemeState.hotspotActive
                    anchors.centerIn: parent
                    width: parent.width - 24
                    spacing: 6

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Hotspot is turned off"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 17
                        font.weight: Font.Light
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === BOTTOM: ACTIVE HOTSPOT TILE (RIGHT ABOVE NETWORK SETTINGS / EDIT MODE) ===
            Rectangle {
                visible: ThemeState.hotspotActive
                Layout.fillWidth: true
                implicitHeight: 62
                radius: 0
                color: ThemeState.accentColor

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 14
                    anchors.rightMargin: 14
                    spacing: 12

                    Image {
                        Layout.preferredWidth: 18
                        Layout.preferredHeight: 18
                        sourceSize: Qt.size(36, 36)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2">' +
                            '<circle cx="12" cy="12" r="2" fill="#ffffff"/>' +
                            '<path d="M16.24 7.76a6 6 0 0 1 0 8.49"/><path d="M7.76 16.24a6 6 0 0 1 0-8.49"/>' +
                            '<path d="M19.07 4.93a10 10 0 0 1 0 14.14"/><path d="M4.93 19.07a10 10 0 0 1 0-14.14"/>' +
                            '</svg>'
                        )
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        Text {
                            Layout.fillWidth: true
                            text: panel.liveSsid || ThemeState.hotspotSsid
                            textFormat: Text.PlainText
                            color: "#ffffff"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Text {
                            Layout.fillWidth: true
                            text: {
                                if (panel.upstreamType && panel.upstreamName) {
                                    return "Sharing " + panel.upstreamType + " (" + panel.upstreamName + ")";
                                }
                                if (panel.upstreamType) return "Sharing " + panel.upstreamType;
                                return "Broadcasting on " + panel.liveIp;
                            }
                            textFormat: Text.PlainText
                            color: Qt.rgba(1, 1, 1, 0.88)
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        visible: panel.liveChannel > 0
                        implicitWidth: bandLbl.implicitWidth + 12
                        implicitHeight: 22
                        radius: 0
                        color: Qt.rgba(0, 0, 0, 0.22)

                        Text {
                            id: bandLbl
                            anchors.centerIn: parent
                            text: (panel.liveBand || "2.4 GHz") + "  CH " + panel.liveChannel
                            color: "#ffffff"
                            font.family: ThemeState.fontMono
                            font.pixelSize: 10
                            font.weight: Font.DemiBold
                        }
                    }
                }
            }

            // === BOTTOM: NETWORK SETTINGS & EDIT MODE ===
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Text {
                        Layout.fillWidth: true
                        text: "NETWORK SETTINGS"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        font.letterSpacing: 1.0
                        font.weight: Font.DemiBold
                    }

                    Text {
                        visible: !panel.editOpen
                        text: "EDIT"
                        color: editBtnM.containsMouse ? ThemeState.accentColor : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        font.letterSpacing: 0.6
                        font.weight: Font.DemiBold

                        MouseArea {
                            id: editBtnM
                            anchors.fill: parent
                            anchors.margins: -4
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.openEditor()
                        }
                    }
                }

                // Compact borderless summary
                ColumnLayout {
                    visible: !panel.editOpen
                    Layout.fillWidth: true
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: "Name"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            Layout.preferredWidth: 64
                        }

                        Text {
                            Layout.fillWidth: true
                            text: ThemeState.hotspotSsid
                            textFormat: Text.PlainText
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.Medium
                            elide: Text.ElideRight
                        }

                        // QR icon toggle (aligned directly above the Password eye icon)
                        Item {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 24

                            Image {
                                anchors.centerIn: parent
                                width: 16
                                height: 16
                                sourceSize: Qt.size(32, 32)
                                source: panel.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    ((qrBtnM.containsMouse || panel.qrOpen) ? ThemeState.accentColor.toString() : ThemeState.textMuted.toString()) +
                                    '" stroke-width="2" stroke-linecap="square">' +
                                    '<rect x="3" y="3" width="7" height="7"/><rect x="14" y="3" width="7" height="7"/><rect x="3" y="14" width="7" height="7"/>' +
                                    '<rect x="14" y="14" width="3" height="3"/><rect x="19" y="14" width="2" height="2"/><rect x="14" y="19" width="2" height="2"/><rect x="18" y="18" width="3" height="3"/>' +
                                    '</svg>'
                                )
                            }

                            MouseArea {
                                id: qrBtnM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.toggleQr()
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            text: "Password"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            Layout.preferredWidth: 64
                        }

                        // Metro square password mask (when hidden) or plain password (when shown)
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 20

                            Row {
                                visible: !panel.showPass
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 5

                                Repeater {
                                    model: Math.min(16, Math.max(8, (ThemeState.hotspotPassword || "").length))
                                    Rectangle {
                                        width: 6
                                        height: 6
                                        radius: 0
                                        color: ThemeState.text
                                    }
                                }
                            }

                            Text {
                                visible: panel.showPass
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: ThemeState.hotspotPassword
                                textFormat: Text.PlainText
                                color: ThemeState.text
                                font.family: ThemeState.fontMono
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }

                        // Eye icon toggle
                        Item {
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 24

                            Image {
                                anchors.centerIn: parent
                                width: 16
                                height: 16
                                sourceSize: Qt.size(32, 32)
                                source: panel.eyeSvg(
                                    panel.showPass,
                                    (peekM.containsMouse || panel.showPass) ? ThemeState.accentColor.toString() : ThemeState.textMuted.toString()
                                )
                            }

                            MouseArea {
                                id: peekM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.showPass = !panel.showPass
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Text {
                            Layout.fillWidth: true
                            text: "Auto-off (10m idle)"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                        }

                        MetroSwitch {
                            checked: ThemeState.hotspotAutoOff
                            busy: ThemeState.hotspotBusy
                            onToggled: ThemeState.setHotspotAutoOff(!ThemeState.hotspotAutoOff)
                        }
                    }
                }

                // Inline editor
                ColumnLayout {
                    visible: panel.editOpen
                    Layout.fillWidth: true
                    spacing: 8

                    TextField {
                        id: ssidField
                        Layout.fillWidth: true
                        implicitHeight: 34
                        placeholderText: "Hotspot name"
                        placeholderTextColor: ThemeState.textMuted
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        leftPadding: 10
                        rightPadding: 10
                        background: Rectangle {
                            radius: 0
                            color: ThemeState.flyoutItemBg
                            border.width: 1
                            border.color: ssidField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                        }
                        Keys.onDownPressed: passField.forceActiveFocus()
                        Keys.onTabPressed: passField.forceActiveFocus()
                        Keys.onReturnPressed: passField.forceActiveFocus()
                        Keys.onEnterPressed: passField.forceActiveFocus()
                        Keys.onEscapePressed: panel.closeEditor()
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        TextField {
                            id: passField
                            Layout.fillWidth: true
                            implicitHeight: 34
                            echoMode: panel.editShowPass ? TextInput.Normal : TextInput.Password
                            passwordCharacter: "\u25AA"
                            placeholderText: "Password (min 8 chars)"
                            placeholderTextColor: ThemeState.textMuted
                            color: ThemeState.text
                            font.family: ThemeState.fontMono
                            font.pixelSize: 12
                            leftPadding: 10
                            rightPadding: 10
                            background: Rectangle {
                                radius: 0
                                color: ThemeState.flyoutItemBg
                                border.width: 1
                                border.color: passField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                            }
                            Keys.onUpPressed: ssidField.forceActiveFocus()
                            Keys.onBacktabPressed: ssidField.forceActiveFocus()
                            Keys.onReturnPressed: panel.saveSettings()
                            Keys.onEnterPressed: panel.saveSettings()
                            Keys.onEscapePressed: panel.closeEditor()
                        }

                        Rectangle {
                            Layout.preferredWidth: 34
                            Layout.preferredHeight: 34
                            radius: 0
                            color: (editPeekM.containsMouse || panel.editShowPass) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                            Image {
                                anchors.centerIn: parent
                                width: 16
                                height: 16
                                sourceSize: Qt.size(32, 32)
                                source: panel.eyeSvg(
                                    panel.editShowPass,
                                    (editPeekM.containsMouse || panel.editShowPass) ? "#ffffff" : ThemeState.text.toString()
                                )
                            }

                            MouseArea {
                                id: editPeekM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.editShowPass = !panel.editShowPass
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Item { Layout.fillWidth: true }

                        Rectangle {
                            Layout.preferredWidth: 72
                            Layout.preferredHeight: 30
                            radius: 0
                            color: ThemeState.accentColor

                            Text {
                                anchors.centerIn: parent
                                text: "Save"
                                color: "#ffffff"
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.saveSettings()
                            }
                        }

                        Rectangle {
                            Layout.preferredWidth: 72
                            Layout.preferredHeight: 30
                            radius: 0
                            color: editCancelM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg

                            Text {
                                anchors.centerIn: parent
                                text: "Cancel"
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: editCancelM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.closeEditor()
                            }
                        }
                    }
                }

                // === EXPANDABLE QR CODE AT THE VERY BOTTOM (BELOW NAME & PASSWORD) ===
                Rectangle {
                    visible: panel.qrOpen && !panel.editOpen
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    implicitHeight: 204
                    radius: 0
                    color: ThemeState.flyoutItemBg

                    Rectangle {
                        anchors.centerIn: parent
                        width: 180
                        height: 180
                        radius: 0
                        color: "#ffffff"

                        Image {
                            anchors.fill: parent
                            anchors.margins: 4
                            source: panel.qrSvgData
                            fillMode: Image.PreserveAspectFit
                            smooth: false
                            visible: panel.qrSvgData.length > 0
                        }

                        Text {
                            visible: panel.qrSvgData.length === 0
                            anchors.centerIn: parent
                            text: "Generating QR..."
                            color: "#333333"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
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
