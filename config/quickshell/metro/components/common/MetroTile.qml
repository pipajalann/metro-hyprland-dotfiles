import QtQuick
import "../../services"

Rectangle {
    id: root

    property color tileColor: ThemeState.accentColor
    property string label: ""
    property bool showBorder: false
    property int contentPadding: 18

    readonly property bool isLightTile: (0.2126 * tileColor.r + 0.7152 * tileColor.g + 0.0722 * tileColor.b) > 0.62
    readonly property color fgColor: isLightTile ? "#000000" : "#ffffff"

    signal clicked()
    signal rightClicked()
    signal wheelMoved(int deltaY)

    color: tileColor
    radius: 0
    clip: true
    border.width: mouseArea.containsMouse ? 2 : ((showBorder || ThemeState.monochromeMode) ? 1 : 0)
    border.color: mouseArea.containsMouse
        ? (ThemeState.monochromeMode ? ThemeState.hiAccent : Qt.rgba(1, 1, 1, 0.45))
        : (ThemeState.monochromeMode ? (isLightTile ? "#d0d0d0" : "#343434") : ThemeState.border)

    scale: mouseArea.pressed ? 0.97 : 1.0
    Behavior on scale {
        NumberAnimation { duration: 100; easing.type: Easing.OutQuad }
    }

    property alias backgroundLayer: bgLayer.data
    default property alias content: innerBox.data

    // Full-bleed background layer (tanpa margin, mis. untuk visualizer musik menyatu dengan box)
    Item {
        id: bgLayer
        anchors.fill: parent
    }

    Item {
        id: innerBox
        anchors.fill: parent
        anchors.margins: root.contentPadding
    }

    Text {
        visible: root.label.length > 0
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.leftMargin: 16
        anchors.bottomMargin: 12
        text: root.label
        color: root.fgColor
        opacity: 0.95
        font.family: ThemeState.fontFamily
        font.pixelSize: 16
        font.weight: Font.Normal
    }

    Timer {
        id: tileHoldTimer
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
            if (mouse.button === Qt.LeftButton) tileHoldTimer.restart();
        }
        onReleased: tileHoldTimer.stop()
        onCanceled: { tileHoldTimer.stop(); holdFired = false; }
        onExited: if (pressed) tileHoldTimer.stop()
        onClicked: function(mouse) {
            tileHoldTimer.stop();
            if (holdFired) { holdFired = false; return; }
            if (mouse.button === Qt.RightButton) {
                root.rightClicked();
            } else {
                root.clicked();
            }
        }
        onWheel: function(wheel) {
            if (wheel.angleDelta.y !== 0) {
                root.wheelMoved(wheel.angleDelta.y);
            }
        }
    }
}
