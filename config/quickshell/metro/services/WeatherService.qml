pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    property string tempText: "--°"
    property string conditionText: "Loading weather..."
    property string cityText: "Jakarta"
    property int wmoCode: 2
    property bool isDay: true
    property var forecast: [
        { day: "Tomorrow", temp: "--°" },
        { day: "+2 Days",  temp: "--°" },
        { day: "+3 Days",  temp: "--°" }
    ]

    readonly property string scriptPath: Quickshell.env("HOME") + "/.config/quickshell/metro/scripts/weather.py"
    property bool _initialDone: false
    property bool _pendingRefresh: false

    Process {
        id: weatherProc
        command: ["python3", root.scriptPath, ThemeState.weatherCity]
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = text.trim();
                if (!raw) {
                    if (root.tempText === "--°") root.conditionText = "Offline";
                    return;
                }
                try {
                    const data = JSON.parse(raw);
                    if (!data.ok) {
                        if (root.tempText === "--°") root.conditionText = "Offline";
                        return;
                    }
                    if (data.temp) root.tempText = data.temp;
                    if (data.condition) root.conditionText = data.condition;
                    if (data.city) root.cityText = data.city;
                    if (typeof data.wmoCode === "number") root.wmoCode = data.wmoCode;
                    if (typeof data.isDay === "boolean") root.isDay = data.isDay;
                    if (Array.isArray(data.forecast) && data.forecast.length >= 3) {
                        root.forecast = data.forecast;
                    }
                } catch (e) {
                    if (root.tempText === "--°") root.conditionText = "Offline";
                }
            }
        }
        onExited: {
            if (root._pendingRefresh) {
                root._pendingRefresh = false;
                weatherProc.command = ["python3", root.scriptPath, ThemeState.weatherCity];
                weatherProc.running = true;
            }
        }
    }

    function refresh() {
        if (weatherProc.running) {
            _pendingRefresh = true;
            weatherProc.running = false;
        } else {
            weatherProc.command = ["python3", root.scriptPath, ThemeState.weatherCity];
            weatherProc.running = true;
        }
    }

    function _triggerInitialFetch() {
        if (_initialDone) return;
        _initialDone = true;
        refresh();
    }

    Timer {
        id: initFallbackTimer
        interval: 400
        running: true
        repeat: false
        onTriggered: root._triggerInitialFetch()
    }

    Connections {
        target: ThemeState
        function onStateLoadedChanged() {
            if (ThemeState.stateLoaded) {
                initFallbackTimer.stop();
                root._triggerInitialFetch();
            }
        }
        function onWeatherCityChanged() {
            if (!root._initialDone) return;
            root.refresh();
        }
    }

    Timer {
        interval: 1800000 // 30 minutes
        running: true
        repeat: true
        triggeredOnStart: false
        onTriggered: root.refresh()
    }
}
