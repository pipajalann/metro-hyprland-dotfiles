import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import "../services"

PanelWindow {
    id: panel

    anchors {
        top: true
        bottom: true
        right: true
    }
    margins.top: 0
    margins.bottom: 0
    margins.right: 0
    exclusiveZone: 0
    implicitWidth: 396
    color: "transparent"
    visible: ThemeState.notificationsOpen

    WlrLayershell.namespace: "metro-notifications-panel"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    property int viewYear: (new Date()).getFullYear()
    property int viewMonth: (new Date()).getMonth() // 0..11
    property int todayYear: (new Date()).getFullYear()
    property int todayMonth: (new Date()).getMonth()
    property int todayDate: (new Date()).getDate()
    property bool calendarExpanded: true
    property bool noteExpanded: ThemeState.quickNote.trim().length > 0

    readonly property var monthNames: [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]
    readonly property var weekHeaders: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]

    readonly property var calendarCells: {
        const y = panel.viewYear;
        const m = panel.viewMonth;
        const firstDayJs = (new Date(y, m, 1)).getDay(); // 0=Sun..6=Sat
        const lead = (firstDayJs + 6) % 7;               // 0=Mon..6=Sun
        const daysInCur = (new Date(y, m + 1, 0)).getDate();
        const daysInPrev = (new Date(y, m, 0)).getDate();
        const totalCells = (lead + daysInCur > 35) ? 42 : 35;

        const cells = [];
        for (let i = 0; i < totalCells; i++) {
            let dayNum = 1;
            let inMonth = true;
            let cellY = y;
            let cellM = m;
            if (i < lead) {
                dayNum = daysInPrev - lead + 1 + i;
                inMonth = false;
                cellM = m - 1;
                if (cellM < 0) { cellM = 11; cellY = y - 1; }
            } else if (i >= lead + daysInCur) {
                dayNum = i - (lead + daysInCur) + 1;
                inMonth = false;
                cellM = m + 1;
                if (cellM > 11) { cellM = 0; cellY = y + 1; }
            } else {
                dayNum = i - lead + 1;
            }
            const isToday = (cellY === panel.todayYear && cellM === panel.todayMonth && dayNum === panel.todayDate);
            const isWeekend = ((i % 7) >= 5);
            cells.push({
                day: dayNum,
                inMonth: inMonth,
                isToday: isToday,
                isWeekend: isWeekend
            });
        }
        return cells;
    }

    function syncToday() {
        const now = new Date();
        todayYear = now.getFullYear();
        todayMonth = now.getMonth();
        todayDate = now.getDate();
    }

    function jumpToday() {
        syncToday();
        viewYear = todayYear;
        viewMonth = todayMonth;
    }

    function stepMonth(delta) {
        let m = viewMonth + delta;
        let y = viewYear;
        while (m < 0) { m += 12; y -= 1; }
        while (m > 11) { m -= 12; y += 1; }
        viewMonth = m;
        viewYear = y;
    }

    function submitCustomTimer() {
        const v = parseInt(customMinField.text.trim(), 10);
        if (!isNaN(v) && v >= 1 && v <= 360) {
            customMinField.text = "";
            ThemeState.startQuickTimer(v, v + " min timer");
            rootRect.forceActiveFocus();
        }
    }

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    Timer {
        id: noteSaveDebounce
        interval: 450
        repeat: false
        onTriggered: ThemeState.setQuickNote(noteArea.text)
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (visible) {
            jumpToday();
            if (noteArea.text !== ThemeState.quickNote) {
                noteArea.text = ThemeState.quickNote;
            }
        } else if (noteSaveDebounce.running) {
            noteSaveDebounce.stop();
            ThemeState.setQuickNote(noteArea.text);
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
            x: panel.visible ? 0 : 24
            Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        Component.onCompleted: if (panel.visible) forceActiveFocus()
        Keys.onEscapePressed: {
            if (ctxMenu.isOpen) ctxMenu.close();
            else ThemeState.closeNotifications();
        }

        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: ThemeState.flyoutBorder
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            anchors.topMargin: 26
            anchors.bottomMargin: 20
            spacing: 12

            // === HEADER: NOTIFICATIONS + QUIET HOURS + CLEAR ALL ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Text {
                    text: "notifications"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 28
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // Quiet hours icon toggle
                Rectangle {
                    width: 34
                    height: 32
                    radius: 0
                    color: ThemeState.dndEnabled
                        ? ThemeState.accentColor
                        : (dndM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (ThemeState.dndEnabled ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg>'
                        )
                    }

                    MouseArea {
                        id: dndM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.toggleDnd()
                    }
                }

                // Clear all icon button
                Rectangle {
                    visible: ThemeState.notificationHistory.length > 0
                    width: 34
                    height: 32
                    radius: 0
                    color: clearM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (clearM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/><path d="M10 11v6M14 11v6"/></svg>'
                        )
                    }

                    MouseArea {
                        id: clearM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.clearNotificationHistory()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === TOP SECTION: NOTIFICATION LIST / EMPTY STATE ===
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 120

                Column {
                    visible: ThemeState.notificationHistory.length === 0
                    anchors.centerIn: parent
                    spacing: 10

                    Image {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 34
                        height: 34
                        opacity: 0.38
                        sourceSize: Qt.size(34, 34)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            ThemeState.textMuted.toString() +
                            '" stroke-width="1.6"><path d="M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.73 21a2 2 0 0 1-3.46 0"/></svg>'
                        )
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: ThemeState.dndEnabled ? "Quiet hours active" : "No notifications"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 15
                        font.weight: Font.Light
                    }
                }

                ListView {
                    id: notifList
                    visible: ThemeState.notificationHistory.length > 0
                    anchors.fill: parent
                    clip: true
                    spacing: 8
                    model: ThemeState.notificationHistory

                    ScrollBar.vertical: ScrollBar {
                        width: 4
                        policy: ScrollBar.AsNeeded
                        contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                    }

                    delegate: Rectangle {
                        id: nCard
                        required property var modelData
                        width: notifList.width
                        height: nCol.implicitHeight + 24
                        radius: 0
                        color: cardM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg
                        border.width: 1
                        border.color: nCard.modelData.urgent
                            ? "#e51400"
                            : (cardM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder)

                        ColumnLayout {
                            id: nCol
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            anchors.topMargin: 12
                            spacing: 5

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                MetroAppIcon {
                                    iconName: nCard.modelData.appIcon || ""
                                    appName: nCard.modelData.appName || "System"
                                    iconSize: 15
                                    iconColor: nCard.modelData.urgent ? "#e51400" : ThemeState.accentColor
                                }

                                Text {
                                    text: (nCard.modelData.appName || "System").toUpperCase()
                                    textFormat: Text.PlainText
                                    color: nCard.modelData.urgent ? "#e51400" : ThemeState.accentColor
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.letterSpacing: 0.8
                                    font.weight: Font.DemiBold
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                }

                                Text {
                                    visible: !!(nCard.modelData.time)
                                    text: nCard.modelData.time || ""
                                    color: ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                }
                            }

                            Text {
                                visible: (nCard.modelData.summary || "").length > 0
                                text: nCard.modelData.summary || ""
                                textFormat: Text.PlainText
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 13
                                font.weight: Font.DemiBold
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                            }

                            Text {
                                visible: (nCard.modelData.body || "").length > 0
                                text: nCard.modelData.body || ""
                                textFormat: Text.PlainText
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                Layout.fillWidth: true
                                wrapMode: Text.WordWrap
                                maximumLineCount: 4
                                elide: Text.ElideRight
                            }

                            Flow {
                                visible: !!(nCard.modelData.alive && nCard.modelData.extraActions && nCard.modelData.extraActions.length > 0)
                                Layout.fillWidth: true
                                Layout.topMargin: 3
                                spacing: 6

                                Repeater {
                                    model: nCard.modelData.extraActions || []

                                    Rectangle {
                                        id: hActBtn
                                        required property var modelData
                                        height: 25
                                        width: Math.min(nCol.width, hActText.implicitWidth + 18)
                                        radius: 0
                                        color: hActMouse.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg
                                        border.width: 1
                                        border.color: hActMouse.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                                        Text {
                                            id: hActText
                                            anchors.centerIn: parent
                                            width: Math.min(implicitWidth, hActBtn.width - 12)
                                            text: hActBtn.modelData.text
                                            textFormat: Text.PlainText
                                            color: hActMouse.containsMouse ? "#ffffff" : ThemeState.text
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: 11
                                            font.weight: Font.DemiBold
                                            elide: Text.ElideRight
                                            horizontalAlignment: Text.AlignHCenter
                                        }

                                        MouseArea {
                                            id: hActMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: ThemeState.activateNotification(nCard.modelData, hActBtn.modelData.id, false)
                                        }
                                    }
                                }
                            }
                        }

                        MouseArea {
                            id: cardM
                            anchors.fill: parent
                            z: -1
                            hoverEnabled: true
                            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(mouse) {
                                if (mouse.button === Qt.LeftButton) {
                                    ThemeState.activateNotification(nCard.modelData, "", false);
                                } else if (mouse.button === Qt.RightButton) {
                                    const pt = nCard.mapToItem(rootRect, mouse.x, mouse.y);
                                    ctxMenu.open(pt.x, pt.y, [
                                        {
                                            label: "Dismiss",
                                            danger: true,
                                            action: function() { ThemeState.dismissNotificationHistory(nCard.modelData.uid); }
                                        },
                                        { separator: true },
                                        {
                                            label: "Clear all",
                                            danger: true,
                                            action: function() { ThemeState.clearNotificationHistory(); }
                                        }
                                    ]);
                                } else if (mouse.button === Qt.MiddleButton) {
                                    ThemeState.dismissNotificationHistory(nCard.modelData.uid);
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: ThemeState.flyoutSubBorder
            }

            // === QUICK TIMER / POMODORO STRIP ===
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: timerCol.implicitHeight + 20
                radius: 0
                color: ThemeState.flyoutListBg
                border.width: 1
                border.color: ThemeState.timerRunning ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                ColumnLayout {
                    id: timerCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 8

                    // Idle Preset Bar
                    RowLayout {
                        visible: ThemeState.timerTotalSec === 0
                        Layout.fillWidth: true
                        spacing: 5

                        Image {
                            width: 14
                            height: 14
                            sourceSize: Qt.size(14, 14)
                            source: panel.svgUri(
                                '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                ThemeState.accentColor.toString() +
                                '" stroke-width="2"><circle cx="12" cy="13" r="8"/><polyline points="12 9 12 13 15 15"/><line x1="9" y1="2" x2="15" y2="2"/></svg>'
                            )
                        }

                        Text {
                            text: "Timer"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            Layout.rightMargin: 2
                        }

                        Repeater {
                            model: [
                                { m: 5,  lbl: "5m" },
                                { m: 15, lbl: "15m" },
                                { m: 25, lbl: "25m" },
                                { m: 45, lbl: "45m" }
                            ]

                            Rectangle {
                                id: tPre
                                required property var modelData
                                height: 26
                                Layout.fillWidth: true
                                radius: 0
                                color: tPreM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                Text {
                                    anchors.centerIn: parent
                                    text: tPre.modelData.lbl
                                    color: tPreM.containsMouse ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: tPreM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ThemeState.startQuickTimer(tPre.modelData.m, tPre.modelData.lbl + " timer")
                                }
                            }
                        }

                        TextField {
                            id: customMinField
                            implicitWidth: 46
                            implicitHeight: 26
                            placeholderText: "min"
                            placeholderTextColor: ThemeState.textMuted
                            color: ThemeState.text
                            font.family: ThemeState.fontMono
                            font.pixelSize: 11
                            leftPadding: 6
                            rightPadding: 6
                            horizontalAlignment: Text.AlignHCenter
                            validator: IntValidator { bottom: 1; top: 360 }
                            background: Rectangle {
                                color: ThemeState.flyoutItemBg
                                border.width: 1
                                border.color: customMinField.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                                radius: 0
                            }
                            Keys.onReturnPressed: panel.submitCustomTimer()
                            Keys.onEnterPressed: panel.submitCustomTimer()
                            Keys.onEscapePressed: rootRect.forceActiveFocus()
                        }

                        Rectangle {
                            visible: customMinField.text.trim().length > 0
                            width: 34
                            height: 26
                            radius: 0
                            color: ThemeState.accentColor

                            Text {
                                anchors.centerIn: parent
                                text: "Go"
                                color: "#ffffff"
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.submitCustomTimer()
                            }
                        }
                    }

                    // Active Countdown Bar
                    ColumnLayout {
                        visible: ThemeState.timerTotalSec > 0
                        Layout.fillWidth: true
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Text {
                                text: ThemeState.timerFormatted
                                color: ThemeState.timerRunning ? ThemeState.accentColor : ThemeState.textMuted
                                font.family: ThemeState.fontMono
                                font.pixelSize: 20
                                font.weight: Font.Bold
                            }

                            Text {
                                text: ThemeState.timerRunning ? (ThemeState.timerLabel || "Running") : "Paused"
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                            }

                            Rectangle {
                                width: 64
                                height: 26
                                radius: 0
                                color: tPauseM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                Text {
                                    anchors.centerIn: parent
                                    text: ThemeState.timerRunning ? "Pause" : "Resume"
                                    color: tPauseM.containsMouse ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: tPauseM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ThemeState.togglePauseTimer()
                                }
                            }

                            Rectangle {
                                width: 54
                                height: 26
                                radius: 0
                                color: tStopM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                                Text {
                                    anchors.centerIn: parent
                                    text: "Reset"
                                    color: tStopM.containsMouse ? "#ffffff" : ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                }

                                MouseArea {
                                    id: tStopM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: ThemeState.cancelQuickTimer()
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            height: 3
                            radius: 0
                            color: ThemeState.flyoutCardBg

                            Rectangle {
                                width: ThemeState.timerTotalSec > 0
                                    ? parent.width * Math.max(0, Math.min(1, ThemeState.timerRemainingSec / ThemeState.timerTotalSec))
                                    : 0
                                height: parent.height
                                radius: 0
                                color: ThemeState.timerRunning ? ThemeState.accentColor : ThemeState.textMuted
                            }
                        }
                    }
                }
            }

            // === MONTHLY CALENDAR + QUICK NOTE DECK ===
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: calCol.implicitHeight + 20
                radius: 0
                color: ThemeState.flyoutListBg
                border.width: 1
                border.color: ThemeState.flyoutSubBorder

                ColumnLayout {
                    id: calCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 8

                    // Calendar Header: Month Year (click to collapse) + Note toggle + Today + < >
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 26

                            RowLayout {
                                anchors.fill: parent
                                spacing: 6

                                Text {
                                    text: panel.monthNames[panel.viewMonth] + " " + panel.viewYear
                                    color: ThemeState.text
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 14
                                    font.weight: Font.DemiBold
                                }

                                Image {
                                    width: 12
                                    height: 12
                                    sourceSize: Qt.size(12, 12)
                                    source: panel.svgUri(
                                        panel.calendarExpanded
                                            ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + ThemeState.textMuted.toString() + '" stroke-width="2.2"><polyline points="6 9 12 15 18 9"/></svg>'
                                            : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + ThemeState.textMuted.toString() + '" stroke-width="2.2"><polyline points="18 15 12 9 6 15"/></svg>'
                                    )
                                }

                                Item { Layout.fillWidth: true }
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.calendarExpanded = !panel.calendarExpanded
                            }
                        }

                        // Quick Note toggle button
                        Rectangle {
                            width: 48
                            height: 24
                            radius: 0
                            color: (panel.noteExpanded || ThemeState.quickNote.trim().length > 0)
                                ? ThemeState.accentColor
                                : (noteBtnM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                            Text {
                                anchors.centerIn: parent
                                text: "Note"
                                color: (panel.noteExpanded || ThemeState.quickNote.trim().length > 0) ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }

                            MouseArea {
                                id: noteBtnM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    panel.noteExpanded = !panel.noteExpanded;
                                    if (panel.noteExpanded) noteArea.forceActiveFocus();
                                    else rootRect.forceActiveFocus();
                                }
                            }
                        }

                        // Jump to Today button (only visible when browsing another month)
                        Rectangle {
                            visible: panel.viewYear !== panel.todayYear || panel.viewMonth !== panel.todayMonth
                            width: 48
                            height: 24
                            radius: 0
                            color: todayM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                            Text {
                                anchors.centerIn: parent
                                text: "Today"
                                color: todayM.containsMouse ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 11
                                font.weight: Font.Medium
                            }

                            MouseArea {
                                id: todayM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.jumpToday()
                            }
                        }

                        // Prev Month `<`
                        Rectangle {
                            visible: panel.calendarExpanded
                            width: 24
                            height: 24
                            radius: 0
                            color: prevCalM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                            Image {
                                anchors.centerIn: parent
                                width: 12
                                height: 12
                                sourceSize: Qt.size(12, 12)
                                source: panel.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (prevCalM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2.2"><polyline points="15 18 9 12 15 6"/></svg>'
                                )
                            }

                            MouseArea {
                                id: prevCalM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.stepMonth(-1)
                            }
                        }

                        // Next Month `>`
                        Rectangle {
                            visible: panel.calendarExpanded
                            width: 24
                            height: 24
                            radius: 0
                            color: nextCalM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                            Image {
                                anchors.centerIn: parent
                                width: 12
                                height: 12
                                sourceSize: Qt.size(12, 12)
                                source: panel.svgUri(
                                    '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                    (nextCalM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                    '" stroke-width="2.2"><polyline points="9 18 15 12 9 6"/></svg>'
                                )
                            }

                            MouseArea {
                                id: nextCalM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.stepMonth(1)
                            }
                        }
                    }

                    // Weekday Headers (Mo..Su)
                    GridLayout {
                        visible: panel.calendarExpanded
                        Layout.fillWidth: true
                        columns: 7
                        columnSpacing: 2
                        rowSpacing: 0
                        uniformCellWidths: true

                        Repeater {
                            model: panel.weekHeaders

                            Text {
                                required property string modelData
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                            }
                        }
                    }

                    // Days Grid
                    GridLayout {
                        visible: panel.calendarExpanded
                        Layout.fillWidth: true
                        columns: 7
                        columnSpacing: 2
                        rowSpacing: 2
                        uniformCellWidths: true

                        Repeater {
                            model: panel.calendarCells

                            Rectangle {
                                id: dayCell
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.preferredHeight: 28
                                radius: 0
                                color: dayCell.modelData.isToday
                                    ? ThemeState.accentColor
                                    : (dayM.containsMouse ? ThemeState.flyoutCardHover : "transparent")

                                Text {
                                    anchors.centerIn: parent
                                    text: String(dayCell.modelData.day)
                                    color: dayCell.modelData.isToday
                                        ? "#ffffff"
                                        : (dayCell.modelData.inMonth ? ThemeState.text : ThemeState.textMuted)
                                    opacity: (!dayCell.modelData.isToday && !dayCell.modelData.inMonth) ? 0.35 : 1.0
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 12
                                    font.weight: dayCell.modelData.isToday ? Font.Bold : Font.Normal
                                }

                                MouseArea {
                                    id: dayM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onWheel: function(wheel) {
                                        if (wheel.angleDelta.y > 0) panel.stepMonth(-1);
                                        else if (wheel.angleDelta.y < 0) panel.stepMonth(1);
                                    }
                                }
                            }
                        }
                    }

                    // Collapsible Quick Scratch Note
                    Rectangle {
                        visible: panel.noteExpanded
                        Layout.fillWidth: true
                        implicitHeight: 62
                        radius: 0
                        color: ThemeState.flyoutItemBg
                        border.width: 1
                        border.color: noteArea.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        TextArea {
                            id: noteArea
                            anchors.fill: parent
                            padding: 8
                            text: ThemeState.quickNote
                            placeholderText: "Quick note / daily reminder..."
                            placeholderTextColor: ThemeState.textMuted
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            wrapMode: TextEdit.Wrap
                            background: null
                            onTextChanged: noteSaveDebounce.restart()
                            Keys.onEscapePressed: rootRect.forceActiveFocus()
                        }
                    }
                }
            }
        }

        MetroContextMenu {
            id: ctxMenu
        }
    }
}
