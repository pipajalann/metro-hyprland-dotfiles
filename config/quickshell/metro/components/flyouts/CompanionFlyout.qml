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
    visible: ThemeState.connectOpen

    WlrLayershell.namespace: "metro-connect"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    readonly property string mirrorScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/mirror-phone.sh"
    readonly property string remoteScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/remote-control.sh"

    property bool companionRunning: false
    property bool companionBusy: false
    property bool companionTls: false
    property string tailscaleState: "ready" // not_installed | stopped | logged_out | no_https | ready
    property string companionUrl: ""
    property string companionQr: ""
    property string companionUser: ""
    property string companionPass: ""
    property bool companionQrOpen: false
    property bool companionCredsOpen: false
    property bool screenOn: ThemeState.remoteScreenActive
    property bool camOn: ThemeState.cameraLiveActive
    property bool setupBusy: false
    property string setupStatus: ""

    Component.onCompleted: {
        if (visible) refreshCompanion();
    }

    onVisibleChanged: {
        if (visible) {
            companionCredsOpen = false;
            setupStatus = "";
            refreshCompanion();
        }
    }

    Timer {
        interval: 4000
        running: panel.visible && !compInfoProc.running
        repeat: true
        onTriggered: panel.refreshCompanion()
    }

    function refreshCompanion() {
        if (compInfoProc.running) return;
        compInfoProc.running = true;
    }

    function toggleCompanion() {
        if (companionBusy) return;
        companionBusy = true;
        const nextAct = companionRunning ? "stop" : "start";
        compToggleProc.command = ["/bin/bash", remoteScriptPath, "companion", nextAct];
        compToggleProc.running = true;
    }

    function toggleScreenLive() {
        const nextAct = (panel.screenOn || ThemeState.remoteScreenActive) ? "stop" : "start";
        remoteActProc.command = ["/bin/bash", remoteScriptPath, "screen", nextAct];
        remoteActProc.running = true;
    }

    function toggleCameraLive() {
        const nextAct = (panel.camOn || ThemeState.cameraLiveActive) ? "stop" : "start";
        remoteActProc.command = ["/bin/bash", remoteScriptPath, "cam", nextAct];
        remoteActProc.running = true;
    }

    function runGuidedSetup(mode) {
        if (setupBusy) return;
        setupBusy = true;
        setupStatus = mode === "tailscale"
            ? "Connecting Tailscale (check browser login)..."
            : "Requesting Tailscale HTTPS certificate...";
        setupProc.command = ["pkexec", "/bin/bash", remoteScriptPath, mode === "tailscale" ? "tailscale-connect" : "https-all"];
        setupProc.running = true;
    }

    function copyText(txt, toastMsg) {
        if (!txt) return;
        Quickshell.execDetached(["wl-copy", txt]);
        ThemeState.showToast(toastMsg);
    }

    function openTailscaleDns() {
        Quickshell.execDetached(["xdg-open", "https://login.tailscale.com/admin/dns"]);
        ThemeState.showToast("Enable MagicDNS & HTTPS Certificates");
    }

    function mirrorPhone() {
        ThemeState.closeConnect();
        Quickshell.execDetached([mirrorScriptPath]);
    }

    Process {
        id: compInfoProc
        command: [ThemeState.metroCoreBin, "companion", "--info"]
        stdout: StdioCollector {
            onStreamFinished: {
                panel.companionBusy = false;
                try {
                    const d = JSON.parse(text.trim() || "{}");
                    panel.companionRunning = !!d.running;
                    ThemeState.companionRunning = panel.companionRunning;
                    panel.companionTls = !!d.tls;
                    panel.tailscaleState = d.tailscaleState || "ready";
                    panel.companionUrl = d.url || "";
                    panel.companionQr = d.qrDataUri || "";
                    panel.companionUser = d.username || "";
                    panel.companionPass = d.password || "";
                    panel.screenOn = !!d.screenOn;
                    panel.camOn = !!d.camOn;
                    if (!panel.companionRunning) {
                        panel.companionQrOpen = false;
                        panel.companionCredsOpen = false;
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: compToggleProc
        onExited: panel.refreshCompanion()
    }

    Process {
        id: remoteActProc
        onExited: panel.refreshCompanion()
    }

    Process {
        id: setupProc
        stdout: StdioCollector {
            onStreamFinished: {
                panel.setupBusy = false;
                const out = (text || "").trim();
                panel.setupStatus = out.length > 0 ? out.split("\n").pop() : "";
                panel.refreshCompanion();
            }
        }
        onExited: function(code) {
            panel.setupBusy = false;
            if (code === 0) {
                panel.setupStatus = "";
                ThemeState.showToast("Tailscale setup complete");
            } else if (!panel.setupStatus) {
                panel.setupStatus = "Setup cancelled or needs MagicDNS + HTTPS enabled";
            }
            panel.refreshCompanion();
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
        Keys.onEscapePressed: ThemeState.closeConnect()

        Rectangle {
            x: ThemeState.taskbarOnLeft ? (parent.width - 1) : 0
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: ThemeState.flyoutBorder
        }

        FlyoutMouseNav {}

        Flickable {
            anchors.fill: parent
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            anchors.topMargin: 28
            anchors.bottomMargin: 24
            contentWidth: width
            contentHeight: mainCol.implicitHeight
            clip: true

            ColumnLayout {
                id: mainCol
                width: parent.width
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
                            onClicked: ThemeState.flyoutGoBack()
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

                    // Refresh button
                    Rectangle {
                        width: 34
                        height: 32
                        radius: 0
                        color: refBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                        Image {
                            anchors.centerIn: parent
                            width: 15
                            height: 15
                            sourceSize: Qt.size(30, 30)
                            source: MetroIcons.glyph("refresh", refBtnM.containsMouse ? "#ffffff" : ThemeState.text)
                        }

                        MouseArea {
                            id: refBtnM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.refreshCompanion()
                        }
                    }
                }

                // === GUIDED TAILSCALE & HTTPS SETUP CARD (Auto-shown only when setup needed) ===
                Rectangle {
                    visible: panel.tailscaleState !== "ready"
                    Layout.fillWidth: true
                    implicitHeight: guideCol.implicitHeight + 24
                    radius: 0
                    color: ThemeState.flyoutItemBg
                    border.width: 1
                    border.color: ThemeState.warningColor

                    ColumnLayout {
                        id: guideCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        spacing: 10

                        Text {
                            Layout.fillWidth: true
                            text: {
                                if (panel.tailscaleState === "not_installed") return "STEP 1 — INSTALL TAILSCALE";
                                if (panel.tailscaleState === "stopped" || panel.tailscaleState === "logged_out") return "STEP 1 — CONNECT TAILSCALE";
                                return "STEP 2 — ENABLE HTTPS FOR PHONE PWA";
                            }
                            color: ThemeState.warningColor
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.8
                        }

                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            text: {
                                if (panel.tailscaleState === "not_installed") return "Install free Tailscale to connect your phone from any Wi-Fi or mobile data with zero open LAN ports.";
                                if (panel.tailscaleState === "stopped" || panel.tailscaleState === "logged_out") return "Sign in to Tailscale once on this laptop and your phone to unlock Metro Companion, Screen Live, and Intercom.";
                                return "Tailscale is connected. Enable free HTTPS certificates so Android Chrome can install Metro Companion as an app and use the microphone.";
                            }
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Rectangle {
                                Layout.fillWidth: true
                                height: 34
                                radius: 0
                                color: guideBtnM.containsMouse ? ThemeState.hiAccent : ThemeState.accentColor
                                opacity: panel.setupBusy ? 0.6 : 1.0

                                Text {
                                    anchors.centerIn: parent
                                    text: {
                                        if (panel.setupBusy) return "WORKING...";
                                        if (panel.tailscaleState === "not_installed") return "COPY INSTALL CMD";
                                        if (panel.tailscaleState === "stopped" || panel.tailscaleState === "logged_out") return "CONNECT TAILSCALE";
                                        return "ENABLE HTTPS (PWA)";
                                    }
                                    color: "#ffffff"
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: 0.6
                                }

                                MouseArea {
                                    id: guideBtnM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: !panel.setupBusy
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (panel.tailscaleState === "not_installed") {
                                            panel.copyText("sudo pacman -S tailscale", "Install command copied");
                                        } else if (panel.tailscaleState === "stopped" || panel.tailscaleState === "logged_out") {
                                            panel.runGuidedSetup("tailscale");
                                        } else {
                                            panel.runGuidedSetup("https");
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                visible: panel.tailscaleState === "no_https"
                                width: 88
                                height: 34
                                radius: 0
                                color: dnsBtnM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                                border.width: 1
                                border.color: ThemeState.flyoutSubBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: "DNS ADMIN"
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: 0.5
                                }

                                MouseArea {
                                    id: dnsBtnM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: panel.openTailscaleDns()
                                }
                            }
                        }

                        Text {
                            visible: panel.setupStatus.length > 0
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                            text: panel.setupStatus
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }
                    }
                }

                // === METRO COMPANION (PWA :8764) ===
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: compCol.implicitHeight + 24
                    radius: 0
                    color: ThemeState.flyoutItemBg
                    border.width: 1
                    border.color: panel.companionRunning ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                    ColumnLayout {
                        id: compCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.margins: 12
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            Image {
                                width: 18
                                height: 18
                                sourceSize: Qt.size(36, 36)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                source: MetroIcons.glyph("mobile-view", panel.companionRunning ? ThemeState.accentColor : ThemeState.textMuted)
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Text {
                                    text: "Metro Companion"
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 14
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    text: panel.companionBusy
                                        ? "Updating..."
                                        : (panel.companionRunning
                                            ? (panel.companionTls ? "HTTPS PWA active" : "HTTP mode active")
                                            : (panel.companionUrl.length > 0 ? "Standby off" : "Connect Tailscale first"))
                                    color: panel.companionRunning ? ThemeState.accentColor : ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                }
                            }

                            MetroSwitch {
                                checked: panel.companionRunning
                                enabled: !panel.companionBusy && panel.companionUrl.length > 0
                                onToggled: panel.toggleCompanion()
                            }
                        }

                        RowLayout {
                            visible: panel.companionRunning && panel.companionUrl.length > 0
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                Layout.fillWidth: true
                                height: 30
                                color: urlCopyM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                                border.width: 1
                                border.color: ThemeState.flyoutSubBorder

                                Text {
                                    anchors.fill: parent
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    verticalAlignment: Text.AlignVCenter
                                    text: panel.companionUrl
                                    color: ThemeState.text
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 11
                                    elide: Text.ElideMiddle
                                }

                                MouseArea {
                                    id: urlCopyM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: panel.copyText(panel.companionUrl, "Companion URL copied")
                                }
                            }

                            Rectangle {
                                width: 44
                                height: 30
                                color: (panel.companionQrOpen || qrToggleM.containsMouse) ? ThemeState.accentColor : ThemeState.flyoutCardBg
                                border.width: panel.companionQrOpen ? 0 : 1
                                border.color: ThemeState.flyoutSubBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: "QR"
                                    color: (panel.companionQrOpen || qrToggleM.containsMouse) ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: qrToggleM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: panel.companionQrOpen = !panel.companionQrOpen
                                }
                            }
                        }

                        ColumnLayout {
                            visible: panel.companionRunning && panel.companionQrOpen && panel.companionQr.length > 0
                            Layout.fillWidth: true
                            spacing: 8

                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                width: 172
                                height: 172
                                color: "#ffffff"
                                radius: 0

                                Image {
                                    anchors.fill: parent
                                    anchors.margins: 6
                                    source: panel.companionQr
                                    fillMode: Image.PreserveAspectFit
                                    smooth: false
                                }
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: "Scan in Chrome, then tap Install app"
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 11
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                height: 28
                                color: credBtnM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                                border.width: 1
                                border.color: ThemeState.flyoutSubBorder

                                Text {
                                    anchors.centerIn: parent
                                    text: panel.companionCredsOpen ? "HIDE LOGIN" : "SHOW LOGIN"
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 10
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: 0.6
                                }

                                MouseArea {
                                    id: credBtnM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: panel.companionCredsOpen = !panel.companionCredsOpen
                                }
                            }

                            Rectangle {
                                visible: panel.companionCredsOpen
                                Layout.fillWidth: true
                                height: 46
                                color: passCopyM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                                border.width: 1
                                border.color: ThemeState.flyoutSubBorder

                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 2

                                    Text {
                                        text: "User: " + panel.companionUser
                                        color: ThemeState.textMuted
                                        font.family: ThemeState.fontMono
                                        font.pixelSize: 11
                                    }

                                    Text {
                                        text: "Pass: " + panel.companionPass
                                        color: ThemeState.text
                                        font.family: ThemeState.fontMono
                                        font.pixelSize: 11
                                        elide: Text.ElideRight
                                        width: parent.width
                                    }
                                }

                                MouseArea {
                                    id: passCopyM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: panel.copyText(panel.companionPass, "Password copied")
                                }
                            }
                        }
                    }
                }

                // === QUICK REMOTE & TRANSFER TOOLS ===
                Text {
                    text: "REMOTE & TRANSFER"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    font.letterSpacing: 1.0
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 8
                    rowSpacing: 8

                    // Screen Live Toggle
                    Rectangle {
                        readonly property bool isLive: panel.screenOn || ThemeState.remoteScreenActive
                        Layout.fillWidth: true
                        height: 76
                        radius: 0
                        color: isLive
                            ? ThemeState.dangerColor
                            : (scrM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                        border.width: isLive ? 0 : 1
                        border.color: scrM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        Column {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                            Image {
                                width: 18
                                height: 18
                                sourceSize: Qt.size(36, 36)
                                source: MetroIcons.glyph("remote", parent.parent.isLive ? "#ffffff" : ThemeState.text)
                            }

                            Text {
                                text: "Screen Live"
                                color: parent.parent.isLive ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }

                            Text {
                                text: parent.parent.isLive ? "Active — tap to stop" : "Start PiP stream"
                                color: parent.parent.isLive ? Qt.rgba(1, 1, 1, 0.85) : ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: scrM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.toggleScreenLive()
                        }
                    }

                    // Camera Intercom Toggle
                    Rectangle {
                        readonly property bool isLive: panel.camOn || ThemeState.cameraLiveActive
                        Layout.fillWidth: true
                        height: 76
                        radius: 0
                        color: isLive
                            ? ThemeState.dangerColor
                            : (camM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg)
                        border.width: isLive ? 0 : 1
                        border.color: camM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        Column {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                            Image {
                                width: 18
                                height: 18
                                sourceSize: Qt.size(36, 36)
                                source: MetroIcons.glyph("camera", parent.parent.isLive ? "#ffffff" : ThemeState.text)
                            }

                            Text {
                                text: "Camera"
                                color: parent.parent.isLive ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }

                            Text {
                                text: parent.parent.isLive ? "Active — tap to stop" : "720p & intercom"
                                color: parent.parent.isLive ? Qt.rgba(1, 1, 1, 0.85) : ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: camM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.toggleCameraLive()
                        }
                    }

                    // LAN File Drop QR
                    Rectangle {
                        Layout.fillWidth: true
                        height: 76
                        radius: 0
                        color: dropM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg
                        border.width: 1
                        border.color: dropM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        Column {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                            Image {
                                width: 18
                                height: 18
                                sourceSize: Qt.size(36, 36)
                                source: MetroIcons.glyph("share", ThemeState.text)
                            }

                            Text {
                                text: "File Drop QR"
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }

                            Text {
                                text: "LAN up to 4 GB"
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: dropM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ThemeState.closeConnect();
                                ThemeState.toggleFileShare();
                            }
                        }
                    }

                    // USB Phone Mirror (scrcpy)
                    Rectangle {
                        Layout.fillWidth: true
                        height: 76
                        radius: 0
                        color: mirM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg
                        border.width: 1
                        border.color: mirM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        Column {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6

                            Image {
                                width: 18
                                height: 18
                                sourceSize: Qt.size(36, 36)
                                source: MetroIcons.glyph("display", ThemeState.text)
                            }

                            Text {
                                text: "Mirror Phone"
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                            }

                            Text {
                                text: "USB scrcpy"
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 10
                            }
                        }

                        MouseArea {
                            id: mirM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.mirrorPhone()
                        }
                    }
                }
            }
        }
    }
}
