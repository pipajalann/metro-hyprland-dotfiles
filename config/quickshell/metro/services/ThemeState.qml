pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    // === Palette & Theme State ===
    property string savedAccentColor: "#00aba9"
    property bool monochromeMode: false
    readonly property string accentColor: monochromeMode ? (darkTheme ? "#3d3d3d" : "#2f2f2f") : savedAccentColor
    readonly property string hiAccent: monochromeMode ? (darkTheme ? "#ffffff" : "#111111") : savedAccentColor
    readonly property string hiAccentText: monochromeMode ? (darkTheme ? "#000000" : "#ffffff") : "#ffffff"
    readonly property color hiAccentSubText: monochromeMode
        ? (darkTheme ? Qt.rgba(0, 0, 0, 0.72) : Qt.rgba(1, 1, 1, 0.82))
        : Qt.rgba(1, 1, 1, 0.84)
    property bool darkTheme: true
    property bool liveFlipEnabled: true
    property bool autoHideTaskbar: true
    property string taskbarPosition: "right" // "right" | "left"
    readonly property bool taskbarOnLeft: taskbarPosition === "left"
    property bool touchscreenEnabled: true
    property bool touchKeyboardEnabled: true
    readonly property bool showTouchKeyboard: touchscreenEnabled && touchKeyboardEnabled
    property bool oskOpen: false
    property bool autoPowerSwitch: true
    property bool nightLightEnabled: false
    property int nightLightTemp: 4000
    property bool hotspotAutoOff: true
    property string iconMode: "smart" // "smart" | "mono" | "color"
    property real shellOpacity: 1.0 // 0.40 .. 1.00 (UI background opacity, zero blur)
    property bool desktopHomeEnabled: true
    property string wallpaperPath: ""
    property string avatarPath: ""
    property string startupSoundPath: ""
    property string defaultTerminal: "alacritty"
    property string defaultFileManager: "dolphin"
    property string wallpaperColor: "#000000"
    property string wallpaperFit: "cover" // "cover" | "contain"
    property real wallpaperDim: 0.0
    property string weatherCity: ""
    property string quickNote: ""
    property string hotspotSsid: "CachyOS-Hotspot"
    property string hotspotPassword: "12345678"
    property bool hotspotActive: false
    property bool hotspotBusy: false
    property var pinnedApps: [] // [{ key, name, icon, cmd }]
    property var tileOverrides: ({}) // { [slotId]: { desktopId, name, icon, colorKey } }
    property var startLayout: null // { group1: [{id, span}], group2: [{id, span}] } or null for default
    property bool startEditMode: false
    property var appUsage: ({}) // { [appKey]: count }
    property string editingTileSlot: ""
    property string editingTileTitle: ""
    property bool stateLoaded: false

    // === UI Navigation State ===
    property string activeTab: "start" // "start" | "system"
    property bool overlayOpen: true
    property bool wifiOpen: false
    property bool bluetoothOpen: false
    property bool hotspotOpen: false
    property bool clipboardOpen: false
    property string clipboardTab: "clipboard" // "clipboard" | "emoji"
    property bool notesOpen: false
    property bool translateOpen: false
    property string translateSource: ""
    property string translateTarget: "auto"
    property bool translateAnchored: false
    property int translateX: 0
    property int translateY: 0
    property int translateW: 0
    property int translateH: 0
    property int translateBump: 0
    property bool qrScanOpen: false
    property string qrScanPath: ""
    property bool qrScanDelete: false
    property bool qrScanAnchored: false
    property int qrScanX: 0
    property int qrScanY: 0
    property int qrScanBump: 0
    property bool connectOpen: false
    property bool audioOpen: false
    property bool actionCenterOpen: false
    property bool notificationsOpen: false
    property bool portsOpen: false
    property bool displayOpen: false
    property int activeDevPortCount: 0
    property bool trayOpen: false
    readonly property bool rightFlyoutOpen: wifiOpen || bluetoothOpen || hotspotOpen || clipboardOpen || notesOpen || connectOpen || audioOpen || actionCenterOpen || notificationsOpen || portsOpen || displayOpen
    property var trayMenuItem: null
    property real trayMenuY: 800
    property bool flyoutSwitchGuard: false
    property var _flyoutHistory: []
    property int _flyoutHistoryIdx: -1
    property bool _flyoutNavBypass: false
    property bool dndEnabled: false
    property var notificationHistory: []
    property int unreadNotifCount: 0
    property bool companionRunning: false
    property bool altTabOpen: false
    property bool screenshotEditorOpen: false
    property string screenshotEditorPath: ""
    property bool snipFreezeOpen: false
    property string snipFreezePath: ""
    property string snipFreezeMode: "screenshot" // "screenshot" | "ocr" | "record" | "scroll"
    property bool scrollCaptureOpen: false
    property int scrollX: 0
    property int scrollY: 0
    property int scrollW: 0
    property int scrollH: 0
    property bool lyricsOpen: false
    property bool keybindsOpen: false
    property bool powerMenuOpen: false
    property bool cacheCleanerOpen: false
    property bool snapLayoutOpen: false
    property bool fileShareOpen: false
    property bool securityModalOpen: false
    property string securityModalTab: "fingerprint"
    property int securityModalBump: 0
    property bool avatarCropOpen: false
    property string avatarCropSource: ""
    property bool isRecording: false
    property bool remoteScreenActive: false
    property bool cameraLiveActive: false
    property bool gameModeActive: false
    property bool zenModeActive: false
    property bool presentationModeActive: false
    property bool _preModeDnd: false
    readonly property bool effectiveLiveFlip: liveFlipEnabled && !gameModeActive
    property bool screenLocked: false
    property bool dpmsAsleep: false
    property bool searchOpen: false
    property string searchQuery: ""

    // === Toast State ===
    property string toastText: ""
    property bool toastVisible: false

    // === OSD Popup State (Volume / Brightness / Mic / Caps Lock) ===
    property bool osdVisible: false
    property string osdMode: "bar" // "bar" | "icon"
    property string osdIcon: ""    // "audio-mute" | "mic-mute" | "mic-on" | "caps-on" | "caps-off"
    property string osdTitle: ""
    property int osdPercent: 0
    property string osdValueText: ""
    property bool osdDanger: false
    property bool osdBoost: false

    // === Low Battery Center Icon Popup (Zero Text) ===
    property bool lowBatteryPopupVisible: false
    property bool lowBatteryCritical: false

    // === Taskbar Hover Tooltip State ===
    property bool tooltipVisible: false
    property string tooltipText: ""
    property real tooltipY: 26

    // === Taskbar Grouped Window Switcher Popup State (Windows-style hover list) ===
    property bool windowPopupVisible: false
    property string windowPopupKey: ""
    property string windowPopupTitle: ""
    property var windowPopupWindows: []
    property real windowPopupY: 80

    // === Typography ===
    readonly property string fontFamily: "Selawik"
    readonly property string fontLight: "Selawik Light"
    readonly property string fontMono: "Hack"

    // === Design Tokens ===
    readonly property color bgSolid: darkTheme ? "#000000" : "#ffffff"
    readonly property color bg: Qt.alpha(bgSolid, shellOpacity)
    readonly property color surface: Qt.alpha(darkTheme ? "#121212" : "#f0f0f0", shellOpacity)
    readonly property color surface2: darkTheme ? "#1c1c1c" : "#e4e4e4"
    readonly property color text: darkTheme ? "#ffffff" : "#000000"
    readonly property color textMuted: darkTheme ? "#9a9a9a" : "#5a5a5a"
    readonly property color border: darkTheme ? "#2a2a2a" : "#cccccc"

    // Semantic Flyout Tokens (Dark & Light Mode Compatible)
    readonly property color flyoutBg: Qt.alpha(darkTheme ? "#080808" : "#fafafa", shellOpacity)
    readonly property color flyoutListBg: Qt.alpha(darkTheme ? "#111111" : "#f0f0f0", Math.min(1.0, shellOpacity + 0.04))
    readonly property color flyoutItemBg: Qt.alpha(darkTheme ? "#1B1B1B" : "#ffffff", Math.min(1.0, shellOpacity + 0.06))
    readonly property color flyoutCardBg: Qt.alpha(darkTheme ? "#1E1E1E" : "#e8e8e8", Math.min(1.0, shellOpacity + 0.08))
    readonly property color flyoutCardHover: Qt.alpha(darkTheme ? "#2a2a2a" : "#dcdcdc", Math.min(1.0, shellOpacity + 0.10))
    readonly property color flyoutBorder: darkTheme ? "#333333" : "#cccccc"
    readonly property color flyoutSubBorder: darkTheme ? "#262626" : "#d6d6d6"

    // Semantic Status Tokens (Real alert colors preserved in Monochrome; non-critical chrome stays monochrome)
    readonly property string dangerColor: "#e51400"
    readonly property string warningColor: "#f0a30a"
    readonly property string infoColor: monochromeMode ? (darkTheme ? "#ffffff" : "#111111") : "#1ba1e2"
    readonly property string closeHoverBg: monochromeMode ? hiAccent : "#e51400"
    readonly property string closeHoverFg: monochromeMode ? hiAccentText : "#ffffff"

    // Tile Colors (High-contrast Black / Charcoal / Slate Gray in Monochrome; hero tiles use hiAccent white)
    readonly property color tileDark: monochromeMode ? "#0c0c0c" : "#1e1e1e"
    readonly property color tileTeal: monochromeMode ? "#1f1f1f" : "#008299"
    readonly property color tileCobalt: monochromeMode ? "#121212" : "#0050ef"
    readonly property color tileIndigo: monochromeMode ? "#171717" : "#5133ab"
    readonly property color tileCrimson: monochromeMode ? "#363636" : "#e51400"
    readonly property color tileAmber: monochromeMode ? "#424242" : "#f0a30a"
    readonly property color tileEmerald: monochromeMode ? "#262626" : "#008a00"
    readonly property color tileMagenta: monochromeMode ? "#2b2b2b" : "#d80073"
    readonly property color tileGraphite: monochromeMode ? "#1c1c1c" : "#333333"
    readonly property color popupBg: Qt.alpha(darkTheme ? "#0d0d10" : "#f2f2f5", Math.min(1.0, shellOpacity))
    readonly property color tileOffBg: darkTheme ? Qt.rgba(1, 1, 1, 0.11) : Qt.rgba(0, 0, 0, 0.08)

    readonly property var wallpaperSwatches: [
        { name: "Pure Black",     hex: "#000000" },
        { name: "Obsidian",       hex: "#0d1117" },
        { name: "Charcoal",       hex: "#1c1c1c" },
        { name: "Midnight Slate", hex: "#111827" },
        { name: "Deep Indigo",    hex: "#161129" },
        { name: "Deep Teal",      hex: "#092124" },
        { name: "Forest Dark",    hex: "#0c1f14" },
        { name: "Dark Wine",      hex: "#211018" },
        { name: "Warm Espresso",  hex: "#1f1814" },
        { name: "Soft Light",     hex: "#e6eaef" }
    ]

    readonly property var accentSwatches: [
        { name: "CachyOS Teal", hex: "#00aba9" },
        { name: "Lumia Cyan",   hex: "#1ba1e2" },
        { name: "Lime",         hex: "#60a917" },
        { name: "Crimson",      hex: "#e51400" },
        { name: "Orange",       hex: "#fa6800" },
        { name: "Magenta",      hex: "#d80073" },
        { name: "Indigo",       hex: "#6a00ff" },
        { name: "Amber",        hex: "#f0a30a" }
    ]

    readonly property var tileColorPalette: [
        { key: "accent",   name: "Accent",   hex: "" },
        { key: "dark",     name: "Dark",     hex: "#1e1e1e" },
        { key: "cobalt",   name: "Cobalt",   hex: "#0050ef" },
        { key: "indigo",   name: "Indigo",   hex: "#5133ab" },
        { key: "emerald",  name: "Emerald",  hex: "#008a00" },
        { key: "crimson",  name: "Crimson",  hex: "#e51400" },
        { key: "amber",    name: "Amber",    hex: "#f0a30a" },
        { key: "magenta",  name: "Magenta",  hex: "#d80073" },
        { key: "teal",     name: "Teal",     hex: "#008299" },
        { key: "graphite", name: "Graphite", hex: "#333333" }
    ]

    readonly property string statePath: Quickshell.env("HOME") + "/.config/quickshell/metro/state.json"
    readonly property string emptyWsScript: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/ensure-empty-ws.sh"
    readonly property string hotspotScript: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/hotspot.sh"
    readonly property string metroCoreBin: Quickshell.env("HOME") + "/.local/bin/metro-core"
    readonly property string gpuGameModeScript: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/gpu-gamemode.sh"
    property var _pendingEntry: null

    Process {
        id: ensureEmptyForEntry
        command: [root.emptyWsScript]
        onExited: function() {
            if (root._pendingEntry) {
                const entry = root._pendingEntry;
                root._pendingEntry = null;
                entry.execute();
            }
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        repeat: false
        onTriggered: root.toastVisible = false
    }

    Timer {
        id: osdTimer
        interval: 1600
        repeat: false
        onTriggered: root.osdVisible = false
    }

    Timer {
        id: lowBatteryTimer
        interval: 3500
        repeat: false
        onTriggered: root.lowBatteryPopupVisible = false
    }

    function showLowBatteryPopup(critical) {
        lowBatteryCritical = !!critical;
        lowBatteryPopupVisible = true;
        lowBatteryTimer.interval = critical ? 5000 : 3500;
        lowBatteryTimer.restart();
    }

    function hideLowBatteryPopup() {
        lowBatteryPopupVisible = false;
        lowBatteryTimer.stop();
    }

    function showOsd(title, percent, valueText, danger, boost) {
        osdMode = "bar";
        osdIcon = "";
        osdTitle = title;
        osdPercent = Math.max(0, Math.min(100, percent));
        osdValueText = valueText;
        osdDanger = !!danger;
        osdBoost = !!boost;
        osdVisible = true;
        osdTimer.restart();
    }

    function showOsdIcon(iconKey, danger) {
        osdMode = "icon";
        osdIcon = iconKey || "";
        osdTitle = "";
        osdPercent = 0;
        osdValueText = "";
        osdDanger = !!danger;
        osdBoost = false;
        osdVisible = true;
        osdTimer.restart();
    }

    function showTooltip(label, centerY) {
        tooltipText = label;
        tooltipY = centerY;
        tooltipVisible = true;
    }

    function hideTooltip(label) {
        if (!label || tooltipText === label) {
            tooltipVisible = false;
        }
    }

    Timer {
        id: windowPopupCloseTimer
        interval: 260
        repeat: false
        onTriggered: root.hideWindowPopup()
    }

    function showWindowPopup(appKey, appTitle, windowsList, centerY) {
        windowPopupCloseTimer.stop();
        tooltipVisible = false;
        windowPopupKey = appKey || "";
        windowPopupTitle = appTitle || "";
        windowPopupWindows = windowsList || [];
        windowPopupY = centerY || 80;
        windowPopupVisible = windowPopupWindows.length > 1;
    }

    function scheduleHideWindowPopup() {
        if (windowPopupVisible) {
            windowPopupCloseTimer.restart();
        }
    }

    function cancelHideWindowPopup() {
        windowPopupCloseTimer.stop();
    }

    function hideWindowPopup() {
        windowPopupCloseTimer.stop();
        windowPopupVisible = false;
        windowPopupKey = "";
        windowPopupTitle = "";
        windowPopupWindows = [];
    }

    function syncWindowPopup(items) {
        if (!windowPopupVisible || !windowPopupKey) return;
        for (let i = 0; i < items.length; i++) {
            const it = items[i];
            if (it.key === windowPopupKey) {
                const wins = it.windows || [];
                if (wins.length <= 1) {
                    hideWindowPopup();
                } else {
                    windowPopupWindows = wins;
                }
                return;
            }
        }
        hideWindowPopup();
    }

    Timer {
        id: flyoutGuardTimer
        interval: 220
        repeat: false
        onTriggered: root.flyoutSwitchGuard = false
    }

    function armFlyoutGuard() {
        flyoutSwitchGuard = true;
        flyoutGuardTimer.restart();
    }

    function activeRightFlyoutKey() {
        if (actionCenterOpen) return "actioncenter";
        if (notificationsOpen) return "notifications";
        if (wifiOpen) return "wifi";
        if (bluetoothOpen) return "bluetooth";
        if (hotspotOpen) return "hotspot";
        if (clipboardOpen) return "clipboard";
        if (notesOpen) return "notes";
        if (connectOpen) return "connect";
        if (audioOpen) return "audio";
        if (portsOpen) return "ports";
        if (displayOpen) return "display";
        return "";
    }

    function clearFlyoutHistory() {
        _flyoutHistory = [];
        _flyoutHistoryIdx = -1;
    }

    function recordFlyoutNav(nextKey) {
        if (_flyoutNavBypass || !nextKey) return;
        const cur = activeRightFlyoutKey();
        if (!cur) {
            _flyoutHistory = [nextKey];
            _flyoutHistoryIdx = 0;
            return;
        }
        if (cur === nextKey) return;
        const hist = _flyoutHistory.slice(0, _flyoutHistoryIdx + 1);
        if (hist.length === 0 || hist[hist.length - 1] !== cur) {
            hist.push(cur);
        }
        hist.push(nextKey);
        while (hist.length > 16) hist.shift();
        _flyoutHistory = hist;
        _flyoutHistoryIdx = hist.length - 1;
    }

    function openFlyoutByKey(key) {
        if (!key) return;
        armFlyoutGuard();
        closeStart();
        closeAllFlyouts(key);
        if (key === "actioncenter") actionCenterOpen = true;
        else if (key === "notifications") { unreadNotifCount = 0; notificationsOpen = true; }
        else if (key === "wifi") wifiOpen = true;
        else if (key === "bluetooth") bluetoothOpen = true;
        else if (key === "hotspot") hotspotOpen = true;
        else if (key === "clipboard") clipboardOpen = true;
        else if (key === "notes") notesOpen = true;
        else if (key === "connect") connectOpen = true;
        else if (key === "audio") audioOpen = true;
        else if (key === "ports") portsOpen = true;
        else if (key === "display") displayOpen = true;
    }

    function flyoutGoBack() {
        if (_flyoutHistoryIdx > 0 && _flyoutHistoryIdx - 1 < _flyoutHistory.length) {
            _flyoutHistoryIdx = _flyoutHistoryIdx - 1;
            _flyoutNavBypass = true;
            openFlyoutByKey(_flyoutHistory[_flyoutHistoryIdx]);
            _flyoutNavBypass = false;
            return true;
        }
        const cur = activeRightFlyoutKey();
        if (cur.length > 0 && cur !== "actioncenter") {
            _flyoutHistory = ["actioncenter", cur];
            _flyoutHistoryIdx = 0;
            _flyoutNavBypass = true;
            openFlyoutByKey("actioncenter");
            _flyoutNavBypass = false;
            return true;
        }
        return false;
    }

    function flyoutGoForward() {
        if (_flyoutHistoryIdx >= 0 && _flyoutHistoryIdx + 1 < _flyoutHistory.length) {
            _flyoutHistoryIdx = _flyoutHistoryIdx + 1;
            _flyoutNavBypass = true;
            openFlyoutByKey(_flyoutHistory[_flyoutHistoryIdx]);
            _flyoutNavBypass = false;
            return true;
        }
        return false;
    }

    function closeAllFlyouts(exceptKey) {
        if (!exceptKey) clearFlyoutHistory();
        if (exceptKey !== "wifi") wifiOpen = false;
        if (exceptKey !== "bluetooth") bluetoothOpen = false;
        if (exceptKey !== "hotspot") hotspotOpen = false;
        if (exceptKey !== "clipboard") clipboardOpen = false;
        if (exceptKey !== "notes") notesOpen = false;
        if (exceptKey !== "translate") translateOpen = false;
        if (exceptKey !== "qrscan") qrScanOpen = false;
        if (exceptKey !== "connect") connectOpen = false;
        if (exceptKey !== "audio") audioOpen = false;
        if (exceptKey !== "actioncenter") actionCenterOpen = false;
        if (exceptKey !== "notifications") notificationsOpen = false;
        if (exceptKey !== "ports") portsOpen = false;
        if (exceptKey !== "display") displayOpen = false;
        if (exceptKey !== "tray") {
            trayOpen = false;
            trayMenuItem = null;
        }
        if (exceptKey !== "powermenu") powerMenuOpen = false;
        if (exceptKey !== "keybinds") keybindsOpen = false;
        if (exceptKey !== "cachecleaner") cacheCleanerOpen = false;
        if (exceptKey !== "snaplayout") snapLayoutOpen = false;
        if (exceptKey !== "fileshare") fileShareOpen = false;
        if (exceptKey !== "avatarcrop") avatarCropOpen = false;
        tooltipVisible = false;
        if (exceptKey !== "windowpopup") hideWindowPopup();
    }

    function normalizeAppKey(raw) {
        return (raw || "").toString().trim().toLowerCase();
    }

    function isPinned(appKey) {
        const k = normalizeAppKey(appKey);
        if (!k) return false;
        for (let i = 0; i < pinnedApps.length; i++) {
            if (normalizeAppKey(pinnedApps[i].key) === k) return true;
        }
        return false;
    }

    function togglePin(appKey, name, icon, cmd) {
        const k = normalizeAppKey(appKey);
        if (!k) return;
        const next = [];
        let removed = false;
        for (let i = 0; i < pinnedApps.length; i++) {
            if (normalizeAppKey(pinnedApps[i].key) === k) {
                removed = true;
            } else {
                next.push(pinnedApps[i]);
            }
        }
        if (!removed) {
            next.push({
                key: k,
                name: name || appKey,
                icon: icon || k,
                cmd: (cmd && cmd.length > 0) ? cmd : [k]
            });
            pinnedApps = next;
            saveState();
            showToast((name || appKey) + " pinned to taskbar");
        } else {
            pinnedApps = next;
            saveState();
            showToast((name || appKey) + " unpinned from taskbar");
        }
    }

    FileView {
        id: stateFile
        path: root.statePath
        printErrors: false
        onLoaded: {
            try {
                const raw = stateFile.text();
                if (raw && raw.trim()) {
                    const parsed = JSON.parse(raw);
                    if (parsed.accentColor) root.savedAccentColor = parsed.accentColor;
                    if (typeof parsed.darkTheme === "boolean") root.darkTheme = parsed.darkTheme;
                    if (typeof parsed.liveFlipEnabled === "boolean") root.liveFlipEnabled = parsed.liveFlipEnabled;
                    if (typeof parsed.autoHideTaskbar === "boolean") root.autoHideTaskbar = parsed.autoHideTaskbar;
                    if (parsed.taskbarPosition === "left" || parsed.taskbarPosition === "right") root.taskbarPosition = parsed.taskbarPosition;
                    if (typeof parsed.touchscreenEnabled === "boolean") root.touchscreenEnabled = parsed.touchscreenEnabled;
                    if (typeof parsed.touchKeyboardEnabled === "boolean") root.touchKeyboardEnabled = parsed.touchKeyboardEnabled;
                    if (typeof parsed.autoPowerSwitch === "boolean") root.autoPowerSwitch = parsed.autoPowerSwitch;
                    if (typeof parsed.nightLightEnabled === "boolean") root.nightLightEnabled = parsed.nightLightEnabled;
                    if (typeof parsed.nightLightTemp === "number" && parsed.nightLightTemp >= 2500 && parsed.nightLightTemp <= 6000) root.nightLightTemp = Math.round(parsed.nightLightTemp);
                    if (typeof parsed.hotspotAutoOff === "boolean") root.hotspotAutoOff = parsed.hotspotAutoOff;
                    if (parsed.iconMode === "smart" || parsed.iconMode === "mono" || parsed.iconMode === "color") root.iconMode = parsed.iconMode;
                    if (typeof parsed.shellOpacity === "number" && isFinite(parsed.shellOpacity)) {
                        root.shellOpacity = Math.max(0.40, Math.min(1.0, Math.round(parsed.shellOpacity * 100) / 100));
                    }
                    if (typeof parsed.desktopHomeEnabled === "boolean") root.desktopHomeEnabled = parsed.desktopHomeEnabled;
                    if (typeof parsed.wallpaperPath === "string") root.wallpaperPath = parsed.wallpaperPath;
                    if (typeof parsed.avatarPath === "string") root.avatarPath = parsed.avatarPath;
                    if (typeof parsed.startupSoundPath === "string") root.startupSoundPath = parsed.startupSoundPath;
                    if (typeof parsed.defaultTerminal === "string" && parsed.defaultTerminal.trim().length > 0) root.defaultTerminal = parsed.defaultTerminal.trim();
                    if (typeof parsed.defaultFileManager === "string" && parsed.defaultFileManager.trim().length > 0) root.defaultFileManager = parsed.defaultFileManager.trim();
                    if (typeof parsed.wallpaperColor === "string" && /^#[0-9a-fA-F]{6}$/.test(parsed.wallpaperColor)) root.wallpaperColor = parsed.wallpaperColor;
                    if (parsed.wallpaperFit === "cover" || parsed.wallpaperFit === "contain") root.wallpaperFit = parsed.wallpaperFit;
                    if (typeof parsed.wallpaperDim === "number" && parsed.wallpaperDim >= 0 && parsed.wallpaperDim <= 0.8) root.wallpaperDim = parsed.wallpaperDim;
                    if (typeof parsed.weatherCity === "string") root.weatherCity = parsed.weatherCity;
                    if (typeof parsed.quickNote === "string") root.quickNote = parsed.quickNote;
                    if (typeof parsed.hotspotSsid === "string" && parsed.hotspotSsid.length > 0) root.hotspotSsid = parsed.hotspotSsid;
                    if (typeof parsed.hotspotPassword === "string" && parsed.hotspotPassword.length >= 8) root.hotspotPassword = parsed.hotspotPassword;
                    if (Array.isArray(parsed.pinnedApps)) root.pinnedApps = parsed.pinnedApps;
                    if (parsed.tileOverrides && typeof parsed.tileOverrides === "object") root.tileOverrides = parsed.tileOverrides;
                    if (parsed.startLayout && typeof parsed.startLayout === "object") root.startLayout = parsed.startLayout;
                    if (parsed.appUsage && typeof parsed.appUsage === "object") root.appUsage = parsed.appUsage;
                    root.syncHyprBorder();
                    root.syncHyprTouchscreen();
                }
            } catch (e) {
                console.warn("Metro ThemeState: failed to read state.json:", e);
            }
            root.stateLoaded = true;
        }
        onLoadFailed: {
            root.stateLoaded = true;
        }
    }

    Timer {
        id: saveStateTimer
        interval: 150
        repeat: false
        onTriggered: root._flushSaveState()
    }

    function saveState() {
        if (!root.stateLoaded) return;
        saveStateTimer.restart();
    }

    function _flushSaveState() {
        if (!root.stateLoaded) return;
        const payload = JSON.stringify({
            accentColor: root.savedAccentColor,
            darkTheme: root.darkTheme,
            liveFlipEnabled: root.liveFlipEnabled,
            autoHideTaskbar: root.autoHideTaskbar,
            taskbarPosition: root.taskbarPosition,
            touchscreenEnabled: root.touchscreenEnabled,
            touchKeyboardEnabled: root.touchKeyboardEnabled,
            autoPowerSwitch: root.autoPowerSwitch,
            nightLightEnabled: root.nightLightEnabled,
            nightLightTemp: root.nightLightTemp,
            hotspotAutoOff: root.hotspotAutoOff,
            iconMode: root.iconMode,
            shellOpacity: root.shellOpacity,
            desktopHomeEnabled: root.desktopHomeEnabled,
            wallpaperPath: root.wallpaperPath,
            avatarPath: root.avatarPath,
            startupSoundPath: root.startupSoundPath,
            defaultTerminal: root.defaultTerminal,
            defaultFileManager: root.defaultFileManager,
            wallpaperColor: root.wallpaperColor,
            wallpaperFit: root.wallpaperFit,
            wallpaperDim: root.wallpaperDim,
            weatherCity: root.weatherCity,
            quickNote: root.quickNote,
            hotspotSsid: root.hotspotSsid,
            hotspotPassword: root.hotspotPassword,
            pinnedApps: root.pinnedApps,
            tileOverrides: root.tileOverrides,
            startLayout: root.startLayout,
            appUsage: root.appUsage
        }, null, 2);
        const greeterPayload = JSON.stringify({
            accentColor: root.savedAccentColor,
            darkTheme: root.darkTheme,
            wallpaperColor: root.wallpaperColor,
            wallpaperFit: root.wallpaperFit,
            wallpaperDim: root.wallpaperDim,
            hasWallpaper: root.wallpaperPath.length > 0,
            hasAvatar: root.avatarPath.length > 0
        }, null, 2);
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$HOME/.config/quickshell/metro\" && umask 077 && TMP=\"$2.tmp.$$\" && printf '%s\n' \"$1\" > \"$TMP\" && chmod 600 \"$TMP\" && mv -f \"$TMP\" \"$2\"; " +
            "if [ -d /etc/greetd/metro-greeter/assets ] && [ -w /etc/greetd/metro-greeter/assets ]; then " +
            "  if [ -n \"$4\" ] && [ -r \"$4\" ]; then cp -f \"$4\" /etc/greetd/metro-greeter/assets/avatar && chmod 644 /etc/greetd/metro-greeter/assets/avatar || true; else rm -f /etc/greetd/metro-greeter/assets/avatar; fi; " +
            "  if [ -n \"$5\" ] && [ -r \"$5\" ]; then cp -f \"$5\" /etc/greetd/metro-greeter/assets/wallpaper && chmod 644 /etc/greetd/metro-greeter/assets/wallpaper || true; else rm -f /etc/greetd/metro-greeter/assets/wallpaper; fi; " +
            "fi; " +
            "if [ -w /etc/greetd/metro-greeter ]; then GTMP=\"/etc/greetd/metro-greeter/.theme.json.tmp.$$\"; printf '%s\n' \"$3\" > \"$GTMP\" && chmod 644 \"$GTMP\" && mv -f \"$GTMP\" /etc/greetd/metro-greeter/theme.json || true; " +
            "elif [ -w /etc/greetd/metro-greeter/theme.json ]; then printf '%s\n' \"$3\" > /etc/greetd/metro-greeter/theme.json || true; fi",
            "sh", payload, root.statePath, greeterPayload, root.avatarPath, root.wallpaperPath
        ]);
    }

    function toMonoHex(hex, clampForWhiteText) {
        const c = Qt.color(hex || "#333333");
        let y = Math.round((0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b) * 255);
        if (clampForWhiteText) {
            y = Math.max(30, Math.min(92, y));
        }
        const h = y.toString(16).padStart(2, "0");
        return "#" + h + h + h;
    }

    function syncHyprBorder() {
        const hex = root.monochromeMode
            ? (root.darkTheme ? "ffffff" : "111111")
            : root.savedAccentColor.replace("#", "");
        Quickshell.execDetached([
            "hyprctl", "eval",
            'hl.config({ general = { col = { active_border = "rgb(' + hex + ')" } } })'
        ]);
    }

    function setMonochromeMode(active, showFeedback) {
        const on = !!active;
        if (monochromeMode === on) return;
        monochromeMode = on;
        syncHyprBorder();
        if (showFeedback !== false) {
            showToast(on ? "Monochrome Mode ON" : "Monochrome Mode OFF");
        }
    }

    function toggleMonochrome() {
        setMonochromeMode(!monochromeMode, true);
    }

    function syncHyprTouchscreen() {
        const flag = root.touchscreenEnabled ? "true" : "false";
        Quickshell.execDetached([
            "hyprctl", "eval",
            'hl.device({ name = "elan-touchscreen", enabled = ' + flag + ' })'
        ]);
    }

    function setTouchscreenEnabled(enabled) {
        const next = !!enabled;
        if (touchscreenEnabled === next) {
            syncHyprTouchscreen();
            return;
        }
        touchscreenEnabled = next;
        if (!next) oskOpen = false;
        syncHyprTouchscreen();
        saveState();
        showToast(next ? "Touchscreen ON" : "Touchscreen OFF");
    }

    function setTouchKeyboardEnabled(enabled) {
        const next = !!enabled;
        if (touchKeyboardEnabled === next) return;
        touchKeyboardEnabled = next;
        if (!next) oskOpen = false;
        saveState();
        showToast(next ? "Touch Keyboard ON" : "Touch Keyboard OFF");
    }

    function toggleOsk() {
        if (oskOpen) {
            oskOpen = false;
        } else {
            openOsk();
        }
    }

    function openOsk() {
        if (screenLocked) return;
        closeAllFlyouts("");
        oskOpen = true;
    }

    function closeOsk() {
        oskOpen = false;
    }

    // === Night Light (hyprsunset — 0 MB RAM when OFF) ===
    Process {
        id: hyprsunsetProc
        command: ["hyprsunset", "-t", String(root.nightLightTemp)]
        running: root.nightLightEnabled
    }

    Timer {
        id: nightLightRestartTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root.nightLightEnabled && !hyprsunsetProc.running) {
                hyprsunsetProc.command = ["hyprsunset", "-t", String(root.nightLightTemp)];
                hyprsunsetProc.running = true;
            }
        }
    }

    function toggleNightLight() {
        nightLightEnabled = !nightLightEnabled;
        saveState();
        showToast(nightLightEnabled ? "Night Light ON" : "Night Light OFF");
    }

    function setNightLightTemp(tempK) {
        const clamped = Math.max(2500, Math.min(6000, Math.round(Number(tempK) || 4000)));
        nightLightTemp = clamped;
        nightLightEnabled = true;
        saveState();
        hyprsunsetProc.running = false;
        nightLightRestartTimer.restart();
        showToast("Night Light: " + clamped + "K");
    }

    function setHotspotAutoOff(enabled) {
        const next = !!enabled;
        if (hotspotAutoOff === next) return;
        hotspotAutoOff = next;
        saveState();
        showToast(next ? "Hotspot auto-off ON" : "Hotspot auto-off OFF");
        if (hotspotActive && !hotspotBusy) {
            restartHotspot();
        }
    }

    Process {
        id: hotspotKickProc
        property string targetMac: ""
        stderr: StdioCollector {
            onStreamFinished: {
                const err = (text || "").trim();
                if (err.length > 0) root.showToast("Kick failed: " + err);
            }
        }
        onExited: function(exitCode) {
            if (exitCode === 0) {
                root.showToast("Device disconnected");
            }
        }
    }

    function kickHotspotClient(mac) {
        const clean = String(mac || "").trim();
        if (!/^([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$/.test(clean)) return;
        hotspotKickProc.targetMac = clean;
        hotspotKickProc.command = ["bash", root.hotspotScript, "kick", clean];
        hotspotKickProc.running = false;
        hotspotKickProc.running = true;
    }

    function setAccent(hex) {
        savedAccentColor = hex;
        syncHyprBorder();
        saveState();
        showToast("Accent color updated");
    }

    function setDarkTheme(isDark) {
        darkTheme = isDark;
        if (monochromeMode) syncHyprBorder();
        saveState();
        showToast(isDark ? "Dark theme active" : "Light theme active");
    }

    function setLiveFlip(enabled) {
        liveFlipEnabled = enabled;
        saveState();
        showToast(enabled ? "Live Flip enabled" : "Static mode");
    }

    function setAutoHideTaskbar(enabled) {
        const next = !!enabled;
        if (autoHideTaskbar === next) return;
        autoHideTaskbar = next;
        saveState();
        showToast(next ? "Taskbar: Auto-hide" : "Taskbar: Always visible");
    }

    function setTaskbarPosition(pos) {
        const next = (pos === "left") ? "left" : "right";
        if (taskbarPosition === next) return;
        taskbarPosition = next;
        saveState();
        showToast(next === "left" ? "Taskbar: Left" : "Taskbar: Right");
    }

    function setDesktopHomeEnabled(enabled) {
        const next = !!enabled;
        if (desktopHomeEnabled === next) return;
        desktopHomeEnabled = next;
        saveState();
        showToast(next ? "Desktop Home ON" : "Desktop Home OFF");
    }

    function setAutoPowerSwitch(enabled) {
        const next = !!enabled;
        if (autoPowerSwitch === next) return;
        autoPowerSwitch = next;
        saveState();
        showToast(next ? "Auto AC/Battery power ON" : "Auto AC/Battery power OFF");
    }

    function setIconMode(mode) {
        const clean = (mode === "mono" || mode === "color") ? mode : "smart";
        iconMode = clean;
        saveState();
        const label = clean === "mono" ? "Monochrome Metro" : (clean === "color" ? "Full Color" : "Smart");
        showToast("App icons: " + label);
    }

    function setShellOpacity(val) {
        const clamped = Math.max(0.40, Math.min(1.0, Math.round((Number(val) || 1.0) * 100) / 100));
        if (Math.abs(shellOpacity - clamped) < 0.005) return;
        shellOpacity = clamped;
        saveState();
        showToast("Opacity: " + Math.round(clamped * 100) + "%");
    }

    function stepShellOpacity(delta) {
        setShellOpacity(shellOpacity + delta);
    }

    function setGameMode(active, restoreHypr) {
        const on = !!active;
        if (gameModeActive === on) return;
        const wasAnyMode = gameModeActive || zenModeActive || presentationModeActive;
        gameModeActive = on;
        const nowAnyMode = gameModeActive || zenModeActive || presentationModeActive;
        if (!wasAnyMode && nowAnyMode) {
            _preModeDnd = dndEnabled;
            dndEnabled = true;
        } else if (wasAnyMode && !nowAnyMode) {
            dndEnabled = _preModeDnd;
        }
        if (on) {
            Quickshell.execDetached([root.gpuGameModeScript, "on"]);
            showToast("Game Mode ON");
        } else {
            Quickshell.execDetached([root.gpuGameModeScript, "off"]);
            if (restoreHypr) {
                const gIn = zenModeActive ? "0" : "4";
                const gOut = zenModeActive ? "0" : "6";
                const bSz = zenModeActive ? "0" : "1";
                Quickshell.execDetached([
                    "hyprctl", "eval",
                    "if _G.metroExitGameMode then _G.metroExitGameMode() else " +
                    "hl.config({ animations = { enabled = true }, general = { gaps_in = " + gIn + ", gaps_out = " + gOut + ", border_size = " + bSz + " } }) end"
                ]);
            }
            showToast("Game Mode OFF");
        }
    }

    function setZenMode(active) {
        const on = !!active;
        if (zenModeActive === on) return;
        const wasAnyMode = gameModeActive || zenModeActive || presentationModeActive;
        zenModeActive = on;
        const nowAnyMode = gameModeActive || zenModeActive || presentationModeActive;
        if (!wasAnyMode && nowAnyMode) {
            _preModeDnd = dndEnabled;
            dndEnabled = true;
        } else if (wasAnyMode && !nowAnyMode) {
            dndEnabled = _preModeDnd;
        }
        showToast(on ? "Zen Mode ON" : "Zen Mode OFF");
    }

    function setPresentationMode(active) {
        const on = !!active;
        if (presentationModeActive === on) return;
        const wasAnyMode = gameModeActive || zenModeActive || presentationModeActive;
        presentationModeActive = on;
        const nowAnyMode = gameModeActive || zenModeActive || presentationModeActive;
        if (!wasAnyMode && nowAnyMode) {
            _preModeDnd = dndEnabled;
            dndEnabled = true;
        } else if (wasAnyMode && !nowAnyMode) {
            dndEnabled = _preModeDnd;
        }
        showToast(on ? "Presentation Mode ON" : "Presentation Mode OFF");
    }

    function togglePresentationMode() {
        setPresentationMode(!presentationModeActive);
    }

    function setWallpaper(path) {
        const clean = (path || "").trim();
        wallpaperPath = clean;
        saveState();
        if (clean.length > 0) {
            const parts = clean.split("/");
            showToast("Wallpaper: " + parts[parts.length - 1]);
        } else {
            showToast("Background: " + wallpaperColor);
        }
    }

    function setWallpaperColor(hex) {
        const clean = (hex || "").trim();
        if (!/^#[0-9a-fA-F]{6}$/.test(clean)) {
            showToast("Invalid hex color");
            return;
        }
        wallpaperPath = "";
        wallpaperColor = clean.toLowerCase();
        saveState();
        showToast(wallpaperColor === "#000000" ? "Background: Pure Black" : ("Background: " + wallpaperColor));
    }

    function setWallpaperFit(fit) {
        wallpaperFit = (fit === "contain") ? "contain" : "cover";
        saveState();
        showToast(wallpaperFit === "contain" ? "Wallpaper fit: Contain" : "Wallpaper fit: Fill");
    }

    function setWallpaperDim(dim) {
        wallpaperDim = Math.max(0.0, Math.min(0.75, Number(dim) || 0.0));
        saveState();
    }

    function pickWallpaper() {
        closeStart();
        closeAllFlyouts("");
        Quickshell.execDetached([root.metroCoreBin, "wallpaper-helper", "pick"]);
    }

    function setAvatar(path) {
        const clean = (path || "").trim();
        avatarPath = clean;
        saveState();
        showToast(clean.length > 0 ? "Profile photo updated" : "Profile photo reset");
    }

    function openFolder(dirPath, label) {
        const clean = (dirPath || "").trim();
        if (!clean) return;
        const fm = (defaultFileManager || "dolphin").trim();
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$1\" && (xdg-open \"$1\" >/dev/null 2>&1 || \"$2\" \"$1\" >/dev/null 2>&1) &",
            "sh", clean, fm
        ]);
        if (label) showToast("Opening " + label);
    }

    function launchTerminal(extraArgs, label) {
        const term = (defaultTerminal || "alacritty").trim();
        const extra = Array.isArray(extraArgs) ? extraArgs : [];
        let cmd = [term];
        if (extra.length > 0) {
            if (term === "wezterm") {
                cmd = ["wezterm", "start", "--"].concat(extra);
            } else {
                cmd = [term, "-e"].concat(extra);
            }
        }
        launchCommand(cmd, label || term);
    }

    function pickAvatar() {
        closeStart();
        closeAllFlyouts("");
        Quickshell.execDetached([root.metroCoreBin, "wallpaper-helper", "pick-avatar"]);
    }

    function openAvatarCrop(path) {
        const clean = (path || "").trim();
        if (!clean) return;
        closeStart();
        closeAllFlyouts("avatarcrop");
        avatarCropSource = clean;
        avatarCropOpen = true;
    }

    function closeAvatarCrop() {
        avatarCropOpen = false;
    }

    function setStartupSound(path) {
        const clean = (path || "").trim();
        startupSoundPath = clean;
        saveState();
        showToast(clean.length > 0 ? "Startup sound updated" : "Startup sound off");
    }

    function pickStartupSound() {
        closeStart();
        closeAllFlyouts("");
        Quickshell.execDetached([
            "sh", "-c",
            "DIR=\"$HOME/Music\"; [ -d \"$DIR\" ] || DIR=\"$HOME/Downloads\"; [ -d \"$DIR\" ] || DIR=\"$HOME\"; " +
            "if command -v kdialog >/dev/null 2>&1; then " +
            "  PICK=$(kdialog --title 'Choose Startup Sound' --getopenfilename \"$DIR\" 'Audio (*.wav *.ogg *.mp3 *.flac *.m4a *.opus)' 2>/dev/null || true); " +
            "elif command -v zenity >/dev/null 2>&1; then " +
            "  PICK=$(zenity --file-selection --title='Choose Startup Sound' --filename=\"$DIR/\" --file-filter='Audio | *.wav *.ogg *.mp3 *.flac *.m4a *.opus' 2>/dev/null || true); " +
            "fi; " +
            "[ -n \"$PICK\" ] && [ -f \"$PICK\" ] && qs ipc -c metro call metro setStartupSound \"$PICK\""
        ]);
    }

    function playStartupSound(forceTest) {
        const p = (startupSoundPath || "").trim();
        if (!p) return;
        if (!forceTest && dndEnabled) return;
        if (forceTest) {
            Quickshell.execDetached([
                "sh", "-c",
                "[ -f \"$1\" ] || exit 0; pkill -f '^ffplay -nodisp -autoexit' 2>/dev/null || true; " +
                "exec ffplay -nodisp -autoexit -loglevel quiet \"$1\"",
                "sh", p
            ]);
            return;
        }
        // Play exactly once per Hyprland login session (never replays on QML hot-reload)
        Quickshell.execDetached([
            "sh", "-c",
            "[ -f \"$1\" ] || exit 0; " +
            "MARK=\"${XDG_RUNTIME_DIR:-/tmp}/metro-startup-sound-${HYPRLAND_INSTANCE_SIGNATURE:-session}\"; " +
            "[ -f \"$MARK\" ] && exit 0; " +
            "touch \"$MARK\" 2>/dev/null || true; " +
            "exec ffplay -nodisp -autoexit -loglevel quiet \"$1\"",
            "sh", p
        ]);
    }

    function setWeatherCity(city) {
        const clean = (city || "").trim();
        weatherCity = clean;
        saveState();
        showToast(clean.length > 0 ? ("Weather city: " + clean) : "Weather location: Auto");
    }

    function setHotspotConfig(ssid, password) {
        const cleanSsid = (ssid || "").trim();
        if (cleanSsid.length > 0) hotspotSsid = cleanSsid;
        if (password && password.length >= 8) hotspotPassword = password;
        saveState();
        showToast("Hotspot settings saved");
    }

    function showToast(msg) {
        toastText = msg;
        toastVisible = true;
        toastTimer.restart();
    }

    property double lastStartOpenedMs: 0

    function toggleStart() {
        if (screenLocked) return;
        closeAllFlyouts("");
        if (overlayOpen) {
            closeStart();
        } else {
            searchQuery = "";
            searchOpen = false;
            activeTab = "start";
            lastStartOpenedMs = Date.now();
            overlayOpen = true;
        }
    }

    function openStart() {
        if (screenLocked) return;
        closeAllFlyouts("");
        searchQuery = "";
        searchOpen = false;
        activeTab = "start";
        lastStartOpenedMs = Date.now();
        overlayOpen = true;
    }

    function closeStart() {
        searchQuery = "";
        searchOpen = false;
        startEditMode = false;
        editingTileSlot = "";
        editingTileTitle = "";
        overlayOpen = false;
    }

    // === Start Screen Live Tile Layout (Reorder & Resize 1x1 / 2x1) ===
    function defaultStartLayout() {
        return {
            group1: [
                { id: "tile_clock",     span: 2 },
                { id: "tile_ram",       span: 1 },
                { id: "tile_cpu",       span: 1 },
                { id: "slot_alacritty", span: 1 },
                { id: "slot_dolphin",   span: 1 },
                { id: "slot_firefox",   span: 1 },
                { id: "slot_cachy",     span: 1 }
            ],
            group2: [
                { id: "tile_weather",   span: 2 },
                { id: "tile_music",     span: 2 },
                { id: "tile_disk",      span: 1 },
                { id: "tile_small4",    span: 1 },
                { id: "slot_discord",   span: 1 },
                { id: "slot_octopi",    span: 1 }
            ]
        };
    }

    function _normalizeStartLayout(raw) {
        const def = defaultStartLayout();
        if (!raw || typeof raw !== "object") return def;
        const known = {};
        for (let i = 0; i < def.group1.length; i++) known[def.group1[i].id] = { grp: "group1", span: def.group1[i].span };
        for (let i = 0; i < def.group2.length; i++) known[def.group2[i].id] = { grp: "group2", span: def.group2[i].span };

        const seen = {};
        const g1 = [];
        const g2 = [];
        function collect(arr, dest) {
            if (!Array.isArray(arr)) return;
            for (let i = 0; i < arr.length; i++) {
                const it = arr[i];
                if (!it || typeof it.id !== "string") continue;
                // Migrate legacy combined tile_monitor -> split tile_ram + tile_cpu
                if (it.id === "tile_monitor") {
                    if (!seen["tile_ram"]) { seen["tile_ram"] = true; dest.push({ id: "tile_ram", span: 1 }); }
                    if (!seen["tile_cpu"]) { seen["tile_cpu"] = true; dest.push({ id: "tile_cpu", span: 1 }); }
                    continue;
                }
                if (!known[it.id] || seen[it.id]) continue;
                seen[it.id] = true;
                const sp = (it.span === 2) ? 2 : 1;
                dest.push({ id: it.id, span: sp });
            }
        }
        collect(raw.group1, g1);
        collect(raw.group2, g2);

        for (let i = 0; i < def.group1.length; i++) {
            const d = def.group1[i];
            if (!seen[d.id]) { seen[d.id] = true; g1.push({ id: d.id, span: d.span }); }
        }
        for (let i = 0; i < def.group2.length; i++) {
            const d = def.group2[i];
            if (!seen[d.id]) { seen[d.id] = true; g2.push({ id: d.id, span: d.span }); }
        }
        return { group1: g1, group2: g2 };
    }

    readonly property var effectiveStartLayout: _normalizeStartLayout(startLayout)

    function getStartTileSpan(tileId) {
        const lay = effectiveStartLayout;
        for (let i = 0; i < lay.group1.length; i++) {
            if (lay.group1[i].id === tileId) return lay.group1[i].span;
        }
        for (let i = 0; i < lay.group2.length; i++) {
            if (lay.group2[i].id === tileId) return lay.group2[i].span;
        }
        return 1;
    }

    function _cloneStartLayout() {
        const lay = effectiveStartLayout;
        return {
            group1: lay.group1.map(function(x) { return { id: x.id, span: x.span }; }),
            group2: lay.group2.map(function(x) { return { id: x.id, span: x.span }; })
        };
    }

    function moveStartTile(tileId, delta) {
        if (!tileId || !delta) return;
        const next = _cloneStartLayout();
        const lists = [next.group1, next.group2];
        for (let li = 0; li < lists.length; li++) {
            const arr = lists[li];
            for (let i = 0; i < arr.length; i++) {
                if (arr[i].id === tileId) {
                    const target = i + delta;
                    if (target < 0 || target >= arr.length) return;
                    const tmp = arr[i];
                    arr[i] = arr[target];
                    arr[target] = tmp;
                    startLayout = next;
                    saveState();
                    return;
                }
            }
        }
    }

    function swapStartTileGroup(tileId) {
        if (!tileId) return;
        const next = _cloneStartLayout();
        for (let i = 0; i < next.group1.length; i++) {
            if (next.group1[i].id === tileId) {
                const item = next.group1.splice(i, 1)[0];
                next.group2.push(item);
                startLayout = next;
                saveState();
                return;
            }
        }
        for (let i = 0; i < next.group2.length; i++) {
            if (next.group2[i].id === tileId) {
                const item = next.group2.splice(i, 1)[0];
                next.group1.push(item);
                startLayout = next;
                saveState();
                return;
            }
        }
    }

    function setStartTileSpan(tileId, span) {
        if (!tileId) return;
        const s = (span === 2) ? 2 : 1;
        const next = _cloneStartLayout();
        const lists = [next.group1, next.group2];
        for (let li = 0; li < lists.length; li++) {
            const arr = lists[li];
            for (let i = 0; i < arr.length; i++) {
                if (arr[i].id === tileId) {
                    if (arr[i].span === s) return;
                    arr[i].span = s;
                    startLayout = next;
                    saveState();
                    return;
                }
            }
        }
    }

    function resetStartLayout() {
        startLayout = null;
        saveState();
        showToast("Start layout reset");
    }

    function openTileEditor(slotId, currentTitle) {
        editingTileSlot = slotId;
        editingTileTitle = currentTitle || slotId;
    }

    function closeTileEditor() {
        editingTileSlot = "";
        editingTileTitle = "";
    }

    function resolveTileColor(slotId, fallbackColor) {
        const ov = tileOverrides ? tileOverrides[slotId] : null;
        let isAccentHero = false;
        let resolved = fallbackColor;
        if (ov && ov.colorKey) {
            if (ov.colorKey === "accent") {
                isAccentHero = true;
                resolved = root.hiAccent;
            } else {
                for (let i = 0; i < tileColorPalette.length; i++) {
                    if (tileColorPalette[i].key === ov.colorKey && tileColorPalette[i].hex) {
                        resolved = tileColorPalette[i].hex;
                        break;
                    }
                }
            }
        } else if (fallbackColor !== undefined && fallbackColor !== null) {
            const fbStr = String(fallbackColor).toLowerCase();
            if (fbStr === root.hiAccent.toLowerCase()) {
                isAccentHero = true;
            }
        }
        if (!root.monochromeMode) return resolved;
        if (isAccentHero) return root.hiAccent;
        return root.toMonoHex(resolved, true);
    }

    function setTileApp(slotId, entry) {
        if (!slotId || !entry) return;
        const next = Object.assign({}, tileOverrides || {});
        const prev = next[slotId] || {};
        next[slotId] = {
            desktopId: entry.id || "",
            name: entry.name || "",
            icon: entry.icon || "",
            colorKey: prev.colorKey || ""
        };
        tileOverrides = next;
        saveState();
        editingTileTitle = entry.name || slotId;
        showToast("Tile changed to " + entry.name);
        closeTileEditor();
    }

    function setTileColor(slotId, colorKey) {
        if (!slotId) return;
        const next = Object.assign({}, tileOverrides || {});
        const prev = next[slotId] || {};
        next[slotId] = {
            desktopId: prev.desktopId || "",
            name: prev.name || "",
            icon: prev.icon || "",
            colorKey: colorKey || ""
        };
        tileOverrides = next;
        saveState();
    }

    function resetTileSlot(slotId) {
        if (!slotId || !tileOverrides) return;
        const next = {};
        const keys = Object.keys(tileOverrides);
        for (let i = 0; i < keys.length; i++) {
            if (keys[i] !== slotId) {
                next[keys[i]] = tileOverrides[keys[i]];
            }
        }
        tileOverrides = next;
        saveState();
        closeTileEditor();
        showToast("Tile reset to default");
    }

    function launchTileAppByName(queryName, fallbackCmd, fallbackLabel) {
        const rawEntries = DesktopEntries.applications.values;
        const q = (queryName || "").toLowerCase();
        if (rawEntries && q.length > 0) {
            for (let i = 0; i < rawEntries.length; i++) {
                const e = rawEntries[i];
                if (!e || e.noDisplay) continue;
                const eid = (e.id || "").toLowerCase();
                const ename = (e.name || "").toLowerCase();
                if (eid === q || eid === (q + ".desktop") || ename === q) {
                    launchEntry(e);
                    return;
                }
            }
        }
        launchCommand(fallbackCmd, fallbackLabel || queryName);
    }

    function launchTileOverride(ov) {
        if (!ov) return;
        const rawEntries = DesktopEntries.applications.values;
        if (rawEntries) {
            for (let i = 0; i < rawEntries.length; i++) {
                const e = rawEntries[i];
                if (!e) continue;
                if ((ov.desktopId && e.id === ov.desktopId) ||
                    (ov.name && e.name && e.name.toLowerCase() === ov.name.toLowerCase())) {
                    launchEntry(e);
                    return;
                }
            }
        }
        if (ov.icon) {
            launchCommand([ov.icon], ov.name || ov.icon);
        }
    }

    function toggleWifi() {
        if (wifiOpen) {
            wifiOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("wifi");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("wifi");
            wifiOpen = true;
        }
    }

    function closeWifi() {
        wifiOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function toggleBluetooth() {
        if (bluetoothOpen) {
            bluetoothOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("bluetooth");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("bluetooth");
            bluetoothOpen = true;
        }
    }

    function closeBluetooth() {
        bluetoothOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function toggleHotspotPanel() {
        if (hotspotOpen) {
            hotspotOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("hotspot");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("hotspot");
            hotspotOpen = true;
        }
    }

    function closeHotspotPanel() {
        hotspotOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function toggleClipboard() {
        if (clipboardOpen && clipboardTab === "clipboard") {
            clipboardOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("clipboard");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("clipboard");
            clipboardTab = "clipboard";
            clipboardOpen = true;
        }
    }

    function toggleEmoji() {
        if (clipboardOpen && clipboardTab === "emoji") {
            clipboardOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("clipboard");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("clipboard");
            clipboardTab = "emoji";
            clipboardOpen = true;
        }
    }

    function closeClipboard() {
        clipboardOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function toggleNotes() {
        if (notesOpen) {
            notesOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("notes");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("notes");
            notesOpen = true;
        }
    }

    function closeNotes() {
        notesOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function openTranslate(srcText, targetLang) {
        closeStart();
        closeAllFlyouts("translate");
        translateSource = String(srcText || "");
        translateTarget = String(targetLang || "auto");
        translateAnchored = false;
        translateX = 0;
        translateY = 0;
        translateW = 0;
        translateH = 0;
        translateOpen = true;
        translateBump = translateBump + 1;
    }

    function openTranslateAt(srcText, x, y, w, h) {
        closeStart();
        closeAllFlyouts("translate");
        translateSource = String(srcText || "");
        translateTarget = "auto";
        translateAnchored = true;
        translateX = Math.max(0, Math.round(Number(x) || 0));
        translateY = Math.max(0, Math.round(Number(y) || 0));
        translateW = Math.max(120, Math.round(Number(w) || 320));
        translateH = Math.max(40, Math.round(Number(h) || 80));
        translateOpen = true;
        translateBump = translateBump + 1;
    }

    function closeTranslate() {
        translateOpen = false;
    }

    function openQrScan(imgPath, deleteAfter) {
        closeStart();
        closeAllFlyouts("qrscan");
        qrScanPath = String(imgPath || "");
        qrScanDelete = !!deleteAfter;
        qrScanAnchored = false;
        qrScanX = 0;
        qrScanY = 0;
        qrScanOpen = qrScanPath.length > 0;
        qrScanBump = qrScanBump + 1;
    }

    function openQrScanAt(imgPath, deleteAfter, x, y) {
        closeStart();
        closeAllFlyouts("qrscan");
        qrScanPath = String(imgPath || "");
        qrScanDelete = !!deleteAfter;
        qrScanAnchored = true;
        qrScanX = Math.max(0, Math.round(Number(x) || 0));
        qrScanY = Math.max(0, Math.round(Number(y) || 0));
        qrScanOpen = qrScanPath.length > 0;
        qrScanBump = qrScanBump + 1;
    }

    function closeQrScan() {
        qrScanOpen = false;
        qrScanPath = "";
    }

    function toggleConnect() {
        if (connectOpen) {
            connectOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("connect");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("connect");
            connectOpen = true;
        }
    }

    function closeConnect() {
        connectOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function refreshCompanionStatus() {
        if (companionStatusProc.running) return;
        companionStatusProc.running = true;
    }

    Process {
        id: companionStatusProc
        command: [root.metroCoreBin, "companion", "--info"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text.trim() || "{}");
                    root.companionRunning = !!d.running;
                } catch (e) {}
            }
        }
    }

    function toggleAudio() {
        if (audioOpen) {
            audioOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("audio");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("audio");
            audioOpen = true;
        }
    }

    function closeAudio() {
        audioOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function toggleActionCenter() {
        if (actionCenterOpen) {
            actionCenterOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("actioncenter");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("actioncenter");
            actionCenterOpen = true;
        }
    }

    function closeActionCenter() {
        actionCenterOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function toggleNotifications() {
        if (notificationsOpen) {
            notificationsOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("notifications");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("notifications");
            unreadNotifCount = 0;
            notificationsOpen = true;
        }
    }

    function closeNotifications() {
        notificationsOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function togglePorts() {
        if (portsOpen) {
            portsOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("ports");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("ports");
            portsOpen = true;
        }
    }

    function closePorts() {
        portsOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function refreshPortCount() {
        if (!portsCountProc.running) portsCountProc.running = true;
    }

    Timer {
        interval: 8000
        running: root.actionCenterOpen && !root.portsOpen && !root.screenLocked
        repeat: true
        onTriggered: {
            if (!portsCountProc.running) portsCountProc.running = true;
        }
    }

    Process {
        id: portsCountProc
        command: [root.metroCoreBin, "ports-helper", "count"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (typeof parsed.devCount === "number") {
                        root.activeDevPortCount = parsed.devCount;
                    }
                } catch (e) {}
            }
        }
    }

    function toggleTray(yPos) {
        if (trayOpen) {
            trayOpen = false;
            trayMenuItem = null;
        } else {
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("tray");
            trayMenuItem = null;
            if (typeof yPos === "number" && yPos > 0) trayMenuY = yPos;
            trayOpen = true;
        }
    }

    function toggleDisplay() {
        if (screenLocked) return;
        if (displayOpen) {
            displayOpen = false;
            clearFlyoutHistory();
        } else {
            recordFlyoutNav("display");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("display");
            displayOpen = true;
        }
    }

    function openDisplaySwitcher() {
        if (screenLocked) return;
        if (!displayOpen) {
            recordFlyoutNav("display");
            armFlyoutGuard();
            closeStart();
            closeAllFlyouts("display");
            displayOpen = true;
        }
    }

    function closeDisplay() {
        displayOpen = false;
        if (!rightFlyoutOpen) clearFlyoutHistory();
    }

    function closeTray() {
        trayOpen = false;
        trayMenuItem = null;
    }

    function openTrayMenu(item, yPos) {
        if (!item) return;
        armFlyoutGuard();
        tooltipVisible = false;
        trayOpen = true;
        trayMenuY = yPos || 800;
        trayMenuItem = item;
    }

    function closeTrayMenu() {
        trayMenuItem = null;
    }

    function toggleDnd() {
        dndEnabled = !dndEnabled;
        if (gameModeActive || zenModeActive || presentationModeActive) {
            _preModeDnd = dndEnabled;
        }
        showToast(dndEnabled ? "Quiet hours ON" : "Quiet hours OFF");
    }

    function pushNotificationHistory(entry, silentReplay) {
        const combined = [entry].concat(notificationHistory || []);
        const next = combined.slice(0, 30);
        for (let i = 30; i < combined.length; i++) {
            const old = combined[i];
            if (old && old.alive && old.notif) {
                try { old.notif.dismiss(); } catch (e) {}
            }
        }
        notificationHistory = next;
        if (!silentReplay && !notificationsOpen) {
            unreadNotifCount = unreadNotifCount + 1;
        }
    }

    function markNotificationClosed(uid) {
        const list = notificationHistory || [];
        let changed = false;
        const next = [];
        for (let i = 0; i < list.length; i++) {
            const it = list[i];
            if (it && it.uid === uid && it.alive) {
                changed = true;
                next.push(Object.assign({}, it, {
                    alive: false,
                    notif: null,
                    defaultAction: null,
                    extraActions: []
                }));
            } else {
                next.push(it);
            }
        }
        if (changed) {
            notificationHistory = next;
        }
    }

    function dismissNotificationHistory(uid) {
        const list = notificationHistory || [];
        const next = [];
        for (let i = 0; i < list.length; i++) {
            const item = list[i];
            if (item && item.uid === uid) {
                if (item.alive && item.notif) {
                    try { item.notif.dismiss(); } catch (e) {}
                }
            } else {
                next.push(item);
            }
        }
        notificationHistory = next;
        if (notificationHistory.length === 0) {
            unreadNotifCount = 0;
        }
    }

    function clearNotificationHistory() {
        const list = notificationHistory || [];
        for (let i = 0; i < list.length; i++) {
            const item = list[i];
            if (item && item.alive && item.notif) {
                try { item.notif.dismiss(); } catch (e) {}
            }
        }
        notificationHistory = [];
        unreadNotifCount = 0;
    }

    function isPassiveNotifAction(actionId, label) {
        const s = ((actionId || "") + " " + (label || "")).toLowerCase();
        return /\b(dismiss|close|ignore|cancel|reject|decline|mute|delete|mark.?as.?read|mark.?read)\b/.test(s);
    }

    function activateNotification(entry, actionId, fromPopup) {
        if (!entry) return;
        let invokedNative = false;
        let skipFocus = false;

        if (actionId && actionId.length > 0) {
            const extras = entry.extraActions || [];
            for (let i = 0; i < extras.length; i++) {
                const a = extras[i];
                if (a && a.id === actionId) {
                    skipFocus = isPassiveNotifAction(a.id, a.text);
                    if (entry.alive && a.actionObj) {
                        try {
                            a.actionObj.invoke();
                            invokedNative = true;
                        } catch (e) {}
                    }
                    break;
                }
            }
            if (skipFocus) {
                return;
            }
        } else if (entry.alive && entry.defaultAction) {
            try {
                entry.defaultAction.invoke();
                invokedNative = true;
            } catch (e) {}
        }

        if (!fromPopup) {
            closeNotifications();
        }
        if (invokedNative) {
            closeStart();
            closeAllFlyouts("");
        }

        notifFocusProc.running = false;
        notifFocusProc.fallbackToPanel = !!fromPopup && !invokedNative;
        notifFocusProc.triggeredNativeAction = invokedNative;
        notifFocusProc.command = [
            root.metroCoreBin,
            "notif-focus",
            "--app", String(entry.appName || ""),
            "--desktop", String(entry.desktopEntry || ""),
            "--window", String(entry.windowAddr || ""),
            "--pid", String(entry.senderPid || "0"),
            "--summary", String(entry.summary || ""),
            "--body", String(entry.body || "")
        ];
        notifFocusProc.running = true;
    }

    Process {
        id: notifFocusProc
        property bool fallbackToPanel: false
        property bool triggeredNativeAction: false
        stdout: StdioCollector {
            onStreamFinished: {
                let res = {};
                try {
                    res = JSON.parse(text.trim() || "{}");
                } catch (e) {}
                if (res.action === "focused") {
                    root.closeStart();
                    root.closeAllFlyouts("");
                } else if (res.action === "kdeconnect" && !notifFocusProc.triggeredNativeAction) {
                    if (!root.connectOpen) root.toggleConnect();
                } else if (notifFocusProc.fallbackToPanel && !notifFocusProc.triggeredNativeAction) {
                    if (!root.notificationsOpen) root.toggleNotifications();
                }
            }
        }
    }

    function openSnipFreeze(path, mode) {
        closeStart();
        closeAllFlyouts("");
        if (scrollCaptureOpen) closeScrollCapture();
        if (screenshotEditorOpen) closeScreenshotEditor();
        const prev = snipFreezePath;
        if (prev && prev.length > 0 && prev !== path) {
            Quickshell.execDetached(["rm", "-f", prev]);
        }
        snipFreezeMode = mode || "area";
        snipFreezePath = path || "";
        snipFreezeOpen = snipFreezePath.length > 0;
    }

    function closeSnipFreeze() {
        snipFreezeOpen = false;
        snipFreezePath = "";
        snipFreezeMode = "screenshot";
    }

    function openScreenshotEditor(filePath) {
        closeStart();
        closeAllFlyouts("");
        screenshotEditorPath = filePath || "";
        screenshotEditorOpen = screenshotEditorPath.length > 0;
    }

    function closeScreenshotEditor(keepTemp) {
        const p = screenshotEditorPath;
        screenshotEditorOpen = false;
        screenshotEditorPath = "";
        if (!keepTemp && p && p.indexOf("/tmp/metro-edit-") === 0) {
            Quickshell.execDetached(["rm", "-f", p]);
        }
    }

    function startScrollCapture(x, y, w, h) {
        closeStart();
        closeAllFlyouts("");
        scrollX = Math.max(0, Math.round(x));
        scrollY = Math.max(0, Math.round(y));
        scrollW = Math.max(20, Math.round(w));
        scrollH = Math.max(20, Math.round(h));
        scrollCaptureOpen = true;
    }

    function closeScrollCapture() {
        scrollCaptureOpen = false;
    }

    function openSecurityModal(tab) {
        const wasOpen = securityModalOpen;
        closeStart();
        closeAllFlyouts("");
        securityModalTab = (tab === "password") ? "password" : "fingerprint";
        securityModalOpen = true;
        securityModalBump = securityModalBump + 1;
        if (wasOpen) {
            Quickshell.execDetached([
                "hyprctl", "dispatch",
                'hl.dsp.focus({ window = "title:^Metro Security$" })'
            ]);
        }
    }

    function closeSecurityModal() {
        securityModalOpen = false;
    }

    function openLyrics() {
        closeStart();
        closeAllFlyouts("");
        lyricsOpen = true;
    }

    function closeLyrics() {
        lyricsOpen = false;
    }

    function toggleLyrics() {
        if (lyricsOpen) {
            closeLyrics();
        } else {
            openLyrics();
        }
    }

    function toggleKeybinds() {
        if (screenLocked) return;
        if (keybindsOpen) {
            keybindsOpen = false;
        } else {
            closeStart();
            closeAllFlyouts("keybinds");
            keybindsOpen = true;
        }
    }

    function closeKeybinds() {
        keybindsOpen = false;
    }

    function togglePowerMenu() {
        if (screenLocked) return;
        if (powerMenuOpen) {
            powerMenuOpen = false;
        } else {
            closeStart();
            closeAllFlyouts("powermenu");
            keybindsOpen = false;
            powerMenuOpen = true;
        }
    }

    function closePowerMenu() {
        powerMenuOpen = false;
    }

    function toggleCacheCleaner() {
        if (screenLocked) return;
        if (cacheCleanerOpen) {
            cacheCleanerOpen = false;
        } else {
            closeStart();
            closeAllFlyouts("cachecleaner");
            cacheCleanerOpen = true;
        }
    }

    function closeCacheCleaner() {
        cacheCleanerOpen = false;
    }

    function toggleSnapLayout() {
        if (screenLocked) return;
        if (snapLayoutOpen) {
            snapLayoutOpen = false;
        } else {
            closeStart();
            closeAllFlyouts("snaplayout");
            snapLayoutOpen = true;
        }
    }

    function closeSnapLayout() {
        snapLayoutOpen = false;
    }

    function toggleFileShare() {
        if (screenLocked) return;
        if (fileShareOpen) {
            fileShareOpen = false;
        } else {
            closeStart();
            closeAllFlyouts("fileshare");
            fileShareOpen = true;
        }
    }

    function closeFileShare() {
        fileShareOpen = false;
    }

    function setRecording(val) {
        isRecording = !!val;
    }

    function setRemoteState(screenOn, camOn) {
        remoteScreenActive = !!screenOn;
        cameraLiveActive = !!camOn;
    }

    function lockScreen() {
        closeStart();
        closeAllFlyouts("");
        lyricsOpen = false;
        keybindsOpen = false;
        powerMenuOpen = false;
        cacheCleanerOpen = false;
        snapLayoutOpen = false;
        fileShareOpen = false;
        scrollCaptureOpen = false;
        securityModalOpen = false;
        avatarCropOpen = false;
        oskOpen = false;
        altTabOpen = false;
        startEditMode = false;
        screenLocked = true;
    }

    function unlockScreen() {
        screenLocked = false;
    }

    function openSearch(initialChar) {
        if (screenLocked) return;
        closeAllFlyouts("");
        activeTab = "start";
        lastStartOpenedMs = Date.now();
        overlayOpen = true;
        searchOpen = true;
        if (initialChar !== undefined && initialChar !== "") {
            searchQuery = initialChar;
        }
    }

    function openTheme() {
        if (screenLocked) return;
        closeAllFlyouts("");
        activeTab = "system";
        lastStartOpenedMs = Date.now();
        overlayOpen = true;
        searchOpen = false;
        searchQuery = "";
    }

    function usageKeyFor(entry) {
        if (!entry) return "";
        return normalizeAppKey(entry.id || entry.name || "");
    }

    function getAppUsage(entry) {
        const k = usageKeyFor(entry);
        if (!k || !appUsage) return 0;
        return Number(appUsage[k]) || 0;
    }

    function recordAppUsage(rawKey) {
        const k = normalizeAppKey(rawKey);
        if (!k) return;
        const next = Object.assign({}, appUsage || {});
        next[k] = (Number(next[k]) || 0) + 1;
        appUsage = next;
        saveState();
    }

    function launchCommand(cmdArray, label) {
        if (label) showToast("Opening " + label + "...");
        if (cmdArray && cmdArray.length > 0) {
            recordAppUsage(cmdArray[0]);
        }
        closeStart();
        Quickshell.execDetached([root.emptyWsScript].concat(cmdArray));
    }

    function launchEntry(entry) {
        if (!entry) return;
        showToast("Opening " + entry.name + "...");
        recordAppUsage(entry.id || entry.name);
        closeStart();
        if (entry.command && entry.command.length > 0) {
            const cmd = entry.runInTerminal
                ? ["alacritty", "-e"].concat(entry.command)
                : entry.command;
            Quickshell.execDetached([root.emptyWsScript].concat(cmd));
            return;
        }
        root._pendingEntry = entry;
        ensureEmptyForEntry.running = true;
    }

    function checkHotspot() {
        if (!hotspotCheckProc.running) hotspotCheckProc.running = true;
    }

    function restartHotspot() {
        if (hotspotBusy) return;
        if (!hotspotActive) {
            toggleHotspot();
            return;
        }
        hotspotBusy = true;
        hotspotProc.restartAfterStop = true;
        hotspotProc.isStarting = false;
        hotspotProc.errOut = "";
        hotspotProc.command = ["bash", root.hotspotScript, "stop"];
        hotspotProc.running = true;
    }

    function toggleHotspot() {
        if (hotspotBusy) return;
        if (hotspotActive) {
            hotspotBusy = true;
            showToast("Stopping hotspot...");
            hotspotProc.restartAfterStop = false;
            hotspotProc.isStarting = false;
            hotspotProc.errOut = "";
            hotspotProc.command = ["bash", root.hotspotScript, "stop"];
            hotspotProc.running = true;
            return;
        }
        const ssid = (hotspotSsid || "").trim();
        const pass = hotspotPassword || "";
        if (ssid.length === 0 || pass.length < 8) {
            showToast("Hotspot: SSID required & pass min 8 chars");
            return;
        }
        hotspotBusy = true;
        showToast("Starting hotspot " + ssid + "...");
        hotspotProc.restartAfterStop = false;
        hotspotProc.isStarting = true;
        hotspotProc.errOut = "";
        hotspotProc.command = ["bash", root.hotspotScript, "start", ssid, pass, root.hotspotAutoOff ? "1" : "0"];
        hotspotProc.running = true;
    }

    Process {
        id: hotspotCheckProc
        command: ["bash", root.hotspotScript, "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.hotspotActive = text.trim() === "active";
            }
        }
    }

    Process {
        id: hotspotProc
        property bool isStarting: false
        property bool restartAfterStop: false
        property string errOut: ""
        stdout: StdioCollector {}
        stderr: StdioCollector {
            onStreamFinished: hotspotProc.errOut = text.trim()
        }
        onExited: function(exitCode) {
            root.hotspotBusy = false;
            if (isStarting) {
                if (exitCode === 0) {
                    root.hotspotActive = true;
                    root.showToast("Hotspot ON: " + root.hotspotSsid);
                } else {
                    const msg = hotspotProc.errOut.length > 0 ? hotspotProc.errOut : "Failed to start hotspot";
                    root.showToast("Hotspot failed: " + msg);
                }
            } else {
                if (exitCode === 0) {
                    root.hotspotActive = false;
                    if (hotspotProc.restartAfterStop) {
                        hotspotProc.restartAfterStop = false;
                        root.toggleHotspot();
                        return;
                    }
                    root.showToast("Hotspot OFF");
                } else {
                    hotspotProc.restartAfterStop = false;
                    root.showToast("Hotspot stop cancelled");
                }
            }
            root.checkHotspot();
        }
    }

    // === Quick Timer / Pomodoro & Scratch Note (0% CPU when idle) ===
    property int timerRemainingSec: 0
    property int timerTotalSec: 0
    property bool timerRunning: false
    property string timerLabel: ""

    readonly property string timerFormatted: {
        const s = Math.max(0, timerRemainingSec);
        const hh = Math.floor(s / 3600);
        const mm = Math.floor((s % 3600) / 60);
        const ss = s % 60;
        const mPad = String(mm).padStart(2, "0");
        const sPad = String(ss).padStart(2, "0");
        if (hh > 0) return hh + ":" + mPad + ":" + sPad;
        return mPad + ":" + sPad;
    }

    function setQuickNote(txt) {
        const clean = String(txt || "").slice(0, 1000);
        if (quickNote === clean) return;
        quickNote = clean;
        saveState();
    }

    function startQuickTimer(minutes, label) {
        const mins = Math.max(1, Math.min(360, Math.round(Number(minutes) || 0)));
        timerTotalSec = mins * 60;
        timerRemainingSec = timerTotalSec;
        timerLabel = label || (mins + " min timer");
        timerRunning = true;
        showToast("Timer started: " + mins + "m");
    }

    function togglePauseTimer() {
        if (timerTotalSec <= 0 || timerRemainingSec <= 0) return;
        timerRunning = !timerRunning;
    }

    function cancelQuickTimer() {
        timerRunning = false;
        timerRemainingSec = 0;
        timerTotalSec = 0;
        timerLabel = "";
        showToast("Timer cancelled");
    }

    Timer {
        interval: 1000
        running: root.timerRunning
        repeat: true
        onTriggered: {
            if (root.timerRemainingSec > 1) {
                root.timerRemainingSec = root.timerRemainingSec - 1;
            } else {
                const doneLabel = root.timerLabel || "Timer";
                root.timerRunning = false;
                root.timerRemainingSec = 0;
                root.timerTotalSec = 0;
                root.timerLabel = "";
                root.showToast(doneLabel + " finished!");
                Quickshell.execDetached([
                    "sh", "-c",
                    "notify-send -u critical -a 'Metro Timer' -i alarm-symbolic 'Timer Finished' \"$1\"; " +
                    "for snd in /usr/share/sounds/freedesktop/stereo/alarm-clock-elapsed.oga /usr/share/sounds/freedesktop/stereo/complete.oga /usr/share/sounds/freedesktop/stereo/bell.oga; do " +
                    "  if [ -f \"$snd\" ]; then pw-play \"$snd\" >/dev/null 2>&1 & break; fi; " +
                    "done",
                    "sh", doneLabel + " is complete."
                ]);
            }
        }
    }
}
