import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Services.SystemTray
import "../services"

PanelWindow {
    id: bar

    anchors {
        top: true
        bottom: true
        right: true
    }

    implicitWidth: 52
    exclusiveZone: ThemeState.autoHideTaskbar ? 0 : 52
    color: "transparent"

    WlrLayershell.namespace: "metro-taskbar"
    WlrLayershell.layer: {
        if (bar.fullOverlayActive) {
            return WlrLayer.Top;
        }
        if (!ThemeState.autoHideTaskbar) {
            return ThemeState.overlayOpen ? WlrLayer.Overlay : WlrLayer.Top;
        }
        if (ThemeState.rightFlyoutOpen && !ThemeState.overlayOpen) {
            return WlrLayer.Top;
        }
        return (bar.shown || bar.hasUrgentCue || bar.allowEdgeHover) ? WlrLayer.Overlay : WlrLayer.Top;
    }
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    mask: Region {
        item: inputMaskRect
    }

    property int _refreshTick: 0
    property bool tempRevealed: false
    property bool isFullscreenActive: false

    readonly property bool autoHide: ThemeState.autoHideTaskbar
    readonly property bool fullOverlayActive: ThemeState.snipFreezeOpen
        || ThemeState.scrollCaptureOpen
        || ThemeState.partyModeOpen
        || ThemeState.keybindsOpen
        || ThemeState.powerMenuOpen
    readonly property bool pinnedOpen: !autoHide || ThemeState.overlayOpen || ThemeState.trayOpen
    readonly property bool suppressedByFlyout: autoHide && (ThemeState.rightFlyoutOpen || fullOverlayActive) && !ThemeState.overlayOpen
    readonly property bool shown: !suppressedByFlyout && (pinnedOpen || tempRevealed)
    readonly property bool allowEdgeHover: autoHide && !shown && !fullOverlayActive && !isFullscreenActive && !ThemeState.gameModeActive && !ThemeState.screenLocked && !ThemeState.rightFlyoutOpen
    readonly property bool hasUrgentCue: autoHide && !shown && !fullOverlayActive && !ThemeState.rightFlyoutOpen && !ThemeState.screenLocked && (
        ThemeState.isRecording
        || ThemeState.cameraLiveActive
        || ThemeState.remoteScreenActive
        || SystemState.camInUse
        || SystemState.micInUse
    )
    readonly property color urgentCueColor: (ThemeState.isRecording || ThemeState.cameraLiveActive || ThemeState.remoteScreenActive || SystemState.camInUse || (SystemState.micInUse && !SystemState.micSourceMuted))
        ? ThemeState.dangerColor
        : ThemeState.textMuted

    function revealFromTouch() {
        if (ThemeState.screenLocked || fullOverlayActive) return;
        if (ThemeState.rightFlyoutOpen) ThemeState.closeAllFlyouts("");
        tempRevealed = true;
        autoHideTimer.restart();
    }

    function hideFromTouch() {
        if (autoHide && !pinnedOpen) {
            tempRevealed = false;
            autoHideTimer.stop();
        }
    }

    function syncFullscreenState() {
        const ws = Hyprland.focusedWorkspace;
        isFullscreenActive = !!(ws && ws.lastIpcObject && ws.lastIpcObject.hasfullscreen);
    }

    function syncAutoHideTimer() {
        if (!bar.autoHide) {
            autoHideTimer.stop();
            edgeDwellTimer.stop();
            bar.tempRevealed = false;
            return;
        }
        if (bar.pinnedOpen || barHoverHandler.hovered) {
            autoHideTimer.stop();
        } else if (bar.tempRevealed) {
            autoHideTimer.restart();
        }
    }

    onShownChanged: {
        if (!shown) {
            ThemeState.tooltipVisible = false;
        }
        syncAutoHideTimer();
    }

    onAutoHideChanged: {
        if (!autoHide) {
            autoHideTimer.stop();
            edgeDwellTimer.stop();
            tempRevealed = false;
        } else if (!ThemeState.overlayOpen && !ThemeState.rightFlyoutOpen) {
            tempRevealed = true;
            autoHideTimer.restart();
        }
    }

    Timer {
        id: edgeDwellTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (bar.allowEdgeHover && edgeHoverHandler.hovered) {
                bar.tempRevealed = true;
                bar.syncAutoHideTimer();
            }
        }
    }

    Timer {
        id: autoHideTimer
        interval: 2500
        repeat: false
        onTriggered: {
            if (bar.autoHide && !bar.pinnedOpen && !barHoverHandler.hovered) {
                bar.tempRevealed = false;
            }
        }
    }

    Connections {
        target: ThemeState
        function onOverlayOpenChanged() {
            if (!bar.autoHide) return;
            if (ThemeState.overlayOpen) {
                autoHideTimer.stop();
                edgeDwellTimer.stop();
            } else if (bar.isFullscreenActive || ThemeState.gameModeActive || ThemeState.rightFlyoutOpen || ThemeState.screenLocked) {
                bar.tempRevealed = false;
                autoHideTimer.stop();
            } else {
                bar.tempRevealed = true;
                autoHideTimer.restart();
            }
        }
        function onTrayOpenChanged() {
            bar.syncAutoHideTimer();
        }
        function onRightFlyoutOpenChanged() {
            if (ThemeState.rightFlyoutOpen && bar.autoHide) {
                bar.tempRevealed = false;
                autoHideTimer.stop();
                edgeDwellTimer.stop();
            }
        }
    }

    readonly property var trayItems: (SystemTray.items && SystemTray.items.values) ? SystemTray.items.values : []
    readonly property int trayCount: trayItems.length

    onTrayCountChanged: {
        if (trayCount === 0 && ThemeState.trayOpen) {
            ThemeState.closeTray();
        }
    }

    function resolveTrayIcon(iconName) {
        if (!iconName) return "";
        const s = String(iconName);
        if (s.startsWith("image://") || s.startsWith("file://") || s.startsWith("data:") || s.startsWith("/")) {
            return s;
        }
        return Quickshell.iconPath(s, true);
    }

    readonly property var sortedWorkspaces: {
        const _t = bar._refreshTick;
        const raw = Hyprland.workspaces ? Hyprland.workspaces.values : [];
        const focusedId = Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : 1;
        const arr = [];
        for (let i = 0; i < raw.length; i++) {
            const w = raw[i];
            if (!w || w.id <= 0) continue;
            arr.push({
                id: w.id,
                active: w.focused || w.id === focusedId
            });
        }
        if (arr.length === 0) {
            arr.push({ id: focusedId > 0 ? focusedId : 1, active: true });
        }
        arr.sort(function(a, b) { return a.id - b.id; });
        return arr;
    }


    function tipFor(item, label, hovered) {
        if (hovered) {
            const p = item.mapToItem(null, 0, item.height / 2);
            ThemeState.showTooltip(label, p.y);
        } else {
            ThemeState.hideTooltip(label);
        }
    }

    Timer {
        id: fsSyncTimer
        interval: 90
        repeat: false
        onTriggered: bar.syncFullscreenState()
    }

    Connections {
        target: Hyprland
        function onFocusedWorkspaceChanged() {
            bar.syncFullscreenState();
            fsSyncTimer.restart();
        }
        function onRawEvent(event) {
            const n = event.name;
            if (
                n === "openwindow" ||
                n === "closewindow" ||
                n === "activewindow" ||
                n === "activewindowv2" ||
                n === "movewindow" ||
                n === "movewindowv2" ||
                n === "workspace" ||
                n === "workspacev2" ||
                n === "createworkspace" ||
                n === "createworkspacev2" ||
                n === "destroyworkspace" ||
                n === "destroyworkspacev2" ||
                n === "focusedmon" ||
                n === "windowtitle" ||
                n === "fullscreen"
            ) {
                if (n === "fullscreen") {
                    bar.isFullscreenActive = String(event.data || "").trim() === "1";
                }
                Hyprland.refreshToplevels();
                Hyprland.refreshWorkspaces();
                if (n !== "fullscreen") {
                    bar.syncFullscreenState();
                    fsSyncTimer.restart();
                }
                bar._refreshTick++;
            }
        }
    }

    Component.onCompleted: {
        Hyprland.refreshToplevels();
        Hyprland.refreshWorkspaces();
        bar.syncFullscreenState();
        if (bar.autoHide && !ThemeState.overlayOpen) {
            bar.tempRevealed = true;
            autoHideTimer.restart();
        }
        Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/remote-control.sh", "sync"]);
    }

    // Gabungkan aplikasi yang di-pin + aplikasi yang sedang kebuka di Hyprland
    readonly property var taskbarItems: {
        const _t = bar._refreshTick; // dependency trigger
        const pins = ThemeState.pinnedApps || [];
        const tls = Hyprland.toplevels ? Hyprland.toplevels.values : [];
        const items = [];
        const indexByKey = {};

        function lookupEntry(rawClass) {
            if (!rawClass) return null;
            return DesktopEntries.byId(rawClass)
                || DesktopEntries.heuristicLookup(rawClass)
                || null;
        }

        // 1. Masukkan semua aplikasi yang di-pin user terlebih dahulu
        for (let i = 0; i < pins.length; i++) {
            const p = pins[i];
            const k = ThemeState.normalizeAppKey(p.key);
            if (!k || indexByKey[k] !== undefined) continue;
            const entry = lookupEntry(p.key);
            indexByKey[k] = items.length;
            items.push({
                key: k,
                name: p.name || (entry ? entry.name : p.key),
                icon: p.icon || (entry ? entry.icon : k),
                cmd: p.cmd || (entry && entry.command ? entry.command : [k]),
                entry: entry,
                pinned: true,
                running: false,
                active: false,
                count: 0,
                wsId: 0,
                toplevel: null
            });
        }

        // 2. Masukkan / cocokkan semua jendela yang sedang terbuka
        if (tls) {
            for (let i = 0; i < tls.length; i++) {
                const tl = tls[i];
                if (!tl) continue;
                const rawClass = (tl.wayland && tl.wayland.appId)
                    || (tl.lastIpcObject && (tl.lastIpcObject.class || tl.lastIpcObject.initialClass))
                    || "";
                if (!rawClass) continue;

                const k = ThemeState.normalizeAppKey(rawClass);
                const tlTitle = String(tl.title || (tl.lastIpcObject && tl.lastIpcObject.title) || "");
                // Skip internal Metro shell modals & dropdown scratchpad terminal
                if (k === "metro-scratchpad" || k === "org.quickshell" || k === "quickshell" || tlTitle === "Metro Security") {
                    continue;
                }
                const entry = lookupEntry(rawClass);
                const wsId = (tl.workspace && tl.workspace.id)
                    ? tl.workspace.id
                    : ((tl.lastIpcObject && tl.lastIpcObject.workspace && tl.lastIpcObject.workspace.id) || 0);
                const isAct = tl.activated || (Hyprland.activeToplevel === tl);

                // Cocokkan dengan pin berdasarkan key langsung atau nama entry
                let idx = indexByKey[k];
                if (idx === undefined && entry && entry.id) {
                    idx = indexByKey[ThemeState.normalizeAppKey(entry.id)];
                }

                if (idx !== undefined) {
                    const existing = items[idx];
                    existing.running = true;
                    existing.count += 1;
                    if (isAct || !existing.toplevel) {
                        existing.active = existing.active || isAct;
                        existing.toplevel = tl;
                        existing.wsId = wsId;
                    }
                } else {
                    indexByKey[k] = items.length;
                    items.push({
                        key: k,
                        name: (entry && entry.name) ? entry.name : rawClass,
                        icon: (entry && entry.icon) ? entry.icon : rawClass,
                        cmd: (entry && entry.command && entry.command.length > 0) ? entry.command : [k],
                        entry: entry,
                        pinned: false,
                        running: true,
                        active: isAct,
                        count: 1,
                        wsId: wsId,
                        toplevel: tl
                    });
                }
            }
        }

        return items;
    }

    function activateItem(item) {
        if (item.running && item.toplevel) {
            ThemeState.closeStart();
            ThemeState.closeAllFlyouts("");
            if (item.wsId > 0) {
                Hyprland.dispatch("hl.dsp.focus({ workspace = " + item.wsId + " })");
            }
            if (item.toplevel.wayland) {
                item.toplevel.wayland.activate();
            }
        } else if (item.entry) {
            ThemeState.launchEntry(item.entry);
        } else {
            ThemeState.launchCommand(item.cmd, item.name);
        }
    }

    // Wayland pointer input mask: full 52px when shown, 3px right-edge trigger when hidden, 0px pass-through in fullscreen/flyouts
    Item {
        id: inputMaskRect
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        width: bar.shown ? 52 : (bar.allowEdgeHover ? 3 : 0)
    }

    // 3px right-edge hover hotspot with 150ms dwell to prevent browser scrollbar misfires
    Item {
        id: edgeHotspot
        visible: bar.allowEdgeHover
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        width: 3
        z: 20

        HoverHandler {
            id: edgeHoverHandler
            onHoveredChanged: {
                if (hovered && bar.allowEdgeHover) {
                    edgeDwellTimer.restart();
                } else {
                    edgeDwellTimer.stop();
                }
            }
        }
    }

    // Urgent-only 2px edge cue when hidden (REC / CAM / REM / active Mic-Cam privacy alert)
    Rectangle {
        visible: bar.hasUrgentCue
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 2
        radius: 0
        color: bar.urgentCueColor
        z: 15
    }

    // Main sliding taskbar surface (150ms OutCubic overlay slide, 0px radius)
    Rectangle {
        id: barContent
        anchors.fill: parent
        color: ThemeState.surface
        radius: 0
        transform: Translate {
            x: bar.shown ? 0 : 52
            Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        }

        HoverHandler {
            id: barHoverHandler
            onHoveredChanged: bar.syncAutoHideTimer()
        }

        // Swipe revealed taskbar right with a finger to hide it immediately
        DragHandler {
            target: null
            enabled: bar.autoHide && bar.shown && !bar.pinnedOpen
            yAxis.enabled: false
            onActiveChanged: {
                if (!active && (centroid.position.x - centroid.pressPosition.x) >= 18) {
                    bar.hideFromTouch();
                }
            }
        }

        // Garis pemisah kiri taskbar
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: ThemeState.border
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.bottomMargin: 12
            spacing: 0

        // =========================================
        // BAGIAN ATAS: START BUTTON + APPS (TERBUKA & PIN)
        // =========================================
        Column {
            Layout.alignment: Qt.AlignHCenter
            spacing: 8

            // Tombol Start (52x52 warna aksen, Logo SVG Resmi CachyOS)
            Rectangle {
                id: startBtn
                width: 52
                height: 52
                color: ThemeState.hiAccent
                radius: 0

                Image {
                    anchors.centerIn: parent
                    width: 28
                    height: 28
                    sourceSize: Qt.size(56, 56)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.cachyos(ThemeState.hiAccentText)
                }

                Rectangle {
                    anchors.fill: parent
                    color: ThemeState.hiAccentText
                    opacity: startMouse.containsMouse ? 0.12 : 0
                }

                MouseArea {
                    id: startMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: bar.tipFor(startBtn, "Start", containsMouse)
                    onClicked: ThemeState.toggleStart()
                }
            }

            // Aplikasi Dinamis: Hanya yang terbuka + yang di-pin
            Repeater {
                model: bar.taskbarItems

                Rectangle {
                    id: appSlot
                    required property var modelData
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 38
                    height: 38
                    radius: 0
                    color: appSlot.modelData.active
                        ? ThemeState.surface2
                        : (slotMouse.containsMouse
                            ? ThemeState.surface2
                            : (appSlot.modelData.running
                                ? (ThemeState.darkTheme ? Qt.rgba(1, 1, 1, 0.04) : Qt.rgba(0, 0, 0, 0.05))
                                : "transparent"))
                    border.width: 0

                    // Indikator garis samping kanan untuk aplikasi yang sedang berjalan
                    Rectangle {
                        visible: appSlot.modelData.running
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: appSlot.modelData.active ? 3 : 2
                        height: appSlot.modelData.active ? 22 : 12
                        color: appSlot.modelData.active ? ThemeState.hiAccent : ThemeState.textMuted
                        radius: 0
                    }

                    MetroAppIcon {
                        anchors.centerIn: parent
                        iconName: appSlot.modelData.icon
                        appName: appSlot.modelData.name
                        iconSize: 20
                        iconColor: (appSlot.modelData.active || slotMouse.containsMouse) ? ThemeState.hiAccent : ThemeState.text
                    }

                    // Penanda kecil jumlah jendela jika > 1
                    Text {
                        visible: appSlot.modelData.count > 1
                        anchors.left: parent.left
                        anchors.bottom: parent.bottom
                        anchors.leftMargin: 3
                        anchors.bottomMargin: 1
                        text: appSlot.modelData.count
                        color: ThemeState.hiAccent
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }

                    Timer {
                        id: slotHoldTimer
                        interval: 400
                        repeat: false
                        onTriggered: {
                            if (slotMouse.pressed && !slotMouse.holdFired) {
                                slotMouse.holdFired = true;
                                const d = appSlot.modelData;
                                ThemeState.togglePin(d.key, d.name, d.icon, d.cmd);
                            }
                        }
                    }

                    MouseArea {
                        id: slotMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        cursorShape: Qt.PointingHandCursor
                        property bool holdFired: false
                        onContainsMouseChanged: {
                            bar.tipFor(appSlot, appSlot.modelData.name, containsMouse);
                        }
                        onPressed: function(mouse) {
                            holdFired = false;
                            if (mouse.button === Qt.LeftButton) slotHoldTimer.restart();
                        }
                        onReleased: slotHoldTimer.stop()
                        onCanceled: { slotHoldTimer.stop(); holdFired = false; }
                        onExited: if (pressed) slotHoldTimer.stop()
                        onClicked: function(mouse) {
                            slotHoldTimer.stop();
                            if (holdFired) { holdFired = false; return; }
                            const d = appSlot.modelData;
                            if (mouse.button === Qt.RightButton) {
                                ThemeState.togglePin(d.key, d.name, d.icon, d.cmd);
                            } else if (mouse.button === Qt.MiddleButton) {
                                if (d.running && d.toplevel && d.toplevel.wayland) {
                                    d.toplevel.wayland.close();
                                }
                            } else {
                                bar.activateItem(d);
                            }
                        }
                    }
                }
            }
        }

        // =========================================
        // MIDDLE SECTION: MINIMALIST WORKSPACE PAGE INDICATOR
        // =========================================
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                onWheel: function(wheel) {
                    if (wheel.angleDelta.y > 0) {
                        Hyprland.dispatch("hl.dsp.focus({ workspace = 'r-1' })");
                    } else if (wheel.angleDelta.y < 0) {
                        Hyprland.dispatch("hl.dsp.focus({ workspace = 'r+1' })");
                    }
                }
            }

            Column {
                anchors.centerIn: parent
                spacing: 6

                Repeater {
                    model: bar.sortedWorkspaces

                    Item {
                        id: wsSlot
                        required property var modelData
                        width: 34
                        height: modelData.active ? 22 : 12

                        Behavior on height {
                            NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                        }

                        Rectangle {
                            anchors.centerIn: parent
                            width: wsSlot.modelData.active ? 4 : (wsM.containsMouse ? 4 : 3)
                            height: parent.height
                            radius: 0
                            color: wsSlot.modelData.active
                                ? ThemeState.hiAccent
                                : (wsM.containsMouse ? ThemeState.text : ThemeState.textMuted)
                            opacity: wsSlot.modelData.active ? 1.0 : (wsM.containsMouse ? 0.9 : 0.45)

                            Behavior on color { ColorAnimation { duration: 120 } }
                        }

                        MouseArea {
                            id: wsM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onContainsMouseChanged: bar.tipFor(wsSlot, "Page " + wsSlot.modelData.id, containsMouse)
                            onClicked: {
                                ThemeState.closeStart();
                                ThemeState.closeAllFlyouts("");
                                Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsSlot.modelData.id + " })");
                            }
                            onWheel: function(wheel) {
                                if (wheel.angleDelta.y > 0) {
                                    Hyprland.dispatch("hl.dsp.focus({ workspace = 'r-1' })");
                                } else if (wheel.angleDelta.y < 0) {
                                    Hyprland.dispatch("hl.dsp.focus({ workspace = 'r+1' })");
                                }
                            }
                        }
                    }
                }
            }
        }

        // =========================================
        // INDIKATOR STATUS AKTIF (OUTLINE MERAH STATIC — CAM / REM / REC / MIC)
        // =========================================
        Column {
            id: activeBadgeCol
            visible: ThemeState.cameraLiveActive
                || SystemState.camInUse
                || ThemeState.remoteScreenActive
                || ThemeState.isRecording
                || SystemState.micInUse
            Layout.alignment: Qt.AlignHCenter
            Layout.bottomMargin: 6
            spacing: 2

            // Metro Camera Live Stream (1-klik stop)
            Rectangle {
                id: camTray
                visible: ThemeState.cameraLiveActive
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 30
                radius: 0
                color: camMouse.containsMouse ? ThemeState.surface2 : "transparent"

                Image {
                    anchors.centerIn: parent
                    width: 16
                    height: 16
                    sourceSize: Qt.size(32, 32)
                    source: MetroIcons.uri(
                        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                        ThemeState.dangerColor.toString() +
                        '" stroke-width="2" stroke-linecap="square" stroke-linejoin="miter"><rect x="2" y="6" width="14" height="12"/><polygon points="16 10 22 7 22 17 16 14"/></svg>'
                    )
                }

                MouseArea {
                    id: camMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: bar.tipFor(camTray, "Stop Camera Live Stream", containsMouse)
                    onClicked: Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/remote-control.sh", "cam", "stop"])
                }
            }

            // External App Webcam Active (sembunyi jika Metro Camera Live sudah aktif agar tidak dobel)
            Rectangle {
                id: hwCamTray
                visible: SystemState.camInUse && !ThemeState.cameraLiveActive
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 30
                radius: 0
                color: hwCamMouse.containsMouse ? ThemeState.surface2 : "transparent"

                Image {
                    anchors.centerIn: parent
                    width: 16
                    height: 16
                    sourceSize: Qt.size(32, 32)
                    source: MetroIcons.uri(
                        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                        ThemeState.dangerColor.toString() +
                        '" stroke-width="2" stroke-linecap="square" stroke-linejoin="miter"><rect x="2" y="6" width="14" height="12"/><polygon points="16 10 22 7 22 17 16 14"/></svg>'
                    )
                }

                MouseArea {
                    id: hwCamMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    onContainsMouseChanged: {
                        const cApps = SystemState.camApps.length > 0 ? SystemState.camApps.join(", ") : "App";
                        bar.tipFor(hwCamTray, "Camera: " + cApps, containsMouse);
                    }
                }
            }

            // Remote Screen View (1-klik stop)
            Rectangle {
                id: remTray
                visible: ThemeState.remoteScreenActive
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 30
                radius: 0
                color: remMouse.containsMouse ? ThemeState.surface2 : "transparent"

                Image {
                    anchors.centerIn: parent
                    width: 16
                    height: 16
                    sourceSize: Qt.size(32, 32)
                    source: MetroIcons.uri(
                        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                        ThemeState.dangerColor.toString() +
                        '" stroke-width="2" stroke-linecap="square"><rect x="2" y="3" width="20" height="14"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/><path d="M6.5 13.5a5 5 0 0 1 5-5"/><circle cx="6.5" cy="13.5" r="1.3" fill="' +
                        ThemeState.dangerColor.toString() +
                        '" stroke="none"/></svg>'
                    )
                }

                MouseArea {
                    id: remMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: bar.tipFor(remTray, "Stop Remote Screen View", containsMouse)
                    onClicked: Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/remote-control.sh", "screen", "stop"])
                }
            }

            // Screen Recording (1-klik stop)
            Rectangle {
                id: recTray
                visible: ThemeState.isRecording
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 30
                radius: 0
                color: recMouse.containsMouse ? ThemeState.surface2 : "transparent"

                Image {
                    anchors.centerIn: parent
                    width: 16
                    height: 16
                    sourceSize: Qt.size(32, 32)
                    source: MetroIcons.uri(
                        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"><circle cx="12" cy="12" r="8.5" fill="none" stroke="' +
                        ThemeState.dangerColor.toString() +
                        '" stroke-width="2"/><circle cx="12" cy="12" r="4" fill="' +
                        ThemeState.dangerColor.toString() +
                        '"/></svg>'
                    )
                }

                MouseArea {
                    id: recMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: bar.tipFor(recTray, "Stop Screen Recording", containsMouse)
                    onClicked: Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/screenrecord.sh", "stop"])
                }
            }

            // Microphone Active (Klik kiri: Mute/Unmute | Klik kanan: Audio)
            Rectangle {
                id: micTray
                visible: SystemState.micInUse
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 30
                radius: 0
                color: micMouse.containsMouse ? ThemeState.surface2 : "transparent"

                Image {
                    anchors.centerIn: parent
                    width: 16
                    height: 16
                    sourceSize: Qt.size(32, 32)
                    source: MetroIcons.uri(
                        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                        (SystemState.micSourceMuted ? ThemeState.textMuted.toString() : ThemeState.dangerColor.toString()) +
                        '" stroke-width="2" stroke-linecap="square"><path d="M12 2a3 3 0 0 0-3 3v7a3 3 0 0 0 6 0V5a3 3 0 0 0-3-3z"/><path d="M19 10v2a7 7 0 0 1-14 0v-2"/><line x1="12" y1="19" x2="12" y2="22"/>' +
                        (SystemState.micSourceMuted ? ('<line x1="3" y1="3" x2="21" y2="21" stroke="' + ThemeState.dangerColor.toString() + '" stroke-width="2.2"/>') : '') +
                        '</svg>'
                    )
                }

                Timer {
                    id: micHoldTimer
                    interval: 400
                    repeat: false
                    onTriggered: {
                        if (micMouse.pressed && !micMouse.holdFired) {
                            micMouse.holdFired = true;
                            ThemeState.toggleAudio();
                        }
                    }
                }

                MouseArea {
                    id: micMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    property bool holdFired: false
                    onContainsMouseChanged: {
                        const mApps = SystemState.micApps.length > 0 ? SystemState.micApps.join(", ") : "App";
                        const label = (SystemState.micSourceMuted ? "Mic (Muted): " : "Mic: ") + mApps + "\nClick: Mute/Unmute   Hold: Audio";
                        bar.tipFor(micTray, label, containsMouse);
                    }
                    onPressed: function(mouse) {
                        holdFired = false;
                        if (mouse.button === Qt.LeftButton) micHoldTimer.restart();
                    }
                    onReleased: micHoldTimer.stop()
                    onCanceled: { micHoldTimer.stop(); holdFired = false; }
                    onExited: if (pressed) micHoldTimer.stop()
                    onClicked: function(mouse) {
                        micHoldTimer.stop();
                        if (holdFired) { holdFired = false; return; }
                        if (mouse.button === Qt.RightButton) {
                            ThemeState.toggleAudio();
                        } else {
                            SystemState.toggleMicPrivacyMute();
                        }
                    }
                }
            }
        }

        // =========================================
        // BOTTOM SECTION: SYSTEM TRAY, NOTIFICATIONS, UNIFIED TRAY & CLOCK
        // =========================================
        Column {
            Layout.alignment: Qt.AlignHCenter
            spacing: 8

            // Sideways System Tray Chevron (ONLY visible when >= 1 tray app is running; pops out left like Windows)
            Rectangle {
                id: sysTrayBtn
                visible: bar.trayCount > 0
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 28
                radius: 0
                color: ThemeState.trayOpen
                    ? ThemeState.hiAccent
                    : (sysTrayMouse.containsMouse ? ThemeState.surface2 : "transparent")

                Image {
                    anchors.centerIn: parent
                    width: 14
                    height: 14
                    sourceSize: Qt.size(14, 14)
                    source: MetroIcons.uri(
                        ThemeState.trayOpen
                            ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + ThemeState.hiAccentText + '" stroke-width="2.2"><polyline points="9 18 15 12 9 6"/></svg>'
                            : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                              ThemeState.textMuted.toString() +
                              '" stroke-width="2.2"><polyline points="15 18 9 12 15 6"/></svg>'
                    )
                }

                MouseArea {
                    id: sysTrayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        const pt = sysTrayBtn.mapToItem(null, 0, sysTrayBtn.height / 2);
                        ThemeState.toggleTray(Math.round(pt.y));
                    }
                }
            }

            // Removable USB / Flashdisk Quick Open & Safe Eject (ONLY visible when USB drive is plugged in)
            Rectangle {
                id: usbTray
                visible: SystemState.usbDrives.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 32
                radius: 0
                color: usbMouse.containsMouse ? ThemeState.hiAccent : ThemeState.surface2

                Image {
                    anchors.centerIn: parent
                    width: 15
                    height: 15
                    sourceSize: Qt.size(15, 15)
                    source: MetroIcons.uri(
                        '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                        (usbMouse.containsMouse ? ThemeState.hiAccentText : ThemeState.text.toString()) +
                        '" stroke-width="2"><line x1="12" y1="2" x2="12" y2="19"/><polyline points="9 5 12 2 15 5"/><circle cx="12" cy="20" r="2"/><path d="M12 14l5-3V8"/><rect x="15.5" y="5.5" width="3" height="3"/><path d="M12 16l-5-3v-2"/><circle cx="7" cy="9.5" r="1.5"/></svg>'
                    )
                }

                Rectangle {
                    visible: SystemState.usbDrives.length > 1
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.topMargin: 2
                    anchors.rightMargin: 2
                    width: 13
                    height: 13
                    radius: 0
                    color: ThemeState.accentColor

                    Text {
                        anchors.centerIn: parent
                        text: String(SystemState.usbDrives.length)
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 9
                        font.weight: Font.Bold
                    }
                }

                Timer {
                    id: usbHoldTimer
                    interval: 400
                    repeat: false
                    onTriggered: {
                        if (usbMouse.pressed && !usbMouse.holdFired) {
                            usbMouse.holdFired = true;
                            const list = SystemState.usbDrives || [];
                            if (list.length === 1) {
                                SystemState.ejectUsbDrive(list[0].dev, list[0].label);
                            } else if (list.length > 1) {
                                ThemeState.toggleActionCenter();
                            }
                        }
                    }
                }

                MouseArea {
                    id: usbMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                    cursorShape: Qt.PointingHandCursor
                    property bool holdFired: false
                    onContainsMouseChanged: {
                        const list = SystemState.usbDrives || [];
                        const names = [];
                        for (let i = 0; i < list.length; i++) {
                            names.push(list[i].label + (list[i].size ? (" (" + list[i].size + ")") : ""));
                        }
                        const tip = names.length > 0
                            ? ("USB: " + names.join(", ") + "\nClick: Open   Hold: Safe Eject")
                            : "USB Drive";
                        bar.tipFor(usbTray, tip, containsMouse);
                    }
                    onPressed: function(mouse) {
                        holdFired = false;
                        if (mouse.button === Qt.LeftButton) usbHoldTimer.restart();
                    }
                    onReleased: usbHoldTimer.stop()
                    onCanceled: { usbHoldTimer.stop(); holdFired = false; }
                    onExited: if (pressed) usbHoldTimer.stop()
                    onClicked: function(mouse) {
                        usbHoldTimer.stop();
                        if (holdFired) { holdFired = false; return; }
                        const list = SystemState.usbDrives || [];
                        if (list.length === 0) return;
                        if (list.length > 1) {
                            ThemeState.toggleActionCenter();
                            return;
                        }
                        const d = list[0];
                        if (mouse.button === Qt.RightButton || mouse.button === Qt.MiddleButton) {
                            SystemState.ejectUsbDrive(d.dev, d.label);
                        } else {
                            SystemState.openUsbDrive(d.dev);
                        }
                    }
                }
            }

            // Unified Status Group: Wi-Fi + Volume + Battery (klik di mana aja buka Action Center)
            Rectangle {
                id: actionGroup
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: actionGroupCol.implicitHeight + 10
                radius: 0
                border.width: 0
                color: ThemeState.actionCenterOpen
                    ? ThemeState.hiAccent
                    : (actionGroupMouse.containsMouse ? ThemeState.surface2 : "transparent")

                MouseArea {
                    id: actionGroupMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: {
                        const wifiTxt = SystemState.wifiConnected ? SystemState.wifiSsid : "Wi-Fi Off";
                        const volTxt = SystemState.audioMuted ? "Muted" : ("Volume " + SystemState.volumePercent + "%");
                        const lines = [wifiTxt, volTxt];
                        if (SystemState.batteryPresent) {
                            lines.push("Battery " + SystemState.batteryPercent + "%" + (SystemState.isCharging ? " (Charging)" : ""));
                        }
                        bar.tipFor(actionGroup, lines.join("\n"), containsMouse);
                    }
                    onClicked: ThemeState.toggleActionCenter()
                    onWheel: function(wheel) {
                        SystemState.stepVolumeBy2(wheel.angleDelta.y);
                    }
                }

                Column {
                    id: actionGroupCol
                    anchors.centerIn: parent
                    width: parent.width
                    spacing: 8

                    // Wi-Fi Icon (real-time hardware status)
                    Item {
                        width: parent.width
                        height: 22

                        Image {
                            anchors.centerIn: parent
                            width: 15
                            height: 15
                            sourceSize: Qt.size(15, 15)
                            source: MetroIcons.uri(
                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                (ThemeState.actionCenterOpen ? ThemeState.hiAccentText : (SystemState.wifiConnected ? ThemeState.text.toString() : ThemeState.textMuted.toString())) +
                                '" stroke-width="2"><path d="M5 12.55a11 11 0 0 1 14.08 0"/>' +
                                '<path d="M8.53 16.11a6 6 0 0 1 6.95 0"/>' +
                                '<circle cx="12" cy="19.5" r="1" fill="' +
                                (ThemeState.actionCenterOpen ? ThemeState.hiAccentText : (SystemState.wifiConnected ? ThemeState.text.toString() : ThemeState.textMuted.toString())) +
                                '"/></svg>'
                            )
                        }
                    }

                    // Volume Icon (real-time hardware status)
                    Item {
                        width: parent.width
                        height: 20

                        Image {
                            anchors.centerIn: parent
                            width: 15
                            height: 15
                            sourceSize: Qt.size(30, 30)
                            source: {
                                const muted = SystemState.audioMuted;
                                const vol = SystemState.volumePercent;
                                const boosted = SystemState.volumeBoosted;
                                const col = muted
                                    ? ThemeState.dangerColor
                                    : (ThemeState.actionCenterOpen
                                        ? ThemeState.hiAccentText
                                        : (boosted
                                            ? ThemeState.warningColor
                                            : (vol <= 0 ? ThemeState.textMuted.toString() : ThemeState.text.toString())));
                                let waves = "";
                                if (muted) {
                                    waves = '<line x1="16" y1="9" x2="22" y2="15"/><line x1="22" y1="9" x2="16" y2="15"/>';
                                } else if (vol >= 50) {
                                    waves = '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/><path d="M19.07 4.93a10 10 0 0 1 0 14.14"/>';
                                } else if (vol > 0) {
                                    waves = '<path d="M15.54 8.46a5 5 0 0 1 0 7.07"/>';
                                }
                                return MetroIcons.uri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    col + '" stroke-width="2"><polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/>' + waves + '</svg>'
                                );
                            }
                        }
                    }

                    // Dynamic Battery Icon (persentase muncul saat hover & di Action Center)
                    Item {
                        visible: SystemState.batteryPresent
                        width: parent.width
                        height: 18

                        Image {
                            anchors.centerIn: parent
                            width: 18
                            height: 12
                            sourceSize: Qt.size(18, 12)
                            source: {
                                const pct = Math.max(0, Math.min(100, SystemState.batteryPercent));
                                const fillW = Math.max(1, Math.round((pct / 100.0) * 14));
                                const strokeCol = ThemeState.actionCenterOpen
                                    ? ThemeState.hiAccentText
                                    : (SystemState.isCharging
                                        ? ThemeState.infoColor
                                        : (pct <= 25 ? ThemeState.dangerColor : ThemeState.text.toString()));
                                const bolt = SystemState.isCharging
                                    ? '<path d="M10.5 3.5L7.5 8h3l-1 4.5 3-4.5h-3l1-4.5z" fill="' + (ThemeState.actionCenterOpen ? ThemeState.hiAccent : (ThemeState.monochromeMode ? '#000000' : '#ffffff')) + '"/>'
                                    : '';
                                return MetroIcons.uri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="22" height="14" viewBox="0 0 22 14">' +
                                    '<rect x="1" y="2" width="17" height="10" fill="none" stroke="' + strokeCol + '" stroke-width="1.6"/>' +
                                    '<rect x="18.5" y="4.5" width="2.2" height="5" fill="' + strokeCol + '"/>' +
                                    '<rect x="2.5" y="3.5" width="' + fillW + '" height="7" fill="' + strokeCol + '"/>' +
                                    bolt + '</svg>'
                                );
                            }
                        }
                    }
                }
            }

            // Jam & Tanggal Vertikal (Klik Kiri: Notifications + Calendar + Timer | Klik Kanan: Quiet Hours)
            Rectangle {
                id: clockTray
                anchors.horizontalCenter: parent.horizontalCenter
                width: 46
                height: 34
                radius: 0
                color: ThemeState.notificationsOpen
                    ? ThemeState.hiAccent
                    : (clockMouse.containsMouse ? ThemeState.surface2 : "transparent")

                Column {
                    anchors.centerIn: parent
                    spacing: 1

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: SystemState.timeStr
                        color: ThemeState.notificationsOpen
                            ? ThemeState.hiAccentText
                            : (ThemeState.unreadNotifCount > 0
                                ? ThemeState.dangerColor
                                : (ThemeState.dndEnabled ? ThemeState.textMuted : ThemeState.text))
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: ThemeState.timerTotalSec > 0 ? ThemeState.timerFormatted : SystemState.dayMonthStr
                        color: ThemeState.notificationsOpen
                            ? ThemeState.hiAccentSubText
                            : (ThemeState.timerTotalSec > 0 ? ThemeState.hiAccent : ThemeState.textMuted)
                        font.family: ThemeState.timerTotalSec > 0 ? ThemeState.fontMono : ThemeState.fontFamily
                        font.pixelSize: 10
                        font.weight: ThemeState.timerTotalSec > 0 ? Font.DemiBold : Font.Normal
                    }
                }

                Timer {
                    id: clockHoldTimer
                    interval: 400
                    repeat: false
                    onTriggered: {
                        if (clockMouse.pressed && !clockMouse.holdFired) {
                            clockMouse.holdFired = true;
                            ThemeState.toggleDnd();
                        }
                    }
                }

                MouseArea {
                    id: clockMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    property bool holdFired: false
                    onContainsMouseChanged: {
                        const lines = [SystemState.dateStr];
                        const cnt = ThemeState.notificationHistory.length;
                        if (ThemeState.dndEnabled) lines.push("Quiet hours ON");
                        else if (cnt > 0) lines.push(cnt + (cnt === 1 ? " notification" : " notifications"));
                        if (ThemeState.timerTotalSec > 0) {
                            lines.push("Timer: " + ThemeState.timerFormatted);
                        }
                        bar.tipFor(clockTray, lines.join("\n"), containsMouse);
                    }
                    onPressed: function(mouse) {
                        holdFired = false;
                        if (mouse.button === Qt.LeftButton) clockHoldTimer.restart();
                    }
                    onReleased: clockHoldTimer.stop()
                    onCanceled: { clockHoldTimer.stop(); holdFired = false; }
                    onExited: if (pressed) clockHoldTimer.stop()
                    onClicked: function(mouse) {
                        clockHoldTimer.stop();
                        if (holdFired) { holdFired = false; return; }
                        if (mouse.button === Qt.RightButton) {
                            ThemeState.toggleDnd();
                        } else {
                            ThemeState.toggleNotifications();
                        }
                    }
                }
            }
        }
        }
    }
}
