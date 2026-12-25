import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Greetd

ShellRoot {
    id: root

    // === User & Theme Configuration (Synced with Metro ThemeState) ===
    readonly property string targetUser: "pipa"
    property color accentColor: "#00aba9"
    property bool darkTheme: true
    readonly property color bgColor: darkTheme ? "#000000" : "#ffffff"
    readonly property color surfaceColor: darkTheme ? "#121212" : "#f0f0f0"
    readonly property color borderColor: darkTheme ? "#2a2a2a" : "#cccccc"
    readonly property color textColor: darkTheme ? "#ffffff" : "#000000"
    readonly property color textMuted: darkTheme ? "#9a9a9a" : "#5a5a5a"
    readonly property string fontFamily: "Selawik"
    readonly property string fontLight: "Selawik Light"

    FileView {
        id: greeterThemeFile
        path: "/etc/greetd/metro-greeter/theme.json"
        printErrors: false
        onLoaded: {
            try {
                const raw = greeterThemeFile.text();
                if (!raw || !raw.trim()) return;
                const parsed = JSON.parse(raw);
                if (typeof parsed.accentColor === "string" && /^#[0-9a-fA-F]{6}$/.test(parsed.accentColor)) {
                    root.accentColor = parsed.accentColor;
                }
                if (typeof parsed.darkTheme === "boolean") root.darkTheme = parsed.darkTheme;
            } catch (e) {}
        }
    }

    readonly property var sessionCmd: ["/etc/greetd/start-session.sh"]
    readonly property var sessionEnv: ["XDG_SESSION_TYPE=wayland", "XDG_CURRENT_DESKTOP=Hyprland", "XDG_SESSION_DESKTOP=Hyprland"]

    // === Greetd Authentication State (Zero background cancel loop -> zero faillock triggers) ===
    property string typedPassword: ""
    property string pendingPassword: ""
    property bool waitingForResponse: false
    property bool authenticating: false
    property bool cancellingIntentionally: false
    property bool fpPromptActive: false
    property bool lockoutDetected: false
    property string errorText: ""

    onErrorTextChanged: {
        if (errorText.length > 0) errorClearTimer.restart();
        else errorClearTimer.stop();
    }

    Timer {
        id: errorClearTimer
        interval: 2600
        repeat: false
        onTriggered: root.errorText = ""
    }

    // === Clock & Date (English) ===
    property string timeStr: "00:00"
    property string dateStr: ""
    readonly property var dayNames: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    readonly property var monthNames: [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    function updateClock() {
        const now = new Date();
        const hh = String(now.getHours()).padStart(2, "0");
        const mm = String(now.getMinutes()).padStart(2, "0");
        timeStr = hh + ":" + mm;
        dateStr = dayNames[now.getDay()] + ", " + now.getDate() + " " + monthNames[now.getMonth()] + " " + now.getFullYear();
    }

    Timer {
        interval: 10000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.updateClock()
    }

    // Cooldown before creating a new PAM session so fprintd cleanly releases the sensor
    Timer {
        id: sessionRestartTimer
        interval: 700
        repeat: false
        onTriggered: {
            if (!Greetd.available) return;
            if (Greetd.state === GreetdState.Inactive) {
                root.cancellingIntentionally = false;
                root.waitingForResponse = false;
                root.fpPromptActive = true;
                Greetd.createSession(root.targetUser);
            } else {
                sessionRestartTimer.restart();
            }
        }
    }

    function ensureSessionStarted() {
        if (!Greetd.available) return;
        if (Greetd.state === GreetdState.Inactive && !sessionRestartTimer.running) {
            cancellingIntentionally = false;
            waitingForResponse = false;
            fpPromptActive = true;
            Greetd.createSession(root.targetUser);
        }
    }

    // On-demand fingerprint re-scan (only when user clicks the fingerprint icon)
    function rescanFingerprint() {
        if (authenticating || sessionRestartTimer.running) return;
        autoSubmitTimer.stop();
        typedPassword = "";
        pendingPassword = "";
        errorText = "";
        lockoutDetected = false;
        waitingForResponse = false;
        if (!Greetd.available) return;
        if (Greetd.state === GreetdState.Inactive) {
            Greetd.createSession(root.targetUser);
        } else {
            cancellingIntentionally = true;
            Greetd.cancelSession();
            sessionRestartTimer.restart();
        }
    }

    function submitPassword(pw) {
        if (authenticating || !pw || pw.length === 0) return;
        autoSubmitTimer.stop();
        errorText = "";
        lockoutDetected = false;
        authenticating = true;
        authWatchdog.restart();

        if (!Greetd.available) {
            authWatchdog.stop();
            authenticating = false;
            errorText = "Preview mode (Greetd inactive)";
            return;
        }

        if (waitingForResponse) {
            waitingForResponse = false;
            Greetd.respond(pw);
        } else {
            pendingPassword = pw;
            if (Greetd.state === GreetdState.Inactive && !sessionRestartTimer.running) {
                Greetd.createSession(root.targetUser);
            }
        }
    }

    // Auto-submit password 1.1s after typing stops (requires 4+ chars; Enter submits any length)
    Timer {
        id: autoSubmitTimer
        interval: 1100
        repeat: false
        onTriggered: {
            if (!root.authenticating && root.typedPassword.length >= 4) {
                root.submitPassword(root.typedPassword);
            }
        }
    }

    // 30s safety watchdog (exceeds pam_fprintd timeout so early password entry never aborts)
    Timer {
        id: authWatchdog
        interval: 30000
        repeat: false
        onTriggered: {
            if (root.authenticating) {
                root.authenticating = false;
                root.pendingPassword = "";
                root.typedPassword = "";
                root.errorText = "Try typing again";
                root.rescanFingerprint();
            }
        }
    }

    Connections {
        target: Greetd

        function onAuthMessage(message, error, responseRequired, echoResponse) {
            const msg = (message || "").toLowerCase();
            if (msg.includes("locked") || msg.includes("faillock") || msg.includes("consecutive") || msg.includes("too many") || msg.includes("account")) {
                root.lockoutDetected = true;
            }

            if (responseRequired) {
                root.fpPromptActive = false;
                if (root.pendingPassword.length > 0) {
                    const pw = root.pendingPassword;
                    root.pendingPassword = "";
                    root.waitingForResponse = false;
                    Greetd.respond(pw);
                } else {
                    // Stay calmly at password prompt with 0% CPU and 0 session cancellations
                    root.waitingForResponse = true;
                }
            } else {
                if (msg.includes("finger") || msg.includes("swipe")) {
                    root.fpPromptActive = true;
                    if (error || msg.includes("again") || msg.includes("match")) {
                        root.errorText = "Scan fingerprint again";
                    }
                }
            }
        }

        function onReadyToLaunch() {
            authWatchdog.stop();
            sessionRestartTimer.stop();
            Greetd.launch(root.sessionCmd, root.sessionEnv, true);
        }

        function onAuthFailure(message) {
            authWatchdog.stop();
            root.waitingForResponse = false;
            root.fpPromptActive = false;
            if (root.cancellingIntentionally) {
                root.cancellingIntentionally = false;
                sessionRestartTimer.restart();
                return;
            }
            root.authenticating = false;
            root.pendingPassword = "";
            root.typedPassword = "";
            const m = (message || "").toLowerCase();
            const isLocked = root.lockoutDetected || m.includes("locked") || m.includes("faillock") || m.includes("too many");
            root.errorText = isLocked ? "Account locked (wait 2 min)" : "Incorrect password";
            root.lockoutDetected = false;
            sessionRestartTimer.restart();
        }

        function onError(err) {
            authWatchdog.stop();
            root.waitingForResponse = false;
            root.fpPromptActive = false;
            if (root.cancellingIntentionally) {
                root.cancellingIntentionally = false;
                sessionRestartTimer.restart();
                return;
            }
            root.authenticating = false;
            root.pendingPassword = "";
            root.typedPassword = "";
            root.errorText = root.lockoutDetected ? "Account locked (wait 2 min)" : "Login failed";
            root.lockoutDetected = false;
            sessionRestartTimer.restart();
        }
    }

    Component.onCompleted: {
        updateClock();
        ensureSessionStarted();
    }

    // === FULLSCREEN METRO GREETER ===
    Variants {
        model: Quickshell.screens

        PanelWindow {
            required property var modelData
            screen: modelData

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusiveZone: -1
            color: root.bgColor

            WlrLayershell.namespace: "metro-greeter"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: (Quickshell.screens.length === 0 || modelData === Quickshell.screens[0])
                ? WlrKeyboardFocus.Exclusive
                : WlrKeyboardFocus.OnDemand

            Rectangle {
                id: keyCatcher
                anchors.fill: parent
                color: root.bgColor
                focus: true

                Component.onCompleted: forceActiveFocus()

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop {
                            position: 1.0
                            color: Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, root.darkTheme ? 0.14 : 0.10)
                        }
                    }
                }

                Keys.onPressed: function(event) {
                    if (root.authenticating) {
                        event.accepted = true;
                        return;
                    }
                    // Spacebar is a screen-wake / dismiss key — never treat ASCII 32 (' ') as password input
                    if (event.key === Qt.Key_Space || event.text === " ") {
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Backspace) {
                        event.accepted = true;
                        if (root.typedPassword.length > 0) {
                            root.typedPassword = root.typedPassword.slice(0, -1);
                            if (root.typedPassword.length >= 4) {
                                autoSubmitTimer.restart();
                            } else {
                                autoSubmitTimer.stop();
                            }
                        }
                        return;
                    }
                    if (event.key === Qt.Key_Escape) {
                        event.accepted = true;
                        autoSubmitTimer.stop();
                        root.typedPassword = "";
                        root.errorText = "";
                        return;
                    }
                    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                        event.accepted = true;
                        if (root.typedPassword.length > 0) {
                            root.submitPassword(root.typedPassword);
                        }
                        return;
                    }
                    if (
                        event.text &&
                        event.text.length === 1 &&
                        event.text.charCodeAt(0) > 32 &&
                        !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                    ) {
                        event.accepted = true;
                        root.errorText = "";
                        root.typedPassword += event.text;
                        if (root.typedPassword.length >= 4) {
                            autoSubmitTimer.restart();
                        } else {
                            autoSubmitTimer.stop();
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    z: -1
                    onClicked: {
                        keyCatcher.forceActiveFocus();
                    }
                }

                // === CENTER: STACKED BOLD CLOCK & 2-LINE DATE (MATCHES METROLOCKSCREEN) ===
                Column {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: -64
                    spacing: 14

                    Column {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: -28

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: {
                                const parts = String(root.timeStr || "00:00").split(":");
                                return parts[0] || "00";
                            }
                            color: root.textColor
                            font.family: root.fontFamily
                            font.pixelSize: 136
                            font.weight: Font.Bold
                            font.letterSpacing: 2
                            lineHeight: 0.9
                            lineHeightMode: Text.ProportionalHeight
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: {
                                const parts = String(root.timeStr || "00:00").split(":");
                                return parts[1] || "00";
                            }
                            color: root.textColor
                            font.family: root.fontFamily
                            font.pixelSize: 136
                            font.weight: Font.Bold
                            font.letterSpacing: 2
                            lineHeight: 0.9
                            lineHeightMode: Text.ProportionalHeight
                        }
                    }

                    Column {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 2

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: {
                                const raw = String(root.dateStr || "");
                                const comma = raw.indexOf(",");
                                return comma > 0 ? raw.slice(0, comma).trim() : raw;
                            }
                            color: root.textColor
                            opacity: 0.92
                            font.family: root.fontFamily
                            font.pixelSize: 19
                            font.weight: Font.DemiBold
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: {
                                const raw = String(root.dateStr || "");
                                const comma = raw.indexOf(",");
                                if (comma < 0) return "";
                                const rest = raw.slice(comma + 1).trim().split(/\s+/);
                                if (rest.length >= 3) return rest[0] + " " + rest[1].slice(0, 3) + " " + rest[2];
                                if (rest.length >= 2) return rest[0] + " " + rest[1].slice(0, 3);
                                return rest.join(" ");
                            }
                            color: root.textMuted
                            opacity: 0.92
                            font.family: root.fontFamily
                            font.pixelSize: 15
                            font.weight: Font.Medium
                        }
                    }
                }

                // === BOTTOM CENTER: MINIMAL FINGERPRINT-ONLY / PASSWORD SQUARES-ONLY ===
                Item {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 92
                    width: 420
                    height: 44

                    // Mode 1: Typing password -> ONLY password sensor squares
                    Row {
                        anchors.centerIn: parent
                        spacing: 10
                        visible: root.typedPassword.length > 0

                        Repeater {
                            model: Math.min(20, root.typedPassword.length)
                            Rectangle {
                                width: 10
                                height: 10
                                radius: 0
                                color: root.authenticating ? root.accentColor : root.textColor
                            }
                        }
                    }

                    // Mode 2: Idle (no password typed) -> ONLY fingerprint icon (tap to rescan if timed out)
                    Item {
                        anchors.centerIn: parent
                        width: parent.width
                        height: 44
                        visible: root.typedPassword.length === 0

                        Text {
                            visible: root.errorText.length > 0
                            anchors.centerIn: parent
                            text: root.errorText
                            color: "#e51400"
                            font.family: root.fontFamily
                            font.pixelSize: 15
                            font.weight: Font.Medium
                        }

                        Item {
                            visible: root.errorText.length === 0
                            anchors.centerIn: parent
                            width: 44
                            height: 44

                            Image {
                                anchors.centerIn: parent
                                width: 32
                                height: 32
                                sourceSize: Qt.size(64, 64)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: root.authenticating ? 0.45 : (root.fpPromptActive ? 1.0 : 0.42)
                                Behavior on opacity { NumberAnimation { duration: 180 } }
                                source: "data:image/svg+xml;utf8," + encodeURIComponent(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (root.fpPromptActive ? root.accentColor.toString() : root.textMuted.toString()) +
                                    '" stroke-width="1.65" stroke-linecap="round" stroke-linejoin="round">' +
                                    '<path d="M12 10a2 2 0 0 0-2 2c0 1.02-.1 2.51-.26 4"/>' +
                                    '<path d="M14 13.12c0 2.38 0 6.38-1 8.88"/>' +
                                    '<path d="M17.29 21.02c.12-.6.43-2.3.5-3.02"/>' +
                                    '<path d="M2 12a10 10 0 0 1 18-6"/>' +
                                    '<path d="M2 16h.01"/>' +
                                    '<path d="M21.8 16c.2-2 .131-5.354 0-6"/>' +
                                    '<path d="M5 19.5C5.5 18 6 15 6 12a6 6 0 0 1 .34-2"/>' +
                                    '<path d="M8.65 22c.21-.66.45-1.32.57-2"/>' +
                                    '<path d="M9 6.8a6 6 0 0 1 9 5.2v2"/>' +
                                    '</svg>'
                                )
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.rescanFingerprint();
                                    keyCatcher.forceActiveFocus();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
