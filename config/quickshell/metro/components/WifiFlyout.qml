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
    visible: ThemeState.wifiOpen

    WlrLayershell.namespace: "metro-wifi"
    WlrLayershell.layer: WlrLayer.Overlay
    // Static Exclusive focus so clicking inline password inputs NEVER drops HyprlandFocusGrab
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property bool wifiEnabled: true
    property bool scanning: false
    property bool busy: false
    property string statusMsg: ""
    property bool statusIsError: false
    property var networks: []
    property var savedNames: ({})
    property string expandedSsid: ""
    property string connectingSsid: ""
    property bool connectingManual: false
    property int selectedIndex: 0

    function activateSelectedWifi() {
        if (!wifiEnabled || busy || manualOpen) return;
        const n = networks.length;
        if (selectedIndex === n) {
            openManualForm();
            return;
        }
        if (selectedIndex < 0 || selectedIndex >= n) return;
        const net = networks[selectedIndex];
        if (!net || net.inUse) return;
        const isSaved = !!savedNames[net.ssid];
        if (isSaved || !net.secured) {
            expandedSsid = "";
            connectTo(net.ssid, "", false, net.secured ? "wpa" : "open");
        } else {
            manualOpen = false;
            expandedSsid = net.ssid;
        }
    }

    function ensureWifiRowVisible() {
        const yTop = selectedIndex * 60;
        const yBot = yTop + 54;
        if (yTop < wifiFlick.contentY) {
            wifiFlick.contentY = Math.max(0, yTop);
        } else if (yBot > wifiFlick.contentY + wifiFlick.height) {
            wifiFlick.contentY = Math.min(Math.max(0, wifiFlick.contentHeight - wifiFlick.height), yBot - wifiFlick.height);
        }
    }

    // Manual / Hidden Wi-Fi form state
    property bool manualOpen: false
    property string manualSecurity: "wpa" // "wpa" | "open"
    property bool manualShowPass: false

    // Pending payload piped safely over stdin to metro-core wifi-connect
    property string _pendingPayload: ""

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function wifiSignalSvg(sig, col) {
        const o2 = sig >= 25 ? "1" : "0.24";
        const o3 = sig >= 50 ? "1" : "0.24";
        const o4 = sig >= 75 ? "1" : "0.24";
        return panel.svgUri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + col + '" stroke-width="2" stroke-linecap="square">' +
            '<path d="M1.5 8.5a16 16 0 0 1 21 0" opacity="' + o4 + '"/>' +
            '<path d="M5 12.2a11 11 0 0 1 14 0" opacity="' + o3 + '"/>' +
            '<path d="M8.6 15.8a6 6 0 0 1 6.8 0" opacity="' + o2 + '"/>' +
            '<circle cx="12" cy="19.5" r="1.4" fill="' + col + '" stroke="none"/>' +
            '</svg>'
        );
    }

    Component.onCompleted: {
        if (visible) refreshAll(true);
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            expandedSsid = "";
            manualOpen = false;
            selectedIndex = 0;
            statusMsg = "";
            statusIsError = false;
            // Show cached networks instantly while kicking off a fresh live rescan
            refreshAll(false);
            openRescanTimer.restart();
        } else {
            openRescanTimer.stop();
            radioOnRescanTimer.stop();
        }
    }

    Timer {
        id: openRescanTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (panel.visible && panel.wifiEnabled && !panel.busy) {
                panel.refreshAll(true);
            }
        }
    }

    Timer {
        id: autoRescanTimer
        interval: 12000
        running: panel.visible && panel.wifiEnabled && !panel.busy && !panel.scanning && !panel.manualOpen && panel.expandedSsid.length === 0
        repeat: true
        onTriggered: panel.refreshAll(true)
    }

    Timer {
        id: radioOnRescanTimer
        interval: 900
        repeat: false
        onTriggered: {
            if (panel.visible && panel.wifiEnabled && !panel.busy) {
                panel.refreshAll(true);
            }
        }
    }

    function openManualForm() {
        if (!wifiEnabled || busy) return;
        expandedSsid = "";
        manualOpen = true;
        manualSecurity = "wpa";
        manualShowPass = false;
        manualSsidField.text = "";
        manualPassField.text = "";
        wifiFlick.contentY = 0;
        manualFocusTimer.restart();
    }

    function closeManualForm() {
        manualOpen = false;
        manualSsidField.text = "";
        manualPassField.text = "";
        rootRect.forceActiveFocus();
    }

    function submitManualConnect() {
        const ssid = manualSsidField.text.trim();
        if (busy || ssid.length === 0) return;
        const isSaved = !!savedNames[ssid];
        const pw = manualSecurity === "open" ? "" : manualPassField.text;
        if (manualSecurity !== "open" && pw.length === 0 && !isSaved) {
            setTransientStatus("Enter network security key", true);
            manualPassField.forceActiveFocus();
            return;
        }
        if (manualSecurity !== "open" && pw.length > 0 && pw.length < 8) {
            setTransientStatus("Wi-Fi password must be at least 8 characters", true);
            manualPassField.forceActiveFocus();
            return;
        }
        connectTo(ssid, pw, true, manualSecurity);
    }

    Timer {
        id: manualFocusTimer
        interval: 45
        repeat: false
        onTriggered: {
            if (panel.manualOpen) {
                manualSsidField.forceActiveFocus();
            }
        }
    }

    function refreshAll(rescan) {
        if (!radioCheckProc.running) radioCheckProc.running = true;
        if (!savedProc.running) savedProc.running = true;
        if (rescan) {
            if (!rescanProc.running) {
                scanning = true;
                statusIsError = false;
                statusMsg = "Searching networks...";
                rescanProc.running = true;
            }
        } else {
            if (!listProc.running) {
                scanning = true;
                listProc.running = true;
            }
        }
    }

    function parseWifiList(raw) {
        // Freeze list rebuilds while user is typing an inline password so input never resets
        if (panel.expandedSsid.length > 0 && panel.networks.length > 0) {
            return;
        }
        const lines = raw.split("\n");
        const map = {};
        for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (!line) continue;
            const inUse = line.startsWith("*");
            const firstColon = line.indexOf(":");
            if (firstColon < 0) continue;
            const rest = line.substring(firstColon + 1);
            const lastColon = rest.lastIndexOf(":");
            if (lastColon < 0) continue;
            const security = rest.substring(lastColon + 1).trim();
            const beforeSec = rest.substring(0, lastColon);
            const sigColon = beforeSec.lastIndexOf(":");
            if (sigColon < 0) continue;
            const signal = parseInt(beforeSec.substring(sigColon + 1), 10) || 0;
            const ssid = beforeSec.substring(0, sigColon).replace(/\\:/g, ":").trim();
            if (!ssid) continue;

            if (!map[ssid]) {
                map[ssid] = {
                    ssid: ssid,
                    inUse: inUse,
                    signal: signal,
                    secured: security.length > 0 && security !== "--",
                    security: security
                };
            } else {
                if (inUse) map[ssid].inUse = true;
                if (signal > map[ssid].signal) map[ssid].signal = signal;
            }
        }
        const arr = Object.values(map);
        arr.sort(function(a, b) {
            if (a.inUse !== b.inUse) return a.inUse ? -1 : 1;
            const sa = !!panel.savedNames[a.ssid];
            const sb = !!panel.savedNames[b.ssid];
            if (sa !== sb) return sa ? -1 : 1;
            return b.signal - a.signal;
        });
        networks = arr;
    }

    function connectTo(ssid, password, isHidden, secMode) {
        if (busy || !ssid) return;
        busy = true;
        connectingSsid = ssid;
        connectingManual = !!isHidden;
        wifiStatusTimer.stop();
        statusIsError = false;
        statusMsg = (isHidden ? "Probing & connecting to " : "Connecting to ") + ssid + "...";
        _pendingPayload = JSON.stringify({
            ssid: ssid,
            password: password || "",
            security: secMode || "wpa",
            hidden: !!isHidden
        }) + "\n";
        connectProc.outJson = "";
        connectProc.streamDone = false;
        connectProc.exitDone = false;
        connectProc.command = [ThemeState.metroCoreBin, "wifi-connect"];
        connectProc.running = true;
    }

    function disconnectActive(ssid) {
        if (busy) return;
        busy = true;
        expandedSsid = "";
        statusIsError = false;
        statusMsg = "Disconnecting...";
        disconnectProc.command = ["sh", "-c", "nmcli connection down id \"$1\" 2>/dev/null || { WIF=$(for d in /sys/class/net/*/wireless; do [ -e \"$d\" ] && basename \"$(dirname \"$d\")\" && break; done); [ -n \"$WIF\" ] && nmcli device disconnect \"$WIF\"; }", "sh", ssid];
        disconnectProc.running = true;
    }

    function forgetNetwork(ssid) {
        if (busy || !ssid) return;
        busy = true;
        if (expandedSsid === ssid) expandedSsid = "";
        statusIsError = false;
        statusMsg = "Forgetting " + ssid + "...";
        forgetProc.targetSsid = ssid;
        forgetProc.command = ["nmcli", "connection", "delete", "id", ssid];
        forgetProc.running = true;
    }

    function toggleRadio() {
        if (busy) return;
        const next = wifiEnabled ? "off" : "on";
        busy = true;
        expandedSsid = "";
        manualOpen = false;
        statusIsError = false;
        statusMsg = next === "on" ? "Turning Wi-Fi on..." : "Turning Wi-Fi off...";
        radioToggleProc.turningOn = (next === "on");
        radioToggleProc.command = ["nmcli", "radio", "wifi", next];
        radioToggleProc.running = true;
    }

    function openNetworkMenu(net, isSaved, gx, gy) {
        const opts = [];
        if (net.inUse) {
            opts.push({
                label: "Disconnect",
                action: function() { panel.disconnectActive(net.ssid); }
            });
            opts.push({
                label: "Forget",
                danger: true,
                action: function() { panel.forgetNetwork(net.ssid); }
            });
        } else if (isSaved) {
            opts.push({
                label: "Connect",
                action: function() {
                    panel.expandedSsid = "";
                    panel.connectTo(net.ssid, "", false, net.secured ? "wpa" : "open");
                }
            });
            opts.push({
                label: "Forget",
                danger: true,
                action: function() { panel.forgetNetwork(net.ssid); }
            });
        } else {
            opts.push({
                label: "Connect",
                action: function() {
                    if (!net.secured) {
                        panel.expandedSsid = "";
                        panel.connectTo(net.ssid, "", false, "open");
                    } else {
                        panel.manualOpen = false;
                        panel.expandedSsid = net.ssid;
                    }
                }
            });
        }
        ctxMenu.open(gx, gy, opts);
    }

    Process {
        id: radioCheckProc
        command: ["nmcli", "radio", "wifi"]
        stdout: StdioCollector {
            onStreamFinished: {
                panel.wifiEnabled = text.trim() === "enabled";
            }
        }
    }

    Process {
        id: savedProc
        command: ["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"]
        stdout: StdioCollector {
            onStreamFinished: {
                const map = {};
                const lines = text.split("\n");
                for (let i = 0; i < lines.length; i++) {
                    const idx = lines[i].lastIndexOf(":");
                    if (idx > 0 && lines[i].substring(idx + 1).trim() === "802-11-wireless") {
                        map[lines[i].substring(0, idx).replace(/\\:/g, ":")] = true;
                    }
                }
                panel.savedNames = map;
            }
        }
    }

    Process {
        id: listProc
        command: ["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "dev", "wifi", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                panel.scanning = false;
                panel.parseWifiList(text);
                if (!panel.busy && !panel.statusIsError) panel.statusMsg = "";
            }
        }
    }

    Process {
        id: rescanProc
        command: ["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL,SECURITY", "dev", "wifi", "list", "--rescan", "yes"]
        stdout: StdioCollector {
            onStreamFinished: {
                panel.scanning = false;
                panel.parseWifiList(text);
                if (!panel.busy && !panel.statusIsError) panel.statusMsg = "";
            }
        }
    }

    Timer {
        id: wifiStatusTimer
        interval: 4500
        repeat: false
        onTriggered: {
            if (!panel.busy && !panel.scanning) {
                panel.statusMsg = "";
                panel.statusIsError = false;
            }
        }
    }

    function setTransientStatus(msg, isErr) {
        statusMsg = msg;
        statusIsError = !!isErr;
        if (msg.length > 0) wifiStatusTimer.restart();
        else wifiStatusTimer.stop();
    }

    Process {
        id: connectProc
        stdinEnabled: true
        property string outJson: ""
        property bool streamDone: false
        property bool exitDone: false
        property int lastExitCode: 1

        function finalizeIfReady() {
            if (!streamDone || !exitDone) return;
            streamDone = false;
            exitDone = false;
            const exitCode = lastExitCode;
            panel.busy = false;
            const target = panel.connectingSsid;
            const wasManual = panel.connectingManual;
            panel.connectingSsid = "";
            panel.connectingManual = false;

            let parsedMsg = "";
            let needPw = true;
            try {
                const lines = connectProc.outJson.split("\n");
                const last = lines[lines.length - 1] || "{}";
                const parsed = JSON.parse(last);
                if (parsed && parsed.message) parsedMsg = String(parsed.message);
                if (parsed && typeof parsed.needPassword === "boolean") needPw = parsed.needPassword;
            } catch (e) {}
            connectProc.outJson = "";

            if (exitCode === 0) {
                panel.expandedSsid = "";
                if (wasManual) {
                    panel.manualOpen = false;
                    manualSsidField.text = "";
                    manualPassField.text = "";
                }
                const okMsg = parsedMsg.length > 0 ? parsedMsg : ("Connected to " + target);
                panel.setTransientStatus(okMsg, false);
                ThemeState.showToast(okMsg);
                panel.refreshAll(false);
            } else {
                const errMsg = parsedMsg.length > 0 ? parsedMsg : "Incorrect password or connection failed";
                panel.setTransientStatus(errMsg, true);
                ThemeState.showToast(errMsg);
                if (wasManual) {
                    panel.manualOpen = true;
                    if (needPw && panel.manualSecurity !== "open") {
                        manualPassField.forceActiveFocus();
                    } else {
                        manualSsidField.forceActiveFocus();
                    }
                } else if (needPw) {
                    panel.expandedSsid = target;
                }
                panel.refreshAll(false);
            }
        }

        onStarted: {
            if (panel._pendingPayload.length > 0) {
                const payload = panel._pendingPayload;
                panel._pendingPayload = "";
                connectProc.write(payload);
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                connectProc.outJson = (text || "").trim();
                connectProc.streamDone = true;
                connectProc.finalizeIfReady();
            }
        }
        stderr: StdioCollector {}
        onExited: function(exitCode) {
            connectProc.lastExitCode = exitCode;
            connectProc.exitDone = true;
            connectProc.finalizeIfReady();
        }
    }

    Process {
        id: disconnectProc
        onExited: function() {
            panel.busy = false;
            panel.setTransientStatus("Disconnected", false);
            ThemeState.showToast("Wi-Fi disconnected");
            panel.refreshAll(false);
        }
    }

    Process {
        id: forgetProc
        property string targetSsid: ""
        onExited: function() {
            panel.busy = false;
            const nextSaved = Object.assign({}, panel.savedNames);
            delete nextSaved[forgetProc.targetSsid];
            panel.savedNames = nextSaved;
            panel.setTransientStatus("Removed " + forgetProc.targetSsid, false);
            ThemeState.showToast("Forgot " + forgetProc.targetSsid);
            panel.refreshAll(false);
        }
    }

    Process {
        id: radioToggleProc
        property bool turningOn: false
        onExited: function() {
            panel.busy = false;
            panel.refreshAll(false);
            if (turningOn) {
                radioOnRescanTimer.restart();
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
                } else if (panel.manualOpen) {
                    panel.closeManualForm();
                } else if (panel.expandedSsid.length > 0) {
                    panel.expandedSsid = "";
                    rootRect.forceActiveFocus();
                } else {
                    ThemeState.closeWifi();
                }
                return;
            }
            if (panel.manualOpen || panel.expandedSsid.length > 0 || ctxMenu.isOpen) return;
            const total = panel.wifiEnabled ? (panel.networks.length + 1) : 0;
            if (event.key === Qt.Key_Up && total > 0) {
                event.accepted = true;
                panel.selectedIndex = (panel.selectedIndex - 1 + total) % total;
                panel.ensureWifiRowVisible();
            } else if (event.key === Qt.Key_Down && total > 0) {
                event.accepted = true;
                panel.selectedIndex = (panel.selectedIndex + 1) % total;
                panel.ensureWifiRowVisible();
            } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) && total > 0) {
                event.accepted = true;
                panel.activateSelectedWifi();
            } else if (event.key === Qt.Key_Backspace) {
                event.accepted = true;
                ThemeState.toggleActionCenter();
            } else if (event.key === Qt.Key_R && panel.wifiEnabled && !panel.busy) {
                event.accepted = true;
                panel.refreshAll(true);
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
                spacing: 10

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
                    text: "wi-fi"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 30
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // `+` Manual / Hidden Network button
                Rectangle {
                    visible: panel.wifiEnabled
                    width: 34
                    height: 32
                    radius: 0
                    color: (panel.manualOpen || addWifiM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            ((panel.manualOpen || addWifiM.containsMouse) ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>'
                        )
                    }

                    MouseArea {
                        id: addWifiM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (panel.manualOpen) panel.closeManualForm();
                            else panel.openManualForm();
                        }
                    }
                }

                // Refresh icon button
                Rectangle {
                    visible: panel.wifiEnabled
                    width: 34
                    height: 32
                    radius: 0
                    color: (panel.scanning || scanM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            ((panel.scanning || scanM.containsMouse) ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/></svg>'
                        )
                    }

                    MouseArea {
                        id: scanM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.refreshAll(true)
                    }
                }

                // Radio ON/OFF switch
                MetroSwitch {
                    checked: panel.wifiEnabled
                    busy: panel.busy
                    onToggled: panel.toggleRadio()
                }
            }

            // Status Banner (wraps cleanly for long SSIDs / tips)
            Text {
                visible: panel.statusMsg.length > 0
                Layout.fillWidth: true
                text: panel.statusMsg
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

            // === NETWORK LIST + MANUAL / HIDDEN NETWORK ENTRY ===
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Flickable {
                    id: wifiFlick
                    visible: panel.wifiEnabled
                    anchors.fill: parent
                    clip: true
                    flickableDirection: Flickable.VerticalFlick
                    contentWidth: width
                    contentHeight: Math.max(netCol.height, netCol.implicitHeight)
                    boundsBehavior: Flickable.StopAtBounds

                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: function(ev) {
                            const maxY = Math.max(0, wifiFlick.contentHeight - wifiFlick.height);
                            if (maxY <= 0) return;
                            let dy = ev.pixelDelta.y;
                            if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 90.0;
                            wifiFlick.contentY = Math.max(0, Math.min(maxY, wifiFlick.contentY - dy));
                            ev.accepted = true;
                        }
                    }

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    Column {
                        id: netCol
                        width: wifiFlick.width
                        spacing: 6

                        // === MANUAL / HIDDEN WI-FI FORM CARD (EXPANDED AT TOP WHEN ACTIVE) ===
                        Rectangle {
                            id: manualCard
                            visible: panel.manualOpen
                            width: netCol.width
                            height: manualInner.implicitHeight + 28
                            radius: 0
                            color: ThemeState.flyoutListBg
                            border.width: 1
                            border.color: ThemeState.accentColor

                            ColumnLayout {
                                id: manualInner
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 14
                                spacing: 10

                                Text {
                                    text: "Hidden or manual network"
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                }

                                // SSID input
                                TextField {
                                    id: manualSsidField
                                    Layout.fillWidth: true
                                    implicitHeight: 36
                                    placeholderText: "Network name (SSID)"
                                    placeholderTextColor: ThemeState.textMuted
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 13
                                    leftPadding: 11
                                    rightPadding: 11
                                    KeyNavigation.tab: panel.manualSecurity === "open" ? manualSsidField : manualPassField
                                    background: Rectangle {
                                        color: ThemeState.flyoutItemBg
                                        border.width: 1
                                        border.color: manualSsidField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                                        radius: 0
                                    }
                                    Keys.onDownPressed: {
                                        if (panel.manualSecurity !== "open") manualPassField.forceActiveFocus();
                                    }
                                    Keys.onReturnPressed: {
                                        if (panel.manualSecurity === "open" || !!panel.savedNames[manualSsidField.text.trim()]) {
                                            panel.submitManualConnect();
                                        } else {
                                            manualPassField.forceActiveFocus();
                                        }
                                    }
                                    Keys.onEnterPressed: {
                                        if (panel.manualSecurity === "open" || !!panel.savedNames[manualSsidField.text.trim()]) {
                                            panel.submitManualConnect();
                                        } else {
                                            manualPassField.forceActiveFocus();
                                        }
                                    }
                                    Keys.onEscapePressed: panel.closeManualForm()
                                }

                                // Security mode selector: WPA2 / WPA3 vs Open
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    Text {
                                        text: "Security"
                                        color: ThemeState.textMuted
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 12
                                        Layout.fillWidth: true
                                    }

                                    Rectangle {
                                        width: 96
                                        height: 28
                                        radius: 0
                                        color: panel.manualSecurity === "wpa"
                                            ? ThemeState.accentColor
                                            : (secWpaM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                                        Text {
                                            anchors.centerIn: parent
                                            text: "WPA2 / WPA3"
                                            color: panel.manualSecurity === "wpa" ? "#ffffff" : ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 11
                                            font.weight: panel.manualSecurity === "wpa" ? Font.DemiBold : Font.Normal
                                        }

                                        MouseArea {
                                            id: secWpaM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                panel.manualSecurity = "wpa";
                                                manualPassField.forceActiveFocus();
                                            }
                                        }
                                    }

                                    Rectangle {
                                        width: 68
                                        height: 28
                                        radius: 0
                                        color: panel.manualSecurity === "open"
                                            ? ThemeState.accentColor
                                            : (secOpenM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Open"
                                            color: panel.manualSecurity === "open" ? "#ffffff" : ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 11
                                            font.weight: panel.manualSecurity === "open" ? Font.DemiBold : Font.Normal
                                        }

                                        MouseArea {
                                            id: secOpenM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                panel.manualSecurity = "open";
                                                manualSsidField.forceActiveFocus();
                                            }
                                        }
                                    }
                                }

                                // Password input (visible when WPA2/WPA3 selected)
                                Item {
                                    visible: panel.manualSecurity !== "open"
                                    Layout.fillWidth: true
                                    implicitHeight: 36

                                    TextField {
                                        id: manualPassField
                                        anchors.fill: parent
                                        echoMode: panel.manualShowPass ? TextInput.Normal : TextInput.Password
                                        placeholderText: !!panel.savedNames[manualSsidField.text.trim()]
                                            ? "Saved key (or type new password)"
                                            : "Enter network security key"
                                        placeholderTextColor: ThemeState.textMuted
                                        color: ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        leftPadding: 11
                                        rightPadding: 36
                                        KeyNavigation.tab: manualSsidField
                                        background: Rectangle {
                                            color: ThemeState.flyoutItemBg
                                            border.width: 1
                                            border.color: manualPassField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                                            radius: 0
                                        }
                                        Keys.onUpPressed: manualSsidField.forceActiveFocus()
                                        Keys.onReturnPressed: panel.submitManualConnect()
                                        Keys.onEnterPressed: panel.submitManualConnect()
                                        Keys.onEscapePressed: panel.closeManualForm()
                                    }

                                    Rectangle {
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.rightMargin: 3
                                        width: 30
                                        height: 30
                                        radius: 0
                                        color: manEyeM.containsMouse ? ThemeState.flyoutCardHover : "transparent"

                                        Image {
                                            anchors.centerIn: parent
                                            width: 15
                                            height: 15
                                            sourceSize: Qt.size(15, 15)
                                            source: panel.svgUri(
                                                panel.manualShowPass
                                                    ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + ThemeState.accentColor.toString() + '" stroke-width="2"><path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19m-6.72-1.07a3 3 0 1 1-4.24-4.24"/><line x1="1" y1="1" x2="23" y2="23"/></svg>'
                                                    : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + ThemeState.textMuted.toString() + '" stroke-width="2"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>'
                                            )
                                        }

                                        MouseArea {
                                            id: manEyeM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                panel.manualShowPass = !panel.manualShowPass;
                                                manualPassField.forceActiveFocus();
                                            }
                                        }
                                    }
                                }

                                // Connect & Cancel actions
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Item { Layout.fillWidth: true }

                                    Rectangle {
                                        readonly property bool canSubmit: !panel.busy
                                            && manualSsidField.text.trim().length > 0
                                            && (panel.manualSecurity === "open"
                                                || manualPassField.text.length > 0
                                                || !!panel.savedNames[manualSsidField.text.trim()])
                                        width: 86
                                        height: 30
                                        radius: 0
                                        opacity: canSubmit ? 1.0 : 0.5
                                        color: ThemeState.accentColor

                                        Text {
                                            anchors.centerIn: parent
                                            text: (panel.busy && panel.connectingManual) ? "..." : "Connect"
                                            color: "#ffffff"
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 12
                                            font.weight: Font.DemiBold
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: parent.canSubmit
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: panel.submitManualConnect()
                                        }
                                    }

                                    Rectangle {
                                        width: 74
                                        height: 30
                                        radius: 0
                                        color: manCancelM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Cancel"
                                            color: ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 12
                                        }

                                        MouseArea {
                                            id: manCancelM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: panel.closeManualForm()
                                        }
                                    }
                                }
                            }
                        }

                        // === SCANNED NETWORKS ===
                        Repeater {
                            model: panel.wifiEnabled ? panel.networks : []

                            Rectangle {
                                id: netCard
                                required property var modelData
                                required property int index
                                readonly property bool isSaved: !!panel.savedNames[modelData.ssid]
                                readonly property bool isExpanded: panel.expandedSsid === modelData.ssid && !modelData.inUse
                                readonly property bool isConnectingThis: panel.busy && !panel.connectingManual && panel.connectingSsid === modelData.ssid
                                readonly property bool kbSelected: !panel.manualOpen && panel.expandedSsid.length === 0 && panel.selectedIndex === index
                                property bool showPass: false

                                width: netCol.width
                                height: isExpanded ? (54 + passSection.implicitHeight + 16) : 54
                                radius: 0
                                color: netCard.modelData.inUse
                                    ? ThemeState.accentColor
                                    : (netCard.isExpanded
                                        ? ThemeState.flyoutListBg
                                        : ((headerMouse.containsMouse || netCard.kbSelected) ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg))
                                border.width: netCard.kbSelected ? 2 : (netCard.modelData.inUse ? 0 : 1)
                                border.color: netCard.kbSelected
                                    ? ThemeState.text
                                    : ((netCard.isExpanded || headerMouse.containsMouse)
                                        ? ThemeState.accentColor
                                        : ThemeState.flyoutSubBorder)

                                Behavior on height {
                                    NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                                }

                                onIsExpandedChanged: {
                                    if (isExpanded) {
                                        showPass = false;
                                        inlinePassField.text = "";
                                        inlineFocusTimer.restart();
                                    }
                                }

                                Timer {
                                    id: inlineFocusTimer
                                    interval: 45
                                    repeat: false
                                    onTriggered: {
                                        if (netCard.isExpanded) {
                                            inlinePassField.forceActiveFocus();
                                        }
                                    }
                                }

                                // Top Row (Icon + SSID/Status + Lock indicator)
                                Item {
                                    id: headerItem
                                    anchors.top: parent.top
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 54

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 14
                                        anchors.rightMargin: 14
                                        spacing: 12

                                        Image {
                                            width: 18
                                            height: 18
                                            sourceSize: Qt.size(18, 18)
                                            source: panel.wifiSignalSvg(
                                                netCard.modelData.signal,
                                                netCard.modelData.inUse ? "#ffffff" : ThemeState.text.toString()
                                            )
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 2

                                            Text {
                                                Layout.fillWidth: true
                                                text: netCard.modelData.ssid
                                                color: netCard.modelData.inUse ? "#ffffff" : ThemeState.text
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 14
                                                font.weight: (netCard.modelData.inUse || netCard.isExpanded) ? Font.DemiBold : Font.Medium
                                                elide: Text.ElideRight
                                            }

                                            Text {
                                                text: netCard.isConnectingThis
                                                    ? "Connecting..."
                                                    : (netCard.modelData.inUse
                                                        ? (netCard.modelData.secured ? "Connected, secured" : "Connected, open")
                                                        : (netCard.isSaved
                                                            ? "Saved"
                                                            : (netCard.modelData.secured ? "Secured" : "Open")))
                                                color: netCard.modelData.inUse ? Qt.rgba(1, 1, 1, 0.86) : ThemeState.textMuted
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 11
                                            }
                                        }

                                        // Subtle padlock icon for secured unconnected networks
                                        Image {
                                            visible: netCard.modelData.secured && !netCard.modelData.inUse
                                            width: 13
                                            height: 13
                                            opacity: 0.72
                                            sourceSize: Qt.size(13, 13)
                                            source: panel.svgUri(
                                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                                ThemeState.textMuted.toString() +
                                                '" stroke-width="2"><rect x="3" y="11" width="18" height="11"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>'
                                            )
                                        }
                                    }

                                    MouseArea {
                                        id: headerMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: function(mouse) {
                                            const pt = headerItem.mapToItem(rootRect, mouse.x, mouse.y);
                                            if (mouse.button === Qt.RightButton) {
                                                panel.openNetworkMenu(netCard.modelData, netCard.isSaved, pt.x, pt.y);
                                                return;
                                            }
                                            if (panel.busy) return;
                                            if (netCard.modelData.inUse) {
                                                return;
                                            }
                                            if (netCard.isSaved || !netCard.modelData.secured) {
                                                panel.expandedSsid = "";
                                                panel.connectTo(netCard.modelData.ssid, "", false, netCard.modelData.secured ? "wpa" : "open");
                                            } else {
                                                if (netCard.isExpanded) {
                                                    panel.expandedSsid = "";
                                                    rootRect.forceActiveFocus();
                                                } else {
                                                    panel.manualOpen = false;
                                                    panel.expandedSsid = netCard.modelData.ssid;
                                                }
                                            }
                                        }
                                    }
                                }

                                // Windows 11 Inline Password Section
                                ColumnLayout {
                                    id: passSection
                                    visible: netCard.isExpanded
                                    anchors.top: headerItem.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 14
                                    anchors.rightMargin: 14
                                    spacing: 10

                                    Item {
                                        Layout.fillWidth: true
                                        implicitHeight: 36

                                        TextField {
                                            id: inlinePassField
                                            anchors.fill: parent
                                            echoMode: netCard.showPass ? TextInput.Normal : TextInput.Password
                                            placeholderText: "Enter network security key"
                                            placeholderTextColor: ThemeState.textMuted
                                            color: ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 13
                                            leftPadding: 11
                                            rightPadding: 36
                                            background: Rectangle {
                                                color: ThemeState.flyoutItemBg
                                                border.width: 1
                                                border.color: inlinePassField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                                                radius: 0
                                            }
                                            Keys.onDownPressed: {
                                        if (panel.manualSecurity !== "open") manualPassField.forceActiveFocus();
                                    }
                                    Keys.onReturnPressed: {
                                                if (inlinePassField.text.length > 0) {
                                                    panel.connectTo(netCard.modelData.ssid, inlinePassField.text, false, "wpa");
                                                }
                                            }
                                            Keys.onEnterPressed: {
                                                if (inlinePassField.text.length > 0) {
                                                    panel.connectTo(netCard.modelData.ssid, inlinePassField.text, false, "wpa");
                                                }
                                            }
                                            Keys.onEscapePressed: {
                                                panel.expandedSsid = "";
                                                rootRect.forceActiveFocus();
                                            }
                                        }

                                        Rectangle {
                                            anchors.right: parent.right
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.rightMargin: 3
                                            width: 30
                                            height: 30
                                            radius: 0
                                            color: eyeM.containsMouse ? ThemeState.flyoutCardHover : "transparent"

                                            Image {
                                                anchors.centerIn: parent
                                                width: 15
                                                height: 15
                                                sourceSize: Qt.size(15, 15)
                                                source: panel.svgUri(
                                                    netCard.showPass
                                                        ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + ThemeState.accentColor.toString() + '" stroke-width="2"><path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19m-6.72-1.07a3 3 0 1 1-4.24-4.24"/><line x1="1" y1="1" x2="23" y2="23"/></svg>'
                                                        : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + ThemeState.textMuted.toString() + '" stroke-width="2"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/></svg>'
                                                )
                                            }

                                            MouseArea {
                                                id: eyeM
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    netCard.showPass = !netCard.showPass;
                                                    inlinePassField.forceActiveFocus();
                                                }
                                            }
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Item { Layout.fillWidth: true }

                                        Rectangle {
                                            width: 82
                                            height: 30
                                            radius: 0
                                            opacity: (panel.busy || inlinePassField.text.length === 0) ? 0.5 : 1.0
                                            color: ThemeState.accentColor

                                            Text {
                                                anchors.centerIn: parent
                                                text: netCard.isConnectingThis ? "..." : "Next"
                                                color: "#ffffff"
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 12
                                                font.weight: Font.DemiBold
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                enabled: !panel.busy && inlinePassField.text.length > 0
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: panel.connectTo(netCard.modelData.ssid, inlinePassField.text, false, "wpa")
                                            }
                                        }

                                        Rectangle {
                                            width: 74
                                            height: 30
                                            radius: 0
                                            color: cancelInlineM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg

                                            Text {
                                                anchors.centerIn: parent
                                                text: "Cancel"
                                                color: ThemeState.text
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 12
                                            }

                                            MouseArea {
                                                id: cancelInlineM
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: {
                                                    panel.expandedSsid = "";
                                                    rootRect.forceActiveFocus();
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // === WINDOWS 11 STYLE "HIDDEN NETWORK" ENTRY AT BOTTOM OF LIST ===
                        Rectangle {
                            readonly property bool kbSelected: !panel.manualOpen && panel.expandedSsid.length === 0 && panel.selectedIndex === panel.networks.length
                            visible: panel.wifiEnabled && !panel.manualOpen
                            width: netCol.width
                            height: 54
                            radius: 0
                            color: (hiddenRowM.containsMouse || kbSelected) ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg
                            border.width: kbSelected ? 2 : 1
                            border.color: kbSelected ? ThemeState.text : (hiddenRowM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder)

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
                                        ThemeState.text.toString() +
                                        '" stroke-width="2" stroke-linecap="square"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>'
                                    )
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 2

                                    Text {
                                        Layout.fillWidth: true
                                        text: "Hidden Network"
                                        color: ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 14
                                        font.weight: Font.Medium
                                    }

                                    Text {
                                        text: "Enter SSID & security manually"
                                        color: ThemeState.textMuted
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 11
                                    }
                                }
                            }

                            MouseArea {
                                id: hiddenRowM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.openManualForm()
                            }
                        }
                    }
                }

                Column {
                    visible: !panel.wifiEnabled
                    anchors.centerIn: parent
                    spacing: 10

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "Wi-Fi is turned off"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 17
                        font.weight: Font.Light
                    }
                }
            }
        }

        MetroContextMenu {
            id: ctxMenu
        }
    }
}
