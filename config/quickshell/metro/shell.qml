import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import "services"
import "components/shell"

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

        function toggleConnect(): void {
            ThemeState.toggleConnect();
        }

        function toggleKdeConnect(): void {
            ThemeState.toggleConnect();
        }

        function toggleNotifications(): void {
            ThemeState.toggleNotifications();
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

        function toggleLyrics(): void {
            ThemeState.toggleLyrics();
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

        function setAvatar(path: string): void {
            ThemeState.setAvatar(path);
        }

        function openAvatarCrop(path: string): void {
            ThemeState.openAvatarCrop(path);
        }

        function toggleOsk(): void {
            ThemeState.toggleOsk();
        }

        function setStartupSound(path: string): void {
            ThemeState.setStartupSound(path);
        }
    }

    property bool _wsAutoCloseArmed: false

    Component.onCompleted: {
        // Restore REM / CAM privacy badges immediately if Quickshell reloads while streams are active
        Quickshell.execDetached([Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/remote-control.sh", "sync"]);
    }

    Timer {
        interval: 800
        running: true
        repeat: false
        onTriggered: ThemeState.playStartupSound(false)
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
            } else if ((event.name === "activewindow" || event.name === "activewindowv2") &&
                       !ThemeState.flyoutSwitchGuard && !ThemeState.hotspotBusy &&
                       (ThemeState.rightFlyoutOpen || ThemeState.trayOpen)) {
                ThemeState.closeAllFlyouts("");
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
        source: "components/flyouts/WifiFlyout.qml"
    }

    Loader {
        id: btLoader
        active: ThemeState.bluetoothOpen
        source: "components/flyouts/BluetoothFlyout.qml"
    }

    Loader {
        id: hotspotLoader
        active: ThemeState.hotspotOpen
        source: "components/flyouts/HotspotFlyout.qml"
    }

    Loader {
        id: clipLoader
        active: ThemeState.clipboardOpen
        source: "components/flyouts/ClipboardFlyout.qml"
    }

    Loader {
        id: connectLoader
        active: ThemeState.connectOpen
        source: "components/flyouts/CompanionFlyout.qml"
    }

    Loader {
        id: audioLoader
        active: ThemeState.audioOpen
        source: "components/flyouts/AudioFlyout.qml"
    }

    Loader {
        id: actionCenterLoader
        active: true
        source: "components/flyouts/ActionCenter.qml"
    }

    Loader {
        id: notificationsLoader
        active: ThemeState.notificationsOpen
        source: "components/flyouts/NotificationsFlyout.qml"
    }

    Loader {
        id: portsLoader
        active: ThemeState.portsOpen
        source: "components/flyouts/PortsFlyout.qml"
    }

    Loader {
        id: trayLoader
        active: ThemeState.trayOpen
        source: "components/flyouts/SystemTrayFlyout.qml"
    }

    Loader {
        id: displayLoader
        active: ThemeState.displayOpen
        source: "components/flyouts/DisplayFlyout.qml"
    }

    Loader {
        id: notesLoader
        active: ThemeState.notesOpen
        source: "components/flyouts/NotesFlyout.qml"
    }

    Loader {
        id: translateLoader
        active: ThemeState.translateOpen
        source: "components/modals/TranslateModal.qml"
    }

    Loader {
        id: qrScanLoader
        active: ThemeState.qrScanOpen
        source: "components/modals/QrScanModal.qml"
    }

    AltTabSwitcher {
        id: altTabSwitcher
    }

    Loader {
        id: shotEditorLoader
        active: ThemeState.screenshotEditorOpen
        source: "components/modals/MetroScreenshotEditor.qml"
    }

    Loader {
        id: snipFreezeLoader
        active: ThemeState.snipFreezeOpen
        source: "components/modals/MetroSnipFreeze.qml"
    }

    Loader {
        id: scrollCaptureLoader
        active: ThemeState.scrollCaptureOpen
        source: "components/modals/MetroScrollCapture.qml"
    }

    Loader {
        id: lyricsLoader
        active: ThemeState.lyricsOpen
        source: "components/modals/MetroLyrics.qml"
    }

    Loader {
        id: keybindsLoader
        active: ThemeState.keybindsOpen
        source: "components/modals/KeybindsModal.qml"
    }

    Loader {
        id: powerMenuLoader
        active: ThemeState.powerMenuOpen
        source: "components/modals/PowerMenuModal.qml"
    }

    Loader {
        id: cacheCleanerLoader
        active: ThemeState.cacheCleanerOpen
        source: "components/modals/CacheCleanerModal.qml"
    }

    Loader {
        id: snapLayoutLoader
        active: ThemeState.snapLayoutOpen
        source: "components/modals/SnapLayoutModal.qml"
    }

    Loader {
        id: fileShareLoader
        active: ThemeState.fileShareOpen
        source: "components/modals/FileShareModal.qml"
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
        source: "components/modals/SecurityModal.qml"
    }

    Loader {
        id: avatarCropLoader
        active: ThemeState.avatarCropOpen
        source: "components/modals/AvatarCropModal.qml"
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
        command: [ThemeState.metroCoreBin, "touch-gestures"]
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
    // Auto-rearms if Hyprland drops the grab during the 220ms surface transition window so panels never get stuck open.
    Timer {
        id: focusGrabRearmTimer
        interval: 35
        repeat: false
        onTriggered: flyoutFocusGrab.rearming = false
    }

    Connections {
        target: ThemeState
        function onFlyoutSwitchGuardChanged() {
            if (!ThemeState.flyoutSwitchGuard && flyoutFocusGrab.wantActive && flyoutFocusGrab.clearedDuringGuard) {
                flyoutFocusGrab.clearedDuringGuard = false;
                flyoutFocusGrab.rearming = true;
                focusGrabRearmTimer.restart();
            }
        }
    }

    HyprlandFocusGrab {
        id: flyoutFocusGrab
        property bool rearming: false
        property bool clearedDuringGuard: false
        readonly property bool wantActive: !ThemeState.hotspotBusy && (ThemeState.wifiOpen || ThemeState.bluetoothOpen || ThemeState.hotspotOpen || ThemeState.clipboardOpen || ThemeState.notesOpen || ThemeState.connectOpen || ThemeState.audioOpen || ThemeState.actionCenterOpen || ThemeState.notificationsOpen || ThemeState.portsOpen || ThemeState.displayOpen || ThemeState.trayOpen)
        active: wantActive && !rearming
        windows: [
            wifiLoader.item,
            btLoader.item,
            hotspotLoader.item,
            clipLoader.item,
            notesLoader.item,
            connectLoader.item,
            audioLoader.item,
            actionCenterLoader.item,
            notificationsLoader.item,
            portsLoader.item,
            displayLoader.item,
            trayLoader.item,
            rightTaskbar
        ].filter(function(w) { return w !== null; })
        onCleared: {
            if (!ThemeState.flyoutSwitchGuard) {
                clearedDuringGuard = false;
                ThemeState.closeAllFlyouts("");
            } else {
                clearedDuringGuard = true;
                rearming = true;
                focusGrabRearmTimer.restart();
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
            id: wallWin
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }
            margins.left: (!ThemeState.autoHideTaskbar && ThemeState.taskbarOnLeft) ? 52 : 0
            margins.right: (!ThemeState.autoHideTaskbar && !ThemeState.taskbarOnLeft) ? 52 : 0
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
                sourceSize: Qt.size(wallWin.screen ? wallWin.screen.width : 1920, wallWin.screen ? wallWin.screen.height : 1080)
                fillMode: ThemeState.wallpaperFit === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                asynchronous: true
                cache: true
                smooth: true
            }

            Loader {
                active: ThemeState.wallpaperPath.length > 0 && ThemeState.monochromeMode && wallImg.status === Image.Ready
                anchors.fill: wallImg
                sourceComponent: MultiEffect {
                    source: wallImg
                    saturation: -1.0
                }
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
    // 2. MINIMALIST DESKTOP HOME SCREEN (WlrLayer.Bottom over Wallpaper)
    // =====================================================
    Loader {
        active: ThemeState.desktopHomeEnabled
        source: "components/shell/MetroDesktopHome.qml"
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
            margins.left: ThemeState.taskbarOnLeft ? 52 : 0
            margins.right: ThemeState.taskbarOnLeft ? 0 : 52
            exclusiveZone: -1
            color: "transparent"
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
            left: !ThemeState.taskbarOnLeft
            right: ThemeState.taskbarOnLeft
        }
        margins.top: 12
        margins.left: !ThemeState.taskbarOnLeft ? 12 : 0
        margins.right: ThemeState.taskbarOnLeft ? 12 : 0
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
            color: ThemeState.monochromeMode
                ? Qt.alpha(ThemeState.hiAccent, ThemeState.shellOpacity)
                : Qt.alpha(ThemeState.accentColor, Math.min(0.94, ThemeState.shellOpacity))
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

        function osdIconUri(iconKey, dangerCol, accentText, mutedCol) {
            if (iconKey === "audio-mute") return MetroIcons.glyph("volume-mute", dangerCol);
            if (iconKey === "mic-mute") return MetroIcons.glyph("mic-off", dangerCol);
            if (iconKey === "mic-on") return MetroIcons.glyph("mic", accentText);
            if (iconKey === "caps-on") return MetroIcons.glyph("character-upper-case", accentText);
            if (iconKey === "caps-off") return MetroIcons.glyph("character-lower-case", mutedCol);
            return "";
        }

        Rectangle {
            anchors.fill: parent
            color: (osdWindow.isCapsOn || osdWindow.isMicOn)
                ? Qt.alpha(ThemeState.hiAccent, ThemeState.shellOpacity)
                : ThemeState.flyoutBg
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
                source: osdWindow.isIconMode
                    ? osdWindow.osdIconUri(ThemeState.osdIcon, ThemeState.dangerColor, ThemeState.hiAccentText, ThemeState.textMuted)
                    : ""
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
    // 7. TASKBAR HOVER TOOLTIP & GROUPED WINDOW SWITCHER
    // =====================================================
    TaskbarWindowPopup {}

    PanelWindow {
        id: tooltipWindow

        anchors {
            top: true
            left: ThemeState.taskbarOnLeft
            right: !ThemeState.taskbarOnLeft
        }
        margins.top: Math.max(6, Math.min((screen ? screen.height : 864) - implicitHeight - 6, Math.round(ThemeState.tooltipY - implicitHeight / 2)))
        margins.left: ThemeState.taskbarOnLeft ? (ThemeState.autoHideTaskbar ? 60 : 8) : 0
        margins.right: !ThemeState.taskbarOnLeft ? (ThemeState.autoHideTaskbar ? 60 : 8) : 0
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

    // =====================================================
    // 8. METRO VIRTUAL KEYBOARD (Always topmost Overlay above Polkit & Modals, 0 MB when closed)
    // =====================================================
    Loader {
        id: oskLoader
        active: ThemeState.oskOpen
        source: "components/modals/MetroOsk.qml"
    }
}
