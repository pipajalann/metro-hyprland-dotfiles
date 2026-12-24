import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "../services"

FloatingWindow {
    id: win

    title: "Metro File Drop"
    implicitWidth: 680
    implicitHeight: 460
    minimumSize: Qt.size(620, 420)
    maximumSize: Qt.size(780, 540)
    color: ThemeState.flyoutBg
    visible: ThemeState.fileShareOpen

    property string activeIp: ""
    property int serverPort: 0
    property string shareUrl: ""
    property string qrData: ""
    property string uploadDir: Quickshell.env("HOME") + "/Downloads/PhoneDrop"
    property var interfaces: []
    property var sharedFiles: []
    property var receivedFiles: []
    property string statusMsg: "Starting local server..."
    property bool dragHover: false

    readonly property string scriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/file-share-server.py"

    function formatBytes(b) {
        const n = Number(b) || 0;
        if (n < 1024) return n + " B";
        if (n < 1024 * 1024) return (n / 1024).toFixed(1) + " KB";
        if (n < 1024 * 1024 * 1024) return (n / (1024 * 1024)).toFixed(1) + " MB";
        return (n / (1024 * 1024 * 1024)).toFixed(2) + " GB";
    }

    function sendCmd(cmd) {
        if (serverProc.running) {
            try { serverProc.write(cmd + "\n"); } catch (e) {}
        }
    }

    function closeModal() {
        sendCmd("quit");
        ThemeState.closeFileShare();
    }

    onVisibleChanged: {
        if (visible) {
            sharedFiles = [];
            receivedFiles = [];
            qrData = "";
            shareUrl = "";
            statusMsg = "Starting local server...";
            card.forceActiveFocus();
        } else if (ThemeState.fileShareOpen) {
            sendCmd("quit");
            ThemeState.closeFileShare();
        }
    }

    Component.onCompleted: {
        if (visible) card.forceActiveFocus();
    }

    Component.onDestruction: {
        sendCmd("quit");
    }

    Process {
        id: serverProc
        stdinEnabled: true
        command: ["python3", win.scriptPath]
        running: win.visible
        stdout: SplitParser {
            onRead: function(line) {
                const raw = (line || "").trim();
                if (!raw) return;
                let msg = null;
                try { msg = JSON.parse(raw); } catch (e) { return; }
                if (msg.event === "ready") {
                    win.activeIp = String(msg.ip || "");
                    win.serverPort = Number(msg.port) || 0;
                    win.shareUrl = String(msg.url || "");
                    win.qrData = String(msg.qrData || "");
                    win.interfaces = Array.isArray(msg.interfaces) ? msg.interfaces : [];
                    if (msg.uploadDir) win.uploadDir = String(msg.uploadDir);
                    win.statusMsg = win.activeIp
                        ? "Scan QR with your phone camera"
                        : "Connect to Wi-Fi or turn on Hotspot first";
                } else if (msg.event === "files") {
                    win.sharedFiles = Array.isArray(msg.files) ? msg.files : [];
                } else if (msg.event === "uploaded") {
                    const entry = { name: msg.name || "file", size: Number(msg.size) || 0, path: msg.path || "" };
                    win.receivedFiles = [entry].concat(win.receivedFiles).slice(0, 20);
                    win.statusMsg = "Received: " + entry.name;
                    ThemeState.showToast("Received from phone: " + entry.name);
                } else if (msg.event === "downloaded") {
                    win.statusMsg = "Phone downloaded: " + (msg.name || "file");
                } else if (msg.event === "error") {
                    win.statusMsg = msg.message || "Failed to start share server";
                }
            }
        }
    }

    Rectangle {
        id: card
        anchors.fill: parent
        radius: 0
        color: ThemeState.flyoutBg
        border.width: win.dragHover ? 2 : 0
        border.color: ThemeState.accentColor
        focus: true

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                win.closeModal();
            } else if (event.key === Qt.Key_A || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                win.sendCmd("pick");
            } else if (event.key === Qt.Key_O) {
                event.accepted = true;
                Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && dolphin \"$1\"", "sh", win.uploadDir]);
            }
        }

        DropArea {
            anchors.fill: parent
            onEntered: win.dragHover = true
            onExited: win.dragHover = false
            onDropped: function(drop) {
                win.dragHover = false;
                if (drop.hasUrls) {
                    for (let i = 0; i < drop.urls.length; i++) {
                        win.sendCmd("add " + String(drop.urls[i]));
                    }
                }
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 16

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Text {
                    Layout.fillWidth: true
                    text: "file drop"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 28
                    font.weight: Font.Light
                }

                Text {
                    text: "SUPER + SHIFT + F"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontMono
                    font.pixelSize: 10
                }

                Rectangle {
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 32
                    radius: 0
                    color: closeM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: closeM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.closeModal()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: ThemeState.flyoutSubBorder
            }

            // Main Split: Left QR | Right Files & Received
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 22

                // LEFT: QR & Network Selector
                ColumnLayout {
                    Layout.preferredWidth: 228
                    Layout.fillHeight: true
                    spacing: 10

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6
                        visible: win.interfaces.length > 0

                        Repeater {
                            model: win.interfaces

                            Rectangle {
                                id: ifChip
                                required property var modelData
                                readonly property bool isCur: modelData.ip === win.activeIp
                                width: ifLbl.implicitWidth + 14
                                height: 24
                                radius: 0
                                color: isCur ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                Text {
                                    id: ifLbl
                                    anchors.centerIn: parent
                                    text: ifChip.modelData.label.toUpperCase()
                                    color: ifChip.isCur ? "#ffffff" : ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 10
                                    font.letterSpacing: 0.6
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.sendCmd("switch_ip " + ifChip.modelData.ip)
                                }
                            }
                        }
                    }

                    // Crisp PNG QR Box
                    Rectangle {
                        Layout.preferredWidth: 212
                        Layout.preferredHeight: 212
                        radius: 0
                        color: "#ffffff"

                        Image {
                            anchors.fill: parent
                            anchors.margins: 4
                            source: win.qrData
                            fillMode: Image.PreserveAspectFit
                            smooth: false
                            visible: win.qrData.length > 0
                        }

                        Text {
                            visible: win.qrData.length === 0
                            anchors.centerIn: parent
                            width: parent.width - 20
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: win.activeIp ? "Generating QR..." : "No active network"
                            color: "#333333"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: win.activeIp ? (win.activeIp + ":" + win.serverPort) : ""
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontMono
                        font.pixelSize: 11
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: win.statusMsg
                        color: ThemeState.accentColor
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        wrapMode: Text.WordWrap
                    }

                    Item { Layout.fillHeight: true }
                }

                // RIGHT: Shared to Phone + Received from Phone
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: "SEND TO PHONE"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.letterSpacing: 1.0
                            font.weight: Font.DemiBold
                        }

                        Rectangle {
                            implicitWidth: addLbl.implicitWidth + 18
                            implicitHeight: 28
                            radius: 0
                            color: ThemeState.accentColor

                            Text {
                                id: addLbl
                                anchors.centerIn: parent
                                text: "+ ADD FILES"
                                color: "#ffffff"
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 10
                                font.letterSpacing: 0.6
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.sendCmd("pick")
                            }
                        }
                    }

                    // Shared files list
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredHeight: 150
                        clip: true

                        ListView {
                            anchors.fill: parent
                            clip: true
                            spacing: 6
                            model: win.sharedFiles
                            visible: win.sharedFiles.length > 0

                            delegate: Rectangle {
                                id: sRow
                                required property var modelData
                                width: ListView.view.width
                                height: 44
                                radius: 0
                                color: ThemeState.flyoutItemBg

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 8
                                    spacing: 8

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1

                                        Text {
                                            Layout.fillWidth: true
                                            text: sRow.modelData.name
                                            textFormat: Text.PlainText
                                            color: ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 12
                                            font.weight: Font.Medium
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            text: win.formatBytes(sRow.modelData.size)
                                            color: ThemeState.textMuted
                                            font.family: ThemeState.fontMono
                                            font.pixelSize: 10
                                        }
                                    }

                                    Rectangle {
                                        Layout.preferredWidth: 26
                                        Layout.preferredHeight: 26
                                        radius: 0
                                        color: rmM.containsMouse ? "#e51400" : "transparent"

                                        Text {
                                            anchors.centerIn: parent
                                            text: "✕"
                                            color: rmM.containsMouse ? "#ffffff" : ThemeState.textMuted
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 11
                                        }

                                        MouseArea {
                                            id: rmM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: win.sendCmd("remove " + sRow.modelData.id)
                                        }
                                    }
                                }
                            }
                        }

                        Rectangle {
                            visible: win.sharedFiles.length === 0
                            anchors.fill: parent
                            radius: 0
                            color: ThemeState.flyoutItemBg

                            Text {
                                anchors.centerIn: parent
                                width: parent.width - 24
                                horizontalAlignment: Text.AlignHCenter
                                wrapMode: Text.WordWrap
                                text: "Drag & drop files here or click + ADD FILES"
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 1
                        color: ThemeState.flyoutSubBorder
                    }

                    // Received from Phone section
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Text {
                            Layout.fillWidth: true
                            text: "RECEIVED FROM PHONE (" + win.receivedFiles.length + ")"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.letterSpacing: 1.0
                            font.weight: Font.DemiBold
                        }

                        Text {
                            text: "OPEN FOLDER"
                            color: openDirM.containsMouse ? ThemeState.accentColor : ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 10
                            font.letterSpacing: 0.6
                            font.weight: Font.DemiBold

                            MouseArea {
                                id: openDirM
                                anchors.fill: parent
                                anchors.margins: -4
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && dolphin \"$1\"", "sh", win.uploadDir])
                            }
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 96
                        clip: true

                        ListView {
                            anchors.fill: parent
                            clip: true
                            spacing: 4
                            model: win.receivedFiles
                            visible: win.receivedFiles.length > 0

                            delegate: Rectangle {
                                id: rRow
                                required property var modelData
                                width: ListView.view.width
                                height: 36
                                radius: 0
                                color: ThemeState.flyoutItemBg

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 8

                                    Text {
                                        Layout.fillWidth: true
                                        text: rRow.modelData.name
                                        textFormat: Text.PlainText
                                        color: ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 12
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        text: win.formatBytes(rRow.modelData.size)
                                        color: ThemeState.accentColor
                                        font.family: ThemeState.fontMono
                                        font.pixelSize: 10
                                    }
                                }
                            }
                        }

                        Text {
                            visible: win.receivedFiles.length === 0
                            anchors.verticalCenter: parent.verticalCenter
                            text: "Uploads from phone land in ~/Downloads/PhoneDrop"
                            color: ThemeState.textMuted
                            opacity: 0.78
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }
                    }
                }
            }
        }
    }
}
