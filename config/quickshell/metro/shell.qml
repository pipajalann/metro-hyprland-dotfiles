import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import "services"
import "components"

ShellRoot {
    id: shellRoot

    // =====================================================
    // IPC HANDLER (Called from Hyprland keybindings)
    // qs -c metro ipc call metro toggleStart
    // qs -c metro ipc call metro openSearch
    // =====================================================
    IpcHandler {
        target: "metro"

        function toggleStart(): void {
            ThemeState.toggleStart();
        }

        function openStart(): void {
            ThemeState.openStart();
        }

        function closeStart(): void {
            ThemeState.closeStart();
        }

        function openSearch(): void {
            ThemeState.openSearch("");
        }

        function openTheme(): void {
            ThemeState.openTheme();
        }

        function showBrightness(pct: int): void {
            const snapped = SystemState.snapEven(pct, 2, 100);
            SystemState.brightnessPercent = snapped;
            ThemeState.showOsd("BRIGHTNESS", snapped, snapped + "%", false);
        }

        function showMicMute(muted: bool, pct: int): void {
            ThemeState.showOsdIcon(muted ? "mic-mute" : "mic-on", muted);
        }

        function showCapsLock(on: bool): void {
            ThemeState.showOsdIcon(on ? "caps-on" : "caps-off", false);
        }

        function toggleClipboard(): void {
            ThemeState.toggleClipboard();
        }

        function toggleNotes(): void {
            ThemeState.toggleNotes();
        }

        function openTranslate(text: string): void {
            ThemeState.openTranslate(text, "auto");
        }

        function openTranslateAt(text: string, x: int, y: int, w: int, h: int): void {
            ThemeState.openTranslateAt(text, x, y, w, h);
        }

        function openQrScan(path: string, delAfter: bool): void {
            ThemeState.openQrScan(path, delAfter);
        }

        function openQrScanAt(path: string, delAfter: bool, x: int, y: int): void {
            ThemeState.openQrScanAt(path, delAfter, x, y);
        }

        function toggleEmoji(): void {
            ThemeState.toggleEmoji();
        }

        function showToast(msg: string): void {
            ThemeState.showToast(msg);
        }

        function toggleWifi(): void {
            ThemeState.toggleWifi();
        }

        function toggleBluetooth(): void {
            ThemeState.toggleBluetooth();
        }

        function toggleHotspot(): void {
            ThemeState.toggleHotspotPanel();
        }

        function toggleAudio(): void {
            ThemeState.toggleAudio();
        }

        function toggleKdeConnect(): void {
            ThemeState.toggleKdeConnect();
        }

        function toggleNotifications(): void {
            ThemeState.toggleNotifications();
        }

        function setDnd(on: bool): void {
            ThemeState.dndEnabled = on;
        }

        function setGameMode(active: bool): void {
            ThemeState.setGameMode(active, false);
        }

        function setZenMode(active: bool): void {
            ThemeState.setZenMode(active);
        }

        function togglePorts(): void {
            ThemeState.togglePorts();
        }

        function toggleActionCenter(): void {
            ThemeState.toggleActionCenter();
        }

        function toggleScreenshot(): void {
            ThemeState.toggleScreenshot();
        }

        function openScreenshotEditor(filePath: string): void {
            ThemeState.openScreenshotEditor(filePath);
        }

        function setRecording(active: bool): void {
            ThemeState.setRecording(active);
        }

        function setRemoteState(screenOn: bool, camOn: bool): void {
            ThemeState.setRemoteState(screenOn, camOn);
        }

        function altTabNext(): void {
            altTabSwitcher.step(1);
        }

        function altTabPrev(): void {
            altTabSwitcher.step(-1);
        }

        function altTabCommit(): void {
            altTabSwitcher.commit();
        }

        function lockScreen(): void {
            ThemeState.lockScreen();
            metroLockscreen.lockNow();
        }

        function setDpmsAsleep(asleep: bool): void {
            ThemeState.dpmsAsleep = asleep;
        }

        function openFreezeSnip(path: string): void {
            ThemeState.openSnipFreeze(path, "screenshot");
        }

        function openFreezeOcr(path: string): void {
            ThemeState.openSnipFreeze(path, "ocr");
        }

        function openFreezeTranslate(path: string): void {
            ThemeState.openSnipFreeze(path, "translate");
        }

        function openFreezeRecord(path: string): void {
            ThemeState.openSnipFreeze(path, "record");
        }

        function openFreezeScroll(path: string): void {
            ThemeState.openSnipFreeze(path, "scroll");
        }

        function togglePartyMode(): void {
            ThemeState.togglePartyMode();
        }

        function toggleKeybinds(): void {
            ThemeState.toggleKeybinds();
        }

        function togglePowerMenu(): void {
            ThemeState.togglePowerMenu();
        }

        function toggleCacheCleaner(): void {
            ThemeState.toggleCacheCleaner();
        }

        function toggleSnapLayout(): void {
            ThemeState.toggleSnapLayout();
        }

        function toggleFileShare(): void {
            ThemeState.toggleFileShare();
        }

        function toggleNightLight(): void {
            ThemeState.toggleNightLight();
        }

        function toggleMonochrome(): void {
            ThemeState.toggleMonochrome();
        }

        function toggleDisplay(): void {
            ThemeState.toggleDisplay();
        }

        function setWallpaper(path: string): void {
            ThemeState.setWallpaper(path);
        }

        function pickWallpaper(): void {
            ThemeState.pickWallpaper();
        }

        function showLowBattery(critical: bool): void {
            ThemeState.showLowBatteryPopup(critical);
        }
    }

    property bool _wsAutoCloseArmed: false

    Component.onCompleted: {
        // Restore REM / CAM privacy badges immediately if Quickshell reloads while streams are active
        Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/remote-control.sh", "sync"]);
    }

    Timer {
        interval: 1200
        running: true
        repeat: false
        onTriggered: shellRoot._wsAutoCloseArmed = true
    }

    // Saat pindah halaman/workspace (mis. swipe 3 jari), otomatis tutup Start Screen;
    // Saat colok/cabut kabel HDMI/USB-C, otomatis buka Project switcher / pulihkan layar internal
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (shellRoot._wsAutoCloseArmed && ThemeState.overlayOpen &&
                (event.name === "workspace" || event.name === "workspacev2") &&
                (Date.now() - ThemeState.lastStartOpenedMs) > 220) {
                ThemeState.closeStart();
            } else if (event.name === "monitoradded" || event.name === "monitoraddedv2") {
                const raw = String(event.data || "");
                if (raw.indexOf("eDP-") < 0 && !ThemeState.screenLocked) {
                    hdmiAutoPopupTimer.restart();
                }
            } else if (event.name === "monitorremoved" || event.name === "monitorremovedv2") {
                const raw = String(event.data || "");
                if (raw.indexOf("eDP-") < 0) {
                    Quickshell.execDetached([ThemeState.metroCoreBin, "display-helper", "recover-internal"]);
                    if (ThemeState.presentationModeActive) {
                        ThemeState.setPresentationMode(false);
                    }
                    if (ThemeState.displayOpen) {
                        ThemeState.closeDisplay();
                    }
                }
            } else if (event.name === "configreloaded") {
                ThemeState.setMonochromeMode(false, false);
                ThemeState.syncHyprBorder();
                ThemeState.syncHyprTouchscreen();
            }
        }
    }

    Timer {
        id: hdmiAutoPopupTimer
        interval: 450
        repeat: false
        onTriggered: {
            if (!ThemeState.screenLocked) {
                ThemeState.openDisplaySwitcher();
            }
        }
    }

    // =====================================================
    // 1. RIGHT VERTICAL TASKBAR (52px, SATU-SATUNYA PANEL)
    // =====================================================
    RightTaskbar {
        id: rightTaskbar
    }

    // =====================================================
    // 1b. METRO WI-FI, BLUETOOTH & CLIPBOARD FLYOUT PANELS (Lazy-loaded via Loader)
    // =====================================================
    Loader {
        id: wifiLoader
        active: ThemeState.wifiOpen
        source: "components/WifiFlyout.qml"
    }

    Loader {
        id: btLoader
        active: ThemeState.bluetoothOpen
        source: "components/BluetoothFlyout.qml"
    }

    Loader {
        id: hotspotLoader
        active: ThemeState.hotspotOpen
        source: "components/HotspotFlyout.qml"
    }

    Loader {
        id: clipLoader
        active: true
        source: "components/ClipboardFlyout.qml"
    }

    Loader {
        id: kdeConnectLoader
        active: ThemeState.kdeConnectOpen
        source: "components/KdeConnectFlyout.qml"
    }

    Loader {
        id: audioLoader
        active: ThemeState.audioOpen
        source: "components/AudioFlyout.qml"
    }

    Loader {
        id: actionCenterLoader
        active: true
        source: "components/ActionCenter.qml"
    }

    Loader {
        id: notificationsLoader
        active: ThemeState.notificationsOpen
        source: "components/NotificationsFlyout.qml"
    }

    Loader {
        id: portsLoader
        active: ThemeState.portsOpen
        source: "components/PortsFlyout.qml"
    }

    Loader {
        id: trayLoader
        active: ThemeState.trayOpen
        source: "components/SystemTrayFlyout.qml"
    }

    Loader {
        id: displayLoader
        active: ThemeState.displayOpen
        source: "components/DisplayFlyout.qml"
    }

    Loader {
        id: notesLoader
        active: ThemeState.notesOpen
        source: "components/NotesFlyout.qml"
    }

    Loader {
        id: translateLoader
        active: ThemeState.translateOpen
        source: "components/TranslateModal.qml"
    }

    Loader {
        id: qrScanLoader
        active: ThemeState.qrScanOpen
        source: "components/QrScanModal.qml"
    }

    AltTabSwitcher {
        id: altTabSwitcher
    }

    Loader {
        id: shotLoader
        active: ThemeState.screenshotOpen
        source: "components/MetroScreenshot.qml"
    }

    Loader {
        id: shotEditorLoader
        active: ThemeState.screenshotEditorOpen
        source: "components/MetroScreenshotEditor.qml"
    }

    Loader {
        id: snipFreezeLoader
        active: ThemeState.snipFreezeOpen
        source: "components/MetroSnipFreeze.qml"
    }

    Loader {
        id: scrollCaptureLoader
        active: ThemeState.scrollCaptureOpen
        source: "components/MetroScrollCapture.qml"
    }

    Loader {
        id: partyModeLoader
        active: ThemeState.partyModeOpen
        source: "components/MetroPartyMode.qml"
    }

    Loader {
        id: keybindsLoader
        active: ThemeState.keybindsOpen
        source: "components/KeybindsModal.qml"
    }

    Loader {
        id: powerMenuLoader
        active: ThemeState.powerMenuOpen
        source: "components/PowerMenuModal.qml"
    }

    Loader {
        id: cacheCleanerLoader
        active: ThemeState.cacheCleanerOpen
        source: "components/CacheCleanerModal.qml"
    }

    Loader {
        id: snapLayoutLoader
        active: ThemeState.snapLayoutOpen
        source: "components/SnapLayoutModal.qml"
    }

    Loader {
        id: fileShareLoader
        active: ThemeState.fileShareOpen
        source: "components/FileShareModal.qml"
    }

    Connections {
        target: powerMenuLoader.item
        ignoreUnknownSignals: true
        function onRequestLock() {
            ThemeState.lockScreen();
            metroLockscreen.lockNow();
        }
    }

    Loader {
        id: securityLoader
        active: ThemeState.securityModalOpen
        source: "components/SecurityModal.qml"
    }

    // =====================================================
    // 1c. METRO LOCKSCREEN (WlSessionLock + PAM) & NOTIFIKASI
    // =====================================================
    MetroLockscreen {
        id: metroLockscreen
    }
    MetroNotifications {}
    MetroPolkitAgent {}

    // Native Rust touchscreen gesture daemon (~1 MB RSS, 0% idle CPU when ON)
    Process {
        id: touchGestureProc
        command: [Quickshell.env("HOME") + "/.local/bin/metro-core", "touch-gestures"]
        running: ThemeState.touchscreenEnabled
        stdout: SplitParser {
            onRead: function(line) {
                const raw = (line || "").trim();
                if (!raw) return;
                let msg = null;
                try { msg = JSON.parse(raw); } catch (e) { return; }
                const g = msg.gesture || "";
                if (!g) return;

                // On Lockscreen: touch wakes DPMS safely without opening Start or switching workspaces
                if (ThemeState.screenLocked) {
                    if (ThemeState.dpmsAsleep) ThemeState.dpmsAsleep = false;
                    return;
                }

                if (g === "edge_taskbar") {
                    rightTaskbar.revealFromTouch();
                } else if (g === "edge_actioncenter") {
                    ThemeState.toggleActionCenter();
                } else if (g === "two_down") {
                    if (!ThemeState.overlayOpen) {
                        ThemeState.openStart();
                    }
                } else if (g === "two_up") {
                    if (ThemeState.overlayOpen) {
                        ThemeState.closeStart();
                    } else if (ThemeState.powerMenuOpen) {
                        ThemeState.closePowerMenu();
                    } else if (ThemeState.cacheCleanerOpen) {
                        ThemeState.closeCacheCleaner();
                    } else if (ThemeState.snapLayoutOpen) {
                        ThemeState.closeSnapLayout();
                    } else if (ThemeState.fileShareOpen) {
                        ThemeState.closeFileShare();
                    } else if (ThemeState.keybindsOpen) {
                        ThemeState.closeKeybinds();
                    } else if (ThemeState.rightFlyoutOpen || ThemeState.trayOpen) {
                        ThemeState.closeAllFlyouts("");
                    }
                } else if (g === "two_left") {
                    if (ThemeState.overlayOpen) {
                        ThemeState.activeTab = "system";
                    } else {
                        Hyprland.dispatch("hl.dsp.focus({ workspace = \"r+1\" })");
                    }
                } else if (g === "two_right") {
                    if (ThemeState.overlayOpen) {
                        ThemeState.activeTab = "start";
                    } else {
                        Hyprland.dispatch("hl.dsp.focus({ workspace = \"r-1\" })");
                    }
                }
            }
        }
    }

    // Close open flyouts cleanly when clicking outside (guarded during panel-to-panel transitions & Polkit hotspot auth)
    HyprlandFocusGrab {
        active: !ThemeState.hotspotBusy && (ThemeState.wifiOpen || ThemeState.bluetoothOpen || ThemeState.hotspotOpen || ThemeState.clipboardOpen || ThemeState.notesOpen || ThemeState.kdeConnectOpen || ThemeState.audioOpen || ThemeState.actionCenterOpen || ThemeState.notificationsOpen || ThemeState.portsOpen || ThemeState.displayOpen || ThemeState.trayOpen || ThemeState.screenshotOpen)
        windows: [
            wifiLoader.item,
            btLoader.item,
            hotspotLoader.item,
            clipLoader.item,
            notesLoader.item,
            kdeConnectLoader.item,
            audioLoader.item,
            actionCenterLoader.item,
            notificationsLoader.item,
            portsLoader.item,
            displayLoader.item,
            trayLoader.item,
            shotLoader.item,
            rightTaskbar
        ].filter(function(w) { return w !== null; })
        onCleared: {
            if (!ThemeState.flyoutSwitchGuard) {
                ThemeState.closeAllFlyouts("");
            }
        }
    }

    // =====================================================
    // 1d. WORKSPACE DESKTOP WALLPAPER (Native WlrLayer.Background — Solid Color or Image!)
    // =====================================================
    Loader {
        id: wallpaperLoader
        active: ThemeState.wallpaperPath.length > 0 || (ThemeState.wallpaperColor.length > 0 && ThemeState.wallpaperColor.toLowerCase() !== "#000000")
        sourceComponent: PanelWindow {
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            margins.right: ThemeState.autoHideTaskbar ? 0 : 52
            exclusiveZone: -1
            color: ThemeState.monochromeMode
                ? ThemeState.toMonoHex(ThemeState.wallpaperColor || "#000000", false)
                : (ThemeState.wallpaperColor || "#000000")

            WlrLayershell.namespace: "metro-wallpaper"
            WlrLayershell.layer: WlrLayer.Background
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

            Image {
                id: wallImg
                visible: ThemeState.wallpaperPath.length > 0 && !ThemeState.monochromeMode
                anchors.fill: parent
                source: ThemeState.wallpaperPath.length > 0 ? ("file://" + ThemeState.wallpaperPath) : ""
                fillMode: ThemeState.wallpaperFit === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                asynchronous: true
                cache: true
                smooth: true
            }

            MultiEffect {
                visible: ThemeState.wallpaperPath.length > 0 && ThemeState.monochromeMode && wallImg.status === Image.Ready
                anchors.fill: wallImg
                source: wallImg
                saturation: -1.0
            }

            Rectangle {
                visible: ThemeState.wallpaperPath.length > 0 && ThemeState.wallpaperDim > 0
                anchors.fill: parent
                color: "#000000"
                opacity: ThemeState.wallpaperDim
            }
        }
    }

    // =====================================================
    // 2. DESKTOP LAYER HOMESCREEN (Default OFF — Pure Overlay)
    // =====================================================
    Loader {
        active: ThemeState.desktopLayerEnabled
        sourceComponent: PanelWindow {
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            margins.right: ThemeState.autoHideTaskbar ? 0 : 52
            exclusiveZone: -1
            color: ThemeState.bg
            visible: !ThemeState.overlayOpen

            WlrLayershell.namespace: "metro-homescreen"
            WlrLayershell.layer: WlrLayer.Bottom
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

            StartScreenView {
                anchors.fill: parent
                isOverlay: false
            }
        }
    }

    // =====================================================
    // 3. OVERLAY LAUNCHER (Warm persistent PanelWindow -> <5ms instant Start; heavy subviews lazy-loaded)
    // =====================================================
    Loader {
        id: startOverlayLoader
        active: true
        sourceComponent: PanelWindow {
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            margins.right: 52
            exclusiveZone: -1
            color: ThemeState.bg
            visible: ThemeState.overlayOpen

            WlrLayershell.namespace: "metro-overlay"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: ThemeState.overlayOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

            StartScreenView {
                anchors.fill: parent
                isOverlay: true
            }
        }
    }

    // =====================================================
    // 4. METRO TOAST NOTIFICATION (Top Left)
    // =====================================================
    PanelWindow {
        id: toastWindow

        anchors {
            top: true
            left: true
        }
        margins.top: 12
        margins.left: 12
        exclusiveZone: 0
        implicitWidth: Math.ceil(toastLabel.implicitWidth) + 24
        implicitHeight: Math.ceil(toastLabel.implicitHeight) + 14
        color: "transparent"
        visible: ThemeState.toastVisible

        WlrLayershell.namespace: "metro-toast"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            color: ThemeState.monochromeMode ? ThemeState.hiAccent : Qt.alpha(ThemeState.accentColor, 0.94)
            border.width: ThemeState.monochromeMode ? 1 : 0
            border.color: ThemeState.border
            radius: 0

            Text {
                id: toastLabel
                anchors.centerIn: parent
                text: ThemeState.toastText
                color: ThemeState.hiAccentText
                font.family: ThemeState.fontFamily
                font.pixelSize: 13
                font.weight: Font.Medium
            }
        }
    }

    // =====================================================
    // 5. METRO OSD POPUP (Top Center: Bar for Vol/Bright, Icon-only for Mute/Mic/Caps)
    // =====================================================
    PanelWindow {
        id: osdWindow

        readonly property bool isIconMode: ThemeState.osdMode === "icon"
        readonly property bool isCapsOn: isIconMode && ThemeState.osdIcon === "caps-on"
        readonly property bool isMicOn: isIconMode && ThemeState.osdIcon === "mic-on"

        anchors {
            top: true
        }
        margins.top: 12
        exclusiveZone: 0
        implicitWidth: isIconMode ? 56 : 212
        implicitHeight: 56
        color: "transparent"
        visible: ThemeState.osdVisible

        WlrLayershell.namespace: "metro-osd"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        function osdIconUri() {
            const k = ThemeState.osdIcon;
            let stroke = ThemeState.textMuted.toString();
            let body = "";
            if (k === "audio-mute") {
                stroke = ThemeState.dangerColor;
                body = '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><line x1="16" y1="9" x2="22" y2="15"/><line x1="22" y1="9" x2="16" y2="15"/>';
            } else if (k === "mic-mute") {
                stroke = ThemeState.dangerColor;
                body = '<line x1="2" y1="2" x2="22" y2="22"/><path d="M18.89 13.23A7.12 7.12 0 0 0 19 12v-2"/><path d="M5 10v2a7 7 0 0 0 12 5"/><path d="M15 9.34V5a3 3 0 0 0-5.68-1.33"/><path d="M9 9v3a3 3 0 0 0 5.12 2.12"/><line x1="12" y1="19" x2="12" y2="22"/><line x1="8" y1="22" x2="16" y2="22"/>';
            } else if (k === "mic-on") {
                stroke = ThemeState.hiAccentText;
                body = '<rect x="9" y="2" width="6" height="11" rx="3"/><path d="M5 10v2a7 7 0 0 0 14 0v-2"/><line x1="12" y1="19" x2="12" y2="22"/><line x1="8" y1="22" x2="16" y2="22"/>';
            } else if (k === "caps-on") {
                stroke = ThemeState.hiAccentText;
                body = '<polygon points="12 4 4 13 8.5 13 8.5 16 15.5 16 15.5 13 20 13 12 4"/><rect x="7" y="19" width="10" height="2" fill="' + ThemeState.hiAccentText + '" stroke="none"/>';
            } else if (k === "caps-off") {
                stroke = ThemeState.textMuted.toString();
                body = '<polygon points="12 4 4 13 8.5 13 8.5 16 15.5 16 15.5 13 20 13 12 4"/><line x1="7" y1="20" x2="17" y2="20"/><line x1="4" y1="4" x2="20" y2="20"/>';
            }
            if (!body) return "";
            const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + stroke + '" stroke-width="2" stroke-linecap="square" stroke-linejoin="miter">' + body + '</svg>';
            return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
        }

        Rectangle {
            anchors.fill: parent
            color: (osdWindow.isCapsOn || osdWindow.isMicOn) ? ThemeState.hiAccent : ThemeState.flyoutBg
            border.width: (osdWindow.isCapsOn || osdWindow.isMicOn) ? 0 : 1
            border.color: ThemeState.osdDanger ? ThemeState.dangerColor : ThemeState.flyoutBorder
            radius: 0

            // Icon-only mode (Mute / Mic / Caps Lock)
            Image {
                visible: osdWindow.isIconMode
                anchors.centerIn: parent
                width: 24
                height: 24
                sourceSize: Qt.size(48, 48)
                fillMode: Image.PreserveAspectFit
                smooth: true
                source: osdWindow.isIconMode ? osdWindow.osdIconUri() : ""
            }

            // Progress bar mode (Volume / Brightness)
            Column {
                visible: !osdWindow.isIconMode
                anchors.fill: parent
                anchors.margins: 10
                spacing: 6

                Item {
                    width: parent.width
                    height: 18

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: ThemeState.osdTitle
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 10
                        font.letterSpacing: 0.9
                        font.weight: Font.DemiBold
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        text: ThemeState.osdValueText
                        color: ThemeState.osdDanger ? ThemeState.dangerColor : (ThemeState.osdBoost ? ThemeState.warningColor : ThemeState.text)
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                }

                Rectangle {
                    width: parent.width
                    height: 4
                    color: ThemeState.flyoutCardBg
                    radius: 0

                    Rectangle {
                        width: parent.width * (ThemeState.osdPercent / 100.0)
                        height: parent.height
                        color: ThemeState.osdDanger ? ThemeState.dangerColor : (ThemeState.osdBoost ? ThemeState.warningColor : ThemeState.hiAccent)
                        radius: 0

                        Behavior on width {
                            NumberAnimation { duration: 90; easing.type: Easing.OutQuad }
                        }
                    }

                    // 100% reference tick when headset boost (150%) is active
                    Rectangle {
                        visible: ThemeState.osdBoost
                        x: Math.round(parent.width * (100.0 / 150.0))
                        y: -2
                        width: 1
                        height: 8
                        color: ThemeState.textMuted
                    }
                }
            }
        }
    }

    // =====================================================
    // 6. LOW BATTERY CENTER ICON POPUP (ZERO TEXT)
    // =====================================================
    PanelWindow {
        id: lowBatteryWindow

        exclusiveZone: 0
        implicitWidth: 216
        implicitHeight: 136
        color: "transparent"
        visible: ThemeState.lowBatteryPopupVisible && !ThemeState.screenLocked

        WlrLayershell.namespace: "metro-low-battery"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            color: ThemeState.flyoutBg
            border.width: 2
            border.color: ThemeState.dangerColor
            radius: 0

            // Pure minimalist low-battery icon (no text)
            Item {
                anchors.centerIn: parent
                width: 112
                height: 58

                // Battery outer shell
                Rectangle {
                    x: 0
                    y: 0
                    width: 100
                    height: 58
                    color: "transparent"
                    border.width: 5
                    border.color: ThemeState.dangerColor
                    radius: 0

                    // Single low-charge bar (pulses gently)
                    Rectangle {
                        x: 11
                        y: 11
                        width: ThemeState.lowBatteryCritical ? 10 : 16
                        height: 36
                        color: ThemeState.dangerColor
                        radius: 0

                        SequentialAnimation on opacity {
                            running: lowBatteryWindow.visible
                            loops: Animation.Infinite
                            NumberAnimation {
                                from: 1.0
                                to: 0.15
                                duration: ThemeState.lowBatteryCritical ? 420 : 680
                                easing.type: Easing.InOutQuad
                            }
                            NumberAnimation {
                                from: 0.15
                                to: 1.0
                                duration: ThemeState.lowBatteryCritical ? 420 : 680
                                easing.type: Easing.InOutQuad
                            }
                        }
                    }
                }

                // Battery positive cap
                Rectangle {
                    x: 100
                    anchors.verticalCenter: parent.verticalCenter
                    width: 12
                    height: 24
                    color: ThemeState.dangerColor
                    radius: 0
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: ThemeState.hideLowBatteryPopup()
            }
        }
    }

    // =====================================================
    // 7. TASKBAR HOVER TOOLTIP
    // =====================================================
    PanelWindow {
        id: tooltipWindow

        anchors {
            top: true
            right: true
        }
        margins.top: Math.max(6, Math.min((screen ? screen.height : 864) - implicitHeight - 6, Math.round(ThemeState.tooltipY - implicitHeight / 2)))
        margins.right: ThemeState.autoHideTaskbar ? 60 : 8
        exclusiveZone: 0
        implicitWidth: Math.ceil(tipLabel.implicitWidth) + 18
        implicitHeight: Math.ceil(tipLabel.implicitHeight) + 12
        color: "transparent"
        visible: ThemeState.tooltipVisible && ThemeState.tooltipText.length > 0

        WlrLayershell.namespace: "metro-tooltip"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Rectangle {
            anchors.fill: parent
            color: ThemeState.popupBg
            border.width: 1
            border.color: ThemeState.flyoutBorder
            radius: 0

            Text {
                id: tipLabel
                anchors.centerIn: parent
                text: ThemeState.tooltipText
                color: ThemeState.text
                font.family: ThemeState.fontFamily
                font.pixelSize: 11
                font.weight: Font.Medium
            }
        }
    }
}
