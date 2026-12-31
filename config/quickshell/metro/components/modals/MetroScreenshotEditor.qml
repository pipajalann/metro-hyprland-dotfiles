import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../services"

PanelWindow {
    id: editorWin

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: Qt.rgba(0, 0, 0, 0.84)
    visible: ThemeState.screenshotEditorOpen

    WlrLayershell.namespace: "metro-screenshot-editor"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property string toolMode: "pen" // "pen" | "rect" | "arrow"
    property color strokeColor: "#e51400"
    property int strokeWidth: 4
    property var strokes: [] // [{ type, color, width, points:[{x,y}], x1,y1,x2,y2 }]
    property var activeStroke: null
    property bool saving: false

    readonly property var colorChoices: ["#e51400", "#f0a30a", "#00aba9", "#1ba1e2", "#ffffff", "#000000"]

    Connections {
        target: ThemeState
        function onScreenshotEditorOpenChanged() {
            if (ThemeState.screenshotEditorOpen) {
                editorWin.strokes = [];
                editorWin.activeStroke = null;
                editorWin.saving = false;
                drawCanvas.requestPaint();
                keyScope.forceActiveFocus();
            }
        }
        function onScreenshotEditorPathChanged() {
            if (ThemeState.screenshotEditorOpen) {
                editorWin.strokes = [];
                editorWin.activeStroke = null;
                shotImg.source = "";
                shotImg.source = ThemeState.screenshotEditorPath ? ("file://" + ThemeState.screenshotEditorPath) : "";
                drawCanvas.requestPaint();
            }
        }
    }

    function undoLast() {
        if (strokes.length === 0) return;
        const next = strokes.slice(0, strokes.length - 1);
        strokes = next;
        drawCanvas.requestPaint();
    }

    function clearAll() {
        strokes = [];
        activeStroke = null;
        drawCanvas.requestPaint();
    }

    function copyOnly() {
        if (saving || !ThemeState.screenshotEditorPath) return;
        const srcPath = ThemeState.screenshotEditorPath;
        if (strokes.length === 0 && !activeStroke) {
            Quickshell.execDetached([
                "sh", "-c",
                "wl-copy --type image/png < \"$1\" && " +
                "\"$HOME/.local/bin/metro-core\" clip-store store-image \"$1\" >/dev/null 2>&1; " +
                "case \"$1\" in /tmp/metro-edit-*) rm -f \"$1\" ;; esac",
                "sh", srcPath
            ]);
            ThemeState.closeScreenshotEditor(true);
            ThemeState.showToast("Screenshot copied to clipboard");
            return;
        }
        saving = true;
        const tmpOut = "/tmp/metro-annot-" + Date.now() + ".png";
        const targetSz = Qt.size(Math.max(1, Math.round(canvasWrapper.imgW)), Math.max(1, Math.round(canvasWrapper.imgH)));
        const ok = stageItem.grabToImage(function(result) {
            const saved = result.saveToFile(tmpOut);
            editorWin.saving = false;
            if (saved) {
                Quickshell.execDetached([
                    "sh", "-c",
                    "wl-copy --type image/png < \"$1\" && " +
                    "\"$HOME/.local/bin/metro-core\" clip-store store-image \"$1\" >/dev/null 2>&1; " +
                    "rm -f \"$1\"; " +
                    "case \"$2\" in /tmp/metro-edit-*) rm -f \"$2\" ;; esac",
                    "sh", tmpOut, srcPath
                ]);
                ThemeState.closeScreenshotEditor(true);
                ThemeState.showToast("Annotation copied to clipboard");
            } else {
                ThemeState.showToast("Failed to copy annotation");
            }
        }, targetSz);
        if (!ok) {
            saving = false;
            ThemeState.showToast("Failed to process image");
        }
    }

    function saveAndCopy() {
        if (saving || !ThemeState.screenshotEditorPath) return;
        const srcPath = ThemeState.screenshotEditorPath;
        const isTemp = srcPath.indexOf("/tmp/metro-edit-") === 0;
        if (strokes.length === 0 && !activeStroke) {
            if (isTemp) {
                Quickshell.execDetached([
                    "sh", "-c",
                    "OUT=\"$HOME/Pictures/Screenshots/screenshot-$(date +%Y%m%d-%H%M%S).png\"; " +
                    "mkdir -p \"$HOME/Pictures/Screenshots\" && " +
                    "mv \"$1\" \"$OUT\" && " +
                    "wl-copy --type image/png < \"$OUT\" && " +
                    "\"$HOME/.local/bin/metro-core\" clip-store store-image \"$OUT\" >/dev/null 2>&1",
                    "sh", srcPath
                ]);
            } else {
                Quickshell.execDetached([
                    "sh", "-c",
                    "wl-copy --type image/png < \"$1\" && \"$HOME/.local/bin/metro-core\" clip-store store-image \"$1\" >/dev/null 2>&1",
                    "sh", srcPath
                ]);
            }
            ThemeState.closeScreenshotEditor(true);
            ThemeState.showToast("Screenshot saved & copied");
            return;
        }
        saving = true;
        const tmpOut = isTemp ? ("/tmp/metro-save-" + Date.now() + ".png") : srcPath;
        const targetSz = Qt.size(Math.max(1, Math.round(canvasWrapper.imgW)), Math.max(1, Math.round(canvasWrapper.imgH)));
        const ok = stageItem.grabToImage(function(result) {
            const saved = result.saveToFile(tmpOut);
            editorWin.saving = false;
            if (saved) {
                if (isTemp) {
                    Quickshell.execDetached([
                        "sh", "-c",
                        "OUT=\"$HOME/Pictures/Screenshots/screenshot-$(date +%Y%m%d-%H%M%S).png\"; " +
                        "mkdir -p \"$HOME/Pictures/Screenshots\" && " +
                        "mv \"$1\" \"$OUT\" && " +
                        "rm -f \"$2\" && " +
                        "wl-copy --type image/png < \"$OUT\" && " +
                        "\"$HOME/.local/bin/metro-core\" clip-store store-image \"$OUT\" >/dev/null 2>&1",
                        "sh", tmpOut, srcPath
                    ]);
                } else {
                    Quickshell.execDetached([
                        "sh", "-c",
                        "wl-copy --type image/png < \"$1\" && \"$HOME/.local/bin/metro-core\" clip-store store-image \"$1\" >/dev/null 2>&1",
                        "sh", tmpOut
                    ]);
                }
                ThemeState.closeScreenshotEditor(true);
                ThemeState.showToast("Annotation saved & copied");
            } else {
                ThemeState.showToast("Failed to save annotation");
            }
        }, targetSz);
        if (!ok) {
            saving = false;
            ThemeState.showToast("Failed to process image");
        }
    }

    function extractOcr() {
        if (!ThemeState.screenshotEditorPath) return;
        const p = ThemeState.screenshotEditorPath;
        const isTemp = p.indexOf("/tmp/metro-edit-") === 0;
        ThemeState.closeScreenshotEditor(true);
        ThemeState.showToast("Extracting text...");
        const cmd = isTemp
            ? [Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/ocr-screen.sh", "file", p, "--delete"]
            : [Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/ocr-screen.sh", "file", p];
        Quickshell.execDetached(cmd);
    }

    function drawArrowHead(ctx, x1, y1, x2, y2, headLen) {
        const angle = Math.atan2(y2 - y1, x2 - x1);
        ctx.beginPath();
        ctx.moveTo(x2, y2);
        ctx.lineTo(x2 - headLen * Math.cos(angle - Math.PI / 6), y2 - headLen * Math.sin(angle - Math.PI / 6));
        ctx.moveTo(x2, y2);
        ctx.lineTo(x2 - headLen * Math.cos(angle + Math.PI / 6), y2 - headLen * Math.sin(angle + Math.PI / 6));
        ctx.stroke();
    }

    function paintStroke(ctx, s) {
        if (!s) return;
        ctx.strokeStyle = s.color;
        ctx.lineWidth = s.width;
        ctx.lineCap = "round";
        ctx.lineJoin = "round";

        if (s.type === "pen") {
            const pts = s.points || [];
            if (pts.length === 0) return;
            ctx.beginPath();
            ctx.moveTo(pts[0].x, pts[0].y);
            if (pts.length === 1) {
                ctx.lineTo(pts[0].x + 0.1, pts[0].y + 0.1);
            } else {
                for (let i = 1; i < pts.length; i++) {
                    ctx.lineTo(pts[i].x, pts[i].y);
                }
            }
            ctx.stroke();
        } else if (s.type === "rect") {
            const rx = Math.min(s.x1, s.x2);
            const ry = Math.min(s.y1, s.y2);
            const rw = Math.abs(s.x2 - s.x1);
            const rh = Math.abs(s.y2 - s.y1);
            ctx.strokeRect(rx, ry, rw, rh);
        } else if (s.type === "arrow") {
            ctx.beginPath();
            ctx.moveTo(s.x1, s.y1);
            ctx.lineTo(s.x2, s.y2);
            ctx.stroke();
            drawArrowHead(ctx, s.x1, s.y1, s.x2, s.y2, Math.max(12, s.width * 3.2));
        }
    }

    Item {
        id: keyScope
        anchors.fill: parent
        focus: true

        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                ThemeState.closeScreenshotEditor();
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Z) {
                event.accepted = true;
                editorWin.undoLast();
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) {
                event.accepted = true;
                editorWin.saveAndCopy();
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_C) {
                event.accepted = true;
                editorWin.copyOnly();
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                event.accepted = true;
                editorWin.copyOnly();
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 28
            spacing: 14

            // === TOOLBAR ATAS (METRO FLAT) ===
            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: Math.ceil(toolbarRow.implicitWidth) + 24
                implicitHeight: 50
                color: ThemeState.surface
                border.width: 1
                border.color: ThemeState.accentColor
                radius: 0

                RowLayout {
                    id: toolbarRow
                    anchors.centerIn: parent
                    spacing: 8

                    // Pilih Alat: Pena / Kotak / Panah
                    Repeater {
                        model: [
                            { id: "pen", label: "Pen" },
                            { id: "rect", label: "Box" },
                            { id: "arrow", label: "Arrow" }
                        ]

                        Rectangle {
                            id: toolBtn
                            required property var modelData
                            readonly property bool active: editorWin.toolMode === modelData.id
                            Layout.preferredWidth: tLbl.implicitWidth + 18
                            Layout.preferredHeight: 34
                            radius: 0
                            color: active ? ThemeState.accentColor : (tMa.containsMouse ? ThemeState.surface2 : "transparent")
                            border.width: 1
                            border.color: active ? ThemeState.accentColor : ThemeState.border

                            Text {
                                id: tLbl
                                anchors.centerIn: parent
                                text: toolBtn.modelData.label
                                color: toolBtn.active ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.weight: toolBtn.active ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                id: tMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: editorWin.toolMode = toolBtn.modelData.id
                            }
                        }
                    }

                    Rectangle { Layout.preferredWidth: 1; Layout.preferredHeight: 24; color: ThemeState.border }

                    // Pilihan Warna Coretan
                    Repeater {
                        model: editorWin.colorChoices

                        Rectangle {
                            id: cBtn
                            required property color modelData
                            readonly property bool selected: editorWin.strokeColor === modelData
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 24
                            radius: 0
                            color: modelData
                            border.width: selected ? 2 : 1
                            border.color: selected ? "#ffffff" : ThemeState.border

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: editorWin.strokeColor = cBtn.modelData
                            }
                        }
                    }

                    Rectangle { Layout.preferredWidth: 1; Layout.preferredHeight: 24; color: ThemeState.border }

                    // Ketebalan Garis
                    Repeater {
                        model: [
                            { w: 2, label: "S" },
                            { w: 4, label: "M" },
                            { w: 8, label: "L" }
                        ]

                        Rectangle {
                            id: wBtn
                            required property var modelData
                            readonly property bool selected: editorWin.strokeWidth === modelData.w
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 34
                            radius: 0
                            color: selected ? ThemeState.accentColor : (wMa.containsMouse ? ThemeState.surface2 : "transparent")
                            border.width: 1
                            border.color: selected ? ThemeState.accentColor : ThemeState.border

                            Text {
                                anchors.centerIn: parent
                                text: wBtn.modelData.label
                                color: wBtn.selected ? "#ffffff" : ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: wMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: editorWin.strokeWidth = wBtn.modelData.w
                            }
                        }
                    }

                    Rectangle { Layout.preferredWidth: 1; Layout.preferredHeight: 24; color: ThemeState.border }

                    // Undo
                    Rectangle {
                        Layout.preferredWidth: undoLbl.implicitWidth + 16
                        Layout.preferredHeight: 34
                        radius: 0
                        color: undoMa.containsMouse ? ThemeState.surface2 : "transparent"
                        border.width: 1
                        border.color: ThemeState.border

                        Text {
                            id: undoLbl
                            anchors.centerIn: parent
                            text: "Undo"
                            color: editorWin.strokes.length > 0 ? ThemeState.text : ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: undoMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: editorWin.undoLast()
                        }
                    }

                    // Hapus Semua Coretan
                    Rectangle {
                        Layout.preferredWidth: clrLbl.implicitWidth + 16
                        Layout.preferredHeight: 34
                        radius: 0
                        color: clrMa.containsMouse ? ThemeState.surface2 : "transparent"
                        border.width: 1
                        border.color: ThemeState.border

                        Text {
                            id: clrLbl
                            anchors.centerIn: parent
                            text: "Reset"
                            color: editorWin.strokes.length > 0 ? ThemeState.text : ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: clrMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: editorWin.clearAll()
                        }
                    }

                    // OCR Extract Text
                    Rectangle {
                        Layout.preferredWidth: ocrLbl.implicitWidth + 18
                        Layout.preferredHeight: 34
                        radius: 0
                        color: ocrMa.containsMouse ? ThemeState.accentColor : "transparent"
                        border.width: 1
                        border.color: ocrMa.containsMouse ? ThemeState.accentColor : ThemeState.border

                        Text {
                            id: ocrLbl
                            anchors.centerIn: parent
                            text: "OCR"
                            color: ocrMa.containsMouse ? "#ffffff" : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: ocrMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: editorWin.extractOcr()
                        }
                    }

                    // Copy Only (Default — tidak nyampah di Pictures/Screenshots)
                    Rectangle {
                        Layout.preferredWidth: copyOnlyLbl.implicitWidth + 22
                        Layout.preferredHeight: 34
                        radius: 0
                        color: copyOnlyMa.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor
                        border.width: 1
                        border.color: ThemeState.accentColor

                        Text {
                            id: copyOnlyLbl
                            anchors.centerIn: parent
                            text: editorWin.saving ? "..." : "Copy"
                            color: "#ffffff"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: copyOnlyMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: editorWin.copyOnly()
                        }
                    }

                    // Simpan ke Pictures/Screenshots (+ Copy)
                    Rectangle {
                        Layout.preferredWidth: saveLbl.implicitWidth + 22
                        Layout.preferredHeight: 34
                        radius: 0
                        color: saveMa.containsMouse ? "#008a00" : "transparent"
                        border.width: 1
                        border.color: saveMa.containsMouse ? "#008a00" : ThemeState.border

                        Text {
                            id: saveLbl
                            anchors.centerIn: parent
                            text: editorWin.saving ? "Saving..." : "Save"
                            color: saveMa.containsMouse ? "#ffffff" : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            font.weight: Font.Medium
                        }

                        MouseArea {
                            id: saveMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: editorWin.saveAndCopy()
                        }
                    }

                    // Tutup
                    Rectangle {
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 34
                        radius: 0
                        color: escMa.containsMouse ? "#e51400" : "transparent"
                        border.width: 1
                        border.color: escMa.containsMouse ? "#e51400" : ThemeState.border

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: escMa.containsMouse ? "#ffffff" : ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                        }

                        MouseArea {
                            id: escMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.closeScreenshotEditor()
                        }
                    }
                }
            }

            // === AREA GAMBAR & KANVAS CORET-CORET ===
            Item {
                id: canvasWrapper
                Layout.fillWidth: true
                Layout.fillHeight: true

                readonly property real imgW: shotImg.implicitWidth > 0 ? shotImg.implicitWidth : 1280
                readonly property real imgH: shotImg.implicitHeight > 0 ? shotImg.implicitHeight : 720
                readonly property real fitScale: Math.min(1.0, Math.min(width / imgW, height / imgH))

                Rectangle {
                    anchors.centerIn: parent
                    width: stageItem.width + 2
                    height: stageItem.height + 2
                    color: "transparent"
                    border.width: 1
                    border.color: ThemeState.accentColor
                    radius: 0
                }

                Item {
                    id: stageItem
                    anchors.centerIn: parent
                    width: Math.max(100, Math.round(canvasWrapper.imgW * canvasWrapper.fitScale))
                    height: Math.max(100, Math.round(canvasWrapper.imgH * canvasWrapper.fitScale))

                    Image {
                        id: shotImg
                        anchors.fill: parent
                        source: ThemeState.screenshotEditorPath ? ("file://" + ThemeState.screenshotEditorPath) : ""
                        cache: false
                        smooth: true
                        fillMode: Image.PreserveAspectFit
                    }

                    Canvas {
                        id: drawCanvas
                        anchors.fill: parent
                        onPaint: {
                            const ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            for (let i = 0; i < editorWin.strokes.length; i++) {
                                editorWin.paintStroke(ctx, editorWin.strokes[i]);
                            }
                            if (editorWin.activeStroke) {
                                editorWin.paintStroke(ctx, editorWin.activeStroke);
                            }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.CrossCursor
                        onPressed: function(mouse) {
                            if (editorWin.toolMode === "pen") {
                                editorWin.activeStroke = {
                                    type: "pen",
                                    color: editorWin.strokeColor.toString(),
                                    width: editorWin.strokeWidth,
                                    points: [{ x: mouse.x, y: mouse.y }]
                                };
                            } else {
                                editorWin.activeStroke = {
                                    type: editorWin.toolMode,
                                    color: editorWin.strokeColor.toString(),
                                    width: editorWin.strokeWidth,
                                    x1: mouse.x,
                                    y1: mouse.y,
                                    x2: mouse.x,
                                    y2: mouse.y
                                };
                            }
                            drawCanvas.requestPaint();
                        }
                        onPositionChanged: function(mouse) {
                            if (!editorWin.activeStroke) return;
                            if (editorWin.activeStroke.type === "pen") {
                                editorWin.activeStroke.points.push({ x: mouse.x, y: mouse.y });
                            } else {
                                editorWin.activeStroke.x2 = mouse.x;
                                editorWin.activeStroke.y2 = mouse.y;
                            }
                            drawCanvas.requestPaint();
                        }
                        onReleased: {
                            if (!editorWin.activeStroke) return;
                            const next = editorWin.strokes.slice();
                            next.push(editorWin.activeStroke);
                            editorWin.strokes = next;
                            editorWin.activeStroke = null;
                            drawCanvas.requestPaint();
                        }
                    }
                }
            }
        }
    }
}
