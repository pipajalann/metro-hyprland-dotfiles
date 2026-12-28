import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"
import "../common"

PanelWindow {
    id: panel

    anchors {
        top: true
        bottom: true
        left: ThemeState.taskbarOnLeft
        right: !ThemeState.taskbarOnLeft
    }
    margins.left: (!ThemeState.autoHideTaskbar && ThemeState.taskbarOnLeft) ? 52 : 0
    margins.right: (!ThemeState.autoHideTaskbar && !ThemeState.taskbarOnLeft) ? 52 : 0

    exclusiveZone: 0
    implicitWidth: 420
    color: "transparent"
    visible: ThemeState.notesOpen

    WlrLayershell.namespace: "metro-notes"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property var notes: []
    property string activeId: ""
    property bool activePinned: false
    property string activeUpdated: ""
    property bool checklistMode: false
    property bool _suppressSave: false
    property string _pendingSavePayload: ""
    property bool _dirty: false


    function selectNote(noteObj) {
        if (!noteObj) return;
        if (_dirty && activeId.length > 0 && activeId !== noteObj.id) {
            flushSaveNow();
        }
        _suppressSave = true;
        activeId = String(noteObj.id || "");
        activePinned = !!noteObj.pinned;
        activeUpdated = String(noteObj.updated || "");
        titleInput.text = String(noteObj.title || "Quick Note");
        bodyInput.text = String(noteObj.body || "");
        _dirty = false;
        _suppressSave = false;
    }

    function applyNotesList(arr, preferId) {
        if (!Array.isArray(arr)) return;
        panel.notes = arr;
        if (arr.length === 0) return;
        const want = preferId || panel.activeId;
        let found = null;
        if (want) {
            for (let i = 0; i < arr.length; i++) {
                if (String(arr[i].id) === String(want)) {
                    found = arr[i];
                    break;
                }
            }
        }
        if (!found) found = arr[0];
        if (!panel._dirty) {
            selectNote(found);
        } else {
            panel.activePinned = !!found.pinned;
            panel.activeUpdated = String(found.updated || "");
        }
    }

    function reloadNotes() {
        if (!listProc.running) listProc.running = true;
    }

    function createNewNote() {
        flushSaveNow();
        const id = String(Date.now());
        _suppressSave = true;
        activeId = id;
        activePinned = false;
        activeUpdated = "";
        titleInput.text = "New Note";
        bodyInput.text = "";
        checklistMode = false;
        _dirty = true;
        _suppressSave = false;
        flushSaveNow();
        titleInput.forceActiveFocus();
        titleInput.selectAll();
    }

    function scheduleSave() {
        if (_suppressSave || !activeId) return;
        _dirty = true;
        saveDebounce.restart();
    }

    function flushSaveNow() {
        saveDebounce.stop();
        if (!_dirty || !activeId) return;
        _dirty = false;
        _pendingSavePayload = JSON.stringify({
            id: activeId,
            title: titleInput.text.trim() || "Untitled",
            body: bodyInput.text,
            pinned: activePinned
        });
        if (saveProc.running) {
            _dirty = true;
            saveDebounce.restart();
            return;
        }
        saveProc.running = true;
    }

    function insertCheckboxLine() {
        const t = bodyInput.text;
        const prefix = (t.length > 0 && !t.endsWith("\n")) ? "\n- [ ] " : "- [ ] ";
        bodyInput.text = t + prefix;
        bodyInput.cursorPosition = bodyInput.text.length;
        checklistMode = false;
        bodyInput.forceActiveFocus();
        scheduleSave();
    }

    function toggleChecklistLine(lineIndex) {
        const lines = bodyInput.text.split("\n");
        if (lineIndex < 0 || lineIndex >= lines.length) return;
        const ln = lines[lineIndex];
        if (/^\s*-\s*\[\s*\]/.test(ln)) {
            lines[lineIndex] = ln.replace(/^(\s*-\s*)\[\s*\]/, "$1[x]");
        } else if (/^\s*-\s*\[[xX]\]/.test(ln)) {
            lines[lineIndex] = ln.replace(/^(\s*-\s*)\[[xX]\]/, "$1[ ]");
        } else {
            lines[lineIndex] = "- [x] " + ln;
        }
        _suppressSave = true;
        bodyInput.text = lines.join("\n");
        _suppressSave = false;
        _dirty = true;
        flushSaveNow();
    }

    function togglePinActive() {
        if (!activeId || pinProc.running) return;
        flushSaveNow();
        pinProc.command = [ThemeState.metroCoreBin, "notes", "toggle-pin", activeId];
        pinProc.running = true;
    }

    function deleteActive() {
        if (!activeId || delProc.running) return;
        saveDebounce.stop();
        _dirty = false;
        delProc.command = [ThemeState.metroCoreBin, "notes", "delete", activeId];
        delProc.running = true;
    }

    function copyActiveNote() {
        const txt = bodyInput.text.trim().length > 0 ? bodyInput.text : titleInput.text;
        if (!txt) return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", txt]);
        ThemeState.showToast("Note copied to clipboard");
    }

    readonly property var parsedLines: {
        const raw = bodyInput.text || "";
        if (!raw) return [];
        const lines = raw.split("\n");
        const out = [];
        for (let i = 0; i < lines.length; i++) {
            const ln = lines[i];
            const mUn = /^\s*-\s*\[\s*\]\s*(.*)$/.exec(ln);
            const mDn = /^\s*-\s*\[[xX]\]\s*(.*)$/.exec(ln);
            if (mUn) {
                out.push({ idx: i, isCheck: true, done: false, text: mUn[1] });
            } else if (mDn) {
                out.push({ idx: i, isCheck: true, done: true, text: mDn[1] });
            } else {
                out.push({ idx: i, isCheck: false, done: false, text: ln });
            }
        }
        return out;
    }

    Component.onCompleted: {
        if (visible) reloadNotes();
    }

    onVisibleChanged: {
        if (visible) {
            reloadNotes();
            focusTimer.restart();
        } else {
            flushSaveNow();
        }
    }

    Timer {
        id: focusTimer
        interval: 45
        repeat: false
        onTriggered: {
            if (panel.visible && !panel.checklistMode) bodyInput.forceActiveFocus();
        }
    }

    Timer {
        id: saveDebounce
        interval: 350
        repeat: false
        onTriggered: panel.flushSaveNow()
    }

    Process {
        id: listProc
        command: [ThemeState.metroCoreBin, "notes", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "[]");
                    panel.applyNotesList(parsed, "");
                } catch (e) {}
            }
        }
    }

    Process {
        id: saveProc
        stdinEnabled: true
        command: [ThemeState.metroCoreBin, "notes", "save"]
        onStarted: {
            saveProc.write(panel._pendingSavePayload);
            saveProc.stdinEnabled = false;
            saveProc.stdinEnabled = true;
        }
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text.trim() || "{}");
                    if (res.ok && Array.isArray(res.notes)) {
                        panel.applyNotesList(res.notes, res.id || panel.activeId);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: pinProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text.trim() || "{}");
                    if (res.ok && Array.isArray(res.notes)) {
                        panel.applyNotesList(res.notes, panel.activeId);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: delProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse(text.trim() || "{}");
                    if (res.ok && Array.isArray(res.notes)) {
                        panel.activeId = "";
                        panel.applyNotesList(res.notes, "");
                        ThemeState.showToast("Note deleted");
                    }
                } catch (e) {}
            }
        }
    }

    Rectangle {
        id: rootRect
        anchors.fill: parent
        color: ThemeState.flyoutBg
        radius: 0
        focus: true
        opacity: panel.visible ? 1.0 : 0.0
        transform: Translate {
            x: panel.visible ? 0 : (ThemeState.taskbarOnLeft ? -28 : 28)
            Behavior on x { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 140 } }

        Keys.onEscapePressed: ThemeState.closeNotes()

        Rectangle {
            x: ThemeState.taskbarOnLeft ? (parent.width - 1) : 0
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: ThemeState.flyoutBorder
        }

        FlyoutMouseNav {}

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            // === HEADER ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "quick notes"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 24
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // New Note button
                Rectangle {
                    width: newTxt.implicitWidth + 16
                    height: 28
                    radius: 0
                    color: newM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                    Text {
                        id: newTxt
                        anchors.centerIn: parent
                        text: "+ New"
                        color: "#ffffff"
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: newM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.createNewNote()
                    }
                }

                // Close button
                Rectangle {
                    width: 28
                    height: 28
                    radius: 0
                    color: closeM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg

                    Text {
                        anchors.centerIn: parent
                        text: "✕"
                        color: closeM.containsMouse ? "#ffffff" : ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                    }

                    MouseArea {
                        id: closeM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.closeNotes()
                    }
                }
            }

            // === NOTE TABS STRIP ===
            Flickable {
                Layout.fillWidth: true
                height: 32
                clip: true
                contentWidth: noteTabRow.width
                contentHeight: 32
                flickableDirection: Flickable.HorizontalFlick

                Row {
                    id: noteTabRow
                    spacing: 6

                    Repeater {
                        model: panel.notes
                        delegate: Rectangle {
                            required property var modelData
                            readonly property bool isSel: String(modelData.id) === panel.activeId
                            width: Math.min(150, tabLbl.implicitWidth + (modelData.pinned ? 28 : 18))
                            height: 30
                            radius: 0
                            color: isSel ? ThemeState.accentColor : (tabM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)
                            border.width: 1
                            border.color: isSel ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 4

                                Rectangle {
                                    visible: !!modelData.pinned
                                    width: 5
                                    height: 5
                                    radius: 0
                                    color: isSel ? "#ffffff" : ThemeState.accentColor
                                }

                                Text {
                                    id: tabLbl
                                    Layout.fillWidth: true
                                    text: String(modelData.title || "Untitled")
                                    color: isSel ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                    font.weight: isSel ? Font.DemiBold : Font.Normal
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: tabM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.selectNote(modelData)
                            }
                        }
                    }
                }
            }

            // === TITLE INPUT ===
            TextField {
                id: titleInput
                Layout.fillWidth: true
                height: 36
                placeholderText: "Note title..."
                placeholderTextColor: ThemeState.textMuted
                color: ThemeState.text
                font.family: ThemeState.fontFamily
                font.pixelSize: 15
                font.weight: Font.DemiBold
                leftPadding: 10
                rightPadding: 10
                background: Rectangle {
                    color: ThemeState.flyoutItemBg
                    border.width: 1
                    border.color: titleInput.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                    radius: 0
                }
                onTextEdited: panel.scheduleSave()
                Keys.onEscapePressed: ThemeState.closeNotes()
            }

            // === ACTION TOOLBAR ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Rectangle {
                    width: chkModeTxt.implicitWidth + 16
                    height: 26
                    radius: 0
                    color: panel.checklistMode ? ThemeState.accentColor : (chkModeM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)
                    border.width: 1
                    border.color: panel.checklistMode ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                    Text {
                        id: chkModeTxt
                        anchors.centerIn: parent
                        text: panel.checklistMode ? "Edit Text" : "Checklist"
                        color: panel.checklistMode ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: chkModeM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.checklistMode = !panel.checklistMode
                    }
                }

                Rectangle {
                    width: addChkTxt.implicitWidth + 14
                    height: 26
                    radius: 0
                    color: addChkM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                    border.width: 1
                    border.color: ThemeState.flyoutSubBorder

                    Text {
                        id: addChkTxt
                        anchors.centerIn: parent
                        text: "+ [ ]"
                        color: ThemeState.text
                        font.family: ThemeState.fontMono
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: addChkM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.insertCheckboxLine()
                    }
                }

                Rectangle {
                    width: copyTxt.implicitWidth + 14
                    height: 26
                    radius: 0
                    color: copyM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                    border.width: 1
                    border.color: ThemeState.flyoutSubBorder

                    Text {
                        id: copyTxt
                        anchors.centerIn: parent
                        text: "Copy"
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: copyM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.copyActiveNote()
                    }
                }

                Item { Layout.fillWidth: true }

                Rectangle {
                    width: pinTxt.implicitWidth + 14
                    height: 26
                    radius: 0
                    color: panel.activePinned ? ThemeState.accentColor : (pinM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)
                    border.width: 1
                    border.color: panel.activePinned ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                    Text {
                        id: pinTxt
                        anchors.centerIn: parent
                        text: panel.activePinned ? "Pinned" : "Pin"
                        color: panel.activePinned ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: pinM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.togglePinActive()
                    }
                }

                Rectangle {
                    width: delTxt.implicitWidth + 14
                    height: 26
                    radius: 0
                    color: delM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg
                    border.width: 1
                    border.color: delM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutSubBorder

                    Text {
                        id: delTxt
                        anchors.centerIn: parent
                        text: "Delete"
                        color: delM.containsMouse ? "#ffffff" : ThemeState.dangerColor
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                    }

                    MouseArea {
                        id: delM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.deleteActive()
                    }
                }
            }

            // === BODY EDITOR / CHECKLIST VIEW ===
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                color: ThemeState.flyoutItemBg
                border.width: 1
                border.color: (!panel.checklistMode && bodyInput.activeFocus) ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                radius: 0

                // Raw Text Editor Mode
                Flickable {
                    id: notesBodyFlick
                    visible: !panel.checklistMode
                    anchors.fill: parent
                    anchors.margins: 2
                    clip: true
                    flickableDirection: Flickable.VerticalFlick
                    contentWidth: width
                    contentHeight: Math.max(height, bodyInput.implicitHeight + 16)

                    WheelHandler {
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: function(ev) {
                            const maxY = Math.max(0, notesBodyFlick.contentHeight - notesBodyFlick.height);
                            if (maxY <= 0) return;
                            let dy = ev.pixelDelta.y;
                            if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 72.0;
                            notesBodyFlick.contentY = Math.max(0, Math.min(maxY, notesBodyFlick.contentY - dy));
                            ev.accepted = true;
                        }
                    }

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    TextArea {
                        id: bodyInput
                        width: parent.width
                        height: Math.max(parent.height, implicitHeight + 16)
                        placeholderText: "Type notes or checklists (- [ ] task)... Auto-saved locally."
                        placeholderTextColor: ThemeState.textMuted
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
                        wrapMode: TextArea.Wrap
                        padding: 10
                        background: null
                        onTextChanged: panel.scheduleSave()
                        Keys.onEscapePressed: ThemeState.closeNotes()
                    }
                }

                // Interactive Checklist Mode
                ListView {
                    visible: panel.checklistMode
                    anchors.fill: parent
                    anchors.margins: 10
                    clip: true
                    spacing: 6
                    model: panel.parsedLines

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    delegate: Rectangle {
                        required property var modelData
                        width: ListView.view.width
                        height: Math.max(28, chkLineTxt.implicitHeight + 8)
                        radius: 0
                        color: (modelData.isCheck && chkRowM.containsMouse) ? ThemeState.flyoutCardHover : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 4
                            anchors.rightMargin: 4
                            spacing: 10

                            Rectangle {
                                visible: modelData.isCheck
                                width: 16
                                height: 16
                                radius: 0
                                color: modelData.done ? ThemeState.accentColor : "transparent"
                                border.width: 1
                                border.color: modelData.done ? ThemeState.accentColor : ThemeState.textMuted

                                Text {
                                    visible: modelData.done
                                    anchors.centerIn: parent
                                    text: "✓"
                                    color: "#ffffff"
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                }
                            }

                            Text {
                                id: chkLineTxt
                                Layout.fillWidth: true
                                text: modelData.text
                                textFormat: Text.PlainText
                                color: modelData.done ? ThemeState.textMuted : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.strikeout: modelData.done
                                wrapMode: Text.Wrap
                            }
                        }

                        MouseArea {
                            id: chkRowM
                            anchors.fill: parent
                            hoverEnabled: true
                            enabled: modelData.isCheck
                            cursorShape: modelData.isCheck ? Qt.PointingHandCursor : Qt.ArrowCursor
                            onClicked: panel.toggleChecklistLine(modelData.idx)
                        }
                    }
                }
            }

            // === FOOTER STATUS ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: panel._dirty ? "Saving..." : (panel.activeUpdated ? ("Saved " + panel.activeUpdated) : "Local • Auto-saved")
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    Layout.fillWidth: true
                }

                Text {
                    text: "Super + N • Esc close"
                    color: ThemeState.textMuted
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                }
            }
        }
    }
}
