import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"

PanelWindow {
    id: win

    readonly property int scrW: screen ? screen.width : 1920
    readonly property int scrH: screen ? screen.height : 1080
    readonly property bool isAnchored: ThemeState.translateAnchored

    // Fullscreen transparent host that NEVER moves -> zero Wayland margin feedback jitter!
    // Everything outside `card` is 100% click-through via Region mask.
    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "transparent"
    visible: ThemeState.translateOpen

    WlrLayershell.namespace: "metro-translate"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    mask: Region {
        item: dragArea.pressed ? overlayRoot : card
    }

    // Natural single-line width probe for dynamic sizing
    Text {
        id: naturalProbe
        visible: false
        text: win.loading ? "Menerjemahkan..." : (win.errorText || win.translatedText || "...")
        font.family: ThemeState.fontFamily
        font.pixelSize: 15
    }

    // Dynamic width: compact for short words, wide & airy for paragraphs (up to 740px)
    readonly property int maxAllowedW: Math.min(740, scrW - 96)
    readonly property int minAllowedW: 280
    readonly property int contentChars: (win.translatedText || "").length
    readonly property int autoTargetW: {
        const natW = Math.ceil(naturalProbe.implicitWidth) + 40;
        if (win.showSource) {
            return Math.max(440, Math.min(maxAllowedW, Math.max(natW, 520)));
        }
        if (contentChars <= 45) {
            return Math.max(minAllowedW, Math.min(460, natW));
        }
        if (contentChars <= 180) {
            return Math.max(380, Math.min(580, Math.round(natW * 0.65)));
        }
        return Math.max(520, Math.min(maxAllowedW, 680));
    }

    readonly property int cardW: Math.max(minAllowedW, Math.min(maxAllowedW, autoTargetW))
    readonly property int maxBodyH: Math.max(180, Math.round(scrH * 0.62))
    readonly property int bodyH: Math.max(32, Math.min(maxBodyH, Math.ceil(outText.implicitHeight) + 8))
    readonly property int extraChromeH: 32 + 24 + 28 + 20 + (win.showSource ? 104 : 0)
    readonly property int desiredH: Math.max(112, Math.min(Math.round(scrH * 0.78), bodyH + extraChromeH))

    property real cardPosX: 40
    property real cardPosY: 40

    property string targetLang: "auto" // "auto" | "id" | "en"
    property string detectedSrc: ""
    property string activeTarget: ""
    property string translatedText: ""
    property string errorText: ""
    property bool loading: false
    property bool showSource: !ThemeState.translateAnchored
    property string _pendingStdin: ""

    function clampCardPos(nx, ny) {
        cardPosX = Math.max(8, Math.min(Math.max(8, scrW - cardW - 60), nx));
        cardPosY = Math.max(8, Math.min(Math.max(8, scrH - desiredH - 12), ny));
    }

    function langName(code) {
        const c = (code || "").toLowerCase();
        if (c === "id" || c === "in") return "ID";
        if (c === "en") return "EN";
        if (c === "ja") return "JA";
        if (c === "ko") return "KO";
        if (c === "zh-cn" || c === "zh") return "ZH";
        return c ? c.toUpperCase() : "AUTO";
    }

    function resetPosition() {
        if (ThemeState.translateAnchored) {
            clampCardPos(ThemeState.translateX, ThemeState.translateY);
        } else {
            clampCardPos(Math.round((scrW - 520) / 2), Math.round((scrH - 280) / 2));
        }
    }

    function initAndTranslate() {
        targetLang = ThemeState.translateTarget || "auto";
        showSource = !ThemeState.translateAnchored;
        resetPosition();
        srcInput.text = ThemeState.translateSource || "";
        translatedText = "";
        errorText = "";
        if (srcInput.text.trim().length > 0) {
            runTranslate(targetLang);
        } else {
            showSource = true;
            srcInput.forceActiveFocus();
        }
    }

    function runTranslate(forcedTarget) {
        const txt = srcInput.text.trim();
        if (!txt) {
            translatedText = "";
            errorText = "No text to translate";
            return;
        }
        if (forcedTarget !== undefined) targetLang = forcedTarget;
        loading = true;
        errorText = "";
        _pendingStdin = txt;
        trProc.running = false;
        trProc.command = [ThemeState.metroCoreBin, "translate", "--to", targetLang];
        trProc.running = true;
    }

    function copyTranslation() {
        if (!translatedText) return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", translatedText]);
        ThemeState.showToast("Translation copied");
    }

    function saveToNotes() {
        if (!translatedText) return;
        const payload = "Original (" + langName(detectedSrc) + "):\n" + srcInput.text.trim() +
            "\n\nTranslation (" + langName(activeTarget) + "):\n" + translatedText;
        noteAppendProc._payload = payload;
        noteAppendProc.running = false;
        noteAppendProc.command = [ThemeState.metroCoreBin, "notes", "append", "Translate"];
        noteAppendProc.running = true;
    }

    onCardWChanged: clampCardPos(cardPosX, cardPosY)
    onDesiredHChanged: clampCardPos(cardPosX, cardPosY)

    Component.onCompleted: {
        if (visible) initAndTranslate();
    }

    onVisibleChanged: {
        if (visible) initAndTranslate();
    }

    Connections {
        target: ThemeState
        function onTranslateBumpChanged() {
            if (win.visible) win.initAndTranslate();
        }
    }

    Process {
        id: trProc
        stdinEnabled: true
        onStarted: {
            trProc.write(win._pendingStdin);
            trProc.stdinEnabled = false;
            trProc.stdinEnabled = true;
        }
        stdout: StdioCollector {
            onStreamFinished: {
                win.loading = false;
                try {
                    const res = JSON.parse(text.trim() || "{}");
                    if (res.ok) {
                        win.detectedSrc = String(res.srcLang || "");
                        win.activeTarget = String(res.targetLang || "");
                        win.translatedText = String(res.translated || "");
                        win.errorText = "";
                    } else {
                        win.translatedText = "";
                        win.errorText = String(res.error || "Translation failed");
                    }
                } catch (e) {
                    win.errorText = "Translation failed";
                }
            }
        }
    }

    Process {
        id: noteAppendProc
        stdinEnabled: true
        property string _payload: ""
        onStarted: {
            noteAppendProc.write(noteAppendProc._payload);
            noteAppendProc.stdinEnabled = false;
            noteAppendProc.stdinEnabled = true;
        }
        onExited: function(code) {
            if (code === 0) ThemeState.showToast("Saved to Quick Notes");
        }
    }

    Item {
        id: overlayRoot
        anchors.fill: parent

        // Crisp 0px Draggable & Auto-Sizing Floating Metro Card
        Rectangle {
            id: card
            x: Math.round(win.cardPosX)
            y: Math.round(win.cardPosY)
            width: win.cardW
            height: win.desiredH
            color: ThemeState.flyoutBg
            border.width: 2
            border.color: win.errorText ? ThemeState.dangerColor : ThemeState.accentColor
            radius: 0
            focus: true

            Keys.onEscapePressed: ThemeState.closeTranslate()

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                // === BUTTER-SMOOTH DRAGGABLE HEADER BAR ===
                RowLayout {
                    Layout.fillWidth: true
                    height: 24
                    spacing: 6

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        RowLayout {
                            anchors.fill: parent
                            spacing: 6

                            Text {
                                text: "⋮⋮"
                                color: dragArea.pressed ? ThemeState.accentColor : ThemeState.textMuted
                                font.family: ThemeState.fontMono
                                font.pixelSize: 13
                                font.weight: Font.Bold
                            }

                            Text {
                                text: win.loading
                                    ? "TRANSLATING..."
                                    : (win.detectedSrc && win.activeTarget
                                        ? (win.langName(win.detectedSrc) + " → " + win.langName(win.activeTarget))
                                        : "TRANSLATE")
                                color: ThemeState.accentColor
                                font.family: ThemeState.fontMono
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                            }
                        }

                        MouseArea {
                            id: dragArea
                            anchors.fill: parent
                            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                            property real grabOffsetX: 0
                            property real grabOffsetY: 0
                            onPressed: function(mouse) {
                                const pt = mapToItem(overlayRoot, mouse.x, mouse.y);
                                grabOffsetX = pt.x - win.cardPosX;
                                grabOffsetY = pt.y - win.cardPosY;
                            }
                            onPositionChanged: function(mouse) {
                                if (!pressed) return;
                                const pt = mapToItem(overlayRoot, mouse.x, mouse.y);
                                win.clampCardPos(pt.x - grabOffsetX, pt.y - grabOffsetY);
                            }
                        }
                    }

                    Repeater {
                        model: [
                            { id: "auto", label: "AUTO" },
                            { id: "id",   label: "ID" },
                            { id: "en",   label: "EN" }
                        ]
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool isSel: win.targetLang === modelData.id
                            width: ltTxt.implicitWidth + 10
                            height: 24
                            radius: 0
                            color: isSel ? ThemeState.accentColor : (ltM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)
                            border.width: 1
                            border.color: isSel ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                            Text {
                                id: ltTxt
                                anchors.centerIn: parent
                                text: modelData.label
                                color: isSel ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontMono
                                font.pixelSize: 10
                                font.weight: Font.Bold
                            }

                            MouseArea {
                                id: ltM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: win.runTranslate(modelData.id)
                            }
                        }
                    }

                    Rectangle {
                        width: srcTogTxt.implicitWidth + 10
                        height: 24
                        radius: 0
                        color: win.showSource ? ThemeState.flyoutCardHover : (srcTogM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)
                        border.width: 1
                        border.color: win.showSource ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        Text {
                            id: srcTogTxt
                            anchors.centerIn: parent
                            text: "Src"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 10
                        }

                        MouseArea {
                            id: srcTogM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.showSource = !win.showSource
                        }
                    }

                    Rectangle {
                        width: 24
                        height: 24
                        radius: 0
                        color: closeM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg

                        Text {
                            anchors.centerIn: parent
                            text: "✕"
                            color: closeM.containsMouse ? "#ffffff" : ThemeState.textMuted
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: closeM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: ThemeState.closeTranslate()
                        }
                    }
                }

                // === AUTO-SIZED TRANSLATED TEXT ===
                Flickable {
                    id: trOutFlick
                    Layout.fillWidth: true
                    Layout.preferredHeight: win.bodyH
                    Layout.fillHeight: true
                    clip: true
                    flickableDirection: Flickable.VerticalFlick
                    contentWidth: width
                    contentHeight: outText.implicitHeight

                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: function(ev) {
                            const maxY = Math.max(0, trOutFlick.contentHeight - trOutFlick.height);
                            if (maxY <= 0) return;
                            let dy = ev.pixelDelta.y;
                            if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 68.0;
                            trOutFlick.contentY = Math.max(0, Math.min(maxY, trOutFlick.contentY - dy));
                            ev.accepted = true;
                        }
                    }

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    TextEdit {
                        id: outText
                        width: parent.width
                        readOnly: true
                        selectByMouse: true
                        text: win.loading ? "Menerjemahkan..." : (win.errorText || win.translatedText)
                        color: win.errorText ? ThemeState.dangerColor : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 15
                        wrapMode: TextEdit.Wrap
                    }
                }

                // === COLLAPSIBLE SOURCE EDITOR ===
                Rectangle {
                    visible: win.showSource
                    Layout.fillWidth: true
                    Layout.preferredHeight: 92
                    color: ThemeState.flyoutItemBg
                    border.width: 1
                    border.color: srcInput.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                    radius: 0

                    Flickable {
                        anchors.fill: parent
                        anchors.margins: 2
                        clip: true
                        contentWidth: width
                        contentHeight: Math.max(height, srcInput.implicitHeight + 10)

                        TextArea {
                            id: srcInput
                            width: parent.width
                            height: Math.max(parent.height, implicitHeight + 10)
                            placeholderText: "Original text (Ctrl+Enter to re-translate)..."
                            placeholderTextColor: ThemeState.textMuted
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            wrapMode: TextArea.Wrap
                            padding: 8
                            background: null
                            Keys.onEscapePressed: ThemeState.closeTranslate()
                            Keys.onReturnPressed: function(ev) {
                                if (ev.modifiers & Qt.ControlModifier) {
                                    win.runTranslate();
                                    ev.accepted = true;
                                } else {
                                    ev.accepted = false;
                                }
                            }
                        }
                    }
                }

                // === COMPACT ACTION BAR ===
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6

                    Rectangle {
                        visible: win.showSource
                        width: reTxt.implicitWidth + 14
                        height: 28
                        radius: 0
                        color: reM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: reTxt
                            anchors.centerIn: parent
                            text: "Translate"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: reM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.runTranslate()
                        }
                    }

                    Rectangle {
                        visible: win.translatedText.length > 0
                        width: snTxt.implicitWidth + 14
                        height: 28
                        radius: 0
                        color: snM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: snTxt
                            anchors.centerIn: parent
                            text: "+ Note"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: snM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.saveToNotes()
                        }
                    }

                    Item { Layout.fillWidth: true }

                    Rectangle {
                        visible: win.translatedText.length > 0
                        width: cpTxt.implicitWidth + 18
                        height: 28
                        radius: 0
                        color: cpM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                        Text {
                            id: cpTxt
                            anchors.centerIn: parent
                            text: "Copy"
                            color: "#ffffff"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: cpM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.copyTranslation()
                        }
                    }
                }
            }
        }
    }
}
