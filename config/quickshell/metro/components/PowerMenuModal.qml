import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "../services"

PanelWindow {
    id: win

    signal requestLock()

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "transparent"
    visible: ThemeState.powerMenuOpen

    WlrLayershell.namespace: "metro-powermenu"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property int selectedIndex: 0
    property int confirmIndex: -1
    property bool hibernateAvailable: false

    readonly property var actions: [
        {
            id: "lock",
            label: "Lock",
            danger: false,
            needsConfirm: false,
            icon: '<rect x="5" y="11" width="14" height="10"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/><circle cx="12" cy="16" r="1.2" fill="currentColor" stroke="none"/>'
        },
        {
            id: "shutdown",
            label: "Shutdown",
            danger: true,
            needsConfirm: true,
            icon: '<line x1="12" y1="2" x2="12" y2="12"/><path d="M18.36 6.64a9 9 0 1 1-12.73 0"/>'
        },
        {
            id: "suspend",
            label: "Suspend",
            danger: false,
            needsConfirm: false,
            icon: '<circle cx="12" cy="12" r="9"/><line x1="9.5" y1="8.5" x2="9.5" y2="15.5"/><line x1="14.5" y1="8.5" x2="14.5" y2="15.5"/>'
        },
        {
            id: "reboot",
            label: "Reboot",
            danger: false,
            needsConfirm: true,
            icon: '<polyline points="23 4 23 10 17 10"/><path d="M20.5 15A9 9 0 1 1 21.3 8.5L23 10"/>'
        },
        {
            id: "logout",
            label: "Logout",
            danger: false,
            needsConfirm: true,
            icon: '<path d="M9 21H5a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" y1="12" x2="9" y2="12"/>'
        },
        {
            id: "hibernate",
            label: "Hibernate",
            danger: false,
            needsConfirm: false,
            icon: '<circle cx="12" cy="12" r="9"/><line x1="12" y1="7.5" x2="12" y2="16.5"/>'
        }
    ]

    function iconUri(rawBody, colorHex) {
        const c = String(colorHex || "#ffffff");
        const body = rawBody.replace(/currentColor/g, c);
        const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 24 24" fill="none" stroke="' +
            c + '" stroke-width="1.65" stroke-linecap="square" stroke-linejoin="miter">' + body + '</svg>';
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function moveSelection(dx, dy) {
        const cols = 3;
        const rows = 2;
        let col = selectedIndex % cols;
        let row = Math.floor(selectedIndex / cols);
        col = (col + dx + cols) % cols;
        row = (row + dy + rows) % rows;
        const next = row * cols + col;
        if (next !== selectedIndex) {
            selectedIndex = next;
            confirmIndex = -1;
            confirmTimer.stop();
        }
    }

    function triggerAction(idx) {
        if (idx < 0 || idx >= actions.length) return;
        const item = actions[idx];
        selectedIndex = idx;

        if (item.id === "hibernate" && !hibernateAvailable) {
            confirmIndex = -1;
            ThemeState.showToast("Hibernate unavailable (no disk swap)");
            return;
        }

        if (item.needsConfirm && confirmIndex !== idx) {
            confirmIndex = idx;
            confirmTimer.restart();
            return;
        }

        confirmIndex = -1;
        confirmTimer.stop();

        if (item.id === "lock") {
            win.requestLock();
            return;
        }

        if (item.id === "shutdown") {
            Quickshell.execDetached(["systemctl", "poweroff"]);
        } else if (item.id === "suspend") {
            Quickshell.execDetached(["systemctl", "suspend"]);
        } else if (item.id === "reboot") {
            Quickshell.execDetached(["systemctl", "reboot"]);
        } else if (item.id === "logout") {
            Quickshell.execDetached([
                "sh", "-c",
                "hyprctl dispatch 'hl.dsp.exit()' >/dev/null 2>&1 || hyprctl dispatch exit >/dev/null 2>&1 || loginctl terminate-session \"$XDG_SESSION_ID\""
            ]);
        } else if (item.id === "hibernate") {
            Quickshell.execDetached(["systemctl", "hibernate"]);
        }
        ThemeState.closePowerMenu();
    }

    Timer {
        id: confirmTimer
        interval: 3500
        repeat: false
        onTriggered: win.confirmIndex = -1
    }

    Timer {
        id: focusTimer
        interval: 30
        repeat: false
        onTriggered: {
            if (win.visible) backdrop.forceActiveFocus();
        }
    }

    // Check once per open whether a non-zram disk swap is active for Hibernate
    Process {
        id: swapCheckProc
        command: ["sh", "-c", "awk 'NR>1 && $1 !~ /^\\/dev\\/zram/ { found=1 } END { exit !found }' /proc/swaps"]
        onExited: function(exitCode) {
            win.hibernateAvailable = (exitCode === 0);
        }
    }

    Component.onCompleted: {
        if (visible) {
            selectedIndex = 0;
            confirmIndex = -1;
            swapCheckProc.running = true;
            focusTimer.restart();
        }
    }

    onVisibleChanged: {
        if (visible) {
            selectedIndex = 0;
            confirmIndex = -1;
            confirmTimer.stop();
            swapCheckProc.running = true;
            focusTimer.restart();
        } else {
            confirmIndex = -1;
            confirmTimer.stop();
        }
    }

    Rectangle {
        id: backdrop
        anchors.fill: parent
        color: ThemeState.darkTheme ? Qt.rgba(0, 0, 0, 0.80) : Qt.rgba(1, 1, 1, 0.84)
        focus: true
        opacity: win.visible ? 1.0 : 0.0

        Behavior on opacity {
            NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
        }

        // Subtle accent wash matching Metro lockscreen
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop {
                    position: 1.0
                    color: Qt.rgba(
                        Qt.color(ThemeState.accentColor).r,
                        Qt.color(ThemeState.accentColor).g,
                        Qt.color(ThemeState.accentColor).b,
                        ThemeState.darkTheme ? 0.14 : 0.10
                    )
                }
            }
        }

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                if (win.confirmIndex >= 0) {
                    win.confirmIndex = -1;
                    confirmTimer.stop();
                } else {
                    ThemeState.closePowerMenu();
                }
            } else if (event.key === Qt.Key_Left || event.key === Qt.Key_H) {
                event.accepted = true;
                win.moveSelection(-1, 0);
            } else if (event.key === Qt.Key_Right || event.key === Qt.Key_L) {
                event.accepted = true;
                win.moveSelection(1, 0);
            } else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) {
                event.accepted = true;
                win.moveSelection(0, -1);
            } else if (event.key === Qt.Key_Down || event.key === Qt.Key_J) {
                event.accepted = true;
                win.moveSelection(0, 1);
            } else if (event.key === Qt.Key_Tab) {
                event.accepted = true;
                win.selectedIndex = (win.selectedIndex + 1) % win.actions.length;
                win.confirmIndex = -1;
                confirmTimer.stop();
            } else if (event.key === Qt.Key_Backtab) {
                event.accepted = true;
                win.selectedIndex = (win.selectedIndex - 1 + win.actions.length) % win.actions.length;
                win.confirmIndex = -1;
                confirmTimer.stop();
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                event.accepted = true;
                win.triggerAction(win.selectedIndex);
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: ThemeState.closePowerMenu()
        }

        GridLayout {
            id: tileGrid
            anchors.centerIn: parent
            columns: 3
            rows: 2
            columnSpacing: 16
            rowSpacing: 16

            readonly property int tileW: Math.min(276, Math.max(190, Math.floor((backdrop.width - 180) / 3)))
            readonly property int tileH: Math.min(212, Math.max(150, Math.floor((backdrop.height - 200) / 2)))

            Repeater {
                model: win.actions

                Rectangle {
                    id: tile
                    required property var modelData
                    required property int index

                    readonly property bool isDisabled: modelData.id === "hibernate" && !win.hibernateAvailable
                    readonly property bool isSelected: win.selectedIndex === index
                    readonly property bool isArmed: win.confirmIndex === index
                    readonly property bool isHovered: tileMouse.containsMouse
                    readonly property bool isActive: !isDisabled && (isArmed || isHovered || isSelected)

                    readonly property bool isDangerActive: isArmed || (modelData.danger && isActive)
                    readonly property color activeBg: isDangerActive
                        ? ThemeState.dangerColor
                        : ThemeState.hiAccent
                    readonly property color idleBg: ThemeState.darkTheme
                        ? Qt.rgba(0.08, 0.08, 0.08, 0.92)
                        : Qt.rgba(0.95, 0.95, 0.96, 0.95)
                    readonly property color fgColor: isActive
                        ? (isDangerActive ? "#ffffff" : ThemeState.hiAccentText)
                        : (isDisabled ? ThemeState.textMuted : ThemeState.text)

                    Layout.preferredWidth: tileGrid.tileW
                    Layout.preferredHeight: tileGrid.tileH
                    radius: 0
                    opacity: isDisabled ? 0.42 : 1.0
                    color: isActive ? activeBg : idleBg
                    border.width: isActive ? 2 : 1
                    border.color: isActive
                        ? ((isArmed || modelData.danger) ? "#ff4d3d" : ThemeState.hiAccent)
                        : ThemeState.border

                    Behavior on color {
                        ColorAnimation { duration: 100 }
                    }

                    Column {
                        anchors.centerIn: parent
                        spacing: 18

                        Image {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: 56
                            height: 56
                            sourceSize: Qt.size(112, 112)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            source: win.iconUri(tile.modelData.icon, tile.fgColor)
                        }

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: tile.isArmed
                                ? ("Confirm " + tile.modelData.label)
                                : tile.modelData.label
                            color: tile.fgColor
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 15
                            font.weight: tile.isActive ? Font.DemiBold : Font.Normal
                        }
                    }

                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: tile.isDisabled ? Qt.ArrowCursor : Qt.PointingHandCursor
                        onEntered: {
                            if (win.selectedIndex !== tile.index) {
                                win.selectedIndex = tile.index;
                                if (win.confirmIndex !== tile.index) {
                                    win.confirmIndex = -1;
                                    confirmTimer.stop();
                                }
                            }
                        }
                        onClicked: function(mouse) {
                            mouse.accepted = true;
                            win.triggerAction(tile.index);
                        }
                    }
                }
            }
        }
    }
}
