import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import "../services"

PanelWindow {
    id: partyWin

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusiveZone: -1
    color: "#000000"
    visible: ThemeState.partyModeOpen

    WlrLayershell.namespace: "metro-party"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

    // 28 real-time FFT bands (0..100) + peak-hold caps
    property var bars: [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
    property var peaks: [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]

    // Audio-reactive dynamics (rolling averages so drops & sustained loud music stay hyper-flashy!)
    property real bassEnergy: 0.0
    property real midEnergy: 0.0
    property real trebleEnergy: 0.0
    property real _bassAvg: 0.18
    property real _midAvg: 0.18
    property real _trebAvg: 0.15
    property real _prevBass: 0.0

    property real flashOpacity: 0.0
    property real whiteStrobe: 0.0
    property real quadFlashOpacity: 0.0
    property real xLaserFlash: 0.0
    property real beatPulse: 0.0
    property real snarePulse: 0.0
    property real shakeX: 0.0
    property real shakeY: 0.0
    property real sweepAngle: 0.0

    property int colorIdx: 0
    property int activeQuad: 0
    property int strobeBank: 0
    property int _beatCooldown: 0
    property int _frameTick: 0
    property string strobeMode: "rave" // "rave" | "party" | "chill"
    readonly property bool isChill: strobeMode === "chill"
    property bool hudVisible: true

    // Album-art extracted palette for non-rainbow Chill Mode
    property color albumPrimary: ThemeState.accentColor
    property color albumSecondary: Qt.darker(ThemeState.accentColor, 1.35)
    property color albumTertiary: Qt.lighter(ThemeState.accentColor, 1.2)
    Behavior on albumPrimary { ColorAnimation { duration: 650 } }
    Behavior on albumSecondary { ColorAnimation { duration: 650 } }
    Behavior on albumTertiary { ColorAnimation { duration: 650 } }

    property string _lastArtUrl: "__unset__"
    readonly property string albumColorScript: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/album-colors.py"

    function refreshAlbumColors(force) {
        const u = SystemState.musicArtUrl || "";
        if (!force && u === _lastArtUrl) return;
        _lastArtUrl = u;
        if (albumColorProc.running) albumColorProc.running = false;
        albumColorProc.command = ["python3", albumColorScript, u, ThemeState.accentColor.toString()];
        albumColorProc.running = true;
    }

    Process {
        id: albumColorProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (parsed.primary) partyWin.albumPrimary = parsed.primary;
                    if (parsed.secondary) partyWin.albumSecondary = parsed.secondary;
                    if (parsed.tertiary) partyWin.albumTertiary = parsed.tertiary;
                } catch (e) {}
            }
        }
    }

    Timer {
        id: spectrumRestartTimer
        interval: 250
        repeat: false
        onTriggered: {
            if (partyWin.visible) partySpectrumProc.running = true;
        }
    }

    Connections {
        target: SystemState
        function onMusicArtUrlChanged() {
            if (partyWin.visible) partyWin.refreshAlbumColors(false);
        }
        function onAudioSinkChanged() {
            if (partyWin.visible) {
                partySpectrumProc.running = false;
                spectrumRestartTimer.restart();
            }
        }
    }

    Component.onCompleted: {
        if (visible) refreshAlbumColors(true);
    }

    onVisibleChanged: {
        if (visible) refreshAlbumColors(false);
    }

    property var rings: []
    property var sparks: []

    readonly property var neonPalette: [
        "#ff007f", // Neon Magenta
        "#00f5ff", // Electric Cyan
        "#ffe600", // Laser Yellow
        "#39ff14", // Acid Lime
        "#a600ff", // Hyper Violet
        "#ff3b00", // Blazing Orange
        "#0066ff", // Electric Cobalt
        "#ff0033"  // Strobe Red
    ]

    readonly property color primaryColor: isChill ? albumPrimary : neonPalette[colorIdx % neonPalette.length]
    readonly property color secondaryColor: isChill ? albumSecondary : neonPalette[(colorIdx + 2) % neonPalette.length]
    readonly property color tertiaryColor: isChill ? albumTertiary : neonPalette[(colorIdx + 4) % neonPalette.length]
    readonly property color quadColor: isChill ? albumPrimary : neonPalette[(colorIdx + 6) % neonPalette.length]

    function mixColor(c1, c2, t) {
        const k = Math.max(0.0, Math.min(1.0, t));
        return Qt.rgba(
            c1.r + (c2.r - c1.r) * k,
            c1.g + (c2.g - c1.g) * k,
            c1.b + (c2.b - c1.b) * k,
            1.0
        );
    }

    function svgUri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    function cycleStrobeMode() {
        if (strobeMode === "rave") strobeMode = "party";
        else if (strobeMode === "party") strobeMode = "chill";
        else strobeMode = "rave";
    }

    function bandColor(idx, total) {
        if (isChill) {
            // Symmetrical tonal blend strictly from the song's album art colors (zero rainbow!)
            const distFromCenter = Math.abs((idx + 0.5) - (total / 2.0)) / (total / 2.0);
            if (distFromCenter < 0.5) {
                return mixColor(albumPrimary, albumSecondary, distFromCenter * 2.0);
            }
            return mixColor(albumSecondary, albumTertiary, (distFromCenter - 0.5) * 2.0);
        }
        const hue = ((idx / Math.max(1, total)) + (colorIdx * 0.17) + (sweepAngle * 0.06)) % 1.0;
        return Qt.hsla(hue, 1.0, 0.56, 1.0);
    }

    function triggerDropExplosion(intensity, isWhiteHit) {
        const nextRings = rings.slice(-7);
        nextRings.push({
            progress: 0.0,
            color: (isWhiteHit && !isChill) ? "#ffffff" : primaryColor.toString(),
            thickness: Math.round((isChill ? 2 : 5) + intensity * (isChill ? 4 : 10))
        });
        if (strobeMode === "rave") {
            nextRings.push({
                progress: 0.08,
                color: secondaryColor.toString(),
                thickness: Math.round(3 + intensity * 6)
            });
        }
        rings = nextRings;

        const nextSparks = sparks.slice(-75);
        const count = strobeMode === "rave" ? 26 : (strobeMode === "party" ? 16 : 6);
        const cx = partyWin.width / 2;
        const cy = partyWin.height * 0.42;
        const chillCols = [albumPrimary.toString(), albumSecondary.toString(), albumTertiary.toString()];
        for (let i = 0; i < count; i++) {
            const ang = Math.random() * Math.PI * 2;
            const spd = (isChill ? (3 + Math.random() * 7) : (8 + Math.random() * 20)) * (0.75 + intensity);
            const col = isChill
                ? chillCols[i % 3]
                : neonPalette[(colorIdx + i) % neonPalette.length];
            nextSparks.push({
                x: cx + (Math.random() - 0.5) * 260,
                y: cy + (Math.random() - 0.5) * 120,
                vx: Math.cos(ang) * spd,
                vy: Math.sin(ang) * spd - (isChill ? 1.5 : 3.0),
                size: isChill ? (3 + Math.random() * 5) : (5 + Math.random() * 13),
                life: 1.0,
                color: (!isChill && i % 3 === 0) ? "#ffffff" : col
            });
        }
        sparks = nextSparks;
    }

    function exitParty() {
        ThemeState.closePartyMode();
    }

    // Real-time PipeWire FFT capture
    Process {
        id: partySpectrumProc
        command: ["python3", Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/audio-spectrum.py"]
        running: partyWin.visible
        stdout: SplitParser {
            onRead: function(data) {
                const line = data.trim();
                if (!line) return;
                const parts = line.split(",");
                if (parts.length !== 28) return;

                const vals = [];
                const nextPeaks = [];
                let bSum = 0;
                let mSum = 0;
                let tSum = 0;

                for (let i = 0; i < 28; i++) {
                    const v = parseInt(parts[i], 10) || 0;
                    vals.push(v);
                    const prevP = (partyWin.peaks && partyWin.peaks.length === 28) ? partyWin.peaks[i] : 0;
                    nextPeaks.push(v >= prevP ? v : Math.max(0, prevP - 3.2));

                    if (i < 6) bSum += v;
                    else if (i < 17) mSum += v;
                    else tSum += v;
                }

                const bass = (bSum / 6.0) / 100.0;
                const mid = (mSum / 11.0) / 100.0;
                const treb = (tSum / 11.0) / 100.0;
                const bassDelta = bass - partyWin._prevBass;
                const totalEnergy = (bass * 0.45) + (mid * 0.35) + (treb * 0.20);

                partyWin.bars = vals;
                partyWin.peaks = nextPeaks;
                partyWin.bassEnergy = bass;
                partyWin.midEnergy = mid;
                partyWin.trebleEnergy = treb;
                partyWin._prevBass = bass;
                partyWin._frameTick = (partyWin._frameTick + 1) % 10000;

                // Adaptive rolling baseline (detects beats cleanly even on compressed/loud tracks!)
                partyWin._bassAvg = partyWin._bassAvg * 0.84 + bass * 0.16;
                partyWin._midAvg = partyWin._midAvg * 0.84 + mid * 0.16;
                partyWin._trebAvg = partyWin._trebAvg * 0.84 + treb * 0.16;

                if (partyWin._beatCooldown > 0) {
                    partyWin._beatCooldown -= 1;
                }

                // In Chill mode: skip all rave drops, flashes, strobes, shockwaves & screen shake!
                if (partyWin.isChill) {
                    partyWin.flashOpacity = 0.0;
                    partyWin.whiteStrobe = 0.0;
                    partyWin.quadFlashOpacity = 0.0;
                    partyWin.xLaserFlash = 0.0;
                    partyWin.beatPulse = partyWin.beatPulse * 0.85;
                    partyWin.snarePulse = 0.0;
                    partyWin.shakeX = 0.0;
                    partyWin.shakeY = 0.0;
                    return;
                }

                // Snare / high-energy mid hit -> crisp laser accent (only on true spikes, no spam)
                const snareHit = (treb > Math.max(0.32, partyWin._trebAvg * 1.24))
                    || (mid > Math.max(0.38, partyWin._midAvg * 1.20));
                if (snareHit && partyWin._beatCooldown <= 1) {
                    partyWin.snarePulse = Math.min(1.0, 0.55 + treb * 0.45);
                    partyWin.strobeBank = (partyWin.strobeBank + 1) % 4;
                    if (partyWin.strobeMode === "rave") {
                        partyWin.quadFlashOpacity = Math.max(partyWin.quadFlashOpacity, Math.min(0.55, 0.25 + treb * 0.35));
                        partyWin.xLaserFlash = Math.max(partyWin.xLaserFlash, Math.min(0.85, 0.40 + treb * 0.45));
                    } else if (partyWin.strobeMode === "party") {
                        partyWin.quadFlashOpacity = Math.max(partyWin.quadFlashOpacity, Math.min(0.35, 0.14 + treb * 0.24));
                        partyWin.xLaserFlash = Math.max(partyWin.xLaserFlash, Math.min(0.55, 0.24 + treb * 0.32));
                    }
                }

                // True bass kick / heavy drop detection (fires ONLY on real punchy bass drops — ZERO spam!)
                const deltaMin = partyWin.strobeMode === "rave" ? 0.055 : (partyWin.strobeMode === "party" ? 0.075 : 0.11);
                const ratioMin = partyWin.strobeMode === "rave" ? 1.14 : (partyWin.strobeMode === "party" ? 1.18 : 1.26);
                const bassMin  = partyWin.strobeMode === "rave" ? 0.42 : (partyWin.strobeMode === "party" ? 0.48 : 0.56);

                const bassKick = (bass > bassMin) && ((bassDelta > deltaMin) || (bass > partyWin._bassAvg * ratioMin));

                if (bassKick && partyWin._beatCooldown === 0) {
                    partyWin.colorIdx = (partyWin.colorIdx + 1) % partyWin.neonPalette.length;
                    partyWin.activeQuad = (partyWin.activeQuad + 1) % 4;
                    partyWin.strobeBank = (partyWin.strobeBank + 1) % 4;
                    partyWin.beatPulse = Math.min(1.0, 0.72 + bass * 0.35);

                    const extremeDrop = bass > 0.62 || bassDelta > 0.10;
                    partyWin.triggerDropExplosion(bass, extremeDrop);

                    if (partyWin.strobeMode === "rave") {
                        partyWin.flashOpacity = extremeDrop ? Math.min(0.82, 0.40 + bass * 0.45) : Math.min(0.46, 0.20 + bass * 0.28);
                        partyWin.whiteStrobe = extremeDrop ? Math.min(0.68, 0.32 + bass * 0.38) : 0.14;
                        partyWin.quadFlashOpacity = extremeDrop ? 0.80 : 0.48;
                        partyWin.xLaserFlash = extremeDrop ? 1.0 : 0.72;
                        partyWin.shakeX = (Math.random() - 0.5) * (extremeDrop ? 30 : 14) * bass;
                        partyWin.shakeY = (Math.random() - 0.5) * (extremeDrop ? 22 : 10) * bass;
                        partyWin._beatCooldown = 4;
                    } else if (partyWin.strobeMode === "party") {
                        partyWin.flashOpacity = extremeDrop ? Math.min(0.58, 0.26 + bass * 0.34) : Math.min(0.30, 0.12 + bass * 0.20);
                        partyWin.whiteStrobe = extremeDrop ? 0.34 : 0.0;
                        partyWin.quadFlashOpacity = extremeDrop ? 0.54 : 0.30;
                        partyWin.xLaserFlash = extremeDrop ? 0.80 : 0.45;
                        partyWin.shakeX = (Math.random() - 0.5) * (extremeDrop ? 18 : 8) * bass;
                        partyWin.shakeY = (Math.random() - 0.5) * (extremeDrop ? 14 : 6) * bass;
                        partyWin._beatCooldown = 6;
                    } else {
                        partyWin.flashOpacity = Math.min(0.20, 0.08 + bass * 0.14);
                        partyWin.whiteStrobe = 0.0;
                        partyWin.quadFlashOpacity = 0.16;
                        partyWin.xLaserFlash = 0.22;
                        partyWin._beatCooldown = 10;
                    }
                }
            }
        }
    }

    // 30fps FX loop
    Timer {
        interval: 33
        running: partyWin.visible
        repeat: true
        onTriggered: {
            if (partyWin.isChill) {
                // Slow, dreamy atmospheric drift for R&B / acoustic lounge vibe
                partyWin.sweepAngle = (partyWin.sweepAngle + 0.008 + partyWin.midEnergy * 0.006) % (Math.PI * 2);
                partyWin.flashOpacity = 0.0;
                partyWin.whiteStrobe = 0.0;
                partyWin.quadFlashOpacity = 0.0;
                partyWin.xLaserFlash = 0.0;
                partyWin.shakeX = 0.0;
                partyWin.shakeY = 0.0;
                if (partyWin.rings.length > 0 || partyWin.sparks.length > 0) {
                    partyWin.rings = [];
                    partyWin.sparks = [];
                    fxCanvas.requestPaint();
                }
                return;
            }

            const speed = 0.08 + partyWin.midEnergy * 0.18 + partyWin.trebleEnergy * 0.14 + partyWin.beatPulse * 0.10;
            partyWin.sweepAngle = (partyWin.sweepAngle + speed) % (Math.PI * 2);

            partyWin.flashOpacity *= 0.76;
            partyWin.whiteStrobe *= 0.54;
            partyWin.quadFlashOpacity *= 0.74;
            partyWin.xLaserFlash *= 0.70;
            partyWin.beatPulse *= 0.80;
            partyWin.snarePulse *= 0.74;
            partyWin.shakeX *= 0.55;
            partyWin.shakeY *= 0.55;

            const aliveRings = [];
            for (let i = 0; i < partyWin.rings.length; i++) {
                const r = partyWin.rings[i];
                const np = r.progress + 0.075 + partyWin.bassEnergy * 0.04;
                if (np < 1.0) {
                    aliveRings.push({ progress: np, color: r.color, thickness: r.thickness });
                }
            }
            partyWin.rings = aliveRings;

            const aliveSparks = [];
            for (let i = 0; i < partyWin.sparks.length; i++) {
                const s = partyWin.sparks[i];
                const nl = s.life - 0.036;
                if (nl > 0) {
                    aliveSparks.push({
                        x: s.x + s.vx,
                        y: s.y + s.vy,
                        vx: s.vx * 0.97,
                        vy: s.vy * 0.97 + 0.20,
                        size: s.size,
                        life: nl,
                        color: s.color
                    });
                }
            }
            if ((partyWin.bassEnergy + partyWin.midEnergy + partyWin.trebleEnergy) > 0.25 && aliveSparks.length < 85) {
                const chillCols = [partyWin.albumPrimary.toString(), partyWin.albumSecondary.toString(), partyWin.albumTertiary.toString()];
                const nNew = partyWin.isChill ? 2 : 4;
                for (let k = 0; k < nNew; k++) {
                    aliveSparks.push({
                        x: Math.random() * partyWin.width,
                        y: partyWin.height * (0.78 + Math.random() * 0.20),
                        vx: (Math.random() - 0.5) * (partyWin.isChill ? 2.5 : 6),
                        vy: -(partyWin.isChill ? (3 + Math.random() * 5) : (7 + Math.random() * 14)),
                        size: partyWin.isChill ? (3 + Math.random() * 4) : (4 + Math.random() * 8),
                        life: 0.95,
                        color: partyWin.isChill
                            ? chillCols[k % 3]
                            : ((k === 0) ? "#ffffff" : partyWin.neonPalette[Math.floor(Math.random() * partyWin.neonPalette.length)])
                    });
                }
            }
            partyWin.sparks = aliveSparks;
            fxCanvas.requestPaint();
        }
    }

    Timer {
        id: hudHideTimer
        interval: 3000
        running: partyWin.visible && partyWin.hudVisible
        repeat: false
        onTriggered: partyWin.hudVisible = false
    }

    Item {
        id: stage
        anchors.fill: parent
        focus: true

        Component.onCompleted: forceActiveFocus()

        Keys.onEscapePressed: partyWin.exitParty()
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Q) {
                partyWin.exitParty();
                event.accepted = true;
            } else if (event.key === Qt.Key_Space) {
                SystemState.toggleMediaPlay();
                partyWin.hudVisible = true;
                hudHideTimer.restart();
                event.accepted = true;
            } else if (event.key === Qt.Key_Right) {
                SystemState.mediaNext();
                partyWin.hudVisible = true;
                hudHideTimer.restart();
                event.accepted = true;
            } else if (event.key === Qt.Key_Left) {
                SystemState.mediaPrevious();
                partyWin.hudVisible = true;
                hudHideTimer.restart();
                event.accepted = true;
            } else if (event.key === Qt.Key_S) {
                partyWin.cycleStrobeMode();
                partyWin.hudVisible = true;
                hudHideTimer.restart();
                event.accepted = true;
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            onPositionChanged: {
                partyWin.hudVisible = true;
                hudHideTimer.restart();
            }
            onDoubleClicked: partyWin.exitParty()
        }

        Item {
            id: stageShake
            x: Math.round(partyWin.shakeX)
            y: Math.round(partyWin.shakeY)
            width: parent.width
            height: parent.height

            // =========================================================
            // 1. BACKDROP: DREAMY ALBUM LOUNGE (CHILL) vs RAVE STAGE (PARTY/RAVE)
            // =========================================================
            Rectangle {
                anchors.fill: parent
                gradient: Gradient {
                    GradientStop {
                        position: 0.0
                        color: partyWin.isChill
                            ? Qt.darker(partyWin.albumSecondary, 3.2)
                            : Qt.rgba(partyWin.secondaryColor.r, partyWin.secondaryColor.g, partyWin.secondaryColor.b, 0.28 + partyWin.trebleEnergy * 0.55)
                    }
                    GradientStop {
                        position: 0.5
                        color: partyWin.isChill
                            ? Qt.darker(partyWin.albumPrimary, 3.8)
                            : Qt.rgba(partyWin.tertiaryColor.r, partyWin.tertiaryColor.g, partyWin.tertiaryColor.b, 0.14 + partyWin.midEnergy * 0.38)
                    }
                    GradientStop {
                        position: 1.0
                        color: partyWin.isChill
                            ? Qt.darker(partyWin.albumTertiary, 2.6)
                            : Qt.rgba(partyWin.primaryColor.r, partyWin.primaryColor.g, partyWin.primaryColor.b, 0.36 + partyWin.bassEnergy * 0.58)
                    }
                }
            }

            // Soft slowly-drifting ambient album-color glow (CHILL MODE ONLY — zero sharp lasers!)
            Item {
                visible: partyWin.isChill
                anchors.fill: parent
                clip: true

                Rectangle {
                    width: stage.width * 0.72
                    height: stage.height * 0.85
                    x: stage.width * 0.06 + Math.sin(partyWin.sweepAngle) * 70
                    y: -stage.height * 0.15 + Math.cos(partyWin.sweepAngle * 0.7) * 40
                    opacity: 0.22 + partyWin.midEnergy * 0.16
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: partyWin.albumPrimary }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }

                Rectangle {
                    width: stage.width * 0.68
                    height: stage.height * 0.80
                    x: stage.width * 0.28 + Math.cos(partyWin.sweepAngle * 0.85) * 70
                    y: stage.height * 0.28 + Math.sin(partyWin.sweepAngle * 0.6) * 40
                    opacity: 0.18 + partyWin.bassEnergy * 0.18
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 1.0; color: partyWin.albumSecondary }
                    }
                }
            }

            // =========================================================
            // 2. 2x2 FULL-SCREEN CLUB LED STROBE WALL (DISABLED IN CHILL MODE)
            // =========================================================
            Grid {
                visible: !partyWin.isChill
                anchors.fill: parent
                columns: 2
                rows: 2

                Repeater {
                    model: 4
                    Rectangle {
                        required property int index
                        readonly property bool isHot: partyWin.activeQuad === index
                        readonly property bool isOpp: ((partyWin.activeQuad + 2) % 4) === index
                        readonly property color qCol: partyWin.neonPalette[(partyWin.colorIdx + index * 2) % partyWin.neonPalette.length]
                        width: stageShake.width / 2
                        height: stageShake.height / 2
                        color: (isHot && partyWin.whiteStrobe > 0.28) ? "#ffffff" : qCol
                        opacity: isHot
                            ? partyWin.quadFlashOpacity
                            : (isOpp ? (partyWin.quadFlashOpacity * 0.38) : 0.0)
                    }
                }
            }

            // =========================================================
            // 3. 4 CORNER FLOODLIGHTS + 8 RAZOR LASER BEAMS + X-CROSS FLASH (PARTY/RAVE ONLY)
            // =========================================================
            Item {
                visible: !partyWin.isChill
                anchors.fill: parent
                clip: true

                // Top-Left & Top-Right Huge Club Floodlights
                Rectangle {
                    width: stage.width * 0.30
                    height: stage.height * 1.6
                    x: -width * 0.35
                    y: -60
                    transformOrigin: Item.Top
                    rotation: -14 - Math.sin(partyWin.sweepAngle) * 44
                    opacity: 0.28 + partyWin.bassEnergy * 0.48 + partyWin.beatPulse * 0.24
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#ffffff" }
                        GradientStop { position: 0.15; color: partyWin.primaryColor }
                        GradientStop { position: 0.65; color: Qt.rgba(partyWin.primaryColor.r, partyWin.primaryColor.g, partyWin.primaryColor.b, 0.32) }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }

                Rectangle {
                    width: stage.width * 0.30
                    height: stage.height * 1.6
                    x: stage.width - width * 0.65
                    y: -60
                    transformOrigin: Item.Top
                    rotation: 14 + Math.cos(partyWin.sweepAngle * 1.2) * 44
                    opacity: 0.28 + partyWin.trebleEnergy * 0.48 + partyWin.snarePulse * 0.24
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "#ffffff" }
                        GradientStop { position: 0.15; color: partyWin.secondaryColor }
                        GradientStop { position: 0.65; color: Qt.rgba(partyWin.secondaryColor.r, partyWin.secondaryColor.g, partyWin.secondaryColor.b, 0.32) }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }

                // Bottom-Left & Bottom-Right Uplights
                Rectangle {
                    width: stage.width * 0.26
                    height: stage.height * 1.5
                    x: -width * 0.25
                    y: stage.height - height + 40
                    transformOrigin: Item.Bottom
                    rotation: 20 + Math.sin(partyWin.sweepAngle * 1.1) * 36
                    opacity: 0.24 + partyWin.midEnergy * 0.45 + partyWin.beatPulse * 0.24
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 0.5; color: Qt.rgba(partyWin.tertiaryColor.r, partyWin.tertiaryColor.g, partyWin.tertiaryColor.b, 0.34) }
                        GradientStop { position: 0.90; color: partyWin.tertiaryColor }
                        GradientStop { position: 1.0; color: "#ffffff" }
                    }
                }

                Rectangle {
                    width: stage.width * 0.26
                    height: stage.height * 1.5
                    x: stage.width - width * 0.75
                    y: stage.height - height + 40
                    transformOrigin: Item.Bottom
                    rotation: -20 - Math.cos(partyWin.sweepAngle * 1.15) * 36
                    opacity: 0.24 + partyWin.bassEnergy * 0.45 + partyWin.snarePulse * 0.24
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 0.5; color: Qt.rgba(partyWin.quadColor.r, partyWin.quadColor.g, partyWin.quadColor.b, 0.34) }
                        GradientStop { position: 0.90; color: partyWin.quadColor }
                        GradientStop { position: 1.0; color: "#ffffff" }
                    }
                }

                // 8 Blazing High-Speed Sweeping Lasers (Album-tinted in Chill, Neon Rainbow in Party/Rave)
                Repeater {
                    model: 8
                    Rectangle {
                        required property int index
                        readonly property color lCol: partyWin.isChill
                            ? (index % 3 === 0 ? partyWin.albumPrimary : (index % 3 === 1 ? partyWin.albumSecondary : partyWin.albumTertiary))
                            : partyWin.neonPalette[(partyWin.colorIdx + index) % partyWin.neonPalette.length]
                        width: Math.max(5, Math.round(6 + (index % 2 === 0 ? partyWin.bassEnergy : partyWin.trebleEnergy) * (partyWin.isChill ? 12 : 22)))
                        height: stage.height * 1.5
                        x: stage.width * (0.08 + index * 0.12) - width / 2
                        y: -30
                        transformOrigin: Item.Top
                        rotation: ((index % 2 === 0) ? 1 : -1) * Math.sin(partyWin.sweepAngle * (partyWin.isChill ? 0.55 : (1.3 + index * 0.22)) + index * 0.9) * (partyWin.isChill ? 34 : 58)
                        opacity: partyWin.isChill
                            ? (0.14 + partyWin.midEnergy * 0.22)
                            : (0.36 + partyWin.trebleEnergy * 0.42 + partyWin.beatPulse * 0.35)
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: partyWin.isChill ? lCol : "#ffffff" }
                            GradientStop { position: 0.18; color: lCol }
                            GradientStop { position: 0.85; color: Qt.rgba(lCol.r, lCol.g, lCol.b, 0.30) }
                            GradientStop { position: 1.0; color: "transparent" }
                        }
                    }
                }

                // Giant Diagonal X-Strobe Laser Slash on Beat/Snare Hits (Party/Rave only)
                Rectangle {
                    visible: !partyWin.isChill
                    anchors.centerIn: parent
                    width: stage.width * 1.5
                    height: Math.round(10 + partyWin.xLaserFlash * 38)
                    rotation: 28
                    color: partyWin.whiteStrobe > 0.2 ? "#ffffff" : partyWin.primaryColor
                    opacity: partyWin.xLaserFlash * 0.85
                }
                Rectangle {
                    visible: !partyWin.isChill
                    anchors.centerIn: parent
                    width: stage.width * 1.5
                    height: Math.round(10 + partyWin.xLaserFlash * 38)
                    rotation: -28
                    color: partyWin.whiteStrobe > 0.2 ? "#ffffff" : partyWin.secondaryColor
                    opacity: partyWin.xLaserFlash * 0.85
                }
            }

            // =========================================================
            // 4. CEILING HANGING TREBLE SPECTRUM (PARTY/RAVE ONLY)
            // =========================================================
            RowLayout {
                visible: !partyWin.isChill
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: Math.round(parent.height * 0.28)
                spacing: 2
                opacity: 0.88

                Repeater {
                    model: 56
                    Item {
                        id: topBarSlot
                        required property int index
                        readonly property int bandIdx: index < 28 ? index : (55 - index)
                        readonly property real level: (partyWin.bars && partyWin.bars.length === 28)
                            ? (partyWin.bars[bandIdx] / 100.0)
                            : 0.0
                        readonly property color barCol: partyWin.bandColor(55 - index, 56)

                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            height: topBarSlot.level > 0.015 ? Math.round(parent.height * topBarSlot.level) : 0
                            opacity: topBarSlot.level > 0.015 ? 1.0 : 0.0
                            radius: 0
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: Qt.darker(topBarSlot.barCol, 1.2) }
                                GradientStop { position: 0.78; color: topBarSlot.barCol }
                                GradientStop { position: 1.0; color: "#ffffff" }
                            }

                            Behavior on height {
                                NumberAnimation { duration: 35; easing.type: Easing.OutQuad }
                            }
                            Behavior on opacity {
                                NumberAnimation { duration: 120 }
                            }
                        }
                    }
                }
            }

            // =========================================================
            // 5. SHOCKWAVES & NEON CONFETTI SPARKS CANVAS (PARTY/RAVE ONLY)
            // =========================================================
            Canvas {
                id: fxCanvas
                visible: !partyWin.isChill
                anchors.fill: parent
                renderStrategy: Canvas.Threaded
                onPaint: {
                    const ctx = getContext("2d");
                    ctx.clearRect(0, 0, width, height);

                    const cx = width / 2;
                    const cy = height * 0.44;
                    for (let i = 0; i < partyWin.rings.length; i++) {
                        const r = partyWin.rings[i];
                        const p = r.progress;
                        const rw = 120 + p * width * 1.08;
                        const rh = 60 + p * height * 1.02;
                        ctx.save();
                        ctx.globalAlpha = Math.max(0, (1.0 - p) * 0.95);
                        ctx.strokeStyle = r.color;
                        ctx.lineWidth = Math.max(2, r.thickness * (1.0 - p * 0.45));
                        ctx.strokeRect(cx - rw / 2, cy - rh / 2, rw, rh);
                        ctx.restore();
                    }

                    for (let j = 0; j < partyWin.sparks.length; j++) {
                        const s = partyWin.sparks[j];
                        ctx.save();
                        ctx.globalAlpha = Math.max(0, Math.min(1, s.life));
                        ctx.fillStyle = s.color;
                        ctx.fillRect(s.x - s.size / 2, s.y - s.size / 2, s.size, s.size);
                        ctx.restore();
                    }
                }
            }

            // =========================================================
            // 6. NOW-PLAYING HERO:
            //    - CHILL: Album Cover Art + Soft Editorial Typography (Apple Music / R&B Lounge)
            //    - PARTY/RAVE: Giant Apple-Depth Typography behind foreground spectrum bars
            // =========================================================
            Column {
                id: chillHeroCol
                visible: partyWin.isChill
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.round(parent.height * 0.20)
                width: stage.width - 140
                spacing: 22

                // Crisp 0px Album Cover Art with subtle album-tinted border
                Rectangle {
                    visible: SystemState.musicArtUrl.length > 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 210
                    height: 210
                    radius: 0
                    color: Qt.darker(partyWin.albumPrimary, 2.2)
                    border.width: 2
                    border.color: Qt.rgba(partyWin.albumPrimary.r, partyWin.albumPrimary.g, partyWin.albumPrimary.b, 0.72)
                    scale: 1.0 + partyWin.bassEnergy * 0.025
                    clip: true

                    Behavior on scale {
                        NumberAnimation { duration: 140; easing.type: Easing.OutQuad }
                    }

                    Image {
                        anchors.fill: parent
                        source: SystemState.musicArtUrl
                        fillMode: Image.PreserveAspectCrop
                        smooth: true
                    }
                }

                Column {
                    width: parent.width
                    spacing: 6

                    Text {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: SystemState.hasPlayer ? SystemState.musicTrackTitle : "Listening"
                        color: "#ffffff"
                        opacity: 0.96
                        font.family: ThemeState.fontLight
                        font.pixelSize: 40
                        font.weight: Font.Light
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        lineHeight: 1.08
                    }

                    Text {
                        visible: SystemState.hasPlayer && SystemState.musicArtist.length > 0
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        text: SystemState.musicArtist
                        color: partyWin.albumPrimary
                        opacity: 0.95
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 18
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }
                }
            }

            Column {
                id: depthHeroCol
                visible: !partyWin.isChill
                anchors.horizontalCenter: parent.horizontalCenter
                y: Math.round(parent.height * 0.31)
                width: stage.width - 100
                spacing: 8
                scale: 1.0 + partyWin.beatPulse * 0.08

                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: partyWin.strobeMode === "rave" ? "RAVE OVERDRIVE" : "PARTY MODE"
                    color: Qt.rgba(1, 1, 1, 0.72)
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                    font.letterSpacing: 6.0
                    font.weight: Font.Bold
                }

                Text {
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: SystemState.hasPlayer ? SystemState.musicTrackTitle : "System Audio Live"
                    color: "#ffffff"
                    opacity: 0.94
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 58
                    font.weight: Font.Bold
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                    lineHeight: 1.05
                }

                Text {
                    visible: SystemState.hasPlayer && SystemState.musicArtist.length > 0
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    text: SystemState.musicArtist
                    color: Qt.rgba(1, 1, 1, 0.78)
                    font.family: ThemeState.fontLight
                    font.pixelSize: 24
                    font.weight: Font.Light
                    elide: Text.ElideRight
                }
            }

            // =========================================================
            // 7. SPECTRUM BARS: SILKY SOFT LOUNGE WAVE (CHILL) vs MASSIVE 56-BAR RAVE (PARTY/RAVE)
            // =========================================================
            RowLayout {
                id: spectrumStage
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: Math.round(parent.height * (partyWin.isChill ? 0.28 : 0.74))
                spacing: partyWin.isChill ? 4 : 2

                Repeater {
                    model: 56

                    Item {
                        id: barSlot
                        required property int index
                        readonly property int bandIdx: index < 28 ? (27 - index) : (index - 28)
                        readonly property real level: (partyWin.bars && partyWin.bars.length === 28)
                            ? (partyWin.bars[bandIdx] / 100.0)
                            : 0.0
                        readonly property real peakLevel: (partyWin.peaks && partyWin.peaks.length === 28)
                            ? (partyWin.peaks[bandIdx] / 100.0)
                            : 0.0
                        readonly property color barCol: partyWin.bandColor(index, 56)

                        Layout.fillWidth: true
                        Layout.fillHeight: true

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            height: barSlot.level > 0.015 ? Math.round(parent.height * barSlot.level * (partyWin.isChill ? 0.85 : 1.0)) : 0
                            opacity: barSlot.level > 0.015 ? (partyWin.isChill ? 0.58 : 1.0) : 0.0
                            radius: 0
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: partyWin.isChill ? barSlot.barCol : "#ffffff" }
                                GradientStop { position: 0.14; color: barSlot.barCol }
                                GradientStop { position: 0.78; color: barSlot.barCol }
                                GradientStop { position: 1.0; color: partyWin.isChill ? Qt.rgba(barSlot.barCol.r, barSlot.barCol.g, barSlot.barCol.b, 0.12) : Qt.darker(barSlot.barCol, 1.35) }
                            }

                            Behavior on height {
                                NumberAnimation { duration: partyWin.isChill ? 110 : 30; easing.type: Easing.OutQuad }
                            }
                            Behavior on opacity {
                                NumberAnimation { duration: 160 }
                            }
                        }

                        Rectangle {
                            visible: !partyWin.isChill
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: 4
                            y: Math.max(0, parent.height - Math.round(parent.height * barSlot.peakLevel) - 6)
                            color: "#ffffff"
                            opacity: barSlot.peakLevel > 0.04 ? 0.95 : 0.0
                            radius: 0
                        }
                    }
                }
            }

            // (Title now lives behind spectrumStage for Apple Depth overlap effect)
        }

        // =========================================================
        // 9. BLINDING FULL-SCREEN COLOR + WHITE STROBE + EDGE PULSE
        // =========================================================
        Rectangle {
            anchors.fill: parent
            color: partyWin.primaryColor
            opacity: partyWin.flashOpacity
        }

        Rectangle {
            anchors.fill: parent
            color: "#ffffff"
            opacity: partyWin.whiteStrobe
        }

        Rectangle {
            visible: !partyWin.isChill
            anchors.fill: parent
            color: "transparent"
            border.width: Math.round(4 + partyWin.beatPulse * 18)
            border.color: partyWin.whiteStrobe > 0.18 ? "#ffffff" : partyWin.secondaryColor
            opacity: 0.45 + partyWin.beatPulse * 0.55
        }

        // =========================================================
        // 10. AUTO-HIDING METRO CONTROL BAR (TOP RIGHT)
        // =========================================================
        Row {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 22
            anchors.rightMargin: 18
            spacing: 6
            opacity: partyWin.hudVisible ? 1.0 : 0.0
            visible: opacity > 0.02

            Behavior on opacity {
                NumberAnimation { duration: 200; easing.type: Easing.OutQuad }
            }

            Rectangle {
                width: 36; height: 34; radius: 0
                color: pPrevM.containsMouse ? partyWin.primaryColor : Qt.rgba(0.06, 0.06, 0.08, 0.90)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.28)

                Image {
                    anchors.centerIn: parent
                    width: 14; height: 14; sourceSize: Qt.size(28, 28)
                    source: partyWin.svgUri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="#ffffff"><polygon points="19 20 9 12 19 4 19 20"/><rect x="5" y="4" width="2.5" height="16"/></svg>')
                }

                MouseArea {
                    id: pPrevM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: SystemState.mediaPrevious()
                }
            }

            Rectangle {
                width: 38; height: 34; radius: 0
                color: pPlayM.containsMouse ? partyWin.primaryColor : Qt.rgba(0.06, 0.06, 0.08, 0.90)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.28)

                Image {
                    anchors.centerIn: parent
                    width: 14; height: 14; sourceSize: Qt.size(28, 28)
                    source: partyWin.svgUri(
                        SystemState.isPlaying
                            ? '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="#ffffff"><rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/></svg>'
                            : '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="#ffffff"><polygon points="6 4 20 12 6 20 6 4"/></svg>'
                    )
                }

                MouseArea {
                    id: pPlayM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: SystemState.toggleMediaPlay()
                }
            }

            Rectangle {
                width: 36; height: 34; radius: 0
                color: pNextM.containsMouse ? partyWin.primaryColor : Qt.rgba(0.06, 0.06, 0.08, 0.90)
                border.width: 1
                border.color: Qt.rgba(1, 1, 1, 0.28)

                Image {
                    anchors.centerIn: parent
                    width: 14; height: 14; sourceSize: Qt.size(28, 28)
                    source: partyWin.svgUri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="#ffffff"><polygon points="5 4 15 12 5 20 5 4"/><rect x="16.5" y="4" width="2.5" height="16"/></svg>')
                }

                MouseArea {
                    id: pNextM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: SystemState.mediaNext()
                }
            }

            Rectangle {
                width: strobeLbl.implicitWidth + 20
                height: 34
                radius: 0
                color: pStrobeM.containsMouse ? partyWin.primaryColor : Qt.rgba(0.06, 0.06, 0.08, 0.90)
                border.width: 1
                border.color: partyWin.primaryColor

                Text {
                    id: strobeLbl
                    anchors.centerIn: parent
                    text: partyWin.strobeMode.toUpperCase()
                    color: "#ffffff"
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 11
                    font.letterSpacing: 1.0
                    font.weight: Font.Bold
                }

                MouseArea {
                    id: pStrobeM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: partyWin.cycleStrobeMode()
                }
            }

            Rectangle {
                width: 36; height: 34; radius: 0
                color: pExitM.containsMouse ? "#e51400" : Qt.rgba(0.06, 0.06, 0.08, 0.90)
                border.width: 1
                border.color: pExitM.containsMouse ? "#e51400" : Qt.rgba(1, 1, 1, 0.28)

                Text {
                    anchors.centerIn: parent
                    text: "✕"
                    color: "#ffffff"
                    font.family: ThemeState.fontFamily
                    font.pixelSize: 13
                }

                MouseArea {
                    id: pExitM
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: partyWin.exitParty()
                }
            }
        }
    }
}
