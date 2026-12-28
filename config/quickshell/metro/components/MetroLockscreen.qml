import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam
import "../services"

Scope {
    id: root

    property string typedPassword: ""
    property string pendingPassword: ""
    property bool authenticating: false
    property bool lockoutDetected: false
    property bool fpUnavailable: false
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

    function lockNow() {
        authWatchdog.stop();
        autoSubmitTimer.stop();
        fpRetryTimer.stop();
        typedPassword = "";
        pendingPassword = "";
        authenticating = false;
        lockoutDetected = false;
        fpUnavailable = false;
        errorText = "";
        ThemeState.screenLocked = true;
        sessionLock.locked = true;
        if (pam.active) pam.abort();
        pam.start();
        if (fpProc.running) fpProc.running = false;
        fpStartTimer.restart();
    }

    function unlockNow() {
        authWatchdog.stop();
        autoSubmitTimer.stop();
        fpStartTimer.stop();
        fpRetryTimer.stop();
        if (fpProc.running) fpProc.running = false;
        typedPassword = "";
        pendingPassword = "";
        authenticating = false;
        lockoutDetected = false;
        errorText = "";
        if (pam.active) pam.abort();
        sessionLock.locked = false;
        ThemeState.dpmsAsleep = false;
        ThemeState.screenLocked = false;
    }

    Connections {
        target: ThemeState
        function onDpmsAsleepChanged() {
            if (ThemeState.dpmsAsleep) {
                autoSubmitTimer.stop();
                fpStartTimer.stop();
                fpRetryTimer.stop();
                if (fpProc.running) fpProc.running = false;
                root.typedPassword = "";
                root.errorText = "";
            } else if (sessionLock.locked && !root.fpUnavailable && !fpProc.running) {
                fpStartTimer.restart();
            }
        }
    }

    Timer {
        id: fpStartTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (sessionLock.locked && !ThemeState.dpmsAsleep && !root.fpUnavailable && !fpProc.running) {
                fpProc.running = true;
            }
        }
    }

    Timer {
        id: fpRetryTimer
        interval: 900
        repeat: false
        onTriggered: {
            if (sessionLock.locked && !ThemeState.dpmsAsleep && !root.fpUnavailable && !fpProc.running) {
                fpProc.running = true;
            }
        }
    }

    function checkFpLine(rawLine) {
        const line = (rawLine || "").trim().toLowerCase();
        if (!line) return;
        if (
            line.includes("no fingerprints enrolled") ||
            line.includes("no-enrolled-prints") ||
            line.includes("no devices available") ||
            line.includes("listenrolledfingers")
        ) {
            root.fpUnavailable = true;
            fpRetryTimer.stop();
            return;
        }
        if (line.includes("verify-match")) {
            root.unlockNow();
        } else if (line.includes("verify-no-match")) {
            root.errorText = "Fingerprint didn't match";
        } else if (line.includes("verify-retry-scan") || line.includes("finger-not-centered") || line.includes("swipe-too-short")) {
            root.errorText = "Scan fingerprint again";
        }
    }

    // Parallel fingerprint verification via fprintd-verify (-f any checks ALL enrolled fingers)
    Process {
        id: fpProc
        command: ["fprintd-verify", "-f", "any", SystemState.userName]
        stdout: SplitParser {
            onRead: function(data) { root.checkFpLine(data); }
        }
        stderr: SplitParser {
            onRead: function(data) { root.checkFpLine(data); }
        }
        onExited: function(exitCode) {
            if (!sessionLock.locked) return;
            if (exitCode === 0) {
                root.unlockNow();
            } else if (!root.fpUnavailable) {
                fpRetryTimer.restart();
            }
        }
    }

    // Auto-submit password 1.1s after typing stops (requires 4+ chars; Enter submits any length)
    Timer {
        id: autoSubmitTimer
        interval: 1100
        repeat: false
        onTriggered: {
            if (sessionLock.locked && !root.authenticating && root.typedPassword.length >= 4) {
                root.submitPassword(root.typedPassword);
            }
        }
    }

    // 8s safety watchdog
    Timer {
        id: authWatchdog
        interval: 8000
        repeat: false
        onTriggered: {
            if (root.authenticating) {
                if (pam.active) pam.abort();
                root.authenticating = false;
                root.pendingPassword = "";
                root.typedPassword = "";
                root.errorText = "Try typing again";
                if (sessionLock.locked) pam.start();
            }
        }
    }

    PamContext {
        id: pam
        config: "hyprlock"
        user: SystemState.userName

        onPamMessage: {
            const msg = (pam.message || "").toLowerCase();
            if (msg.includes("locked") || msg.includes("faillock") || msg.includes("consecutive") || msg.includes("too many") || msg.includes("account")) {
                root.lockoutDetected = true;
            }
        }

        onResponseRequiredChanged: {
            if (responseRequired && root.pendingPassword.length > 0) {
                const pw = root.pendingPassword;
                root.pendingPassword = "";
                pam.respond(pw);
            }
        }

        onCompleted: function(result) {
            authWatchdog.stop();
            root.authenticating = false;
            root.pendingPassword = "";
            if (result === PamResult.Success) {
                root.unlockNow();
            } else {
                root.typedPassword = "";
                root.errorText = root.lockoutDetected
                    ? "Account locked (wait 10 min)"
                    : "Incorrect password";
                root.lockoutDetected = false;
                if (sessionLock.locked) {
                    pam.start();
                }
            }
        }

        onError: function() {
            authWatchdog.stop();
            root.authenticating = false;
            root.pendingPassword = "";
            root.typedPassword = "";
            root.errorText = root.lockoutDetected
                ? "Account locked (wait 10 min)"
                : "Authentication failed, try again";
            root.lockoutDetected = false;
            if (sessionLock.locked) {
                pam.start();
            }
        }
    }

    function submitPassword(pw) {
        if (!sessionLock.locked || authenticating || !pw || pw.length === 0) return;
        autoSubmitTimer.stop();
        errorText = "";
        lockoutDetected = false;
        authenticating = true;
        authWatchdog.restart();

        if (pam.responseRequired) {
            pam.respond(pw);
        } else {
            pendingPassword = pw;
            if (!pam.active && !pam.start()) {
                authWatchdog.stop();
                authenticating = false;
                pendingPassword = "";
                typedPassword = "";
                errorText = "Failed to start PAM";
            }
        }
    }

    WlSessionLock {
        id: sessionLock

        surface: Component {
            WlSessionLockSurface {
                id: lockSurface

                Rectangle {
                    id: keyCatcher
                    anchors.fill: parent
                    color: ThemeState.bgSolid
                    focus: true

                    // Windows 2-stage state: false = Curtain (Clock + Media), true = Sign-In (Avatar + Name + Password/FP)
                    property bool signInOpen: false
                    property bool draggingCurtain: false
                    property real curtainDragY: 0
                    property real mediaPos: 0
                    property real mediaLen: 0
                    readonly property real mediaRatio: mediaLen > 0 ? Math.max(0, Math.min(1, mediaPos / mediaLen)) : 0
                    readonly property bool hasWallpaper: ThemeState.wallpaperPath.length > 0
                    readonly property color fgMain: hasWallpaper ? "#ffffff" : ThemeState.text
                    readonly property color fgMuted: hasWallpaper ? Qt.rgba(1, 1, 1, 0.72) : ThemeState.textMuted

                    function openSignIn() {
                        signInOpen = true;
                        draggingCurtain = false;
                        curtainDragY = 0;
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

                    function syncMediaProgress() {
                        const p = SystemState.activePlayer;
                        if (!p) {
                            mediaPos = 0;
                            mediaLen = 0;
                            return;
                        }
                        const len = Number(p.length);
                        const pos = Number(p.position);
                        mediaLen = (Number.isFinite(len) && len > 0) ? len : 0;
                        mediaPos = (Number.isFinite(pos) && pos >= 0) ? Math.min(pos, mediaLen > 0 ? mediaLen : pos) : 0;
                    }

                    Component.onCompleted: {
                        signInOpen = false;
                        draggingCurtain = false;
                        curtainDragY = 0;
                        forceActiveFocus();
                        syncMediaProgress();
                    }

                    // Return gently to Clock Curtain after 30s idle on Sign-In with empty password
                    Timer {
                        id: signInIdleTimer
                        interval: 30000
                        repeat: false
                        onTriggered: {
                            if (keyCatcher.signInOpen && root.typedPassword.length === 0 && !root.authenticating) {
                                keyCatcher.closeSignIn();
                            }
                        }
                    }

                    Connections {
                        target: ThemeState
                        function onDpmsAsleepChanged() {
                            if (ThemeState.dpmsAsleep) {
                                keyCatcher.signInOpen = false;
                                keyCatcher.draggingCurtain = false;
                                keyCatcher.curtainDragY = 0;
                                signInIdleTimer.stop();
                            }
                        }
                    }

                    Connections {
                        target: root
                        function onErrorTextChanged() {
                            if (root.errorText.length > 0 && !keyCatcher.signInOpen) {
                                keyCatcher.openSignIn();
                            }
                        }
                    }

                    Timer {
                        interval: 1000
                        repeat: true
                        triggeredOnStart: true
                        running: sessionLock.locked && SystemState.hasPlayer && SystemState.isPlaying
                        onTriggered: keyCatcher.syncMediaProgress()
                    }

                    Connections {
                        target: SystemState
                        function onActivePlayerChanged() { keyCatcher.syncMediaProgress(); }
                        function onMusicTrackTitleChanged() { keyCatcher.syncMediaProgress(); }
                        function onIsPlayingChanged() { keyCatcher.syncMediaProgress(); }
                    }

                    Connections {
                        target: SystemState.activePlayer
                        ignoreUnknownSignals: true
                        function onPositionChanged() { keyCatcher.syncMediaProgress(); }
                        function onLengthChanged() { keyCatcher.syncMediaProgress(); }
                    }

                    Timer {
                        interval: 80
                        running: true
                        repeat: false
                        onTriggered: keyCatcher.forceActiveFocus()
                    }

                    // =====================================================
                    // SHARED BACKGROUND LAYER (100% Opaque Wallpaper / Metro Canvas)
                    // =====================================================
                    Image {
                        id: lockWallImg
                        anchors.fill: parent
                        source: keyCatcher.hasWallpaper ? ("file://" + ThemeState.wallpaperPath) : ""
                        fillMode: ThemeState.wallpaperFit === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                        smooth: true
                        visible: keyCatcher.hasWallpaper && status === Image.Ready && !ThemeState.monochromeMode
                    }

                    MultiEffect {
                        anchors.fill: lockWallImg
                        source: lockWallImg
                        saturation: -1.0
                        visible: keyCatcher.hasWallpaper && lockWallImg.status === Image.Ready && ThemeState.monochromeMode
                    }

                    // Subtle accent gradient when no wallpaper image is set
                    Rectangle {
                        visible: !keyCatcher.hasWallpaper
                        anchors.fill: parent
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: "transparent" }
                            GradientStop {
                                position: 1.0
                                color: Qt.rgba(
                                    Qt.color(ThemeState.accentColor).r,
                                    Qt.color(ThemeState.accentColor).g,
                                    Qt.color(ThemeState.accentColor).b,
                                    ThemeState.darkTheme ? 0.14 : 0.10
                                )
                            }
                        }
                    }

                    // Smooth dark scrim revealed behind Stage 2 (Sign-In)
                    Rectangle {
                        anchors.fill: parent
                        color: "#000000"
                        opacity: keyCatcher.signInOpen
                            ? (keyCatcher.hasWallpaper ? 0.62 : 0.30)
                            : (keyCatcher.hasWallpaper ? 0.28 : 0.0)
                        Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                    }

                    // =====================================================
                    // KEYBOARD INPUT (Works seamlessly on Curtain & Sign-In)
                    // =====================================================
                    Keys.onPressed: function(event) {
                        if (root.authenticating) {
                            event.accepted = true;
                            return;
                        }
                        // First keypress while screen was off (DPMS asleep) only wakes display
                        if (ThemeState.dpmsAsleep) {
                            event.accepted = true;
                            ThemeState.dpmsAsleep = false;
                            return;
                        }
                        if (keyCatcher.signInOpen) {
                            signInIdleTimer.restart();
                        }

                        // Space / Up / Enter on Curtain -> slide up smoothly to Sign-In
                        if (!keyCatcher.signInOpen && (
                            event.key === Qt.Key_Space || event.text === " " ||
                            event.key === Qt.Key_Return || event.key === Qt.Key_Enter ||
                            event.key === Qt.Key_Up
                        )) {
                            event.accepted = true;
                            keyCatcher.openSignIn();
                            return;
                        }

                        // Spacebar while already on Sign-In is ignored (safe wake key)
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
                            if (root.typedPassword.length > 0 || root.errorText.length > 0) {
                                autoSubmitTimer.stop();
                                root.typedPassword = "";
                                root.errorText = "";
                            } else if (keyCatcher.signInOpen) {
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

                        // Printable character: auto-open Sign-In curtain AND capture first letter immediately!
                        if (
                            event.text &&
                            event.text.length === 1 &&
                            event.text.charCodeAt(0) > 32 &&
                            !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
                        ) {
                            event.accepted = true;
                            if (!keyCatcher.signInOpen) {
                                keyCatcher.openSignIn();
                            }
                            root.errorText = "";
                            root.typedPassword += event.text;
                            if (root.typedPassword.length >= 4) {
                                autoSubmitTimer.restart();
                            } else {
                                autoSubmitTimer.stop();
                            }
                        }
                    }

                    // =====================================================
                    // STAGE 2: WINDOWS-STYLE SIGN-IN SCREEN (Avatar -> Name -> Password / Fingerprint)
                    // =====================================================
                    Item {
                        id: signInLayer
                        anchors.fill: parent
                        opacity: keyCatcher.signInOpen ? 1.0 : 0.0
                        scale: keyCatcher.signInOpen ? 1.0 : 0.96
                        visible: opacity > 0.01

                        Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }
                        Behavior on scale { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

                        MouseArea {
                            anchors.fill: parent
                            onPressed: {
                                if (ThemeState.dpmsAsleep) ThemeState.dpmsAsleep = false;
                                signInIdleTimer.restart();
                                keyCatcher.forceActiveFocus();
                            }
                        }

                        // Invisible top-edge strip: click or swipe down from top of screen to return to Clock Curtain
                        MouseArea {
                            anchors.top: parent.top
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: 72
                            property real pressY: 0
                            property bool draggedDown: false

                            onPressed: function(mouse) {
                                if (ThemeState.dpmsAsleep) {
                                    ThemeState.dpmsAsleep = false;
                                    return;
                                }
                                pressY = mouse.y;
                                draggedDown = false;
                                signInIdleTimer.restart();
                                keyCatcher.forceActiveFocus();
                            }

                            onPositionChanged: function(mouse) {
                                if (!pressed) return;
                                if ((mouse.y - pressY) > 36) {
                                    draggedDown = true;
                                }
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
                                color: ThemeState.hiAccent
                                border.width: 2
                                border.color: keyCatcher.hasWallpaper ? Qt.rgba(1, 1, 1, 0.35) : ThemeState.border
                                clip: true

                                Image {
                                    id: lockAvatarImg
                                    anchors.fill: parent
                                    source: ThemeState.avatarPath.length > 0 ? ("file://" + ThemeState.avatarPath) : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    smooth: true
                                    visible: ThemeState.avatarPath.length > 0 && status === Image.Ready && !ThemeState.monochromeMode
                                }

                                MultiEffect {
                                    anchors.fill: lockAvatarImg
                                    source: lockAvatarImg
                                    saturation: -1.0
                                    visible: ThemeState.avatarPath.length > 0 && lockAvatarImg.status === Image.Ready && ThemeState.monochromeMode
                                }

                                Text {
                                    visible: ThemeState.avatarPath.length === 0 || lockAvatarImg.status !== Image.Ready
                                    anchors.centerIn: parent
                                    text: SystemState.userName.substring(0, 2).toUpperCase()
                                    color: ThemeState.hiAccentText
                                    font.family: ThemeState.fontLight
                                    font.pixelSize: 58
                                    font.weight: Font.Light
                                }
                            }

                            // 2. Account Name
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: SystemState.userName
                                color: keyCatcher.fgMain
                                font.family: ThemeState.fontLight
                                font.pixelSize: 34
                                font.weight: Font.Light
                            }

                            // 3. Minimal Boxless Password Squares / Fingerprint-Only Indicator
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
                                            color: root.authenticating ? ThemeState.hiAccent : keyCatcher.fgMain
                                        }
                                    }
                                }

                                // Mode 2: Idle -> ONLY fingerprint logo (or brief error text)
                                Item {
                                    anchors.centerIn: parent
                                    width: parent.width
                                    height: 44
                                    visible: root.typedPassword.length === 0

                                    Text {
                                        visible: root.errorText.length > 0
                                        anchors.centerIn: parent
                                        text: root.errorText
                                        color: ThemeState.dangerColor
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 15
                                        font.weight: Font.Medium
                                    }

                                    Image {
                                        visible: root.errorText.length === 0 && !root.fpUnavailable
                                        anchors.centerIn: parent
                                        width: 32
                                        height: 32
                                        sourceSize: Qt.size(64, 64)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        opacity: root.authenticating ? 0.45 : (fpProc.running ? 1.0 : 0.42)
                                        Behavior on opacity { NumberAnimation { duration: 180 } }
                                        source: MetroIcons.uri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (fpProc.running ? ThemeState.hiAccent.toString() : keyCatcher.fgMuted.toString()) +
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
                                }
                            }
                        }
                    }

                    // =====================================================
                    // STAGE 1: WINDOWS SLIDE-UP CURTAIN (Clock + Date + Media Player)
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
                            NumberAnimation { duration: 300; easing.type: Easing.OutCubic }
                        }
                        Behavior on opacity {
                            enabled: !keyCatcher.draggingCurtain
                            NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                        }

                        // Drag UP / Click / Scroll UP anywhere on Curtain to reveal Sign-In
                        MouseArea {
                            id: curtainDragArea
                            anchors.fill: parent
                            hoverEnabled: true
                            property real pressY: 0
                            property bool moved: false

                            onPressed: function(mouse) {
                                if (ThemeState.dpmsAsleep) {
                                    ThemeState.dpmsAsleep = false;
                                    return;
                                }
                                pressY = mouse.y;
                                moved = false;
                                keyCatcher.draggingCurtain = true;
                                keyCatcher.curtainDragY = 0;
                                keyCatcher.forceActiveFocus();
                            }

                            onPositionChanged: function(mouse) {
                                if (ThemeState.dpmsAsleep) {
                                    ThemeState.dpmsAsleep = false;
                                }
                                if (!pressed) return;
                                const dy = mouse.y - pressY;
                                if (Math.abs(dy) > 8) moved = true;
                                keyCatcher.curtainDragY = Math.min(0, dy);
                            }

                            onReleased: {
                                if (!keyCatcher.draggingCurtain) return;
                                const dragged = keyCatcher.curtainDragY;
                                keyCatcher.draggingCurtain = false;
                                if (!moved || dragged < -85) {
                                    keyCatcher.openSignIn();
                                } else {
                                    keyCatcher.curtainDragY = 0;
                                }
                            }

                            onCanceled: {
                                keyCatcher.draggingCurtain = false;
                                keyCatcher.curtainDragY = 0;
                            }
                        }

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: function(ev) {
                                if (!keyCatcher.signInOpen && (ev.angleDelta.y > 0 || ev.pixelDelta.y > 0)) {
                                    keyCatcher.openSignIn();
                                    ev.accepted = true;
                                }
                            }
                        }

                        // === CENTER: STACKED BOLD CLOCK, 2-LINE DATE & MEDIA PLAYER ===
                        Column {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.verticalCenterOffset: SystemState.hasPlayer ? -42 : -30
                            spacing: 14

                            Column {
                                anchors.horizontalCenter: parent.horizontalCenter
                                spacing: -28

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: {
                                        const parts = String(SystemState.timeStr || "00:00").split(":");
                                        return parts[0] || "00";
                                    }
                                    color: keyCatcher.fgMain
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 136
                                    font.weight: Font.Bold
                                    font.letterSpacing: 2
                                    lineHeight: 0.9
                                    lineHeightMode: Text.ProportionalHeight
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: {
                                        const parts = String(SystemState.timeStr || "00:00").split(":");
                                        return parts[1] || "00";
                                    }
                                    color: keyCatcher.fgMain
                                    font.family: ThemeState.fontFamily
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
                                        const raw = String(SystemState.dateStr || "");
                                        const comma = raw.indexOf(",");
                                        return comma > 0 ? raw.slice(0, comma).trim() : raw;
                                    }
                                    color: keyCatcher.fgMain
                                    opacity: 0.92
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 19
                                    font.weight: Font.DemiBold
                                }

                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: {
                                        const raw = String(SystemState.dateStr || "");
                                        const comma = raw.indexOf(",");
                                        if (comma < 0) return "";
                                        const rest = raw.slice(comma + 1).trim().split(/\s+/);
                                        if (rest.length >= 3) return rest[0] + " " + rest[1].slice(0, 3) + " " + rest[2];
                                        if (rest.length >= 2) return rest[0] + " " + rest[1].slice(0, 3);
                                        return rest.join(" ");
                                    }
                                    color: keyCatcher.fgMuted
                                    opacity: 0.92
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 15
                                    font.weight: Font.Medium
                                }
                            }

                            // === BOXLESS MINI MEDIA PLAYER (ONLY WHEN MEDIA ACTIVE) ===
                            Column {
                                visible: SystemState.hasPlayer
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 320
                                topPadding: 18
                                spacing: 10

                                // Thumbnail + Title + Artist
                                Row {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    spacing: 12

                                    Rectangle {
                                        width: 44
                                        height: 44
                                        radius: 0
                                        color: Qt.rgba(0, 0, 0, 0.35)
                                        border.width: 1
                                        border.color: Qt.rgba(1, 1, 1, 0.18)
                                        clip: true
                                        visible: lockMediaArtImg.status === Image.Ready

                                        Image {
                                            id: lockMediaArtImg
                                            anchors.fill: parent
                                            source: SystemState.musicArtUrl
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            smooth: true
                                            visible: status === Image.Ready && !ThemeState.monochromeMode
                                        }

                                        MultiEffect {
                                            anchors.fill: lockMediaArtImg
                                            source: lockMediaArtImg
                                            saturation: -1.0
                                            visible: lockMediaArtImg.status === Image.Ready && ThemeState.monochromeMode
                                        }
                                    }

                                    Column {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: lockMediaArtImg.status === Image.Ready ? 248 : 300
                                        spacing: 2

                                        Text {
                                            width: parent.width
                                            horizontalAlignment: lockMediaArtImg.status === Image.Ready ? Text.AlignLeft : Text.AlignHCenter
                                            text: SystemState.musicTrackTitle
                                            textFormat: Text.PlainText
                                            color: keyCatcher.fgMain
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 15
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            visible: SystemState.musicArtist.length > 0 && SystemState.musicArtist !== SystemState.musicTrackTitle
                                            width: parent.width
                                            horizontalAlignment: lockMediaArtImg.status === Image.Ready ? Text.AlignLeft : Text.AlignHCenter
                                            text: SystemState.musicArtist
                                            textFormat: Text.PlainText
                                            color: keyCatcher.fgMuted
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 12
                                            font.weight: Font.Normal
                                            elide: Text.ElideRight
                                        }
                                    }
                                }

                                Row {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    spacing: 26

                                    Item {
                                        width: 42
                                        height: 42

                                        Image {
                                            anchors.centerIn: parent
                                            width: 22
                                            height: 22
                                            sourceSize: Qt.size(44, 44)
                                            smooth: true
                                            opacity: lockPrevM.containsMouse ? 1.0 : 0.78
                                            source: MetroIcons.uri(
                                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                                (lockPrevM.containsMouse ? ThemeState.hiAccent.toString() : keyCatcher.fgMain.toString()) +
                                                '"><polygon points="19 20 9 12 19 4 19 20"/><rect x="5" y="4" width="2.5" height="16"/></svg>'
                                            )
                                        }

                                        MouseArea {
                                            id: lockPrevM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                SystemState.mediaPrevious();
                                                keyCatcher.forceActiveFocus();
                                            }
                                        }
                                    }

                                    Item {
                                        width: 46
                                        height: 42

                                        Image {
                                            anchors.centerIn: parent
                                            width: 28
                                            height: 28
                                            sourceSize: Qt.size(56, 56)
                                            smooth: true
                                            source: MetroIcons.uri(
                                                SystemState.isPlaying
                                                    ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                                      (lockPlayM.containsMouse ? ThemeState.hiAccent.toString() : keyCatcher.fgMain.toString()) +
                                                      '"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>'
                                                    : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                                      (lockPlayM.containsMouse ? ThemeState.hiAccent.toString() : keyCatcher.fgMain.toString()) +
                                                      '"><polygon points="6 4 20 12 6 20 6 4"/></svg>'
                                            )
                                        }

                                        MouseArea {
                                            id: lockPlayM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                SystemState.toggleMediaPlay();
                                                keyCatcher.forceActiveFocus();
                                            }
                                        }
                                    }

                                    Item {
                                        width: 42
                                        height: 42

                                        Image {
                                            anchors.centerIn: parent
                                            width: 22
                                            height: 22
                                            sourceSize: Qt.size(44, 44)
                                            smooth: true
                                            opacity: lockNextM.containsMouse ? 1.0 : 0.78
                                            source: MetroIcons.uri(
                                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                                (lockNextM.containsMouse ? ThemeState.hiAccent.toString() : keyCatcher.fgMain.toString()) +
                                                '"><polygon points="5 4 15 12 5 20 5 4"/><rect x="16.5" y="4" width="2.5" height="16"/></svg>'
                                            )
                                        }

                                        MouseArea {
                                            id: lockNextM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                SystemState.mediaNext();
                                                keyCatcher.forceActiveFocus();
                                            }
                                        }
                                    }
                                }

                                Item {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 240
                                    height: 14

                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width
                                        height: lockSeekM.containsMouse && SystemState.activePlayer && SystemState.activePlayer.canSeek && keyCatcher.mediaLen > 0 ? 5 : 3
                                        radius: 0
                                        color: ThemeState.darkTheme ? Qt.rgba(1, 1, 1, 0.22) : Qt.rgba(0, 0, 0, 0.16)

                                        Rectangle {
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom
                                            width: Math.round(parent.width * keyCatcher.mediaRatio)
                                            radius: 0
                                            color: ThemeState.hiAccent
                                        }
                                    }

                                    MouseArea {
                                        id: lockSeekM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: (SystemState.activePlayer && SystemState.activePlayer.canSeek && keyCatcher.mediaLen > 0)
                                            ? Qt.PointingHandCursor
                                            : Qt.ArrowCursor

                                        function seekAt(mx) {
                                            const p = SystemState.activePlayer;
                                            if (!p || !p.canSeek || keyCatcher.mediaLen <= 0) return;
                                            const ratio = Math.max(0, Math.min(1, mx / width));
                                            const target = ratio * keyCatcher.mediaLen;
                                            p.position = target;
                                            keyCatcher.mediaPos = target;
                                        }

                                        onPressed: function(mouse) {
                                            seekAt(mouse.x);
                                            keyCatcher.forceActiveFocus();
                                        }
                                        onPositionChanged: function(mouse) {
                                            if (pressed) {
                                                seekAt(mouse.x);
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Subtle bottom swipe-up cue
                        Column {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 36
                            spacing: 4
                            opacity: 0.60

                            Image {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 18
                                height: 18
                                sourceSize: Qt.size(36, 36)
                                source: MetroIcons.uri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    keyCatcher.fgMain.toString() +
                                    '" stroke-width="2" stroke-linecap="square"><polyline points="18 15 12 9 6 15"/></svg>'
                                )
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Slide up to sign in"
                                color: keyCatcher.fgMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                            }
                        }
                    }
                }
            }
        }
    }
}
