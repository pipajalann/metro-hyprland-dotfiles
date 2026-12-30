import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Bluetooth
import Quickshell.Services.SystemTray
import "../../services"
import "../common"

PanelWindow {
    id: bar

    anchors {
        top: true
        bottom: true
        left: ThemeState.taskbarOnLeft
        right: !ThemeState.taskbarOnLeft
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
    property bool revealClickGuard: false

    Timer {
        id: revealGuardTimer
        interval: 90
        repeat: false
        onTriggered: bar.revealClickGuard = false
    }

    readonly property bool onLeft: ThemeState.taskbarOnLeft
    readonly property bool autoHide: ThemeState.autoHideTaskbar
    readonly property bool fullOverlayActive: ThemeState.snipFreezeOpen
        || ThemeState.scrollCaptureOpen
        || ThemeState.lyricsOpen
        || ThemeState.keybindsOpen
        || ThemeState.powerMenuOpen
        || ThemeState.avatarCropOpen
    readonly property bool pinnedOpen: !autoHide || ThemeState.overlayOpen || ThemeState.trayOpen || ThemeState.windowPopupVisible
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
        if (shown && autoHide) {
            revealClickGuard = true;
            revealGuardTimer.restart();
        } else if (!shown) {
            revealClickGuard = false;
            revealGuardTimer.stop();
            ThemeState.tooltipVisible = false;
            ThemeState.hideWindowPopup();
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
        interval: 45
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
        function onWindowPopupVisibleChanged() {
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


    readonly property int activeWorkspaceId: {
        const _t = bar._refreshTick;
        const fw = Hyprland.focusedWorkspace;
        return (fw && fw.id > 0) ? fw.id : 1;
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
                toplevel: null,
                windows: []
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
                const appLabel = (entry && entry.name) ? entry.name : rawClass;
                const wsId = (tl.workspace && tl.workspace.id)
                    ? tl.workspace.id
                    : ((tl.lastIpcObject && tl.lastIpcObject.workspace && tl.lastIpcObject.workspace.id) || 0);
                const isAct = tl.activated || (Hyprland.activeToplevel === tl);
                const winObj = {
                    title: tlTitle.length > 0 ? tlTitle : appLabel,
                    wsId: wsId,
                    active: isAct,
                    toplevel: tl
                };

                // Cocokkan dengan pin berdasarkan key langsung atau nama entry
                let idx = indexByKey[k];
                if (idx === undefined && entry && entry.id) {
                    idx = indexByKey[ThemeState.normalizeAppKey(entry.id)];
                }

                if (idx !== undefined) {
                    const existing = items[idx];
                    existing.running = true;
                    existing.count += 1;
                    existing.windows.push(winObj);
                    if (isAct || !existing.toplevel) {
                        existing.active = existing.active || isAct;
                        existing.toplevel = tl;
                        existing.wsId = wsId;
                    }
                } else {
                    indexByKey[k] = items.length;
                    items.push({
                        key: k,
                        name: appLabel,
                        icon: (entry && entry.icon) ? entry.icon : rawClass,
                        cmd: (entry && entry.command && entry.command.length > 0) ? entry.command : [k],
                        entry: entry,
                        pinned: false,
                        running: true,
                        active: isAct,
                        count: 1,
                        wsId: wsId,
                        toplevel: tl,
                        windows: [winObj]
                    });
                }
            }
        }

        return items;
    }

    onTaskbarItemsChanged: {
        if (ThemeState.windowPopupVisible) {
            ThemeState.syncWindowPopup(taskbarItems);
        }
    }

    function focusWindowObj(winObj) {
        if (!winObj) return;
        ThemeState.closeStart();
        ThemeState.closeAllFlyouts("");
        if (winObj.wsId > 0) {
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + winObj.wsId + " })");
        }
        if (winObj.toplevel && winObj.toplevel.wayland) {
            winObj.toplevel.wayland.activate();
        }
    }

    function cycleItemWindow(item) {
        const wins = item.windows || [];
        if (wins.length === 0) return;
        let curIdx = -1;
        for (let i = 0; i < wins.length; i++) {
            if (wins[i].active) { curIdx = i; break; }
        }
        const nextWin = wins[(curIdx + 1) % wins.length];
        focusWindowObj(nextWin);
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

    // Wayland pointer input mask: full 52px when shown, 4px edge trigger when hidden, 0px pass-through in fullscreen/flyouts
    Item {
        id: inputMaskRect
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        x: bar.onLeft ? 0 : (parent.width - width)
        width: bar.shown ? 52 : (bar.allowEdgeHover ? 4 : 0)
    }

    // 4px edge hover hotspot with 45ms dwell for snappy reveal without scrollbar misfires
    Item {
        id: edgeHotspot
        visible: bar.allowEdgeHover
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        x: bar.onLeft ? 0 : (parent.width - width)
        width: 4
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
        x: bar.onLeft ? 0 : (parent.width - width)
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 2
        radius: 0
        color: bar.urgentCueColor
        z: 15
    }

    // Main sliding taskbar surface (110ms OutCubic overlay slide, 0px radius)
    Rectangle {
        id: barContent
        anchors.fill: parent
        enabled: bar.shown
        color: ThemeState.surface
        radius: 0
        transform: Translate {
            x: bar.shown ? 0 : (bar.onLeft ? -52 : 52)
            Behavior on x { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        }

        HoverHandler {
            id: barHoverHandler
            onHoveredChanged: bar.syncAutoHideTimer()
        }

        // Swipe revealed taskbar outward with a finger to hide it immediately
        DragHandler {
            target: null
            enabled: bar.autoHide && bar.shown && !bar.pinnedOpen
            yAxis.enabled: false
            onActiveChanged: {
                if (!active) {
                    const dx = centroid.position.x - centroid.pressPosition.x;
                    if ((!bar.onLeft && dx >= 18) || (bar.onLeft && dx <= -18)) {
                        bar.hideFromTouch();
                    }
                }
            }
        }

        // Inner edge separator line
        Rectangle {
            x: bar.onLeft ? (parent.width - 1) : 0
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

                    // Indikator garis samping luar untuk aplikasi yang sedang berjalan
                    Rectangle {
                        visible: appSlot.modelData.running
                        x: bar.onLeft ? 0 : (parent.width - width)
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
                            const d = appSlot.modelData;
                            if (d.count > 1) {
                                if (containsMouse) {
                                    const pt = appSlot.mapToItem(null, 0, appSlot.height / 2);
                                    ThemeState.showWindowPopup(d.key, d.name, d.windows, pt.y);
                                } else {
                                    ThemeState.scheduleHideWindowPopup();
                                }
                            } else {
                                if (containsMouse) ThemeState.scheduleHideWindowPopup();
                                bar.tipFor(appSlot, d.name, containsMouse);
                            }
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
                                ThemeState.hideWindowPopup();
                                ThemeState.togglePin(d.key, d.name, d.icon, d.cmd);
                            } else if (mouse.button === Qt.MiddleButton) {
                                if (d.running && d.toplevel && d.toplevel.wayland) {
                                    d.toplevel.wayland.close();
                                }
                            } else if (d.count > 1) {
                                if (ThemeState.windowPopupVisible && ThemeState.windowPopupKey === d.key) {
                                    bar.cycleItemWindow(d);
                                } else {
                                    const pt = appSlot.mapToItem(null, 0, appSlot.height / 2);
                                    ThemeState.showWindowPopup(d.key, d.name, d.windows, pt.y);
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
        // MIDDLE SECTION: CLEAN FLEX SPACER (scroll switches workspace)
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
                    width: 17
                    height: 17
                    sourceSize: Qt.size(34, 34)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.glyph("camera", ThemeState.dangerColor)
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
                    width: 17
                    height: 17
                    sourceSize: Qt.size(34, 34)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.glyph("camera", ThemeState.dangerColor)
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
                    width: 17
                    height: 17
                    sourceSize: Qt.size(34, 34)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.glyph("remote", ThemeState.dangerColor)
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
                    width: 17
                    height: 17
                    sourceSize: Qt.size(34, 34)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.glyph("record", ThemeState.dangerColor)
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
                    width: 17
                    height: 17
                    sourceSize: Qt.size(34, 34)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: SystemState.micSourceMuted
                        ? MetroIcons.glyph("mic-off", ThemeState.textMuted, '<path d="M30,3.41,28.59,2,2,28.59,3.41,30Z" fill="' + ThemeState.dangerColor.toString() + '"/>')
                        : MetroIcons.glyph("mic", ThemeState.dangerColor)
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
            spacing: 5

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
                    width: 15
                    height: 15
                    sourceSize: Qt.size(30, 30)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.glyph(
                        (ThemeState.trayOpen !== bar.onLeft) ? "chevron-right" : "chevron-left",
                        ThemeState.trayOpen ? ThemeState.hiAccentText : ThemeState.textMuted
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
                    width: 16
                    height: 16
                    sourceSize: Qt.size(32, 32)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.glyph("usb", usbMouse.containsMouse ? ThemeState.hiAccentText : ThemeState.text)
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

            // Touch Virtual Keyboard Icon (visible only when Touchscreen & Touch Keyboard are ON)
            Rectangle {
                id: oskTray
                visible: ThemeState.showTouchKeyboard
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 30
                radius: 0
                color: ThemeState.oskOpen
                    ? ThemeState.hiAccent
                    : (oskTrayMouse.containsMouse ? ThemeState.surface2 : "transparent")

                Image {
                    anchors.centerIn: parent
                    width: 19
                    height: 19
                    sourceSize: Qt.size(38, 38)
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    source: MetroIcons.glyph(
                        "keyboard",
                        ThemeState.oskOpen ? ThemeState.hiAccentText : ThemeState.text
                    )
                }

                MouseArea {
                    id: oskTrayMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onContainsMouseChanged: bar.tipFor(oskTray, ThemeState.oskOpen ? "Hide Touch Keyboard" : "Touch Keyboard", containsMouse)
                    onClicked: ThemeState.toggleOsk()
                }
            }

            // Workspace Page Switcher Icon (IBM Carbon WatsonHealthStackedScrolling_1 — 3 animated sheets)
            Rectangle {
                id: wsBadge
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: 26
                radius: 0
                color: wsBadgeMouse.containsMouse ? ThemeState.surface2 : "transparent"

                readonly property int sheetCount: Math.max(1, Math.min(3, bar.activeWorkspaceId))
                readonly property color iconCol: wsBadgeMouse.containsMouse ? ThemeState.hiAccent : ThemeState.text

                // Subtle deck-shuffle pulse when switching among pages >= 3
                SequentialAnimation {
                    id: wsDeckPulse
                    NumberAnimation { target: wsIconBox; property: "scale"; to: 0.88; duration: 70; easing.type: Easing.OutQuad }
                    NumberAnimation { target: wsIconBox; property: "scale"; to: 1.0; duration: 140; easing.type: Easing.OutCubic }
                }

                Connections {
                    target: bar
                    function onActiveWorkspaceIdChanged() {
                        if (bar.activeWorkspaceId >= 3) {
                            wsDeckPulse.restart();
                        }
                    }
                }

                Item {
                    id: wsIconBox
                    anchors.centerIn: parent
                    anchors.horizontalCenterOffset: wsBadge.sheetCount === 1 ? 2.5 : (wsBadge.sheetCount === 2 ? 1.25 : 0)
                    anchors.verticalCenterOffset: wsBadge.sheetCount === 1 ? -2.5 : (wsBadge.sheetCount === 2 ? -1.25 : 0)
                    width: 16
                    height: 16

                    Behavior on anchors.horizontalCenterOffset { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                    Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                    // Sheet 3 (back — slides out diagonally on Page 3+)
                    Image {
                        width: 16
                        height: 16
                        x: wsBadge.sheetCount >= 3 ? 0 : -3.5
                        y: wsBadge.sheetCount >= 3 ? 0 : 3.5
                        opacity: wsBadge.sheetCount >= 3 ? 1.0 : 0.0
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("workspaces-3", wsBadge.iconCol)

                        Behavior on x { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
                    }

                    // Sheet 2 (middle — slides out diagonally on Page 2+)
                    Image {
                        width: 16
                        height: 16
                        x: wsBadge.sheetCount >= 2 ? 0 : -3.5
                        y: wsBadge.sheetCount >= 2 ? 0 : 3.5
                        opacity: wsBadge.sheetCount >= 2 ? 1.0 : 0.0
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("workspaces-2", wsBadge.iconCol)

                        Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        Behavior on y { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                    }

                    // Sheet 1 (front — always visible)
                    Image {
                        width: 16
                        height: 16
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("workspaces-1", wsBadge.iconCol)
                    }
                }

                Timer {
                    id: wsHoldTimer
                    interval: 400
                    repeat: false
                    onTriggered: {
                        if (wsBadgeMouse.pressed && !wsBadgeMouse.holdFired) {
                            wsBadgeMouse.holdFired = true;
                            ThemeState.closeStart();
                            ThemeState.closeAllFlyouts("");
                            Hyprland.dispatch("hl.dsp.focus({ workspace = 'r-1' })");
                        }
                    }
                }

                MouseArea {
                    id: wsBadgeMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    property bool holdFired: false
                    onContainsMouseChanged: {
                        const total = bar.sortedWorkspaces.length;
                        const label = "Page " + bar.activeWorkspaceId + (total > 1 ? (" / " + total) : "")
                            + "\nClick: Next   Hold: Back";
                        bar.tipFor(wsBadge, label, containsMouse);
                    }
                    onPressed: function(mouse) {
                        holdFired = false;
                        if (mouse.button === Qt.LeftButton) wsHoldTimer.restart();
                    }
                    onReleased: wsHoldTimer.stop()
                    onCanceled: { wsHoldTimer.stop(); holdFired = false; }
                    onExited: if (pressed) wsHoldTimer.stop()
                    onClicked: function(mouse) {
                        wsHoldTimer.stop();
                        if (bar.revealClickGuard) return;
                        if (holdFired) { holdFired = false; return; }
                        ThemeState.closeStart();
                        ThemeState.closeAllFlyouts("");
                        if (mouse.button === Qt.RightButton) {
                            Hyprland.dispatch("hl.dsp.focus({ workspace = 'r-1' })");
                        } else {
                            Hyprland.dispatch("hl.dsp.focus({ workspace = 'r+1' })");
                        }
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

            // Unified Status Group: Wi-Fi + Volume + Battery (klik di mana aja buka Action Center)
            Rectangle {
                id: actionGroup
                anchors.horizontalCenter: parent.horizontalCenter
                width: 44
                height: actionGroupCol.implicitHeight + 8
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
                        height: 20

                        Image {
                            anchors.centerIn: parent
                            width: 17
                            height: 17
                            sourceSize: Qt.size(34, 34)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            source: MetroIcons.glyph(
                                SystemState.wifiConnected ? "wifi" : "wifi-off",
                                ThemeState.actionCenterOpen ? ThemeState.hiAccentText : (SystemState.wifiConnected ? ThemeState.text : ThemeState.textMuted)
                            )
                        }
                    }

                    // Volume Icon (real-time hardware status)
                    Item {
                        width: parent.width
                        height: 20

                        Image {
                            anchors.centerIn: parent
                            width: 16
                            height: 16
                            sourceSize: Qt.size(32, 32)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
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
                                const g = muted ? "volume-mute" : (vol >= 50 ? "volume-up" : "volume-down");
                                return MetroIcons.glyph(g, col);
                            }
                        }
                    }

                    // IBM Carbon Battery Icon (persentase muncul saat hover & di Action Center)
                    Item {
                        visible: SystemState.batteryPresent
                        width: parent.width
                        height: 20

                        Image {
                            anchors.centerIn: parent
                            width: 21
                            height: 21
                            sourceSize: Qt.size(42, 42)
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            source: {
                                const pct = Math.max(0, Math.min(100, SystemState.batteryPercent));
                                const col = ThemeState.actionCenterOpen
                                    ? ThemeState.hiAccentText
                                    : (SystemState.isCharging
                                        ? ThemeState.infoColor
                                        : (pct <= 25 ? ThemeState.dangerColor : ThemeState.text.toString()));
                                const g = SystemState.isCharging
                                    ? "battery-charging"
                                    : (pct <= 5
                                        ? "battery-empty"
                                        : (pct <= 20
                                            ? "battery-low"
                                            : (pct <= 45
                                                ? "battery-quarter"
                                                : (pct <= 75 ? "battery-half" : "battery-full"))));
                                return MetroIcons.glyph(g, col);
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
