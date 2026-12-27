import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.SystemTray
import "../services"

PanelWindow {
    id: trayMenuPanel

    readonly property var trayItems: (SystemTray.items && SystemTray.items.values) ? SystemTray.items.values : []
    readonly property var activeItem: ThemeState.trayMenuItem
    readonly property bool inMenuMode: activeItem !== null
    readonly property string appTitle: activeItem ? ((activeItem.tooltipTitle || activeItem.title || activeItem.id || "App").trim()) : ""
    property var submenuStack: []
    property string hoveredAppLabel: ""

    readonly property var currentHandle: {
        if (!activeItem || !activeItem.hasMenu) return null;
        if (submenuStack.length > 0) return submenuStack[submenuStack.length - 1].handle;
        return activeItem.menu;
    }

    readonly property var rawEntries: (menuOpener.children && menuOpener.children.values) ? menuOpener.children.values : []
    readonly property int maxMenuH: 520
    readonly property int gridCols: Math.min(4, Math.max(1, trayItems.length))
    readonly property int gridRows: Math.max(1, Math.ceil(trayItems.length / gridCols))

    onActiveItemChanged: {
        submenuStack = [];
        hoveredAppLabel = "";
    }

    function resolveTrayIcon(iconName) {
        if (!iconName) return "";
        const s = String(iconName);
        if (s.startsWith("image://") || s.startsWith("file://") || s.startsWith("data:") || s.startsWith("/")) {
            return s;
        }
        return Quickshell.iconPath(s, true);
    }

    function cleanLabel(raw) {
        return (raw || "").toString().replace(/&([^&])/g, "$1").replace(/&&/g, "&").trim();
    }

    function pushSubmenu(entry) {
        const next = submenuStack.slice();
        next.push({ title: cleanLabel(entry.text), handle: entry });
        submenuStack = next;
    }

    function popSubmenu() {
        if (submenuStack.length === 0) {
            ThemeState.closeTrayMenu();
            return;
        }
        const next = submenuStack.slice(0, submenuStack.length - 1);
        submenuStack = next;
    }

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    QsMenuOpener {
        id: menuOpener
        menu: trayMenuPanel.currentHandle
    }

    anchors {
        top: true
        right: true
    }
    margins.right: ThemeState.autoHideTaskbar ? 58 : 6
    margins.top: Math.max(
        8,
        Math.min(
            (screen ? screen.height : 1080) - implicitHeight - 8,
            Math.round(ThemeState.trayMenuY - implicitHeight / 2)
        )
    )
    exclusiveZone: 0
    implicitWidth: inMenuMode ? 236 : (gridCols * 42 + Math.max(0, gridCols - 1) * 4 + 14)
    implicitHeight: inMenuMode
        ? Math.min(maxMenuH, Math.max(48, menuContentCol.implicitHeight + 12))
        : (gridRows * 42 + Math.max(0, gridRows - 1) * 4 + 14)
    color: "transparent"
    visible: ThemeState.trayOpen && (trayItems.length > 0 || inMenuMode)

    WlrLayershell.namespace: "metro-tray-menu"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    Rectangle {
        id: menuBox
        anchors.fill: parent
        color: "transparent"
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop {
                position: 0.0
                color: trayMenuPanel.inMenuMode
                    ? (ThemeState.darkTheme ? Qt.rgba(0.05, 0.05, 0.06, 0.78) : Qt.rgba(0.97, 0.97, 0.98, 0.84))
                    : (ThemeState.darkTheme ? Qt.rgba(0.05, 0.05, 0.06, 0.36) : Qt.rgba(0.97, 0.97, 0.98, 0.46))
            }
            GradientStop {
                position: 1.0
                color: trayMenuPanel.inMenuMode
                    ? (ThemeState.darkTheme ? Qt.rgba(0.05, 0.05, 0.06, 0.90) : Qt.rgba(0.97, 0.97, 0.98, 0.94))
                    : (ThemeState.darkTheme ? Qt.rgba(0.05, 0.05, 0.06, 0.82) : Qt.rgba(0.97, 0.97, 0.98, 0.88))
            }
        }
        border.width: 1
        border.color: ThemeState.darkTheme ? Qt.rgba(1, 1, 1, 0.14) : Qt.rgba(0, 0, 0, 0.14)
        radius: 0
        focus: true
        opacity: trayMenuPanel.visible ? 1.0 : 0.0
        transform: Translate {
            x: trayMenuPanel.visible ? 0 : 12
            Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        Keys.onEscapePressed: {
            if (trayMenuPanel.inMenuMode) {
                trayMenuPanel.popSubmenu();
            } else {
                ThemeState.closeTray();
            }
        }

        // =========================================================
        // VIEW A: WINDOWS-STYLE SIDEWAYS ICON POPOUT GRID
        // =========================================================
        Grid {
            id: iconGrid
            visible: !trayMenuPanel.inMenuMode
            anchors.centerIn: parent
            columns: trayMenuPanel.gridCols
            columnSpacing: 4
            rowSpacing: 4

            Repeater {
                model: trayMenuPanel.trayItems

                Rectangle {
                    id: trayCell
                    required property var modelData
                    readonly property string label: (modelData.tooltipTitle || modelData.title || modelData.id || "App").trim()
                    width: 42
                    height: 42
                    radius: 0
                    color: cellMouse.containsMouse
                        ? ThemeState.accentColor
                        : "transparent"

                    Image {
                        id: trayIconImg
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        sourceSize: Qt.size(40, 40)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: trayMenuPanel.resolveTrayIcon(trayCell.modelData.icon)
                        visible: !ThemeState.monochromeMode
                    }

                    MultiEffect {
                        anchors.fill: trayIconImg
                        source: trayIconImg
                        saturation: -1.0
                        visible: ThemeState.monochromeMode && trayIconImg.status === Image.Ready && trayIconImg.source.toString().length > 0
                    }

                    Image {
                        visible: trayIconImg.status === Image.Error || trayIconImg.source.toString().length === 0
                        anchors.centerIn: parent
                        width: 17
                        height: 17
                        sourceSize: Qt.size(34, 34)
                        source: trayMenuPanel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (cellMouse.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><rect x="4" y="6" width="16" height="12"/><line x1="8" y1="10" x2="16" y2="10"/></svg>'
                        )
                    }

                    MouseArea {
                        id: cellMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        cursorShape: Qt.PointingHandCursor
                        onContainsMouseChanged: {
                            if (containsMouse) {
                                trayMenuPanel.hoveredAppLabel = trayCell.label;
                                ThemeState.showTooltip(trayCell.label, Math.max(24, ThemeState.trayMenuY - trayMenuPanel.implicitHeight / 2 - 16));
                            } else if (trayMenuPanel.hoveredAppLabel === trayCell.label) {
                                trayMenuPanel.hoveredAppLabel = "";
                                ThemeState.hideTooltip(trayCell.label);
                            }
                        }
                        onClicked: function(mouse) {
                            const item = trayCell.modelData;
                            ThemeState.tooltipVisible = false;
                            if (mouse.button === Qt.RightButton) {
                                ThemeState.openTrayMenu(item, ThemeState.trayMenuY);
                            } else if (mouse.button === Qt.MiddleButton) {
                                item.secondaryActivate();
                                ThemeState.closeTray();
                            } else {
                                if (item.onlyMenu && item.hasMenu) {
                                    ThemeState.openTrayMenu(item, ThemeState.trayMenuY);
                                } else {
                                    item.activate();
                                    ThemeState.closeTray();
                                }
                            }
                        }
                    }
                }
            }
        }

        // =========================================================
        // VIEW B: NATIVE DBUS MENU FOR SELECTED TRAY APP
        // =========================================================
        Flickable {
            id: trayMenuFlick
            visible: trayMenuPanel.inMenuMode
            anchors.fill: parent
            anchors.margins: 6
            flickableDirection: Flickable.VerticalFlick
            contentWidth: width
            contentHeight: Math.max(menuContentCol.height, menuContentCol.implicitHeight)
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: function(ev) {
                    const maxY = Math.max(0, trayMenuFlick.contentHeight - trayMenuFlick.height);
                    if (maxY <= 0) return;
                    let dy = ev.pixelDelta.y;
                    if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 72.0;
                    trayMenuFlick.contentY = Math.max(0, Math.min(maxY, trayMenuFlick.contentY - dy));
                    ev.accepted = true;
                }
            }

            ScrollBar.vertical: ScrollBar {
                width: 3
                policy: ScrollBar.AsNeeded
                contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
            }

            Column {
                id: menuContentCol
                width: parent.width
                spacing: 2

                // Back header row (returns to submenu parent OR sideways icon grid)
                Rectangle {
                    width: parent.width
                    height: 30
                    radius: 0
                    color: backHeaderM.containsMouse ? ThemeState.accentColor : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Image {
                            width: 12
                            height: 12
                            sourceSize: Qt.size(12, 12)
                            source: trayMenuPanel.svgUri(
                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                (backHeaderM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                '" stroke-width="2.2"><polyline points="15 18 9 12 15 6"/></svg>'
                            )
                        }

                        Text {
                            Layout.fillWidth: true
                            text: trayMenuPanel.submenuStack.length > 0
                                ? trayMenuPanel.submenuStack[trayMenuPanel.submenuStack.length - 1].title
                                : trayMenuPanel.appTitle
                            color: backHeaderM.containsMouse ? "#ffffff" : ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: backHeaderM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: trayMenuPanel.popSubmenu()
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 1
                    color: ThemeState.flyoutSubBorder
                }

                Repeater {
                    model: trayMenuPanel.rawEntries

                    Item {
                        id: entryWrap
                        required property var modelData
                        readonly property bool sep: !!modelData.isSeparator
                        readonly property bool canClick: !!modelData.enabled
                        readonly property bool isSub: !!modelData.hasChildren
                        readonly property string cleanTxt: trayMenuPanel.cleanLabel(modelData.text)
                        readonly property bool isChecked: modelData.checkState === Qt.Checked

                        width: menuContentCol.width
                        height: sep ? 9 : ((cleanTxt.length > 0 || isSub) ? 34 : 0)
                        visible: height > 0

                        Rectangle {
                            visible: entryWrap.sep
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            height: 1
                            color: ThemeState.flyoutSubBorder
                        }

                        Rectangle {
                            visible: !entryWrap.sep
                            anchors.fill: parent
                            radius: 0
                            color: (entryWrap.canClick && rowM.containsMouse) ? ThemeState.accentColor : "transparent"
                            opacity: entryWrap.canClick ? 1.0 : 0.42

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 10
                                spacing: 8

                                Rectangle {
                                    visible: entryWrap.modelData.buttonType !== QsMenuButtonType.None
                                    width: 12
                                    height: 12
                                    radius: 0
                                    color: entryWrap.isChecked
                                        ? (rowM.containsMouse ? "#ffffff" : ThemeState.accentColor)
                                        : "transparent"
                                    border.width: 1
                                    border.color: rowM.containsMouse ? "#ffffff" : ThemeState.textMuted
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: entryWrap.cleanTxt
                                    color: (entryWrap.canClick && rowM.containsMouse) ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 13
                                    font.weight: Font.Normal
                                    elide: Text.ElideRight
                                }

                                Image {
                                    visible: entryWrap.isSub
                                    width: 12
                                    height: 12
                                    sourceSize: Qt.size(12, 12)
                                    source: trayMenuPanel.svgUri(
                                        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                        ((entryWrap.canClick && rowM.containsMouse) ? '#ffffff' : ThemeState.textMuted.toString()) +
                                        '" stroke-width="2.2"><polyline points="9 18 15 12 9 6"/></svg>'
                                    )
                                }
                            }

                            MouseArea {
                                id: rowM
                                anchors.fill: parent
                                enabled: entryWrap.canClick
                                hoverEnabled: true
                                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: {
                                    if (entryWrap.isSub) {
                                        trayMenuPanel.pushSubmenu(entryWrap.modelData);
                                    } else {
                                        entryWrap.modelData.triggered();
                                        ThemeState.closeTray();
                                    }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    visible: trayMenuPanel.activeItem !== null && (!trayMenuPanel.activeItem.hasMenu || trayMenuPanel.rawEntries.length === 0)
                    width: parent.width
                    height: 34
                    radius: 0
                    color: fallbackOpenM.containsMouse ? ThemeState.accentColor : "transparent"

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        text: trayMenuPanel.activeItem && trayMenuPanel.activeItem.hasMenu ? "Loading menu..." : "Open"
                        color: fallbackOpenM.containsMouse ? "#ffffff" : (trayMenuPanel.activeItem && trayMenuPanel.activeItem.hasMenu ? ThemeState.textMuted : ThemeState.text)
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
                    }

                    MouseArea {
                        id: fallbackOpenM
                        anchors.fill: parent
                        enabled: trayMenuPanel.activeItem !== null && !trayMenuPanel.activeItem.hasMenu
                        hoverEnabled: true
                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                        onClicked: {
                            if (trayMenuPanel.activeItem) trayMenuPanel.activeItem.activate();
                            ThemeState.closeTray();
                        }
                    }
                }
            }
        }
    }
}
