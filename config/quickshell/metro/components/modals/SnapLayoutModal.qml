import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../services"

PanelWindow {
    id: win

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "transparent"
    visible: ThemeState.snapLayoutOpen

    WlrLayershell.namespace: "metro-snap-layout"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property int selectedIdx: 0

    readonly property var presets: [
        {
            id: "split50",
            key: "1",
            title: "50 / 50",
            sub: "Equal tile split"
        },
        {
            id: "focus65",
            key: "2",
            title: "65 / 35",
            sub: "Wide focus left"
        },
        {
            id: "center",
            key: "3",
            title: "Center 75%",
            sub: "Cozy floating"
        },
        {
            id: "corner",
            key: "4",
            title: "Corner Pin",
            sub: "Mini on all pages"
        }
    ]

    function applyPreset(presetId) {
        ThemeState.closeSnapLayout();
        let lua = "";
        if (presetId === "split50") {
            lua =
                'local w = hl.get_active_window(); if not w then return end; ' +
                'if w.pinned then hl.dispatch(hl.dsp.window.pin()) end; ' +
                'if w.floating then hl.dispatch(hl.dsp.window.float({ action = "unset" })) end; ' +
                'hl.dispatch(hl.dsp.layout("splitratio exact 1.0"))';
        } else if (presetId === "focus65") {
            lua =
                'local w = hl.get_active_window(); if not w then return end; ' +
                'if w.pinned then hl.dispatch(hl.dsp.window.pin()) end; ' +
                'if w.floating then hl.dispatch(hl.dsp.window.float({ action = "unset" })) end; ' +
                'hl.dispatch(hl.dsp.layout("splitratio exact 1.3"))';
        } else if (presetId === "center") {
            lua =
                'local w = hl.get_active_window(); if not w then return end; ' +
                'local m = hl.get_active_monitor(); local mw = (m and m.width) or 1920; local mh = (m and m.height) or 1080; ' +
                'local tw = math.floor(mw * 0.75); local th = math.floor(mh * 0.82); ' +
                'local tx = math.floor((mw - tw) / 2); local ty = math.floor((mh - th) / 2); ' +
                'if w.pinned then hl.dispatch(hl.dsp.window.pin()) end; ' +
                'if not w.floating then hl.dispatch(hl.dsp.window.float({ action = "set" })) end; ' +
                'hl.dispatch(hl.dsp.window.resize({ x = tw, y = th })); ' +
                'hl.dispatch(hl.dsp.window.move({ x = tx, y = ty }))';
        } else if (presetId === "corner") {
            lua =
                'local w = hl.get_active_window(); if not w then return end; ' +
                'local m = hl.get_active_monitor(); local mw = (m and m.width) or 1920; local mh = (m and m.height) or 1080; ' +
                'local tw = 520; local th = 310; ' +
                'local tx = mw - tw - 20; local ty = mh - th - 20; ' +
                'if not w.floating then hl.dispatch(hl.dsp.window.float({ action = "set" })) end; ' +
                'hl.dispatch(hl.dsp.window.resize({ x = tw, y = th })); ' +
                'hl.dispatch(hl.dsp.window.move({ x = tx, y = ty })); ' +
                'if not w.pinned then hl.dispatch(hl.dsp.window.pin()) end';
        }
        if (lua.length > 0) {
            Quickshell.execDetached(["hyprctl", "eval", lua]);
        }
    }

    onVisibleChanged: {
        if (visible) {
            selectedIdx = 0;
            keyScope.forceActiveFocus();
        }
    }

    Component.onCompleted: {
        if (visible) keyScope.forceActiveFocus();
    }

    Rectangle {
        id: keyScope
        anchors.fill: parent
        color: ThemeState.darkTheme ? Qt.rgba(0, 0, 0, 0.56) : Qt.rgba(0, 0, 0, 0.28)
        focus: true

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                ThemeState.closeSnapLayout();
            } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Backtab) {
                event.accepted = true;
                win.selectedIdx = (win.selectedIdx - 1 + win.presets.length) % win.presets.length;
            } else if (event.key === Qt.Key_Right || event.key === Qt.Key_Tab) {
                event.accepted = true;
                win.selectedIdx = (win.selectedIdx + 1) % win.presets.length;
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                event.accepted = true;
                win.applyPreset(win.presets[win.selectedIdx].id);
            } else if (event.key === Qt.Key_1) {
                event.accepted = true;
                win.applyPreset("split50");
            } else if (event.key === Qt.Key_2) {
                event.accepted = true;
                win.applyPreset("focus65");
            } else if (event.key === Qt.Key_3) {
                event.accepted = true;
                win.applyPreset("center");
            } else if (event.key === Qt.Key_4) {
                event.accepted = true;
                win.applyPreset("corner");
            }
        }

        MouseArea {
            anchors.fill: parent
            z: -1
            onClicked: ThemeState.closeSnapLayout()
        }

        Rectangle {
            anchors.centerIn: parent
            width: 608
            height: bodyCol.implicitHeight + 40
            radius: 0
            color: ThemeState.flyoutBg
            border.width: 1
            border.color: ThemeState.flyoutBorder

            ColumnLayout {
                id: bodyCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 20
                spacing: 14

                RowLayout {
                    Layout.fillWidth: true

                    Text {
                        Layout.fillWidth: true
                        text: "snap layout"
                        color: ThemeState.text
                        font.family: ThemeState.fontLight
                        font.pixelSize: 24
                        font.weight: Font.Light
                    }

                    Text {
                        text: "SUPER + Z"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontMono
                        font.pixelSize: 10
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Repeater {
                        model: win.presets

                        Rectangle {
                            id: snapCard
                            required property var modelData
                            required property int index
                            readonly property bool isSel: win.selectedIdx === index || snapM.containsMouse

                            Layout.fillWidth: true
                            Layout.preferredHeight: 126
                            radius: 0
                            color: isSel ? ThemeState.accentColor : ThemeState.flyoutItemBg

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 12
                                spacing: 10

                                // Geometric Mini Layout Diagram
                                Item {
                                    Layout.alignment: Qt.AlignHCenter
                                    Layout.preferredWidth: 78
                                    Layout.preferredHeight: 50

                                    Rectangle {
                                        anchors.fill: parent
                                        radius: 0
                                        color: "transparent"
                                        border.width: 1
                                        border.color: snapCard.isSel ? Qt.rgba(1, 1, 1, 0.55) : ThemeState.flyoutSubBorder
                                    }

                                    // 50 / 50
                                    Row {
                                        visible: snapCard.modelData.id === "split50"
                                        anchors.fill: parent
                                        anchors.margins: 4
                                        spacing: 4
                                        Rectangle { width: 33; height: 42; radius: 0; color: snapCard.isSel ? "#ffffff" : ThemeState.accentColor }
                                        Rectangle { width: 33; height: 42; radius: 0; color: snapCard.isSel ? Qt.rgba(1, 1, 1, 0.45) : ThemeState.textMuted }
                                    }

                                    // 65 / 35
                                    Row {
                                        visible: snapCard.modelData.id === "focus65"
                                        anchors.fill: parent
                                        anchors.margins: 4
                                        spacing: 4
                                        Rectangle { width: 44; height: 42; radius: 0; color: snapCard.isSel ? "#ffffff" : ThemeState.accentColor }
                                        Rectangle { width: 22; height: 42; radius: 0; color: snapCard.isSel ? Qt.rgba(1, 1, 1, 0.45) : ThemeState.textMuted }
                                    }

                                    // Center 75%
                                    Rectangle {
                                        visible: snapCard.modelData.id === "center"
                                        anchors.centerIn: parent
                                        width: 52
                                        height: 34
                                        radius: 0
                                        color: snapCard.isSel ? "#ffffff" : ThemeState.accentColor
                                    }

                                    // Corner Pin
                                    Rectangle {
                                        visible: snapCard.modelData.id === "corner"
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.margins: 5
                                        width: 30
                                        height: 20
                                        radius: 0
                                        color: snapCard.isSel ? "#ffffff" : ThemeState.accentColor
                                    }
                                }

                                Column {
                                    Layout.fillWidth: true
                                    spacing: 1

                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        text: snapCard.modelData.title
                                        color: snapCard.isSel ? "#ffffff" : ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                    }

                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        text: snapCard.modelData.sub
                                        color: snapCard.isSel ? Qt.rgba(1, 1, 1, 0.85) : ThemeState.textMuted
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 10
                                        elide: Text.ElideRight
                                    }
                                }
                            }

                            MouseArea {
                                id: snapM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onEntered: win.selectedIdx = snapCard.index
                                onClicked: win.applyPreset(snapCard.modelData.id)
                            }
                        }
                    }
                }
            }
        }
    }
}
