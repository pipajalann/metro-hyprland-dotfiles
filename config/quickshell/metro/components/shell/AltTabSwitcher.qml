import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "../../services"
import "../common"

PanelWindow {
    id: switcher

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    margins.left: (!ThemeState.autoHideTaskbar && ThemeState.taskbarOnLeft) ? 52 : 0
    margins.right: (!ThemeState.autoHideTaskbar && !ThemeState.taskbarOnLeft) ? 52 : 0
    exclusiveZone: -1
    color: "transparent"
    visible: ThemeState.altTabOpen

    WlrLayershell.namespace: "metro-alttab"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: ThemeState.altTabOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    property var windowItems: []
    property int selectedIndex: 0

    // Compact Windows 11-style grid: max 4 columns, exact 16:9 thumbnails with zero dead space
    readonly property int itemCount: windowItems.length
    readonly property int gridCols: Math.max(1, Math.min(4, itemCount))
    readonly property int gridRows: Math.max(1, Math.ceil(itemCount / gridCols))

    function buildWindowList() {
        Hyprland.refreshToplevels();
        const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        const list = [];

        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl) continue;
            const ipc = tl.lastIpcObject || {};
            const rawClass = (tl.wayland && tl.wayland.appId)
                || ipc.class
                || ipc.initialClass
                || "";
            if (!rawClass) continue;

            const k = ThemeState.normalizeAppKey(rawClass);
            const tlTitle = String(tl.title || ipc.title || "");
            const wsName = String((tl.workspace && tl.workspace.name) || (ipc.workspace && ipc.workspace.name) || "");
            // Skip dropdown scratchpad & transient Metro Security dialog from Alt+Tab
            if (k === "metro-scratchpad" || k === "org.quickshell" || k === "quickshell" || tlTitle === "Metro Security" || wsName.indexOf("special:") === 0) {
                continue;
            }

            const entry = DesktopEntries.byId(rawClass)
                || DesktopEntries.heuristicLookup(rawClass)
                || null;
            const wsId = (tl.workspace && tl.workspace.id)
                ? tl.workspace.id
                : ((ipc.workspace && ipc.workspace.id) || 0);
            const hist = (typeof ipc.focusHistoryID === "number")
                ? ipc.focusHistoryID
                : (tl.activated ? 0 : (100 + i));

            list.push({
                name: (entry && entry.name) ? entry.name : rawClass,
                icon: (entry && entry.icon) ? entry.icon : rawClass,
                title: tl.title || ipc.title || rawClass,
                wsId: wsId,
                hist: hist,
                toplevel: tl
            });
        }

        // Sort MRU (0 = currently focused, 1 = previous)
        list.sort(function(a, b) { return a.hist - b.hist; });
        windowItems = list;
        if (selectedIndex >= list.length) {
            selectedIndex = Math.max(0, list.length - 1);
        }
    }

    function closeOtherPanels() {
        ThemeState.closeStart();
        ThemeState.closeAllFlyouts("");
    }

    // Called on Alt+Tab / Alt+Shift+Tab (releasing Alt commits immediately like Windows)
    function step(delta) {
        if (!ThemeState.altTabOpen) {
            closeOtherPanels();
            buildWindowList();
            if (windowItems.length === 0) return;
            selectedIndex = windowItems.length > 1
                ? (delta > 0 ? 1 : windowItems.length - 1)
                : 0;
            ThemeState.altTabOpen = true;
            pageRoot.forceActiveFocus();
        } else {
            if (windowItems.length === 0) {
                ThemeState.altTabOpen = false;
                return;
            }
            selectedIndex = (selectedIndex + delta + windowItems.length) % windowItems.length;
        }
    }

    function commit() {
        if (!ThemeState.altTabOpen) return;
        const target = (selectedIndex >= 0 && selectedIndex < windowItems.length)
            ? windowItems[selectedIndex]
            : null;
        ThemeState.altTabOpen = false;
        windowItems = [];
        if (!target || !target.toplevel) return;

        if (target.wsId > 0) {
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + target.wsId + " })");
        }
        if (target.toplevel.wayland) {
            target.toplevel.wayland.activate();
        }
    }

    function cancel() {
        ThemeState.altTabOpen = false;
        windowItems = [];
    }

    function closeWindowAt(idx) {
        if (idx < 0 || idx >= windowItems.length) return;
        const target = windowItems[idx];
        if (target && target.toplevel && target.toplevel.wayland) {
            target.toplevel.wayland.close();
            refreshAfterClose.restart();
        }
    }

    Timer {
        id: refreshAfterClose
        interval: 160
        repeat: false
        onTriggered: {
            if (!ThemeState.altTabOpen) return;
            switcher.buildWindowList();
            if (switcher.windowItems.length === 0) {
                switcher.cancel();
            }
        }
    }

    Item {
        id: pageRoot
        anchors.fill: parent
        focus: true

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Right) {
                event.accepted = true;
                switcher.step(1);
            } else if (event.key === Qt.Key_Left) {
                event.accepted = true;
                switcher.step(-1);
            } else if (event.key === Qt.Key_Down) {
                event.accepted = true;
                switcher.step(switcher.gridCols);
            } else if (event.key === Qt.Key_Up) {
                event.accepted = true;
                switcher.step(-switcher.gridCols);
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                switcher.commit();
            } else if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                switcher.cancel();
            }
        }

        Keys.onReleased: function(event) {
            if (event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr) {
                event.accepted = true;
                switcher.commit();
            }
        }

        // Subtle backdrop dim (click outside to cancel)
        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.42)

            MouseArea {
                anchors.fill: parent
                onClicked: switcher.cancel()
            }
        }

        // Compact Windows 11-style centered container
        Rectangle {
            id: container
            anchors.centerIn: parent

            readonly property int pad: 16
            readonly property int gap: 12
            readonly property int barH: 32
            readonly property int maxW: Math.max(360, Math.floor(pageRoot.width * 0.80))
            readonly property int maxH: Math.max(260, Math.floor(pageRoot.height * 0.72))

            readonly property real baseW: switcher.itemCount <= 2 ? 320 : (switcher.itemCount === 3 ? 304 : 286)
            readonly property real maxCardWByWidth: Math.floor((maxW - pad * 2 - (switcher.gridCols - 1) * gap) / switcher.gridCols)
            readonly property real maxPreviewHByHeight: Math.floor((maxH - pad * 2 - (switcher.gridRows - 1) * gap) / switcher.gridRows) - barH
            readonly property real maxCardWByHeight: Math.floor(Math.max(100, maxPreviewHByHeight) * 16.0 / 9.0)

            readonly property int cardW: Math.max(180, Math.floor(Math.min(baseW, maxCardWByWidth, maxCardWByHeight)))
            readonly property int previewH: Math.max(100, Math.round(cardW * 9.0 / 16.0))
            readonly property int cardH: barH + previewH

            width: winGrid.implicitWidth + pad * 2
            height: winGrid.implicitHeight + pad * 2
            radius: 0
            color: ThemeState.flyoutBg
            border.width: 1
            border.color: ThemeState.flyoutBorder

            // Block backdrop click inside container
            MouseArea {
                anchors.fill: parent
            }

            Grid {
                id: winGrid
                anchors.centerIn: parent
                columns: switcher.gridCols
                spacing: container.gap

                Repeater {
                    model: switcher.windowItems

                    Rectangle {
                        id: winCard
                        required property var modelData
                        required property int index
                        readonly property bool isSelected: index === switcher.selectedIndex

                        width: container.cardW
                        height: container.cardH
                        radius: 0
                        color: ThemeState.flyoutItemBg
                        border.width: isSelected ? 2 : 1
                        border.color: isSelected
                            ? ThemeState.accentColor
                            : (cardMouse.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder)
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Compact 32px Header Bar (Icon + Title + WS + Hover Close X)
                            Rectangle {
                                Layout.fillWidth: true
                                height: container.barH
                                radius: 0
                                color: winCard.isSelected ? ThemeState.accentColor : ThemeState.flyoutListBg

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 5
                                    spacing: 8

                                    MetroAppIcon {
                                        iconName: winCard.modelData.icon
                                        appName: winCard.modelData.name
                                        iconSize: 15
                                        iconColor: winCard.isSelected ? "#ffffff" : ThemeState.text
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: winCard.modelData.title || winCard.modelData.name
                                        textFormat: Text.PlainText
                                        color: winCard.isSelected ? "#ffffff" : ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 12
                                        font.weight: winCard.isSelected ? Font.DemiBold : Font.Normal
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        visible: winCard.modelData.wsId > 0
                                        text: "P" + winCard.modelData.wsId
                                        color: winCard.isSelected ? Qt.rgba(1, 1, 1, 0.84) : ThemeState.textMuted
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                    }

                                    Rectangle {
                                        width: 22
                                        height: 22
                                        radius: 0
                                        color: closeCardM.containsMouse ? "#e51400" : "transparent"

                                        Text {
                                            anchors.centerIn: parent
                                            text: "✕"
                                            color: (closeCardM.containsMouse || winCard.isSelected) ? "#ffffff" : ThemeState.textMuted
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 10
                                        }

                                        MouseArea {
                                            id: closeCardM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: switcher.closeWindowAt(winCard.index)
                                        }
                                    }
                                }
                            }

                            // Tight 16:9 Live Window Preview (zero black dead space!)
                            Rectangle {
                                id: previewHost
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                color: ThemeState.bg
                                clip: true

                                ScreencopyView {
                                    id: livePreview
                                    anchors.centerIn: parent
                                    captureSource: (switcher.visible && winCard.modelData.toplevel && winCard.modelData.toplevel.wayland)
                                        ? winCard.modelData.toplevel.wayland
                                        : null
                                    live: switcher.visible
                                    paintCursor: false
                                    constraintSize: Qt.size(previewHost.width, previewHost.height)

                                    readonly property real srcW: sourceSize.width > 0 ? sourceSize.width : 16
                                    readonly property real srcH: sourceSize.height > 0 ? sourceSize.height : 9
                                    readonly property real fitScale: Math.min(previewHost.width / srcW, previewHost.height / srcH)
                                    width: Math.max(1, Math.round(srcW * fitScale))
                                    height: Math.max(1, Math.round(srcH * fitScale))
                                }

                                MetroAppIcon {
                                    visible: !livePreview.hasContent
                                    anchors.centerIn: parent
                                    iconName: winCard.modelData.icon
                                    appName: winCard.modelData.name
                                    iconSize: 40
                                    iconColor: ThemeState.textMuted
                                }
                            }
                        }

                        MouseArea {
                            id: cardMouse
                            anchors.fill: parent
                            anchors.topMargin: container.barH
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                            cursorShape: Qt.PointingHandCursor
                            onEntered: switcher.selectedIndex = winCard.index
                            onClicked: function(mouse) {
                                if (mouse.button === Qt.MiddleButton) {
                                    switcher.closeWindowAt(winCard.index);
                                } else {
                                    switcher.selectedIndex = winCard.index;
                                    switcher.commit();
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
