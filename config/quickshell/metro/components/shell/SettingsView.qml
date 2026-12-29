import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import "../../services"

Item {
    id: view

    property var wallpaperGallery: []
    property real screenRatio: 16.0 / 9.0
    property int currentIndex: 0
    property bool focusInContent: false
    property int focusedRow: 0
    property int focusedCol: 0
    readonly property bool editingText: cityInput.activeFocus || customHexInput.activeFocus

    signal focusReturned()

    readonly property var sections: [
        { key: "look",      title: "LOOK",      kicker: "LOOK   APPEARANCE & TILES" },
        { key: "wallpaper", title: "WALLPAPER", kicker: "WALLPAPER   SOLID & IMAGE STUDIO" },
        { key: "shell",     title: "SHELL",     kicker: "SHELL   TASKBAR, BATTERY & ENVIRONMENT" },
        { key: "security",  title: "SECURITY",  kicker: "SECURITY   SIGN-IN & BIOMETRICS" },
        { key: "keybinds",  title: "KEYBINDS",  kicker: "KEYBINDS   ESSENTIAL SHORTCUTS" }
    ]

    readonly property string activeKey: sections[currentIndex] ? sections[currentIndex].key : "look"
    readonly property var iconModes: [
        { key: "smart", label: "SMART" },
        { key: "mono",  label: "MONO" },
        { key: "color", label: "COLOR" }
    ]
    readonly property var dimLevels: [
        { val: 0.0, label: "0%" },
        { val: 0.2, label: "20%" },
        { val: 0.4, label: "40%" },
        { val: 0.6, label: "60%" }
    ]

    function rowCount() {
        const k = activeKey;
        if (k === "look") return 5;
        if (k === "wallpaper") return (wallpaperGallery && wallpaperGallery.length > 0) ? 6 : 5;
        if (k === "shell") return 12;
        if (k === "security") return 4;
        if (k === "keybinds") return 1;
        return 0;
    }

    function rowMeta(row) {
        const k = activeKey;
        if (k === "look") {
            if (row === 0) return { count: 2, immediate: true, current: ThemeState.darkTheme ? 0 : 1 };
            if (row === 1) return { count: 2, immediate: true, current: ThemeState.liveFlipEnabled ? 0 : 1 };
            if (row === 2) {
                let c = 0;
                for (let i = 0; i < iconModes.length; i++) if (iconModes[i].key === ThemeState.iconMode) c = i;
                return { count: iconModes.length, immediate: true, current: c };
            }
            if (row === 3) {
                let c = 0;
                const cur = ThemeState.savedAccentColor.toLowerCase();
                for (let i = 0; i < ThemeState.accentSwatches.length; i++) {
                    if (ThemeState.accentSwatches[i].hex.toLowerCase() === cur) c = i;
                }
                return { count: ThemeState.accentSwatches.length, immediate: true, current: c };
            }
            if (row === 4) {
                return { count: 5, immediate: false, current: 0 };
            }
        } else if (k === "wallpaper") {
            if (row === 0) {
                const n = ThemeState.wallpaperSwatches.length;
                let c = 0;
                if (ThemeState.wallpaperPath.length === 0) {
                    const cur = ThemeState.wallpaperColor.toLowerCase();
                    if (cur === ThemeState.savedAccentColor.toLowerCase()) c = n;
                    for (let i = 0; i < n; i++) {
                        if (ThemeState.wallpaperSwatches[i].hex.toLowerCase() === cur) c = i;
                    }
                }
                return { count: n + 1, immediate: true, current: c };
            }
            if (row === 1) return { count: 2, immediate: false, current: 0 };
            if (row === 2) return { count: 2, immediate: false, current: 0 };
            if (row === 3) return { count: 2, immediate: true, current: ThemeState.wallpaperFit === "contain" ? 1 : 0 };
            if (row === 4) {
                let c = 0;
                for (let i = 0; i < dimLevels.length; i++) {
                    if (Math.abs(ThemeState.wallpaperDim - dimLevels[i].val) < 0.05) c = i;
                }
                return { count: dimLevels.length, immediate: true, current: c };
            }
            if (row === 5) {
                const g = wallpaperGallery || [];
                let c = 0;
                for (let i = 0; i < g.length; i++) if (g[i].path === ThemeState.wallpaperPath) c = i;
                return { count: g.length, immediate: true, current: c };
            }
        } else if (k === "shell") {
            if (row === 0) return { count: 2, immediate: true, current: ThemeState.autoHideTaskbar ? 0 : 1 };
            if (row === 1) return { count: 2, immediate: true, current: ThemeState.taskbarOnLeft ? 0 : 1 };
            if (row === 2) return { count: 2, immediate: true, current: ThemeState.desktopHomeEnabled ? 0 : 1 };
            if (row === 3) return { count: 2, immediate: true, current: ThemeState.dndEnabled ? 0 : 1 };
            if (row === 4) return { count: 1, immediate: false, current: 0 };
            if (row === 5) return { count: 3, immediate: false, current: 0 };
            if (row === 6) return { count: 2, immediate: true, current: SystemState.batteryCare85 ? 0 : 1 };
            if (row === 7) return { count: 2, immediate: true, current: ThemeState.autoPowerSwitch ? 0 : 1 };
            if (row === 8) return { count: 2, immediate: true, current: ThemeState.touchscreenEnabled ? 0 : 1 };
            if (row === 9) return { count: 2, immediate: true, current: ThemeState.touchKeyboardEnabled ? 0 : 1 };
            if (row === 10) return { count: ThemeState.startupSoundPath.length > 0 ? 3 : 2, immediate: false, current: 0 };
            if (row === 11) return { count: 1, immediate: false, current: 0 };
        } else if (k === "security") {
            if (row === 0) return { count: ThemeState.avatarPath.length > 0 ? 3 : 2, immediate: false, current: 0 };
            return { count: 1, immediate: false, current: 0 };
        } else if (k === "keybinds") {
            return { count: 1, immediate: false, current: 0 };
        }
        return { count: 1, immediate: false, current: 0 };
    }

    function applyRowOption(row, col, fromEnter) {
        const k = activeKey;
        if (k === "look") {
            if (row === 0) ThemeState.setDarkTheme(col === 0);
            else if (row === 1) ThemeState.setLiveFlip(col === 0);
            else if (row === 2 && iconModes[col]) ThemeState.setIconMode(iconModes[col].key);
            else if (row === 3 && ThemeState.accentSwatches[col]) ThemeState.setAccent(ThemeState.accentSwatches[col].hex);
            else if (row === 4 && fromEnter) {
                if (col === 0) ThemeState.stepShellOpacity(-0.05);
                else if (col === 1) ThemeState.stepShellOpacity(0.05);
                else if (col === 2) ThemeState.setShellOpacity(1.0);
                else if (col === 3) ThemeState.setShellOpacity(0.85);
                else if (col === 4) ThemeState.setShellOpacity(0.70);
            }
        } else if (k === "wallpaper") {
            if (row === 0) {
                const n = ThemeState.wallpaperSwatches.length;
                if (col < n) ThemeState.setWallpaperColor(ThemeState.wallpaperSwatches[col].hex);
                else ThemeState.setWallpaperColor(ThemeState.savedAccentColor);
            } else if (row === 1 && fromEnter) {
                if (col === 0) customHexInput.forceActiveFocus();
                else ThemeState.setWallpaperColor(customHexInput.text);
            } else if (row === 2 && fromEnter) {
                if (col === 0) ThemeState.pickWallpaper();
                else {
                    ThemeState.closeStart();
                    ThemeState.openFolder(Quickshell.env("HOME") + "/Pictures/Wallpapers", "Wallpapers");
                }
            } else if (row === 3) {
                ThemeState.setWallpaperFit(col === 0 ? "cover" : "contain");
            } else if (row === 4 && dimLevels[col]) {
                ThemeState.setWallpaperDim(dimLevels[col].val);
            } else if (row === 5 && wallpaperGallery && wallpaperGallery[col]) {
                ThemeState.setWallpaper(wallpaperGallery[col].path);
            }
        } else if (k === "shell") {
            if (row === 0) ThemeState.setAutoHideTaskbar(col === 0);
            else if (row === 1) ThemeState.setTaskbarPosition(col === 0 ? "left" : "right");
            else if (row === 2) ThemeState.setDesktopHomeEnabled(col === 0);
            else if (row === 3) {
                const want = (col === 0);
                if (ThemeState.dndEnabled !== want) ThemeState.toggleDnd();
            } else if (row === 4 && fromEnter) {
                ThemeState.openDisplaySwitcher();
            } else if (row === 5 && fromEnter) {
                if (col === 0) cityInput.forceActiveFocus();
                else if (col === 1) ThemeState.setWeatherCity(cityInput.text);
                else if (col === 2) {
                    cityInput.text = "";
                    ThemeState.setWeatherCity("");
                }
            } else if (row === 6) {
                SystemState.setBatteryCare(col === 0);
            } else if (row === 7) {
                ThemeState.setAutoPowerSwitch(col === 0);
            } else if (row === 8) {
                ThemeState.setTouchscreenEnabled(col === 0);
            } else if (row === 9) {
                ThemeState.setTouchKeyboardEnabled(col === 0);
            } else if (row === 10 && fromEnter) {
                const hasSnd = ThemeState.startupSoundPath.length > 0;
                if (col === 0) ThemeState.pickStartupSound();
                else if (hasSnd && col === 1) ThemeState.playStartupSound(true);
                else ThemeState.setStartupSound("");
            } else if (row === 11 && fromEnter) {
                ThemeState.toggleCacheCleaner();
            }
        } else if (k === "security" && fromEnter) {
            if (row === 0) {
                const hasAvatar = ThemeState.avatarPath.length > 0;
                if (col === 0) ThemeState.pickAvatar();
                else if (hasAvatar && col === 1) ThemeState.openAvatarCrop(ThemeState.avatarPath);
                else ThemeState.setAvatar("");
            } else if (row === 1) ThemeState.openSecurityModal("fingerprint");
            else if (row === 2) ThemeState.openSecurityModal("password");
            else if (row === 3) {
                ThemeState.closeStart();
                Quickshell.execDetached(["qs", "ipc", "-c", "metro", "call", "metro", "lockScreen"]);
            }
        } else if (k === "keybinds" && fromEnter) {
            if (row === 0) ThemeState.toggleKeybinds();
        }
    }

    function enterContentRow(row) {
        const count = rowCount();
        if (count <= 0) return;
        const clamped = Math.max(0, Math.min(count - 1, row));
        focusInContent = true;
        focusedRow = clamped;
        const meta = rowMeta(clamped);
        focusedCol = meta.current;
        ensureFocusedRowVisible();
    }

    function ensureFocusedRowVisible() {
        const maxY = Math.max(0, detailFlick.contentHeight - detailFlick.height);
        if (maxY <= 0) return;
        const count = Math.max(1, rowCount());
        const ratio = count > 1 ? (focusedRow / (count - 1)) : 0;
        scrollAnim.stop();
        scrollAnim.to = Math.round(maxY * ratio);
        scrollAnim.start();
    }

    NumberAnimation {
        id: scrollAnim
        target: detailFlick
        property: "contentY"
        duration: 140
        easing.type: Easing.OutCubic
    }

    function selectSection(idx) {
        const clamped = Math.max(0, Math.min(sections.length - 1, idx));
        if (clamped !== currentIndex) {
            currentIndex = clamped;
            detailFlick.contentY = 0;
        }
        focusInContent = false;
        focusedRow = 0;
        focusedCol = 0;
        clearTextFocus();
    }

    function stepSection(delta) {
        const n = sections.length;
        selectSection((currentIndex + delta + n) % n);
    }

    function clearTextFocus() {
        if (cityInput.activeFocus) cityInput.focus = false;
        if (customHexInput.activeFocus) customHexInput.focus = false;
        view.focusReturned();
    }

    function isRowFocused(row) {
        return focusInContent && focusedRow === row;
    }

    function isCellFocused(row, col) {
        return focusInContent && focusedRow === row && focusedCol === col;
    }

    function handleKey(event) {
        if (editingText) {
            if (event.key === Qt.Key_Escape) {
                clearTextFocus();
                return true;
            }
            return false;
        }

        if (!focusInContent) {
            if (event.key === Qt.Key_Up) {
                stepSection(-1);
                return true;
            }
            if (event.key === Qt.Key_Down) {
                stepSection(1);
                return true;
            }
            if (event.key === Qt.Key_Right || event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Tab) {
                enterContentRow(0);
                return true;
            }
            return false;
        }

        // Focus is inside right content pane
        if (event.key === Qt.Key_Escape) {
            focusInContent = false;
            return true;
        }
        if (event.key === Qt.Key_Up) {
            if (focusedRow > 0) {
                enterContentRow(focusedRow - 1);
            }
            return true;
        }
        if (event.key === Qt.Key_Down) {
            if (focusedRow < rowCount() - 1) {
                enterContentRow(focusedRow + 1);
            }
            return true;
        }
        if (event.key === Qt.Key_Left) {
            const meta = rowMeta(focusedRow);
            const cur = meta.immediate ? meta.current : focusedCol;
            if (cur > 0) {
                focusedCol = cur - 1;
                if (meta.immediate) applyRowOption(focusedRow, focusedCol, false);
            } else {
                focusInContent = false;
            }
            return true;
        }
        if (event.key === Qt.Key_Right) {
            const meta = rowMeta(focusedRow);
            const cur = meta.immediate ? meta.current : focusedCol;
            if (cur < meta.count - 1) {
                focusedCol = cur + 1;
                if (meta.immediate) applyRowOption(focusedRow, focusedCol, false);
            }
            return true;
        }
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            const meta = rowMeta(focusedRow);
            if (meta.immediate) {
                const next = (meta.current + 1) % Math.max(1, meta.count);
                focusedCol = next;
                applyRowOption(focusedRow, next, true);
            } else {
                applyRowOption(focusedRow, focusedCol, true);
            }
            return true;
        }
        if (event.key === Qt.Key_Tab) {
            if (focusedRow < rowCount() - 1) enterContentRow(focusedRow + 1);
            else focusInContent = false;
            return true;
        }
        if (event.key === Qt.Key_Backtab) {
            if (focusedRow > 0) enterContentRow(focusedRow - 1);
            else focusInContent = false;
            return true;
        }
        return false;
    }

    onVisibleChanged: {
        if (visible) {
            focusInContent = false;
            focusedRow = 0;
            focusedCol = 0;
            cityInput.text = ThemeState.weatherCity;
            detailFlick.contentY = 0;
        } else {
            if (cityInput.activeFocus) cityInput.focus = false;
            if (customHexInput.activeFocus) customHexInput.focus = false;
        }
    }

    // Reusable Open Minimal setting row (no box, no background, no divider — left accent square on focus)
    component SettingRow: Item {
        id: sRow
        property string label: ""
        property int labelWidth: 210
        property int rowHeight: 54
        property bool focused: false
        default property alias controlData: controlSlot.data

        width: parent ? parent.width : 760
        height: rowHeight

        RowLayout {
            anchors.fill: parent
            spacing: 14

            // Reserved indicator slot so all labels stay razor-aligned
            Item {
                Layout.preferredWidth: 12
                Layout.alignment: Qt.AlignVCenter
                height: 12

                Rectangle {
                    anchors.centerIn: parent
                    width: sRow.focused ? 9 : 0
                    height: 9
                    radius: 0
                    color: ThemeState.hiAccent
                    opacity: sRow.focused ? 1.0 : 0.0

                    Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 100 } }
                }
            }

            Text {
                Layout.preferredWidth: sRow.labelWidth
                text: sRow.label
                color: sRow.focused ? ThemeState.text : ThemeState.textMuted
                font.family: ThemeState.fontLight
                font.pixelSize: 25
                font.weight: Font.Light
                elide: Text.ElideRight

                Behavior on color { ColorAnimation { duration: 100 } }
            }

            Row {
                id: controlSlot
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 10
            }
        }
    }

    // Reusable floating sharp Metro option button (borderless at rest, solid accent/crimson when active)
    component SegButton: Rectangle {
        id: seg
        property string text: ""
        property bool active: false
        property bool keyFocused: false
        property bool danger: false
        property int padX: 20
        property int btnHeight: 40
        signal clicked()

        readonly property bool highlighted: active || keyFocused || segMouse.containsMouse

        implicitWidth: segLbl.implicitWidth + (padX * 2)
        implicitHeight: btnHeight
        width: implicitWidth
        height: implicitHeight
        radius: 0
        color: highlighted
            ? (danger ? ThemeState.dangerColor : ThemeState.hiAccent)
            : "transparent"
        border.width: keyFocused ? 2 : 0
        border.color: ThemeState.text

        Behavior on color { ColorAnimation { duration: 90 } }

        Text {
            id: segLbl
            anchors.centerIn: parent
            text: seg.text
            color: seg.highlighted
                ? (seg.danger ? "#ffffff" : ThemeState.hiAccentText)
                : (seg.danger ? "#e55b4d" : ThemeState.textMuted)
            font.family: ThemeState.fontFamily
            font.pixelSize: 15
            font.letterSpacing: 0.7
            font.weight: (seg.active || seg.keyFocused) ? Font.Bold : Font.Medium
        }

        MouseArea {
            id: segMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                view.clearTextFocus();
                seg.clicked();
            }
        }
    }

    // Background click clears text input focus
    MouseArea {
        anchors.fill: parent
        z: -1
        onClicked: view.clearTextFocus()
    }

    // Sidebar anchored on the left; right content pane centered optically
    RowLayout {
        id: centeredStage
        anchors.fill: parent
        anchors.leftMargin: 4
        spacing: 36

        // =====================================================
        // LEFT: LARGE TYPOGRAPHIC SIDEBAR (LEFT-ANCHORED, VERTICALLY CENTERED)
        // =====================================================
        Item {
            Layout.preferredWidth: 390
            Layout.fillHeight: true

            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: -24
                spacing: 14

                Repeater {
                    model: view.sections

                    Item {
                        id: navItem
                        required property var modelData
                        required property int index
                        readonly property bool isActive: view.currentIndex === index
                        readonly property bool isSidebarFocused: !view.focusInContent

                        width: parent.width
                        height: isActive ? 74 : 48

                        Behavior on height {
                            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                        }

                        Row {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: navItem.isActive ? 16 : 0

                            Behavior on spacing {
                                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                            }

                            // Sharp 0px accent square indicator
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: navItem.isActive ? 14 : 0
                                height: 14
                                radius: 0
                                color: ThemeState.hiAccent
                                opacity: navItem.isActive ? (navItem.isSidebarFocused ? 1.0 : 0.48) : 0.0

                                Behavior on width {
                                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                }
                                Behavior on opacity {
                                    NumberAnimation { duration: 120 }
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: navItem.modelData.title
                                color: navItem.isActive
                                    ? ThemeState.text
                                    : (navMouse.containsMouse ? ThemeState.text : ThemeState.textMuted)
                                opacity: navItem.isActive
                                    ? (navItem.isSidebarFocused ? 1.0 : 0.68)
                                    : (navMouse.containsMouse ? 0.88 : (navItem.isSidebarFocused ? 0.52 : 0.36))
                                font.family: ThemeState.fontFamily
                                font.pixelSize: navItem.isActive ? 58 : 32
                                font.weight: navItem.isActive ? Font.Bold : Font.DemiBold
                                font.letterSpacing: navItem.isActive ? 1.6 : 1.0

                                Behavior on font.pixelSize {
                                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                }
                                Behavior on opacity {
                                    NumberAnimation { duration: 120 }
                                }
                            }
                        }

                        MouseArea {
                            id: navMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: view.selectSection(navItem.index)
                        }
                    }
                }
            }
        }

        // =====================================================
        // RIGHT: CENTERED CONTENT PANE (AUTO-VERTICAL CENTER)
        // =====================================================
        Flickable {
            id: detailFlick
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            flickableDirection: Flickable.VerticalFlick
            contentWidth: width
            contentHeight: Math.max(height, detailWrapper.implicitHeight + 56)
            boundsBehavior: Flickable.StopAtBounds

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: function(ev) {
                    const maxY = Math.max(0, detailFlick.contentHeight - detailFlick.height);
                    if (maxY <= 0) return;
                    let dy = ev.pixelDelta.y;
                    if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 100.0;
                    detailFlick.contentY = Math.max(0, Math.min(maxY, detailFlick.contentY - dy));
                    ev.accepted = true;
                }
            }

            ScrollBar.vertical: ScrollBar {
                width: 4
                policy: ScrollBar.AsNeeded
                contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
            }

            Item {
                width: detailFlick.width
                height: detailFlick.contentHeight

                MouseArea {
                    anchors.fill: parent
                    z: -1
                    onClicked: view.clearTextFocus()
                }

                Column {
                    id: detailWrapper
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.horizontalCenterOffset: -Math.min(90, Math.max(0, Math.floor((parent.width - width) / 2) - 36))
                    y: Math.max(20, Math.floor((detailFlick.height - implicitHeight) / 2) - 24)
                    width: Math.min(parent.width - 24, view.activeKey === "wallpaper" ? 860 : 760)
                    spacing: 24

                    // Top uppercase kicker (double-space separator, zero bullet characters)
                    Text {
                        leftPadding: 26
                        text: view.sections[view.currentIndex] ? view.sections[view.currentIndex].kicker : ""
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontMono
                        font.pixelSize: 13
                        font.letterSpacing: 1.5
                    }

                    // -------------------------------------------------
                    // 1. LOOK
                    // -------------------------------------------------
                    Column {
                        visible: view.activeKey === "look"
                        width: parent.width
                        spacing: 22

                        SettingRow {
                            label: "shell theme"
                            focused: view.isRowFocused(0)

                            SegButton {
                                text: "DARK"
                                active: ThemeState.darkTheme
                                keyFocused: view.isCellFocused(0, 0) && !active
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = 0; ThemeState.setDarkTheme(true); }
                            }
                            SegButton {
                                text: "LIGHT"
                                active: !ThemeState.darkTheme
                                keyFocused: view.isCellFocused(0, 1) && !active
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = 1; ThemeState.setDarkTheme(false); }
                            }
                        }

                        SettingRow {
                            label: "live tiles"
                            focused: view.isRowFocused(1)

                            SegButton {
                                text: "LIVE FLIP"
                                active: ThemeState.liveFlipEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 1; view.focusedCol = 0; ThemeState.setLiveFlip(true); }
                            }
                            SegButton {
                                text: "STATIC"
                                active: !ThemeState.liveFlipEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 1; view.focusedCol = 1; ThemeState.setLiveFlip(false); }
                            }
                        }

                        SettingRow {
                            label: "app icons"
                            focused: view.isRowFocused(2)

                            Repeater {
                                model: view.iconModes
                                SegButton {
                                    required property var modelData
                                    required property int index
                                    text: modelData.label
                                    active: ThemeState.iconMode === modelData.key
                                    onClicked: { view.focusInContent = true; view.focusedRow = 2; view.focusedCol = index; ThemeState.setIconMode(modelData.key); }
                                }
                            }
                        }

                        SettingRow {
                            label: "accent color"
                            rowHeight: 58
                            focused: view.isRowFocused(3)

                            Repeater {
                                model: ThemeState.accentSwatches
                                Rectangle {
                                    id: swRect
                                    required property var modelData
                                    required property int index
                                    readonly property bool isSel: ThemeState.savedAccentColor.toLowerCase() === modelData.hex.toLowerCase()
                                    width: 42
                                    height: 42
                                    radius: 0
                                    color: modelData.hex
                                    border.width: isSel ? 3 : (swM.containsMouse ? 2 : 0)
                                    border.color: ThemeState.text

                                    MouseArea {
                                        id: swM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            view.clearTextFocus();
                                            view.focusInContent = true;
                                            view.focusedRow = 3;
                                            view.focusedCol = swRect.index;
                                            ThemeState.setAccent(swRect.modelData.hex);
                                        }
                                    }
                                }
                            }
                        }

                        SettingRow {
                            label: "opacity"
                            focused: view.isRowFocused(4)

                            SegButton {
                                text: "−"
                                padX: 16
                                keyFocused: view.isCellFocused(4, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 4; view.focusedCol = 0; ThemeState.stepShellOpacity(-0.05); }
                            }

                            Rectangle {
                                width: 64
                                height: 40
                                radius: 0
                                color: "transparent"
                                border.width: 1
                                border.color: ThemeState.border

                                Text {
                                    anchors.centerIn: parent
                                    text: Math.round(ThemeState.shellOpacity * 100) + "%"
                                    color: ThemeState.text
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 15
                                    font.weight: Font.Bold
                                }
                            }

                            SegButton {
                                text: "+"
                                padX: 16
                                keyFocused: view.isCellFocused(4, 1)
                                onClicked: { view.focusInContent = true; view.focusedRow = 4; view.focusedCol = 1; ThemeState.stepShellOpacity(0.05); }
                            }

                            SegButton {
                                text: "100%"
                                padX: 14
                                active: Math.round(ThemeState.shellOpacity * 100) === 100
                                keyFocused: view.isCellFocused(4, 2) && !active
                                onClicked: { view.focusInContent = true; view.focusedRow = 4; view.focusedCol = 2; ThemeState.setShellOpacity(1.0); }
                            }

                            SegButton {
                                text: "85%"
                                padX: 14
                                active: Math.round(ThemeState.shellOpacity * 100) === 85
                                keyFocused: view.isCellFocused(4, 3) && !active
                                onClicked: { view.focusInContent = true; view.focusedRow = 4; view.focusedCol = 3; ThemeState.setShellOpacity(0.85); }
                            }

                            SegButton {
                                text: "70%"
                                padX: 14
                                active: Math.round(ThemeState.shellOpacity * 100) === 70
                                keyFocused: view.isCellFocused(4, 4) && !active
                                onClicked: { view.focusInContent = true; view.focusedRow = 4; view.focusedCol = 4; ThemeState.setShellOpacity(0.70); }
                            }
                        }
                    }

                    // -------------------------------------------------
                    // 2. WALLPAPER
                    // -------------------------------------------------
                    Column {
                        visible: view.activeKey === "wallpaper"
                        width: parent.width
                        spacing: 20

                        // True screen aspect ratio preview (subtle hairline edge so pure black stays visible)
                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(parent.width, Math.round(330 * view.screenRatio))
                            height: Math.round(width / view.screenRatio)
                            radius: 0
                            color: ThemeState.wallpaperColor || "#000000"
                            border.width: 1
                            border.color: ThemeState.border
                            clip: true

                            Image {
                                visible: ThemeState.wallpaperPath.length > 0
                                anchors.fill: parent
                                source: ThemeState.wallpaperPath.length > 0 ? ("file://" + ThemeState.wallpaperPath) : ""
                                fillMode: ThemeState.wallpaperFit === "contain" ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                                asynchronous: true
                                smooth: true
                            }

                            Rectangle {
                                visible: ThemeState.wallpaperPath.length > 0 && ThemeState.wallpaperDim > 0
                                anchors.fill: parent
                                color: "#000000"
                                opacity: ThemeState.wallpaperDim
                            }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.bottom: parent.bottom
                                anchors.margins: 10
                                width: Math.min(parent.width - 20, wallBadgeTxt.implicitWidth + 18)
                                height: 24
                                radius: 0
                                color: Qt.rgba(0, 0, 0, 0.76)

                                Text {
                                    id: wallBadgeTxt
                                    anchors.centerIn: parent
                                    text: {
                                        if (ThemeState.wallpaperPath.length > 0) {
                                            const p = ThemeState.wallpaperPath.split("/");
                                            return p[p.length - 1];
                                        }
                                        return ThemeState.wallpaperColor.toLowerCase() === "#000000"
                                            ? "Pure Black (#000000)"
                                            : ("Solid " + ThemeState.wallpaperColor.toUpperCase());
                                    }
                                    color: "#ffffff"
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 11
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        // Row 0: Solid color swatches + Accent (boxless)
                        RowLayout {
                            width: parent.width
                            spacing: 14

                            Item {
                                Layout.preferredWidth: 12
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 13
                                height: 12

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: view.isRowFocused(0) ? 9 : 0
                                    height: 9
                                    radius: 0
                                    color: ThemeState.accentColor
                                    opacity: view.isRowFocused(0) ? 1.0 : 0.0
                                    Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 100 } }
                                }
                            }

                            Text {
                                Layout.preferredWidth: 210
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 2
                                text: "solid color"
                                color: view.isRowFocused(0) ? ThemeState.text : ThemeState.textMuted
                                font.family: ThemeState.fontLight
                                font.pixelSize: 25
                                font.weight: Font.Light
                                Behavior on color { ColorAnimation { duration: 100 } }
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 10

                                Repeater {
                                    model: ThemeState.wallpaperSwatches
                                    Rectangle {
                                        id: wSw
                                        required property var modelData
                                        required property int index
                                        readonly property bool isSel: ThemeState.wallpaperPath.length === 0
                                            && ThemeState.wallpaperColor.toLowerCase() === modelData.hex.toLowerCase()
                                        width: 36
                                        height: 36
                                        radius: 0
                                        color: modelData.hex
                                        border.width: isSel ? 3 : 1
                                        border.color: isSel ? ThemeState.text : ThemeState.border

                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                view.clearTextFocus();
                                                view.focusInContent = true;
                                                view.focusedRow = 0;
                                                view.focusedCol = wSw.index;
                                                ThemeState.setWallpaperColor(wSw.modelData.hex);
                                            }
                                        }
                                    }
                                }

                                SegButton {
                                    text: "ACCENT"
                                    btnHeight: 36
                                    padX: 16
                                    active: ThemeState.wallpaperPath.length === 0
                                        && ThemeState.wallpaperColor.toLowerCase() === ThemeState.accentColor.toLowerCase()
                                    onClicked: {
                                        view.focusInContent = true;
                                        view.focusedRow = 0;
                                        view.focusedCol = ThemeState.wallpaperSwatches.length;
                                        ThemeState.setWallpaperColor(ThemeState.accentColor);
                                    }
                                }
                            }
                        }

                        // Row 1: Custom Hex (boxless, underline input)
                        RowLayout {
                            width: parent.width
                            height: 54
                            spacing: 14

                            Item {
                                Layout.preferredWidth: 12
                                Layout.alignment: Qt.AlignVCenter
                                height: 12

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: view.isRowFocused(1) ? 9 : 0
                                    height: 9
                                    radius: 0
                                    color: ThemeState.accentColor
                                    opacity: view.isRowFocused(1) ? 1.0 : 0.0
                                    Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 100 } }
                                }
                            }

                            Text {
                                Layout.preferredWidth: 210
                                text: "custom hex"
                                color: view.isRowFocused(1) ? ThemeState.text : ThemeState.textMuted
                                font.family: ThemeState.fontLight
                                font.pixelSize: 25
                                font.weight: Font.Light
                                Behavior on color { ColorAnimation { duration: 100 } }
                            }

                            TextField {
                                id: customHexInput
                                Layout.preferredWidth: 190
                                implicitHeight: 40
                                placeholderText: "#1a2b3c"
                                placeholderTextColor: ThemeState.textMuted
                                color: ThemeState.text
                                font.family: ThemeState.fontMono
                                font.pixelSize: 16
                                leftPadding: 2
                                rightPadding: 2
                                verticalAlignment: Text.AlignVCenter
                                background: Item {
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: (customHexInput.activeFocus || view.isCellFocused(1, 0)) ? 2 : 1
                                        color: customHexInput.activeFocus
                                            ? ThemeState.accentColor
                                            : (view.isCellFocused(1, 0) ? ThemeState.text : ThemeState.border)
                                    }
                                }
                                onActiveFocusChanged: {
                                    if (activeFocus) {
                                        view.focusInContent = true;
                                        view.focusedRow = 1;
                                        view.focusedCol = 0;
                                    }
                                }
                                Keys.onReturnPressed: {
                                    ThemeState.setWallpaperColor(text);
                                    view.clearTextFocus();
                                }
                                Keys.onEnterPressed: {
                                    ThemeState.setWallpaperColor(text);
                                    view.clearTextFocus();
                                }
                                Keys.onEscapePressed: view.clearTextFocus()
                            }

                            SegButton {
                                text: "APPLY"
                                btnHeight: 40
                                padX: 18
                                keyFocused: view.isCellFocused(1, 1)
                                onClicked: { view.focusInContent = true; view.focusedRow = 1; view.focusedCol = 1; ThemeState.setWallpaperColor(customHexInput.text); }
                            }

                            Item { Layout.fillWidth: true }
                        }

                        // Row 2: Image File
                        SettingRow {
                            label: "image file"
                            focused: view.isRowFocused(2)

                            SegButton {
                                text: "CHOOSE IMAGE"
                                active: true
                                keyFocused: view.isCellFocused(2, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 2; view.focusedCol = 0; ThemeState.pickWallpaper(); }
                            }
                            SegButton {
                                text: "OPEN FOLDER"
                                keyFocused: view.isCellFocused(2, 1)
                                onClicked: {
                                    view.focusInContent = true;
                                    view.focusedRow = 2;
                                    view.focusedCol = 1;
                                    ThemeState.closeStart();
                                    ThemeState.openFolder(Quickshell.env("HOME") + "/Pictures/Wallpapers", "Wallpapers");
                                }
                            }
                        }

                        // Row 3: Scale Mode
                        SettingRow {
                            label: "scale mode"
                            focused: view.isRowFocused(3)

                            SegButton {
                                text: "FILL"
                                active: ThemeState.wallpaperFit === "cover"
                                onClicked: { view.focusInContent = true; view.focusedRow = 3; view.focusedCol = 0; ThemeState.setWallpaperFit("cover"); }
                            }
                            SegButton {
                                text: "FIT"
                                active: ThemeState.wallpaperFit === "contain"
                                onClicked: { view.focusInContent = true; view.focusedRow = 3; view.focusedCol = 1; ThemeState.setWallpaperFit("contain"); }
                            }
                        }

                        // Row 4: Image Dim
                        SettingRow {
                            label: "image dim"
                            focused: view.isRowFocused(4)

                            Repeater {
                                model: view.dimLevels
                                SegButton {
                                    required property var modelData
                                    required property int index
                                    text: modelData.label
                                    padX: 14
                                    active: Math.abs(ThemeState.wallpaperDim - modelData.val) < 0.05
                                    onClicked: { view.focusInContent = true; view.focusedRow = 4; view.focusedCol = index; ThemeState.setWallpaperDim(modelData.val); }
                                }
                            }
                        }

                        // Row 5: 1-Click Thumbnail Gallery (boxless)
                        RowLayout {
                            visible: view.wallpaperGallery.length > 0
                            width: parent.width
                            spacing: 14

                            Item {
                                Layout.preferredWidth: 12
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 13
                                height: 12

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: view.isRowFocused(5) ? 9 : 0
                                    height: 9
                                    radius: 0
                                    color: ThemeState.accentColor
                                    opacity: view.isRowFocused(5) ? 1.0 : 0.0
                                    Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 100 } }
                                }
                            }

                            Text {
                                Layout.preferredWidth: 210
                                Layout.alignment: Qt.AlignTop
                                Layout.topMargin: 2
                                text: "saved"
                                color: view.isRowFocused(5) ? ThemeState.text : ThemeState.textMuted
                                font.family: ThemeState.fontLight
                                font.pixelSize: 25
                                font.weight: Font.Light
                                Behavior on color { ColorAnimation { duration: 100 } }
                            }

                            Flow {
                                Layout.fillWidth: true
                                spacing: 10

                                Repeater {
                                    model: view.wallpaperGallery

                                    Rectangle {
                                        id: wallThumb
                                        required property var modelData
                                        required property int index
                                        readonly property bool activeWall: ThemeState.wallpaperPath === modelData.path
                                        width: 128
                                        height: 72
                                        radius: 0
                                        color: "#000000"
                                        border.width: activeWall ? 3 : (thumbM.containsMouse ? 2 : 0)
                                        border.color: activeWall ? ThemeState.text : ThemeState.accentColor
                                        clip: true

                                        Image {
                                            anchors.fill: parent
                                            source: "file://" + wallThumb.modelData.path
                                            sourceSize: Qt.size(256, 144)
                                            fillMode: Image.PreserveAspectCrop
                                            asynchronous: true
                                            smooth: true
                                        }

                                        MouseArea {
                                            id: thumbM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                view.clearTextFocus();
                                                view.focusInContent = true;
                                                view.focusedRow = 5;
                                                view.focusedCol = wallThumb.index;
                                                ThemeState.setWallpaper(wallThumb.modelData.path);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // -------------------------------------------------
                    // 3. SHELL
                    // -------------------------------------------------
                    Column {
                        visible: view.activeKey === "shell"
                        width: parent.width
                        spacing: 22

                        SettingRow {
                            label: "taskbar"
                            focused: view.isRowFocused(0)

                            SegButton {
                                text: "AUTO-HIDE"
                                active: ThemeState.autoHideTaskbar
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = 0; ThemeState.setAutoHideTaskbar(true); }
                            }
                            SegButton {
                                text: "ALWAYS ON"
                                active: !ThemeState.autoHideTaskbar
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = 1; ThemeState.setAutoHideTaskbar(false); }
                            }
                        }

                        SettingRow {
                            label: "taskbar side"
                            focused: view.isRowFocused(1)

                            SegButton {
                                text: "LEFT"
                                active: ThemeState.taskbarOnLeft
                                onClicked: { view.focusInContent = true; view.focusedRow = 1; view.focusedCol = 0; ThemeState.setTaskbarPosition("left"); }
                            }
                            SegButton {
                                text: "RIGHT"
                                active: !ThemeState.taskbarOnLeft
                                onClicked: { view.focusInContent = true; view.focusedRow = 1; view.focusedCol = 1; ThemeState.setTaskbarPosition("right"); }
                            }
                        }

                        SettingRow {
                            label: "desktop home"
                            focused: view.isRowFocused(2)

                            SegButton {
                                text: "ON"
                                active: ThemeState.desktopHomeEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 2; view.focusedCol = 0; ThemeState.setDesktopHomeEnabled(true); }
                            }
                            SegButton {
                                text: "OFF"
                                active: !ThemeState.desktopHomeEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 2; view.focusedCol = 1; ThemeState.setDesktopHomeEnabled(false); }
                            }
                        }

                        SettingRow {
                            label: "quiet hours"
                            focused: view.isRowFocused(3)

                            SegButton {
                                text: "ON"
                                active: ThemeState.dndEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 3; view.focusedCol = 0; if (!ThemeState.dndEnabled) ThemeState.toggleDnd(); }
                            }
                            SegButton {
                                text: "OFF"
                                active: !ThemeState.dndEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 3; view.focusedCol = 1; if (ThemeState.dndEnabled) ThemeState.toggleDnd(); }
                            }
                        }

                        SettingRow {
                            label: "display"
                            focused: view.isRowFocused(4)

                            SegButton {
                                text: "OPEN PROJECT"
                                keyFocused: view.isCellFocused(4, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 4; view.focusedCol = 0; ThemeState.openDisplaySwitcher(); }
                            }
                        }

                        RowLayout {
                            width: parent.width
                            height: 54
                            spacing: 14

                            Item {
                                Layout.preferredWidth: 12
                                Layout.alignment: Qt.AlignVCenter
                                height: 12

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: view.isRowFocused(5) ? 9 : 0
                                    height: 9
                                    radius: 0
                                    color: ThemeState.accentColor
                                    opacity: view.isRowFocused(5) ? 1.0 : 0.0
                                    Behavior on width { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                                    Behavior on opacity { NumberAnimation { duration: 100 } }
                                }
                            }

                            Text {
                                Layout.preferredWidth: 210
                                text: "weather city"
                                color: view.isRowFocused(5) ? ThemeState.text : ThemeState.textMuted
                                font.family: ThemeState.fontLight
                                font.pixelSize: 25
                                font.weight: Font.Light
                                Behavior on color { ColorAnimation { duration: 100 } }
                            }

                            TextField {
                                id: cityInput
                                Layout.fillWidth: true
                                Layout.maximumWidth: 300
                                implicitHeight: 40
                                text: ThemeState.weatherCity
                                placeholderText: "City name..."
                                placeholderTextColor: ThemeState.textMuted
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 16
                                leftPadding: 2
                                rightPadding: 2
                                verticalAlignment: Text.AlignVCenter
                                background: Item {
                                    Rectangle {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: (cityInput.activeFocus || view.isCellFocused(5, 0)) ? 2 : 1
                                        color: cityInput.activeFocus
                                            ? ThemeState.accentColor
                                            : (view.isCellFocused(5, 0) ? ThemeState.text : ThemeState.border)
                                    }
                                }
                                onActiveFocusChanged: {
                                    if (activeFocus) {
                                        view.focusInContent = true;
                                        view.focusedRow = 5;
                                        view.focusedCol = 0;
                                    }
                                }
                                Keys.onReturnPressed: {
                                    ThemeState.setWeatherCity(text);
                                    view.clearTextFocus();
                                }
                                Keys.onEnterPressed: {
                                    ThemeState.setWeatherCity(text);
                                    view.clearTextFocus();
                                }
                                Keys.onEscapePressed: view.clearTextFocus()
                            }

                            SegButton {
                                text: "SET"
                                padX: 14
                                keyFocused: view.isCellFocused(5, 1)
                                onClicked: { view.focusInContent = true; view.focusedRow = 5; view.focusedCol = 1; ThemeState.setWeatherCity(cityInput.text); }
                            }

                            SegButton {
                                text: "AUTO"
                                padX: 14
                                active: ThemeState.weatherCity.length === 0
                                keyFocused: view.isCellFocused(5, 2)
                                onClicked: {
                                    view.focusInContent = true;
                                    view.focusedRow = 5;
                                    view.focusedCol = 2;
                                    cityInput.text = "";
                                    ThemeState.setWeatherCity("");
                                }
                            }

                            Item { Layout.fillWidth: true }
                        }

                        SettingRow {
                            label: "battery care"
                            focused: view.isRowFocused(6)

                            SegButton {
                                text: "LIMIT 85%"
                                active: SystemState.batteryCare85
                                onClicked: { view.focusInContent = true; view.focusedRow = 6; view.focusedCol = 0; SystemState.setBatteryCare(true); }
                            }
                            SegButton {
                                text: "FULL 100%"
                                active: !SystemState.batteryCare85
                                onClicked: { view.focusInContent = true; view.focusedRow = 6; view.focusedCol = 1; SystemState.setBatteryCare(false); }
                            }
                        }

                        SettingRow {
                            label: "auto power"
                            focused: view.isRowFocused(7)

                            SegButton {
                                text: "ON"
                                active: ThemeState.autoPowerSwitch
                                onClicked: { view.focusInContent = true; view.focusedRow = 7; view.focusedCol = 0; ThemeState.setAutoPowerSwitch(true); }
                            }
                            SegButton {
                                text: "OFF"
                                active: !ThemeState.autoPowerSwitch
                                onClicked: { view.focusInContent = true; view.focusedRow = 7; view.focusedCol = 1; ThemeState.setAutoPowerSwitch(false); }
                            }
                        }

                        SettingRow {
                            label: "touchscreen"
                            focused: view.isRowFocused(8)

                            SegButton {
                                text: "ON"
                                active: ThemeState.touchscreenEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 8; view.focusedCol = 0; ThemeState.setTouchscreenEnabled(true); }
                            }
                            SegButton {
                                text: "OFF"
                                active: !ThemeState.touchscreenEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 8; view.focusedCol = 1; ThemeState.setTouchscreenEnabled(false); }
                            }
                        }

                        SettingRow {
                            label: "touch keyboard"
                            focused: view.isRowFocused(9)

                            SegButton {
                                text: "ON"
                                active: ThemeState.touchKeyboardEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 9; view.focusedCol = 0; ThemeState.setTouchKeyboardEnabled(true); }
                            }
                            SegButton {
                                text: "OFF"
                                active: !ThemeState.touchKeyboardEnabled
                                onClicked: { view.focusInContent = true; view.focusedRow = 9; view.focusedCol = 1; ThemeState.setTouchKeyboardEnabled(false); }
                            }
                        }

                        SettingRow {
                            label: "startup sound"
                            focused: view.isRowFocused(10)

                            SegButton {
                                text: "CHOOSE"
                                active: ThemeState.startupSoundPath.length > 0
                                keyFocused: view.isCellFocused(10, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 10; view.focusedCol = 0; ThemeState.pickStartupSound(); }
                            }
                            SegButton {
                                visible: ThemeState.startupSoundPath.length > 0
                                text: "TEST"
                                keyFocused: view.isCellFocused(10, 1)
                                onClicked: { view.focusInContent = true; view.focusedRow = 10; view.focusedCol = 1; ThemeState.playStartupSound(true); }
                            }
                            SegButton {
                                text: "OFF"
                                active: ThemeState.startupSoundPath.length === 0
                                keyFocused: view.isCellFocused(10, ThemeState.startupSoundPath.length > 0 ? 2 : 1)
                                onClicked: { view.focusInContent = true; view.focusedRow = 10; view.focusedCol = ThemeState.startupSoundPath.length > 0 ? 2 : 1; ThemeState.setStartupSound(""); }
                            }
                            Text {
                                visible: ThemeState.startupSoundPath.length > 0
                                Layout.maximumWidth: 190
                                text: {
                                    const p = ThemeState.startupSoundPath || "";
                                    const idx = p.lastIndexOf("/");
                                    return idx >= 0 ? p.slice(idx + 1) : p;
                                }
                                textFormat: Text.PlainText
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontMono
                                font.pixelSize: 12
                                elide: Text.ElideMiddle
                            }
                        }

                        SettingRow {
                            label: "cache cleaner"
                            focused: view.isRowFocused(11)

                            SegButton {
                                text: "OPEN"
                                keyFocused: view.isCellFocused(11, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 11; view.focusedCol = 0; ThemeState.toggleCacheCleaner(); }
                            }
                        }
                    }

                    // -------------------------------------------------
                    // 4. SECURITY
                    // -------------------------------------------------
                    Column {
                        visible: view.activeKey === "security"
                        width: parent.width
                        spacing: 22

                        SettingRow {
                            label: "profile photo"
                            focused: view.isRowFocused(0)

                            SegButton {
                                text: "CHOOSE PHOTO"
                                active: true
                                keyFocused: view.isCellFocused(0, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = 0; ThemeState.pickAvatar(); }
                            }
                            SegButton {
                                visible: ThemeState.avatarPath.length > 0
                                text: "CROP"
                                keyFocused: view.isCellFocused(0, 1)
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = 1; ThemeState.openAvatarCrop(ThemeState.avatarPath); }
                            }
                            SegButton {
                                text: "RESET"
                                keyFocused: view.isCellFocused(0, ThemeState.avatarPath.length > 0 ? 2 : 1)
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = ThemeState.avatarPath.length > 0 ? 2 : 1; ThemeState.setAvatar(""); }
                            }
                        }

                        SettingRow {
                            label: "biometrics"
                            focused: view.isRowFocused(1)

                            SegButton {
                                text: "FINGERPRINTS"
                                keyFocused: view.isCellFocused(1, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 1; view.focusedCol = 0; ThemeState.openSecurityModal("fingerprint"); }
                            }
                        }

                        SettingRow {
                            label: "account"
                            focused: view.isRowFocused(2)

                            SegButton {
                                text: "PASSWORD & LOGIN"
                                keyFocused: view.isCellFocused(2, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 2; view.focusedCol = 0; ThemeState.openSecurityModal("password"); }
                            }
                        }

                        SettingRow {
                            label: "lock screen"
                            focused: view.isRowFocused(3)

                            SegButton {
                                text: "LOCK NOW"
                                keyFocused: view.isCellFocused(3, 0)
                                onClicked: {
                                    ThemeState.closeStart();
                                    Quickshell.execDetached(["qs", "ipc", "-c", "metro", "call", "metro", "lockScreen"]);
                                }
                            }
                        }
                    }

                    // -------------------------------------------------
                    // 6. KEYBINDS
                    // -------------------------------------------------
                    Column {
                        visible: view.activeKey === "keybinds"
                        width: parent.width
                        spacing: 12

                        SettingRow {
                            label: "cheat-sheet"
                            focused: view.isRowFocused(0)

                            SegButton {
                                text: "OPEN ALL"
                                active: true
                                keyFocused: view.isCellFocused(0, 0)
                                onClicked: { view.focusInContent = true; view.focusedRow = 0; view.focusedCol = 0; ThemeState.toggleKeybinds(); }
                            }
                        }

                        Item { width: 1; height: 8 }

                        Repeater {
                            model: [
                                { keys: "SUPER",             desc: "Start Screen & Search" },
                                { keys: "SUPER + ESC",       desc: "Power Menu" },
                                { keys: "SUPER + L",         desc: "Lock Screen" },
                                { keys: "SUPER + I",         desc: "Settings" },
                                { keys: "SUPER + /",         desc: "Keybinds Cheat-Sheet" },
                                { keys: "SUPER + P",         desc: "Project / HDMI Switcher" },
                                { keys: "SUPER + V",         desc: "Clipboard History" },
                                { keys: "SUPER + T",         desc: "Trash Bin" },
                                { keys: "SUPER + SHIFT + S", desc: "Freeze Snip & Scroll Capture" },
                                { keys: "CTRL + ALT",        desc: "Open Terminal" }
                            ]

                            RowLayout {
                                required property var modelData
                                width: parent.width
                                height: 36
                                spacing: 14

                                Item { Layout.preferredWidth: 12; height: 1 }

                                Text {
                                    Layout.preferredWidth: 210
                                    text: modelData.keys
                                    color: ThemeState.accentColor
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 14
                                    font.weight: Font.Bold
                                    font.letterSpacing: 0.6
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: modelData.desc
                                    color: ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 17
                                    elide: Text.ElideRight
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
