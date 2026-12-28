import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"
import "../common"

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
    visible: ThemeState.kdeConnectOpen

    WlrLayershell.namespace: "metro-kdeconnect"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    readonly property string mirrorScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/mirror-phone.sh"
    property var devices: []
    property var customIps: []
    property string selfName: ""
    property string localIp: ""
    property bool daemonRunning: true
    property bool scanning: false
    property bool addIpOpen: false
    property string statusMsg: ""


    function applyStatusPayload(rawText) {
        try {
            const parsed = JSON.parse(rawText.trim() || "{}");
            const list = Array.isArray(parsed) ? parsed : (Array.isArray(parsed.devices) ? parsed.devices : []);
            panel.devices = list;
            if (!Array.isArray(parsed)) {
                if (typeof parsed.daemonRunning === "boolean") panel.daemonRunning = parsed.daemonRunning;
                if (typeof parsed.selfName === "string") panel.selfName = parsed.selfName;
                if (typeof parsed.localIp === "string") panel.localIp = parsed.localIp;
                if (Array.isArray(parsed.customIps)) panel.customIps = parsed.customIps;
            }
            let conn = null;
            for (let i = 0; i < list.length; i++) {
                if (list[i].paired && list[i].reachable) {
                    conn = list[i];
                    break;
                }
            }
            if (conn) {
                ThemeState.kdeConnectSummary = conn.name;
                ThemeState.kdeConnectConnected = true;
            } else {
                ThemeState.kdeConnectSummary = "";
                ThemeState.kdeConnectConnected = false;
            }
        } catch (e) {}
    }

    Component.onCompleted: {
        if (visible) {
            refreshDevices(false);
            initialWakeTimer.restart();
        }
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            statusMsg = "";
            addIpOpen = false;
            refreshDevices(false);
            initialWakeTimer.restart();
        }
    }

    // Broadcast discovery automatically right after opening so phones wake up without manual Scan
    Timer {
        id: initialWakeTimer
        interval: 250
        repeat: false
        onTriggered: {
            if (panel.visible) panel.refreshDevices(true);
        }
    }

    // Gentle live poll ONLY while panel is open
    Timer {
        interval: 4500
        running: panel.visible && !panel.scanning && !listProc.running
        repeat: true
        onTriggered: panel.refreshDevices(false)
    }

    Timer {
        id: delayedRefresh
        interval: 1100
        repeat: false
        onTriggered: panel.refreshDevices(false)
    }

    function refreshDevices(doScan) {
        if (listProc.running) return;
        scanning = doScan;
        if (doScan) statusMsg = "Searching nearby devices...";
        listProc.command = [ThemeState.metroCoreBin, "kdeconnect-helper", doScan ? "refresh" : "list"];
        listProc.running = true;
    }

    function runAction(action, devId, toastMsg) {
        Quickshell.execDetached([ThemeState.metroCoreBin, "kdeconnect-helper", action, devId]);
        if (toastMsg) ThemeState.showToast(toastMsg);
        if (action === "share-file" || action === "browse") {
            ThemeState.closeKdeConnect();
            return;
        }
        delayedRefresh.restart();
    }

    function mirrorPhone() {
        ThemeState.closeKdeConnect();
        Quickshell.execDetached([mirrorScriptPath]);
    }

    function addDeviceIp(rawIp) {
        const ip = (rawIp || "").trim();
        if (!ip) return;
        if (!/^\d{1,3}(\.\d{1,3}){3}$/.test(ip)) {
            statusMsg = "Invalid IPv4 address";
            return;
        }
        addIpOpen = false;
        ipField.text = "";
        scanning = true;
        statusMsg = "Connecting to " + ip + "...";
        listProc.command = [ThemeState.metroCoreBin, "kdeconnect-helper", "add-ip", ip];
        listProc.running = true;
    }

    function removeDeviceIp(ip) {
        if (listProc.running) return;
        listProc.command = [ThemeState.metroCoreBin, "kdeconnect-helper", "remove-ip", ip];
        listProc.running = true;
        ThemeState.showToast("Removed IP " + ip);
    }

    function openDeviceMenu(dev, gx, gy) {
        const opts = [];
        if (dev.hasPairingRequest) {
            opts.push({
                label: "Accept",
                action: function() { panel.runAction("accept", dev.id, "Accepted " + dev.name); }
            });
            opts.push({
                label: "Reject",
                danger: true,
                action: function() { panel.runAction("reject", dev.id, "Rejected " + dev.name); }
            });
        } else if (dev.paired && dev.reachable) {
            opts.push({
                label: "Mirror screen",
                action: function() { panel.mirrorPhone(); }
            });
            opts.push({
                label: "Browse files",
                action: function() { panel.runAction("browse", dev.id, "Opening phone storage..."); }
            });
            opts.push({
                label: "Send file",
                action: function() { panel.runAction("share-file", dev.id, ""); }
            });
            opts.push({
                label: "Send clipboard",
                action: function() { panel.runAction("share-clip", dev.id, "Clipboard sent to " + dev.name); }
            });
            opts.push({
                label: "Ping",
                action: function() { panel.runAction("ping", dev.id, "Ping sent to " + dev.name); }
            });
            opts.push({
                label: "Ring device",
                action: function() { panel.runAction("ring", dev.id, "Ringing " + dev.name); }
            });
            opts.push({ separator: true });
            opts.push({
                label: "Unpair",
                danger: true,
                action: function() { panel.runAction("unpair", dev.id, "Unpaired " + dev.name); }
            });
        } else if (dev.paired && !dev.reachable) {
            opts.push({
                label: "Mirror screen",
                action: function() { panel.mirrorPhone(); }
            });
            opts.push({
                label: "Reconnect",
                action: function() { panel.refreshDevices(true); }
            });
            opts.push({ separator: true });
            opts.push({
                label: "Unpair",
                danger: true,
                action: function() { panel.runAction("unpair", dev.id, "Unpaired " + dev.name); }
            });
        } else {
            opts.push({
                label: "Pair",
                action: function() { panel.runAction("pair", dev.id, "Pair request sent to " + dev.name); }
            });
        }
        ctxMenu.open(gx, gy, opts);
    }

    Process {
        id: listProc
        command: [ThemeState.metroCoreBin, "kdeconnect-helper", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                panel.scanning = false;
                panel.statusMsg = "";
                panel.applyStatusPayload(text);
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
        Keys.onEscapePressed: {
            if (ctxMenu.isOpen) {
                ctxMenu.close();
            } else if (panel.addIpOpen) {
                panel.addIpOpen = false;
                rootRect.forceActiveFocus();
            } else {
                ThemeState.closeKdeConnect();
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
            spacing: 14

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
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("chevron-left", backM.containsMouse ? "#ffffff" : ThemeState.text)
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
                    text: "connect"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 30
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // Phone screen mirror button (scrcpy over USB/ADB)
                Rectangle {
                    width: 34
                    height: 32
                    radius: 0
                    color: mirrorBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 17
                        height: 17
                        sourceSize: Qt.size(34, 34)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("mobile-view", mirrorBtnM.containsMouse ? "#ffffff" : ThemeState.text)
                    }

                    MouseArea {
                        id: mirrorBtnM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.mirrorPhone()
                    }
                }

                // Direct IP Connect toggle (bypasses router AP isolation)
                Rectangle {
                    width: 46
                    height: 32
                    radius: 0
                    color: (panel.addIpOpen || addIpM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        anchors.centerIn: parent
                        text: "+ IP"
                        color: (panel.addIpOpen || addIpM.containsMouse) ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: addIpM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            panel.addIpOpen = !panel.addIpOpen;
                            if (panel.addIpOpen) {
                                ipField.text = "";
                                ipFocusTimer.restart();
                            } else {
                                rootRect.forceActiveFocus();
                            }
                        }
                    }
                }

                // Refresh / Scan icon button
                Rectangle {
                    width: 34
                    height: 32
                    radius: 0
                    color: (panel.scanning || scanKcM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(30, 30)
                        source: MetroIcons.glyph("refresh", (panel.scanning || scanKcM.containsMouse) ? "#ffffff" : ThemeState.text)
                    }

                    MouseArea {
                        id: scanKcM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.refreshDevices(true)
                    }
                }

                // Stop kdeconnectd daemon button (reclaims ~60 MB RAM when idle)
                Rectangle {
                    width: 34
                    height: 32
                    radius: 0
                    color: stopKcM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(30, 30)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("power", stopKcM.containsMouse ? "#ffffff" : ThemeState.textMuted)
                    }

                    MouseArea {
                        id: stopKcM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.stopKdeConnectDaemon()
                    }
                }
            }

            Timer {
                id: ipFocusTimer
                interval: 40
                repeat: false
                onTriggered: if (panel.addIpOpen) ipField.forceActiveFocus()
            }

            // Subtle visibility strip (shows this laptop's KDE Connect name & IP)
            RowLayout {
                visible: panel.selfName.length > 0
                Layout.fillWidth: true

                Text {
                    text: panel.selfName
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                }

                Text {
                    visible: panel.localIp.length > 0
                    text: panel.localIp
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontMono
                    font.pixelSize: 11
                }
            }

            // Inline Direct IP input (ONLY when + IP is toggled)
            RowLayout {
                visible: panel.addIpOpen
                Layout.fillWidth: true
                spacing: 8

                TextField {
                    id: ipField
                    Layout.fillWidth: true
                    implicitHeight: 36
                    placeholderText: "Phone IP address"
                    placeholderTextColor: ThemeState.textMuted
                    color: ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                    leftPadding: 12
                    rightPadding: 12
                    background: Rectangle {
                        color: ThemeState.flyoutItemBg
                        border.width: 1
                        border.color: ipField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                    }
                    Keys.onReturnPressed: panel.addDeviceIp(ipField.text)
                    Keys.onEnterPressed: panel.addDeviceIp(ipField.text)
                    Keys.onEscapePressed: {
                        panel.addIpOpen = false;
                        rootRect.forceActiveFocus();
                    }
                }

                Rectangle {
                    width: 58
                    height: 36
                    color: ThemeState.accentColor

                    Text {
                        anchors.centerIn: parent
                        text: "Add"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.addDeviceIp(ipField.text)
                    }
                }
            }

            // Saved Custom IPs (right-click to remove)
            Flow {
                visible: panel.customIps.length > 0
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: panel.customIps

                    Rectangle {
                        id: ipChip
                        required property string modelData
                        width: ipChipTxt.implicitWidth + 18
                        height: 26
                        color: ipChipM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: ipChipTxt
                            anchors.centerIn: parent
                            text: ipChip.modelData
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontMono
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: ipChipM
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(mouse) {
                                const pt = ipChip.mapToItem(rootRect, mouse.x, mouse.y);
                                ctxMenu.open(pt.x, pt.y, [
                                    {
                                        label: "Reconnect",
                                        action: function() { panel.refreshDevices(true); }
                                    },
                                    {
                                        label: "Remove IP",
                                        danger: true,
                                        action: function() { panel.removeDeviceIp(ipChip.modelData); }
                                    }
                                ]);
                            }
                        }
                    }
                }
            }

            Text {
                visible: panel.statusMsg.length > 0
                Layout.fillWidth: true
                text: panel.statusMsg
                color: panel.statusMsg.includes("Invalid") ? "#e51400" : ThemeState.accentColor
                font.family: ThemeState.fontFamily
                font.pixelSize: 12
                elide: Text.ElideRight
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === DEVICES LIST ===
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: devList
                    visible: panel.devices.length > 0
                    anchors.fill: parent
                    clip: true
                    spacing: 8
                    model: panel.devices

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    delegate: Rectangle {
                        id: kcRow
                        required property var modelData
                        readonly property bool onlinePaired: modelData.paired && modelData.reachable
                        width: devList.width
                        height: 56
                        radius: 0
                        color: kcRow.onlinePaired
                            ? ThemeState.accentColor
                            : (devRowM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                        border.width: kcRow.onlinePaired ? 0 : 1
                        border.color: (kcRow.modelData.hasPairingRequest || devRowM.containsMouse)
                            ? ThemeState.accentColor
                            : ThemeState.flyoutSubBorder

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            spacing: 12

                            Image {
                                width: 18
                                height: 18
                                sourceSize: Qt.size(36, 36)
                                source: MetroIcons.glyph("mobile-view", kcRow.onlinePaired ? "#ffffff" : ThemeState.text)
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: kcRow.modelData.name
                                    color: kcRow.onlinePaired ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 14
                                    font.weight: kcRow.onlinePaired ? Font.DemiBold : Font.Medium
                                    elide: Text.ElideRight
                                }

                                Text {
                                    text: {
                                        const d = kcRow.modelData;
                                        if (d.paired && d.reachable) return "Connected";
                                        if (d.hasPairingRequest) return "Pairing request";
                                        if (d.pairRequestedByUs) return "Waiting for approval...";
                                        if (d.reachable) return "Available";
                                        return "Offline";
                                    }
                                    color: kcRow.onlinePaired ? Qt.rgba(1, 1, 1, 0.86) : ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                }
                            }
                        }

                        MouseArea {
                            id: devRowM
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(mouse) {
                                const d = kcRow.modelData;
                                const pt = kcRow.mapToItem(rootRect, mouse.x, mouse.y);
                                if (mouse.button === Qt.RightButton) {
                                    panel.openDeviceMenu(d, pt.x, pt.y);
                                } else {
                                    if (d.hasPairingRequest) {
                                        panel.runAction("accept", d.id, "Accepted " + d.name);
                                    } else if (!d.paired && d.reachable) {
                                        panel.runAction("pair", d.id, "Pair request sent to " + d.name);
                                    } else {
                                        panel.openDeviceMenu(d, pt.x, pt.y);
                                    }
                                }
                            }
                        }
                    }
                }

                Column {
                    visible: panel.devices.length === 0
                    anchors.centerIn: parent
                    spacing: 10

                    Image {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 38
                        height: 38
                        opacity: 0.42
                        sourceSize: Qt.size(76, 76)
                        source: MetroIcons.glyph("mobile-view", ThemeState.textMuted)
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: panel.scanning ? "Searching..." : "No devices found"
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
