import QtQuick
import "../../services"

MetroTile {
    id: root

    required property string slotId
    property string defaultLabel: ""
    property string defaultIconName: ""
    property string defaultSvgSource: ""
    property color defaultColor: ThemeState.accentColor
    property bool defaultShowBorder: false
    property bool isSmall: false

    signal defaultTriggered()

    readonly property var ov: (ThemeState.tileOverrides && ThemeState.tileOverrides[slotId])
        ? ThemeState.tileOverrides[slotId]
        : null
    readonly property bool hasAppOverride: ov !== null && typeof ov.name === "string" && ov.name.length > 0

    tileColor: ThemeState.resolveTileColor(slotId, defaultColor)
    showBorder: defaultShowBorder || tileColor.toString().toLowerCase() === "#1e1e1e"
    label: isSmall ? "" : (hasAppOverride ? ov.name : defaultLabel)
    contentPadding: isSmall ? 6 : 18

    onClicked: {
        if (hasAppOverride) {
            ThemeState.launchTileOverride(ov);
        } else {
            root.defaultTriggered();
        }
    }

    onRightClicked: {
        const currentTitle = hasAppOverride ? ov.name : (defaultLabel || slotId);
        ThemeState.openTileEditor(slotId, currentTitle);
    }

    MetroAppIcon {
        visible: root.hasAppOverride || root.defaultSvgSource.length === 0
        anchors.centerIn: parent
        anchors.verticalCenterOffset: root.isSmall ? 0 : -8
        iconSize: root.isSmall ? 28 : 58
        iconColor: root.fgColor
        iconName: root.hasAppOverride ? (root.ov.icon || "") : root.defaultIconName
        appName: root.hasAppOverride ? (root.ov.name || "") : root.defaultLabel
    }

    Image {
        visible: !root.hasAppOverride && root.defaultSvgSource.length > 0
        anchors.centerIn: parent
        anchors.verticalCenterOffset: root.isSmall ? 0 : -8
        width: root.isSmall ? 28 : 58
        height: root.isSmall ? 28 : 58
        sourceSize: Qt.size(root.isSmall ? 56 : 120, root.isSmall ? 56 : 120)
        fillMode: Image.PreserveAspectFit
        smooth: true
        source: root.defaultSvgSource
    }
}
