import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Bluetooth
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
    visible: ThemeState.bluetoothOpen

    WlrLayershell.namespace: "metro-bluetooth"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property bool btEnabled: adapter ? adapter.enabled : false
    readonly property bool btDiscovering: adapter ? adapter.discovering : false
    readonly property string helperScript: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/bt-helper.py"

    property string busyAddress: ""
    property string busyName: ""
    property bool busyIsRepair: false
    property string statusMsg: ""
    property bool statusIsError: false
    property var activeAudioMacs: ({}) // { "41:42:E4:1A:1B:FE": true }
    property bool audioCheckReady: false
    property int selectedIndex: 0
    property double lastManualDisconnectMs: 0

    function hasAnyConnectedDevice() {
        const list = sortedDevices;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].connected && hasVerifiedAudio(list[i])) return true;
        }
        return false;
    }

    function hasAnyPairedDevice() {
        const list = sortedDevices;
        for (let i = 0; i < list.length; i++) {
            if (list[i] && list[i].paired) return true;
        }
        return false;
    }

    function triggerOpenAutoActions() {
        if (!panel.visible || !panel.btEnabled || !panel.adapter) return;
        const alreadyConn = hasAnyConnectedDevice();
        const shouldAutoConnect = !alreadyConn
            && hasAnyPairedDevice()
            && !btConnectProc.running
            && !btAutoConnectProc.running
            && (Date.now() - panel.lastManualDisconnectMs) > 20000;

        if (shouldAutoConnect) {
            // Probe known paired devices BEFORE starting discovery to avoid Intel BT radio paging conflicts
            if (panel.adapter.discovering) panel.adapter.discovering = false;
            autoConnectDelayTimer.restart();
            return;
        }
        // Auto-start fresh scan when opening Bluetooth panel (shorter scan if audio is already connected)
        if (!panel.adapter.discovering && !btConnectProc.running) {
            scanAutoStopTimer.interval = alreadyConn ? 8000 : 18000;
            panel.adapter.discovering = true;
        }
    }

    function activateSelectedDevice() {
        const list = sortedDevices;
        if (!btEnabled || selectedIndex < 0 || selectedIndex >= list.length) return;
        const dev = list[selectedIndex];
        if (!dev) return;
        const devName = dev.name || dev.deviceName || dev.address;
        const isConnecting = dev.state === BluetoothDeviceState.Connecting || dev.pairing || busyAddress === dev.address;
        if (isConnecting || busyAddress.length > 0) return;
        const audioOk = hasVerifiedAudio(dev);
        if (!dev.connected || !audioOk) {
            connectDevice(dev.address, devName, false);
        } else {
            panel.lastManualDisconnectMs = Date.now();
            dev.connected = false;
            ThemeState.showToast("Disconnected " + devName);
        }
    }

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function refreshAudioSinks() {
        if (!audioSinksProc.running) audioSinksProc.running = true;
    }

    function isAudioDevice(dev) {
        if (!dev) return false;
        const ic = String(dev.icon || "").toLowerCase();
        return ic.indexOf("audio-") === 0 || ic.indexOf("headset") >= 0 || ic.indexOf("headphone") >= 0;
    }

    function hasVerifiedAudio(dev) {
        if (!dev || !dev.connected) return false;
        if (!isAudioDevice(dev)) return true;
        if (!audioCheckReady) return true;
        const addr = String(dev.address || "").toUpperCase();
        return !!activeAudioMacs[addr];
    }

    function deviceBatteryPct(dev) {
        if (!dev || !dev.batteryAvailable) return -1;
        const raw = Number(dev.battery);
        if (isNaN(raw) || raw < 0) return -1;
        const pct = (raw > 0 && raw <= 1.0) ? Math.round(raw * 100) : Math.round(raw);
        return (pct >= 0 && pct <= 100) ? pct : -1;
    }

    // Auto-stop discovery after 18s so Intel BT/Wi-Fi combo radio never stutters audio
    Timer {
        id: scanAutoStopTimer
        interval: 18000
        repeat: false
        onTriggered: {
            if (panel.adapter && panel.adapter.discovering) {
                panel.adapter.discovering = false;
            }
        }
    }

    onBtDiscoveringChanged: {
        if (btDiscovering) scanAutoStopTimer.restart();
        else scanAutoStopTimer.stop();
    }

    onBtEnabledChanged: {
        if (btEnabled && panel.visible) {
            openAutoTimer.restart();
        }
    }

    Timer {
        id: openAutoTimer
        interval: 250
        repeat: false
        onTriggered: panel.triggerOpenAutoActions()
    }

    Timer {
        id: autoConnectDelayTimer
        interval: 250
        repeat: false
        onTriggered: {
            if (!panel.visible || !panel.btEnabled || btConnectProc.running || btAutoConnectProc.running) return;
            if (panel.hasAnyConnectedDevice() || !panel.hasAnyPairedDevice()) return;
            if ((Date.now() - panel.lastManualDisconnectMs) <= 20000) return;
            panel.statusIsError = false;
            panel.statusMsg = "Checking known devices...";
            btAutoConnectProc.outJson = "";
            btAutoConnectProc.running = true;
        }
    }

    Process {
        id: btAutoConnectProc
        command: ["python3", panel.helperScript, "auto-connect"]
        property string outJson: ""
        stdout: StdioCollector {
            onStreamFinished: {
                btAutoConnectProc.outJson = (text || "").trim();
            }
        }
        onExited: function() {
            let parsed = null;
            try {
                const lines = btAutoConnectProc.outJson.split("\n");
                parsed = JSON.parse(lines[lines.length - 1] || "{}");
            } catch (e) {}
            btAutoConnectProc.outJson = "";
            if (parsed && parsed.ok && !parsed.alreadyConnected && parsed.name) {
                if (panel.adapter && panel.adapter.discovering) {
                    panel.adapter.discovering = false;
                }
                panel.refreshAudioSinks();
                const okMsg = "Connected to " + parsed.name;
                panel.setTransientStatus(okMsg, false);
                ThemeState.showToast(okMsg);
            } else {
                if (!btConnectProc.running && panel.statusMsg === "Checking known devices...") {
                    panel.statusMsg = "";
                }
                // Nothing known responded -> immediately start scanning for nearby devices while flyout is open
                if (panel.visible && panel.btEnabled && panel.adapter && !panel.adapter.discovering && !btConnectProc.running) {
                    scanAutoStopTimer.interval = 18000;
                    panel.adapter.discovering = true;
                }
            }
        }
    }

    Timer {
        id: btStatusTimer
        interval: 5500
        repeat: false
        onTriggered: {
            if (!btConnectProc.running) {
                panel.statusMsg = "";
                panel.statusIsError = false;
            }
        }
    }

    Timer {
        id: audioPollTimer
        interval: 2200
        running: panel.visible && panel.btEnabled
        repeat: true
        triggeredOnStart: true
        onTriggered: panel.refreshAudioSinks()
    }

    function setTransientStatus(msg, isErr) {
        statusMsg = msg;
        statusIsError = !!isErr;
        if (msg.length > 0) btStatusTimer.restart();
        else btStatusTimer.stop();
    }

    Process {
        id: audioSinksProc
        command: ["pactl", "list", "sinks", "short"]
        stdout: StdioCollector {
            onStreamFinished: {
                const map = {};
                const lines = (text || "").split("\n");
                const re = /bluez_[^.\s]*\.([0-9A-Fa-f]{2}_[0-9A-Fa-f]{2}_[0-9A-Fa-f]{2}_[0-9A-Fa-f]{2}_[0-9A-Fa-f]{2}_[0-9A-Fa-f]{2})/g;
                for (let i = 0; i < lines.length; i++) {
                    let m;
                    while ((m = re.exec(lines[i])) !== null) {
                        const mac = m[1].replace(/_/g, ":").toUpperCase();
                        map[mac] = true;
                    }
                }
                panel.activeAudioMacs = map;
                panel.audioCheckReady = true;
            }
        }
    }

    Process {
        id: btConnectProc
        property string outJson: ""
        property bool streamDone: false
        property bool exitDone: false
        property int lastExitCode: 1

        function finalizeIfReady() {
            if (!streamDone || !exitDone) return;
            streamDone = false;
            exitDone = false;
            const exitCode = lastExitCode;
            const devName = panel.busyName;
            panel.busyAddress = "";
            panel.busyName = "";
            panel.busyIsRepair = false;
            let parsedMsg = "";
            try {
                const lines = btConnectProc.outJson.split("\n");
                const last = lines[lines.length - 1] || "{}";
                const parsed = JSON.parse(last);
                if (parsed && parsed.message) parsedMsg = String(parsed.message);
            } catch (e) {}
            btConnectProc.outJson = "";
            panel.refreshAudioSinks();

            if (exitCode === 0) {
                const okMsg = "Connected to " + devName;
                panel.setTransientStatus(okMsg, false);
                ThemeState.showToast(okMsg);
            } else {
                const errMsg = parsedMsg.length > 0 ? parsedMsg : ("Failed to connect to " + devName);
                panel.setTransientStatus(errMsg, true);
                ThemeState.showToast(errMsg);
            }
        }

        stdout: StdioCollector {
            onStreamFinished: {
                btConnectProc.outJson = (text || "").trim();
                btConnectProc.streamDone = true;
                btConnectProc.finalizeIfReady();
            }
        }
        onExited: function(exitCode) {
            btConnectProc.lastExitCode = exitCode;
            btConnectProc.exitDone = true;
            btConnectProc.finalizeIfReady();
        }
    }

    function connectDevice(addr, name, forceRepair) {
        if (btConnectProc.running) return;
        autoConnectDelayTimer.stop();
        if (btAutoConnectProc.running) btAutoConnectProc.running = false;
        if (adapter && adapter.discovering) adapter.discovering = false;
        busyAddress = addr;
        busyName = name;
        busyIsRepair = !!forceRepair;
        btStatusTimer.stop();
        statusIsError = false;
        statusMsg = (forceRepair ? "Re-pairing " : "Connecting to ") + name + "...";
        const args = ["python3", panel.helperScript, "connect", addr];
        if (forceRepair) args.push("--repair");
        btConnectProc.outJson = "";
        btConnectProc.streamDone = false;
        btConnectProc.exitDone = false;
        btConnectProc.command = args;
        btConnectProc.running = true;
    }

    function openDeviceMenu(dev, devName, gx, gy) {
        const opts = [];
        const zombieAudio = dev.connected && !panel.hasVerifiedAudio(dev);
        if (dev.connected) {
            if (zombieAudio) {
                opts.push({
                    label: "Attach Audio (A2DP)",
                    action: function() {
                        panel.connectDevice(dev.address, devName, false);
                    }
                });
            }
            opts.push({
                label: "Disconnect",
                action: function() {
                    panel.lastManualDisconnectMs = Date.now();
                    autoConnectDelayTimer.stop();
                    if (btAutoConnectProc.running) btAutoConnectProc.running = false;
                    dev.disconnect();
                    ThemeState.showToast("Disconnecting " + devName);
                }
            });
            opts.push({
                label: "Re-pair",
                action: function() {
                    panel.connectDevice(dev.address, devName, true);
                }
            });
            opts.push({ separator: true });
            opts.push({
                label: "Forget",
                danger: true,
                action: function() {
                    dev.forget();
                    ThemeState.showToast("Forgot " + devName);
                }
            });
        } else if (dev.paired) {
            opts.push({
                label: "Connect",
                action: function() {
                    panel.connectDevice(dev.address, devName, false);
                }
            });
            opts.push({
                label: "Re-pair",
                action: function() {
                    panel.connectDevice(dev.address, devName, true);
                }
            });
            opts.push({ separator: true });
            opts.push({
                label: "Forget",
                danger: true,
                action: function() {
                    dev.forget();
                    ThemeState.showToast("Forgot " + devName);
                }
            });
        } else {
            opts.push({
                label: "Pair & Connect",
                action: function() {
                    panel.connectDevice(dev.address, devName, false);
                }
            });
        }
        ctxMenu.open(gx, gy, opts);
    }

    readonly property var sortedDevices: {
        const list = Bluetooth.devices ? Bluetooth.devices.values : [];
        if (!list) return [];
        const arr = [];
        for (let i = 0; i < list.length; i++) {
            const d = list[i];
            if (!d) continue;
            const label = (d.name || d.deviceName || "").trim();
            if (!d.paired && !d.connected && (!label || label === d.address)) continue;
            arr.push(d);
        }
        arr.sort(function(a, b) {
            if (a.connected !== b.connected) return a.connected ? -1 : 1;
            if (a.paired !== b.paired) return a.paired ? -1 : 1;
            const na = (a.name || a.deviceName || a.address || "").toLowerCase();
            const nb = (b.name || b.deviceName || b.address || "").toLowerCase();
            return na.localeCompare(nb);
        });
        return arr;
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            selectedIndex = 0;
            refreshAudioSinks();
            if (!btConnectProc.running) {
                statusMsg = "";
                statusIsError = false;
            }
            openAutoTimer.restart();
        } else {
            openAutoTimer.stop();
            autoConnectDelayTimer.stop();
            if (adapter && adapter.discovering) {
                adapter.discovering = false;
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
                if (ctxMenu.isOpen) ctxMenu.close();
                else ThemeState.closeBluetooth();
                return;
            }
            if (ctxMenu.isOpen) return;
            const total = panel.btEnabled ? panel.sortedDevices.length : 0;
            if (event.key === Qt.Key_Up && total > 0) {
                event.accepted = true;
                panel.selectedIndex = (panel.selectedIndex - 1 + total) % total;
                btList.positionViewAtIndex(panel.selectedIndex, ListView.Contain);
            } else if (event.key === Qt.Key_Down && total > 0) {
                event.accepted = true;
                panel.selectedIndex = (panel.selectedIndex + 1) % total;
                btList.positionViewAtIndex(panel.selectedIndex, ListView.Contain);
            } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) && total > 0) {
                event.accepted = true;
                panel.activateSelectedDevice();
            } else if (event.key === Qt.Key_R && panel.adapter && panel.btEnabled) {
                event.accepted = true;
                panel.adapter.discovering = !panel.adapter.discovering;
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
                    text: "bluetooth"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 30
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // Scan / Stop discovery icon button
                Rectangle {
                    visible: panel.btEnabled
                    width: 34
                    height: 32
                    radius: 0
                    color: (panel.btDiscovering || scanBtM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            ((panel.btDiscovering || scanBtM.containsMouse) ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/></svg>'
                        )
                    }

                    MouseArea {
                        id: scanBtM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (panel.adapter) {
                                panel.adapter.discovering = !panel.adapter.discovering;
                            }
                        }
                    }
                }

                MetroSwitch {
                    checked: panel.btEnabled
                    onToggled: {
                        if (panel.adapter) {
                            panel.adapter.enabled = !panel.adapter.enabled;
                        }
                    }
                }
            }

            // Status Banner (wraps cleanly so actionable tips are never cut off)
            Text {
                visible: panel.btEnabled && (panel.statusMsg.length > 0 || panel.btDiscovering)
                Layout.fillWidth: true
                text: panel.statusMsg.length > 0 ? panel.statusMsg : "Searching nearby devices..."
                color: panel.statusIsError ? "#e51400" : ThemeState.accentColor
                font.family: ThemeState.fontFamily
                font.pixelSize: 12
                wrapMode: Text.WordWrap
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === DEVICE LIST (CLEAN ROWS + BATTERY + HONEST AUDIO STATUS + RIGHT-CLICK MENU) ===
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: btList
                    visible: panel.btEnabled && panel.sortedDevices.length > 0
                    anchors.fill: parent
                    clip: true
                    spacing: 6
                    model: panel.sortedDevices

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    delegate: Rectangle {
                        id: devRow
                        required property var modelData
                        required property int index
                        readonly property string devName: devRow.modelData.name || devRow.modelData.deviceName || devRow.modelData.address
                        readonly property bool isConnecting: devRow.modelData.state === BluetoothDeviceState.Connecting
                            || devRow.modelData.pairing
                            || panel.busyAddress === devRow.modelData.address
                        readonly property bool audioOk: panel.hasVerifiedAudio(devRow.modelData)
                        readonly property bool fullyConnected: devRow.modelData.connected && audioOk && !isConnecting
                        readonly property bool zombieConnected: devRow.modelData.connected && !audioOk && !isConnecting
                        readonly property int batPct: panel.deviceBatteryPct(devRow.modelData)
                        readonly property bool kbSelected: panel.selectedIndex === index

                        width: btList.width
                        height: 56
                        radius: 0
                        color: devRow.fullyConnected
                            ? ThemeState.accentColor
                            : ((devMouse.containsMouse || devRow.kbSelected) ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                        border.width: devRow.kbSelected ? 2 : (devRow.fullyConnected ? 0 : 1)
                        border.color: devRow.kbSelected
                            ? ThemeState.text
                            : (devRow.zombieConnected
                                ? "#f0a30a"
                                : (devMouse.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder))

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            spacing: 12

                            Image {
                                width: 17
                                height: 17
                                sourceSize: Qt.size(17, 17)
                                source: panel.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (devRow.fullyConnected ? '#ffffff' : (devRow.zombieConnected ? '#f0a30a' : ThemeState.text.toString())) +
                                    '" stroke-width="2"><polyline points="6.5 6.5 17.5 17.5 12 23 12 1 17.5 6.5 6.5 17.5"/></svg>'
                                )
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: devRow.devName
                                    color: devRow.fullyConnected ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 14
                                    font.weight: devRow.fullyConnected ? Font.DemiBold : Font.Medium
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: {
                                        if (devRow.isConnecting) {
                                            return (panel.busyIsRepair && panel.busyAddress === devRow.modelData.address)
                                                ? "Re-pairing..."
                                                : "Connecting...";
                                        }
                                        if (devRow.zombieConnected) {
                                            return "Connected (No Audio — click to fix)";
                                        }
                                        if (devRow.fullyConnected) {
                                            return panel.isAudioDevice(devRow.modelData) ? "Connected  Audio active" : "Connected";
                                        }
                                        return devRow.modelData.paired ? "Paired" : "Available";
                                    }
                                    color: devRow.fullyConnected
                                        ? Qt.rgba(1, 1, 1, 0.88)
                                        : (devRow.zombieConnected ? "#f0a30a" : ThemeState.textMuted)
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                }
                            }

                            // Device Battery Percentage Badge (e.g. K12 reports 70%)
                            Rectangle {
                                visible: devRow.modelData.connected && devRow.batPct >= 0
                                implicitWidth: batTxt.implicitWidth + 12
                                implicitHeight: 22
                                radius: 0
                                color: devRow.fullyConnected
                                    ? Qt.rgba(0, 0, 0, 0.22)
                                    : ThemeState.flyoutCardBg
                                border.width: devRow.fullyConnected ? 0 : 1
                                border.color: ThemeState.flyoutSubBorder

                                Text {
                                    id: batTxt
                                    anchors.centerIn: parent
                                    text: devRow.batPct + "%"
                                    color: devRow.fullyConnected
                                        ? "#ffffff"
                                        : (devRow.batPct <= 20 ? "#e51400" : ThemeState.text)
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }
                            }
                        }

                        MouseArea {
                            id: devMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(mouse) {
                                const pt = devRow.mapToItem(rootRect, mouse.x, mouse.y);
                                if (mouse.button === Qt.RightButton) {
                                    panel.openDeviceMenu(devRow.modelData, devRow.devName, pt.x, pt.y);
                                    return;
                                }
                                // Allow left-click both when disconnected AND when stuck in zombie-ACL (No Audio) state!
                                if ((!devRow.modelData.connected || devRow.zombieConnected) && !devRow.isConnecting && panel.busyAddress.length === 0) {
                                    panel.connectDevice(devRow.modelData.address, devRow.devName, false);
                                }
                            }
                        }
                    }
                }

                Text {
                    visible: !panel.btEnabled || panel.sortedDevices.length === 0
                    anchors.centerIn: parent
                    text: !panel.adapter
                        ? "No Bluetooth adapter"
                        : (!panel.btEnabled
                            ? "Bluetooth is turned off"
                            : (panel.btDiscovering ? "Searching..." : "No devices found"))
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontLight
                    font.pixelSize: 17
                    font.weight: Font.Light
                }
            }
        }

        MetroContextMenu {
            id: ctxMenu
        }
    }
}
