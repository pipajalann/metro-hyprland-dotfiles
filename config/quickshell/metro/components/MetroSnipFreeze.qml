import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../services"

PanelWindow {
    id: win

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "#000000"
    visible: ThemeState.snipFreezeOpen

    WlrLayershell.namespace: "metro-snip-freeze"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    readonly property string ocrScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/ocr-screen.sh"
    readonly property string colorScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/color-picker.sh"
    readonly property string recScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/screenrecord.sh"

    property string activeMode: "area" // "area" | "full" | "scroll" | "ocr" | "translate" | "ruler" | "record"
    property bool dragging: false
    property bool hasLockedSelection: false
    property real startX: 0
    property real startY: 0
    property real curX: 0
    property real curY: 0

    readonly property real selX: Math.min(startX, curX)
    readonly property real selY: Math.min(startY, curY)
    readonly property real selW: Math.abs(curX - startX)
    readonly property real selH: Math.abs(curY - startY)
    readonly property bool hasSelection: (dragging || hasLockedSelection) && selW > 4 && selH > 4
    readonly property bool showActionBar: hasLockedSelection && !dragging && selW > 4 && selH > 4

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function initFromState() {
        const raw = ThemeState.snipFreezeMode || "area";
        if (raw === "ocr" || raw === "translate" || raw === "ruler" || raw === "record" || raw === "full" || raw === "scroll") {
            activeMode = raw;
        } else {
            activeMode = "area";
        }
        dragging = false;
        hasLockedSelection = false;
        startX = 0;
        startY = 0;
        curX = 0;
        curY = 0;
        if (activeMode === "full") {
            selectFullScreen();
        }
    }

    function selectFullScreen() {
        activeMode = "full";
        dragging = false;
        startX = 0;
        startY = 0;
        curX = win.width;
        curY = win.height;
        hasLockedSelection = true;
    }

    function clearSelection() {
        dragging = false;
        hasLockedSelection = false;
        startX = 0;
        startY = 0;
        curX = 0;
        curY = 0;
    }

    function computePixelRect() {
        const imgW = freezeImg.implicitWidth > 0 ? freezeImg.implicitWidth : win.width;
        const imgH = freezeImg.implicitHeight > 0 ? freezeImg.implicitHeight : win.height;
        const sx = imgW / Math.max(1, win.width);
        const sy = imgH / Math.max(1, win.height);
        const px = Math.max(0, Math.round(selX * sx));
        const py = Math.max(0, Math.round(selY * sy));
        const pw = Math.max(1, Math.min(imgW - px, Math.round(selW * sx)));
        const ph = Math.max(1, Math.min(imgH - py, Math.round(selH * sy)));
        return { px: px, py: py, pw: pw, ph: ph };
    }

    function formatAspectRatio(w, h) {
        const rw = Math.round(w);
        const rh = Math.round(h);
        if (rw <= 0 || rh <= 0) return "";
        const r = rw / rh;
        const std = [
            { v: 1.0,      s: "1:1" },
            { v: 16 / 9,   s: "16:9" },
            { v: 9 / 16,   s: "9:16" },
            { v: 16 / 10,  s: "16:10" },
            { v: 4 / 3,    s: "4:3" },
            { v: 3 / 4,    s: "3:4" },
            { v: 3 / 2,    s: "3:2" },
            { v: 2 / 3,    s: "2:3" },
            { v: 21 / 9,   s: "21:9" },
            { v: 5 / 4,    s: "5:4" },
            { v: 4 / 5,    s: "4:5" },
            { v: 2 / 1,    s: "2:1" }
        ];
        for (let i = 0; i < std.length; i++) {
            if (Math.abs(r - std[i].v) / std[i].v <= 0.015) return std[i].s;
        }
        return r >= 1 ? (r.toFixed(2) + ":1") : ("1:" + (1 / r).toFixed(2));
    }

    function copyMeasure(text, label) {
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", text]);
        ThemeState.showToast("Copied " + label + ": " + text);
        closeAndCleanup(true);
    }

    function closeAndCleanup(deleteTemp) {
        const p = ThemeState.snipFreezePath;
        clearSelection();
        ThemeState.closeSnipFreeze();
        if (deleteTemp && p && p.length > 0) {
            Quickshell.execDetached(["rm", "-f", p]);
        }
        return p;
    }

    function cancelSnip() {
        closeAndCleanup(true);
    }

    function runCopyOnly() {
        if (!hasSelection) return;
        const r = computePixelRect();
        const src = closeAndCleanup(false);
        const isFull = (activeMode === "full");
        const cmd = isFull
            ? (
                "wl-copy --type image/png < \"$1\" && " +
                "\"$HOME/.local/bin/metro-core\" clip-store store-image \"$1\" >/dev/null 2>&1; " +
                "rm -f \"$1\"; " +
                "qs ipc -c metro call metro showToast 'Copied to clipboard' >/dev/null 2>&1 || true"
            )
            : (
                "CROP=\"/tmp/metro-copy-$$-$(date +%s%N).png\"; " +
                "magick \"$1\" -crop \"${2}x${3}+${4}+${5}\" +repage \"$CROP\" && " +
                "rm -f \"$1\" && " +
                "wl-copy --type image/png < \"$CROP\" && " +
                "\"$HOME/.local/bin/metro-core\" clip-store store-image \"$CROP\" >/dev/null 2>&1; " +
                "rm -f \"$CROP\"; " +
                "qs ipc -c metro call metro showToast 'Copied to clipboard' >/dev/null 2>&1 || true"
            );
        Quickshell.execDetached(["sh", "-c", cmd, "sh", src, String(r.pw), String(r.ph), String(r.px), String(r.py)]);
    }

    function runSave() {
        if (!hasSelection) return;
        const r = computePixelRect();
        const src = closeAndCleanup(false);
        const isFull = (activeMode === "full");
        const cropStep = isFull
            ? "mv \"$1\" \"$OUT\""
            : "magick \"$1\" -crop \"${2}x${3}+${4}+${5}\" +repage \"$OUT\" && rm -f \"$1\"";
        const cmd =
            "OUT=\"$HOME/Pictures/Screenshots/screenshot-$(date +%Y%m%d-%H%M%S).png\"; " +
            "mkdir -p \"$HOME/Pictures/Screenshots\" && " +
            cropStep + " && " +
            "wl-copy --type image/png < \"$OUT\" && " +
            "\"$HOME/.local/bin/metro-core\" clip-store store-image \"$OUT\" >/dev/null 2>&1; " +
            "qs ipc -c metro call metro showToast 'Saved to Pictures/Screenshots' >/dev/null 2>&1 || true";
        Quickshell.execDetached(["sh", "-c", cmd, "sh", src, String(r.pw), String(r.ph), String(r.px), String(r.py)]);
    }

    // Edit opens in /tmp only — never clutters ~/Pictures/Screenshots unless the user explicitly clicks Save!
    function runEdit() {
        if (!hasSelection) return;
        const r = computePixelRect();
        const src = closeAndCleanup(false);
        const isFull = (activeMode === "full");
        const cropStep = isFull
            ? "mv \"$1\" \"$TMP\""
            : "magick \"$1\" -crop \"${2}x${3}+${4}+${5}\" +repage \"$TMP\" && rm -f \"$1\"";
        const cmd =
            "TMP=\"/tmp/metro-edit-$$-$(date +%s%N).png\"; " +
            cropStep + " && " +
            "qs ipc -c metro call metro openScreenshotEditor \"$TMP\"";
        Quickshell.execDetached(["sh", "-c", cmd, "sh", src, String(r.pw), String(r.ph), String(r.px), String(r.py)]);
    }

    function runStartScroll() {
        if (!hasSelection) return;
        const maxW = Math.max(1, Math.round(win.width));
        const maxH = Math.max(1, Math.round(win.height));
        const lx = Math.max(0, Math.min(maxW - 40, Math.round(selX)));
        const ly = Math.max(0, Math.min(maxH - 40, Math.round(selY)));
        const lw = Math.min(maxW - lx, Math.max(40, Math.round(selW)));
        const lh = Math.min(maxH - ly, Math.max(40, Math.round(selH)));
        closeAndCleanup(true);
        ThemeState.startScrollCapture(lx, ly, lw, lh);
    }

    function runOcr() {
        if (!hasSelection) return;
        const r = computePixelRect();
        const src = closeAndCleanup(false);
        const isFull = (activeMode === "full");
        const cmd = isFull
            ? "\"$HOME/.config/quickshell/metro/scripts/ocr-screen.sh\" file \"$1\" --delete"
            : (
                "CROP=\"/tmp/metro-ocr-crop-$$-$(date +%s%N).png\"; " +
                "magick \"$1\" -crop \"${2}x${3}+${4}+${5}\" +repage \"$CROP\" && " +
                "rm -f \"$1\" && " +
                "\"$HOME/.config/quickshell/metro/scripts/ocr-screen.sh\" file \"$CROP\" --delete"
            );
        Quickshell.execDetached(["sh", "-c", cmd, "sh", src, String(r.pw), String(r.ph), String(r.px), String(r.py)]);
    }

    function runTranslate() {
        if (!hasSelection) return;
        const r = computePixelRect();
        const lx = Math.max(0, Math.round(selX));
        const ly = Math.max(0, Math.round(selY));
        const lw = Math.max(40, Math.round(selW));
        const lh = Math.max(24, Math.round(selH));
        const rectArg = lx + "," + ly + "," + lw + "," + lh;
        const src = closeAndCleanup(false);
        const isFull = (activeMode === "full");
        const cmd = isFull
            ? "\"$HOME/.config/quickshell/metro/scripts/ocr-screen.sh\" file \"$1\" --delete --translate --rect \"$6\""
            : (
                "CROP=\"/tmp/metro-ocr-crop-$$-$(date +%s%N).png\"; " +
                "magick \"$1\" -crop \"${2}x${3}+${4}+${5}\" +repage \"$CROP\" && " +
                "rm -f \"$1\" && " +
                "\"$HOME/.config/quickshell/metro/scripts/ocr-screen.sh\" file \"$CROP\" --delete --translate --rect \"$6\""
            );
        ThemeState.showToast("Scanning & translating...");
        Quickshell.execDetached(["sh", "-c", cmd, "sh", src, String(r.pw), String(r.ph), String(r.px), String(r.py), rectArg]);
    }

    function runQrScan() {
        if (!hasSelection) return;
        const r = computePixelRect();
        const lx = Math.max(0, Math.round(selX));
        const ly = Math.max(0, Math.round(selY));
        const src = closeAndCleanup(false);
        const isFull = (activeMode === "full");
        const cmd = isFull
            ? "qs ipc -c metro call metro openQrScanAt \"$1\" true \"$6\" \"$7\""
            : (
                "CROP=\"/tmp/metro-qr-crop-$$-$(date +%s%N).png\"; " +
                "magick \"$1\" -crop \"${2}x${3}+${4}+${5}\" +repage \"$CROP\" && " +
                "rm -f \"$1\" && " +
                "qs ipc -c metro call metro openQrScanAt \"$CROP\" true \"$6\" \"$7\""
            );
        Quickshell.execDetached(["sh", "-c", cmd, "sh", src, String(r.pw), String(r.ph), String(r.px), String(r.py), String(lx), String(ly)]);
    }

    function runColorPicker() {
        closeAndCleanup(true);
        Quickshell.execDetached(["sh", "-c", "sleep 0.14 && \"$1\"", "sh", win.colorScriptPath]);
    }

    function runRecordFull() {
        closeAndCleanup(true);
        if (ThemeState.isRecording) {
            Quickshell.execDetached([win.recScriptPath, "stop"]);
        } else {
            Quickshell.execDetached([win.recScriptPath, "start", "screen"]);
        }
    }

    function runRecordArea() {
        if (!hasSelection) return;
        const lx = Math.max(0, Math.round(selX));
        const ly = Math.max(0, Math.round(selY));
        // H.264 encoders require even dimensions
        let lw = Math.max(2, Math.round(selW));
        let lh = Math.max(2, Math.round(selH));
        if (lw % 2 !== 0) lw -= 1;
        if (lh % 2 !== 0) lh -= 1;
        const geom = lx + "," + ly + " " + lw + "x" + lh;
        closeAndCleanup(true);
        Quickshell.execDetached([win.recScriptPath, "start", "area", geom]);
    }

    Component.onCompleted: {
        if (visible) initFromState();
    }

    onVisibleChanged: {
        if (visible) {
            initFromState();
            rootItem.forceActiveFocus();
        }
    }

    Connections {
        target: ThemeState
        function onSnipFreezePathChanged() {
            if (win.visible && ThemeState.snipFreezePath.length > 0) {
                win.initFromState();
                rootItem.forceActiveFocus();
            }
        }
    }

    Item {
        id: rootItem
        anchors.fill: parent
        focus: true

        Component.onCompleted: forceActiveFocus()

        Keys.onEscapePressed: win.cancelSnip()
        Keys.onReturnPressed: {
            if (!win.showActionBar) return;
            if (win.activeMode === "record") {
                win.runRecordArea();
            } else if (win.activeMode === "scroll") {
                win.runStartScroll();
            } else {
                win.runCopyOnly();
            }
        }
        Keys.onEnterPressed: {
            if (!win.showActionBar) return;
            if (win.activeMode === "record") {
                win.runRecordArea();
            } else if (win.activeMode === "scroll") {
                win.runStartScroll();
            } else {
                win.runCopyOnly();
            }
        }
        Keys.onPressed: function(event) {
            if (!win.showActionBar || win.activeMode === "record" || win.activeMode === "scroll") return;
            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) {
                win.runSave();
                event.accepted = true;
            } else if (event.key === Qt.Key_E) {
                win.runEdit();
                event.accepted = true;
            } else if (event.key === Qt.Key_T) {
                win.runOcr();
                event.accepted = true;
            }
        }

        // Frozen screenshot backdrop
        Image {
            id: freezeImg
            anchors.fill: parent
            source: ThemeState.snipFreezePath.length > 0 ? ("file://" + ThemeState.snipFreezePath) : ""
            fillMode: Image.Stretch
            cache: false
            asynchronous: false
        }

        // Dimmed overlay outside selection
        Rectangle {
            visible: !win.hasSelection
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.44)
        }

        // 4-rect cutout dim when selection exists
        Rectangle {
            visible: win.hasSelection
            x: 0; y: 0
            width: parent.width
            height: win.selY
            color: Qt.rgba(0, 0, 0, 0.48)
        }
        Rectangle {
            visible: win.hasSelection
            x: 0; y: win.selY + win.selH
            width: parent.width
            height: Math.max(0, parent.height - (win.selY + win.selH))
            color: Qt.rgba(0, 0, 0, 0.48)
        }
        Rectangle {
            visible: win.hasSelection
            x: 0; y: win.selY
            width: win.selX
            height: win.selH
            color: Qt.rgba(0, 0, 0, 0.48)
        }
        Rectangle {
            visible: win.hasSelection
            x: win.selX + win.selW
            y: win.selY
            width: Math.max(0, parent.width - (win.selX + win.selW))
            height: win.selH
            color: Qt.rgba(0, 0, 0, 0.48)
        }

        // Crisp 0px Metro selection border (crimson in record mode, accent otherwise)
        Rectangle {
            visible: win.hasSelection
            x: win.selX
            y: win.selY
            width: win.selW
            height: win.selH
            color: "transparent"
            border.width: 2
            border.color: win.activeMode === "record" ? "#e51400" : ThemeState.accentColor
            radius: 0

            // Live Pixel Ruler Ticks + Diagonal Guide (shown in Ruler mode)
            Canvas {
                id: rulerCanvas
                visible: win.activeMode === "ruler" && win.hasSelection
                anchors.fill: parent
                onWidthChanged: if (visible) requestPaint()
                onHeightChanged: if (visible) requestPaint()
                onVisibleChanged: if (visible) requestPaint()
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);
                    const w = Math.round(width);
                    const h = Math.round(height);
                    if (w < 8 || h < 8) return;

                    // Subtle diagonal & center crosshair
                    ctx.strokeStyle = "rgba(0, 171, 169, 0.55)";
                    ctx.lineWidth = 1;
                    ctx.setLineDash([4, 4]);
                    ctx.beginPath();
                    ctx.moveTo(0, 0);
                    ctx.lineTo(w, h);
                    ctx.moveTo(Math.round(w / 2), 0);
                    ctx.lineTo(Math.round(w / 2), h);
                    ctx.moveTo(0, Math.round(h / 2));
                    ctx.lineTo(w, Math.round(h / 2));
                    ctx.stroke();
                    ctx.setLineDash([]);

                    // Top horizontal ruler ticks (every 10px, 50px, 100px)
                    ctx.strokeStyle = "rgba(255, 255, 255, 0.9)";
                    ctx.fillStyle = "rgba(255, 255, 255, 0.92)";
                    ctx.font = "10px Hack, monospace";
                    ctx.beginPath();
                    for (let x = 10; x < w; x += 10) {
                        const len = (x % 100 === 0) ? 12 : ((x % 50 === 0) ? 8 : 4);
                        ctx.moveTo(x + 0.5, 0);
                        ctx.lineTo(x + 0.5, len);
                    }
                    // Left vertical ruler ticks
                    for (let y = 10; y < h; y += 10) {
                        const len = (y % 100 === 0) ? 12 : ((y % 50 === 0) ? 8 : 4);
                        ctx.moveTo(0, y + 0.5);
                        ctx.lineTo(len, y + 0.5);
                    }
                    ctx.stroke();

                    // 100px numeric labels
                    for (let x = 100; x < w - 24; x += 100) {
                        ctx.fillText(String(x), x + 3, 21);
                    }
                    for (let y = 100; y < h - 10; y += 100) {
                        ctx.fillText(String(y), 14, y + 4);
                    }
                }
            }
        }

        // Size & Aspect Ratio indicator badge (click to copy dimensions!)
        Rectangle {
            visible: win.hasSelection && win.activeMode !== "full"
            z: 22
            x: Math.min(parent.width - width - 8, Math.max(8, win.selX))
            y: win.selY >= 28 ? (win.selY - 26) : (win.selY + 6)
            width: sizeLbl.implicitWidth + 14
            height: 22
            color: sizeBadgeM.containsMouse ? ThemeState.accentColor : ThemeState.popupBg
            radius: 0

            Text {
                id: sizeLbl
                anchors.centerIn: parent
                text: {
                    const rw = Math.round(win.selW);
                    const rh = Math.round(win.selH);
                    const ar = win.formatAspectRatio(rw, rh);
                    if (win.activeMode === "ruler") {
                        const diag = Math.round(Math.sqrt(rw * rw + rh * rh));
                        return rw + " × " + rh + " px  •  " + ar + "  •  diag " + diag + " px  •  (" + Math.round(win.selX) + ", " + Math.round(win.selY) + ")";
                    }
                    return rw + " × " + rh + (ar ? ("  •  " + ar) : "");
                }
                color: "#ffffff"
                font.family: ThemeState.fontMono
                font.pixelSize: 11
            }

            MouseArea {
                id: sizeBadgeM
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: win.copyMeasure(Math.round(win.selW) + "x" + Math.round(win.selH), "size")
            }
        }

        // Fullscreen drag MouseArea (underneath top toolbar & floating action bar)
        MouseArea {
            anchors.fill: parent
            z: 5
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.CrossCursor
            onPressed: function(mouse) {
                if (mouse.button === Qt.RightButton) {
                    if (win.hasLockedSelection) {
                        win.clearSelection();
                        if (win.activeMode === "full") win.activeMode = "area";
                    } else {
                        win.cancelSnip();
                    }
                    return;
                }
                if (win.activeMode === "full") {
                    win.activeMode = "area";
                }
                win.hasLockedSelection = false;
                win.startX = mouse.x;
                win.startY = mouse.y;
                win.curX = mouse.x;
                win.curY = mouse.y;
                win.dragging = true;
            }
            onPositionChanged: function(mouse) {
                if (win.dragging) {
                    win.curX = Math.max(0, Math.min(width, mouse.x));
                    win.curY = Math.max(0, Math.min(height, mouse.y));
                }
            }
            onReleased: function(mouse) {
                if (mouse.button !== Qt.LeftButton || !win.dragging) return;
                win.dragging = false;
                if (win.selW < 6 || win.selH < 6) {
                    win.clearSelection();
                    return;
                }
                if (win.activeMode === "ocr") {
                    win.hasLockedSelection = true;
                    win.runOcr();
                    return;
                }
                if (win.activeMode === "translate") {
                    win.hasLockedSelection = true;
                    win.runTranslate();
                    return;
                }
                win.hasLockedSelection = true;
            }
        }

        // =========================================================
        // TOP FLOATING MODE TOOLBAR (z: 20)
        // =========================================================
        Column {
            id: topHub
            z: 20
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: 12
            spacing: 6

            Rectangle {
                id: modeBar
                anchors.horizontalCenter: parent.horizontalCenter
                width: modeRow.implicitWidth + 16
                height: 46
                color: ThemeState.flyoutBg
                border.width: 1
                border.color: ThemeState.flyoutBorder
                radius: 0

                Row {
                    id: modeRow
                    anchors.centerIn: parent
                    spacing: 6

                    // Area
                    Rectangle {
                        readonly property bool isAct: win.activeMode === "area"
                        width: areaR.implicitWidth + 18
                        height: 34
                        radius: 0
                        color: isAct ? ThemeState.accentColor : (areaM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                        Row {
                            id: areaR
                            anchors.centerIn: parent
                            spacing: 7

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                source: win.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (parent.parent.isAct ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2"><rect x="3" y="3" width="18" height="18" stroke-dasharray="4 3"/></svg>'
                                )
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Area"
                                color: parent.parent.isAct ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: parent.parent.isAct ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: areaM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (win.activeMode === "full") win.clearSelection();
                                win.activeMode = "area";
                            }
                        }
                    }

                    // Full Screen
                    Rectangle {
                        readonly property bool isAct: win.activeMode === "full"
                        width: fullR.implicitWidth + 18
                        height: 34
                        radius: 0
                        color: isAct ? ThemeState.accentColor : (fullM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                        Row {
                            id: fullR
                            anchors.centerIn: parent
                            spacing: 7

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                source: win.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (parent.parent.isAct ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2"><rect x="2" y="3" width="20" height="14"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/></svg>'
                                )
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Full"
                                color: parent.parent.isAct ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: parent.parent.isAct ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: fullM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.selectFullScreen()
                        }
                    }

                    // Scroll (Long Screenshot)
                    Rectangle {
                        id: scrollModeBtn
                        readonly property bool isAct: win.activeMode === "scroll"
                        width: scrollR.implicitWidth + 18
                        height: 34
                        radius: 0
                        color: scrollModeBtn.isAct ? ThemeState.accentColor : (scrollM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                        Row {
                            id: scrollR
                            anchors.centerIn: parent
                            spacing: 7

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                source: win.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (scrollModeBtn.isAct ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2"><rect x="4" y="2" width="16" height="20"/><line x1="12" y1="6" x2="12" y2="17"/><polyline points="8 13 12 17 16 13"/></svg>'
                                )
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Scroll"
                                color: scrollModeBtn.isAct ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: scrollModeBtn.isAct ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: scrollM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (win.activeMode === "full") win.clearSelection();
                                win.activeMode = "scroll";
                            }
                        }
                    }

                    // OCR (Scan Text)
                    Rectangle {
                        readonly property bool isAct: win.activeMode === "ocr"
                        width: ocrR.implicitWidth + 18
                        height: 34
                        radius: 0
                        color: isAct ? ThemeState.accentColor : (ocrM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                        Row {
                            id: ocrR
                            anchors.centerIn: parent
                            spacing: 7

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                source: win.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (parent.parent.isAct ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2"><polyline points="4 8 4 4 8 4"/><polyline points="16 4 20 4 20 8"/><polyline points="20 16 20 20 16 20"/><polyline points="8 20 4 20 4 16"/><line x1="8" y1="10" x2="16" y2="10"/><line x1="8" y1="14" x2="13" y2="14"/></svg>'
                                )
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "OCR"
                                color: parent.parent.isAct ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: parent.parent.isAct ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: ocrM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (win.hasLockedSelection) {
                                    win.runOcr();
                                } else {
                                    win.activeMode = "ocr";
                                }
                            }
                        }
                    }

                    // Color Picker
                    Rectangle {
                        width: colR.implicitWidth + 18
                        height: 34
                        radius: 0
                        color: colM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                        Row {
                            id: colR
                            anchors.centerIn: parent
                            spacing: 7

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                source: win.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (colM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2"><path d="M12 2.7l5.7 5.7a8 8 0 1 1-11.4 0L12 2.7z"/></svg>'
                                )
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Color"
                                color: colM.containsMouse ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: Font.Medium
                            }
                        }

                        MouseArea {
                            id: colM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.runColorPicker()
                        }
                    }

                    // Screen Ruler (Pixel Measure)
                    Rectangle {
                        id: rulerModeBtn
                        readonly property bool isAct: win.activeMode === "ruler"
                        width: rulerR.implicitWidth + 18
                        height: 34
                        radius: 0
                        color: rulerModeBtn.isAct ? ThemeState.accentColor : (rulerM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                        Row {
                            id: rulerR
                            anchors.centerIn: parent
                            spacing: 7

                            Image {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 15; height: 15; sourceSize: Qt.size(30, 30)
                                source: win.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (rulerModeBtn.isAct ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2"><rect x="2" y="7" width="20" height="10"/><line x1="6" y1="7" x2="6" y2="12"/><line x1="10" y1="7" x2="10" y2="10"/><line x1="14" y1="7" x2="14" y2="12"/><line x1="18" y1="7" x2="18" y2="10"/></svg>'
                                )
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Ruler"
                                color: rulerModeBtn.isAct ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: rulerModeBtn.isAct ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: rulerM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (win.activeMode === "full") win.clearSelection();
                                win.activeMode = "ruler";
                            }
                        }
                    }

                    // Record (Full or Area)
                    Rectangle {
                        readonly property bool isAct: win.activeMode === "record" || ThemeState.isRecording
                        width: recR.implicitWidth + 18
                        height: 34
                        radius: 0
                        color: isAct ? "#e51400" : (recM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg)

                        Row {
                            id: recR
                            anchors.centerIn: parent
                            spacing: 7

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 8; height: 8; radius: 0
                                color: (parent.parent.isAct || recM.containsMouse) ? "#ffffff" : "#e51400"
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: ThemeState.isRecording ? "Stop Rec" : "Record"
                                color: (parent.parent.isAct || recM.containsMouse) ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: parent.parent.isAct ? Font.DemiBold : Font.Medium
                            }
                        }

                        MouseArea {
                            id: recM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (ThemeState.isRecording) {
                                    win.runRecordFull();
                                } else {
                                    win.clearSelection();
                                    win.activeMode = "record";
                                }
                            }
                        }
                    }

                    // Divider
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 1
                        height: 22
                        color: ThemeState.flyoutSubBorder
                    }

                    // Close
                    Rectangle {
                        width: 34
                        height: 34
                        radius: 0
                        color: closeM.containsMouse ? "#e51400" : "transparent"

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: closeM.containsMouse ? "#ffffff" : ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: closeM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.cancelSnip()
                        }
                    }
                }
            }

            // Compact Record sub-bar (visible in Record mode before area selection)
            Rectangle {
                visible: win.activeMode === "record" && !win.showActionBar
                anchors.horizontalCenter: parent.horizontalCenter
                width: recFullTxt.implicitWidth + 28
                height: 36
                color: recFullM.containsMouse ? "#e51400" : ThemeState.flyoutBg
                border.width: 1
                border.color: "#e51400"
                radius: 0

                Text {
                    id: recFullTxt
                    anchors.centerIn: parent
                    text: "Record Full Screen"
                    color: recFullM.containsMouse ? "#ffffff" : ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }

                MouseArea {
                    id: recFullM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.runRecordFull()
                }
            }
        }

        // =========================================================
        // FLOATING SELECTION ACTION BAR (Copy / Save / Edit / OCR)
        // =========================================================
        Rectangle {
            id: actionBar
            z: 25
            visible: win.showActionBar
            width: actionRow.implicitWidth + 14
            height: 42
            color: ThemeState.flyoutBg
            border.width: 1
            border.color: win.activeMode === "record" ? "#e51400" : ThemeState.accentColor
            radius: 0

            x: {
                if (win.activeMode === "full") {
                    return Math.round((win.width - width) / 2);
                }
                const preferred = win.selX + win.selW - width;
                return Math.max(10, Math.min(win.width - width - 10, preferred));
            }
            y: {
                if (win.activeMode === "full") {
                    return 66;
                }
                const below = win.selY + win.selH + 8;
                if (below + height <= win.height - 10) return below;
                const above = win.selY - height - 8;
                if (above >= 66) return above;
                return Math.max(66, Math.min(win.height - height - 10, win.selY + 10));
            }

            Row {
                id: actionRow
                anchors.centerIn: parent
                spacing: 6

                // === SCREENSHOT ACTIONS (Area / Full) ===
                Rectangle {
                    visible: win.activeMode !== "record" && win.activeMode !== "scroll" && win.activeMode !== "ruler"
                    width: copyTxt.implicitWidth + 20
                    height: 30
                    radius: 0
                    color: copyM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                    Text {
                        id: copyTxt
                        anchors.centerIn: parent
                        text: "Copy"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: copyM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runCopyOnly()
                    }
                }

                Rectangle {
                    visible: win.activeMode !== "record" && win.activeMode !== "scroll" && win.activeMode !== "ruler"
                    width: saveTxt.implicitWidth + 18
                    height: 30
                    radius: 0
                    color: saveM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        id: saveTxt
                        anchors.centerIn: parent
                        text: "Save"
                        color: saveM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: saveM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runSave()
                    }
                }

                Rectangle {
                    visible: win.activeMode !== "record" && win.activeMode !== "scroll" && win.activeMode !== "ruler"
                    width: editTxt.implicitWidth + 18
                    height: 30
                    radius: 0
                    color: editM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        id: editTxt
                        anchors.centerIn: parent
                        text: "Edit"
                        color: editM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: editM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runEdit()
                    }
                }

                Rectangle {
                    visible: win.activeMode !== "record" && win.activeMode !== "scroll" && win.activeMode !== "ruler"
                    width: ocrActTxt.implicitWidth + 18
                    height: 30
                    radius: 0
                    color: ocrActM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        id: ocrActTxt
                        anchors.centerIn: parent
                        text: "OCR"
                        color: ocrActM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: ocrActM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runOcr()
                    }
                }

                Rectangle {
                    visible: win.activeMode !== "record" && win.activeMode !== "scroll" && win.activeMode !== "ruler"
                    width: trActTxt.implicitWidth + 18
                    height: 30
                    radius: 0
                    color: trActM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        id: trActTxt
                        anchors.centerIn: parent
                        text: "Translate"
                        color: trActM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: trActM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runTranslate()
                    }
                }

                Rectangle {
                    visible: win.activeMode !== "record" && win.activeMode !== "scroll" && win.activeMode !== "ruler"
                    width: qrActTxt.implicitWidth + 18
                    height: 30
                    radius: 0
                    color: qrActM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        id: qrActTxt
                        anchors.centerIn: parent
                        text: "QR"
                        color: qrActM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: qrActM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runQrScan()
                    }
                }

                // === SCREEN RULER ACTIONS ===
                Rectangle {
                    visible: win.activeMode === "ruler"
                    width: copyDimTxt.implicitWidth + 20
                    height: 30
                    radius: 0
                    color: copyDimM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                    Text {
                        id: copyDimTxt
                        anchors.centerIn: parent
                        text: "Copy " + Math.round(win.selW) + "×" + Math.round(win.selH)
                        color: "#ffffff"
                        font.family: ThemeState.fontMono
                        font.pixelSize: 11
                        font.weight: Font.Bold
                    }

                    MouseArea {
                        id: copyDimM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.copyMeasure(Math.round(win.selW) + "x" + Math.round(win.selH), "size")
                    }
                }

                Rectangle {
                    visible: win.activeMode === "ruler"
                    width: copyCssTxt.implicitWidth + 18
                    height: 30
                    radius: 0
                    color: copyCssM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        id: copyCssTxt
                        anchors.centerIn: parent
                        text: "Copy CSS"
                        color: copyCssM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: copyCssM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.copyMeasure("width: " + Math.round(win.selW) + "px; height: " + Math.round(win.selH) + "px;", "CSS")
                    }
                }

                Rectangle {
                    visible: win.activeMode === "ruler"
                    width: copyCoordsTxt.implicitWidth + 18
                    height: 30
                    radius: 0
                    color: copyCoordsM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Text {
                        id: copyCoordsTxt
                        anchors.centerIn: parent
                        text: "Coords"
                        color: copyCoordsM.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: copyCoordsM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.copyMeasure(
                            "x=" + Math.round(win.selX) + ", y=" + Math.round(win.selY) +
                            ", w=" + Math.round(win.selW) + ", h=" + Math.round(win.selH),
                            "coords"
                        )
                    }
                }

                // === SCROLL CAPTURE ACTION ===
                Rectangle {
                    visible: win.activeMode === "scroll"
                    width: startScrollTxt.implicitWidth + 22
                    height: 30
                    radius: 0
                    color: startScrollM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                    Text {
                        id: startScrollTxt
                        anchors.centerIn: parent
                        text: "Start Scroll"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: startScrollM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runStartScroll()
                    }
                }

                // === RECORD AREA ACTION ===
                Rectangle {
                    visible: win.activeMode === "record"
                    width: startRecTxt.implicitWidth + 22
                    height: 30
                    radius: 0
                    color: "#e51400"

                    Text {
                        id: startRecTxt
                        anchors.centerIn: parent
                        text: "Start Rec"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runRecordArea()
                    }
                }

                // Cancel button
                Rectangle {
                    width: 30
                    height: 30
                    radius: 0
                    color: actCloseM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: actCloseM.containsMouse ? "#ffffff" : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: actCloseM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.cancelSnip()
                    }
                }
            }
        }
    }
}
