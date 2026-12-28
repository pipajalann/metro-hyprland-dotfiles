import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Widgets
import "../../services"

Item {
    id: root

    property string iconName: ""
    property string appName: ""
    property color iconColor: ThemeState.text
    property int iconSize: 20
    property bool forceMono: false

    implicitWidth: iconSize
    implicitHeight: iconSize

    readonly property string mode: (forceMono || ThemeState.monochromeMode) ? "mono" : (ThemeState.iconMode || "smart")
    readonly property bool isFirefoxIcon: MetroIcons.isFirefox(iconName, appName)
    readonly property string curatedSvg: isFirefoxIcon ? "" : MetroIcons.curatedFor(iconName, appName, iconColor)
    readonly property string systemPath: (iconName.length > 0) ? Quickshell.iconPath(iconName, true) : ""

    // In "color" mode, prefer native system icon before falling back to monochrome curated SVG
    readonly property bool useFirefoxVector: isFirefoxIcon && (mode !== "color" || systemPath.length === 0)
    readonly property bool useCuratedVector: !useFirefoxVector && curatedSvg.length > 0 && (mode !== "color" || systemPath.length === 0)
    readonly property bool hasSystemIcon: !useFirefoxVector && !useCuratedVector && systemPath.length > 0

    function isSymbolicOrSystemUtility(name, path) {
        const n = (name || "").toLowerCase();
        const p = (path || "").toLowerCase();
        if (!n) return true;
        if (n.endsWith("-symbolic") || p.includes("-symbolic.")) return true;
        // Raster images (PNG/JPG/WEBP/ICO/XPM) are almost always full-color app/game logos
        if (/\.(png|jpe?g|webp|ico|xpm)$/.test(p)) return false;
        const sysPrefixes = [
            "utilities-", "preferences-", "system-", "audio-", "network-",
            "battery-", "camera-", "video-", "dialog-", "drive-", "folder",
            "user-", "help-", "accessories-", "applications-", "input-",
            "media-", "multimedia-", "document-", "edit-", "view-",
            "security-", "weather-", "window-", "org.kde.plasma", "kcm"
        ];
        for (let i = 0; i < sysPrefixes.length; i++) {
            if (n.startsWith(sysPrefixes[i])) return true;
        }
        return false;
    }

    readonly property bool shouldColorizeSystem: hasSystemIcon && (
        mode === "mono" ||
        (mode === "smart" && isSymbolicOrSystemUtility(iconName, systemPath))
    )

    // 0. Firefox SVG Lokal Murni (tanpa arc command, di-tint ke iconColor)
    Item {
        visible: root.useFirefoxVector
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize

        Image {
            id: ffImg
            anchors.fill: parent
            sourceSize: Qt.size(128, 128)
            fillMode: Image.PreserveAspectFit
            smooth: true
            source: MetroIcons.firefoxFile()
            visible: false
        }

        MultiEffect {
            anchors.fill: ffImg
            source: ffImg
            colorization: 1.0
            colorizationColor: root.iconColor
        }
    }

    // 1. SVG Monokrom Resmi (CachyOS, Alacritty, Dolphin, Octopi, Discord, Zen)
    Image {
        visible: root.useCuratedVector
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize
        sourceSize: Qt.size(root.iconSize * 2, root.iconSize * 2)
        fillMode: Image.PreserveAspectFit
        smooth: true
        source: root.curatedSvg
    }

    // 2. Ikon Asli Aplikasi dari Sistem (Full Color untuk Game/App Baru di mode Smart/Color, Monokrom untuk utilitas)
    Item {
        visible: root.hasSystemIcon
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize

        IconImage {
            id: rawIcon
            anchors.fill: parent
            implicitSize: root.iconSize
            source: root.systemPath
            visible: !root.shouldColorizeSystem && status === Image.Ready
        }

        MultiEffect {
            anchors.fill: rawIcon
            source: rawIcon
            visible: root.shouldColorizeSystem && rawIcon.status === Image.Ready
            saturation: -1.0
            colorization: 1.0
            colorizationColor: root.iconColor
            brightness: 0.12
            contrast: 0.18
        }
    }

    // 3. Fallback SVG bersih jika aplikasi tidak punya ikon
    Image {
        visible: !root.useFirefoxVector && !root.useCuratedVector && (!root.hasSystemIcon || rawIcon.status === Image.Error)
        anchors.centerIn: parent
        width: root.iconSize
        height: root.iconSize
        sourceSize: Qt.size(root.iconSize * 2, root.iconSize * 2)
        fillMode: Image.PreserveAspectFit
        smooth: true
        source: MetroIcons.genericApp(root.iconColor)
    }
}
