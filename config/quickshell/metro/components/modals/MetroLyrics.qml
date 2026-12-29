import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../../services"

PanelWindow {
    id: win

    property bool searchOpen: false
    property bool loading: false
    property bool listening: false
    property string listenMode: "system" // "system" | "mic"
    property bool isSynced: false
    property bool isCached: false
    property bool isInstrumental: false
    property string errorMsg: ""
    property string fetchedTrack: ""
    property string fetchedArtist: ""
    property string fetchedAlbum: ""
    property string recognizedCoverUrl: ""
    property string _shazamFallbackLyrics: ""
    property bool _useVirtualClock: false
    property real _virtualBaseSec: 0
    property double _virtualStartMs: 0
    property string plainText: ""
    property var syncedLines: [] // [{ ms, text }]
    property var spectrumBars: [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
    property int activeLineIdx: -1
    property real currentSec: 0
    property real totalSec: 0
    property real offsetSec: 0.0
    property string _lastAutoKey: ""
    property string _pendingPayload: ""
    property bool _userScrolling: false

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    margins.top: 0
    margins.bottom: 0
    margins.left: 0
    margins.right: 0
    exclusiveZone: 0
    color: "transparent"
    visible: ThemeState.lyricsOpen

    WlrLayershell.namespace: "metro-lyrics"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    function fmtTime(sec) {
        const s = Math.max(0, Math.floor(Number(sec) || 0));
        const m = Math.floor(s / 60);
        const r = s % 60;
        return m + ":" + (r < 10 ? "0" : "") + r;
    }

    function readPlayerTiming() {
        if (_useVirtualClock) {
            const elapsed = (Date.now() - _virtualStartMs) / 1000.0;
            currentSec = Math.max(0, _virtualBaseSec + elapsed);
            return;
        }
        const p = SystemState.activePlayer;
        if (!p) {
            currentSec = 0;
            totalSec = 0;
            return;
        }
        try {
            if (typeof p.positionChanged === "function") p.positionChanged();
            const pos = Number(p.position);
            if (!isNaN(pos) && pos >= 0) currentSec = pos;
        } catch (e) {}
        try {
            const len = Number(p.length);
            if (!isNaN(len) && len > 0) totalSec = len;
        } catch (e) {}
    }

    function seekToSec(sec) {
        const target = Math.max(0, Number(sec) || 0);
        currentSec = target;
        if (_useVirtualClock) {
            _virtualBaseSec = target;
            _virtualStartMs = Date.now();
            updateActiveLine(true);
            return;
        }
        const p = SystemState.activePlayer;
        if (p) {
            try {
                if (p.canSeek !== false) {
                    p.position = target;
                    updateActiveLine(true);
                    return;
                }
            } catch (e) {}
        }
        Quickshell.execDetached(["playerctl", "position", String(target.toFixed(2))]);
        updateActiveLine(true);
    }

    function updateActiveLine(forceScroll) {
        if (!isSynced || !syncedLines || syncedLines.length === 0) {
            activeLineIdx = -1;
            return;
        }
        const effMs = (currentSec + offsetSec) * 1000.0;
        let idx = -1;
        for (let i = 0; i < syncedLines.length; i++) {
            if (syncedLines[i].ms <= effMs + 180) {
                idx = i;
            } else {
                break;
            }
        }
        if (idx !== activeLineIdx || forceScroll) {
            activeLineIdx = idx;
            if (idx >= 0 && (!_userScrolling || forceScroll)) {
                lyricsList.positionViewAtIndex(idx, ListView.Center);
            }
        }
    }

    function fetchLyrics(title, artist, album, duration, refresh, preserveOffset) {
        const t = String(title || "").trim();
        const a = String(artist || "").trim();
        if (!t) {
            loading = false;
            isSynced = false;
            isInstrumental = false;
            syncedLines = [];
            plainText = "";
            errorMsg = "";
            fetchedTrack = "";
            fetchedArtist = "";
            fetchedAlbum = "";
            activeLineIdx = -1;
            return;
        }
        loading = true;
        errorMsg = "";
        if (!preserveOffset) offsetSec = 0.0;
        activeLineIdx = -1;
        _pendingPayload = JSON.stringify({
            title: t,
            artist: a,
            album: String(album || "").trim(),
            duration: Math.round(Number(duration) || 0),
            refresh: !!refresh
        }) + "\n";
        lyricsProc.running = false;
        lyricsProc.running = true;
    }

    function fetchCurrentTrack(forceRefresh) {
        _useVirtualClock = false;
        recognizedCoverUrl = "";
        _shazamFallbackLyrics = "";
        readPlayerTiming();
        const t = SystemState.musicTrackTitle || "";
        const a = SystemState.musicArtist || "";
        const al = SystemState.musicAlbum || "";
        const key = t + "||" + a;
        if (!forceRefresh && key === _lastAutoKey && (syncedLines.length > 0 || plainText.length > 0 || loading)) {
            return;
        }
        _lastAutoKey = key;
        fetchLyrics(t, a, al, totalSec, !!forceRefresh);
    }

    function startRecognize(mode) {
        if (listening) {
            recognizeProc.running = false;
            listening = false;
            return;
        }
        searchOpen = false;
        listenMode = (mode === "mic") ? "mic" : "system";
        listening = true;
        errorMsg = "";
        recognizeProc.command = [ThemeState.metroCoreBin, "lyrics", "recognize", listenMode];
        recognizeProc.running = false;
        recognizeProc.running = true;
    }

    function openManualSearch() {
        searchOpen = true;
        searchField.text = fetchedArtist
            ? (fetchedArtist + " - " + fetchedTrack)
            : (fetchedTrack || SystemState.musicTrackTitle || "");
        searchField.forceActiveFocus();
        searchField.selectAll();
    }

    function submitManualSearch() {
        const q = searchField.text.trim();
        if (!q) return;
        let t = q;
        let a = "";
        const dash = q.indexOf(" - ");
        if (dash > 0) {
            a = q.substring(0, dash).trim();
            t = q.substring(dash + 3).trim();
        }
        searchOpen = false;
        _lastAutoKey = "manual||" + q;
        rootRect.forceActiveFocus();
        fetchLyrics(t, a, "", 0, true);
    }

    function copyAllLyrics() {
        let out = plainText;
        if (!out && syncedLines && syncedLines.length > 0) {
            out = syncedLines.map(function(l) { return l.text; }).filter(function(s) { return s.length > 0; }).join("\n");
        }
        if (!out) return;
        Quickshell.execDetached(["wl-copy", out]);
        ThemeState.showToast("Lyrics copied");
    }

    Component.onCompleted: {
        if (visible) {
            fetchCurrentTrack(false);
            rootRect.forceActiveFocus();
        }
    }

    onVisibleChanged: {
        if (visible) {
            searchOpen = false;
            _userScrolling = false;
            fetchCurrentTrack(false);
            rootRect.forceActiveFocus();
        } else {
            lyricsProc.running = false;
            recognizeProc.running = false;
            listening = false;
            _useVirtualClock = false;
        }
    }

    Connections {
        target: SystemState
        function onMusicTrackTitleChanged() {
            if (win.visible) trackDebounce.restart();
        }
        function onMusicArtistChanged() {
            if (win.visible) trackDebounce.restart();
        }
        function onHasPlayerChanged() {
            if (win.visible) trackDebounce.restart();
        }
    }

    Timer {
        id: trackDebounce
        interval: 260
        repeat: false
        onTriggered: {
            if (win.visible) win.fetchCurrentTrack(false);
        }
    }

    // Live position tracker (runs ONLY while Lyrics page is open & a player or Shazam virtual clock is active)
    Timer {
        id: syncTimer
        interval: 220
        repeat: true
        running: win.visible && (SystemState.hasPlayer || win._useVirtualClock)
        onTriggered: {
            win.readPlayerTiming();
            win.updateActiveLine(false);
        }
    }

    Process {
        id: recognizeProc
        stdout: StdioCollector {
            onStreamFinished: {
                win.listening = false;
                try {
                    const d = JSON.parse((text || "").trim() || "{}");
                    if (d.ok && d.title) {
                        const title = String(d.title || "");
                        const artist = String(d.artist || "");
                        const album = String(d.album || "");
                        win.fetchedTrack = title;
                        win.fetchedArtist = artist;
                        win.fetchedAlbum = album;
                        win.recognizedCoverUrl = String(d.coverUrl || "");
                        win._shazamFallbackLyrics = String(d.shazamLyrics || "");
                        win._lastAutoKey = "shazam||" + title + "||" + artist;
                        const off = Number(d.offsetSec) || 0;
                        let keepOffset = false;
                        if (win.listenMode === "mic" || !SystemState.hasPlayer) {
                            win._useVirtualClock = off > 0;
                            win._virtualBaseSec = off;
                            win._virtualStartMs = Date.now();
                            win.currentSec = off;
                            win.offsetSec = 0.0;
                        } else {
                            win._useVirtualClock = false;
                            win.readPlayerTiming();
                            if (off > 0) {
                                // Lock studio-track timestamp to real player position (handles MV intros & long playlists!)
                                const delta = Math.round((off - win.currentSec) * 10) / 10;
                                win.offsetSec = Math.abs(delta) >= 1.5 ? delta : 0.0;
                                keepOffset = true;
                            } else {
                                win.offsetSec = 0.0;
                            }
                        }
                        ThemeState.showToast("Detected: " + title + (artist ? " — " + artist : ""));
                        win.fetchLyrics(title, artist, album, 0, false, keepOffset);
                    } else {
                        win.errorMsg = String(d.error || "Could not identify song");
                        ThemeState.showToast(win.errorMsg);
                    }
                } catch (e) {
                    win.errorMsg = "Audio recognition failed";
                }
            }
        }
        onExited: win.listening = false
    }

    Timer {
        id: scrollResumeTimer
        interval: 4200
        repeat: false
        onTriggered: win._userScrolling = false
    }

    // Real-time 28-bar PipeWire FFT audio visualizer (paused while listening for Shazam)
    Process {
        id: lyricsSpectrumProc
        command: [ThemeState.metroCoreBin, "audio-spectrum"]
        running: win.visible && SystemState.isPlaying && !win.listening
        stdout: SplitParser {
            onRead: function(data) {
                const line = data.trim();
                if (!line) return;
                const parts = line.split(",");
                if (parts.length !== 28) return;
                const vals = [];
                for (let i = 0; i < 28; i++) {
                    vals.push(parseInt(parts[i], 10) || 0);
                }
                win.spectrumBars = vals;
            }
        }
        onRunningChanged: {
            if (!running) {
                win.spectrumBars = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0];
            }
        }
    }

    Process {
        id: lyricsProc
        stdinEnabled: true
        command: [ThemeState.metroCoreBin, "lyrics"]
        onStarted: {
            if (win._pendingPayload.length > 0) {
                const payload = win._pendingPayload;
                win._pendingPayload = "";
                lyricsProc.write(payload);
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                win.loading = false;
                try {
                    const d = JSON.parse((text || "").trim() || "{}");
                    if (d.ok) {
                        win.isSynced = !!d.synced;
                        win.isCached = !!d.cached;
                        win.isInstrumental = !!d.instrumental;
                        win.fetchedTrack = String(d.trackName || SystemState.musicTrackTitle || "");
                        win.fetchedArtist = String(d.artistName || SystemState.musicArtist || "");
                        win.fetchedAlbum = String(d.albumName || "");
                        win.syncedLines = Array.isArray(d.lines) ? d.lines : [];
                        win.plainText = String(d.plain || "");
                        win.errorMsg = "";
                        win.activeLineIdx = -1;
                        win._userScrolling = false;
                        if (win.isSynced) {
                            win.readPlayerTiming();
                            Qt.callLater(function() { win.updateActiveLine(true); });
                        }
                    } else {
                        win.isSynced = false;
                        win.isCached = false;
                        win.isInstrumental = false;
                        win.syncedLines = [];
                        win.plainText = "";
                        win.fetchedTrack = String(d.trackName || SystemState.musicTrackTitle || "");
                        win.fetchedArtist = String(d.artistName || SystemState.musicArtist || "");
                        win.fetchedAlbum = "";
                        if (win._shazamFallbackLyrics.length > 0) {
                            win.plainText = win._shazamFallbackLyrics;
                            win.errorMsg = "";
                        } else {
                            win.errorMsg = String(d.error || "Lyrics not found");
                        }
                    }
                } catch (e) {
                    win.isSynced = false;
                    win.syncedLines = [];
                    win.plainText = "";
                    win.errorMsg = "Failed to load lyrics";
                }
            }
        }
        onExited: win.loading = false
    }

    Rectangle {
        id: rootRect
        anchors.fill: parent
        color: ThemeState.bg
        radius: 0
        focus: true

        Keys.onPressed: function(event) {
            if (win.searchOpen) {
                if (event.key === Qt.Key_Escape) {
                    event.accepted = true;
                    win.searchOpen = false;
                    rootRect.forceActiveFocus();
                }
                return;
            }
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                ThemeState.closeLyrics();
            } else if (event.key === Qt.Key_Space) {
                event.accepted = true;
                SystemState.toggleMediaPlay();
            } else if (event.key === Qt.Key_R) {
                event.accepted = true;
                win.fetchCurrentTrack(true);
            } else if (event.key === Qt.Key_Slash) {
                event.accepted = true;
                win.openManualSearch();
            } else if (event.key === Qt.Key_L) {
                event.accepted = true;
                win.startRecognize("system");
            } else if (event.key === Qt.Key_M) {
                event.accepted = true;
                win.startRecognize("mic");
            } else if (event.key === Qt.Key_BracketLeft) {
                event.accepted = true;
                win.offsetSec = Math.round((win.offsetSec - 0.5) * 10) / 10;
                win.updateActiveLine(true);
            } else if (event.key === Qt.Key_BracketRight) {
                event.accepted = true;
                win.offsetSec = Math.round((win.offsetSec + 0.5) * 10) / 10;
                win.updateActiveLine(true);
            } else if (event.key === Qt.Key_Left && SystemState.hasPlayer && win.totalSec > 0) {
                event.accepted = true;
                win.seekToSec(Math.max(0, win.currentSec - 5));
            } else if (event.key === Qt.Key_Right && SystemState.hasPlayer && win.totalSec > 0) {
                event.accepted = true;
                win.seekToSec(Math.min(win.totalSec, win.currentSec + 5));
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 56
            anchors.rightMargin: 56
            anchors.topMargin: 36
            anchors.bottomMargin: 36
            spacing: 24

            // === HEADER ===
            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                Text {
                    text: "lyrics"
                    color: ThemeState.text
                    font.family: ThemeState.fontLight
                    font.pixelSize: 40
                    font.weight: Font.Light
                    Layout.fillWidth: true
                }

                // Synced / Plain status tag
                Rectangle {
                    visible: !win.loading && (win.isSynced || win.plainText.length > 0 || win.isInstrumental)
                    implicitWidth: statusBadgeTxt.implicitWidth + 14
                    implicitHeight: 24
                    radius: 0
                    color: win.isSynced ? ThemeState.hiAccent : ThemeState.surface

                    Text {
                        id: statusBadgeTxt
                        anchors.centerIn: parent
                        text: win.isInstrumental ? "INSTRUMENTAL" : (win.isSynced ? "SYNCED" : "PLAIN")
                        color: win.isSynced ? ThemeState.hiAccentText : ThemeState.textMuted
                        font.family: ThemeState.fontMono
                        font.pixelSize: 10
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                    }
                }

                // Listen / Identify song from audio (Left-click: Laptop Audio, Right-click: Microphone)
                Item {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34

                    Image {
                        anchors.centerIn: parent
                        width: 17
                        height: 17
                        sourceSize: Qt.size(34, 34)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("mic", (win.listening || listenBtnM.containsMouse) ? ThemeState.hiAccent : ThemeState.textMuted)
                    }

                    MouseArea {
                        id: listenBtnM
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                            win.startRecognize(mouse.button === Qt.RightButton ? "mic" : "system");
                        }
                    }
                }

                // Manual search toggle (chromeless Hybrid Metro)
                Item {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34

                    Image {
                        anchors.centerIn: parent
                        width: 17
                        height: 17
                        sourceSize: Qt.size(34, 34)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("music", (win.searchOpen || searchBtnM.containsMouse) ? ThemeState.hiAccent : ThemeState.textMuted)
                    }

                    MouseArea {
                        id: searchBtnM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            if (win.searchOpen) {
                                win.searchOpen = false;
                                rootRect.forceActiveFocus();
                            } else {
                                win.openManualSearch();
                            }
                        }
                    }
                }

                // Copy lyrics button
                Item {
                    visible: win.syncedLines.length > 0 || win.plainText.length > 0
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34

                    Image {
                        anchors.centerIn: parent
                        width: 17
                        height: 17
                        sourceSize: Qt.size(34, 34)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("copy", copyBtnM.containsMouse ? ThemeState.hiAccent : ThemeState.textMuted)
                    }

                    MouseArea {
                        id: copyBtnM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.copyAllLyrics()
                    }
                }

                // Refresh button
                Item {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34

                    Image {
                        anchors.centerIn: parent
                        width: 17
                        height: 17
                        sourceSize: Qt.size(34, 34)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("refresh", (win.loading || refBtnM.containsMouse) ? ThemeState.hiAccent : ThemeState.textMuted)
                    }

                    MouseArea {
                        id: refBtnM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.fetchCurrentTrack(true)
                    }
                }

                // Close button
                Item {
                    Layout.preferredWidth: 34
                    Layout.preferredHeight: 34

                    Image {
                        anchors.centerIn: parent
                        width: 16
                        height: 16
                        sourceSize: Qt.size(32, 32)
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        source: MetroIcons.glyph("close", closeBtnM.containsMouse ? "#e51400" : ThemeState.textMuted)
                    }

                    MouseArea {
                        id: closeBtnM
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.closeLyrics()
                    }
                }
            }

            // === MANUAL SEARCH BAR (collapsible) ===
            RowLayout {
                visible: win.searchOpen
                Layout.fillWidth: true
                Layout.maximumWidth: 560
                spacing: 8

                TextField {
                    id: searchField
                    Layout.fillWidth: true
                    implicitHeight: 38
                    placeholderText: "Artist - Song title..."
                    placeholderTextColor: ThemeState.textMuted
                    color: ThemeState.text
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                    leftPadding: 12
                    rightPadding: 12
                    background: Rectangle {
                        radius: 0
                        color: ThemeState.surface
                        border.width: 1
                        border.color: searchField.activeFocus ? ThemeState.hiAccent : ThemeState.border
                    }
                    Keys.onReturnPressed: win.submitManualSearch()
                    Keys.onEnterPressed: win.submitManualSearch()
                    Keys.onEscapePressed: {
                        win.searchOpen = false;
                        rootRect.forceActiveFocus();
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 78
                    Layout.preferredHeight: 38
                    radius: 0
                    color: ThemeState.hiAccent

                    Text {
                        anchors.centerIn: parent
                        text: "FIND"
                        color: ThemeState.hiAccentText
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 12
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.submitManualSearch()
                    }
                }
            }

            // === 2-COLUMN FULLSCREEN METRO LYRICS STAGE ===
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 56

                // --- LEFT COLUMN: ALBUM ART, METADATA & CONTROLS ---
                Item {
                    Layout.preferredWidth: Math.min(360, Math.max(280, rootRect.width * 0.30))
                    Layout.fillHeight: true

                    ColumnLayout {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 18

                        // Album Art (always crisp full-color 0px square)
                        Rectangle {
                            Layout.preferredWidth: 280
                            Layout.preferredHeight: 280
                            Layout.alignment: Qt.AlignHCenter
                            radius: 0
                            color: ThemeState.surface
                            border.width: 1
                            border.color: ThemeState.border
                            clip: true

                            Image {
                                id: albumArtImg
                                anchors.fill: parent
                                source: win.recognizedCoverUrl.length > 0 ? win.recognizedCoverUrl : SystemState.musicArtUrl
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                smooth: true
                                visible: (win.recognizedCoverUrl.length > 0 || SystemState.musicArtUrl.length > 0) && status === Image.Ready
                            }

                            Image {
                                visible: !albumArtImg.visible
                                anchors.centerIn: parent
                                width: 64
                                height: 64
                                sourceSize: Qt.size(128, 128)
                                source: MetroIcons.glyph("music", ThemeState.textMuted)
                            }
                        }

                        // Track Title + Artist + Album
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                text: SystemState.hasPlayer
                                    ? (win.fetchedTrack || SystemState.musicTrackTitle || "Active Media")
                                    : (win.fetchedTrack || "No active music")
                                textFormat: Text.PlainText
                                color: ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 22
                                font.weight: Font.DemiBold
                                elide: Text.ElideRight
                                maximumLineCount: 2
                                wrapMode: Text.WordWrap
                            }

                            Text {
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                text: SystemState.hasPlayer
                                    ? (win.fetchedArtist || SystemState.musicArtist || SystemState.musicSub)
                                    : (win.fetchedArtist || "Play a song in Spotify, browser, or mpv")
                                textFormat: Text.PlainText
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 14
                                elide: Text.ElideRight
                            }

                            Text {
                                visible: win.fetchedAlbum.length > 0 && win.fetchedAlbum !== win.fetchedTrack
                                Layout.fillWidth: true
                                horizontalAlignment: Text.AlignHCenter
                                text: win.fetchedAlbum
                                textFormat: Text.PlainText
                                color: ThemeState.textMuted
                                opacity: 0.7
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 12
                                elide: Text.ElideRight
                            }
                        }

                        // Interactive Pure SoundCloud-Style Audio Visualizer Seek Bar (no straight rail, 1px precision)
                        ColumnLayout {
                            visible: SystemState.hasPlayer
                            Layout.fillWidth: true
                            spacing: 6

                            Item {
                                id: vizSeekArea
                                Layout.fillWidth: true
                                implicitHeight: 42

                                readonly property real progressFrac: win.totalSec > 0
                                    ? Math.max(0, Math.min(1, win.currentSec / win.totalSec))
                                    : 0

                                Canvas {
                                    id: vizCanvas
                                    anchors.fill: parent
                                    antialiasing: false

                                    property var smoothLevels: []
                                    property bool decaying: false
                                    property real hoverPx: -1
                                    property real progressFrac: vizSeekArea.progressFrac
                                    property var rawBars: win.spectrumBars
                                    property color accentCol: ThemeState.hiAccent
                                    property color baseCol: ThemeState.surface2
                                    property color hoverCol: Qt.rgba(ThemeState.text.r, ThemeState.text.g, ThemeState.text.b, 0.35)
                                    property bool playing: SystemState.isPlaying

                                    onRawBarsChanged: stepSmooth()
                                    onProgressFracChanged: requestPaint()
                                    onHoverPxChanged: requestPaint()
                                    onAccentColChanged: requestPaint()
                                    onBaseColChanged: requestPaint()
                                    onPlayingChanged: {
                                        decaying = true;
                                        stepSmooth();
                                    }
                                    onWidthChanged: requestPaint()

                                    // Keeps decay gliding silky-smooth when pausing or between FFT ticks
                                    Timer {
                                        interval: 33
                                        repeat: true
                                        running: win.visible && (vizCanvas.playing || vizCanvas.decaying)
                                        onTriggered: vizCanvas.stepSmooth()
                                    }

                                    function stepSmooth() {
                                        const w = Math.floor(width);
                                        if (w <= 0) return;
                                        const step = 3; // 2px bar + 1px gap (~120 fine bars)
                                        const count = Math.max(16, Math.floor((w + 1) / step));
                                        const arr = rawBars || [];
                                        let sm = smoothLevels;
                                        if (!sm || sm.length !== count) {
                                            sm = new Array(count).fill(0);
                                        }

                                        // Compute interpolated targets first, then 3-tap spatial smooth for liquid SoundCloud wave
                                        const targets = new Array(count);
                                        for (let i = 0; i < count; i++) {
                                            let tVal = 0.0;
                                            if (playing && arr.length >= 2) {
                                                const pos = (i / Math.max(1, count - 1)) * (arr.length - 1);
                                                const i0 = Math.floor(pos);
                                                const i1 = Math.min(arr.length - 1, i0 + 1);
                                                const frac = pos - i0;
                                                const v = ((arr[i0] || 0) * (1.0 - frac) + (arr[i1] || 0) * frac) / 100.0;
                                                tVal = Math.pow(Math.max(0, Math.min(1, v)), 0.78);
                                            }
                                            targets[i] = tVal;
                                        }

                                        let maxRem = 0.0;
                                        for (let i = 0; i < count; i++) {
                                            const prev = targets[Math.max(0, i - 1)];
                                            const cur = targets[i];
                                            const next = targets[Math.min(count - 1, i + 1)];
                                            const blended = (prev * 0.22) + (cur * 0.56) + (next * 0.22);
                                            const k = blended > sm[i] ? 0.38 : 0.16;
                                            sm[i] = sm[i] + (blended - sm[i]) * k;
                                            if (sm[i] < 0.004) sm[i] = 0.0;
                                            if (sm[i] > maxRem) maxRem = sm[i];
                                        }
                                        smoothLevels = sm;
                                        if (!playing && maxRem <= 0.004) {
                                            decaying = false;
                                        }
                                        requestPaint();
                                    }

                                    function drawWaveform(ctx, w, h, fillCol) {
                                        const minH = 3; // Clean resting bar height when quiet/paused (no straight line)
                                        const barW = 2;
                                        const step = 3;
                                        const count = Math.max(16, Math.floor((w + 1) / step));
                                        const sm = smoothLevels;

                                        ctx.fillStyle = fillCol;
                                        for (let i = 0; i < count; i++) {
                                            const x = i * step;
                                            if (x >= w) break;
                                            const lv = (sm && i < sm.length) ? sm[i] : 0.0;
                                            const bh = Math.max(minH, Math.round(minH + lv * (h - minH)));
                                            ctx.fillRect(x, h - bh, barW, bh);
                                        }
                                    }

                                    onPaint: {
                                        const ctx = getContext("2d");
                                        const w = Math.floor(width);
                                        const h = Math.floor(height);
                                        if (w <= 0 || h <= 0) return;
                                        ctx.clearRect(0, 0, w, h);

                                        // 1. Full unplayed waveform bars
                                        drawWaveform(ctx, w, h, baseCol.toString());

                                        // 2. Hover scrub preview (pixel-clipped)
                                        if (hoverPx > 0) {
                                            ctx.save();
                                            ctx.beginPath();
                                            ctx.rect(0, 0, Math.min(w, Math.round(hoverPx)), h);
                                            ctx.clip();
                                            drawWaveform(ctx, w, h, hoverCol.toString());
                                            ctx.restore();
                                        }

                                        // 3. Exact 1px pixel-accurate played region
                                        const playPx = Math.round(w * progressFrac);
                                        if (playPx > 0) {
                                            ctx.save();
                                            ctx.beginPath();
                                            ctx.rect(0, 0, playPx, h);
                                            ctx.clip();
                                            drawWaveform(ctx, w, h, accentCol.toString());
                                            ctx.restore();
                                        }
                                    }
                                }

                                MouseArea {
                                    id: seekM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    function applySeek(mx) {
                                        if (win.totalSec > 0 && width > 0) {
                                            const frac = Math.max(0, Math.min(1, mx / width));
                                            win.seekToSec(frac * win.totalSec);
                                        }
                                    }
                                    onPressed: function(mouse) {
                                        vizCanvas.hoverPx = mouse.x;
                                        applySeek(mouse.x);
                                    }
                                    onPositionChanged: function(mouse) {
                                        vizCanvas.hoverPx = mouse.x;
                                        if (pressed) applySeek(mouse.x);
                                    }
                                    onExited: vizCanvas.hoverPx = -1
                                }
                            }

                            RowLayout {
                                visible: win.totalSec > 0
                                Layout.fillWidth: true

                                Text {
                                    text: win.fmtTime(win.currentSec)
                                    color: ThemeState.textMuted
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 11
                                }

                                Item { Layout.fillWidth: true }

                                Text {
                                    text: win.fmtTime(win.totalSec)
                                    color: ThemeState.textMuted
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 11
                                }
                            }
                        }

                        // Transport Controls (Hybrid Metro: chromeless Prev/Next, accented Play/Pause)
                        Row {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 14

                            Item {
                                width: 38
                                height: 38

                                Image {
                                    anchors.centerIn: parent
                                    width: 17
                                    height: 17
                                    sourceSize: Qt.size(34, 34)
                                    source: MetroIcons.glyph("prev", prevBtnM.containsMouse ? ThemeState.hiAccent : ThemeState.textMuted)
                                }

                                MouseArea {
                                    id: prevBtnM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SystemState.mediaPrevious()
                                }
                            }

                            Rectangle {
                                width: 58
                                height: 38
                                radius: 0
                                color: ThemeState.hiAccent

                                Image {
                                    anchors.centerIn: parent
                                    width: 18
                                    height: 18
                                    sourceSize: Qt.size(36, 36)
                                    source: MetroIcons.glyph(SystemState.isPlaying ? "pause" : "play", ThemeState.hiAccentText)
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SystemState.toggleMediaPlay()
                                }
                            }

                            Item {
                                width: 38
                                height: 38

                                Image {
                                    anchors.centerIn: parent
                                    width: 17
                                    height: 17
                                    sourceSize: Qt.size(34, 34)
                                    source: MetroIcons.glyph("next", nextBtnM.containsMouse ? ThemeState.hiAccent : ThemeState.textMuted)
                                }

                                MouseArea {
                                    id: nextBtnM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: SystemState.mediaNext()
                                }
                            }
                        }

                        // Sync timing offset nudge (chromeless Hybrid Metro)
                        Row {
                            visible: win.isSynced
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 6

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "SYNC"
                                color: ThemeState.textMuted
                                font.family: ThemeState.fontMono
                                font.pixelSize: 10
                                font.letterSpacing: 0.8
                            }

                            Item {
                                width: 26
                                height: 26

                                Text {
                                    anchors.centerIn: parent
                                    text: "−"
                                    color: offMinusM.containsMouse ? ThemeState.hiAccent : ThemeState.textMuted
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 14
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    id: offMinusM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        win.offsetSec = Math.round((win.offsetSec - 0.5) * 10) / 10;
                                        win.updateActiveLine(true);
                                    }
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: (win.offsetSec >= 0 ? "+" : "") + win.offsetSec.toFixed(1) + "s"
                                color: win.offsetSec !== 0 ? ThemeState.hiAccent : ThemeState.textMuted
                                font.family: ThemeState.fontMono
                                font.pixelSize: 11
                                width: 42
                                horizontalAlignment: Text.AlignHCenter
                            }

                            Item {
                                width: 26
                                height: 26

                                Text {
                                    anchors.centerIn: parent
                                    text: "+"
                                    color: offPlusM.containsMouse ? ThemeState.hiAccent : ThemeState.textMuted
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 14
                                    font.weight: Font.Bold
                                }

                                MouseArea {
                                    id: offPlusM
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        win.offsetSec = Math.round((win.offsetSec + 0.5) * 10) / 10;
                                        win.updateActiveLine(true);
                                    }
                                }
                            }
                        }
                    }
                }

                // Subtle vertical Metro divider
                Rectangle {
                    Layout.preferredWidth: 1
                    Layout.fillHeight: true
                    color: ThemeState.border
                    opacity: 0.6
                }

                // --- RIGHT COLUMN: LARGE SYNCED LYRICS STAGE ---
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    // 1. Synced Karaoke ListView
                    ListView {
                        id: lyricsList
                        anchors.fill: parent
                        visible: !win.listening && !win.loading && win.isSynced && win.syncedLines.length > 0
                        model: win.syncedLines
                        spacing: 22
                        topMargin: 110
                        bottomMargin: 190
                        highlightMoveDuration: 260
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true

                        onMovementStarted: {
                            win._userScrolling = true;
                            scrollResumeTimer.restart();
                        }

                        WheelHandler {
                            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: function(ev) {
                                win._userScrolling = true;
                                scrollResumeTimer.restart();
                                const maxY = Math.max(0, lyricsList.contentHeight - lyricsList.height + lyricsList.topMargin + lyricsList.bottomMargin);
                                if (maxY <= 0) return;
                                let dy = ev.pixelDelta.y;
                                if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 96.0;
                                lyricsList.contentY = Math.max(-lyricsList.topMargin, Math.min(lyricsList.contentHeight - lyricsList.height + lyricsList.bottomMargin, lyricsList.contentY - dy));
                                ev.accepted = true;
                            }
                        }

                        ScrollBar.vertical: ScrollBar {
                            width: 3
                            policy: ScrollBar.AsNeeded
                            contentItem: Rectangle { color: ThemeState.hiAccent; radius: 0 }
                        }

                        delegate: Item {
                            id: lineItem
                            required property var modelData
                            required property int index

                            readonly property bool isCurrent: index === win.activeLineIdx
                            readonly property bool isPast: win.activeLineIdx >= 0 && index < win.activeLineIdx
                            readonly property string lineText: String((modelData && modelData.text) || "")

                            width: lyricsList.width - 14
                            height: Math.max(lineText.length > 0 ? lineTxt.implicitHeight + 16 : 20, 28)

                            Text {
                                id: lineTxt
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 4
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                text: lineItem.lineText.length > 0 ? lineItem.lineText : "···"
                                textFormat: Text.PlainText
                                wrapMode: Text.WordWrap
                                color: lineItem.isCurrent
                                    ? ThemeState.text
                                    : (lineMouse.containsMouse ? ThemeState.text : ThemeState.textMuted)
                                opacity: lineItem.lineText.length === 0
                                    ? 0.28
                                    : (lineItem.isCurrent ? 1.0 : (lineMouse.containsMouse ? 0.92 : (lineItem.isPast ? 0.38 : 0.68)))
                                font.family: ThemeState.fontFamily
                                font.pixelSize: lineItem.lineText.length === 0
                                    ? 16
                                    : (lineItem.isCurrent ? 36 : 23)
                                font.weight: lineItem.isCurrent ? Font.Bold : Font.Normal

                                Behavior on opacity { NumberAnimation { duration: 180 } }
                            }

                            MouseArea {
                                id: lineMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (lineItem.modelData && lineItem.modelData.ms !== undefined) {
                                        win._userScrolling = false;
                                        win.seekToSec(Math.max(0, (lineItem.modelData.ms / 1000.0) - win.offsetSec));
                                    }
                                }
                            }
                        }
                    }

                    // 2. Plain Lyrics Flickable (fallback when no timestamps exist)
                    Flickable {
                        id: plainFlick
                        anchors.fill: parent
                        visible: !win.listening && !win.loading && !win.isSynced && win.plainText.length > 0
                        flickableDirection: Flickable.VerticalFlick
                        contentWidth: width
                        contentHeight: plainTxt.implicitHeight + 60
                        boundsBehavior: Flickable.StopAtBounds
                        clip: true

                        ScrollBar.vertical: ScrollBar {
                            width: 3
                            policy: ScrollBar.AsNeeded
                            contentItem: Rectangle { color: ThemeState.hiAccent; radius: 0 }
                        }

                        Text {
                            id: plainTxt
                            width: parent.width - 14
                            y: 12
                            text: win.plainText
                            textFormat: Text.PlainText
                            wrapMode: Text.WordWrap
                            lineHeight: 1.55
                            color: ThemeState.text
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 21
                        }
                    }

                    // 3. Listening / Loading / Instrumental / Empty / Error states
                    Column {
                        visible: win.listening || win.loading || (!win.isSynced && win.plainText.length === 0)
                        anchors.centerIn: parent
                        width: parent.width - 40
                        spacing: 12

                        Text {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: {
                                if (win.listening) {
                                    return win.listenMode === "mic"
                                        ? "Listening to microphone (5s)..."
                                        : "Listening to laptop audio (5s)...";
                                }
                                if (win.loading) return "Searching lyrics...";
                                if (win.isInstrumental) return "Instrumental track";
                                if (!SystemState.hasPlayer && !win.fetchedTrack) return "Play a song or tap Mic to identify audio";
                                return win.errorMsg || "Lyrics not found";
                            }
                            color: (win.listening || win.loading) ? ThemeState.hiAccent : ThemeState.textMuted
                            font.family: ThemeState.fontLight
                            font.pixelSize: 26
                            font.weight: Font.Light
                            horizontalAlignment: Text.AlignHCenter
                            width: parent.width
                            wrapMode: Text.WordWrap
                        }

                        Text {
                            visible: !win.listening && !win.loading && (win.errorMsg.length > 0 || (!SystemState.hasPlayer && !win.fetchedTrack))
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "Mic: left-click = laptop audio (L), right-click = microphone (M)  •  Music icon (/) = search"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 13
                            horizontalAlignment: Text.AlignHCenter
                            width: parent.width
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }
    }
}
