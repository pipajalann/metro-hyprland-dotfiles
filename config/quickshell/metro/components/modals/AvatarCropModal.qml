import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"

PanelWindow {
    id: modal

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: 0
    color: "transparent"
    visible: ThemeState.avatarCropOpen

    WlrLayershell.namespace: "metro-avatar-crop"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: modal.visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    readonly property int cropBoxSize: 360
    property real zoom: 1.0
    property real panX: 0.0
    property real panY: 0.0
    property bool busy: false
    property string errorMsg: ""

    readonly property real natW: Math.max(1, srcImg.sourceSize.width)
    readonly property real natH: Math.max(1, srcImg.sourceSize.height)
    readonly property bool imgReady: srcImg.status === Image.Ready && srcImg.sourceSize.width > 0 && srcImg.sourceSize.height > 0
    readonly property real baseScale: imgReady ? Math.max(cropBoxSize / natW, cropBoxSize / natH) : 1.0
    readonly property real dispW: natW * baseScale * zoom
    readonly property real dispH: natH * baseScale * zoom
    readonly property real maxPanX: Math.max(0, (dispW - cropBoxSize) / 2.0)
    readonly property real maxPanY: Math.max(0, (dispH - cropBoxSize) / 2.0)

    function clampPan() {
        panX = Math.max(-maxPanX, Math.min(maxPanX, panX));
        panY = Math.max(-maxPanY, Math.min(maxPanY, panY));
    }

    function setZoom(nextZ) {
        const clamped = Math.max(1.0, Math.min(4.0, nextZ));
        const ratio = zoom > 0 ? (clamped / zoom) : 1.0;
        zoom = clamped;
        panX = panX * ratio;
        panY = panY * ratio;
        clampPan();
    }

    function resetCrop() {
        zoom = 1.0;
        panX = 0.0;
        panY = 0.0;
        errorMsg = "";
    }

    function applyCrop() {
        if (busy || !imgReady || !ThemeState.avatarCropSource) return;
        clampPan();
        const imgLeft = (cropBoxSize - dispW) / 2.0 + panX;
        const imgTop = (cropBoxSize - dispH) / 2.0 + panY;
        const nx = Math.max(0.0, Math.min(1.0, (-imgLeft) / dispW));
        const ny = Math.max(0.0, Math.min(1.0, (-imgTop) / dispH));
        const nw = Math.max(0.01, Math.min(1.0, cropBoxSize / dispW));
        const nh = Math.max(0.01, Math.min(1.0, cropBoxSize / dispH));

        busy = true;
        errorMsg = "";
        cropProc.command = [
            ThemeState.metroCoreBin,
            "wallpaper-helper",
            "crop-avatar",
            ThemeState.avatarCropSource,
            nx.toFixed(6),
            ny.toFixed(6),
            nw.toFixed(6),
            nh.toFixed(6)
        ];
        cropProc.running = true;
    }

    onVisibleChanged: {
        if (visible) {
            resetCrop();
            keyHost.forceActiveFocus();
        }
    }

    Connections {
        target: ThemeState
        function onAvatarCropSourceChanged() {
            modal.resetCrop();
        }
    }

    Process {
        id: cropProc
        stdout: StdioCollector {
            onStreamFinished: {
                modal.busy = false;
                try {
                    const res = JSON.parse((text || "").trim() || "{}");
                    if (res.ok && res.path) {
                        ThemeState.setAvatar(res.path);
                        ThemeState.closeAvatarCrop();
                    } else {
                        modal.errorMsg = res.error || "Failed to crop photo";
                    }
                } catch (e) {
                    modal.errorMsg = "Crop error";
                }
            }
        }
        onExited: function(code) {
            if (code !== 0 && modal.busy) {
                modal.busy = false;
                modal.errorMsg = "Crop command failed";
            }
        }
    }

    Rectangle {
        id: keyHost
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.72)
        focus: true

        Keys.onEscapePressed: {
            if (!modal.busy) ThemeState.closeAvatarCrop();
        }
        Keys.onReturnPressed: modal.applyCrop()
        Keys.onEnterPressed: modal.applyCrop()
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Plus || event.key === Qt.Key_Equal) {
                event.accepted = true;
                modal.setZoom(modal.zoom + 0.15);
            } else if (event.key === Qt.Key_Minus) {
                event.accepted = true;
                modal.setZoom(modal.zoom - 0.15);
            } else if (event.key === Qt.Key_0) {
                event.accepted = true;
                modal.resetCrop();
            }
        }

        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (!modal.busy) ThemeState.closeAvatarCrop();
            }
        }

        Rectangle {
            id: dialogCard
            anchors.centerIn: parent
            width: 408
            height: contentCol.implicitHeight + 48
            radius: 0
            color: ThemeState.flyoutBg
            border.width: 1
            border.color: ThemeState.flyoutBorder

            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            ColumnLayout {
                id: contentCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 24
                spacing: 16

                // === HEADER ===
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.max(headerTextCol.implicitHeight, 34)

                    Column {
                        id: headerTextCol
                        anchors.left: parent.left
                        anchors.right: closeBtn.left
                        anchors.rightMargin: 12
                        anchors.top: parent.top
                        spacing: 2

                        Text {
                            width: parent.width
                            text: "crop profile photo"
                            color: ThemeState.text
                            font.family: ThemeState.fontLight
                            font.pixelSize: 26
                            font.weight: Font.Light
                            elide: Text.ElideRight
                        }

                        Text {
                            width: parent.width
                            text: "Drag to position, scroll or pinch to zoom (1:1)"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        id: closeBtn
                        anchors.right: parent.right
                        anchors.top: parent.top
                        width: 34
                        height: 34
                        radius: 0
                        color: closeM.containsMouse ? ThemeState.dangerColor : ThemeState.flyoutCardBg

                        Image {
                            anchors.centerIn: parent
                            width: 15
                            height: 15
                            sourceSize: Qt.size(30, 30)
                            source: MetroIcons.glyph("close", closeM.containsMouse ? "#ffffff" : ThemeState.text)
                        }

                        MouseArea {
                            id: closeM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: if (!modal.busy) ThemeState.closeAvatarCrop()
                        }
                    }
                }

                // === 1:1 INTERACTIVE CROP VIEWPORT ===
                Rectangle {
                    id: cropFrame
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: modal.cropBoxSize
                    Layout.preferredHeight: modal.cropBoxSize
                    radius: 0
                    color: "#000000"
                    clip: true

                    Image {
                        id: srcImg
                        autoTransform: true
                        asynchronous: true
                        cache: false
                        smooth: true
                        fillMode: Image.Stretch
                        source: ThemeState.avatarCropSource.length > 0 ? ("file://" + ThemeState.avatarCropSource) : ""
                        width: modal.dispW
                        height: modal.dispH
                        x: (modal.cropBoxSize - width) / 2.0 + modal.panX
                        y: (modal.cropBoxSize - height) / 2.0 + modal.panY
                        onStatusChanged: {
                            if (status === Image.Ready) modal.clampPan();
                        }
                    }

                    // Subtle 3x3 Rule-of-Thirds Metro hairlines
                    Item {
                        anchors.fill: parent
                        opacity: panArea.pressed ? 0.45 : 0.16
                        Behavior on opacity { NumberAnimation { duration: 120 } }

                        Rectangle { x: Math.round(parent.width / 3); y: 0; width: 1; height: parent.height; color: "#ffffff" }
                        Rectangle { x: Math.round(parent.width * 2 / 3); y: 0; width: 1; height: parent.height; color: "#ffffff" }
                        Rectangle { x: 0; y: Math.round(parent.height / 3); width: parent.width; height: 1; color: "#ffffff" }
                        Rectangle { x: 0; y: Math.round(parent.height * 2 / 3); width: parent.width; height: 1; color: "#ffffff" }
                    }

                    // Crisp 2px Accent Crop Border
                    Rectangle {
                        anchors.fill: parent
                        color: "transparent"
                        border.width: 2
                        border.color: ThemeState.hiAccent
                        radius: 0
                    }

                    // Loading / error fallback text
                    Text {
                        visible: !modal.imgReady
                        anchors.centerIn: parent
                        text: srcImg.status === Image.Error ? "Failed to load image" : "Loading..."
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
                    }

                    // Pinch-to-zoom for touchscreen
                    PinchHandler {
                        target: null
                        property real startZoom: 1.0
                        onActiveChanged: {
                            if (active) startZoom = modal.zoom;
                        }
                        onActiveScaleChanged: {
                            if (active) modal.setZoom(startZoom * activeScale);
                        }
                    }

                    // Drag-to-pan & Wheel-to-zoom
                    MouseArea {
                        id: panArea
                        anchors.fill: parent
                        cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        property real lastX: 0
                        property real lastY: 0

                        onPressed: function(mouse) {
                            lastX = mouse.x;
                            lastY = mouse.y;
                        }
                        onPositionChanged: function(mouse) {
                            if (!pressed || !modal.imgReady) return;
                            modal.panX += (mouse.x - lastX);
                            modal.panY += (mouse.y - lastY);
                            lastX = mouse.x;
                            lastY = mouse.y;
                            modal.clampPan();
                        }
                        onWheel: function(wheel) {
                            if (!modal.imgReady || wheel.angleDelta.y === 0) return;
                            const step = wheel.angleDelta.y > 0 ? 0.14 : -0.14;
                            modal.setZoom(modal.zoom + step);
                        }
                    }
                }

                // === ZOOM SLIDER + RESET ===
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Text {
                        text: "ZOOM"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 10
                        font.letterSpacing: 1.0
                        font.weight: Font.DemiBold
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 22

                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            height: 6
                            color: ThemeState.flyoutCardBg
                            radius: 0

                            Rectangle {
                                id: zoomFill
                                width: parent.width * Math.max(0, Math.min(1, (modal.zoom - 1.0) / 3.0))
                                height: parent.height
                                color: ThemeState.hiAccent
                                radius: 0
                            }
                        }

                        Rectangle {
                            x: Math.max(0, Math.min(parent.width - width, zoomFill.width - width / 2))
                            anchors.verticalCenter: parent.verticalCenter
                            width: 6
                            height: 16
                            color: ThemeState.text
                            radius: 0
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            function applySlider(mx) {
                                const r = Math.max(0, Math.min(1, mx / width));
                                modal.setZoom(1.0 + r * 3.0);
                            }
                            onPressed: function(mouse) { applySlider(mouse.x); }
                            onPositionChanged: function(mouse) { if (pressed) applySlider(mouse.x); }
                            onWheel: function(wheel) {
                                if (wheel.angleDelta.y !== 0) {
                                    modal.setZoom(modal.zoom + (wheel.angleDelta.y > 0 ? 0.12 : -0.12));
                                }
                            }
                        }
                    }

                    Text {
                        Layout.preferredWidth: 38
                        horizontalAlignment: Text.AlignRight
                        text: modal.zoom.toFixed(1) + "×"
                        color: ThemeState.text
                        font.family: ThemeState.fontMono
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                    }

                    Rectangle {
                        Layout.preferredWidth: 58
                        Layout.preferredHeight: 26
                        radius: 0
                        color: resetM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            anchors.centerIn: parent
                            text: "RESET"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 10
                            font.letterSpacing: 0.8
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: resetM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: modal.resetCrop()
                        }
                    }
                }

                // Error readout if any
                Text {
                    visible: modal.errorMsg.length > 0
                    Layout.fillWidth: true
                    text: modal.errorMsg
                    color: ThemeState.dangerColor
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                }

                // === ACTION BUTTONS ===
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: 0
                        color: changeM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            anchors.centerIn: parent
                            text: "CHANGE PHOTO"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.letterSpacing: 0.8
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: changeM
                            anchors.fill: parent
                            enabled: !modal.busy
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                ThemeState.closeAvatarCrop();
                                ThemeState.pickAvatar();
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 38
                        radius: 0
                        opacity: (modal.busy || !modal.imgReady) ? 0.55 : 1.0
                        color: applyM.containsMouse ? Qt.lighter(ThemeState.hiAccent, 1.08) : ThemeState.hiAccent

                        Text {
                            anchors.centerIn: parent
                            text: modal.busy ? "SAVING..." : "APPLY AVATAR"
                            color: ThemeState.hiAccentText
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.letterSpacing: 0.8
                            font.weight: Font.Bold
                        }

                        MouseArea {
                            id: applyM
                            anchors.fill: parent
                            enabled: !modal.busy && modal.imgReady
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: modal.applyCrop()
                        }
                    }
                }
            }
        }
    }
}
