import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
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
    color: "transparent"
    visible: ThemeState.translateOpen

    WlrLayershell.namespace: "metro-translate"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property string targetLang: "auto" // "auto" | "id" | "en"
    property string detectedSrc: ""
    property string activeTarget: ""
    property string translatedText: ""
    property string errorText: ""
    property bool loading: false
    property string _pendingStdin: ""

    function langName(code) {
        const c = (code || "").toLowerCase();
        if (c === "id" || c === "in") return "INDONESIAN";
        if (c === "en") return "ENGLISH";
        if (c === "ja") return "JAPANESE";
        if (c === "ko") return "KOREAN";
        if (c === "zh-cn" || c === "zh") return "CHINESE";
        return c ? c.toUpperCase() : "AUTO";
    }

    function runTranslate(forcedTarget) {
        const txt = srcInput.text.trim();
        if (!txt) {
            translatedText = "";
            errorText = "Type or scan text to translate";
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

    onVisibleChanged: {
        if (visible) {
            targetLang = ThemeState.translateTarget || "auto";
            srcInput.text = ThemeState.translateSource || "";
            translatedText = "";
            errorText = "";
            if (srcInput.text.trim().length > 0) {
                runTranslate(targetLang);
            } else {
                srcInput.forceActiveFocus();
            }
        }
    }

    Connections {
        target: ThemeState
        function onTranslateBumpChanged() {
            if (win.visible) {
                targetLang = ThemeState.translateTarget || "auto";
                srcInput.text = ThemeState.translateSource || "";
                if (srcInput.text.trim().length > 0) runTranslate(targetLang);
            }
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

    // Dim backdrop
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: 0.62

        MouseArea {
            anchors.fill: parent
            onClicked: ThemeState.closeTranslate()
        }
    }

    // Centered Metro Card
    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(580, parent.width - 64)
        height: Math.min(500, parent.height - 96)
        color: ThemeState.flyoutBg
        border.width: 1
        border.color: ThemeState.accentColor
        radius: 0
        focus: true

        Keys.onEscapePressed: ThemeState.closeTranslate()

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 18
            spacing: 12

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "instant translate"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 24
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // Target language switcher (Auto / ID / EN)
                Repeater {
                    model: [
                        { id: "auto", label: "AUTO" },
                        { id: "id",   label: "→ ID" },
                        { id: "en",   label: "→ EN" }
                    ]
                    delegate: Rectangle {
                        required property var modelData
                        readonly property bool isSel: win.targetLang === modelData.id
                        width: ltTxt.implicitWidth + 14
                        height: 26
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
                            font.pixelSize: 11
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
                    width: 26
                    height: 26
                    radius: 0
                    color: closeM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeM.containsMouse ? "#ffffff" : ThemeState.textMuted
                        font.pixelSize: 12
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

            // Source label
            RowLayout {
                Layout.fillWidth: true
                Text {
                    text: "SOURCE" + (win.detectedSrc ? (" • " + win.langName(win.detectedSrc)) : "")
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.letterSpacing: 0.8
                    font.weight: Font.Bold
                    Layout.fillWidth: true
                }
                Text {
                    text: "Ctrl+Enter to translate"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                }
            }

            // Editable Source Box
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 120
                color: ThemeState.flyoutItemBg
                border.width: 1
                border.color: srcInput.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                radius: 0

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 2
                    clip: true
                    contentWidth: width
                    contentHeight: Math.max(height, srcInput.implicitHeight + 12)

                    TextArea {
                        id: srcInput
                        width: parent.width
                        height: Math.max(parent.height, implicitHeight + 12)
                        placeholderText: "Type or paste text..."
                        placeholderTextColor: ThemeState.textMuted
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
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

            // Translation label
            RowLayout {
                Layout.fillWidth: true
                Text {
                    text: "TRANSLATION" + (win.activeTarget ? (" • " + win.langName(win.activeTarget)) : "")
                    color: ThemeState.accentColor
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.letterSpacing: 0.8
                    font.weight: Font.Bold
                    Layout.fillWidth: true
                }
                Text {
                    visible: win.loading
                    text: "Translating..."
                    color: ThemeState.accentColor
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                }
            }

            // Translated Output Box
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: ThemeState.flyoutCardBg
                border.width: 1
                border.color: win.errorText ? ThemeState.dangerColor : ThemeState.flyoutSubBorder
                radius: 0

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 10
                    clip: true
                    contentWidth: width
                    contentHeight: outText.implicitHeight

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
                        text: win.loading ? "Translating..." : (win.errorText || win.translatedText)
                        color: win.errorText ? ThemeState.dangerColor : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 14
                        wrapMode: TextEdit.Wrap
                    }
                }
            }

            // Bottom Action Bar
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    width: retrTxt.implicitWidth + 18
                    height: 32
                    radius: 0
                    color: retrM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                    border.width: 1
                    border.color: ThemeState.flyoutSubBorder

                    Text {
                        id: retrTxt
                        anchors.centerIn: parent
                        text: "Translate"
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.Medium
                    }

                    MouseArea {
                        id: retrM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.runTranslate()
                    }
                }

                Rectangle {
                    visible: win.translatedText.length > 0
                    width: snTxt.implicitWidth + 18
                    height: 32
                    radius: 0
                    color: snM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                    border.width: 1
                    border.color: ThemeState.flyoutSubBorder

                    Text {
                        id: snTxt
                        anchors.centerIn: parent
                        text: "Save to Notes"
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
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
                    width: cpTxt.implicitWidth + 22
                    height: 32
                    radius: 0
                    color: cpM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                    Text {
                        id: cpTxt
                        anchors.centerIn: parent
                        text: "Copy Translation"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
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
