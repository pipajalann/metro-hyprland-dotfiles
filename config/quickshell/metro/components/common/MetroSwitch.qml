import QtQuick
import "../../services"

Item {
    id: sw

    property bool checked: false
    property bool busy: false
    property bool onAccent: false
    signal toggled()

    implicitWidth: 44
    implicitHeight: 22
    opacity: busy ? 0.5 : 1.0

    Rectangle {
        anchors.fill: parent
        radius: 0
        color: {
            if (sw.onAccent) {
                return sw.checked ? Qt.rgba(0, 0, 0, 0.26) : "transparent";
            }
            return sw.checked ? ThemeState.accentColor : "transparent";
        }
        border.width: 2
        border.color: {
            if (sw.onAccent) {
                return sw.checked ? "#ffffff" : ThemeState.textMuted;
            }
            return sw.checked ? ThemeState.accentColor : ThemeState.textMuted;
        }

        Rectangle {
            width: 12
            height: 12
            radius: 0
            anchors.verticalCenter: parent.verticalCenter
            x: sw.checked ? (parent.width - width - 5) : 5
            color: sw.checked ? "#ffffff" : ThemeState.text

            Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: !sw.busy
        cursorShape: Qt.PointingHandCursor
        onClicked: sw.toggled()
    }
}
