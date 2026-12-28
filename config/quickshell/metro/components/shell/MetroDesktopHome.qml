import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import "../../services"

PanelWindow {
    id: homeWin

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
    visible: !ThemeState.overlayOpen && !ThemeState.screenLocked && homeWin.workspaceIsEmpty

    WlrLayershell.namespace: "metro-homescreen"
    WlrLayershell.layer: WlrLayer.Bottom
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    // 100% click-through so desktop gestures & Hyprland stay unobstructed
    mask: Region {}

    property int _wsTick: 0
    property bool specialWorkspaceOpen: false

    Timer {
        id: resyncTimer
        interval: 45
        repeat: false
        onTriggered: homeWin._wsTick++
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            const n = event.name;
            if (n === "activespecial" || n === "activespecialv2") {
                const raw = String(event.data || "");
                const parts = raw.split(",");
                const spName = (n === "activespecialv2" && parts.length >= 2 ? parts[1] : parts[0]).trim();
                homeWin.specialWorkspaceOpen = spName.length > 0;
                homeWin._wsTick++;
            } else if (
                n === "openwindow" || n === "closewindow" ||
                n === "movewindow" || n === "movewindowv2" ||
                n === "workspace" || n === "workspacev2" ||
                n === "focusedmon" || n === "focusedmonv2" ||
                n === "destroyworkspace" || n === "destroyworkspacev2" ||
                n === "pin"
            ) {
                Hyprland.refreshToplevels();
                Hyprland.refreshWorkspaces();
                homeWin._wsTick++;
                resyncTimer.restart();
            }
        }
    }

    Component.onCompleted: {
        Hyprland.refreshToplevels();
        Hyprland.refreshWorkspaces();
        homeWin._wsTick++;
        resyncTimer.restart();
    }

    // Show Desktop Home ONLY when the active workspace has zero non-pinned windows
    // (ignores floating pinned windows like Picture-in-Picture, while hiding behind normal/transparent apps)
    readonly property bool workspaceIsEmpty: {
        const _t = homeWin._wsTick;
        if (homeWin.specialWorkspaceOpen) return false;
        const ws = Hyprland.focusedWorkspace;
        const focusedId = ws ? ws.id : -1;
        const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        let hasPinned = false;
        for (let i = 0; i < tls.length; i++) {
            const tl = tls[i];
            if (!tl) continue;
            const ipc = tl.lastIpcObject;
            if (ipc && ipc.pinned) {
                hasPinned = true;
                continue;
            }
            const wid = tl.workspace ? tl.workspace.id : (ipc && ipc.workspace ? ipc.workspace.id : -999);
            if (focusedId > 0 && wid === focusedId) return false;
        }
        if (!hasPinned && ws && ws.lastIpcObject && typeof ws.lastIpcObject.windows === "number" && ws.lastIpcObject.windows > 0) {
            return false;
        }
        return true;
    }

    readonly property bool hasImageWallpaper: ThemeState.wallpaperPath.length > 0
    readonly property bool useLightInk: {
        if (hasImageWallpaper) return true;
        const hex = (ThemeState.wallpaperColor || "#000000").replace("#", "");
        if (hex.length !== 6) return ThemeState.darkTheme;
        const r = parseInt(hex.slice(0, 2), 16) || 0;
        const g = parseInt(hex.slice(2, 4), 16) || 0;
        const b = parseInt(hex.slice(4, 6), 16) || 0;
        const luma = (0.299 * r) + (0.587 * g) + (0.114 * b);
        return luma < 140;
    }

    readonly property color fgMain: useLightInk ? "#ffffff" : "#111111"
    readonly property color fgSub: useLightInk ? Qt.rgba(1, 1, 1, 0.78) : Qt.rgba(0, 0, 0, 0.70)
    readonly property color fgMuted: useLightInk ? Qt.rgba(1, 1, 1, 0.60) : Qt.rgba(0, 0, 0, 0.55)
    readonly property bool lowBattery: SystemState.batteryPresent && !SystemState.isCharging && SystemState.batteryPercent <= 15

    // Centered subtle CachyOS mark ONLY when using solid/black desktop background
    Image {
        visible: !homeWin.hasImageWallpaper
        anchors.centerIn: parent
        width: 112
        height: 112
        sourceSize: Qt.size(224, 224)
        source: MetroIcons.cachyos(ThemeState.hiAccent)
        opacity: homeWin.useLightInk ? 0.16 : 0.14
        smooth: true
    }

    // Subtle bottom readability scrim ONLY when an image wallpaper is active
    Rectangle {
        visible: homeWin.hasImageWallpaper
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: 240
        gradient: Gradient {
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.52) }
        }
    }

    // Bottom-Left Minimalist Metro Hero Block (Clock + Date + Weather + Battery)
    ColumnLayout {
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.leftMargin: 52
        anchors.bottomMargin: 44
        spacing: 6

        // Large Ultralight Metro Clock
        Text {
            Layout.alignment: Qt.AlignLeft
            text: SystemState.timeStr
            color: homeWin.lowBattery ? ThemeState.dangerColor : homeWin.fgMain
            font.family: ThemeState.fontLight
            font.pixelSize: 84
            font.weight: Font.Light
            lineHeight: 0.94
        }

        // Date Line
        Text {
            Layout.alignment: Qt.AlignLeft
            text: SystemState.dateStr
            color: homeWin.fgSub
            font.family: ThemeState.fontLight
            font.pixelSize: 22
            font.weight: Font.Light
        }

        // Weather + Battery Status Row (clean Metro spacing, zero bullet slop)
        RowLayout {
            Layout.alignment: Qt.AlignLeft
            Layout.topMargin: 4
            spacing: 18

            Text {
                visible: WeatherService.tempText !== "--°"
                text: WeatherService.tempText + "  " + WeatherService.conditionText
                color: homeWin.fgMuted
                font.family: ThemeState.fontFamily
                font.pixelSize: 14
                font.weight: Font.Normal
            }

            Text {
                visible: SystemState.batteryPresent && (SystemState.onBattery || homeWin.lowBattery)
                text: "Battery " + SystemState.batteryPercent + "%"
                color: homeWin.lowBattery ? ThemeState.dangerColor : homeWin.fgMuted
                font.family: ThemeState.fontFamily
                font.pixelSize: 14
                font.weight: homeWin.lowBattery ? Font.Bold : Font.Normal
            }
        }
    }

    // Bottom-Right Now Playing Block (only when media is actively playing)
    RowLayout {
        visible: SystemState.isPlaying && SystemState.musicTrackTitle.length > 0
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.rightMargin: 52
        anchors.bottomMargin: 44
        spacing: 12

        ColumnLayout {
            id: nowPlayingCol
            Layout.alignment: Qt.AlignVCenter
            spacing: 2

            Text {
                Layout.alignment: Qt.AlignRight
                Layout.maximumWidth: 420
                horizontalAlignment: Text.AlignRight
                text: SystemState.musicTrackTitle
                color: homeWin.fgMain
                font.family: ThemeState.fontFamily
                font.pixelSize: 15
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }

            Text {
                visible: SystemState.musicArtist.length > 0 && SystemState.musicArtist !== SystemState.musicTrackTitle
                Layout.alignment: Qt.AlignRight
                Layout.maximumWidth: 420
                horizontalAlignment: Text.AlignRight
                text: SystemState.musicArtist
                color: homeWin.fgMuted
                font.family: ThemeState.fontFamily
                font.pixelSize: 12
                elide: Text.ElideRight
            }
        }

        // Video / Album Thumbnail (0px flat Metro square, follows Monochrome Mode)
        Rectangle {
            Layout.preferredWidth: 44
            Layout.preferredHeight: 44
            Layout.alignment: Qt.AlignVCenter
            radius: 0
            color: Qt.rgba(0, 0, 0, 0.35)
            border.width: 1
            border.color: homeWin.useLightInk ? Qt.rgba(1, 1, 1, 0.18) : Qt.rgba(0, 0, 0, 0.18)
            clip: true

            Image {
                id: homeArtImg
                anchors.fill: parent
                source: SystemState.musicArtUrl
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                smooth: true
                visible: status === Image.Ready && !ThemeState.monochromeMode
            }

            MultiEffect {
                anchors.fill: homeArtImg
                source: homeArtImg
                saturation: -1.0
                visible: homeArtImg.status === Image.Ready && ThemeState.monochromeMode
            }

            Image {
                visible: homeArtImg.status !== Image.Ready
                anchors.centerIn: parent
                width: 20
                height: 20
                sourceSize: Qt.size(40, 40)
                source: MetroIcons.glyph("music", homeWin.fgMain)
            }
        }
    }
}
