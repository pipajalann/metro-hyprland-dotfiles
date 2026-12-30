import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import "../../services"
import "../common"

Rectangle {
    id: modalRoot

    readonly property bool isOpen: ThemeState.editingTileSlot.length > 0
    property string filterText: ""

    visible: isOpen
    color: Qt.rgba(0, 0, 0, 0.76)
    z: 50

    onIsOpenChanged: {
        if (isOpen) {
            filterText = "";
            appFilterInput.forceActiveFocus();
        }
    }

    readonly property var currentOverride: (isOpen && ThemeState.tileOverrides && ThemeState.tileOverrides[ThemeState.editingTileSlot])
        ? ThemeState.tileOverrides[ThemeState.editingTileSlot]
        : null
    readonly property bool hasAnyOverride: currentOverride !== null && (
        (typeof currentOverride.name === "string" && currentOverride.name.length > 0) ||
        (typeof currentOverride.colorKey === "string" && currentOverride.colorKey.length > 0)
    )

    readonly property var filteredApps: {
        const raw = DesktopEntries.applications.values;
        const q = modalRoot.filterText.trim().toLowerCase();
        const out = [];
        if (raw) {
            for (let i = 0; i < raw.length; i++) {
                const e = raw[i];
                if (!e || e.noDisplay || !e.name) continue;
                if (q.length > 0 && !e.name.toLowerCase().includes(q)) continue;
                out.push(e);
            }
        }
        out.sort(function(a, b) {
            return a.name.toLowerCase().localeCompare(b.name.toLowerCase());
        });
        return out;
    }

    // Klik area gelap di luar kotak untuk tutup
    MouseArea {
        anchors.fill: parent
        onClicked: ThemeState.closeTileEditor()
    }

    readonly property bool isMainStartSlot: isOpen && !ThemeState.editingTileSlot.startsWith("small_")
    readonly property int currentTileSpan: isMainStartSlot ? ThemeState.getStartTileSpan(ThemeState.editingTileSlot) : 1

    Rectangle {
        id: dialogBox
        anchors.centerIn: parent
        width: 520
        height: modalRoot.isMainStartSlot ? 630 : 560
        color: ThemeState.surface
        border.width: 1
        border.color: ThemeState.accentColor
        radius: 0

        // Cegah klik di dalam kotak menembus ke backdrop
        MouseArea {
            anchors.fill: parent
            onClicked: function(mouse) { mouse.accepted = true; }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 22
            spacing: 16

            // === HEADER ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Column {
                    Layout.fillWidth: true
                    spacing: 2

                    Text {
                        text: "CUSTOMIZE TILE"
                        color: ThemeState.accentColor
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        font.letterSpacing: 1.4
                        font.weight: Font.DemiBold
                    }

                    Text {
                        text: ThemeState.editingTileTitle
                        color: ThemeState.text
                        font.family: ThemeState.fontLight
                        font.pixelSize: 26
                        font.weight: Font.Light
                        elide: Text.ElideRight
                        width: 310
                    }
                }

                // Tombol Reset Bawaan
                Rectangle {
                    visible: modalRoot.hasAnyOverride
                    Layout.preferredWidth: resetLbl.implicitWidth + 22
                    Layout.preferredHeight: 34
                    radius: 0
                    color: resetMa.containsMouse ? "#e51400" : ThemeState.surface2
                    border.width: 1
                    border.color: resetMa.containsMouse ? "#e51400" : ThemeState.border

                    Text {
                        id: resetLbl
                        anchors.centerIn: parent
                        text: "Reset Default"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: resetMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.resetTileSlot(ThemeState.editingTileSlot)
                    }
                }

                // Tombol Tutup
                Rectangle {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34
                    radius: 0
                    color: closeMa.containsMouse ? ThemeState.accentColor : ThemeState.surface2
                    border.width: 1
                    border.color: closeMa.containsMouse ? ThemeState.accentColor : ThemeState.border

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 14
                    }

                    MouseArea {
                        id: closeMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.closeTileEditor()
                    }
                }
            }

            // === POSISI & UKURAN TILE (Start Screen main slots) ===
            Column {
                visible: modalRoot.isMainStartSlot
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "POSITION & SIZE"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.letterSpacing: 1.2
                    font.weight: Font.DemiBold
                }

                RowLayout {
                    width: parent.width
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 44
                        Layout.preferredHeight: 34
                        radius: 0
                        color: mvLeftMa.containsMouse ? ThemeState.hiAccent : ThemeState.surface2
                        border.width: 1
                        border.color: mvLeftMa.containsMouse ? ThemeState.hiAccent : ThemeState.border

                        Image {
                            anchors.centerIn: parent
                            width: 16; height: 16; sourceSize: Qt.size(32, 32)
                            source: MetroIcons.glyph("chevron-left", mvLeftMa.containsMouse ? ThemeState.hiAccentText : ThemeState.text)
                        }

                        MouseArea {
                            id: mvLeftMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.moveStartTile(ThemeState.editingTileSlot, -1)
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 44
                        Layout.preferredHeight: 34
                        radius: 0
                        color: mvRightMa.containsMouse ? ThemeState.hiAccent : ThemeState.surface2
                        border.width: 1
                        border.color: mvRightMa.containsMouse ? ThemeState.hiAccent : ThemeState.border

                        Image {
                            anchors.centerIn: parent
                            width: 16; height: 16; sourceSize: Qt.size(32, 32)
                            source: MetroIcons.glyph("chevron-right", mvRightMa.containsMouse ? ThemeState.hiAccentText : ThemeState.text)
                        }

                        MouseArea {
                            id: mvRightMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.moveStartTile(ThemeState.editingTileSlot, 1)
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: swapGrpLbl.implicitWidth + 20
                        Layout.preferredHeight: 34
                        radius: 0
                        color: swapGrpMa.containsMouse ? ThemeState.hiAccent : ThemeState.surface2
                        border.width: 1
                        border.color: swapGrpMa.containsMouse ? ThemeState.hiAccent : ThemeState.border

                        Text {
                            id: swapGrpLbl
                            anchors.centerIn: parent
                            text: "SWAP GROUP"
                            color: swapGrpMa.containsMouse ? ThemeState.hiAccentText : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.6
                        }

                        MouseArea {
                            id: swapGrpMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.swapStartTileGroup(ThemeState.editingTileSlot)
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        readonly property bool active: modalRoot.currentTileSpan === 1
                        Layout.preferredWidth: 82
                        Layout.preferredHeight: 34
                        radius: 0
                        color: active ? ThemeState.hiAccent : (szMedMa.containsMouse ? ThemeState.surface2 : ThemeState.bg)
                        border.width: 1
                        border.color: active ? ThemeState.hiAccent : ThemeState.border

                        Text {
                            anchors.centerIn: parent
                            text: "MEDIUM"
                            color: parent.active ? ThemeState.hiAccentText : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.6
                        }

                        MouseArea {
                            id: szMedMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.setStartTileSpan(ThemeState.editingTileSlot, 1)
                        }
                    }

                    Rectangle {
                        readonly property bool active: modalRoot.currentTileSpan === 2
                        Layout.preferredWidth: 74
                        Layout.preferredHeight: 34
                        radius: 0
                        color: active ? ThemeState.hiAccent : (szWideMa.containsMouse ? ThemeState.surface2 : ThemeState.bg)
                        border.width: 1
                        border.color: active ? ThemeState.hiAccent : ThemeState.border

                        Text {
                            anchors.centerIn: parent
                            text: "WIDE"
                            color: parent.active ? ThemeState.hiAccentText : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                            font.letterSpacing: 0.6
                        }

                        MouseArea {
                            id: szWideMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.setStartTileSpan(ThemeState.editingTileSlot, 2)
                        }
                    }
                }
            }

            // === PILIH WARNA TILE ===
            Column {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "TILE COLOR"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.letterSpacing: 1.2
                    font.weight: Font.DemiBold
                }

                Row {
                    spacing: 8

                    Repeater {
                        model: ThemeState.tileColorPalette

                        Rectangle {
                            id: colorSwatch
                            required property var modelData
                            readonly property bool selected: modalRoot.currentOverride !== null &&
                                modalRoot.currentOverride.colorKey === modelData.key
                            width: 36
                            height: 36
                            radius: 0
                            color: modelData.key === "accent" ? ThemeState.accentColor : modelData.hex
                            border.width: selected ? 2 : (swatchMa.containsMouse ? 2 : 1)
                            border.color: selected ? "#ffffff" : (swatchMa.containsMouse ? Qt.rgba(1, 1, 1, 0.7) : ThemeState.border)

                            Text {
                                visible: colorSwatch.selected
                                anchors.centerIn: parent
                                text: "✓"
                                color: "#ffffff"
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 15
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                id: swatchMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: ThemeState.setTileColor(ThemeState.editingTileSlot, colorSwatch.modelData.key)
                            }
                        }
                    }
                }
            }

            // === CARI & PILIH APLIKASI ===
            Text {
                text: "SELECT APP"
                color: ThemeState.textMuted
                font.family: ThemeState.fontFamily
                font.pixelSize: 11
                font.letterSpacing: 1.2
                font.weight: Font.DemiBold
            }

            TextField {
                id: appFilterInput
                Layout.fillWidth: true
                text: modalRoot.filterText
                placeholderText: "Search apps..."
                placeholderTextColor: ThemeState.textMuted
                color: ThemeState.text
                font.family: ThemeState.fontFamily
                font.pixelSize: 14
                leftPadding: 12
                rightPadding: 12
                topPadding: 8
                bottomPadding: 8
                background: Rectangle {
                    color: ThemeState.bg
                    border.width: 1
                    border.color: ThemeState.accentColor
                    radius: 0
                }
                onTextChanged: {
                    if (modalRoot.filterText !== text) {
                        modalRoot.filterText = text;
                    }
                }
                Keys.onReturnPressed: {
                    if (modalRoot.filteredApps.length > 0) {
                        ThemeState.setTileApp(ThemeState.editingTileSlot, modalRoot.filteredApps[0]);
                    }
                }
                Keys.onEnterPressed: {
                    if (modalRoot.filteredApps.length > 0) {
                        ThemeState.setTileApp(ThemeState.editingTileSlot, modalRoot.filteredApps[0]);
                    }
                }
                Keys.onEscapePressed: ThemeState.closeTileEditor()
            }

            ListView {
                id: pickerList
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 4
                model: modalRoot.filteredApps

                ScrollBar.vertical: ScrollBar {
                    policy: ScrollBar.AsNeeded
                    width: 4
                }

                delegate: Rectangle {
                    id: appRowItem
                    required property var modelData
                    width: pickerList.width - 8
                    height: 44
                    radius: 0
                    color: rowMa.containsMouse ? ThemeState.surface2 : "transparent"
                    border.width: rowMa.containsMouse ? 1 : 0
                    border.color: ThemeState.accentColor

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 12

                        Rectangle {
                            width: 32
                            height: 32
                            anchors.verticalCenter: parent.verticalCenter
                            color: ThemeState.accentColor
                            radius: 0

                            MetroAppIcon {
                                anchors.centerIn: parent
                                iconSize: 18
                                iconColor: "#ffffff"
                                iconName: appRowItem.modelData.icon || ""
                                appName: appRowItem.modelData.name || ""
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 52
                            text: appRowItem.modelData.name || ""
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 15
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        id: rowMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.setTileApp(ThemeState.editingTileSlot, appRowItem.modelData)
                    }
                }
            }
        }
    }
}
