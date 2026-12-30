pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Services.UPower
import Quickshell.Services.Mpris

Singleton {
    id: root

    // === Clock & Date (English) ===
    property string timeStr: "00:00"
    property string dateStr: ""
    property string dayMonthStr: "01/01"
    property string userName: Quickshell.env("USER") || "user"

    readonly property var dayNames: ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    readonly property var monthNames: [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    function updateClock() {
        const now = new Date();
        const hh = String(now.getHours()).padStart(2, "0");
        const mm = String(now.getMinutes()).padStart(2, "0");
        const dd = String(now.getDate()).padStart(2, "0");
        const mo = String(now.getMonth() + 1).padStart(2, "0");
        timeStr = hh + ":" + mm;
        dayMonthStr = dd + "/" + mo;
        dateStr = dayNames[now.getDay()] + ", " + now.getDate() + " " + monthNames[now.getMonth()] + " " + now.getFullYear();
    }

    Timer {
        interval: 10000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.updateClock()
    }

    // === PipeWire Audio (Native, Zero Polling) ===
    property var audioSink: Pipewire.defaultAudioSink
    PwObjectTracker {
        objects: root.audioSink ? [root.audioSink] : []
    }

    readonly property int volumePercent: (audioSink && audioSink.audio)
        ? Math.round(audioSink.audio.volume * 100)
        : 0
    readonly property bool audioMuted: (audioSink && audioSink.audio)
        ? audioSink.audio.muted
        : false

    property bool _osdArmed: false
    property string _lastAudioSinkName: ""
    property bool _lastAudioSinkWasExternal: false
    readonly property bool usingHeadset: isExternalSink(audioSink)
    readonly property int maxVolumePercent: usingHeadset ? 150 : 100
    readonly property bool volumeBoosted: !audioMuted && volumePercent > 100

    function isExternalSink(sink) {
        if (!sink) return false;
        const n = String(sink.name || "").toLowerCase();
        const d = String(sink.description || "").toLowerCase();
        return n.indexOf("bluez") >= 0
            || n.indexOf("usb") >= 0
            || d.indexOf("usb") >= 0
            || d.indexOf("bluetooth") >= 0
            || d.indexOf("headset") >= 0
            || d.indexOf("headphone") >= 0;
    }

    Timer {
        interval: 1500
        running: true
        repeat: false
        onTriggered: {
            root._lastAudioSinkName = root.audioSink ? String(root.audioSink.name || "") : "";
            root._lastAudioSinkWasExternal = root.isExternalSink(root.audioSink);
            root._osdArmed = true;
            root.checkBatteryAndPowerTransition();
        }
    }

    onAudioSinkChanged: {
        const curName = audioSink ? String(audioSink.name || "") : "";
        const curExternal = isExternalSink(audioSink);
        if (_osdArmed && _lastAudioSinkName.length > 0 && curName.length > 0 && curName !== _lastAudioSinkName) {
            if (_lastAudioSinkWasExternal && !curExternal) {
                Quickshell.execDetached(["playerctl", "-a", "pause"]);
                ThemeState.showToast("Headset unplugged");
            }
            if (!curExternal && audioSink && audioSink.audio && audioSink.audio.volume > 1.0) {
                audioSink.audio.volume = 1.0;
            }
        }
        if (curName.length > 0) {
            _lastAudioSinkName = curName;
            _lastAudioSinkWasExternal = curExternal;
        }
    }

    onVolumePercentChanged: {
        if (!_osdArmed) return;
        if (audioMuted) {
            ThemeState.showOsdIcon("audio-mute", true);
        } else {
            const boost = volumePercent > 100;
            const barPct = Math.round((volumePercent / Math.max(100, maxVolumePercent)) * 100);
            ThemeState.showOsd(boost ? "VOLUME BOOST" : "VOLUME", barPct, volumePercent + "%", false, boost);
        }
    }

    onAudioMutedChanged: {
        if (!_osdArmed) return;
        if (audioMuted) {
            ThemeState.showOsdIcon("audio-mute", true);
        } else {
            const boost = volumePercent > 100;
            const barPct = Math.round((volumePercent / Math.max(100, maxVolumePercent)) * 100);
            ThemeState.showOsd(boost ? "VOLUME BOOST" : "VOLUME", barPct, volumePercent + "%", false, boost);
        }
    }

    function toggleMute() {
        if (audioSink && audioSink.audio) {
            audioSink.audio.muted = !audioSink.audio.muted;
        } else {
            Quickshell.execDetached(["wpctl", "set-mute", "@DEFAULT_AUDIO_SINK@", "toggle"]);
        }
    }

    property real _volWheelAccum: 0

    function snapEven(pct, minVal, maxVal) {
        const even = Math.round(pct / 2.0) * 2;
        return Math.max(minVal, Math.min(maxVal, even));
    }

    function setVolumePercent(pct) {
        const maxV = maxVolumePercent;
        const clamped = snapEven(pct, 0, maxV);
        if (audioSink && audioSink.audio) {
            audioSink.audio.volume = clamped / 100.0;
            if (audioSink.audio.muted && clamped > 0) {
                audioSink.audio.muted = false;
            }
        } else {
            const lim = (maxV > 100) ? "1.5" : "1.0";
            Quickshell.execDetached(["wpctl", "set-volume", "-l", lim, "@DEFAULT_AUDIO_SINK@", clamped + "%"]);
        }
    }

    function stepVolumeBy2(wheelDeltaY) {
        if (wheelDeltaY === 0) return;
        if ((wheelDeltaY > 0 && _volWheelAccum < 0) || (wheelDeltaY < 0 && _volWheelAccum > 0)) {
            _volWheelAccum = 0;
        }
        _volWheelAccum += wheelDeltaY;
        const steps = Math.trunc(_volWheelAccum / 120);
        if (steps === 0) return;
        _volWheelAccum -= steps * 120;

        const cur = volumePercent;
        let next;
        if (cur % 2 !== 0) {
            next = steps > 0
                ? (cur + 1 + (steps - 1) * 2)
                : (cur - 1 + (steps + 1) * 2);
        } else {
            next = cur + steps * 2;
        }
        setVolumePercent(next);
    }

    function adjustVolume(delta) {
        if (delta === 0) return;
        const cur = volumePercent;
        let next;
        if (cur % 2 !== 0) {
            next = delta > 0 ? (cur + 1) : (cur - 1);
        } else {
            next = cur + (delta > 0 ? 2 : -2);
        }
        setVolumePercent(next);
    }

    // === Screen Brightness (Shared State + Multiples of 2) ===
    property int brightnessPercent: 50
    property real _brightWheelAccum: 0

    Component.onCompleted: {
        refreshBrightness();
    }

    function refreshBrightness() {
        if (!brightReadProc.running) brightReadProc.running = true;
    }

    function setBrightness(pct) {
        const clamped = snapEven(pct, 2, 100);
        brightnessPercent = clamped;
        Quickshell.execDetached(["brightnessctl", "set", clamped + "%"]);
    }

    function cycleBrightness() {
        let next = 20;
        if (brightnessPercent < 20) next = 20;
        else if (brightnessPercent < 40) next = 40;
        else if (brightnessPercent < 60) next = 60;
        else if (brightnessPercent < 80) next = 80;
        else if (brightnessPercent < 98) next = 100;
        else next = 20;
        setBrightness(next);
    }

    function stepBrightnessBy2(wheelDeltaY) {
        if (wheelDeltaY === 0) return;
        if ((wheelDeltaY > 0 && _brightWheelAccum < 0) || (wheelDeltaY < 0 && _brightWheelAccum > 0)) {
            _brightWheelAccum = 0;
        }
        _brightWheelAccum += wheelDeltaY;
        const steps = Math.trunc(_brightWheelAccum / 120);
        if (steps === 0) return;
        _brightWheelAccum -= steps * 120;

        const cur = brightnessPercent;
        let next;
        if (cur % 2 !== 0) {
            next = steps > 0
                ? (cur + 1 + (steps - 1) * 2)
                : (cur - 1 + (steps + 1) * 2);
        } else {
            next = cur + steps * 2;
        }
        setBrightness(next);
    }

    Process {
        id: brightReadProc
        command: ["brightnessctl", "-m"]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.trim().split(",");
                if (parts.length >= 5) {
                    const rawCur = parseInt(parts[2], 10);
                    const rawMax = parseInt(parts[4], 10);
                    if (!isNaN(rawCur) && !isNaN(rawMax) && rawMax > 0) {
                        root.brightnessPercent = Math.max(2, Math.min(100, Math.round((rawCur * 100) / rawMax)));
                        return;
                    }
                }
                if (parts.length >= 4) {
                    const p = parseInt(parts[3].replace("%", ""), 10);
                    if (!isNaN(p)) root.brightnessPercent = p;
                }
            }
        }
    }

    // === UPower Battery + Sysfs Ground Truth + Auto Power Profile ===
    readonly property var batteryDevice: UPower.displayDevice
    property int sysfsBatCapacity: -1
    property string sysfsBatStatus: ""
    readonly property bool batteryPresent: (sysfsBatCapacity >= 0) || (batteryDevice ? batteryDevice.isPresent : false)
    readonly property int batteryPercent: (sysfsBatCapacity >= 0)
        ? sysfsBatCapacity
        : ((batteryDevice && batteryDevice.percentage > 0) ? Math.round(batteryDevice.percentage * 100) : 100)
    readonly property int _upowerState: batteryDevice ? batteryDevice.state : UPowerDeviceState.Unknown
    readonly property bool isCharging: sysfsBatStatus.length > 0
        ? (sysfsBatStatus === "Charging")
        : (_upowerState === UPowerDeviceState.Charging)
    readonly property bool onBattery: sysfsBatStatus.length > 0
        ? (sysfsBatStatus === "Discharging")
        : (_upowerState === UPowerDeviceState.Discharging || _upowerState === UPowerDeviceState.PendingDischarge || UPower.onBattery)
    readonly property string batteryStatusText: {
        if (!batteryPresent) return "AC Power";
        if (isCharging) return "Charging";
        if (sysfsBatStatus === "Full" || _upowerState === UPowerDeviceState.FullyCharged) return "Full";
        if (sysfsBatStatus === "Not charging" || _upowerState === UPowerDeviceState.PendingCharge) return "On AC";
        return "On Battery";
    }

    property string powerProfile: "balanced" // "performance" | "balanced" | "power-saver"
    property int chargeStopThreshold: 100
    readonly property bool batteryCare85: chargeStopThreshold <= 85
    property int _lastAcMode: -1 // -1 = uninitialized, 0 = battery, 1 = AC
    property int _preBatteryBrightness: -1
    property bool _warned15: false
    property bool _warned10: false
    property bool _warned5: false

    function setBatteryCare(enable85) {
        const startVal = enable85 ? 75 : 95;
        const stopVal = enable85 ? 85 : 100;
        batteryCareProc.targetStop = stopVal;
        batteryCareProc.command = [
            "sh", "-c",
            "B=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -n1); " +
            "[ -n \"$B\" ] && " +
            "printf '%s' \"$1\" > \"$B/charge_control_start_threshold\" && " +
            "printf '%s' \"$2\" > \"$B/charge_control_end_threshold\"",
            "sh", String(startVal), String(stopVal)
        ];
        batteryCareProc.running = true;
    }

    Process {
        id: batteryCareProc
        property int targetStop: 85
        onExited: function(exitCode) {
            if (exitCode === 0) {
                root.chargeStopThreshold = targetStop;
                ThemeState.showToast(targetStop <= 85 ? "Battery Care ON" : "Battery Care OFF");
            } else {
                ThemeState.showToast("Run setup script once to enable Battery Care");
            }
        }
    }

    function setPowerProfile(mode, showFeedback) {
        if (!mode) return;
        powerProfile = mode;
        Quickshell.execDetached(["powerprofilesctl", "set", mode]);
        if (showFeedback) {
            const label = mode === "performance"
                ? "Performance"
                : (mode === "power-saver" ? "Power Saver" : "Balanced");
            ThemeState.showToast("Power mode: " + label);
        }
    }

    function cyclePowerProfile() {
        let next = "balanced";
        if (powerProfile === "balanced") next = "performance";
        else if (powerProfile === "performance") next = "power-saver";
        else next = "balanced";
        setPowerProfile(next, true);
    }

    function checkBatteryAndPowerTransition() {
        if (!batteryPresent) return;
        const acNow = onBattery ? 0 : 1;
        if (_lastAcMode !== acNow) {
            const wasInit = (_lastAcMode !== -1);
            _lastAcMode = acNow;
            // Only auto-switch on real physical AC plug/unplug events (never override startup/Game Mode)
            if (wasInit && ThemeState.autoPowerSwitch && !ThemeState.gameModeActive) {
                if (acNow === 0) {
                    // Unplugged -> Power Saver + gentle LCD dim (if currently brighter than 46%)
                    setPowerProfile("power-saver", false);
                    let dimmed = false;
                    if (brightnessPercent > 46) {
                        _preBatteryBrightness = brightnessPercent;
                        setBrightness(44);
                        dimmed = true;
                    }
                    if (_osdArmed) {
                        ThemeState.showToast("On Battery: Power Saver");
                    }
                } else {
                    // Plugged in -> Balanced + restore pre-battery brightness if it was auto-dimmed
                    setPowerProfile("balanced", false);
                    let restoredPct = -1;
                    if (_preBatteryBrightness > 0) {
                        if (brightnessPercent > 0 && brightnessPercent < _preBatteryBrightness) {
                            restoredPct = _preBatteryBrightness;
                            setBrightness(restoredPct);
                        }
                        _preBatteryBrightness = -1;
                    }
                    if (_osdArmed) {
                        ThemeState.showToast("AC Power: Balanced");
                    }
                }
            }
        }
        if (!onBattery) {
            _warned15 = false;
            _warned10 = false;
            _warned5 = false;
            ThemeState.hideLowBatteryPopup();
            return;
        }
        // Wait until startup settles and we have a real (>0%) battery reading
        if (!_osdArmed || batteryPercent <= 0) return;

        if (batteryPercent <= 5 && !_warned5) {
            _warned5 = true;
            _warned10 = true;
            _warned15 = true;
            ThemeState.showLowBatteryPopup(true);
        } else if (batteryPercent <= 10 && !_warned10) {
            _warned10 = true;
            _warned15 = true;
            ThemeState.showLowBatteryPopup(false);
        } else if (batteryPercent <= 15 && !_warned15) {
            _warned15 = true;
            ThemeState.showLowBatteryPopup(false);
        }
    }

    onOnBatteryChanged: checkBatteryAndPowerTransition()
    onBatteryPercentChanged: checkBatteryAndPowerTransition()

    // === MPRIS Media Player (Native, Zero Polling) ===
    function _mprisProp(p, key, fallback) {
        if (!p) return fallback;
        try {
            const v = p[key];
            return (v === undefined || v === null) ? fallback : v;
        } catch (e) {
            return fallback;
        }
    }

    readonly property var activePlayer: {
        try {
            const list = (Mpris.players && Mpris.players.values) ? Mpris.players.values : [];
            if (!list || list.length === 0) return null;
            for (let i = 0; i < list.length; i++) {
                const p = list[i];
                if (p && _mprisProp(p, "playbackState", -1) === MprisPlaybackState.Playing) return p;
            }
            return list[0] || null;
        } catch (e) {
            return null;
        }
    }

    readonly property bool hasPlayer: activePlayer !== null && activePlayer !== undefined
    readonly property bool isPlaying: hasPlayer && (_mprisProp(activePlayer, "playbackState", -1) === MprisPlaybackState.Playing)
    readonly property string musicStatusText: !hasPlayer ? "NO MEDIA" : (isPlaying ? "NOW PLAYING" : "PAUSED")
    readonly property string musicTrackTitle: hasPlayer
        ? String(_mprisProp(activePlayer, "trackTitle", "") || _mprisProp(activePlayer, "identity", "") || "Active Media")
        : ""
    readonly property string musicArtist: hasPlayer
        ? String(_mprisProp(activePlayer, "trackArtist", "") || _mprisProp(activePlayer, "identity", "") || "")
        : ""
    readonly property string musicAlbum: hasPlayer
        ? String(_mprisProp(activePlayer, "trackAlbum", "") || "")
        : ""
    readonly property string musicArtUrl: hasPlayer ? String(_mprisProp(activePlayer, "trackArtUrl", "") || "") : ""
    readonly property bool musicCanNext: hasPlayer ? Boolean(_mprisProp(activePlayer, "canGoNext", true)) : true
    readonly property bool musicCanPrev: hasPlayer ? Boolean(_mprisProp(activePlayer, "canGoPrevious", true)) : true
    readonly property string musicTitle: {
        if (!hasPlayer) return "Ready to play music";
        const t = String(_mprisProp(activePlayer, "trackTitle", "") || "");
        const a = String(_mprisProp(activePlayer, "trackArtist", "") || "");
        if (t && a) return t + " — " + a;
        return t || a || String(_mprisProp(activePlayer, "identity", "") || "Active Media");
    }
    readonly property string musicSub: hasPlayer
        ? String(_mprisProp(activePlayer, "identity", "") || "PipeWire Audio")
        : "PipeWire Audio"

    function toggleMediaPlay() {
        if (activePlayer) {
            activePlayer.togglePlaying();
        } else {
            Quickshell.execDetached(["playerctl", "play-pause"]);
        }
    }

    function mediaNext() {
        if (activePlayer && activePlayer.canGoNext) {
            activePlayer.next();
        } else {
            Quickshell.execDetached(["playerctl", "next"]);
        }
    }

    function mediaPrevious() {
        if (activePlayer && activePlayer.canGoPrevious) {
            activePlayer.previous();
        } else {
            Quickshell.execDetached(["playerctl", "previous"]);
        }
    }

    // === Local System Metrics (Tiered: One-shot Init + Lightweight Tray + On-Demand Live Tiles) ===
    property string ramUsedGb: "0.0 GB"
    property int ramPercent: 0
    property bool zramActive: true
    property int cpuPercent: 0
    property int cpuTempC: 42
    property int cpuFanRpm: 0
    property string uptimeText: "0m"
    property string kernelTag: "cachyos"
    property string schedBadge: "BORE/EEVDF"
    property bool wifiConnected: false
    property string wifiSsid: "Disconnected"
    property string diskFreeGb: "-- GB"
    property string diskSummary: "Loading SSD..."
    property int diskPercent: 0
    property string batteryPowerText: ""
    property string batteryWattText: ""
    property string batteryTimeText: ""

    property double _prevCpuTotal: 0
    property double _prevCpuIdle: 0

    // 1. One-shot static system info at startup
    Process {
        id: initProc
        running: true
        command: [
            "sh", "-c",
            "KERN=$(uname -r | cut -d- -f1-2); " +
            "ZRAM=$([ -e /sys/block/zram0/mm_stat ] && echo 1 || echo 0); " +
            "PROF=$(powerprofilesctl get 2>/dev/null || echo balanced); " +
            "B=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -n1); " +
            "THRESH=$([ -n \"$B\" ] && cat \"$B/charge_control_end_threshold\" 2>/dev/null || echo 100); " +
            "printf '%s|%s|%s|%s\n' \"$KERN\" \"$ZRAM\" \"$PROF\" \"$THRESH\""
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const parts = text.trim().split("|");
                if (parts.length >= 1 && parts[0].trim()) root.kernelTag = parts[0].trim();
                if (parts.length >= 2) root.zramActive = parts[1].trim() === "1";
                if (parts.length >= 3 && parts[2].trim()) root.powerProfile = parts[2].trim();
                if (parts.length >= 4 && parts[3].trim()) {
                    const th = parseInt(parts[3].trim(), 10);
                    if (!isNaN(th) && th > 0) root.chargeStopThreshold = th;
                }
            }
        }
    }

    // 2. Lightweight tray watcher (every 10s when unlocked; uses fast kernel netlink `iw` instead of Wi-Fi scan)
    Process {
        id: trayStatusProc
        command: [
            "sh", "-c",
            "B=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -n1); " +
            "BAT=$([ -n \"$B\" ] && cat \"$B/status\" 2>/dev/null || echo ''); " +
            "CAP=$([ -n \"$B\" ] && cat \"$B/capacity\" 2>/dev/null || echo ''); " +
            "WIF=$(for d in /sys/class/net/*/wireless; do [ -e \"$d\" ] || continue; n=$(basename \"$(dirname \"$d\")\"); [ \"$n\" = \"ap0\" ] && continue; printf '%s' \"$n\"; break; done); " +
            "LINK=$([ -n \"$WIF\" ] && iw dev \"$WIF\" link 2>/dev/null || true); " +
            "if printf '%s' \"$LINK\" | grep -q 'Connected to'; then " +
            "  WIFI=$(printf '%s\\n' \"$LINK\" | sed -n 's/^[[:space:]]*SSID: //p' | head -n1); " +
            "elif [ -z \"$LINK\" ]; then " +
            "  WIFI=$(nmcli -t -f active,ssid dev wifi 2>/dev/null | sed -n 's/^yes://p' | head -n1); " +
            "else WIFI=''; fi; " +
            "PROF=$(powerprofilesctl get 2>/dev/null || echo ''); " +
            "printf '%s|%s|%s|%s\n' \"$BAT\" \"$CAP\" \"$WIFI\" \"$PROF\""
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim();
                if (!line) return;
                const parts = line.split("|");
                if (parts.length >= 1) {
                    root.sysfsBatStatus = parts[0].trim();
                }
                if (parts.length >= 2 && parts[1].trim().length > 0) {
                    const cap = parseInt(parts[1].trim(), 10);
                    if (!isNaN(cap) && cap >= 0 && cap <= 100) {
                        root.sysfsBatCapacity = cap;
                    }
                }
                if (parts.length >= 3) {
                    const ssid = parts[2].trim();
                    root.wifiConnected = ssid.length > 0;
                    root.wifiSsid = ssid.length > 0 ? ssid : "Disconnected";
                }
                if (parts.length >= 4 && parts[3].trim()) {
                    root.powerProfile = parts[3].trim();
                }
                root.checkBatteryAndPowerTransition();
            }
        }
    }

    Timer {
        interval: 10000
        running: !ThemeState.screenLocked
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!trayStatusProc.running) trayStatusProc.running = true;
        }
    }

    // 3. Live Tile & Action Center metrics (runs ONLY while Start Screen, Desktop Homescreen, or Action Center is visible)
    function refreshStats() {
        if (!statsProc.running) statsProc.running = true;
    }

    Process {
        id: statsProc
        command: [
            "sh", "-c",
            "MEM=$(awk '/MemTotal:/{t=$2}/MemAvailable:/{a=$2}END{printf \"%d %d\",t,a}' /proc/meminfo); " +
            "CPU=$(awk '/^cpu /{idle=$5+$6; total=0; for(i=2;i<=NF;i++) total+=$i; printf \"%.0f %.0f\", total, idle}' /proc/stat); " +
            "TEMP=$(for h in /sys/class/hwmon/hwmon*; do n=$(cat \"$h/name\" 2>/dev/null); case \"$n\" in coretemp|k10temp|zenpower) [ -r \"$h/temp1_input\" ] && awk '{printf \"%.0f\", $1/1000}' \"$h/temp1_input\" && break;; esac; done); " +
            "[ -z \"$TEMP\" ] && TEMP=$(awk '{v=$1/1000; if(v>m)m=v}END{printf \"%.0f\", m}' /sys/class/thermal/thermal_zone*/temp 2>/dev/null || echo 0); " +
            "FAN=$(for h in /sys/class/hwmon/hwmon*; do [ \"$(cat \"$h/name\" 2>/dev/null)\" = \"thinkpad\" ] && [ -r \"$h/fan1_input\" ] && cat \"$h/fan1_input\" && break; done); " +
            "[ -z \"$FAN\" ] && FAN=$(for f in /sys/class/hwmon/hwmon*/fan1_input; do [ -r \"$f\" ] && v=$(cat \"$f\" 2>/dev/null) && [ \"${v:-0}\" -gt 0 ] 2>/dev/null && echo \"$v\" && break; done); " +
            "[ -z \"$FAN\" ] && FAN=0; " +
            "SCHED=$(cat /sys/kernel/sched_ext/state 2>/dev/null || echo disabled); " +
            "DISK=$(df -B1 / 2>/dev/null | awk 'NR==2{printf \"%s %s %s\", $2, $3, $4}'); " +
            "B=$(ls -d /sys/class/power_supply/BAT* 2>/dev/null | head -n1); " +
            "PWR=$([ -n \"$B\" ] && cat \"$B/power_now\" 2>/dev/null || echo 0); " +
            "ENOW=$([ -n \"$B\" ] && cat \"$B/energy_now\" 2>/dev/null || echo 0); " +
            "EFULL=$([ -n \"$B\" ] && cat \"$B/energy_full\" 2>/dev/null || echo 0); " +
            "BST=$([ -n \"$B\" ] && cat \"$B/status\" 2>/dev/null || echo ''); " +
            "UP=$(awk '{print int($1)}' /proc/uptime 2>/dev/null || echo 0); " +
            "printf '%s|%s|%s|%s|%s|%s %s %s %s|%s|%s\n' \"$MEM\" \"$CPU\" \"$TEMP\" \"$SCHED\" \"$DISK\" \"$PWR\" \"$ENOW\" \"$EFULL\" \"$BST\" \"$FAN\" \"$UP\""
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const line = text.trim();
                if (!line) return;
                const parts = line.split("|");
                if (parts.length < 5) return;

                // RAM
                const memParts = parts[0].trim().split(/\s+/);
                const memTotalKb = Number(memParts[0]) || 1;
                const memAvailKb = Number(memParts[1]) || 0;
                const memUsedKb = Math.max(0, memTotalKb - memAvailKb);
                root.ramUsedGb = (memUsedKb / 1048576.0).toFixed(1) + " GB";
                root.ramPercent = Math.round((memUsedKb / memTotalKb) * 100);

                // CPU delta
                const cpuParts = parts[1].trim().split(/\s+/);
                const total = Number(cpuParts[0]) || 0;
                const idle = Number(cpuParts[1]) || 0;
                if (root._prevCpuTotal > 0 && total > root._prevCpuTotal) {
                    const dt = total - root._prevCpuTotal;
                    const di = idle - root._prevCpuIdle;
                    root.cpuPercent = Math.max(0, Math.min(100, Math.round(((dt - di) / dt) * 100)));
                }
                root._prevCpuTotal = total;
                root._prevCpuIdle = idle;

                // Temp & Scheduler
                const tVal = parseInt(parts[2].trim(), 10);
                if (!isNaN(tVal) && tVal > 0) root.cpuTempC = tVal;
                root.schedBadge = (parts[3].trim() === "enabled") ? "SCHED-EXT" : "BORE/EEVDF";

                // SSD Storage (/)
                if (parts[4].trim().length > 0) {
                    const dParts = parts[4].trim().split(/\s+/);
                    const totalB = Number(dParts[0]) || 0;
                    const usedB = Number(dParts[1]) || 0;
                    const availB = Number(dParts[2]) || 0;
                    if (totalB > 0) {
                        const freeGb = Math.round(availB / 1073741824.0);
                        const usedGb = Math.round(usedB / 1073741824.0);
                        const totalGb = Math.round(totalB / 1073741824.0);
                        root.diskFreeGb = freeGb + " GB";
                        root.diskSummary = usedGb + " / " + totalGb + " GB used";
                        root.diskPercent = Math.max(0, Math.min(100, Math.round((usedB / totalB) * 100)));
                    }
                }

                // ThinkPad real-time power draw (Watts) & runtime estimate (Start Screen tile only)
                if (parts.length >= 6 && parts[5].trim().length > 0) {
                    const pParts = parts[5].trim().split(/\s+/);
                    const pwrUw = Number(pParts[0]) || 0;
                    const eNow = Number(pParts[1]) || 0;
                    const eFull = Number(pParts[2]) || 0;
                    const bst = pParts.slice(3).join(" ").trim();
                    const watts = pwrUw / 1000000.0;
                    function fmtHours(h) {
                        if (!isFinite(h) || h <= 0 || h > 48) return "";
                        const totalMin = Math.round(h * 60);
                        const hh = Math.floor(totalMin / 60);
                        const mm = totalMin % 60;
                        if (hh > 0) return "~" + hh + "h " + mm + "m";
                        return "~" + Math.max(1, mm) + "m";
                    }
                    if (bst === "Discharging" && watts >= 0.3) {
                        const rem = fmtHours(eNow / pwrUw);
                        root.batteryWattText = watts.toFixed(1) + "W";
                        root.batteryTimeText = rem || "Discharging";
                        root.batteryPowerText = watts.toFixed(1) + "W" + (rem ? ("  " + rem) : "");
                    } else if (bst === "Charging" && watts >= 0.3) {
                        const targetE = eFull * (root.chargeStopThreshold / 100.0);
                        const rem = targetE > eNow ? fmtHours((targetE - eNow) / pwrUw) : "";
                        root.batteryWattText = "+" + watts.toFixed(1) + "W";
                        root.batteryTimeText = rem || "Charging";
                        root.batteryPowerText = "+" + watts.toFixed(1) + "W" + (rem ? ("  " + rem) : "");
                    } else {
                        root.batteryWattText = root.batteryCare85 ? "85% cap" : "AC";
                        root.batteryTimeText = "On AC";
                        root.batteryPowerText = root.batteryCare85 ? "On AC  85% cap" : "On AC";
                    }
                }

                // ThinkPad Fan RPM (field 7)
                if (parts.length >= 7) {
                    const rpm = parseInt(parts[6].trim(), 10);
                    root.cpuFanRpm = (!isNaN(rpm) && rpm > 0) ? rpm : 0;
                }

                // System Uptime (field 8, seconds from /proc/uptime)
                if (parts.length >= 8) {
                    const secs = parseInt(parts[7].trim(), 10);
                    if (!isNaN(secs) && secs >= 0) {
                        const totalMin = Math.floor(secs / 60);
                        const days = Math.floor(totalMin / 1440);
                        const hrs = Math.floor((totalMin % 1440) / 60);
                        const mins = totalMin % 60;
                        if (days > 0) {
                            root.uptimeText = days + "d " + hrs + "h";
                        } else if (hrs > 0) {
                            root.uptimeText = hrs + "h " + mins + "m";
                        } else {
                            root.uptimeText = Math.max(1, mins) + "m";
                        }
                    }
                }
            }
        }
    }

    // === Smart Keep Awake / Caffeine (Manual Toggle + Auto during Recording / Remote / Camera / Game / Presentation Mode) ===
    property bool keepAwake: false
    property bool manualKeepAwake: false
    readonly property bool autoKeepAwake: ThemeState.isRecording || ThemeState.remoteScreenActive || ThemeState.cameraLiveActive || ThemeState.gameModeActive || ThemeState.presentationModeActive
    readonly property string autoKeepAwakeReason: ThemeState.presentationModeActive
        ? "Pres"
        : (ThemeState.gameModeActive
            ? "Game"
            : (ThemeState.isRecording
                ? "Rec"
                : (ThemeState.remoteScreenActive
                    ? "Remote"
                    : (ThemeState.cameraLiveActive ? "Cam" : ""))))
    readonly property bool keepAwakeEffective: manualKeepAwake || autoKeepAwake
    readonly property string keepAwakeScript: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/keep-awake.sh"

    Connections {
        target: ThemeState
        function onIsRecordingChanged() { root.syncAutoKeepAwake(); }
        function onRemoteScreenActiveChanged() { root.syncAutoKeepAwake(); }
        function onCameraLiveActiveChanged() { root.syncAutoKeepAwake(); }
        function onGameModeActiveChanged() { root.syncAutoKeepAwake(); }
        function onPresentationModeActiveChanged() { root.syncAutoKeepAwake(); }
    }

    function syncAutoKeepAwake() {
        const wantOn = manualKeepAwake || autoKeepAwake;
        if (wantOn === keepAwake) return;
        keepAwakeProc.running = false;
        keepAwakeProc.showNotice = false;
        keepAwakeProc.syncFromStatus = false;
        keepAwakeProc.command = [keepAwakeScript, wantOn ? "on" : "off"];
        keepAwakeProc.running = true;
    }

    function refreshKeepAwake() {
        if (keepAwakeProc.running) return;
        keepAwakeProc.showNotice = false;
        keepAwakeProc.syncFromStatus = true;
        keepAwakeProc.command = [keepAwakeScript, "status"];
        keepAwakeProc.running = true;
    }

    function toggleKeepAwake() {
        if (manualKeepAwake) {
            manualKeepAwake = false;
            if (autoKeepAwake) {
                ThemeState.showToast("Keep awake: Auto");
                return;
            }
            keepAwakeProc.running = false;
            keepAwakeProc.showNotice = true;
            keepAwakeProc.syncFromStatus = false;
            keepAwakeProc.command = [keepAwakeScript, "off"];
            keepAwakeProc.running = true;
        } else {
            manualKeepAwake = true;
            keepAwakeProc.running = false;
            keepAwakeProc.showNotice = true;
            keepAwakeProc.syncFromStatus = false;
            keepAwakeProc.command = [keepAwakeScript, "on"];
            keepAwakeProc.running = true;
        }
    }

    Process {
        id: keepAwakeProc
        property bool showNotice: false
        property bool syncFromStatus: false
        stdout: StdioCollector {
            onStreamFinished: {
                const st = text.trim();
                const isOn = (st === "on");
                root.keepAwake = isOn;
                if (keepAwakeProc.syncFromStatus && !root.autoKeepAwake) {
                    root.manualKeepAwake = isOn;
                }
                if (keepAwakeProc.showNotice) {
                    ThemeState.showToast(isOn ? "Keep awake ON" : "Keep awake OFF");
                }
            }
        }
    }

    Timer {
        interval: 3000
        running: (ThemeState.overlayOpen || ThemeState.desktopHomeEnabled || ThemeState.actionCenterOpen) && !ThemeState.screenLocked
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            if (!statsProc.running) statsProc.running = true;
        }
    }

    // === Live Mic/Camera Privacy Watcher + Removable USB Safe Eject ===
    property bool micInUse: false
    property bool micSourceMuted: false
    property var micApps: []
    property bool camInUse: false
    property var camApps: []
    property var usbDrives: []
    property bool usbBusy: false
    readonly property string hwWatchBin: ThemeState.metroCoreBin

    function formatBytes(b, zeroLabel) {
        const n = Number(b) || 0;
        if (zeroLabel && n <= 0) return zeroLabel;
        if (n < 1024) return zeroLabel ? Math.max(1, Math.round(n / 1024)) + " KB" : n + " B";
        if (n < 1024 * 1024) return zeroLabel ? Math.max(1, Math.round(n / 1024)) + " KB" : (n / 1024).toFixed(1) + " KB";
        if (n < 1024 * 1024 * 1024) return (n / (1024 * 1024)).toFixed(1) + " MB";
        return (n / (1024 * 1024 * 1024)).toFixed(2) + " GB";
    }

    function refreshHardwarePrivacy() {
        if (!hwWatchProc.running) hwWatchProc.running = true;
    }

    function toggleMicPrivacyMute() {
        if (micMuteProc.running) return;
        micMuteProc.running = true;
    }

    function openUsbDrive(dev) {
        if (!dev || usbActionProc.running) return;
        usbBusy = true;
        usbActionProc.outJson = "";
        usbActionProc.streamDone = false;
        usbActionProc.exitDone = false;
        usbActionProc.command = [root.hwWatchBin, "hw-watch", "usb-open", dev];
        usbActionProc.running = true;
    }

    function ejectUsbDrive(dev, label) {
        if (!dev || usbActionProc.running) return;
        usbBusy = true;
        ThemeState.showToast("Ejecting " + (label || "USB") + "...");
        usbActionProc.outJson = "";
        usbActionProc.streamDone = false;
        usbActionProc.exitDone = false;
        usbActionProc.command = [root.hwWatchBin, "hw-watch", "usb-eject", dev];
        usbActionProc.running = true;
    }

    Process {
        id: hwWatchProc
        command: [root.hwWatchBin, "hw-watch", "status"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    root.micInUse = !!parsed.micActive;
                    root.micSourceMuted = !!parsed.micMuted;
                    root.micApps = Array.isArray(parsed.micApps) ? parsed.micApps : [];
                    root.camInUse = !!parsed.camActive;
                    root.camApps = Array.isArray(parsed.camApps) ? parsed.camApps : [];
                    root.usbDrives = Array.isArray(parsed.usbDrives) ? parsed.usbDrives : [];
                } catch (e) {}
            }
        }
    }

    Process {
        id: micMuteProc
        command: [root.hwWatchBin, "hw-watch", "toggle-mic"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "{}");
                    if (typeof parsed.micMuted === "boolean") {
                        root.micSourceMuted = parsed.micMuted;
                        ThemeState.showOsdIcon(parsed.micMuted ? "mic-mute" : "mic-on", parsed.micMuted);
                    }
                } catch (e) {}
                root.refreshHardwarePrivacy();
            }
        }
    }

    Process {
        id: usbActionProc
        property string outJson: ""
        property bool streamDone: false
        property bool exitDone: false

        function finalizeIfReady() {
            if (!streamDone || !exitDone) return;
            streamDone = false;
            exitDone = false;
            root.usbBusy = false;
            try {
                const parsed = JSON.parse(usbActionProc.outJson || "{}");
                if (parsed && parsed.message) {
                    ThemeState.showToast(String(parsed.message));
                }
            } catch (e) {}
            usbActionProc.outJson = "";
            root.refreshHardwarePrivacy();
        }

        stdout: StdioCollector {
            onStreamFinished: {
                usbActionProc.outJson = (text || "").trim();
                usbActionProc.streamDone = true;
                usbActionProc.finalizeIfReady();
            }
        }
        onExited: function() {
            usbActionProc.exitDone = true;
            usbActionProc.finalizeIfReady();
        }
    }

    Timer {
        interval: 3500
        running: !ThemeState.screenLocked
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refreshHardwarePrivacy()
    }
}
