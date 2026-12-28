import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Greetd

// =========================================================================
// METRO BOOT GREETER (greetd) — Matches Windows 2-Stage MetroLockscreen 1:1
// Stage 1: Wallpaper + Stacked Bold Clock & Date Slide-Up Curtain
// Stage 2: 168x168 Profile Photo + Account Name + Boxless Password/Fingerprint
// Icons: IBM Carbon Icons (@carbon/icons v11.94.0, Apache-2.0)
// =========================================================================
ShellRoot {
    id: root

    // === User & Theme Configuration (Synced with Metro ThemeState) ===
    readonly property string targetUser: "pipa"
    property color accentColor: "#60a917"
    property bool darkTheme: true
    property string wallpaperColor: "#000000"
    property string wallpaperFit: "cover"
    property real wallpaperDim: 0.35
    property bool hasWallpaper: false
    property bool hasAvatar: false

    readonly property color bgColor: darkTheme ? "#000000" : "#ffffff"
    readonly property color borderColor: darkTheme ? "#2a2a2a" : "#cccccc"
    readonly property color textColor: darkTheme ? "#ffffff" : "#000000"
    readonly property color textMuted: darkTheme ? "#9a9a9a" : "#5a5a5a"
    readonly property string fontFamily: "Selawik"
    readonly property string fontLight: "Selawik Light"

    readonly property string avatarUrl: hasAvatar ? "file:///etc/greetd/metro-greeter/assets/avatar" : ""
    readonly property string wallpaperUrl: hasWallpaper ? "file:///etc/greetd/metro-greeter/assets/wallpaper" : ""

    function carbonUri(body, color) {
        const c = (color !== undefined && color !== null) ? color.toString() : "#ffffff";
        return "data:image/svg+xml;utf8," + encodeURIComponent(
            '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32" fill="' + c + '">' + body + '</svg>'
        );
    }

    // Verbatim IBM Carbon Icons (v11.94.0, Apache-2.0): fingerprint-recognition & chevron--up
    readonly property string fpBody: '<path d="M7,5.21a.77.77,0,0,1-.46-1.38A15.46,15.46,0,0,1,16,1c2.66,0,6.48.45,9.5,2.62a.77.77,0,0,1,.18,1.07.78.78,0,0,1-1.08.17A15,15,0,0,0,16,2.53,14,14,0,0,0,7.5,5.05.74.74,0,0,1,7,5.21Z"/><path d="M28.23,12.26a.78.78,0,0,1-.63-.33C25.87,9.49,22.78,6.24,16,6.24a14,14,0,0,0-11.63,5.7.77.77,0,0,1-1.07.17A.76.76,0,0,1,3.15,11,15.54,15.54,0,0,1,16,4.71c5.61,0,9.81,2.08,12.84,6.34a.77.77,0,0,1-.19,1.07A.79.79,0,0,1,28.23,12.26Z"/><path d="M12.28,31a.78.78,0,0,1-.72-.49.75.75,0,0,1,.44-1c4.37-1.68,7-5.12,7-9.21a2.8,2.8,0,0,0-3-3c-1.86,0-2.76,1-3,3.35a4.27,4.27,0,0,1-4.52,3.83,4.27,4.27,0,0,1-4.32-4.59A11.71,11.71,0,0,1,16,8.39a12,12,0,0,1,12,11.93,18.66,18.66,0,0,1-1.39,6.5.78.78,0,0,1-1,.41.76.76,0,0,1-.41-1,17.25,17.25,0,0,0,1.27-5.91A10.45,10.45,0,0,0,16,9.92a10.18,10.18,0,0,0-10.38,10,2.77,2.77,0,0,0,2.79,3.06,2.74,2.74,0,0,0,3-2.48c.36-3.11,1.89-4.69,4.56-4.69a4.31,4.31,0,0,1,4.52,4.56c0,4.74-3,8.72-8,10.63A.92.92,0,0,1,12.28,31Z"/><path d="M19.77,30.28a.81.81,0,0,1-.52-.2.76.76,0,0,1,0-1.08,12.63,12.63,0,0,0,3.54-8.68c0-1.56-.48-6.65-6.7-6.65a6.83,6.83,0,0,0-4.94,1.87A6.17,6.17,0,0,0,9.32,20a.77.77,0,0,1-.77.76h0A.76.76,0,0,1,7.78,20,7.73,7.73,0,0,1,10,14.46a8.34,8.34,0,0,1,6-2.32c6.08,0,8.24,4.4,8.24,8.18A14.09,14.09,0,0,1,20.34,30,.75.75,0,0,1,19.77,30.28Z"/><path d="M8.66,27.74a14.14,14.14,0,0,1-1.56-.09.76.76,0,1,1,.17-1.52c2.49.28,4.45-.16,5.84-1.32a6.37,6.37,0,0,0,2.12-4.53.75.75,0,0,1,.82-.71.78.78,0,0,1,.72.81A7.89,7.89,0,0,1,14.09,26,8.2,8.2,0,0,1,8.66,27.74Z"/>'
    readonly property string chevUpBody: '<path d="M16 10 26 20 24.6 21.4 16 12.8 7.4 21.4 6 20z"/>'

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
                if (typeof parsed.wallpaperColor === "string" && /^#[0-9a-fA-F]{6}$/.test(parsed.wallpaperColor)) {
                    root.wallpaperColor = parsed.wallpaperColor;
                }
                if (typeof parsed.wallpaperFit === "string") root.wallpaperFit = parsed.wallpaperFit;
                if (typeof parsed.wallpaperDim === "number") root.wallpaperDim = Math.max(0, Math.min(0.85, parsed.wallpaperDim));
                if (typeof parsed.hasWallpaper === "boolean") root.hasWallpaper = parsed.hasWallpaper;
                if (typeof parsed.hasAvatar === "boolean") root.hasAvatar = parsed.hasAvatar;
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
            errorText = "Preview mode";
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
            root.errorText = isLocked ? "Account locked" : "Incorrect password";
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
            root.errorText = root.lockoutDetected ? "Account locked" : "Login failed";
            root.lockoutDetected = false;
            sessionRestartTimer.restart();
        }
    }

    Component.onCompleted: {
        updateClock();
        ensureSessionStarted();
    }

    // === FULLSCREEN WINDOWS 2-STAGE METRO GREETER ===
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: greetWin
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
                color: root.hasWallpaper ? "#000000" : (root.wallpaperColor || root.bgColor)
                focus: true
                clip: true

                // Windows 2-stage state: false = Slide-Up Curtain, true = Account Sign-In
                property bool signInOpen: false
                property bool draggingCurtain: false
                property real curtainDragY: 0

                readonly property bool hasWallReady: root.hasWallpaper && greetWallImg.status === Image.Ready
                readonly property color fgMain: hasWallReady ? "#ffffff" : root.textColor
                readonly property color fgMuted: hasWallReady ? "#d4d4d4" : root.textMuted

                function openSignIn() {
                    if (!signInOpen) {
                        signInOpen = true;
                        draggingCurtain = false;
                        curtainDragY = 0;
                    }
                    signInIdleTimer.restart();
                    keyCatcher.forceActiveFocus();
                }

                function closeSignIn() {
                    if (root.authenticating) return;
                    signInOpen = false;
                    draggingCurtain = false;
                    curtainDragY = 0;
                    autoSubmitTimer.stop();
                    root.typedPassword = "";
                    root.errorText = "";
                    signInIdleTimer.stop();
                    keyCatcher.forceActiveFocus();
                }

                // Auto-return to curtain after 30s idle with no password typed
                Timer {
                    id: signInIdleTimer
                    interval: 30000
                    repeat: false
                    onTriggered: {
                        if (keyCatcher.signInOpen && !root.authenticating && root.typedPassword.length === 0) {
                            keyCatcher.closeSignIn();
                        }
                    }
                }

                Component.onCompleted: forceActiveFocus()

                // === SHARED WALLPAPER LAYER (Synced from Metro Settings / Dolphin) ===
                Image {
                    id: greetWallImg
                    anchors.fill: parent
                    source: root.wallpaperUrl
                    sourceSize: Qt.size(greetWin.screen ? greetWin.screen.width : 1920, greetWin.screen ? greetWin.screen.height : 1080)
                    fillMode: root.wallpaperFit === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    smooth: true
                    visible: root.hasWallpaper && status === Image.Ready
                }

                // Wallpaper dim scrim
                Rectangle {
                    visible: keyCatcher.hasWallReady && root.wallpaperDim > 0
                    anchors.fill: parent
                    color: "#000000"
                    opacity: Math.max(0.28, root.wallpaperDim)
                }

                // Subtle accent wash when solid color background
                Rectangle {
                    visible: !keyCatcher.hasWallReady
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

                // === KEYBOARD HANDLING ===
                Keys.onPressed: function(event) {
                    if (root.authenticating) {
                        event.accepted = true;
                        return;
                    }

                    // Stage 1 (Curtain): Space / Enter / Up slides curtain up; typing opens Sign-In AND captures char
                    if (!keyCatcher.signInOpen) {
                        if (
                            event.key === Qt.Key_Space ||
                            event.key === Qt.Key_Return ||
                            event.key === Qt.Key_Enter ||
                            event.key === Qt.Key_Up
                        ) {
                            event.accepted = true;
                            keyCatcher.openSignIn();
                            return;
                        }
                        if (
                            event.text &&
                            event.text.length === 1 &&
                            event.text.charCodeAt(0) > 32 &&
                            !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                        ) {
                            event.accepted = true;
                            keyCatcher.openSignIn();
                            root.errorText = "";
                            root.typedPassword += event.text;
                            if (root.typedPassword.length >= 4) autoSubmitTimer.restart();
                            return;
                        }
                        return;
                    }

                    // Stage 2 (Sign-In)
                    signInIdleTimer.restart();

                    if (event.key === Qt.Key_Space || event.text === " ") {
                        event.accepted = true;
                        return;
                    }
                    if (event.key === Qt.Key_Backspace) {
                        event.accepted = true;
                        if (root.typedPassword.length > 0) {
                            root.typedPassword = root.typedPassword.slice(0, -1);
                            if (root.typedPassword.length >= 4) autoSubmitTimer.restart();
                            else autoSubmitTimer.stop();
                        }
                        return;
                    }
                    if (event.key === Qt.Key_Escape) {
                        event.accepted = true;
                        if (root.typedPassword.length > 0) {
                            autoSubmitTimer.stop();
                            root.typedPassword = "";
                            root.errorText = "";
                        } else {
                            keyCatcher.closeSignIn();
                        }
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
                        if (root.typedPassword.length >= 4) autoSubmitTimer.restart();
                        else autoSubmitTimer.stop();
                    }
                }

                // =====================================================
                // STAGE 2: WINDOWS SIGN-IN LAYER (168x168 PP + Name + Boxless Auth)
                // =====================================================
                Item {
                    id: signInLayer
                    anchors.fill: parent
                    opacity: keyCatcher.signInOpen ? 1.0 : 0.0
                    visible: opacity > 0.01

                    Behavior on opacity {
                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                    }

                    // Clean flat dark scrim behind Sign-In (zero blur)
                    Rectangle {
                        anchors.fill: parent
                        color: root.darkTheme ? "#000000" : "#ffffff"
                        opacity: keyCatcher.hasWallReady ? 0.56 : 0.0
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            signInIdleTimer.restart();
                            keyCatcher.forceActiveFocus();
                        }
                    }

                    // Invisible 72px top-edge strip: click or drag down returns to Curtain
                    MouseArea {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 72
                        property real pressY: 0
                        property bool draggedDown: false

                        onPressed: function(mouse) {
                            pressY = mouse.y;
                            draggedDown = false;
                            signInIdleTimer.restart();
                            keyCatcher.forceActiveFocus();
                        }
                        onPositionChanged: function(mouse) {
                            if (!pressed) return;
                            if ((mouse.y - pressY) > 36) draggedDown = true;
                        }
                        onReleased: function(mouse) {
                            const dy = mouse.y - pressY;
                            if (draggedDown || Math.abs(dy) < 12) {
                                keyCatcher.closeSignIn();
                            }
                        }
                    }

                    // Centered Windows Account Block
                    Column {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: -16
                        spacing: 16

                        // 1. Account Profile Photo (168x168 sharp Metro square)
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 168
                            height: 168
                            radius: 0
                            color: root.accentColor
                            border.width: 2
                            border.color: keyCatcher.hasWallReady ? Qt.rgba(1, 1, 1, 0.35) : root.borderColor
                            clip: true

                            Image {
                                id: greetAvatarImg
                                anchors.fill: parent
                                source: root.avatarUrl
                                sourceSize: Qt.size(336, 336)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                smooth: true
                                visible: root.hasAvatar && status === Image.Ready
                            }

                            Text {
                                visible: !root.hasAvatar || greetAvatarImg.status !== Image.Ready
                                anchors.centerIn: parent
                                text: root.targetUser.substring(0, 2).toUpperCase()
                                color: "#ffffff"
                                font.family: root.fontLight
                                font.pixelSize: 58
                                font.weight: Font.Light
                            }
                        }

                        // 2. Account Name
                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.targetUser
                            color: keyCatcher.fgMain
                            font.family: root.fontLight
                            font.pixelSize: 34
                            font.weight: Font.Light
                        }

                        // 3. Minimal Boxless Password Squares / IBM Carbon Fingerprint
                        Item {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 420
                            height: 48

                            // Mode 1: Typing password -> ONLY password squares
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
                                        color: root.authenticating ? root.accentColor : keyCatcher.fgMain
                                    }
                                }
                            }

                            // Mode 2: Idle -> ONLY IBM Carbon fingerprint logo (tap to rescan)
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
                                        source: root.carbonUri(root.fpBody, root.fpPromptActive ? root.accentColor : keyCatcher.fgMuted)
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            signInIdleTimer.restart();
                                            root.rescanFingerprint();
                                            keyCatcher.forceActiveFocus();
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // =====================================================
                // STAGE 1: WINDOWS SLIDE-UP CURTAIN (Stacked Bold Clock + Date)
                // =====================================================
                Item {
                    id: curtainLayer
                    width: parent.width
                    height: parent.height
                    y: keyCatcher.draggingCurtain
                        ? keyCatcher.curtainDragY
                        : (keyCatcher.signInOpen ? -height : 0)
                    opacity: keyCatcher.signInOpen
                        ? 0.0
                        : Math.max(0.25, 1.0 - (Math.abs(y) / Math.max(1, height * 0.75)))
                    visible: !keyCatcher.signInOpen || y > -height + 2

                    Behavior on y {
                        enabled: !keyCatcher.draggingCurtain
                        NumberAnimation { duration: 280; easing.type: Easing.OutCubic }
                    }
                    Behavior on opacity {
                        enabled: !keyCatcher.draggingCurtain
                        NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                    }

                    // Drag / swipe up, scroll up, or click anywhere to slide up curtain
                    MouseArea {
                        anchors.fill: parent
                        property real startY: 0

                        onPressed: function(mouse) {
                            startY = mouse.y;
                            keyCatcher.draggingCurtain = true;
                            keyCatcher.curtainDragY = 0;
                            keyCatcher.forceActiveFocus();
                        }
                        onPositionChanged: function(mouse) {
                            if (!pressed) return;
                            const dy = mouse.y - startY;
                            keyCatcher.curtainDragY = Math.min(0, dy);
                        }
                        onReleased: function(mouse) {
                            const dy = mouse.y - startY;
                            keyCatcher.draggingCurtain = false;
                            if (dy < -70 || Math.abs(dy) < 12) {
                                keyCatcher.openSignIn();
                            } else {
                                keyCatcher.curtainDragY = 0;
                            }
                        }
                        onWheel: function(wheel) {
                            if (wheel.angleDelta.y !== 0) {
                                keyCatcher.openSignIn();
                            }
                        }
                    }

                    // Center: Stacked Bold Clock & 2-Line Date
                    Column {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: -42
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
                                color: keyCatcher.fgMain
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
                                color: keyCatcher.fgMain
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
                                color: keyCatcher.fgMain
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
                                color: keyCatcher.fgMuted
                                opacity: 0.92
                                font.family: root.fontFamily
                                font.pixelSize: 15
                                font.weight: Font.Medium
                            }
                        }
                    }

                    // Bottom subtle slide-up chevron (IBM Carbon chevron-up)
                    Image {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 28
                        width: 18
                        height: 18
                        sourceSize: Qt.size(36, 36)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        opacity: 0.48
                        source: root.carbonUri(root.chevUpBody, keyCatcher.fgMain)
                    }
                }
            }
        }
    }
}
