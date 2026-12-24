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
    implicitWidth: 404
    color: "transparent"
    visible: ThemeState.portsOpen

    WlrLayershell.namespace: "metro-ports"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    readonly property string scriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/ports-helper.py"
    property var allPorts: []
    property int devCount: 0
    property int totalCount: 0
    property string activeFilter: "dev" // "dev" | "all"
    property bool loading: false

    readonly property var visiblePorts: {
        const src = panel.allPorts || [];
        if (panel.activeFilter === "all") return src;
        return src.filter(function(p) { return p && p.isDev; });
    }

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function refreshPorts() {
        if (listProc.running) return;
        loading = true;
        listProc.running = true;
    }

    function openPort(item) {
        if (!item) return;
        if (item.isHttp && item.url) {
            Quickshell.execDetached(["python3", scriptPath, "open", item.url]);
            ThemeState.showToast("Opening " + item.url);
            ThemeState.closePorts();
        } else {
            copyText("localhost:" + item.port, "Copied localhost:" + item.port);
        }
    }

    function copyText(val, toastMsg) {
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", String(val)]);
        if (toastMsg) ThemeState.showToast(toastMsg);
    }

    function stopProcess(item) {
        if (!item || !item.canKill || item.pid <= 1) return;
        killProc.targetLabel = item.label + " (:" + item.port + ")";
        killProc.command = ["python3", scriptPath, "kill", String(item.pid)];
        killProc.running = true;
    }

    function openItemMenu(item, gx, gy) {
        const opts = [];
        if (item.isHttp && item.url) {
            opts.push({
                label: "Open in browser",
                action: function() { panel.openPort(item); }
            });
            opts.push({
                label: "Copy URL",
                action: function() { panel.copyText(item.url, "Copied " + item.url); }
            });
        } else {
            opts.push({
                label: "Copy address",
                action: function() { panel.copyText("localhost:" + item.port, "Copied localhost:" + item.port); }
            });
        }
        opts.push({
            label: "Copy port",
            action: function() { panel.copyText(String(item.port), "Copied port " + item.port); }
        });
        if (item.canKill && item.pid > 1) {
            opts.push({ separator: true });
            opts.push({
                label: "Stop process",
                danger: true,
                action: function() { panel.stopProcess(item); }
            });
        }
        ctxMenu.open(gx, gy, opts);
    }

    Component.onCompleted: {
        if (visible) refreshPorts();
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            refreshPorts();
        }
    }

    Timer {
        interval: 2500
        running: panel.visible && !listProc.running
        repeat: true
        onTriggered: panel.refreshPorts()
    }

    Timer {
        id: afterKillTimer
        interval: 220
        repeat: false
        onTriggered: panel.refreshPorts()
    }

    Process {
        id: listProc
        command: ["python3", panel.scriptPath, "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                panel.loading = false;
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    panel.allPorts = Array.isArray(parsed.ports) ? parsed.ports : [];
                    panel.devCount = parsed.devCount || 0;
                    panel.totalCount = parsed.totalCount || panel.allPorts.length;
                    ThemeState.activeDevPortCount = panel.devCount;
                } catch (e) {}
            }
        }
    }

    Process {
        id: killProc
        property string targetLabel: ""
        command: ["python3", panel.scriptPath, "kill", "0"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (parsed.ok) {
                        ThemeState.showToast("Stopped " + killProc.targetLabel);
                    } else if (parsed.error) {
                        ThemeState.showToast(parsed.error);
                    }
                } catch (e) {}
                afterKillTimer.restart();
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
            } else {
                ThemeState.closePorts();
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
                    text: "ports"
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
                    color: (panel.loading || refreshM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            ((panel.loading || refreshM.containsMouse) ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/></svg>'
                        )
                    }

                    MouseArea {
                        id: refreshM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.refreshPorts()
                    }
                }
            }

            // === FILTER TABS (dev | all) ===
            Row {
                Layout.fillWidth: true
                spacing: 18

                Item {
                    width: devTabTxt.implicitWidth
                    height: 28

                    Text {
                        id: devTabTxt
                        anchors.top: parent.top
                        text: "dev (" + panel.devCount + ")"
                        color: panel.activeFilter === "dev" ? ThemeState.text : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 14
                        font.weight: panel.activeFilter === "dev" ? Font.DemiBold : Font.Normal
                    }

                    Rectangle {
                        visible: panel.activeFilter === "dev"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 2
                        color: ThemeState.accentColor
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.activeFilter = "dev"
                    }
                }

                Item {
                    width: allTabTxt.implicitWidth
                    height: 28

                    Text {
                        id: allTabTxt
                        anchors.top: parent.top
                        text: "all (" + panel.totalCount + ")"
                        color: panel.activeFilter === "all" ? ThemeState.text : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 14
                        font.weight: panel.activeFilter === "all" ? Font.DemiBold : Font.Normal
                    }

                    Rectangle {
                        visible: panel.activeFilter === "all"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 2
                        color: ThemeState.accentColor
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.activeFilter = "all"
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === PORTS LIST ===
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: portList
                    visible: panel.visiblePorts.length > 0
                    anchors.fill: parent
                    clip: true
                    spacing: 8
                    model: panel.visiblePorts

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    delegate: Rectangle {
                        id: portCard
                        required property var modelData
                        width: portList.width
                        height: 68
                        radius: 0
                        color: cardM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg
                        border.width: 1
                        border.color: cardM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        MouseArea {
                            id: cardM
                            anchors.fill: parent
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(mouse) {
                                if (mouse.button === Qt.RightButton) {
                                    const pt = portCard.mapToItem(rootRect, mouse.x, mouse.y);
                                    panel.openItemMenu(portCard.modelData, pt.x, pt.y);
                                } else {
                                    panel.openPort(portCard.modelData);
                                }
                            }
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 10
                            spacing: 10

                            // Port number square block
                            Rectangle {
                                Layout.preferredWidth: Math.max(60, portNumTxt.implicitWidth + 14)
                                Layout.preferredHeight: 42
                                radius: 0
                                color: portCard.modelData.isDev ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                Text {
                                    id: portNumTxt
                                    anchors.centerIn: parent
                                    text: ":" + portCard.modelData.port
                                    color: portCard.modelData.isDev ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 13
                                    font.weight: Font.Bold
                                }
                            }

                            // Label + metadata
                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: portCard.modelData.label
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 14
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: {
                                        const d = portCard.modelData;
                                        const parts = [d.subtitle, d.scope];
                                        if (d.pid > 0) parts.push("PID " + d.pid);
                                        return parts.join("   ");
                                    }
                                    color: ThemeState.textMuted
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }

                            // 1-click inline actions
                            Row {
                                spacing: 4

                                // Open in browser (HTTP ports)
                                Rectangle {
                                    visible: portCard.modelData.isHttp
                                    width: 30
                                    height: 30
                                    radius: 0
                                    color: openBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                    Image {
                                        anchors.centerIn: parent
                                        width: 14
                                        height: 14
                                        sourceSize: Qt.size(14, 14)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (openBtnM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/></svg>'
                                        )
                                    }

                                    MouseArea {
                                        id: openBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panel.openPort(portCard.modelData)
                                    }
                                }

                                // Copy URL / localhost:port
                                Rectangle {
                                    width: 30
                                    height: 30
                                    radius: 0
                                    color: copyBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                    Image {
                                        anchors.centerIn: parent
                                        width: 14
                                        height: 14
                                        sourceSize: Qt.size(14, 14)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (copyBtnM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><rect x="9" y="9" width="13" height="13"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></svg>'
                                        )
                                    }

                                    MouseArea {
                                        id: copyBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const d = portCard.modelData;
                                            const val = d.isHttp ? d.url : ("localhost:" + d.port);
                                            panel.copyText(val, "Copied " + val);
                                        }
                                    }
                                }

                                // Stop / Kill user dev process
                                Rectangle {
                                    visible: portCard.modelData.canKill && portCard.modelData.pid > 1
                                    width: 30
                                    height: 30
                                    radius: 0
                                    color: stopBtnM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                                    Image {
                                        anchors.centerIn: parent
                                        width: 14
                                        height: 14
                                        sourceSize: Qt.size(14, 14)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (stopBtnM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><rect x="6" y="6" width="12" height="12"/></svg>'
                                        )
                                    }

                                    MouseArea {
                                        id: stopBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panel.stopProcess(portCard.modelData)
                                    }
                                }
                            }
                        }
                    }
                }

                // Empty state
                Column {
                    visible: panel.visiblePorts.length === 0
                    anchors.centerIn: parent
                    spacing: 10

                    Image {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 38
                        height: 38
                        opacity: 0.42
                        sourceSize: Qt.size(38, 38)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            ThemeState.textMuted.toString() +
                            '" stroke-width="1.6"><rect x="3" y="4" width="18" height="6"/><rect x="3" y="14" width="18" height="6"/><line x1="7" y1="7" x2="7.01" y2="7"/><line x1="7" y1="17" x2="7.01" y2="17"/></svg>'
                        )
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: panel.activeFilter === "dev" ? "No active dev ports" : "No listening ports"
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
