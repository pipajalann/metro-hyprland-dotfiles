import QtQuick
import "../../services"

Item {
    id: root

    property color tileColor: ThemeState.tileTeal
    property int phaseDelayMs: 0
    property int holdDurationMs: 4200
    property bool showingBack: false
    property real flipAngle: 0

    property alias frontContent: frontBox.data
    property alias backContent: backBox.data

    signal clicked()
    signal rightClicked()

    clip: true

    scale: mouseArea.pressed ? 0.97 : 1.0
    Behavior on scale {
        NumberAnimation { duration: 90; easing.type: Easing.OutQuad }
    }

    Behavior on flipAngle {
        enabled: ThemeState.effectiveLiveFlip
        NumberAnimation {
            duration: 650
            easing.type: Easing.InOutCubic
        }
    }

    Connections {
        target: ThemeState
        function onEffectiveLiveFlipChanged() {
            if (!ThemeState.effectiveLiveFlip) {
                root.showingBack = false;
                root.flipAngle = 0;
            }
        }
    }

    Timer {
        id: delayTimer
        interval: Math.max(100, root.phaseDelayMs)
        running: ThemeState.effectiveLiveFlip && root.visible && root.phaseDelayMs > 0
        repeat: false
        onTriggered: flipTimer.start()
    }

    Timer {
        id: flipTimer
        interval: root.holdDurationMs
        running: ThemeState.effectiveLiveFlip && root.visible && root.phaseDelayMs === 0
        repeat: true
        onTriggered: {
            if (!ThemeState.effectiveLiveFlip) {
                root.showingBack = false;
                root.flipAngle = 0;
                return;
            }
            root.showingBack = !root.showingBack;
            root.flipAngle = root.showingBack ? 180 : 0;
        }
    }

    // Front Face
    Rectangle {
        id: frontFace
        anchors.fill: parent
        color: root.tileColor
        radius: 0
        visible: root.flipAngle < 90
        border.width: mouseArea.containsMouse ? 2 : (ThemeState.monochromeMode ? 1 : 0)
        border.color: mouseArea.containsMouse
            ? (ThemeState.monochromeMode ? ThemeState.hiAccent : Qt.rgba(1, 1, 1, 0.55))
            : "#343434"

        transform: Rotation {
            origin.x: frontFace.width / 2
            origin.y: frontFace.height / 2
            axis { x: 1; y: 0; z: 0 }
            angle: root.flipAngle
        }

        Item {
            id: frontBox
            anchors.fill: parent
            anchors.margins: 18
        }
    }

    // Back Face
    Rectangle {
        id: backFace
        anchors.fill: parent
        color: root.tileColor
        radius: 0
        visible: root.flipAngle >= 90
        border.width: mouseArea.containsMouse ? 2 : (ThemeState.monochromeMode ? 1 : 0)
        border.color: mouseArea.containsMouse
            ? (ThemeState.monochromeMode ? ThemeState.hiAccent : Qt.rgba(1, 1, 1, 0.55))
            : "#343434"

        transform: Rotation {
            origin.x: backFace.width / 2
            origin.y: backFace.height / 2
            axis { x: 1; y: 0; z: 0 }
            angle: root.flipAngle - 180
        }

        Item {
            id: backBox
            anchors.fill: parent
            anchors.margins: 18
        }
    }

    Timer {
        id: flipHoldTimer
        interval: 400
        repeat: false
        onTriggered: {
            if (mouseArea.pressed && !mouseArea.holdFired) {
                mouseArea.holdFired = true;
                root.rightClicked();
            }
        }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        property bool holdFired: false
        onPressed: function(mouse) {
            holdFired = false;
            if (mouse.button === Qt.LeftButton) flipHoldTimer.restart();
        }
        onReleased: flipHoldTimer.stop()
        onCanceled: { flipHoldTimer.stop(); holdFired = false; }
        onExited: if (pressed) flipHoldTimer.stop()
        onClicked: function(mouse) {
            flipHoldTimer.stop();
            if (holdFired) { holdFired = false; return; }
            if (mouse.button === Qt.RightButton) {
                root.rightClicked();
            } else {
                root.clicked();
            }
        }
    }
}
