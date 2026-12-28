import QtQuick
import "../../services"

Item {
    id: root
    anchors.fill: parent
    z: 999
    visible: isOpen

    property bool isOpen: false
    property real popupX: 0
    property real popupY: 0
    property var items: []

    function open(px, py, menuItems) {
        if (!menuItems || menuItems.length === 0) return;
        items = menuItems;
        popupX = px;
        popupY = py;
        isOpen = true;
    }

    function close() {
        isOpen = false;
        items = [];
    }

    // Click anywhere outside menuBox to dismiss cleanly without closing parent flyout
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: root.close()
        onWheel: root.close()
    }

    Rectangle {
        id: menuBox
        width: 184
        height: menuCol.implicitHeight + 10
        x: Math.max(10, Math.min(root.width - width - 10, root.popupX))
        y: Math.max(10, Math.min(root.height - height - 10, root.popupY))
        radius: 0
        color: ThemeState.darkTheme ? "#1f1f1f" : "#ffffff"
        border.width: 1
        border.color: ThemeState.darkTheme ? "#3d3d3d" : "#c6c6c6"

        // Block clicks from falling through to the dismiss backdrop
        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons
        }

        Column {
            id: menuCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 5
            spacing: 2

            Repeater {
                model: root.items

                Item {
                    id: entryWrap
                    required property var modelData
                    readonly property bool isSep: !!modelData.separator
                    readonly property bool isDanger: !!modelData.danger
                    width: menuCol.width
                    height: isSep ? 9 : 34

                    Rectangle {
                        visible: entryWrap.isSep
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        height: 1
                        color: ThemeState.flyoutSubBorder
                    }

                    Rectangle {
                        visible: !entryWrap.isSep
                        anchors.fill: parent
                        radius: 0
                        color: itemMouse.containsMouse
                            ? (entryWrap.isDanger ? "#e51400" : ThemeState.accentColor)
                            : "transparent"

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            text: entryWrap.modelData.label || ""
                            color: itemMouse.containsMouse
                                ? "#ffffff"
                                : (entryWrap.isDanger ? "#ff5a47" : ThemeState.text)
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: itemMouse.containsMouse ? Font.Medium : Font.Normal
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: itemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const fn = entryWrap.modelData.action;
                                root.close();
                                if (typeof fn === "function") {
                                    fn();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
