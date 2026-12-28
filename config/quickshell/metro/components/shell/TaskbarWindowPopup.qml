import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "../../services"

// =========================================================================
// WINDOWS-STYLE HOVER WINDOW SWITCHER POPUP (Grouped Taskbar Icons >= 2)
// Pure 0px Metro flat design, 0% idle overhead, touchscreen + mouse ready
// =========================================================================
PanelWindow {
    id: popup

    readonly property var windowsList: ThemeState.windowPopupWindows || []
    readonly property int maxListHeight: 308

    anchors {
        top: true
        left: ThemeState.taskbarOnLeft
        right: !ThemeState.taskbarOnLeft
    }
    margins.left: ThemeState.taskbarOnLeft ? (ThemeState.autoHideTaskbar ? 56 : 4) : 0
    margins.right: !ThemeState.taskbarOnLeft ? (ThemeState.autoHideTaskbar ? 56 : 4) : 0
    margins.top: Math.max(
        8,
        Math.min(
            (screen ? screen.height : 1080) - implicitHeight - 8,
            Math.round(ThemeState.windowPopupY - implicitHeight / 2)
        )
    )
    exclusiveZone: 0
    implicitWidth: 272
    implicitHeight: Math.min(maxListHeight + 36, Math.max(66, contentCol.implicitHeight + 12))
    color: "transparent"
    visible: ThemeState.windowPopupVisible && windowsList.length > 1

    WlrLayershell.namespace: "metro-window-popup"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    Rectangle {
        id: card
        anchors.fill: parent
        color: ThemeState.flyoutBg
        border.width: 1
        border.color: ThemeState.flyoutBorder
        radius: 0

        // Keeps popup alive while pointer is anywhere inside (even over child buttons)
        HoverHandler {
            id: cardHover
            onHoveredChanged: {
                if (hovered) {
                    ThemeState.cancelHideWindowPopup();
                } else {
                    ThemeState.scheduleHideWindowPopup();
                }
            }
        }

        ColumnLayout {
            id: contentCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 6
            spacing: 4

            // Compact App Header (App Name + Window Count)
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 6
                Layout.rightMargin: 6
                Layout.topMargin: 2
                Layout.bottomMargin: 2
                spacing: 8

                Text {
                    Layout.fillWidth: true
                    text: ThemeState.windowPopupTitle.toUpperCase()
                    textFormat: Text.PlainText
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 10
                    font.letterSpacing: 0.8
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                Text {
                    text: String(popup.windowsList.length)
                    color: ThemeState.hiAccent
                    font.family: ThemeState.fontMono
                    font.pixelSize: 10
                    font.weight: Font.Bold
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // Scrollable Window List
            Flickable {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(popup.maxListHeight, rowsCol.implicitHeight)
                contentWidth: width
                contentHeight: rowsCol.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: rowsCol
                    width: parent.width
                    spacing: 2

                    Repeater {
                        model: popup.windowsList

                        Rectangle {
                            id: winRow
                            required property var modelData
                            required property int index

                            readonly property bool isAct: !!modelData.active
                            readonly property bool rowHovered: rowMouse.containsMouse || closeBtnMouse.containsMouse

                            Layout.fillWidth: true
                            Layout.preferredHeight: 36
                            radius: 0
                            color: rowHovered
                                ? ThemeState.flyoutCardHover
                                : (isAct ? ThemeState.flyoutItemBg : "transparent")

                            // Active window left accent strip
                            Rectangle {
                                visible: winRow.isAct
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                width: 3
                                height: 20
                                radius: 0
                                color: ThemeState.hiAccent
                            }

                            MouseArea {
                                id: rowMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function(mouse) {
                                    const d = winRow.modelData;
                                    if (mouse.button === Qt.MiddleButton) {
                                        if (d.toplevel && d.toplevel.wayland) {
                                            d.toplevel.wayland.close();
                                        }
                                        return;
                                    }
                                    ThemeState.closeStart();
                                    ThemeState.closeAllFlyouts("");
                                    if (d.wsId > 0) {
                                        Hyprland.dispatch("hl.dsp.focus({ workspace = " + d.wsId + " })");
                                    }
                                    if (d.toplevel && d.toplevel.wayland) {
                                        d.toplevel.wayland.activate();
                                    }
                                }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 6
                                spacing: 6

                                Text {
                                    Layout.fillWidth: true
                                    text: winRow.modelData.title || ThemeState.windowPopupTitle
                                    textFormat: Text.PlainText
                                    color: winRow.isAct ? ThemeState.text : (winRow.rowHovered ? ThemeState.text : ThemeState.textMuted)
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                    font.weight: winRow.isAct ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }

                                // Page tag (P1, P2...)
                                Text {
                                    visible: winRow.modelData.wsId > 0
                                    text: "P" + winRow.modelData.wsId
                                    color: winRow.isAct ? ThemeState.hiAccent : ThemeState.textMuted
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 10
                                    font.weight: Font.Medium
                                }

                                // Close specific window button (IBM Carbon close)
                                Rectangle {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    radius: 0
                                    color: closeBtnMouse.containsMouse ? ThemeState.dangerColor : "transparent"

                                    Image {
                                        anchors.centerIn: parent
                                        width: 12
                                        height: 12
                                        sourceSize: Qt.size(24, 24)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        opacity: (winRow.rowHovered || closeBtnMouse.containsMouse) ? 1.0 : 0.45
                                        source: MetroIcons.glyph(
                                            "close",
                                            closeBtnMouse.containsMouse ? "#ffffff" : ThemeState.textMuted
                                        )
                                    }

                                    MouseArea {
                                        id: closeBtnMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const d = winRow.modelData;
                                            if (d.toplevel && d.toplevel.wayland) {
                                                d.toplevel.wayland.close();
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
