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

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "transparent"
    visible: ThemeState.qrScanOpen

    WlrLayershell.namespace: "metro-qr-scan"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    mask: Region {
        item: dragArea.pressed ? overlayRoot : card
    }

    property bool loading: false
    property bool ok: false
    property string kind: "text" // "url" | "wifi" | "text"
    property string decodedText: ""
    property string wifiSsid: ""
    property string wifiPass: ""
    property string wifiSec: "wpa"
    property bool wifiConnecting: false
    property string errorText: ""
    property string _wifiPayload: ""

    Text {
        id: probeTxt
        visible: false
        text: win.kind === "wifi"
            ? ("Wi-Fi: " + win.wifiSsid + " / " + win.wifiPass)
            : (win.errorText || win.decodedText || "Scanning QR code...")
        font.family: win.kind === "url" ? ThemeState.fontMono : ThemeState.fontFamily
        font.pixelSize: 14
    }

    readonly property int maxAllowedW: Math.min(620, scrW - 96)
    readonly property int cardW: Math.max(320, Math.min(maxAllowedW, Math.ceil(probeTxt.implicitWidth) + 56))
    readonly property int bodyH: win.kind === "wifi"
        ? 58
        : Math.max(32, Math.min(Math.round(scrH * 0.5), Math.ceil(outText.implicitHeight) + 8))
    readonly property int desiredH: Math.max(118, Math.min(Math.round(scrH * 0.68), bodyH + 104))

    property real cardPosX: 40
    property real cardPosY: 40

    function clampCardPos(nx, ny) {
        cardPosX = Math.max(8, Math.min(Math.max(8, scrW - cardW - 60), nx));
        cardPosY = Math.max(8, Math.min(Math.max(8, scrH - desiredH - 12), ny));
    }

    function resetPosition() {
        if (ThemeState.qrScanAnchored) {
            clampCardPos(ThemeState.qrScanX, ThemeState.qrScanY);
        } else {
            clampCardPos(Math.round((scrW - 440) / 2), Math.round((scrH - 180) / 2));
        }
    }

    function stripTracking(raw) {
        const s = (raw || "").trim();
        const qIdx = s.indexOf("?");
        if (qIdx < 0) return s;
        const hashIdx = s.indexOf("#", qIdx);
        const base = s.substring(0, qIdx);
        const query = hashIdx >= 0 ? s.substring(qIdx + 1, hashIdx) : s.substring(qIdx + 1);
        const frag = hashIdx >= 0 ? s.substring(hashIdx) : "";
        const dropRe = /^(utm_[a-z0-9_]+|fbclid|gclid|dclid|yclid|mc_cid|mc_eid|igshid|si|ref_src|ref_url|spm|_hsenc|_hsmi|mkt_tok)$/i;
        const kept = [];
        const pairs = query.split("&");
        for (let i = 0; i < pairs.length; i++) {
            const p = pairs[i];
            if (!p) continue;
            const eq = p.indexOf("=");
            const k = eq >= 0 ? p.substring(0, eq) : p;
            if (!dropRe.test(k)) kept.push(p);
        }
        return base + (kept.length > 0 ? ("?" + kept.join("&")) : "") + frag;
    }

    function startScan() {
        const p = ThemeState.qrScanPath || "";
        resetPosition();
        loading = true;
        ok = false;
        kind = "text";
        decodedText = "";
        wifiSsid = "";
        wifiPass = "";
        wifiSec = "wpa";
        wifiConnecting = false;
        errorText = "";
        if (!p) {
            loading = false;
            errorText = "No image provided";
            return;
        }
        const cmd = [ThemeState.metroCoreBin, "qr-scan", p];
        if (ThemeState.qrScanDelete) cmd.push("--delete");
        scanProc.running = false;
        scanProc.command = cmd;
        scanProc.running = true;
    }

    function copyVal(val, msg) {
        if (!val) return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", String(val)]);
        ThemeState.showToast(msg || "Copied to clipboard");
    }

    function openDecodedUrl() {
        if (!decodedText) return;
        Quickshell.execDetached(["xdg-open", decodedText]);
        ThemeState.showToast("Opening link");
        ThemeState.closeQrScan();
    }

    function connectWifiQr() {
        if (!wifiSsid || wifiConnecting) return;
        wifiConnecting = true;
        _wifiPayload = JSON.stringify({
            ssid: wifiSsid,
            password: wifiPass || "",
            security: wifiSec || "wpa",
            hidden: false
        }) + "\n";
        wifiProc.running = false;
        wifiProc.command = [ThemeState.metroCoreBin, "wifi-connect"];
        wifiProc.running = true;
    }

    function saveToNotes() {
        if (!decodedText) return;
        noteProc._payload = decodedText;
        noteProc.running = false;
        noteProc.command = [ThemeState.metroCoreBin, "notes", "append", kind === "url" ? "QR Link" : "QR Scan"];
        noteProc.running = true;
    }

    function translateDecoded() {
        if (!decodedText) return;
        const txt = decodedText;
        const x = Math.round(cardPosX);
        const y = Math.round(cardPosY);
        ThemeState.closeQrScan();
        ThemeState.openTranslateAt(txt, x, y, cardW, 120);
    }

    onCardWChanged: clampCardPos(cardPosX, cardPosY)
    onDesiredHChanged: clampCardPos(cardPosX, cardPosY)

    Component.onCompleted: {
        if (visible) startScan();
    }

    onVisibleChanged: {
        if (visible) startScan();
    }

    Connections {
        target: ThemeState
        function onQrScanBumpChanged() {
            if (win.visible) win.startScan();
        }
    }

    Process {
        id: scanProc
        stdout: StdioCollector {
            onStreamFinished: {
                win.loading = false;
                try {
                    const res = JSON.parse(text.trim() || "{}");
                    if (res.ok) {
                        win.ok = true;
                        win.kind = String(res.kind || "text");
                        win.decodedText = String(res.text || "");
                        win.wifiSsid = String(res.wifiSsid || "");
                        win.wifiPass = String(res.wifiPass || "");
                        win.wifiSec = String(res.wifiSec || "wpa");
                        win.errorText = "";
                    } else {
                        win.ok = false;
                        win.errorText = String(res.error || "No QR code detected");
                    }
                } catch (e) {
                    win.ok = false;
                    win.errorText = "QR decode failed";
                }
            }
        }
    }

    Process {
        id: wifiProc
        stdinEnabled: true
        onStarted: {
            wifiProc.write(win._wifiPayload);
            wifiProc.stdinEnabled = false;
            wifiProc.stdinEnabled = true;
        }
        stdout: StdioCollector {
            onStreamFinished: {
                win.wifiConnecting = false;
                try {
                    const res = JSON.parse(text.trim() || "{}");
                    if (res.ok) {
                        ThemeState.showToast("Connected to " + win.wifiSsid);
                        ThemeState.closeQrScan();
                    } else {
                        ThemeState.showToast(res.message || "Wi-Fi connection failed");
                    }
                } catch (e) {
                    ThemeState.showToast("Wi-Fi connection failed");
                }
            }
        }
    }

    Process {
        id: noteProc
        stdinEnabled: true
        property string _payload: ""
        onStarted: {
            noteProc.write(noteProc._payload);
            noteProc.stdinEnabled = false;
            noteProc.stdinEnabled = true;
        }
        onExited: function(code) {
            if (code === 0) ThemeState.showToast("Saved to Quick Notes");
        }
    }

    Item {
        id: overlayRoot
        anchors.fill: parent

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

            Keys.onEscapePressed: ThemeState.closeQrScan()

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                // === BUTTER-SMOOTH DRAGGABLE HEADER ===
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
                                    ? "SCANNING QR..."
                                    : (win.errorText
                                        ? "QR NOT FOUND"
                                        : (win.kind === "url"
                                            ? "QR • LINK"
                                            : (win.kind === "wifi" ? "QR • WI-FI" : "QR • TEXT")))
                                color: win.errorText ? ThemeState.dangerColor : ThemeState.accentColor
                                font.family: ThemeState.fontMono
                                font.pixelSize: 11
                                font.weight: Font.Bold
                                Layout.fillWidth: true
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
                            onClicked: ThemeState.closeQrScan()
                        }
                    }
                }

                // === WI-FI CONTENT ===
                ColumnLayout {
                    visible: win.ok && win.kind === "wifi"
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                        Layout.fillWidth: true
                        text: "Network: " + win.wifiSsid
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: win.wifiPass ? ("Password: " + win.wifiPass) : "Open Network (no password)"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontMono
                        font.pixelSize: 13
                        elide: Text.ElideRight
                    }
                }

                // === URL / TEXT / ERROR CONTENT ===
                Flickable {
                    id: qrOutFlick
                    visible: !(win.ok && win.kind === "wifi")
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
                            const maxY = Math.max(0, qrOutFlick.contentHeight - qrOutFlick.height);
                            if (maxY <= 0) return;
                            let dy = ev.pixelDelta.y;
                            if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 68.0;
                            qrOutFlick.contentY = Math.max(0, Math.min(maxY, qrOutFlick.contentY - dy));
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
                        text: win.loading ? "Decoding QR code..." : (win.errorText || win.decodedText)
                        color: win.errorText ? ThemeState.dangerColor : ThemeState.text
                        font.family: win.kind === "url" ? ThemeState.fontMono : ThemeState.fontFamily
                        font.pixelSize: win.kind === "url" ? 13 : 15
                        wrapMode: TextEdit.WrapAnywhere
                    }
                }

                // === SMART ACTION BAR ===
                RowLayout {
                    visible: win.ok
                    Layout.fillWidth: true
                    spacing: 6

                    // URL: Clean Copy
                    Rectangle {
                        visible: win.kind === "url"
                        width: clTxt.implicitWidth + 14
                        height: 28
                        radius: 0
                        color: clM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: clTxt
                            anchors.centerIn: parent
                            text: "Copy Clean"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: clM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.copyVal(win.stripTracking(win.decodedText), "Copied clean URL")
                        }
                    }

                    // Wi-Fi: Copy Password
                    Rectangle {
                        visible: win.kind === "wifi" && win.wifiPass.length > 0
                        width: wpTxt.implicitWidth + 14
                        height: 28
                        radius: 0
                        color: wpM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: wpTxt
                            anchors.centerIn: parent
                            text: "Copy Pass"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: wpM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.copyVal(win.wifiPass, "Wi-Fi password copied")
                        }
                    }

                    // Text: Translate
                    Rectangle {
                        visible: win.kind === "text"
                        width: trTxt.implicitWidth + 14
                        height: 28
                        radius: 0
                        color: trM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: trTxt
                            anchors.centerIn: parent
                            text: "Translate"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: trM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.translateDecoded()
                        }
                    }

                    // Save to Notes (URL & Text)
                    Rectangle {
                        visible: win.kind !== "wifi"
                        width: ntTxt.implicitWidth + 14
                        height: 28
                        radius: 0
                        color: ntM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: ntTxt
                            anchors.centerIn: parent
                            text: "+ Note"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: ntM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.saveToNotes()
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Copy button (secondary for URL, primary for Text)
                    Rectangle {
                        visible: win.kind === "url"
                        width: cpUrlTxt.implicitWidth + 14
                        height: 28
                        radius: 0
                        color: cpUrlM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: ThemeState.flyoutSubBorder

                        Text {
                            id: cpUrlTxt
                            anchors.centerIn: parent
                            text: "Copy"
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                        }

                        MouseArea {
                            id: cpUrlM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: win.copyVal(win.decodedText, "Link copied")
                        }
                    }

                    // Primary Accent Action Button
                    Rectangle {
                        width: primTxt.implicitWidth + 18
                        height: 28
                        radius: 0
                        color: primM.containsMouse ? Qt.lighter(ThemeState.accentColor, 1.1) : ThemeState.accentColor

                        Text {
                            id: primTxt
                            anchors.centerIn: parent
                            text: win.kind === "url"
                                ? "Open Link"
                                : (win.kind === "wifi"
                                    ? (win.wifiConnecting ? "Connecting..." : "Connect Wi-Fi")
                                    : "Copy")
                            color: "#ffffff"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: primM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (win.kind === "url") win.openDecodedUrl();
                                else if (win.kind === "wifi") win.connectWifiQr();
                                else win.copyVal(win.decodedText, "QR text copied");
                            }
                        }
                    }
                }
            }
        }
    }
}
