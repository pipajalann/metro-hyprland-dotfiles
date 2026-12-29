import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Polkit
import "../../services"

Scope {
    id: root

    PolkitAgent {
        id: agent
        onIsRegisteredChanged: {
            console.info("[metro-polkit] registered:", isRegistered);
        }
        onAuthenticationRequestStarted: {
            console.info("[metro-polkit] auth request started:", flow ? flow.actionId : "");
        }
    }

    Loader {
        id: dialogLoader
        active: agent.isActive && agent.flow !== null && !ThemeState.screenLocked
        sourceComponent: PanelWindow {
            id: win

            readonly property var flow: agent.flow
            property bool showPw: false
            property bool showDetails: false
            property bool submitting: false
            property string localError: ""
            property int focusZone: 0 // 0 = password input, 1 = buttons
            property string focusedBtn: "ok" // "details" | "show" | "ok" | "cancel"
            property bool autoOpenedOsk: false
            readonly property bool localIsError: localError.length > 0 && !(flow && flow.supplementaryMessage === localError && !flow.supplementaryIsError)

            function visibleButtons() {
                const list = [];
                if (flow && flow.actionId && flow.actionId.length > 0) list.push("details");
                if (!flow || !flow.responseVisible) list.push("show");
                list.push("ok");
                list.push("cancel");
                return list;
            }

            function moveButtonFocus(delta) {
                const list = visibleButtons();
                if (list.length === 0) return;
                let idx = list.indexOf(focusedBtn);
                if (idx < 0) idx = list.indexOf("ok");
                if (idx < 0) idx = 0;
                focusedBtn = list[(idx + delta + list.length) % list.length];
            }

            function focusButtons(targetKey) {
                const list = visibleButtons();
                focusedBtn = (targetKey && list.indexOf(targetKey) >= 0) ? targetKey : "ok";
                focusZone = 1;
                card.forceActiveFocus();
            }

            function activateFocusedButton() {
                if (focusedBtn === "details") {
                    showDetails = !showDetails;
                } else if (focusedBtn === "show") {
                    showPw = !showPw;
                } else if (focusedBtn === "ok") {
                    submitNow();
                } else if (focusedBtn === "cancel") {
                    cancelNow();
                }
            }

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            exclusiveZone: -1
            color: "transparent"

            WlrLayershell.namespace: "metro-polkit"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

            function focusInput() {
                if (flow && flow.isResponseRequired && !submitting) {
                    focusZone = 0;
                    pwField.forceActiveFocus();
                } else {
                    focusButtons("ok");
                }
            }

            function submitNow() {
                if (!flow || !flow.isResponseRequired || submitting) return;
                const val = pwField.text;
                if (!val || val.length === 0) {
                    localError = "Enter your password";
                    pwField.forceActiveFocus();
                    return;
                }
                localError = "";
                submitting = true;
                pwField.text = "";
                flow.submit(val);
            }

            function cancelNow() {
                pwField.text = "";
                localError = "";
                submitting = false;
                if (flow) flow.cancelAuthenticationRequest();
            }

            Timer {
                id: focusTimer
                interval: 60
                repeat: false
                onTriggered: {
                    win.focusInput();
                    if (ThemeState.showTouchKeyboard && !ThemeState.oskOpen && win.flow && win.flow.isResponseRequired && !win.submitting) {
                        win.autoOpenedOsk = true;
                        ThemeState.oskOpen = true;
                    }
                }
            }

            Connections {
                target: win.flow
                ignoreUnknownSignals: true
                function onIsResponseRequiredChanged() {
                    if (win.flow && win.flow.isResponseRequired) {
                        win.submitting = false;
                        focusTimer.restart();
                    }
                }
                function onAuthenticationFailed() {
                    win.submitting = false;
                    pwField.text = "";
                    win.localError = (win.flow && win.flow.supplementaryMessage)
                        ? win.flow.supplementaryMessage
                        : "Incorrect password, try again";
                    focusTimer.restart();
                }
                function onSupplementaryMessageChanged() {
                    if (win.flow && win.flow.supplementaryMessage && win.flow.supplementaryMessage.length > 0) {
                        win.localError = win.flow.supplementaryMessage;
                        if (win.flow.supplementaryIsError) {
                            win.submitting = false;
                            pwField.text = "";
                            focusTimer.restart();
                        }
                    }
                }
            }

            Component.onCompleted: {
                showPw = false;
                showDetails = false;
                submitting = false;
                autoOpenedOsk = false;
                localError = "";
                focusZone = 0;
                focusedBtn = "ok";
                focusTimer.restart();
            }

            Component.onDestruction: {
                if (autoOpenedOsk) {
                    ThemeState.closeOsk();
                }
            }

            // Subtle backdrop (click outside cancels cleanly)
            Rectangle {
                anchors.fill: parent
                color: ThemeState.darkTheme ? Qt.rgba(0, 0, 0, 0.38) : Qt.rgba(0, 0, 0, 0.22)

                MouseArea {
                    anchors.fill: parent
                    onClicked: win.cancelNow()
                }

                // Compact wide Metro dialog (same natural proportions as native Polkit prompt)
                Rectangle {
                    id: card
                    anchors.centerIn: parent
                    anchors.verticalCenterOffset: ThemeState.oskOpen ? -120 : 0
                    Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    width: Math.min(parent.width - 48, 600)
                    height: cardCol.implicitHeight + 36
                    radius: 0
                    color: ThemeState.bg
                    border.width: 1
                    border.color: win.localIsError ? "#e51400" : ThemeState.accentColor
                    focus: true

                    Keys.onPressed: function(event) {
                        if (event.key === Qt.Key_Escape) {
                            event.accepted = true;
                            win.cancelNow();
                            return;
                        }
                        if (win.focusZone === 1) {
                            if (event.key === Qt.Key_Up) {
                                event.accepted = true;
                                win.focusInput();
                            } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Backtab) {
                                event.accepted = true;
                                win.moveButtonFocus(-1);
                            } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab) {
                                event.accepted = true;
                                win.moveButtonFocus(1);
                            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                                event.accepted = true;
                                win.activateFocusedButton();
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                    }

                    ColumnLayout {
                        id: cardCol
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 24
                        anchors.rightMargin: 24
                        spacing: 10

                        Column {
                            Layout.fillWidth: true
                            spacing: 2

                            Text {
                                width: parent.width
                                text: (win.flow && win.flow.message) ? win.flow.message : "Enter your password to continue."
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                width: parent.width
                                text: "Authenticating as " + SystemState.userName
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                            }
                        }

                        // Compact underline password input with inline Show/Hide
                        Item {
                            visible: !win.flow || win.flow.isResponseRequired || win.submitting
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            implicitHeight: 34

                            TextField {
                                id: pwField
                                anchors.fill: parent
                                enabled: !win.submitting && (!win.flow || win.flow.isResponseRequired)
                                echoMode: ((win.flow && win.flow.responseVisible) || win.showPw)
                                    ? TextInput.Normal
                                    : TextInput.Password
                                placeholderText: {
                                    const p = (win.flow && win.flow.inputPrompt) ? win.flow.inputPrompt.replace(/:\s*$/, "").trim() : "";
                                    return p.length > 0 ? p : "Password...";
                                }
                                placeholderTextColor: ThemeState.textMuted
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                leftPadding: 2
                                rightPadding: (!win.flow || !win.flow.responseVisible) ? 32 : 2
                                verticalAlignment: Text.AlignVCenter
                                TapHandler {
                                    acceptedDevices: PointerDevice.TouchScreen
                                    onTapped: {
                                        if (ThemeState.showTouchKeyboard && !ThemeState.oskOpen) {
                                            win.autoOpenedOsk = true;
                                            ThemeState.oskOpen = true;
                                        }
                                    }
                                }
                                background: Item {
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: pwField.activeFocus ? 2 : 1
                                        color: pwField.activeFocus ? ThemeState.accentColor : ThemeState.border
                                    }
                                }
                                onActiveFocusChanged: {
                                    if (activeFocus) win.focusZone = 0;
                                }
                                onTextChanged: {
                                    if (text.length > 0 && win.localError.length > 0) {
                                        win.localError = "";
                                    }
                                }
                                Keys.onDownPressed: win.focusButtons("ok")
                                Keys.onTabPressed: win.focusButtons("ok")
                                Keys.onBacktabPressed: win.focusButtons("cancel")
                                Keys.onReturnPressed: win.submitNow()
                                Keys.onEnterPressed: win.submitNow()
                                Keys.onEscapePressed: win.cancelNow()
                            }

                            Rectangle {
                                visible: !win.flow || !win.flow.responseVisible
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: 28
                                height: 28
                                radius: 0
                                color: "transparent"
                                border.width: (win.focusZone === 1 && win.focusedBtn === "show") ? 1 : 0
                                border.color: ThemeState.text

                                Image {
                                    anchors.centerIn: parent
                                    width: 15
                                    height: 15
                                    sourceSize: Qt.size(30, 30)
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    source: MetroIcons.glyph(
                                        win.showPw ? "eye-off" : "eye",
                                        (win.showPw || showM.containsMouse || (win.focusZone === 1 && win.focusedBtn === "show"))
                                            ? ThemeState.hiAccent
                                            : ThemeState.textMuted
                                    )
                                }

                                MouseArea {
                                    id: showM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        win.showPw = !win.showPw;
                                        win.focusInput();
                                    }
                                }
                            }
                        }

                        Text {
                            visible: win.localError.length > 0
                            Layout.fillWidth: true
                            text: win.localError
                            color: win.localIsError ? "#e51400" : ThemeState.accentColor
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            visible: win.showDetails && !!(win.flow && win.flow.actionId)
                            Layout.fillWidth: true
                            text: win.flow ? win.flow.actionId : ""
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontMono
                            font.pixelSize: 11
                            wrapMode: Text.WrapAnywhere
                        }

                        // Compact bottom row: Details (left) | OK  Cancel (right)
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 4
                            spacing: 8

                            Rectangle {
                                visible: !!(win.flow && win.flow.actionId && win.flow.actionId.length > 0)
                                readonly property bool kbFocus: win.focusZone === 1 && win.focusedBtn === "details"
                                implicitWidth: detLbl.implicitWidth + 20
                                implicitHeight: 30
                                width: implicitWidth
                                height: implicitHeight
                                radius: 0
                                color: (detM.containsMouse || kbFocus) ? ThemeState.surface2 : ThemeState.surface
                                border.width: kbFocus ? 2 : 1
                                border.color: kbFocus ? ThemeState.text : ThemeState.border

                                Text {
                                    id: detLbl
                                    anchors.centerIn: parent
                                    text: "Details"
                                    color: (detM.containsMouse || parent.kbFocus) ? ThemeState.text : ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: detM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.showDetails = !win.showDetails
                                }
                            }

                            Item { Layout.fillWidth: true }

                            Rectangle {
                                readonly property bool kbFocus: win.focusZone === 1 && win.focusedBtn === "ok"
                                implicitWidth: Math.max(76, okLbl.implicitWidth + 24)
                                implicitHeight: 30
                                width: implicitWidth
                                height: implicitHeight
                                radius: 0
                                opacity: win.submitting ? 0.55 : 1.0
                                color: (okM.containsMouse || kbFocus) ? Qt.lighter(ThemeState.accentColor, 1.08) : ThemeState.accentColor
                                border.width: kbFocus ? 2 : 0
                                border.color: ThemeState.text

                                Text {
                                    id: okLbl
                                    anchors.centerIn: parent
                                    text: win.submitting ? "Verifying..." : "OK"
                                    color: "#ffffff"
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: okM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    enabled: !win.submitting
                                    cursorShape: win.submitting ? Qt.ArrowCursor : Qt.PointingHandCursor
                                    onClicked: win.submitNow()
                                }
                            }

                            Rectangle {
                                readonly property bool kbFocus: win.focusZone === 1 && win.focusedBtn === "cancel"
                                implicitWidth: Math.max(76, cancelLbl.implicitWidth + 20)
                                implicitHeight: 30
                                width: implicitWidth
                                height: implicitHeight
                                radius: 0
                                color: (cancelM.containsMouse || kbFocus) ? ThemeState.surface2 : ThemeState.surface
                                border.width: kbFocus ? 2 : 1
                                border.color: kbFocus ? ThemeState.text : ThemeState.border

                                Text {
                                    id: cancelLbl
                                    anchors.centerIn: parent
                                    text: "Cancel"
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                }

                                MouseArea {
                                    id: cancelM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.cancelNow()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
