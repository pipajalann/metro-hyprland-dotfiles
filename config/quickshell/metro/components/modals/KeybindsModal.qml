import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import "../../services"

PanelWindow {
    id: win

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "transparent"
    visible: ThemeState.keybindsOpen

    WlrLayershell.namespace: "metro-keybinds"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property string filterQuery: ""

    readonly property var allSections: [
        {
            title: "SHELL & APPS",
            col: 0,
            items: [
                { keys: ["Super"],                   desc: "Start Screen & Search",                  kw: "menu launcher cari kalkulator" },
                { keys: ["Super", "I"],              desc: "Settings",                               kw: "pengaturan tema wallpaper system" },
                { keys: ["Super", "/"],              desc: "Keybinds Cheat-Sheet",                   kw: "shortcut bantuan help tombol" },
                { keys: ["Super", "Enter"],          desc: "Terminal (New Page)",                    kw: "alacritty cmd shell" },
                { keys: ["Ctrl", "Alt"],             desc: "Terminal Chord",                         kw: "alacritty cmd shell" },
                { keys: ["Super", "Shift", "Enter"], desc: "Split Terminal Here",                    kw: "alacritty belah" },
                { keys: ["Super", "~"],              desc: "Toggle Scratchpad / Kantong Aplikasi",   kw: "dropdown floating terminal wa kantong rahasia" },
                { keys: ["Super", "Shift", "~"],     desc: "Move App In / Out of Kantong",           kw: "simpan kantong scratchpad wa spotify discord" },
                { keys: ["Super", "E"],              desc: "File Manager (Dolphin)",                 kw: "folder berkas explorer" },
                { keys: ["Super", "T"],              desc: "Trash Bin (Dolphin)",                    kw: "sampah recycle bin hapus" },
                { keys: ["Super", "B"],              desc: "Browser (Zen)",                          kw: "web internet" },
                { keys: ["Ctrl", "Shift", "Esc"],    desc: "System Monitor (btop)",                  kw: "task manager cpu ram" }
            ]
        },
        {
            title: "CAPTURE & TOOLS",
            col: 0,
            items: [
                { keys: ["Super", "Shift", "S"],     desc: "Freeze Snip (Area / Scroll / OCR / Rec)", kw: "ss screenshot panjang capture" },
                { keys: ["Print"],                   desc: "Freeze Snip (or Ctrl + Print)",          kw: "ss screenshot panjang" },
                { keys: ["Shift", "Print"],          desc: "Full Screen Capture",                    kw: "ss penuh layar" },
                { keys: ["Super", "Shift", "T"],     desc: "Text Scanner (OCR)",                     kw: "scan teks baca gambar" },
                { keys: ["Super", "Alt", "T"],       desc: "Instant Screen Translate (EN ↔ ID)",     kw: "terjemah translate layar inggris indonesia" },
                { keys: ["Super", "N"],              desc: "Quick Notes & Checklist",                kw: "catatan note todo checklist sticky" },
                { keys: ["Super", "Shift", "R"],     desc: "Screen Recorder",                        kw: "rekam video layar" },
                { keys: ["Super", "Shift", "C"],     desc: "Color Picker (Hex)",                     kw: "warna eyedropper" },
                { keys: ["Super", "C"],              desc: "Safe Cache Cleaner",                     kw: "bersih cache sampah pacman storage" },
                { keys: ["Super", "Shift", "F"],     desc: "File Drop QR (Laptop ↔ HP)",             kw: "kirim file hp qr share transfer lan" },
                { keys: ["Super", "V"],              desc: "Clipboard (Smart Color/URL/Translate/QR)", kw: "salin copy paste share hp warna link" },
                { keys: ["Super", "."],              desc: "Emoji Picker",                           kw: "emoticon stiker" }
            ]
        },
        {
            title: "MODES & SESSION",
            col: 0,
            items: [
                { keys: ["Super", "P"],              desc: "Project / HDMI & Presentation Mode",     kw: "proyektor mirror extend layar eksternal" },
                { keys: ["Super", "Shift", "Z"],     desc: "Zen / Focus Mode",                       kw: "fokus dnd quiet" },
                { keys: ["Super", "Shift", "G"],     desc: "Game Mode Toggle",                       kw: "gaming fps animasi" },
                { keys: ["Super", "Shift", "M"],     desc: "Monochrome Mode (WM & Shell)",           kw: "monokrom grayscale hitam putih tema border" },
                { keys: ["Super", "L"],              desc: "Lock Screen",                            kw: "kunci layar password sidik jari" },
                { keys: ["Super", "Esc"],            desc: "Power Menu",                             kw: "wlogout shutdown reboot restart logout suspend sleep hibernate mati" }
            ]
        },
        {
            title: "WINDOWS & LAYOUT",
            col: 1,
            items: [
                { keys: ["Alt", "Tab"],              desc: "Window Switcher (+ Shift reverse)",      kw: "pindah jendela aplikasi" },
                { keys: ["Super", "Q"],              desc: "Close Window (or Alt + F4)",             kw: "tutup keluar" },
                { keys: ["Super", "F"],              desc: "Fullscreen Toggle",                      kw: "layar penuh" },
                { keys: ["Super", "Z"],              desc: "Snap Layouts (50/50, 65/35, Float, Pin)", kw: "snap layout tata letak melayang pin pojok tengah" },
                { keys: ["Super", "J"],              desc: "Flip Split Direction",                   kw: "putar belah layout" },
                { keys: ["Super", "Arrows"],         desc: "Focus Window",                           kw: "panah pindah fokus" },
                { keys: ["Super", "Shift", "Arrows"],desc: "Swap Window",                            kw: "tukar posisi" },
                { keys: ["Super", "Drag"],           desc: "Left: Move   Right: Resize (+Shift Lock Ratio)", kw: "geser ubah ukuran mouse aspect ratio proporsional" }
            ]
        },
        {
            title: "WORKSPACES (PAGES)",
            col: 1,
            items: [
                { keys: ["Super", "1 / 2"],          desc: "Back / Next Page (Horizontal Slide)",    kw: "halaman desktop kiri kanan back next" },
                { keys: ["Super", "3 / 4"],          desc: "Up / Down Page (Vertical Slide)",        kw: "halaman desktop atas bawah vertikal" },
                { keys: ["Super", "Shift", "1..4"],  desc: "Move Window (1/2 Horiz, 3/4 Vert)",      kw: "pindah jendela halaman atas bawah kiri kanan" },
                { keys: ["Super", "5..9"],           desc: "Jump to Page 5–9 (+ Shift Move)",        kw: "halaman desktop langsung" },
                { keys: ["Super", "Ctrl", "← / →"],  desc: "Prev / Next Page",                       kw: "geser halaman kiri kanan" },
                { keys: ["Super", "Alt", "← / →"],   desc: "Move Window Prev/Next (+ Ctrl+Shift)",   kw: "pindah jendela halaman" },
                { keys: ["Super", "Shift", "N"],     desc: "Move Window to New Page",                kw: "halaman baru kosong" },
                { keys: ["Super", "D"],              desc: "Jump to Empty Page",                     kw: "desktop kosong baru" },
                { keys: ["Super", "Scroll"],         desc: "Switch Page with Mouse",                 kw: "gulir halaman" }
            ]
        },
        {
            title: "GESTURES & QUICK ACTIONS",
            col: 1,
            items: [
                { keys: ["3-Finger", "← / →"],       desc: "Swipe Between Pages",                    kw: "touchpad geser halaman" },
                { keys: ["Touch Edge", "←"],         desc: "Reveal Taskbar (Long: Action Center)",   kw: "touchscreen jari geser kanan taskbar" },
                { keys: ["Touch 2-Fg", "↓ / ↑"],     desc: "Open / Dismiss Start Screen",            kw: "touchscreen dua jari buka tutup start" },
                { keys: ["Touch 2-Fg", "← / →"],     desc: "Switch Page (or Start / Settings)",      kw: "touchscreen dua jari workspace" },
                { keys: ["Right Edge", "Hover"],     desc: "Reveal Auto-Hide Taskbar",               kw: "tepi kanan taskbar" },
                { keys: ["Right-Click", "Music"],    desc: "Party / Chill Visualizer",               kw: "musik lampu rave" },
                { keys: ["Right-Click", "Clock"],    desc: "Quiet Hours (DND)",                      kw: "jam notif senyap" },
                { keys: ["Right-Click", "USB"],      desc: "Safe Eject Flashdisk",                   kw: "cabut usb drive" },
                { keys: ["Click", "Privacy"],        desc: "Instant Mute Microphone",                kw: "mic kamera privasi" }
            ]
        }
    ]

    readonly property var computedColumns: {
        const q = filterQuery.trim().toLowerCase();
        if (!q) {
            const left = [];
            const right = [];
            for (let i = 0; i < allSections.length; i++) {
                if (allSections[i].col === 0) left.push(allSections[i]);
                else right.push(allSections[i]);
            }
            return { left: left, right: right };
        }

        const matchedSections = [];
        let totalItems = 0;
        for (let i = 0; i < allSections.length; i++) {
            const sec = allSections[i];
            const matched = [];
            const titleMatch = q.length >= 3 && sec.title.toLowerCase().indexOf(q) >= 0;
            for (let j = 0; j < sec.items.length; j++) {
                const it = sec.items[j];
                const hay = (it.keys.join(" ") + " " + it.desc + " " + (it.kw || "")).toLowerCase();
                if (titleMatch || hay.indexOf(q) >= 0) {
                    matched.push(it);
                }
            }
            if (matched.length > 0) {
                matchedSections.push({ title: sec.title, items: matched });
                totalItems += matched.length;
            }
        }

        // Single clean full-width column when results are compact; balanced 2 columns when larger
        if (matchedSections.length <= 1 || totalItems <= 7) {
            return { left: matchedSections, right: [] };
        }

        const left = [];
        const right = [];
        let leftWeight = 0;
        let rightWeight = 0;
        for (let k = 0; k < matchedSections.length; k++) {
            const s = matchedSections[k];
            const w = s.items.length + 1;
            if (leftWeight <= rightWeight) {
                left.push(s);
                leftWeight += w;
            } else {
                right.push(s);
                rightWeight += w;
            }
        }
        return { left: left, right: right };
    }

    readonly property var leftSections: computedColumns.left
    readonly property var rightSections: computedColumns.right
    readonly property bool hasResults: leftSections.length > 0 || rightSections.length > 0

    onVisibleChanged: {
        if (visible) {
            filterQuery = "";
            searchField.text = "";
            focusTimer.restart();
        }
    }

    Timer {
        id: focusTimer
        interval: 35
        repeat: false
        onTriggered: {
            if (win.visible) searchField.forceActiveFocus();
        }
    }

    component SectionBlock: ColumnLayout {
        id: secRoot
        property var sectionData
        Layout.fillWidth: true
        spacing: 6

        Text {
            text: secRoot.sectionData.title
            color: ThemeState.hiAccent
            font.family: ThemeState.fontFamily
            font.pixelSize: 11
            font.letterSpacing: 1.0
            font.weight: Font.Bold
            Layout.topMargin: 2
        }

        Column {
            Layout.fillWidth: true
            spacing: 4

            Repeater {
                model: secRoot.sectionData.items

                Rectangle {
                    id: kbRow
                    required property var modelData
                    width: parent.width
                    height: 30
                    radius: 0
                    color: kbHover.hovered ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg
                    border.width: 1
                    border.color: kbHover.hovered ? ThemeState.hiAccent : ThemeState.flyoutSubBorder

                    HoverHandler {
                        id: kbHover
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Row {
                            spacing: 4

                            Repeater {
                                model: kbRow.modelData.keys

                                Rectangle {
                                    required property string modelData
                                    readonly property bool isSuper: modelData === "Super"
                                    implicitWidth: capTxt.implicitWidth + 10
                                    height: 20
                                    radius: 0
                                    color: isSuper ? ThemeState.hiAccent : ThemeState.flyoutCardBg
                                    border.width: isSuper ? 0 : 1
                                    border.color: ThemeState.flyoutBorder

                                    Text {
                                        id: capTxt
                                        anchors.centerIn: parent
                                        text: parent.modelData
                                        color: parent.isSuper ? ThemeState.hiAccentText : ThemeState.text
                                        font.family: ThemeState.fontMono
                                        font.pixelSize: 10
                                        font.weight: parent.isSuper ? Font.Bold : Font.Medium
                                    }
                                }
                            }
                        }

                        Text {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignRight
                            text: kbRow.modelData.desc
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }

    // Dimmed click-outside backdrop
    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.74)
        opacity: win.visible ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        MouseArea {
            anchors.fill: parent
            onClicked: ThemeState.closeKeybinds()
        }

        // Centered Metro Cheat-Sheet Card
        Rectangle {
            id: card
            anchors.centerIn: parent
            width: Math.min(parent.width - 80, 960)
            height: Math.min(parent.height - 80, 760)
            radius: 0
            color: ThemeState.flyoutBg
            border.width: 1
            border.color: ThemeState.hiAccent

            MouseArea {
                anchors.fill: parent
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 24
                spacing: 14

                // === HEADER ===
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    Text {
                        text: "keybinds"
                        color: ThemeState.text
                        font.family: ThemeState.fontLight
                        font.pixelSize: 28
                        font.weight: Font.Light
                    }

                    Item { Layout.fillWidth: true }

                    // Instant Filter Input
                    TextField {
                        id: searchField
                        Layout.preferredWidth: 280
                        implicitHeight: 34
                        placeholderText: "Cari shortcut (mis. hdmi, ss, pin, game)..."
                        placeholderTextColor: ThemeState.textMuted
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        leftPadding: 10
                        rightPadding: 10
                        background: Rectangle {
                            color: ThemeState.flyoutItemBg
                            border.width: 1
                            border.color: searchField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                            radius: 0
                        }
                        onTextEdited: win.filterQuery = text
                        Keys.onEscapePressed: {
                            if (searchField.text.length > 0) {
                                searchField.text = "";
                                win.filterQuery = "";
                            } else {
                                ThemeState.closeKeybinds();
                            }
                        }
                    }

                    Rectangle {
                        width: 34
                        height: 34
                        radius: 0
                        color: closeM.containsMouse ? ThemeState.closeHoverBg : ThemeState.flyoutCardBg

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: closeM.containsMouse ? ThemeState.closeHoverFg : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: closeM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.closeKeybinds()
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: ThemeState.flyoutSubBorder
                }

                // === DYNAMIC 1-OR-2 COLUMN METRO GRID (NEVER LOPSIDED ON SEARCH) ===
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    Flickable {
                        id: kbFlick
                        visible: win.hasResults
                        anchors.fill: parent
                        clip: true
                        flickableDirection: Flickable.VerticalFlick
                        contentWidth: width
                        contentHeight: Math.max(colsRow.height, colsRow.implicitHeight) + 12
                        boundsBehavior: Flickable.StopAtBounds

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: function(ev) {
                                const maxY = Math.max(0, kbFlick.contentHeight - kbFlick.height);
                                if (maxY <= 0) return;
                                let dy = ev.pixelDelta.y;
                                if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 100.0;
                                kbFlick.contentY = Math.max(0, Math.min(maxY, kbFlick.contentY - dy));
                                ev.accepted = true;
                            }
                        }

                        ScrollBar.vertical: ScrollBar {
                            width: 4
                            policy: ScrollBar.AsNeeded
                            contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                        }

                        RowLayout {
                            id: colsRow
                            width: parent.width - 10
                            spacing: 22

                            // Left Column (spans full width cleanly when rightSections is empty)
                            ColumnLayout {
                                visible: win.leftSections.length > 0
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.alignment: Qt.AlignTop
                                spacing: 14

                                Repeater {
                                    model: win.leftSections
                                    SectionBlock {
                                        required property var modelData
                                        sectionData: modelData
                                    }
                                }
                            }

                            // Right Column (auto-hidden when compact search results fit cleanly in 1 column)
                            ColumnLayout {
                                visible: win.rightSections.length > 0
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.alignment: Qt.AlignTop
                                spacing: 14

                                Repeater {
                                    model: win.rightSections
                                    SectionBlock {
                                        required property var modelData
                                        sectionData: modelData
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        visible: !win.hasResults
                        anchors.centerIn: parent
                        text: "No matching keybind"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 17
                        font.weight: Font.Light
                    }
                }
            }
        }
    }
}
