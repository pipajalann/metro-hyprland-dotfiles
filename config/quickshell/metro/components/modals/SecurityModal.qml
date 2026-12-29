import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "../../services"
import "../common"

FloatingWindow {
    id: win

    title: "Metro Security"
    implicitWidth: 620
    implicitHeight: 560
    minimumSize: Qt.size(540, 500)
    maximumSize: Qt.size(720, 680)
    color: ThemeState.bg
    visible: ThemeState.securityModalOpen

    property string activeTab: ThemeState.securityModalTab || "fingerprint" // "fingerprint" | "password"
    property int fpRow: 0 // -1 = tabs, 0 = add button, 1..N = saved fingers
    property int doneBtn: 1 // 0 = add another, 1 = done
    property int pwRow: 0 // -1 = tabs, 0..2 = fields, 3 = show/update, 4 = auto-login
    property int pwCol: 1 // row 3: 0=show, 1=update
    property bool loadingStatus: false
    property bool hasDevice: false
    property string deviceName: ""
    property var enrolledFingers: []
    property bool autoLoginEnabled: false
    property bool autoLoginBusy: false

    // Fingerprint enrollment state (Windows Hello style — auto-assigns next free fprintd slot)
    property bool enrolling: false
    property bool enrollSuccess: false
    property int enrollStages: 0
    property string enrollStatusText: ""
    property bool enrollIsWarn: false
    property bool enrollPulse: false
    property string fpFeedbackText: ""
    property bool fpFeedbackError: false
    property bool fpBusy: false
    property bool grabArmed: false
    readonly property bool authLocked: enrolling || fpBusy || autoLoginBusy || pwBusy

    onAuthLockedChanged: {
        if (!authLocked && visible) {
            grabArmed = false;
            grabArmTimer.restart();
            rootFocusScope.forceActiveFocus();
        }
    }

    // Password form state
    property bool showPasswords: false
    property bool pwBusy: false
    property string pwFeedbackText: ""
    property bool pwFeedbackError: false
    property string _pendingCurPw: ""
    property string _pendingNewPw: ""

    // All 10 fprintd slot IDs (chosen silently behind the scenes — user never has to pick a finger)
    readonly property var allFingerSlots: [
        "right-index-finger",
        "right-thumb",
        "left-index-finger",
        "left-thumb",
        "right-middle-finger",
        "left-middle-finger",
        "right-ring-finger",
        "left-ring-finger",
        "right-little-finger",
        "left-little-finger"
    ]

    function nextFreeSlot() {
        for (let i = 0; i < allFingerSlots.length; i++) {
            const slot = allFingerSlots[i];
            if (enrolledFingers.indexOf(slot) < 0) return slot;
        }
        return "";
    }


    function refreshStatus() {
        loadingStatus = true;
        statusProc.running = false;
        statusProc.running = true;
    }

    function clearPasswordFields() {
        curPwField.text = "";
        newPwField.text = "";
        confPwField.text = "";
        _pendingCurPw = "";
        _pendingNewPw = "";
    }

    function closeDialog() {
        cancelEnrollment();
        enrollSuccess = false;
        clearPasswordFields();
        ThemeState.closeSecurityModal();
    }

    function startAddFinger() {
        if (enrolling || fpBusy || !hasDevice) return;
        const slot = nextFreeSlot();
        if (!slot) {
            fpFeedbackError = true;
            fpFeedbackText = "Maximum of 10 fingerprints reached. Remove one first.";
            return;
        }
        enrollSuccess = false;
        fpFeedbackText = "";
        fpFeedbackError = false;
        enrolling = true;
        enrollStages = 0;
        enrollIsWarn = false;
        enrollStatusText = "Confirm password if prompted, then touch the sensor";
        enrollProc.running = false;
        enrollProc.command = [ThemeState.metroCoreBin, "security-helper", "enroll", slot];
        enrollProc.running = true;
    }

    function cancelEnrollment() {
        if (enrollProc.running) {
            try { enrollProc.write("cancel\n"); } catch (e) {}
            enrollCancelTimer.restart();
        }
        enrolling = false;
    }

    function deleteFinger(fid) {
        if (fpBusy || enrolling) return;
        enrollSuccess = false;
        fpBusy = true;
        fpFeedbackText = "";
        fpFeedbackError = false;
        fpActionProc.running = false;
        fpActionProc.command = [ThemeState.metroCoreBin, "security-helper", "delete-finger", fid];
        fpActionProc.running = true;
    }

    function submitPasswordChange() {
        if (pwBusy) return;
        const cur = curPwField.text;
        const nw = newPwField.text;
        const cf = confPwField.text;
        pwFeedbackText = "";
        pwFeedbackError = false;
        if (!cur || cur.length === 0) {
            pwFeedbackError = true;
            pwFeedbackText = "Enter your current password";
            curPwField.forceActiveFocus();
            return;
        }
        if (!nw || nw.length < 4) {
            pwFeedbackError = true;
            pwFeedbackText = "New password must be at least 4 characters";
            newPwField.forceActiveFocus();
            return;
        }
        if (nw !== cf) {
            pwFeedbackError = true;
            pwFeedbackText = "New passwords do not match";
            confPwField.forceActiveFocus();
            return;
        }
        if (nw === cur) {
            pwFeedbackError = true;
            pwFeedbackText = "New password must be different from current password";
            return;
        }
        pwBusy = true;
        _pendingCurPw = cur;
        _pendingNewPw = nw;
        passwdProc.running = false;
        passwdProc.running = true;
    }

    function toggleAutoLogin() {
        if (autoLoginBusy) return;
        autoLoginBusy = true;
        const nextMode = autoLoginEnabled ? "off" : "on";
        autoLoginProc.running = false;
        autoLoginProc.command = [ThemeState.metroCoreBin, "security-helper", "autologin", nextMode];
        autoLoginProc.running = true;
    }

    onVisibleChanged: {
        if (!visible && ThemeState.securityModalOpen) {
            cancelEnrollment();
            enrollSuccess = false;
            clearPasswordFields();
            ThemeState.closeSecurityModal();
        }
    }

    function focusPwRow(r, col) {
        pwRow = Math.max(-1, Math.min(4, r));
        if (col !== undefined) pwCol = col;
        if (pwRow === 0) curPwField.forceActiveFocus();
        else if (pwRow === 1) newPwField.forceActiveFocus();
        else if (pwRow === 2) confPwField.forceActiveFocus();
        else rootFocusScope.forceActiveFocus();
    }

    function switchTab(nextTab, stayOnTabs) {
        if (nextTab !== "fingerprint") {
            cancelEnrollment();
            enrollSuccess = false;
        }
        activeTab = nextTab;
        if (nextTab === "fingerprint") {
            fpRow = stayOnTabs ? -1 : 0;
            rootFocusScope.forceActiveFocus();
        } else {
            focusPwRow(stayOnTabs ? -1 : 0, 1);
        }
    }

    function clampFpRow() {
        const maxRow = enrolledFingers.length;
        if (fpRow > maxRow) fpRow = maxRow;
    }

    function handleKey(event) {
        if (event.key === Qt.Key_Escape) {
            if (enrolling) cancelEnrollment();
            else if (enrollSuccess) { enrollSuccess = false; fpRow = 0; }
            else closeDialog();
            return true;
        }

        // Ctrl+Tab switches tabs from anywhere
        if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            switchTab(activeTab === "fingerprint" ? "password" : "fingerprint", false);
            return true;
        }

        if (activeTab === "fingerprint") {
            if (enrolling) {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    cancelEnrollment();
                    return true;
                }
                return false;
            }
            if (enrollSuccess) {
                const canAddMore = enrolledFingers.length < allFingerSlots.length;
                if (event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
                    if (canAddMore) doneBtn = (doneBtn === 0) ? 1 : 0;
                    else doneBtn = 1;
                    return true;
                }
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    if (doneBtn === 0 && canAddMore) startAddFinger();
                    else { enrollSuccess = false; fpRow = 0; }
                    return true;
                }
                return false;
            }

            // Overview state
            const maxRow = enrolledFingers.length;
            if (fpRow === -1) {
                if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                    switchTab("password", true);
                    return true;
                }
                if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    fpRow = 0;
                    return true;
                }
                return false;
            }
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
                fpRow = Math.max(-1, fpRow - 1);
                return true;
            }
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                fpRow = Math.min(maxRow, fpRow + 1);
                return true;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                if (fpRow === 0) startAddFinger();
                else if (fpRow >= 1 && fpRow <= enrolledFingers.length) deleteFinger(enrolledFingers[fpRow - 1]);
                return true;
            }
            return false;
        }

        // Password & Login tab (rootFocusScope handles rows -1, 3, 4; TextFields handle rows 0..2)
        if (pwRow === -1) {
            if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                switchTab("fingerprint", true);
                return true;
            }
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                focusPwRow(0);
                return true;
            }
            return false;
        }
        if (pwRow === 3) {
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
                focusPwRow(2);
                return true;
            }
            if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                focusPwRow(4);
                return true;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                submitPasswordChange();
                return true;
            }
            return false;
        }
        if (pwRow === 4) {
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab) {
                focusPwRow(3, 1);
                return true;
            }
            if (event.key === Qt.Key_Left) {
                if (autoLoginEnabled) toggleAutoLogin();
                return true;
            }
            if (event.key === Qt.Key_Right) {
                if (!autoLoginEnabled) toggleAutoLogin();
                return true;
            }
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                toggleAutoLogin();
                return true;
            }
            return false;
        }
        return false;
    }

    Connections {
        target: ThemeState
        function onSecurityModalBumpChanged() {
            const nextTab = ThemeState.securityModalTab || "fingerprint";
            win.grabArmed = false;
            grabArmTimer.restart();
            win.refreshStatus();
            win.switchTab(nextTab, false);
        }
    }

    Component.onCompleted: {
        grabArmed = false;
        grabArmTimer.restart();
        refreshStatus();
        switchTab(ThemeState.securityModalTab || "fingerprint", false);
    }

    Component.onDestruction: {
        if (enrollProc.running) {
            try { enrollProc.write("cancel\n"); } catch (e) {}
            enrollProc.running = false;
        }
        clearPasswordFields();
    }

    Timer {
        id: pulseTimer
        interval: 260
        repeat: false
        onTriggered: win.enrollPulse = false
    }

    Timer {
        id: grabArmTimer
        interval: 280
        repeat: false
        onTriggered: {
            if (win.visible) win.grabArmed = true;
        }
    }

    // Close automatically when clicking outside (paused while Polkit / enrollment / password update is active)
    HyprlandFocusGrab {
        active: win.visible && win.grabArmed && !win.authLocked
        windows: [win]
        onCleared: {
            if (win.grabArmed && !win.authLocked) {
                win.closeDialog();
            }
        }
    }

    Timer {
        id: enrollCancelTimer
        interval: 500
        repeat: false
        onTriggered: {
            if (enrollProc.running) enrollProc.running = false;
        }
    }

    // === BACKEND PROCESSES ===
    Process {
        id: statusProc
        property bool streamDone: false
        property bool exitDone: false
        property string outBuf: ""
        command: [ThemeState.metroCoreBin, "security-helper", "status"]
        function finalize() {
            if (!streamDone || !exitDone) return;
            win.loadingStatus = false;
            try {
                const res = JSON.parse(outBuf.trim() || "{}");
                win.hasDevice = !!res.hasDevice;
                win.deviceName = res.deviceName || "";
                win.enrolledFingers = Array.isArray(res.fingers) ? res.fingers : [];
                win.autoLoginEnabled = !!res.autoLogin;
                win.clampFpRow();
            } catch (e) {}
        }
        onStarted: { streamDone = false; exitDone = false; outBuf = ""; }
        stdout: StdioCollector {
            onStreamFinished: {
                statusProc.outBuf = text;
                statusProc.streamDone = true;
                statusProc.finalize();
            }
        }
        onExited: {
            statusProc.exitDone = true;
            statusProc.finalize();
        }
    }

    Process {
        id: enrollProc
        stdinEnabled: true
        stdout: SplitParser {
            onRead: function(line) {
                const raw = (line || "").trim();
                if (!raw) return;
                let msg = null;
                try { msg = JSON.parse(raw); } catch (e) { return; }
                if (msg.event === "start" || msg.event === "ready") {
                    win.enrollIsWarn = false;
                    win.enrollStatusText = msg.message || "Lift and rest your finger on the sensor";
                } else if (msg.event === "stage") {
                    win.enrollIsWarn = false;
                    win.enrollStages = Number(msg.stages) || (win.enrollStages + 1);
                    win.enrollStatusText = "Keep going, lift and touch again";
                    win.enrollPulse = true;
                    pulseTimer.restart();
                } else if (msg.event === "retry") {
                    win.enrollIsWarn = true;
                    win.enrollStatusText = msg.message || "Try touching the sensor again";
                } else if (msg.event === "done") {
                    enrollCancelTimer.stop();
                    win.enrolling = false;
                    if (msg.ok) {
                        win.enrollSuccess = true;
                        win.doneBtn = 1;
                        win.fpFeedbackError = false;
                        win.fpFeedbackText = "";
                        ThemeState.showToast("Fingerprint added");
                    } else if (!msg.cancelled) {
                        win.enrollSuccess = false;
                        win.fpFeedbackError = true;
                        win.fpFeedbackText = msg.message || "Setup failed";
                    }
                    win.refreshStatus();
                }
            }
        }
        onExited: {
            enrollCancelTimer.stop();
            if (win.enrolling) {
                win.enrolling = false;
                win.refreshStatus();
            }
        }
    }

    Process {
        id: fpActionProc
        property bool streamDone: false
        property bool exitDone: false
        property string outBuf: ""
        function finalize() {
            if (!streamDone || !exitDone) return;
            try {
                const res = JSON.parse(outBuf.trim() || "{}");
                win.fpFeedbackError = !res.ok;
                win.fpFeedbackText = res.ok ? "" : (res.message || "Failed");
                if (res.ok) ThemeState.showToast(res.message || "Fingerprint updated");
            } catch (e) {
                win.fpFeedbackError = true;
                win.fpFeedbackText = "Operation failed";
            }
            win.fpBusy = false;
            win.refreshStatus();
        }
        onStarted: { streamDone = false; exitDone = false; outBuf = ""; }
        stdout: StdioCollector {
            onStreamFinished: {
                fpActionProc.outBuf = text;
                fpActionProc.streamDone = true;
                fpActionProc.finalize();
            }
        }
        onExited: {
            fpActionProc.exitDone = true;
            fpActionProc.finalize();
        }
    }

    Process {
        id: passwdProc
        stdinEnabled: true
        property bool streamDone: false
        property bool exitDone: false
        property string outBuf: ""
        command: [ThemeState.metroCoreBin, "security-helper", "passwd"]
        function finalize() {
            if (!streamDone || !exitDone) return;
            try {
                const res = JSON.parse(outBuf.trim() || "{}");
                win.pwFeedbackError = !res.ok;
                win.pwFeedbackText = res.message || (res.ok ? "Password updated" : "Failed to update password");
                if (res.ok) {
                    win.clearPasswordFields();
                    ThemeState.showToast("Password updated");
                }
            } catch (e) {
                win.pwFeedbackError = true;
                win.pwFeedbackText = "Failed to update password";
            }
            win.pwBusy = false;
        }
        onStarted: {
            streamDone = false;
            exitDone = false;
            outBuf = "";
            const payload = JSON.stringify({
                current: win._pendingCurPw,
                new: win._pendingNewPw
            }) + "\n";
            win._pendingCurPw = "";
            win._pendingNewPw = "";
            passwdProc.write(payload);
        }
        stdout: StdioCollector {
            onStreamFinished: {
                passwdProc.outBuf = text;
                passwdProc.streamDone = true;
                passwdProc.finalize();
            }
        }
        onExited: {
            passwdProc.exitDone = true;
            passwdProc.finalize();
        }
    }

    Process {
        id: autoLoginProc
        property bool streamDone: false
        property bool exitDone: false
        property string outBuf: ""
        function finalize() {
            if (!streamDone || !exitDone) return;
            try {
                const res = JSON.parse(outBuf.trim() || "{}");
                if (typeof res.autoLogin === "boolean") {
                    win.autoLoginEnabled = res.autoLogin;
                }
                win.pwFeedbackError = !res.ok;
                win.pwFeedbackText = res.ok ? "" : (res.message || "");
                if (res.ok) ThemeState.showToast(res.message || "Auto-login updated");
            } catch (e) {}
            win.autoLoginBusy = false;
        }
        onStarted: { streamDone = false; exitDone = false; outBuf = ""; }
        stdout: StdioCollector {
            onStreamFinished: {
                autoLoginProc.outBuf = text;
                autoLoginProc.streamDone = true;
                autoLoginProc.finalize();
            }
        }
        onExited: {
            autoLoginProc.exitDone = true;
            autoLoginProc.finalize();
        }
    }

    // Reusable floating sharp Metro button (Open Minimal style)
    component MetroBtn: Rectangle {
        id: mb
        property string text: ""
        property bool primary: false
        property bool keyFocused: false
        property bool danger: false
        property int padX: 22
        property int btnHeight: 40
        property bool busy: false
        signal clicked()

        readonly property bool highlighted: primary || keyFocused || mbMouse.containsMouse

        implicitWidth: mbLbl.implicitWidth + (padX * 2)
        implicitHeight: btnHeight
        width: implicitWidth
        height: implicitHeight
        radius: 0
        opacity: busy ? 0.55 : 1.0
        color: danger
            ? ((primary || keyFocused || mbMouse.containsMouse) ? "#e51400" : "transparent")
            : (primary
                ? ((mbMouse.containsMouse || keyFocused) ? Qt.lighter(ThemeState.accentColor, 1.08) : ThemeState.accentColor)
                : ((mbMouse.containsMouse || keyFocused) ? ThemeState.surface2 : "transparent"))
        border.width: keyFocused ? 2 : 0
        border.color: ThemeState.text

        Behavior on color { ColorAnimation { duration: 90 } }

        Text {
            id: mbLbl
            anchors.centerIn: parent
            text: mb.text
            color: (mb.primary || (mb.danger && (mbMouse.containsMouse || mb.keyFocused)))
                ? "#ffffff"
                : (mb.danger ? "#e55b4d" : ((mbMouse.containsMouse || mb.keyFocused) ? ThemeState.text : ThemeState.textMuted))
            font.family: ThemeState.fontFamily
            font.pixelSize: 13
            font.letterSpacing: 0.6
            font.weight: (mb.primary || mb.keyFocused) ? Font.Bold : Font.Medium
        }

        MouseArea {
            id: mbMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: !mb.busy
            cursorShape: mb.busy ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: mb.clicked()
        }
    }

    // === UI LAYOUT (OPEN MINIMAL + WINDOWS HELLO) ===
    Rectangle {
        id: rootFocusScope
        anchors.fill: parent
        color: ThemeState.bg
        radius: 0
        focus: true
        border.width: 1
        border.color: ThemeState.border

        Keys.onPressed: function(event) {
            if (win.handleKey(event)) {
                event.accepted = true;
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 36
            spacing: 24

            // === PIVOT HEADER ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 28

                Item {
                    implicitWidth: fpTabTxt.implicitWidth
                    implicitHeight: fpTabTxt.implicitHeight + 6

                    Text {
                        id: fpTabTxt
                        text: "fingerprint"
                        color: (win.activeTab === "fingerprint" || fpTabM.containsMouse) ? ThemeState.text : ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 32
                        font.weight: Font.Light
                    }

                    Rectangle {
                        visible: win.activeTab === "fingerprint" && win.fpRow === -1 && !win.enrolling && !win.enrollSuccess
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 2
                        color: ThemeState.accentColor
                    }

                    MouseArea {
                        id: fpTabM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.switchTab("fingerprint", false)
                    }
                }

                Item {
                    implicitWidth: pwTabTxt.implicitWidth
                    implicitHeight: pwTabTxt.implicitHeight + 6

                    Text {
                        id: pwTabTxt
                        text: "password & login"
                        color: (win.activeTab === "password" || pwTabM.containsMouse) ? ThemeState.text : ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 32
                        font.weight: Font.Light
                    }

                    Rectangle {
                        visible: win.activeTab === "password" && win.pwRow === -1
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 2
                        color: ThemeState.accentColor
                    }

                    MouseArea {
                        id: pwTabM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.switchTab("password", false)
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: 34
                    height: 34
                    radius: 0
                    color: closeDlgM.containsMouse ? "#e51400" : "transparent"

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeDlgM.containsMouse ? "#ffffff" : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 15
                    }

                    MouseArea {
                        id: closeDlgM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.closeDialog()
                    }
                }
            }

            // =====================================================
            // TAB 1: FINGERPRINT (WINDOWS HELLO — NO FINGER PICKER)
            // =====================================================
            Item {
                visible: win.activeTab === "fingerprint"
                Layout.fillWidth: true
                Layout.fillHeight: true

                // State A: Live enrollment wizard
                ColumnLayout {
                    visible: win.enrolling
                    anchors.centerIn: parent
                    width: Math.min(parent.width, 400)
                    spacing: 22

                    Image {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 92
                        Layout.preferredHeight: 92
                        sourceSize: Qt.size(184, 184)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph(
                            "fingerprint",
                            win.enrollIsWarn ? "#f0a30a" : (win.enrollPulse ? ThemeState.text : ThemeState.accentColor)
                        )
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: win.enrollStages === 0 ? "Touch the fingerprint sensor" : "Keep touching the sensor"
                        color: ThemeState.text
                        font.family: ThemeState.fontLight
                        font.pixelSize: 28
                        font.weight: Font.Light
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: win.enrollStatusText
                        color: win.enrollIsWarn ? "#f0a30a" : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 14
                        wrapMode: Text.WordWrap
                    }

                    // Crisp sharp progress bar
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.topMargin: 4
                        height: 4
                        radius: 0
                        color: ThemeState.border

                        Rectangle {
                            height: parent.height
                            width: parent.width * Math.min(0.92, win.enrollStages / 8.0)
                            color: win.enrollIsWarn ? "#f0a30a" : ThemeState.accentColor
                            Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    MetroBtn {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.topMargin: 8
                        text: "CANCEL"
                        danger: true
                        keyFocused: win.enrolling
                        onClicked: win.cancelEnrollment()
                    }
                }

                // State B: Enrollment complete ("All set!")
                ColumnLayout {
                    visible: !win.enrolling && win.enrollSuccess
                    anchors.centerIn: parent
                    width: Math.min(parent.width, 400)
                    spacing: 20

                    Image {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 76
                        Layout.preferredHeight: 76
                        sourceSize: Qt.size(152, 152)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("checkmark", ThemeState.accentColor)
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: "All set!"
                        color: ThemeState.text
                        font.family: ThemeState.fontLight
                        font.pixelSize: 32
                        font.weight: Font.Light
                    }

                    Text {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: "Use your fingerprint to unlock this laptop."
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 14
                        wrapMode: Text.WordWrap
                    }

                    Row {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.topMargin: 10
                        spacing: 12

                        MetroBtn {
                            visible: win.enrolledFingers.length < win.allFingerSlots.length
                            text: "ADD ANOTHER"
                            keyFocused: win.enrollSuccess && win.doneBtn === 0
                            onClicked: win.startAddFinger()
                        }

                        MetroBtn {
                            text: "DONE"
                            primary: true
                            keyFocused: win.enrollSuccess && win.doneBtn === 1
                            onClicked: { win.enrollSuccess = false; win.fpRow = 0; }
                        }
                    }
                }

                // State C: Main overview (Windows Hello style)
                ColumnLayout {
                    visible: !win.enrolling && !win.enrollSuccess
                    anchors.fill: parent
                    spacing: 22

                    // Error banner (only on error)
                    Text {
                        visible: win.fpFeedbackText.length > 0
                        Layout.fillWidth: true
                        text: win.fpFeedbackText
                        color: win.fpFeedbackError ? "#e51400" : ThemeState.accentColor
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
                        wrapMode: Text.WordWrap
                    }

                    // Hero centered when 0 enrolled or no sensor; compact when >= 1 enrolled
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        Layout.topMargin: win.enrolledFingers.length === 0 ? 48 : 8
                        spacing: 14

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 18

                            Image {
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: 48
                                Layout.preferredHeight: 48
                                sourceSize: Qt.size(96, 96)
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: win.hasDevice ? 1.0 : 0.45
                                source: MetroIcons.glyph("fingerprint", win.hasDevice ? ThemeState.accentColor : "#f0a30a")
                            }

                            Column {
                                Layout.fillWidth: true
                                spacing: 4

                                Text {
                                    text: win.loadingStatus
                                        ? "Checking sensor..."
                                        : (!win.hasDevice
                                            ? "No fingerprint sensor found"
                                            : (win.enrolledFingers.length === 0
                                                ? "Sign in with your fingerprint"
                                                : (win.enrolledFingers.length === 1
                                                    ? "1 fingerprint saved"
                                                    : (win.enrolledFingers.length + " fingerprints saved"))))
                                    color: ThemeState.text
                                    font.family: ThemeState.fontLight
                                    font.pixelSize: 24
                                    font.weight: Font.Light
                                }

                                Text {
                                    text: win.loadingStatus
                                        ? ""
                                        : (win.hasDevice
                                            ? (win.deviceName || "Fingerprint sensor ready")
                                            : "Connect or enable a compatible reader")
                                    color: win.hasDevice ? ThemeState.textMuted : "#f0a30a"
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                            }
                        }

                        // Primary action (just like Windows Hello)
                        Row {
                            visible: win.hasDevice && !win.loadingStatus
                            Layout.topMargin: 8
                            spacing: 12

                            MetroBtn {
                                text: win.enrolledFingers.length === 0 ? "SET UP" : "ADD A FINGER"
                                primary: true
                                keyFocused: win.activeTab === "fingerprint" && !win.enrolling && !win.enrollSuccess && win.fpRow === 0
                                busy: win.fpBusy || win.enrolledFingers.length >= win.allFingerSlots.length
                                onClicked: win.startAddFinger()
                            }
                        }
                    }

                    // Boxless saved fingerprints list (Fingerprint 1, Fingerprint 2, ...)
                    Flickable {
                        id: savedFpFlick
                        visible: win.enrolledFingers.length > 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.topMargin: 8
                        clip: true
                        flickableDirection: Flickable.VerticalFlick
                        contentWidth: width
                        contentHeight: Math.max(savedFpCol.height, savedFpCol.implicitHeight) + 8
                        boundsBehavior: Flickable.StopAtBounds

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: function(ev) {
                                const maxY = Math.max(0, savedFpFlick.contentHeight - savedFpFlick.height);
                                if (maxY <= 0) return;
                                let dy = ev.pixelDelta.y;
                                if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 72.0;
                                savedFpFlick.contentY = Math.max(0, Math.min(maxY, savedFpFlick.contentY - dy));
                                ev.accepted = true;
                            }
                        }

                        Column {
                            id: savedFpCol
                            width: parent.width
                            spacing: 8

                            Repeater {
                                model: win.enrolledFingers

                                Item {
                                    id: fpRow
                                    required property string modelData
                                    required property int index
                                    width: savedFpCol.width
                                    height: 44

                                    RowLayout {
                                        anchors.fill: parent
                                        spacing: 14

                                        Rectangle {
                                            width: 7
                                            height: 7
                                            radius: 0
                                            color: ThemeState.accentColor
                                            Layout.alignment: Qt.AlignVCenter
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: "Fingerprint " + (fpRow.index + 1)
                                            color: ThemeState.text
                                            font.family: ThemeState.fontLight
                                            font.pixelSize: 20
                                            font.weight: Font.Light
                                        }

                                        MetroBtn {
                                            text: "REMOVE"
                                            danger: true
                                            keyFocused: win.activeTab === "fingerprint" && !win.enrolling && !win.enrollSuccess && win.fpRow === (fpRow.index + 1)
                                            padX: 12
                                            btnHeight: 32
                                            busy: win.fpBusy
                                            onClicked: win.deleteFinger(fpRow.modelData)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        visible: win.enrolledFingers.length === 0
                        Layout.fillHeight: true
                    }
                }
            }

            // =====================================================
            // TAB 2: PASSWORD & BOOT AUTO-LOGIN (OPEN MINIMAL)
            // =====================================================
            ColumnLayout {
                visible: win.activeTab === "password"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 18

                Text {
                    visible: win.pwFeedbackText.length > 0
                    Layout.fillWidth: true
                    text: win.pwFeedbackText
                    color: win.pwFeedbackError ? "#e51400" : ThemeState.accentColor
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                    wrapMode: Text.WordWrap
                }

                Text {
                    text: "change password"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontLight
                    font.pixelSize: 20
                    font.weight: Font.Light
                }

                TextField {
                    id: curPwField
                    Layout.fillWidth: true
                    implicitHeight: 40
                    echoMode: win.showPasswords ? TextInput.Normal : TextInput.Password
                    placeholderText: "Current password"
                    placeholderTextColor: ThemeState.textMuted
                    color: ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 15
                    leftPadding: 2
                    rightPadding: 2
                    verticalAlignment: Text.AlignVCenter
                    background: Item {
                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: curPwField.activeFocus ? 2 : 1
                            color: curPwField.activeFocus ? ThemeState.accentColor : ThemeState.border
                        }
                    }
                    onActiveFocusChanged: { if (activeFocus) win.pwRow = 0; }
                    Keys.onUpPressed: win.focusPwRow(-1)
                    Keys.onBacktabPressed: win.focusPwRow(-1)
                    Keys.onDownPressed: win.focusPwRow(1)
                    Keys.onTabPressed: win.focusPwRow(1)
                    Keys.onReturnPressed: win.focusPwRow(1)
                    Keys.onEnterPressed: win.focusPwRow(1)
                    Keys.onEscapePressed: win.closeDialog()
                }

                TextField {
                    id: newPwField
                    Layout.fillWidth: true
                    implicitHeight: 40
                    echoMode: win.showPasswords ? TextInput.Normal : TextInput.Password
                    placeholderText: "New password"
                    placeholderTextColor: ThemeState.textMuted
                    color: ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 15
                    leftPadding: 2
                    rightPadding: 2
                    verticalAlignment: Text.AlignVCenter
                    background: Item {
                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: newPwField.activeFocus ? 2 : 1
                            color: newPwField.activeFocus ? ThemeState.accentColor : ThemeState.border
                        }
                    }
                    onActiveFocusChanged: { if (activeFocus) win.pwRow = 1; }
                    Keys.onUpPressed: win.focusPwRow(0)
                    Keys.onBacktabPressed: win.focusPwRow(0)
                    Keys.onDownPressed: win.focusPwRow(2)
                    Keys.onTabPressed: win.focusPwRow(2)
                    Keys.onReturnPressed: win.focusPwRow(2)
                    Keys.onEnterPressed: win.focusPwRow(2)
                    Keys.onEscapePressed: win.closeDialog()
                }

                Item {
                    Layout.fillWidth: true
                    implicitHeight: 40

                    TextField {
                        id: confPwField
                        anchors.fill: parent
                        echoMode: win.showPasswords ? TextInput.Normal : TextInput.Password
                        placeholderText: "Confirm new password"
                        placeholderTextColor: ThemeState.textMuted
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 15
                        leftPadding: 2
                        rightPadding: 34
                        verticalAlignment: Text.AlignVCenter
                        background: Item {
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: confPwField.activeFocus ? 2 : 1
                                color: confPwField.activeFocus ? ThemeState.accentColor : ThemeState.border
                            }
                        }
                        onActiveFocusChanged: { if (activeFocus) win.pwRow = 2; }
                        Keys.onUpPressed: win.focusPwRow(1)
                        Keys.onBacktabPressed: win.focusPwRow(1)
                        Keys.onDownPressed: win.focusPwRow(3, 1)
                        Keys.onTabPressed: win.focusPwRow(3, 1)
                        Keys.onReturnPressed: win.submitPasswordChange()
                        Keys.onEnterPressed: win.submitPasswordChange()
                        Keys.onEscapePressed: win.closeDialog()
                    }

                    Item {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 28
                        height: 28

                        Image {
                            anchors.centerIn: parent
                            width: 15
                            height: 15
                            sourceSize: Qt.size(30, 30)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            source: MetroIcons.glyph(
                                win.showPasswords ? "eye-off" : "eye",
                                (win.showPasswords || pwEyeM.containsMouse)
                                    ? ThemeState.hiAccent
                                    : ThemeState.textMuted
                            )
                        }

                        MouseArea {
                            id: pwEyeM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.showPasswords = !win.showPasswords
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 4
                    spacing: 10

                    Item { Layout.fillWidth: true }

                    MetroBtn {
                        text: win.pwBusy ? "UPDATING..." : "UPDATE PASSWORD"
                        primary: true
                        keyFocused: win.activeTab === "password" && win.pwRow === 3 && win.pwCol === 1
                        busy: win.pwBusy
                        onClicked: { win.pwRow = 3; win.pwCol = 1; win.submitPasswordChange(); }
                    }
                }

                Item { Layout.preferredHeight: 16 }

                // Boot auto-login (boxless)
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 16

                    Row {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: (win.activeTab === "password" && win.pwRow === 4) ? 7 : 0
                            height: 7
                            radius: 0
                            color: ThemeState.accentColor
                            Behavior on width { NumberAnimation { duration: 100 } }
                        }

                        Column {
                            width: parent.width - 17
                            spacing: 3

                            Text {
                                text: "auto-login on boot"
                                color: ThemeState.text
                                font.family: ThemeState.fontLight
                                font.pixelSize: 20
                                font.weight: Font.Light
                            }

                            Text {
                                width: parent.width
                                text: "Skip boot login screen; lock screen & sudo still ask for password"
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    MetroSwitch {
                        checked: win.autoLoginEnabled
                        busy: win.autoLoginBusy
                        onToggled: {
                            win.pwRow = 4;
                            win.toggleAutoLogin();
                        }
                    }
                }

                Item { Layout.fillHeight: true }
            }
        }
    }
}
