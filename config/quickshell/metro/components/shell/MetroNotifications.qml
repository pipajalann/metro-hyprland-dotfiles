import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Notifications
import "../../services"
import "../common"

Item {
    id: root

    property var activeList: []

    function cleanText(raw) {
        if (!raw) return "";
        return String(raw)
            .replace(/<br\s*\/?>/gi, "\n")
            .replace(/<[^>]*>/g, "")
            .trim();
    }

    function nowTimeStr() {
        const d = new Date();
        const hh = String(d.getHours()).padStart(2, "0");
        const mm = String(d.getMinutes()).padStart(2, "0");
        return hh + ":" + mm;
    }

    NotificationServer {
        id: server
        keepOnReload: true
        bodySupported: true
        actionsSupported: true
        persistenceSupported: true
        extraHints: ["x-metro-window", "x-metro-pid", "sender-pid"]

        onNotification: function(n) {
            n.tracked = true;
            const summaryTxt = root.cleanText(n.summary);
            const bodyTxt = root.cleanText(n.body);
            const appNameStr = n.appName || "System";
            const rawT = Number(n.expireTimeout);
            let customMs = 0;
            if (rawT > 0 && rawT <= 120) {
                customMs = Math.round(rawT * 1000);
            } else if (rawT > 120 && rawT <= 120000) {
                customMs = Math.round(rawT);
            }
            const isCritical = n.urgency === NotificationUrgency.Critical;
            const isAgy = appNameStr.toLowerCase() === "antigravity";
            const ttlMs = customMs > 0
                ? customMs
                : (isAgy ? (isCritical ? 25000 : 6000) : (isCritical ? 0 : 5000));

            let defaultAct = null;
            const extraActs = [];
            const rawActions = n.actions || [];
            for (let i = 0; i < rawActions.length; i++) {
                const act = rawActions[i];
                if (!act) continue;
                const aid = String(act.identifier || "");
                const atext = String(act.text || "").trim();
                if (aid === "default") {
                    defaultAct = act;
                } else if (atext.length > 0 && extraActs.length < 3) {
                    extraActs.push({
                        id: aid,
                        text: atext,
                        actionObj: act
                    });
                }
            }

            const hints = n.hints || {};
            const winAddr = hints["x-metro-window"] ? String(hints["x-metro-window"]) : "";
            const senderPid = hints["x-metro-pid"]
                ? String(hints["x-metro-pid"])
                : (hints["sender-pid"] ? String(hints["sender-pid"]) : "");

            const isReplay = !!n.lastGeneration;
            const uid = Date.now() + Math.random();
            if (!isReplay) {
                console.info("[metro-notif]", appNameStr, "rawTimeout=", rawT, "ttlMs=", ttlMs, "actions=", rawActions.length);
            }

            const entry = {
                notif: n,
                alive: true,
                uid: uid,
                appName: appNameStr,
                appIcon: n.appIcon || n.desktopEntry || "",
                desktopEntry: n.desktopEntry || "",
                windowAddr: winAddr,
                senderPid: senderPid,
                defaultAction: defaultAct,
                extraActions: extraActs,
                summary: summaryTxt,
                body: bodyTxt,
                time: root.nowTimeStr(),
                urgent: isCritical,
                expiresAt: ttlMs > 0 ? (Date.now() + ttlMs) : 0
            };

            n.closed.connect(function() {
                entry.alive = false;
                root.removeByUid(uid, false);
                ThemeState.markNotificationClosed(uid);
            });

            ThemeState.pushNotificationHistory({
                uid: entry.uid,
                notif: n,
                alive: true,
                appName: entry.appName,
                appIcon: entry.appIcon,
                desktopEntry: entry.desktopEntry,
                windowAddr: entry.windowAddr,
                senderPid: entry.senderPid,
                defaultAction: entry.defaultAction,
                extraActions: entry.extraActions,
                summary: entry.summary,
                body: entry.body,
                time: entry.time,
                urgent: entry.urgent
            }, isReplay);

            if (!isReplay && (!ThemeState.dndEnabled || entry.urgent)) {
                const next = [entry].concat(root.activeList).slice(0, 4);
                root.activeList = next;
            }
        }
    }

    function removeByUid(uid, dismissNotif) {
        const next = [];
        for (let i = 0; i < activeList.length; i++) {
            const item = activeList[i];
            if (item.uid === uid) {
                if (dismissNotif && item.alive && item.notif) {
                    try { item.notif.dismiss(); } catch (e) {}
                }
            } else {
                next.push(item);
            }
        }
        activeList = next;
    }

    Timer {
        interval: 400
        running: root.activeList.length > 0 && !notifHover.hovered
        repeat: true
        onTriggered: {
            const now = Date.now();
            let changed = false;
            const next = [];
            for (let i = 0; i < root.activeList.length; i++) {
                const it = root.activeList[i];
                if (it.expiresAt > 0 && now >= it.expiresAt) {
                    changed = true;
                } else {
                    next.push(it);
                }
            }
            if (changed) root.activeList = next;
        }
    }

    PanelWindow {
        id: notifWindow

        anchors {
            top: true
            left: !ThemeState.taskbarOnLeft
            right: ThemeState.taskbarOnLeft
        }
        margins.top: ThemeState.toastVisible ? 54 : 12
        margins.left: !ThemeState.taskbarOnLeft ? 12 : 0
        margins.right: ThemeState.taskbarOnLeft ? 12 : 0
        exclusiveZone: 0
        implicitWidth: 344
        implicitHeight: Math.max(1, notifColumn.implicitHeight)
        color: "transparent"
        visible: root.activeList.length > 0 && !ThemeState.screenLocked && !ThemeState.notificationsOpen

        WlrLayershell.namespace: "metro-notifications"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        Column {
            id: notifColumn
            width: parent.width
            spacing: 10

            HoverHandler {
                id: notifHover
            }

            Repeater {
                model: root.activeList

                Rectangle {
                    id: card
                    required property var modelData
                    property int actionHoverCount: 0
                    readonly property bool isInteracting: cardMouse.containsMouse || cardMouse.pressed || closeNMouse.containsMouse || actionHoverCount > 0
                    width: notifColumn.width
                    height: cardContent.implicitHeight + 26
                    radius: 0
                    color: card.isInteracting ? ThemeState.flyoutCardHover : ThemeState.flyoutBg
                    border.width: card.isInteracting ? 1 : 0
                    border.color: card.modelData.urgent ? ThemeState.dangerColor : ThemeState.accentColor

                    ColumnLayout {
                        id: cardContent
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        anchors.topMargin: 13
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            MetroAppIcon {
                                iconName: card.modelData.appIcon
                                appName: card.modelData.appName
                                iconSize: 16
                                iconColor: card.modelData.urgent ? ThemeState.dangerColor : ThemeState.accentColor
                            }

                            Text {
                                Layout.fillWidth: true
                                text: card.modelData.appName.toUpperCase()
                                textFormat: Text.PlainText
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 10
                                font.letterSpacing: 0.9
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                            }

                            Text {
                                text: card.modelData.time || ""
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 10
                            }

                            Rectangle {
                                width: 22
                                height: 22
                                radius: 0
                                color: closeNMouse.containsMouse ? ThemeState.closeHoverBg : "transparent"

                                Text {
                                    anchors.centerIn: parent
                                    text: "✕"
                                    color: closeNMouse.containsMouse ? ThemeState.closeHoverFg : ThemeState.textMuted
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                }

                                MouseArea {
                                    id: closeNMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.removeByUid(card.modelData.uid, true)
                                }
                            }
                        }

                        Text {
                            visible: card.modelData.summary.length > 0
                            Layout.fillWidth: true
                            text: card.modelData.summary
                            textFormat: Text.PlainText
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            wrapMode: Text.WordWrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }

                        Text {
                            visible: card.modelData.body.length > 0
                            Layout.fillWidth: true
                            text: card.modelData.body
                            textFormat: Text.PlainText
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            wrapMode: Text.WordWrap
                            maximumLineCount: 3
                            elide: Text.ElideRight
                        }

                        Flow {
                            visible: card.modelData.extraActions && card.modelData.extraActions.length > 0
                            Layout.fillWidth: true
                            Layout.topMargin: 4
                            spacing: 6

                            Repeater {
                                model: card.modelData.extraActions || []

                                Rectangle {
                                    id: actBtn
                                    required property var modelData
                                    height: 26
                                    width: Math.min(cardContent.width, actText.implicitWidth + 20)
                                    radius: 0
                                    color: actMouse.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg
                                    border.width: 1
                                    border.color: actMouse.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                                    Text {
                                        id: actText
                                        anchors.centerIn: parent
                                        width: Math.min(implicitWidth, actBtn.width - 12)
                                        text: actBtn.modelData.text
                                        textFormat: Text.PlainText
                                        color: actMouse.containsMouse ? "#ffffff" : ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 11
                                        font.weight: Font.DemiBold
                                        elide: Text.ElideRight
                                        horizontalAlignment: Text.AlignHCenter
                                    }

                                    MouseArea {
                                        id: actMouse
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onEntered: card.actionHoverCount += 1
                                        onExited: card.actionHoverCount = Math.max(0, card.actionHoverCount - 1)
                                        onClicked: {
                                            const item = card.modelData;
                                            const aid = actBtn.modelData.id;
                                            root.removeByUid(item.uid, false);
                                            ThemeState.activateNotification(item, aid, true);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: cardMouse
                        anchors.fill: parent
                        z: -1
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            const item = card.modelData;
                            root.removeByUid(item.uid, false);
                            ThemeState.activateNotification(item, "", true);
                        }
                    }
                }
            }
        }
    }
}
