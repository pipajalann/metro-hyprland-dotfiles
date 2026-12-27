import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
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
    visible: ThemeState.clipboardOpen

    WlrLayershell.namespace: "metro-clipboard"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: ThemeState.clipboardOpen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

    readonly property string coreBin: Quickshell.env("HOME") + "/.local/bin/metro-core"
    readonly property string ocrScriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/ocr-screen.sh"
    property var allItems: []
    property bool recordingPaused: false
    property bool qrModalOpen: false
    property string qrItemId: ""
    property string qrImagePath: ""
    property int qrNonce: 0
    property string qrPreviewText: ""
    property string filterText: ""
    property string emojiQuery: ""
    property string emojiCategory: "All"
    property var recentEmojis: []

    readonly property var emojiCatalog: [
        // Faces
        { e: "😀", c: "Faces", k: "grinning smile happy senyum senang" },
        { e: "😄", c: "Faces", k: "smile happy laugh senyum ketawa" },
        { e: "😁", c: "Faces", k: "grin teeth senyum nyengir" },
        { e: "😂", c: "Faces", k: "joy laugh lol tears ketawa ngakak wkwk" },
        { e: "🤣", c: "Faces", k: "rofl laugh lol ngakak ketawa guling" },
        { e: "😊", c: "Faces", k: "blush smile happy senyum manis" },
        { e: "🙂", c: "Faces", k: "slightly smiling senyum tipis" },
        { e: "😉", c: "Faces", k: "wink kedip" },
        { e: "😍", c: "Faces", k: "heart eyes love suka cinta" },
        { e: "🥰", c: "Faces", k: "smiling hearts love sayang cinta" },
        { e: "😘", c: "Faces", k: "kiss love cium" },
        { e: "😎", c: "Faces", k: "sunglasses cool keren santai" },
        { e: "🤩", c: "Faces", k: "star struck wow kagum keren" },
        { e: "🥳", c: "Faces", k: "party celebrate selamat pesta" },
        { e: "😏", c: "Faces", k: "smirk smug senyum miring" },
        { e: "🤔", c: "Faces", k: "thinking hmm mikir bingung" },
        { e: "🫡", c: "Faces", k: "salute respect hormat siap" },
        { e: "😐", c: "Faces", k: "neutral flat datar" },
        { e: "😑", c: "Faces", k: "expressionless datar males" },
        { e: "🙄", c: "Faces", k: "eye roll whatever males" },
        { e: "😮", c: "Faces", k: "open mouth wow kaget" },
        { e: "😱", c: "Faces", k: "scream shock kaget takut" },
        { e: "😳", c: "Faces", k: "flushed shy malu kaget" },
        { e: "🥺", c: "Faces", k: "pleading cute mohon sedih" },
        { e: "😢", c: "Faces", k: "cry sad tear sedih nangis" },
        { e: "😭", c: "Faces", k: "sob crying sad nangis sedih banget" },
        { e: "😤", c: "Faces", k: "triumph huff kesel marah" },
        { e: "😠", c: "Faces", k: "angry mad marah kesel" },
        { e: "😡", c: "Faces", k: "rage angry furious marah banget" },
        { e: "🤯", c: "Faces", k: "mind blown shock kaget pusing" },
        { e: "😴", c: "Faces", k: "sleep tired ngantuk tidur" },
        { e: "🥱", c: "Faces", k: "yawn sleepy ngantuk bosan" },
        { e: "🤒", c: "Faces", k: "sick fever sakit demam" },
        { e: "🤢", c: "Faces", k: "nauseated sick mual" },
        { e: "🤡", c: "Faces", k: "clown badut" },
        { e: "💀", c: "Faces", k: "skull dead mati ngakak" },
        { e: "👻", c: "Faces", k: "ghost hantu" },
        { e: "🫠", c: "Faces", k: "melting leleh pasrah" },
        { e: "😅", c: "Faces", k: "sweat smile nervous canggung wkwk" },
        { e: "😬", c: "Faces", k: "grimace awkward canggung" },
        { e: "😌", c: "Faces", k: "relieved calm lega tenang" },
        { e: "😇", c: "Faces", k: "angel innocent polos" },
        // Hands
        { e: "👍", c: "Hands", k: "thumbs up ok good mantap bagus setuju" },
        { e: "👎", c: "Hands", k: "thumbs down bad no kurang tidak" },
        { e: "👌", c: "Hands", k: "ok hand oke sip mantap" },
        { e: "✌️", c: "Hands", k: "peace victory damai" },
        { e: "🤞", c: "Hands", k: "crossed fingers hope semoga" },
        { e: "🤟", c: "Hands", k: "love you hand rock" },
        { e: "🤘", c: "Hands", k: "rock metal" },
        { e: "👏", c: "Hands", k: "clap applause tepuk tangan hebat" },
        { e: "🙌", c: "Hands", k: "raising hands hooray mantap hore" },
        { e: "🙏", c: "Hands", k: "pray thanks please makasih tolong maaf" },
        { e: "🤝", c: "Hands", k: "handshake deal sepakat salam" },
        { e: "💪", c: "Hands", k: "muscle strong semangat kuat" },
        { e: "👋", c: "Hands", k: "wave hello bye halo dadah" },
        { e: "🫶", c: "Hands", k: "heart hands love sayang" },
        { e: "👀", c: "Hands", k: "eyes look lihat intip" },
        { e: "✍️", c: "Hands", k: "writing tulis catat" },
        { e: "☝️", c: "Hands", k: "point up satu atas" },
        { e: "👇", c: "Hands", k: "point down bawah" },
        // Hearts
        { e: "❤️", c: "Hearts", k: "red heart love cinta hati merah" },
        { e: "🧡", c: "Hearts", k: "orange heart cinta hati" },
        { e: "💛", c: "Hearts", k: "yellow heart cinta hati" },
        { e: "💚", c: "Hearts", k: "green heart cinta hati" },
        { e: "💙", c: "Hearts", k: "blue heart cinta hati biru" },
        { e: "💜", c: "Hearts", k: "purple heart cinta hati ungu" },
        { e: "🖤", c: "Hearts", k: "black heart cinta hati hitam" },
        { e: "🤍", c: "Hearts", k: "white heart cinta hati putih" },
        { e: "💔", c: "Hearts", k: "broken heart patah hati sedih" },
        { e: "💕", c: "Hearts", k: "two hearts love cinta" },
        { e: "💖", c: "Hearts", k: "sparkling heart love cinta" },
        { e: "💘", c: "Hearts", k: "cupid heart love cinta" },
        // Objects
        { e: "🔥", c: "Objects", k: "fire hot lit api keren gacor" },
        { e: "✨", c: "Objects", k: "sparkles shine bintang kilau" },
        { e: "⭐", c: "Objects", k: "star favorite bintang" },
        { e: "🌟", c: "Objects", k: "glowing star bintang" },
        { e: "💯", c: "Objects", k: "100 perfect mantap seratus" },
        { e: "🎉", c: "Objects", k: "tada party celebrate selamat pesta" },
        { e: "🎊", c: "Objects", k: "confetti party selamat" },
        { e: "🚀", c: "Objects", k: "rocket launch fast roket gas" },
        { e: "⚡", c: "Objects", k: "zap lightning fast petir cepat" },
        { e: "💡", c: "Objects", k: "bulb idea ide lampu" },
        { e: "💻", c: "Objects", k: "laptop computer code kerja ngoding" },
        { e: "📱", c: "Objects", k: "phone mobile hp" },
        { e: "🎮", c: "Objects", k: "game controller gaming main" },
        { e: "🎧", c: "Objects", k: "headphones music audio musik" },
        { e: "🎵", c: "Objects", k: "music note musik lagu" },
        { e: "📸", c: "Objects", k: "camera photo foto" },
        { e: "📁", c: "Objects", k: "folder file dokumen" },
        { e: "📝", c: "Objects", k: "memo note tulis catatan" },
        { e: "📌", c: "Objects", k: "pin penting" },
        { e: "🔒", c: "Objects", k: "lock secure kunci aman" },
        { e: "🔑", c: "Objects", k: "key kunci" },
        { e: "☕", c: "Objects", k: "coffee kopi santai" },
        { e: "🍕", c: "Objects", k: "pizza food makan" },
        { e: "🍜", c: "Objects", k: "noodles ramen mie makan" },
        { e: "🍔", c: "Objects", k: "burger food makan" },
        { e: "💸", c: "Objects", k: "money flying uang duit" },
        { e: "💰", c: "Objects", k: "money bag uang duit" },
        { e: "🏆", c: "Objects", k: "trophy win juara piala" },
        { e: "🎯", c: "Objects", k: "target bullseye tepat" },
        { e: "🛠️", c: "Objects", k: "tools wrench fix perbaiki" },
        { e: "⏰", c: "Objects", k: "alarm clock time jam waktu" },
        { e: "📅", c: "Objects", k: "calendar date tanggal jadwal" },
        // Symbols
        { e: "✅", c: "Symbols", k: "check done ok beres centang selesai" },
        { e: "❌", c: "Symbols", k: "cross wrong no batal silang salah" },
        { e: "⚠️", c: "Symbols", k: "warning alert hati hati peringatan" },
        { e: "❗", c: "Symbols", k: "exclamation important penting seru" },
        { e: "❓", c: "Symbols", k: "question ask tanya bingung" },
        { e: "ℹ️", c: "Symbols", k: "info information informasi" },
        { e: "➕", c: "Symbols", k: "plus add tambah" },
        { e: "➖", c: "Symbols", k: "minus remove kurang" },
        { e: "➡️", c: "Symbols", k: "arrow right kanan lanjut" },
        { e: "⬅️", c: "Symbols", k: "arrow left kiri balik" },
        { e: "⬆️", c: "Symbols", k: "arrow up atas naik" },
        { e: "⬇️", c: "Symbols", k: "arrow down bawah turun" },
        { e: "🔄", c: "Symbols", k: "refresh reload ulang" },
        { e: "🔴", c: "Symbols", k: "red circle merah" },
        { e: "🟢", c: "Symbols", k: "green circle hijau" },
        { e: "🔵", c: "Symbols", k: "blue circle biru" },
        { e: "🟡", c: "Symbols", k: "yellow circle kuning" },
        { e: "⚫", c: "Symbols", k: "black circle hitam" },
        { e: "⚪", c: "Symbols", k: "white circle putih" }
    ]

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    readonly property var filteredItems: {
        const q = filterText.trim().toLowerCase();
        if (!q) return allItems;
        const out = [];
        for (let i = 0; i < allItems.length; i++) {
            const it = allItems[i];
            const hay = ((it.text || "") + " " + (it.preview || "") + " " + (it.type || "") + (it.pinned ? " pinned" : "")).toLowerCase();
            if (hay.includes(q)) out.push(it);
        }
        return out;
    }

    readonly property var filteredEmojis: {
        if (!panel.visible || ThemeState.clipboardTab !== "emoji") return [];
        const q = emojiQuery.trim().toLowerCase();
        const cat = emojiCategory;
        const out = [];
        const seen = {};
        if (!q && cat === "All" && recentEmojis.length > 0) {
            for (let r = 0; r < recentEmojis.length; r++) {
                const em = recentEmojis[r];
                if (!seen[em]) {
                    seen[em] = true;
                    out.push({ e: em, c: "Recent", k: "" });
                }
            }
        }
        for (let i = 0; i < emojiCatalog.length; i++) {
            const item = emojiCatalog[i];
            if (q) {
                if (item.k.includes(q) || item.e === q) {
                    if (!seen[item.e]) {
                        seen[item.e] = true;
                        out.push(item);
                    }
                }
            } else {
                if (cat === "All" || item.c === cat) {
                    if (!seen[item.e]) {
                        seen[item.e] = true;
                        out.push(item);
                    }
                }
            }
        }
        return out;
    }

    Component.onCompleted: {
        if (visible) reloadList();
    }

    onVisibleChanged: {
        ctxMenu.close();
        if (!visible && qrModalOpen) {
            closeQrModal();
        }
        if (visible) {
            filterText = "";
            emojiQuery = "";
            reloadList();
            focusDelay.restart();
        }
    }

    Connections {
        target: ThemeState
        function onClipboardTabChanged() {
            ctxMenu.close();
            if (panel.visible) focusDelay.restart();
        }
    }

    Timer {
        id: focusDelay
        interval: 40
        repeat: false
        onTriggered: {
            if (!panel.visible) return;
            if (ThemeState.clipboardTab === "emoji") {
                emojiSearch.forceActiveFocus();
            } else {
                rootRect.forceActiveFocus();
            }
        }
    }

    function reloadList() {
        if (!listProc.running) listProc.running = true;
        if (!statusProc.running) statusProc.running = true;
    }

    function togglePauseRecording() {
        if (!pauseProc.running) pauseProc.running = true;
    }

    function togglePinItem(itemId) {
        if (pinProc.running) return;
        pinProc.command = [coreBin, "clip-store", "toggle-pin", String(itemId)];
        pinProc.running = true;
    }

    function showQrForItemId(itemId) {
        if (!itemId || qrProc.running) return;
        qrProc.command = [coreBin, "clip-store", "qr", String(itemId)];
        qrProc.running = true;
    }

    function showQrForItem(item) {
        if (!item || item.type === "image") return;
        showQrForItemId(item.id);
    }

    function shareItemToPhone(itemId) {
        if (!itemId || sharePhoneProc.running) return;
        sharePhoneProc.command = [coreBin, "clip-store", "share-phone", String(itemId)];
        sharePhoneProc.running = true;
    }

    function closeQrModal() {
        const p = qrImagePath;
        qrModalOpen = false;
        qrItemId = "";
        qrImagePath = "";
        qrPreviewText = "";
        if (p && p.length > 0) {
            Quickshell.execDetached(["rm", "-f", p]);
        }
    }

    function copyItem(item) {
        Quickshell.execDetached([coreBin, "clip-store", "copy", String(item.id)]);
        ThemeState.closeClipboard();
        ThemeState.showToast(item.type === "image" ? "Image copied to clipboard" : "Copied to clipboard");
    }

    function ocrImageItem(item) {
        if (!item || !item.imagePath) return;
        ThemeState.closeClipboard();
        ThemeState.showToast("Extracting text...");
        Quickshell.execDetached([ocrScriptPath, "file", item.imagePath]);
    }

    function extractColorHex(raw) {
        const s = (raw || "").trim();
        if (/^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(s)) return s;
        const m = /^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})/.exec(s);
        if (m) {
            const r = Math.min(255, parseInt(m[1], 10));
            const g = Math.min(255, parseInt(m[2], 10));
            const b = Math.min(255, parseInt(m[3], 10));
            const h = function(n) { return (n < 16 ? "0" : "") + n.toString(16); };
            return "#" + h(r) + h(g) + h(b);
        }
        return "";
    }

    function isHttpUrl(raw) {
        const s = (raw || "").trim();
        return /^https?:\/\/\S+$/.test(s) && s.indexOf("\n") < 0;
    }

    function stripTrackingUrl(raw) {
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

    function openUrlItem(raw) {
        const u = (raw || "").trim();
        if (!u) return;
        ThemeState.closeClipboard();
        Quickshell.execDetached(["xdg-open", u]);
        ThemeState.showToast("Opening link");
    }

    function copyCleanUrl(raw) {
        const cleaned = stripTrackingUrl(raw);
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", cleaned]);
        ThemeState.closeClipboard();
        ThemeState.showToast(cleaned === (raw || "").trim() ? "URL already clean (copied)" : "Copied clean URL");
    }

    function searchWebItem(raw) {
        const q = (raw || "").trim().slice(0, 400);
        if (!q) return;
        ThemeState.closeClipboard();
        Quickshell.execDetached(["xdg-open", "https://www.google.com/search?q=" + encodeURIComponent(q)]);
        ThemeState.showToast("Searching web");
    }

    function translateClipItem(item) {
        if (!item || item.type === "image") return;
        const txt = (item.text || item.preview || "").trim();
        if (!txt) return;
        ThemeState.openTranslate(txt, "auto");
    }

    function saveClipToNotes(item) {
        if (!item || item.type === "image") return;
        const txt = (item.text || item.preview || "").trim();
        if (!txt) return;
        Quickshell.execDetached([
            "sh", "-c",
            "printf '%s' \"$1\" | \"$2\" notes append",
            "sh", txt, coreBin
        ]);
        ThemeState.showToast("Saved to Quick Notes");
    }

    function saveClipAsTxt(item) {
        if (!item || item.type === "image") return;
        const txt = (item.text || item.preview || "");
        if (!txt) return;
        Quickshell.execDetached([
            "sh", "-c",
            "mkdir -p \"$HOME/Documents\" && F=\"$HOME/Documents/clip-$(date +%Y%m%d-%H%M%S).txt\" && printf '%s' \"$1\" > \"$F\"",
            "sh", txt
        ]);
        ThemeState.showToast("Saved to ~/Documents");
    }

    function pickEmoji(em) {
        Quickshell.execDetached(["wl-copy", "--", em]);
        const next = [em];
        for (let i = 0; i < recentEmojis.length; i++) {
            if (recentEmojis[i] !== em) next.push(recentEmojis[i]);
            if (next.length >= 12) break;
        }
        recentEmojis = next;
        ThemeState.closeClipboard();
        ThemeState.showToast("Copied " + em);
    }

    function deleteItem(itemId) {
        delProc.command = [coreBin, "clip-store", "delete", String(itemId)];
        delProc.running = true;
    }

    function clearAll() {
        if (!clearProc.running) clearProc.running = true;
    }

    Process {
        id: listProc
        command: [panel.coreBin, "clip-store", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "[]");
                    if (Array.isArray(parsed)) panel.allItems = parsed;
                } catch (e) {
                    panel.allItems = [];
                }
            }
        }
    }

    Process {
        id: statusProc
        command: [panel.coreBin, "clip-store", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    panel.recordingPaused = !!parsed.paused;
                } catch (e) {}
            }
        }
    }

    Process {
        id: pauseProc
        command: [panel.coreBin, "clip-store", "toggle-pause"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    panel.recordingPaused = !!parsed.paused;
                    ThemeState.showToast(panel.recordingPaused ? "Clipboard paused (Incognito)" : "Clipboard recording resumed");
                } catch (e) {}
            }
        }
    }

    Process {
        id: pinProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (parsed.ok) {
                        ThemeState.showToast(parsed.pinned ? "Pinned to top" : "Unpinned");
                    }
                } catch (e) {}
                panel.reloadList();
            }
        }
    }

    Process {
        id: qrProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (parsed.ok && parsed.path) {
                        panel.qrImagePath = "";
                        panel.qrItemId = parsed.itemId || "";
                        panel.qrPreviewText = parsed.preview || "";
                        panel.qrNonce = parsed.nonce || Date.now();
                        panel.qrImagePath = parsed.path;
                        panel.qrModalOpen = true;
                    } else if (parsed.error) {
                        ThemeState.showToast(parsed.error);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: sharePhoneProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (parsed.ok) {
                        ThemeState.showToast(parsed.message || "Sent to phone");
                    } else if (parsed.fallbackQr && parsed.itemId) {
                        ThemeState.showToast(parsed.error || "Showing QR code");
                        panel.showQrForItemId(parsed.itemId);
                    } else if (parsed.error) {
                        ThemeState.showToast(parsed.error);
                    }
                } catch (e) {}
            }
        }
    }

    Process {
        id: delProc
        onExited: panel.reloadList()
    }

    Process {
        id: clearProc
        command: [panel.coreBin, "clip-store", "clear"]
        stdout: StdioCollector {
            onStreamFinished: {
                let kept = 0;
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    kept = Number(parsed.keptPinned) || 0;
                } catch (e) {}
                ThemeState.showToast(kept > 0 ? ("Cleared unpinned (" + kept + " pinned kept)") : "Clipboard cleared");
                panel.reloadList();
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
            x: panel.visible ? 0 : 24
            Behavior on x { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
        }
        Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

        Component.onCompleted: if (panel.visible) forceActiveFocus()
        Keys.onEscapePressed: {
            if (panel.qrModalOpen) panel.closeQrModal();
            else if (ctxMenu.isOpen) ctxMenu.close();
            else ThemeState.closeClipboard();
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
            anchors.topMargin: 28
            anchors.bottomMargin: 24
            spacing: 14

            // === HEADER: BACK + TABS (clipboard | emoji) + CLEAR ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 14

                Rectangle {
                    width: 34
                    height: 34
                    radius: 0
                    color: backM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 16
                        height: 16
                        sourceSize: Qt.size(16, 16)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (backM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="15 18 9 12 15 6"/></svg>'
                        )
                    }

                    MouseArea {
                        id: backM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.toggleActionCenter()
                    }
                }

                Text {
                    text: "clipboard"
                    color: ThemeState.clipboardTab === "clipboard" ? ThemeState.text : ThemeState.textMuted
                    font.family: ThemeState.fontLight
                    font.pixelSize: 28
                    font.weight: Font.Light

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.clipboardTab = "clipboard"
                    }
                }

                Text {
                    text: "emoji"
                    color: ThemeState.clipboardTab === "emoji" ? ThemeState.text : ThemeState.textMuted
                    font.family: ThemeState.fontLight
                    font.pixelSize: 28
                    font.weight: Font.Light
                    Layout.fillWidth: true

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.clipboardTab = "emoji"
                    }
                }

                // Pause / Incognito Recording Toggle
                Rectangle {
                    visible: ThemeState.clipboardTab === "clipboard"
                    width: 34
                    height: 32
                    radius: 0
                    color: panel.recordingPaused
                        ? "#f0a30a"
                        : (pauseClipM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg)

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            panel.recordingPaused
                                ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="2"><path d="M17.94 17.94A10.07 10.07 0 0 1 12 20c-7 0-11-8-11-8a18.45 18.45 0 0 1 5.06-5.94"/><path d="M9.9 4.24A9.12 9.12 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19"/><line x1="1" y1="1" x2="23" y2="23"/></svg>'
                                : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                  (pauseClipM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                  '" stroke-width="2"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>'
                        )
                    }

                    MouseArea {
                        id: pauseClipM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.togglePauseRecording()
                    }
                }

                Rectangle {
                    visible: ThemeState.clipboardTab === "clipboard" && panel.allItems.length > 0
                    width: 34
                    height: 32
                    radius: 0
                    color: clrM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                    Image {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        sourceSize: Qt.size(15, 15)
                        source: panel.svgUri(
                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                            (clrM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                            '" stroke-width="2"><polyline points="3 6 5 6 21 6"/><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"/><path d="M10 11v6M14 11v6"/></svg>'
                        )
                    }

                    MouseArea {
                        id: clrM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.clearAll()
                    }
                }
            }

            // =====================================================
            // TAB 1: CLIPBOARD (TEXT + SCREENSHOTS + PIN + 1-CLICK QR / SEND TO HP)
            // =====================================================
            ColumnLayout {
                visible: ThemeState.clipboardTab === "clipboard"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 14

                Rectangle {
                    visible: panel.recordingPaused
                    Layout.fillWidth: true
                    implicitHeight: 34
                    radius: 0
                    color: "#f0a30a"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8

                        Text {
                            text: "Incognito active"
                            color: "#000000"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            Layout.fillWidth: true
                        }

                        Text {
                            text: "Resume"
                            color: "#000000"
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.Bold
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: panel.togglePauseRecording()
                    }
                }

                TextField {
                    id: clipSearch
                    visible: panel.allItems.length > 0
                    Layout.fillWidth: true
                    implicitHeight: 38
                    text: panel.filterText
                    placeholderText: "Search clipboard..."
                    placeholderTextColor: ThemeState.textMuted
                    color: ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                    leftPadding: 12
                    rightPadding: 12
                    background: Rectangle {
                        color: ThemeState.flyoutListBg
                        border.width: 1
                        border.color: clipSearch.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                        radius: 0
                    }
                    onTextEdited: panel.filterText = text
                    Keys.onEscapePressed: {
                        if (ctxMenu.isOpen) ctxMenu.close();
                        else ThemeState.closeClipboard();
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: ThemeState.flyoutSubBorder
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    ListView {
                        id: clipList
                        visible: panel.filteredItems.length > 0
                        anchors.fill: parent
                        clip: true
                        spacing: 8
                        model: panel.filteredItems

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: function(ev) {
                                const maxY = Math.max(0, clipList.contentHeight - clipList.height);
                                if (maxY <= 0) return;
                                let dy = ev.pixelDelta.y;
                                if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 90.0;
                                clipList.contentY = Math.max(0, Math.min(maxY, clipList.contentY - dy));
                                ev.accepted = true;
                            }
                        }

                        ScrollBar.vertical: ScrollBar {
                            width: 4
                            policy: ScrollBar.AsNeeded
                            contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                        }

                        delegate: Rectangle {
                            id: clipRow
                            required property var modelData
                            readonly property bool isImage: modelData.type === "image" && !!(modelData.imagePath)
                            readonly property bool isPinned: !!modelData.pinned
                            readonly property string swatchColor: isImage ? "" : panel.extractColorHex(modelData.text || modelData.preview || "")
                            readonly property bool isUrl: !isImage && panel.isHttpUrl(modelData.text || modelData.preview || "")
                            readonly property bool rowHovered: clipMouse.containsMouse || pinBtnM.containsMouse || qrBtnM.containsMouse || phoneBtnM.containsMouse || urlBtnM.containsMouse
                            width: clipList.width
                            height: isImage ? 142 : 70
                            radius: 0
                            color: rowHovered ? ThemeState.flyoutCardHover : ThemeState.flyoutItemBg
                            border.width: 1
                            border.color: (rowHovered || isPinned) ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                            // Text entry layout
                            ColumnLayout {
                                visible: !clipRow.isImage
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                anchors.topMargin: 9
                                anchors.bottomMargin: 8
                                spacing: 4

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Rectangle {
                                        visible: clipRow.swatchColor.length > 0
                                        width: 22
                                        height: 22
                                        radius: 0
                                        color: clipRow.swatchColor || "transparent"
                                        border.width: 1
                                        border.color: ThemeState.flyoutBorder
                                        Layout.alignment: Qt.AlignVCenter
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        Layout.rightMargin: 2
                                        text: clipRow.modelData.preview || ""
                                        textFormat: Text.PlainText
                                        color: ThemeState.text
                                        font.family: clipRow.swatchColor.length > 0 ? ThemeState.fontMono : ThemeState.fontFamily
                                        font.pixelSize: 13
                                        maximumLineCount: 2
                                        wrapMode: Text.WrapAnywhere
                                        elide: Text.ElideRight
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Text {
                                        visible: clipRow.isPinned
                                        text: "PINNED"
                                        color: ThemeState.accentColor
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 10
                                        font.letterSpacing: 0.7
                                        font.weight: Font.Bold
                                    }

                                    Text {
                                        visible: clipRow.swatchColor.length > 0
                                        text: "COLOR"
                                        color: ThemeState.accentColor
                                        font.family: ThemeState.fontMono
                                        font.pixelSize: 10
                                        font.weight: Font.Bold
                                    }

                                    Text {
                                        visible: clipRow.isUrl
                                        text: "LINK"
                                        color: ThemeState.accentColor
                                        font.family: ThemeState.fontMono
                                        font.pixelSize: 10
                                        font.weight: Font.Bold
                                    }

                                    Text {
                                        visible: !!(clipRow.modelData.time)
                                        text: clipRow.modelData.time || ""
                                        color: ThemeState.textMuted
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 11
                                    }

                                    Item { Layout.fillWidth: true }
                                }
                            }

                            // Image / Screenshot thumbnail entry layout
                            ColumnLayout {
                                visible: clipRow.isImage
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 6

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    color: "#000000"
                                    radius: 0
                                    clip: true

                                    Image {
                                        anchors.fill: parent
                                        source: clipRow.isImage ? ("file://" + clipRow.modelData.imagePath) : ""
                                        fillMode: Image.PreserveAspectFit
                                        asynchronous: true
                                        cache: false
                                        smooth: true
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8

                                    Text {
                                        visible: clipRow.isPinned
                                        text: "PINNED"
                                        color: ThemeState.accentColor
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 10
                                        font.letterSpacing: 0.7
                                        font.weight: Font.Bold
                                    }

                                    Text {
                                        Layout.fillWidth: true
                                        text: clipRow.modelData.preview || "Image"
                                        color: ThemeState.text
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 11
                                        font.weight: Font.Medium
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        text: clipRow.modelData.time || ""
                                        color: ThemeState.textMuted
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 11
                                    }

                                    // Reserve space for bottom-right quick action buttons
                                    Item { width: 58; height: 1 }
                                }
                            }

                            MouseArea {
                                id: clipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function(mouse) {
                                    if (mouse.button === Qt.RightButton) {
                                        const pt = clipRow.mapToItem(rootRect, mouse.x, mouse.y);
                                        const opts = [
                                            {
                                                label: clipRow.isImage ? "Copy image" : "Copy",
                                                action: function() { panel.copyItem(clipRow.modelData); }
                                            },
                                            {
                                                label: clipRow.isPinned ? "Unpin" : "Pin to top",
                                                action: function() { panel.togglePinItem(clipRow.modelData.id); }
                                            },
                                            {
                                                label: "Send to Phone",
                                                action: function() { panel.shareItemToPhone(clipRow.modelData.id); }
                                            }
                                        ];
                                        if (clipRow.isImage) {
                                            opts.push({
                                                label: "Extract text (OCR)",
                                                action: function() { panel.ocrImageItem(clipRow.modelData); }
                                            });
                                            opts.push({
                                                label: "Scan QR Code",
                                                action: function() { ThemeState.openQrScan(clipRow.modelData.imagePath, false); }
                                            });
                                        } else {
                                            if (clipRow.isUrl) {
                                                opts.push({
                                                    label: "Open in browser",
                                                    action: function() { panel.openUrlItem(clipRow.modelData.text || clipRow.modelData.preview); }
                                                });
                                                opts.push({
                                                    label: "Copy clean link (no tracking)",
                                                    action: function() { panel.copyCleanUrl(clipRow.modelData.text || clipRow.modelData.preview); }
                                                });
                                            }
                                            opts.push({
                                                label: "Translate (EN ↔ ID)",
                                                action: function() { panel.translateClipItem(clipRow.modelData); }
                                            });
                                            opts.push({
                                                label: "Save to Quick Notes",
                                                action: function() { panel.saveClipToNotes(clipRow.modelData); }
                                            });
                                            if (!clipRow.isUrl) {
                                                opts.push({
                                                    label: "Search Web",
                                                    action: function() { panel.searchWebItem(clipRow.modelData.text || clipRow.modelData.preview); }
                                                });
                                            }
                                            opts.push({
                                                label: "Save as .txt",
                                                action: function() { panel.saveClipAsTxt(clipRow.modelData); }
                                            });
                                            opts.push({
                                                label: "Show QR Code",
                                                action: function() { panel.showQrForItem(clipRow.modelData); }
                                            });
                                        }
                                        opts.push({
                                            label: "Delete",
                                            danger: true,
                                            action: function() { panel.deleteItem(clipRow.modelData.id); }
                                        });
                                        opts.push({ separator: true });
                                        opts.push({
                                            label: "Clear unpinned",
                                            danger: true,
                                            action: function() { panel.clearAll(); }
                                        });
                                        ctxMenu.open(pt.x, pt.y, opts);
                                    } else if (mouse.button === Qt.MiddleButton) {
                                        panel.deleteItem(clipRow.modelData.id);
                                    } else {
                                        panel.copyItem(clipRow.modelData);
                                    }
                                }
                            }

                            // === 1-CLICK QUICK ACTION STRIP (PIN + QR + SEND TO HP) ===
                            Row {
                                z: 5
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.rightMargin: 8
                                anchors.bottomMargin: 6
                                spacing: 4
                                visible: clipRow.rowHovered || clipRow.isPinned

                                // 0. Instant Open Link button (for URLs)
                                Rectangle {
                                    visible: clipRow.isUrl && clipRow.rowHovered
                                    width: 24
                                    height: 24
                                    radius: 0
                                    color: urlBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                    Image {
                                        anchors.centerIn: parent
                                        width: 12
                                        height: 12
                                        sourceSize: Qt.size(12, 12)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (urlBtnM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/><polyline points="15 3 21 3 21 9"/><line x1="10" y1="14" x2="21" y2="3"/></svg>'
                                        )
                                    }

                                    MouseArea {
                                        id: urlBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panel.openUrlItem(clipRow.modelData.text || clipRow.modelData.preview)
                                    }
                                }

                                // 1. Pin / Unpin button
                                Rectangle {
                                    width: 24
                                    height: 24
                                    radius: 0
                                    color: clipRow.isPinned
                                        ? ThemeState.accentColor
                                        : (pinBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg)

                                    Image {
                                        anchors.centerIn: parent
                                        width: 12
                                        height: 12
                                        sourceSize: Qt.size(12, 12)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="' +
                                            (clipRow.isPinned ? '#ffffff' : 'none') +
                                            '" stroke="' +
                                            ((clipRow.isPinned || pinBtnM.containsMouse) ? '#ffffff' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><line x1="12" y1="17" x2="12" y2="22"/><path d="M5 17h14v-1.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V6h1a2 2 0 0 0 0-4H8a2 2 0 0 0 0 4h1v4.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24Z"/></svg>'
                                        )
                                    }

                                    MouseArea {
                                        id: pinBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panel.togglePinItem(clipRow.modelData.id)
                                    }
                                }

                                // 2. Instant QR Code button (text & links)
                                Rectangle {
                                    visible: !clipRow.isImage && clipRow.rowHovered
                                    width: 24
                                    height: 24
                                    radius: 0
                                    color: qrBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                    Image {
                                        anchors.centerIn: parent
                                        width: 13
                                        height: 13
                                        sourceSize: Qt.size(13, 13)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (qrBtnM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><rect x="3" y="3" width="7" height="7"/><rect x="14" y="3" width="7" height="7"/><rect x="3" y="14" width="7" height="7"/><rect x="14" y="14" width="3" height="3"/><line x1="21" y1="14" x2="21" y2="17"/><line x1="14" y1="21" x2="21" y2="21"/></svg>'
                                        )
                                    }

                                    MouseArea {
                                        id: qrBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panel.showQrForItem(clipRow.modelData)
                                    }
                                }

                                // 3. Instant Send to Phone button (KDE Connect — works on text, links, AND images/screenshots!)
                                Rectangle {
                                    visible: clipRow.rowHovered
                                    width: 24
                                    height: 24
                                    radius: 0
                                    color: phoneBtnM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg

                                    Image {
                                        anchors.centerIn: parent
                                        width: 13
                                        height: 13
                                        sourceSize: Qt.size(13, 13)
                                        source: panel.svgUri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' +
                                            (phoneBtnM.containsMouse ? '#ffffff' : ThemeState.text.toString()) +
                                            '" stroke-width="2"><rect x="6" y="2" width="12" height="20"/><line x1="11" y1="18" x2="13" y2="18"/></svg>'
                                        )
                                    }

                                    MouseArea {
                                        id: phoneBtnM
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: panel.shareItemToPhone(clipRow.modelData.id)
                                    }
                                }
                            }
                        }
                    }

                    Text {
                        visible: panel.filteredItems.length === 0
                        anchors.centerIn: parent
                        text: panel.allItems.length === 0 ? "Clipboard is empty" : "No results"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 17
                        font.weight: Font.Light
                    }
                }
            }

            // =====================================================
            // TAB 2: EMOJI PICKER (Super + .)
            // =====================================================
            ColumnLayout {
                visible: ThemeState.clipboardTab === "emoji"
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 12

                TextField {
                    id: emojiSearch
                    Layout.fillWidth: true
                    implicitHeight: 38
                    text: panel.emojiQuery
                    placeholderText: "Search emoji (smile, api, jempol...)"
                    placeholderTextColor: ThemeState.textMuted
                    color: ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                    leftPadding: 12
                    rightPadding: 12
                    background: Rectangle {
                        color: ThemeState.flyoutListBg
                        border.width: 1
                        border.color: emojiSearch.activeFocus ? ThemeState.accentColor : ThemeState.flyoutSubBorder
                        radius: 0
                    }
                    onTextEdited: panel.emojiQuery = text
                    Keys.onReturnPressed: {
                        if (panel.filteredEmojis.length > 0) {
                            panel.pickEmoji(panel.filteredEmojis[0].e);
                        }
                    }
                    Keys.onEnterPressed: {
                        if (panel.filteredEmojis.length > 0) {
                            panel.pickEmoji(panel.filteredEmojis[0].e);
                        }
                    }
                    Keys.onEscapePressed: ThemeState.closeClipboard()
                }

                // Category selector strip
                RowLayout {
                    visible: panel.emojiQuery.trim().length === 0
                    Layout.fillWidth: true
                    spacing: 4

                    Repeater {
                        model: ["All", "Faces", "Hands", "Hearts", "Objects", "Symbols"]

                        Rectangle {
                            id: catBtn
                            required property string modelData
                            readonly property bool active: panel.emojiCategory === modelData
                            Layout.fillWidth: true
                            height: 28
                            radius: 0
                            color: active
                                ? ThemeState.accentColor
                                : (catM.containsMouse ? ThemeState.flyoutCardHover : ThemeState.flyoutCardBg)

                            Text {
                                anchors.centerIn: parent
                                text: catBtn.modelData
                                color: catBtn.active ? "#ffffff" : ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 11
                                font.weight: catBtn.active ? Font.DemiBold : Font.Normal
                            }

                            MouseArea {
                                id: catM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.emojiCategory = catBtn.modelData
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    height: 1
                    color: ThemeState.flyoutSubBorder
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    GridView {
                        id: emojiGrid
                        visible: panel.filteredEmojis.length > 0
                        anchors.fill: parent
                        clip: true
                        cellWidth: Math.floor(width / 6)
                        cellHeight: 50
                        model: panel.filteredEmojis

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: function(ev) {
                                const maxY = Math.max(0, emojiGrid.contentHeight - emojiGrid.height);
                                if (maxY <= 0) return;
                                let dy = ev.pixelDelta.y;
                                if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 90.0;
                                emojiGrid.contentY = Math.max(0, Math.min(maxY, emojiGrid.contentY - dy));
                                ev.accepted = true;
                            }
                        }

                        ScrollBar.vertical: ScrollBar {
                            width: 4
                            policy: ScrollBar.AsNeeded
                            contentItem: Rectangle { color: ThemeState.accentColor; radius: 0 }
                        }

                        delegate: Item {
                            id: emCell
                            required property var modelData
                            width: emojiGrid.cellWidth
                            height: emojiGrid.cellHeight

                            Rectangle {
                                anchors.fill: parent
                                anchors.margins: 2
                                radius: 0
                                color: emM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutItemBg

                                Text {
                                    anchors.centerIn: parent
                                    text: emCell.modelData.e
                                    font.family: "Noto Color Emoji"
                                    font.pixelSize: 24
                                }

                                MouseArea {
                                    id: emM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: panel.pickEmoji(emCell.modelData.e)
                                }
                            }
                        }
                    }

                    Text {
                        visible: panel.filteredEmojis.length === 0
                        anchors.centerIn: parent
                        text: "No emoji found"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontLight
                        font.pixelSize: 17
                        font.weight: Font.Light
                    }
                }
            }
        }

        // === QR CODE MODAL OVERLAY (+ 1-CLICK PUSH TO KDE CONNECT) ===
        Rectangle {
            visible: panel.qrModalOpen
            anchors.fill: parent
            z: 40
            color: Qt.rgba(0, 0, 0, 0.78)

            MouseArea {
                anchors.fill: parent
                onClicked: panel.closeQrModal()
            }

            Rectangle {
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 316)
                height: qrCol.implicitHeight + 32
                color: ThemeState.flyoutBg
                border.width: 1
                border.color: ThemeState.accentColor
                radius: 0

                MouseArea {
                    anchors.fill: parent
                }

                ColumnLayout {
                    id: qrCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 16
                    spacing: 12

                    RowLayout {
                        Layout.fillWidth: true

                        Text {
                            text: "share to phone"
                            color: ThemeState.text
                            font.family: ThemeState.fontLight
                            font.pixelSize: 22
                            font.weight: Font.Light
                            Layout.fillWidth: true
                        }

                        Rectangle {
                            width: 28
                            height: 28
                            radius: 0
                            color: qrCloseM.containsMouse ? "#e51400" : ThemeState.flyoutCardBg

                            Text {
                                anchors.centerIn: parent
                                text: "✕"
                                color: qrCloseM.containsMouse ? "#ffffff" : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                            }

                            MouseArea {
                                id: qrCloseM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: panel.closeQrModal()
                            }
                        }
                    }

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        width: 248
                        height: 248
                        radius: 0
                        color: "#ffffff"

                        Image {
                            anchors.fill: parent
                            anchors.margins: 10
                            source: panel.qrImagePath.length > 0 ? ("file://" + panel.qrImagePath) : ""
                            fillMode: Image.PreserveAspectFit
                            cache: false
                            smooth: false
                        }
                    }

                    Text {
                        Layout.fillWidth: true
                        text: panel.qrPreviewText
                        textFormat: Text.PlainText
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontMono
                        font.pixelSize: 11
                        maximumLineCount: 2
                        wrapMode: Text.WrapAnywhere
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        visible: panel.qrItemId.length > 0
                        Layout.fillWidth: true
                        height: 32
                        radius: 0
                        color: qrSendPhoneM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutCardBg
                        border.width: 1
                        border.color: qrSendPhoneM.containsMouse ? ThemeState.accentColor : ThemeState.flyoutSubBorder

                        Text {
                            anchors.centerIn: parent
                            text: "Send directly via KDE Connect"
                            color: qrSendPhoneM.containsMouse ? "#ffffff" : ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                        }

                        MouseArea {
                            id: qrSendPhoneM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: panel.shareItemToPhone(panel.qrItemId)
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
