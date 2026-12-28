import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import "../services"

Rectangle {
    id: root

    property bool isOverlay: false
    property var spectrumBars: [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]
    property var wallpaperGallery: []
    property int selectedRowIndex: -1

    Process {
        id: wallListProc
        command: [ThemeState.metroCoreBin, "wallpaper-helper", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim() || "[]");
                    if (Array.isArray(parsed)) root.wallpaperGallery = parsed;
                } catch (e) {}
            }
        }
    }

    function refreshWallpapers() {
        if (!wallListProc.running) wallListProc.running = true;
    }

    Connections {
        target: ThemeState
        function onActiveTabChanged() {
            if (ThemeState.activeTab === "system" && root.visible) {
                root.refreshWallpapers();
                if (root.isOverlay && ThemeState.overlayOpen) {
                    root.forceActiveFocus();
                }
            }
        }
        function onOverlayOpenChanged() {
            if (ThemeState.overlayOpen && ThemeState.activeTab === "system") {
                root.refreshWallpapers();
            }
        }
    }

    color: ThemeState.bg
    radius: 0
    focus: true

    // Real-time PipeWire Audio Spectrum (hanya aktif saat Start Screen terbuka & musik diputar -> 0% CPU saat tutup)
    Process {
        id: spectrumProc
        command: [ThemeState.metroCoreBin, "audio-spectrum"]
        running: root.visible && ThemeState.overlayOpen && ThemeState.activeTab === "start" && SystemState.isPlaying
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
                root.spectrumBars = vals;
            }
        }
        onRunningChanged: {
            if (!running) {
                root.spectrumBars = [0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0];
            }
        }
    }


    // === Instant Search Calculator & Unit Converter (Pure JS, 0 MB RAM) ===
    readonly property var calcResult: evaluateCalc(ThemeState.searchQuery)

    // Instant Search Translate (`tr: text`, `tr:en text`, `tr:id text`)
    readonly property var trQuerySpec: {
        const raw = (ThemeState.searchQuery || "").trim();
        const mLang = /^tr:([a-zA-Z-]{2,5})\s+(.+)$/.exec(raw);
        if (mLang) return { to: mLang[1].toLowerCase(), text: mLang[2].trim() };
        const mPlain = /^tr:\s*(.+)$/.exec(raw);
        if (mPlain) return { to: "auto", text: mPlain[1].trim() };
        return null;
    }
    property bool trLoading: false
    property string trResultText: ""
    property string trLangLabel: ""
    property string trErrorText: ""
    property string _trPendingStdin: ""

    onTrQuerySpecChanged: {
        if (!trQuerySpec || trQuerySpec.text.length < 2) {
            trDebounce.stop();
            trLoading = false;
            trResultText = "";
            trLangLabel = "";
            trErrorText = "";
            return;
        }
        trLoading = true;
        trErrorText = "";
        trDebounce.restart();
    }

    Timer {
        id: trDebounce
        interval: 380
        repeat: false
        onTriggered: {
            if (!root.trQuerySpec || root.trQuerySpec.text.length < 2) return;
            root._trPendingStdin = root.trQuerySpec.text;
            trSearchProc.running = false;
            trSearchProc.command = [ThemeState.metroCoreBin, "translate", "--to", root.trQuerySpec.to || "auto"];
            trSearchProc.running = true;
        }
    }

    Process {
        id: trSearchProc
        stdinEnabled: true
        onStarted: {
            trSearchProc.write(root._trPendingStdin);
            trSearchProc.stdinEnabled = false;
            trSearchProc.stdinEnabled = true;
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.trLoading = false;
                try {
                    const res = JSON.parse(text.trim() || "{}");
                    if (res.ok && res.translated) {
                        root.trResultText = String(res.translated);
                        root.trLangLabel = String(res.srcLang || "auto").toUpperCase() + " → " + String(res.targetLang || "").toUpperCase();
                        root.trErrorText = "";
                    } else {
                        root.trResultText = "";
                        root.trErrorText = String(res.error || "Translate failed");
                    }
                } catch (e) {
                    root.trErrorText = "Translate failed";
                }
            }
        }
    }

    function copyTranslateResult() {
        if (!trResultText) return;
        Quickshell.execDetached(["sh", "-c", "printf '%s' \"$1\" | wl-copy", "sh", trResultText]);
        ThemeState.showToast("Translation copied");
        if (root.isOverlay) ThemeState.closeStart();
    }

    function formatCalcNumber(num) {
        if (!isFinite(num)) return "";
        const rounded = Math.abs(num) < 1e-12 ? 0 : Number(num.toPrecision(12));
        if (Math.abs(rounded) >= 1e12 || (Math.abs(rounded) > 0 && Math.abs(rounded) < 1e-6)) {
            return rounded.toExponential(6).replace(/\.?0+e/, "e");
        }
        const s = String(rounded);
        const parts = s.split(".");
        parts[0] = parts[0].replace(/\B(?=(\d{3})+(?!\d))/g, ",");
        return parts.join(".");
    }

    function rawCalcNumber(num) {
        if (!isFinite(num)) return "";
        const rounded = Math.abs(num) < 1e-12 ? 0 : Number(num.toPrecision(12));
        return String(rounded);
    }

    function evalSafeExpr(exprStr) {
        const tokens = [];
        let i = 0;
        const s = exprStr;
        while (i < s.length) {
            const ch = s[i];
            if (/\s/.test(ch)) { i++; continue; }
            if (/[0-9.]/.test(ch)) {
                let start = i;
                let dot = 0;
                while (i < s.length && /[0-9.]/.test(s[i])) {
                    if (s[i] === ".") dot++;
                    if (dot > 1) return null;
                    i++;
                }
                const val = Number(s.slice(start, i));
                if (isNaN(val)) return null;
                tokens.push({ t: "num", v: val });
                continue;
            }
            if (/[a-zA-Z]/.test(ch)) {
                let start = i;
                while (i < s.length && /[a-zA-Z]/.test(s[i])) i++;
                const id = s.slice(start, i).toLowerCase();
                if (id === "pi") {
                    tokens.push({ t: "num", v: Math.PI });
                } else if (id === "e") {
                    tokens.push({ t: "num", v: Math.E });
                } else if (id === "sqrt" || id === "abs" || id === "round" || id === "floor" || id === "ceil" || id === "sin" || id === "cos" || id === "tan" || id === "log") {
                    tokens.push({ t: "fn", v: id });
                } else {
                    return null;
                }
                continue;
            }
            if ("+-*/^()%".indexOf(ch) >= 0) {
                tokens.push({ t: "op", v: ch });
                i++;
                continue;
            }
            return null;
        }
        if (tokens.length === 0) return null;

        let pos = 0;
        function peek() { return pos < tokens.length ? tokens[pos] : null; }
        function consume() { return tokens[pos++]; }

        function parseExpr() {
            let left = parseTerm();
            if (left === null) return null;
            while (peek() && peek().t === "op" && (peek().v === "+" || peek().v === "-")) {
                const op = consume().v;
                // Handle A + B% or A - B%
                const savePos = pos;
                let right = parseTerm();
                if (right === null) return null;
                if (peek() && peek().t === "op" && peek().v === "%") {
                    consume();
                    right = left * (right / 100.0);
                }
                left = (op === "+") ? (left + right) : (left - right);
            }
            return left;
        }

        function parseTerm() {
            let left = parsePower();
            if (left === null) return null;
            while (peek() && peek().t === "op" && (peek().v === "*" || peek().v === "/")) {
                const op = consume().v;
                const right = parsePower();
                if (right === null) return null;
                if (op === "/") {
                    if (right === 0) return null;
                    left = left / right;
                } else {
                    left = left * right;
                }
            }
            return left;
        }

        function parsePower() {
            let base = parseUnary();
            if (base === null) return null;
            if (peek() && peek().t === "op" && peek().v === "^") {
                consume();
                const exp = parsePower();
                if (exp === null) return null;
                base = Math.pow(base, exp);
            }
            return base;
        }

        function parseUnary() {
            if (peek() && peek().t === "op" && (peek().v === "+" || peek().v === "-")) {
                const op = consume().v;
                const v = parseUnary();
                if (v === null) return null;
                return op === "-" ? -v : v;
            }
            return parsePostfix();
        }

        function parsePostfix() {
            let v = parsePrimary();
            if (v === null) return null;
            while (peek() && peek().t === "op" && peek().v === "%") {
                // Let parent +/- handle trailing % on right-hand side only when preceded by +/-? No, wait:
                // Peek won't be reached if we only consume % when not top-level rhs of +/-,
                // actually simpler: handle A +/- B% BEFORE calling parseExpr!
                consume();
                v = v / 100.0;
            }
            return v;
        }

        function parsePrimary() {
            const tk = peek();
            if (!tk) return null;
            if (tk.t === "num") {
                consume();
                return tk.v;
            }
            if (tk.t === "fn") {
                const fn = consume().v;
                if (!peek() || peek().t !== "op" || peek().v !== "(") return null;
                consume();
                const arg = parseExpr();
                if (arg === null || !peek() || peek().t !== "op" || peek().v !== ")") return null;
                consume();
                if (fn === "sqrt") return arg < 0 ? null : Math.sqrt(arg);
                if (fn === "abs") return Math.abs(arg);
                if (fn === "round") return Math.round(arg);
                if (fn === "floor") return Math.floor(arg);
                if (fn === "ceil") return Math.ceil(arg);
                if (fn === "sin") return Math.sin(arg);
                if (fn === "cos") return Math.cos(arg);
                if (fn === "tan") return Math.tan(arg);
                if (fn === "log") return arg <= 0 ? null : Math.log10(arg);
                return null;
            }
            if (tk.t === "op" && tk.v === "(") {
                consume();
                const v = parseExpr();
                if (v === null || !peek() || peek().t !== "op" || peek().v !== ")") return null;
                consume();
                return v;
            }
            return null;
        }

        const res = parseExpr();
        if (res === null || pos !== tokens.length || !isFinite(res)) return null;
        return res;
    }

    function evaluateCalc(rawQuery) {
        const q0 = (rawQuery || "").trim();
        if (q0.length < 2) return null;

        let q = q0.startsWith("=") ? q0.slice(1).trim() : q0;
        if (!q || !/[0-9a-fA-F]/.test(q)) return null;

        // 0. Number Base Conversion: "0xff to dec", "255 to hex", "42 to bin", "0b10110 to dec"
        const baseMatch = q.match(/^(0x[0-9a-fA-F]+|0b[01]+|0o[0-7]+|\d+)\s+(?:to|in|->)\s+(hex|dec|bin|oct)$/i);
        if (baseMatch) {
            const rawNum = baseMatch[1].toLowerCase();
            const target = baseMatch[2].toLowerCase();
            let n = NaN;
            if (rawNum.startsWith("0x")) n = parseInt(rawNum.slice(2), 16);
            else if (rawNum.startsWith("0b")) n = parseInt(rawNum.slice(2), 2);
            else if (rawNum.startsWith("0o")) n = parseInt(rawNum.slice(2), 8);
            else n = parseInt(rawNum, 10);
            if (isFinite(n) && !isNaN(n)) {
                let outStr = "";
                if (target === "hex") outStr = "0x" + n.toString(16).toUpperCase();
                else if (target === "bin") outStr = "0b" + n.toString(2);
                else if (target === "oct") outStr = "0o" + n.toString(8);
                else outStr = String(n);
                return { expr: q0, display: outStr, copyText: outStr };
            }
        }

        if (!/[0-9]/.test(q)) return null;

        // 1. Unit Conversion: "<num> <unit> to/in <unit>"
        const unitMatch = q.match(/^(-?\d+(?:\.\d+)?)\s*([a-zA-Z/]+)\s+(?:to|in|->)\s+([a-zA-Z/]+)$/i);
        if (unitMatch) {
            const val = Number(unitMatch[1]);
            const rawU1 = unitMatch[2].toLowerCase();
            const rawU2 = unitMatch[3].toLowerCase();
            const alias = {
                celcius: "c", celsius: "c", fahrenheit: "f", kelvin: "k",
                meter: "m", kilometer: "km", centimeter: "cm", millimeter: "mm",
                gram: "g", kilogram: "kg",
                liter: "l", litre: "l",
                detik: "s", menit: "min", jam: "hr", hari: "day",
                "km/h": "kmh", kph: "kmh", "m/s": "ms", knots: "kn", knot: "kn"
            };
            const u1 = alias[rawU1] || rawU1;
            const u2 = alias[rawU2] || rawU2;
            if (!isNaN(val)) {
                // Temperature
                if ((u1 === "c" || u1 === "f" || u1 === "k") && (u2 === "c" || u2 === "f" || u2 === "k")) {
                    let c = u1 === "c" ? val : (u1 === "f" ? (val - 32) * 5 / 9 : val - 273.15);
                    let out = u2 === "c" ? c : (u2 === "f" ? (c * 9 / 5 + 32) : (c + 273.15));
                    const sym = u2 === "k" ? "K" : ("°" + u2.toUpperCase());
                    return {
                        expr: q0,
                        display: formatCalcNumber(out) + " " + sym,
                        copyText: rawCalcNumber(out)
                    };
                }
                const groups = [
                    { mm: 0.001, cm: 0.01, m: 1, km: 1000, in: 0.0254, inch: 0.0254, ft: 0.3048, yd: 0.9144, mi: 1609.344 },
                    { mg: 0.001, g: 1, kg: 1000, oz: 28.349523125, lb: 453.59237, lbs: 453.59237 },
                    { ml: 0.001, l: 1, cup: 0.236588, pt: 0.473176, qt: 0.946353, gal: 3.785411784 },
                    { ms: 1, kmh: 1 / 3.6, mph: 0.44704, kn: 0.514444 },
                    { b: 1, kb: 1024, mb: 1048576, gb: 1073741824, tb: 1099511627776 },
                    { s: 1, sec: 1, min: 60, h: 3600, hr: 3600, d: 86400, day: 86400 }
                ];
                for (let g = 0; g < groups.length; g++) {
                    const tbl = groups[g];
                    if (tbl[u1] !== undefined && tbl[u2] !== undefined) {
                        const out = (val * tbl[u1]) / tbl[u2];
                        return {
                            expr: q0,
                            display: formatCalcNumber(out) + " " + rawU2.toUpperCase(),
                            copyText: rawCalcNumber(out)
                        };
                    }
                }
            }
        }

        // 2. Natural percentage: "15% of 480000" or "480000 + 11%" or "480000 - 20%"
        const pctOf = q.match(/^(-?\d+(?:\.\d+)?)\s*%\s*of\s*(-?\d+(?:\.\d+)?)$/i);
        if (pctOf) {
            const out = (Number(pctOf[1]) / 100.0) * Number(pctOf[2]);
            if (isFinite(out)) {
                return { expr: q0, display: formatCalcNumber(out), copyText: rawCalcNumber(out) };
            }
        }
        const pctAddSub = q.match(/^(-?\d+(?:\.\d+)?)\s*([+-])\s*(\d+(?:\.\d+)?)\s*%$/);
        if (pctAddSub) {
            const base = Number(pctAddSub[1]);
            const pct = Number(pctAddSub[3]);
            const out = pctAddSub[2] === "+" ? (base * (1 + pct / 100.0)) : (base * (1 - pct / 100.0));
            if (isFinite(out)) {
                return { expr: q0, display: formatCalcNumber(out), copyText: rawCalcNumber(out) };
            }
        }

        // 3. Standard arithmetic (must contain an operator or function so plain app searches like "7zip" are ignored)
        const normalized = q.replace(/(\d)\s*[x×]\s*(\d)/gi, "$1*$2").replace(/÷/g, "/");
        const hasOp = /[+\-*/^%()]/.test(normalized) || /^(sqrt|abs|round|floor|ceil|sin|cos|tan|log)\s*\(/i.test(normalized);
        if (!hasOp) return null;

        const val = evalSafeExpr(normalized);
        if (val === null) return null;
        return {
            expr: q0,
            display: formatCalcNumber(val),
            copyText: rawCalcNumber(val)
        };
    }

    function copyCalcResult() {
        if (!calcResult) return;
        const val = calcResult.copyText;
        Quickshell.execDetached(["wl-copy", "--", val]);
        ThemeState.showToast("Copied " + calcResult.display);
        ThemeState.closeStart();
    }

    // === Daftar Aplikasi A-Z + Top Apps untuk Full-Page Metro Grid (lazy: 0 work saat Search tertutup!) ===
    readonly property var searchModel: {
        if (!ThemeState.searchOpen) {
            return { groups: [], flat: [], bestIndex: -1, count: 0 };
        }
        const rawEntries = DesktopEntries.applications.values;
        const q = ThemeState.searchQuery.trim().toLowerCase();
        const filtered = [];

        if (rawEntries) {
            for (let i = 0; i < rawEntries.length; i++) {
                const e = rawEntries[i];
                if (!e || e.noDisplay || !e.name) continue;
                const nameLower = e.name.toLowerCase();
                if (q.length > 0 && !nameLower.includes(q)) continue;
                filtered.push(e);
            }
        }

        const groups = [];
        const flat = [];

        if (q.length === 0) {
            const used = [];
            for (let i = 0; i < filtered.length; i++) {
                const u = ThemeState.getAppUsage(filtered[i]);
                if (u > 0) used.push({ entry: filtered[i], count: u });
            }
            used.sort(function(a, b) {
                if (a.count !== b.count) return b.count - a.count;
                return a.entry.name.toLowerCase().localeCompare(b.entry.name.toLowerCase());
            });
            if (used.length > 0) {
                const limit = Math.min(6, used.length);
                const gIdx = groups.length;
                const items = [];
                for (let i = 0; i < limit; i++) {
                    const fi = flat.length;
                    flat.push({ entry: used[i].entry, groupIdx: gIdx, indexInGroup: i });
                    items.push({ entry: used[i].entry, flatIndex: fi });
                }
                groups.push({ letter: "★", items: items });
            }
        }

        filtered.sort(function(a, b) {
            return a.name.toLowerCase().localeCompare(b.name.toLowerCase());
        });

        let curLetter = "";
        let curGroup = null;
        for (let i = 0; i < filtered.length; i++) {
            const e = filtered[i];
            const first = e.name.trim().charAt(0).toLowerCase();
            const letter = /^[a-z]$/.test(first) ? first : "#";
            if (letter !== curLetter) {
                curLetter = letter;
                curGroup = { letter: letter, items: [] };
                groups.push(curGroup);
            }
            const gIdx = groups.length - 1;
            const fi = flat.length;
            const inG = curGroup.items.length;
            flat.push({ entry: e, groupIdx: gIdx, indexInGroup: inG });
            curGroup.items.push({ entry: e, flatIndex: fi });
        }

        let bestIndex = flat.length > 0 ? 0 : -1;
        if (q.length > 0 && flat.length > 0) {
            let bestTier = 99;
            let bestUsage = -1;
            for (let i = 0; i < flat.length; i++) {
                const e = flat[i].entry;
                const n = e.name.toLowerCase();
                let tier = 3;
                if (n === q) tier = 0;
                else if (n.startsWith(q)) tier = 1;
                else if (n.includes(" " + q) || n.includes("-" + q)) tier = 2;
                const u = ThemeState.getAppUsage(e);
                if (tier < bestTier || (tier === bestTier && u > bestUsage)) {
                    bestTier = tier;
                    bestUsage = u;
                    bestIndex = i;
                }
            }
        }

        return { groups: groups, flat: flat, bestIndex: bestIndex, count: filtered.length };
    }

    function ensureSelectedTileVisible(idx) {
        if (!appGridFlick || idx < 0 || idx >= searchModel.flat.length) return;
        const info = searchModel.flat[idx];
        const cols = appGridFlick.cols;
        let yTop = 0;
        for (let g = 0; g < info.groupIdx; g++) {
            const rowsInG = Math.ceil(searchModel.groups[g].items.length / cols);
            yTop += 36 + 10 + rowsInG * 124 + Math.max(0, rowsInG - 1) * 12 + 22;
        }
        const r = Math.floor(info.indexInGroup / cols);
        const tileTop = yTop + (r === 0 ? 0 : (36 + 10 + r * 136));
        const tileBot = yTop + 36 + 10 + r * 136 + 124;
        if (tileTop < appGridFlick.contentY) {
            appGridFlick.contentY = Math.max(0, tileTop);
        } else if (tileBot > appGridFlick.contentY + appGridFlick.height) {
            const maxY = Math.max(0, appGridFlick.contentHeight - appGridFlick.height);
            appGridFlick.contentY = Math.min(maxY, tileBot - appGridFlick.height + 12);
        }
    }

    function moveSearchSelection(step) {
        const total = searchModel.flat.length;
        if (total === 0) {
            selectedRowIndex = -1;
            return;
        }
        let idx = selectedRowIndex;
        if (idx < 0 || idx >= total) {
            idx = 0;
        } else {
            idx = Math.max(0, Math.min(total - 1, idx + step));
        }
        selectedRowIndex = idx;
        ensureSelectedTileVisible(idx);
    }

    function moveSearchVertical(dir) {
        const flat = searchModel.flat;
        const groups = searchModel.groups;
        if (flat.length === 0) {
            selectedRowIndex = -1;
            return;
        }
        const cols = appGridFlick ? appGridFlick.cols : 4;
        if (selectedRowIndex < 0 || selectedRowIndex >= flat.length) {
            selectedRowIndex = 0;
            ensureSelectedTileVisible(0);
            return;
        }
        const cur = flat[selectedRowIndex];
        const g = groups[cur.groupIdx];
        const col = cur.indexInGroup % cols;
        const row = Math.floor(cur.indexInGroup / cols);
        const totalRows = Math.ceil(g.items.length / cols);

        let nextIdx = selectedRowIndex;
        if (dir > 0) {
            if (row + 1 < totalRows) {
                const targetInG = Math.min(g.items.length - 1, (row + 1) * cols + col);
                nextIdx = g.items[targetInG].flatIndex;
            } else if (cur.groupIdx + 1 < groups.length) {
                const ng = groups[cur.groupIdx + 1];
                const targetInG = Math.min(ng.items.length - 1, col);
                nextIdx = ng.items[targetInG].flatIndex;
            }
        } else {
            if (row - 1 >= 0) {
                const targetInG = (row - 1) * cols + col;
                nextIdx = g.items[targetInG].flatIndex;
            } else if (cur.groupIdx - 1 >= 0) {
                const pg = groups[cur.groupIdx - 1];
                const pgRows = Math.ceil(pg.items.length / cols);
                const lastRowStart = (pgRows - 1) * cols;
                const targetInG = Math.min(pg.items.length - 1, lastRowStart + col);
                nextIdx = pg.items[targetInG].flatIndex;
            }
        }
        selectedRowIndex = nextIdx;
        ensureSelectedTileVisible(nextIdx);
    }

    onSearchModelChanged: {
        selectedRowIndex = searchModel.bestIndex;
        if (appGridFlick) {
            if (selectedRowIndex <= 0) appGridFlick.contentY = 0;
            else ensureSelectedTileVisible(selectedRowIndex);
        }
    }

    function launchSelectedOrFirst() {
        const flat = searchModel.flat;
        if (trQuerySpec !== null && trResultText.length > 0 && flat.length === 0) {
            copyTranslateResult();
            return;
        }
        if (calcResult !== null && flat.length === 0) {
            copyCalcResult();
            return;
        }
        if (selectedRowIndex >= 0 && selectedRowIndex < flat.length) {
            ThemeState.launchEntry(flat[selectedRowIndex].entry);
            return;
        }
        if (flat.length > 0) {
            ThemeState.launchEntry(flat[0].entry);
        } else if (calcResult !== null) {
            copyCalcResult();
        }
    }

    function focusSearchWith(initialChar) {
        ThemeState.activeTab = "start";
        ThemeState.searchOpen = true;
        if (initialChar !== undefined && initialChar !== "") {
            ThemeState.searchQuery = initialChar;
        }
        searchInput.forceActiveFocus();
        searchInput.cursorPosition = searchInput.text.length;
    }

    function closeSearchBox() {
        ThemeState.searchQuery = "";
        ThemeState.searchOpen = false;
        root.forceActiveFocus();
    }

    Connections {
        target: ThemeState
        function onSearchOpenChanged() {
            if (ThemeState.searchOpen && root.visible) {
                searchInput.forceActiveFocus();
                searchInput.cursorPosition = searchInput.text.length;
            }
        }
        function onOverlayOpenChanged() {
            if (root.isOverlay && ThemeState.overlayOpen) {
                if (ThemeState.searchOpen) {
                    searchInput.forceActiveFocus();
                    searchInput.cursorPosition = searchInput.text.length;
                } else {
                    root.forceActiveFocus();
                }
            }
        }
    }

    Timer {
        id: startupFocusTimer
        interval: 100
        running: root.isOverlay && ThemeState.overlayOpen
        repeat: false
        onTriggered: {
            if (root.isOverlay && ThemeState.overlayOpen && !ThemeState.searchOpen) {
                root.forceActiveFocus();
            }
        }
    }

    Component.onCompleted: {
        if (root.isOverlay && ThemeState.overlayOpen) {
            root.forceActiveFocus();
        }
    }

    // === Global Keyboard Handling (Type-to-Search, Ctrl+K, Esc) ===
    Keys.onPressed: function(event) {
        if (ThemeState.editingTileSlot.length > 0) {
            if (event.key === Qt.Key_Escape) {
                event.accepted = true;
                ThemeState.closeTileEditor();
                root.forceActiveFocus();
            }
            return;
        }
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_K) {
            event.accepted = true;
            focusSearchWith("");
            return;
        }
        if (ThemeState.activeTab === "system") {
            if (settingsLoader.item && settingsLoader.item.handleKey(event)) {
                event.accepted = true;
                return;
            }
            if (event.key === Qt.Key_Escape && ThemeState.overlayOpen) {
                event.accepted = true;
                ThemeState.closeStart();
                return;
            }
        }
        if (event.key === Qt.Key_Escape) {
            event.accepted = true;
            if (ThemeState.searchOpen) {
                closeSearchBox();
            } else if (ThemeState.overlayOpen) {
                ThemeState.closeStart();
            }
            return;
        }
        if (
            ThemeState.activeTab === "start" &&
            !searchInput.activeFocus &&
            event.modifiers === Qt.NoModifier &&
            event.text &&
            event.text.length === 1 &&
            /^[a-zA-Z0-9=(]$/.test(event.text)
        ) {
            event.accepted = true;
            focusSearchWith(event.text);
        }
    }

    // Klik area kosong di desktop homescreen untuk memberi fokus keyboard
    MouseArea {
        anchors.fill: parent
        z: -1
        onClicked: root.forceActiveFocus()
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // =========================================
        // PIVOT HEADER (start | tema & sistem)
        // =========================================
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 34
            Layout.rightMargin: 34
            Layout.topMargin: 24
            Layout.bottomMargin: 14
            spacing: 36

            Row {
                spacing: 36

                Text {
                    text: "start"
                    font.family: ThemeState.fontLight
                    font.pixelSize: 48
                    font.weight: Font.Light
                    color: (ThemeState.activeTab === "start" || tabStartMouse.containsMouse)
                        ? ThemeState.text : ThemeState.textMuted

                    MouseArea {
                        id: tabStartMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ThemeState.activeTab = "start";
                            root.forceActiveFocus();
                        }
                    }
                }

                Text {
                    text: "settings"
                    font.family: ThemeState.fontLight
                    font.pixelSize: 48
                    font.weight: Font.Light
                    color: (ThemeState.activeTab === "system" || tabSysMouse.containsMouse)
                        ? ThemeState.text : ThemeState.textMuted

                    MouseArea {
                        id: tabSysMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            ThemeState.activeTab = "system";
                            closeSearchBox();
                            root.forceActiveFocus();
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Profil User (Kanan Atas)
            Row {
                spacing: 14
                Layout.alignment: Qt.AlignVCenter

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    Text {
                        anchors.right: parent.right
                        text: SystemState.userName + "@cachyos"
                        color: ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 17
                    }
                    Text {
                        anchors.right: parent.right
                        text: "Metro Shell"
                        color: ThemeState.textMuted
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 13
                    }
                }

                Rectangle {
                    id: avatarTile
                    width: 44
                    height: 44
                    radius: 0
                    color: ThemeState.hiAccent
                    border.width: avatarMouse.containsMouse ? 2 : 0
                    border.color: ThemeState.text
                    clip: true

                    Image {
                        id: startAvatarImg
                        anchors.fill: parent
                        source: ThemeState.avatarPath.length > 0 ? ("file://" + ThemeState.avatarPath) : ""
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        smooth: true
                        visible: ThemeState.avatarPath.length > 0 && status === Image.Ready && !ThemeState.monochromeMode
                    }

                    MultiEffect {
                        anchors.fill: startAvatarImg
                        source: startAvatarImg
                        saturation: -1.0
                        visible: ThemeState.avatarPath.length > 0 && startAvatarImg.status === Image.Ready && ThemeState.monochromeMode
                    }

                    Text {
                        visible: ThemeState.avatarPath.length === 0 || startAvatarImg.status !== Image.Ready
                        anchors.centerIn: parent
                        text: SystemState.userName.substring(0, 2).toUpperCase()
                        color: ThemeState.hiAccentText
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                    }

                    MouseArea {
                        id: avatarMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: function(mouse) {
                            if (mouse.button === Qt.RightButton) {
                                if (ThemeState.avatarPath.length > 0) ThemeState.setAvatar("");
                            } else {
                                ThemeState.pickAvatar();
                            }
                        }
                    }
                }
            }
        }

        // =========================================
        // MAIN WORKSPACE AREA
        // =========================================
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 34
            Layout.rightMargin: 34
            Layout.topMargin: 6
            Layout.bottomMargin: 30

            // -------------------------------------
            // VIEW 1: LIVE TILES + APP LIST A-Z
            // -------------------------------------
            RowLayout {
                anchors.fill: parent
                visible: ThemeState.activeTab === "start"
                spacing: 30

                // LEFT: 2 GRUP LIVE TILES BERDAMPINGAN (disembunyikan penuh saat Search terbuka)
                RowLayout {
                    visible: !ThemeState.searchOpen
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 32

                    // === GROUP 1: UTAMA & SISTEM (1.15fr) ===
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 115
                        spacing: 12

                        Text {
                            text: "main & system"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 17
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            columns: 2
                            rows: 4
                            columnSpacing: 12
                            rowSpacing: 12
                            uniformCellWidths: true
                            uniformCellHeights: true

                            // Row 0: Jam & Kalender (Wide span-2)
                            MetroTile {
                                Layout.columnSpan: 2
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                tileColor: ThemeState.hiAccent
                                label: "Calendar"
                                onClicked: ThemeState.showToast(SystemState.dateStr)

                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: -10
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    spacing: 6

                                    Text {
                                        text: SystemState.timeStr
                                        color: ThemeState.hiAccentText
                                        font.family: ThemeState.fontLight
                                        font.pixelSize: 72
                                        font.weight: Font.ExtraLight
                                    }

                                    Text {
                                        text: SystemState.dateStr
                                        color: ThemeState.hiAccentSubText
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 20
                                        elide: Text.ElideRight
                                        width: parent.width
                                    }
                                }
                            }

                            // Row 1: CachyOS Monitor (Wide Flip 3D span-2)
                            FlipTile {
                                Layout.columnSpan: 2
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                tileColor: ThemeState.tileTeal
                                phaseDelayMs: 0
                                onClicked: ThemeState.launchCommand(["alacritty", "-e", "btop"], "CachyOS Monitor")

                                frontContent: [
                                    ColumnLayout {
                                        anchors.fill: parent
                                        spacing: 10

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Column {
                                                Layout.fillWidth: true
                                                spacing: 3
                                                Text {
                                                    text: SystemState.ramUsedGb
                                                    color: "#ffffff"
                                                    font.family: ThemeState.fontLight
                                                    font.pixelSize: 52
                                                    font.weight: Font.Light
                                                }
                                                Text {
                                                    text: SystemState.zramActive ? "RAM used (zram)" : "RAM used"
                                                    color: "#ffffff"
                                                    opacity: 0.90
                                                    font.family: ThemeState.fontFamily
                                                    font.pixelSize: 16
                                                }
                                            }
                                            Rectangle {
                                                Layout.alignment: Qt.AlignTop
                                                color: Qt.rgba(0, 0, 0, 0.28)
                                                implicitWidth: kernTxt.implicitWidth + 18
                                                implicitHeight: kernTxt.implicitHeight + 8
                                                Text {
                                                    id: kernTxt
                                                    anchors.centerIn: parent
                                                    text: SystemState.kernelTag
                                                    color: "#ffffff"
                                                    font.family: ThemeState.fontFamily
                                                    font.pixelSize: 13
                                                    font.weight: Font.DemiBold
                                                }
                                            }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.bottomMargin: 24
                                            height: 7
                                            color: Qt.rgba(1, 1, 1, 0.25)
                                            Rectangle {
                                                width: parent.width * Math.min(1, SystemState.ramPercent / 100.0)
                                                height: parent.height
                                                color: "#ffffff"
                                            }
                                        }
                                    },
                                    Text {
                                        anchors.left: parent.left
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: -2
                                        anchors.bottomMargin: -6
                                        text: "CachyOS Monitor"
                                        color: "#ffffff"
                                        opacity: 0.95
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 16
                                    }
                                ]

                                backContent: [
                                    ColumnLayout {
                                        anchors.fill: parent
                                        spacing: 10

                                        RowLayout {
                                            Layout.fillWidth: true
                                            Column {
                                                Layout.fillWidth: true
                                                spacing: 3
                                                Text {
                                                    text: SystemState.cpuPercent + "%"
                                                    color: "#ffffff"
                                                    font.family: ThemeState.fontLight
                                                    font.pixelSize: 52
                                                    font.weight: Font.Light
                                                }
                                                Text {
                                                    text: "CPU load  " + SystemState.cpuTempC + "°C"
                                                    color: "#ffffff"
                                                    opacity: 0.90
                                                    font.family: ThemeState.fontFamily
                                                    font.pixelSize: 16
                                                }
                                            }
                                            Rectangle {
                                                Layout.alignment: Qt.AlignTop
                                                color: Qt.rgba(0, 0, 0, 0.28)
                                                implicitWidth: schedTxt.implicitWidth + 18
                                                implicitHeight: schedTxt.implicitHeight + 8
                                                Text {
                                                    id: schedTxt
                                                    anchors.centerIn: parent
                                                    text: SystemState.schedBadge
                                                    color: "#ffffff"
                                                    font.family: ThemeState.fontFamily
                                                    font.pixelSize: 13
                                                    font.weight: Font.DemiBold
                                                }
                                            }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.bottomMargin: 24
                                            height: 7
                                            color: Qt.rgba(1, 1, 1, 0.25)
                                            Rectangle {
                                                width: parent.width * Math.min(1, SystemState.cpuPercent / 100.0)
                                                height: parent.height
                                                color: "#ffffff"
                                            }
                                        }
                                    },
                                    Text {
                                        anchors.left: parent.left
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: -2
                                        anchors.bottomMargin: -6
                                        text: "Performance"
                                        color: "#ffffff"
                                        opacity: 0.95
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 16
                                    }
                                ]
                            }

                            // Row 2 Left: Terminal (Alacritty SVG — Klik Kanan untuk ganti aplikasi/warna)
                            AppSlotTile {
                                Layout.columnSpan: 1
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                slotId: "slot_alacritty"
                                defaultLabel: "Alacritty"
                                defaultColor: "#2b579a"
                                defaultShowBorder: false
                                defaultSvgSource: MetroIcons.alacritty("#ffffff")
                                onDefaultTriggered: ThemeState.launchCommand(["alacritty"], "Alacritty Terminal")
                            }

                            // Row 2 Right: File Manager (Dolphin SVG — Klik Kanan untuk ganti aplikasi/warna)
                            AppSlotTile {
                                Layout.columnSpan: 1
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                slotId: "slot_dolphin"
                                defaultLabel: "Dolphin"
                                defaultColor: ThemeState.hiAccent
                                defaultSvgSource: MetroIcons.dolphin(ThemeState.hiAccentText)
                                onDefaultTriggered: ThemeState.launchCommand(["dolphin"], "Dolphin Files")
                            }

                            // Row 3 Left: Firefox (File SVG Resmi Lokal — Klik Kanan untuk ganti aplikasi/warna)
                            AppSlotTile {
                                Layout.columnSpan: 1
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                slotId: "slot_firefox"
                                defaultLabel: "Firefox"
                                defaultColor: ThemeState.tileCobalt
                                defaultSvgSource: MetroIcons.firefoxFile()
                                onDefaultTriggered: ThemeState.launchCommand(["firefox"], "Firefox")
                            }

                            // Row 3 Right: CachyOS Hello (Official CachyOS SVG — Klik Kanan untuk ganti aplikasi/warna)
                            AppSlotTile {
                                Layout.columnSpan: 1
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                slotId: "slot_cachy"
                                defaultLabel: "CachyOS Hello"
                                defaultColor: ThemeState.tileIndigo
                                defaultSvgSource: MetroIcons.cachyos("#ffffff")
                                onDefaultTriggered: ThemeState.launchCommand(["cachyos-hello"], "CachyOS Hello")
                            }
                        }
                    }

                    // === GROUP 2: MEDIA & PINTASAN (1fr) ===
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 100
                        spacing: 12

                        Text {
                            text: "media & shortcuts"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontFamily
                            font.pixelSize: 17
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            columns: 2
                            rows: 4
                            columnSpacing: 12
                            rowSpacing: 12
                            uniformCellWidths: true
                            uniformCellHeights: true

                            // Row 0: Cuaca (Wide Flip 3D span-2)
                            FlipTile {
                                Layout.columnSpan: 2
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                tileColor: ThemeState.tileCobalt
                                phaseDelayMs: 4200
                                onClicked: {
                                    WeatherService.refresh();
                                    ThemeState.showToast("Updating weather...");
                                }
                                onRightClicked: {
                                    ThemeState.activeTab = "system";
                                    Qt.callLater(function() { cityInput.forceActiveFocus(); });
                                }

                                frontContent: [
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.bottomMargin: 24

                                        Column {
                                            Layout.fillWidth: true
                                            spacing: 4
                                            Text {
                                                text: WeatherService.tempText
                                                color: "#ffffff"
                                                font.family: ThemeState.fontLight
                                                font.pixelSize: 66
                                                font.weight: Font.ExtraLight
                                            }
                                            Text {
                                                text: WeatherService.conditionText
                                                color: "#ffffff"
                                                opacity: 0.92
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 18
                                                elide: Text.ElideRight
                                                width: parent.width
                                            }
                                        }

                                        Image {
                                            width: 64
                                            height: 64
                                            opacity: 0.92
                                            sourceSize: Qt.size(64, 64)
                                            source: {
                                                const c = WeatherService.wmoCode;
                                                const day = WeatherService.isDay;
                                                if (c >= 95) {
                                                    return MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M19 16.9A5 5 0 0 0 18 7h-1.26a8 8 0 1 0-11.62 9"/><polyline points="13 11 9 17 15 17 11 23"/></svg>');
                                                } else if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) {
                                                    return MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M20 16.2A4.5 4.5 0 0 0 17.5 8h-1.8A7 7 0 1 0 4 14.9"/><line x1="8" y1="18" x2="7" y2="21"/><line x1="12" y1="18" x2="11" y2="21"/><line x1="16" y1="18" x2="15" y2="21"/></svg>');
                                                } else if ((c >= 71 && c <= 77) || c === 85 || c === 86) {
                                                    return MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M20 17.58A5 5 0 0 0 18 8h-1.26A8 8 0 1 0 4 16.25"/><circle cx="8" cy="20" r="1" fill="#ffffff"/><circle cx="12" cy="20" r="1" fill="#ffffff"/><circle cx="16" cy="20" r="1" fill="#ffffff"/></svg>');
                                                } else if (c === 45 || c === 48) {
                                                    return MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M3 10h18M3 14h18M5 18h14"/></svg>');
                                                } else if (c === 3) {
                                                    return MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M18 10h-1.26A8 8 0 1 0 9 20h9a5 5 0 0 0 0-10z"/></svg>');
                                                } else if (c === 2) {
                                                    return day
                                                        ? MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M12 2v2M4.93 4.93l1.41 1.41M20 12h2M17.66 6.34l1.41-1.41"/><path d="M17.5 19H9a5 5 0 0 1-.5-9.97A6 6 0 0 1 19 13a3.5 3.5 0 0 1-1.5 6z"/></svg>')
                                                        : MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M17 19H8a5 5 0 0 1-.5-9.97A6 6 0 0 1 18 13a3.5 3.5 0 0 1-1 6z"/><path d="M18.5 5.5A3.5 3.5 0 0 0 15 2a3.5 3.5 0 0 1 3.5 3.5z"/></svg>');
                                                } else {
                                                    return day
                                                        ? MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><circle cx="12" cy="12" r="4"/><line x1="12" y1="2" x2="12" y2="5"/><line x1="12" y1="19" x2="12" y2="22"/><line x1="4.93" y1="4.93" x2="7.05" y2="7.05"/><line x1="16.95" y1="16.95" x2="19.07" y2="19.07"/><line x1="2" y1="12" x2="5" y2="12"/><line x1="19" y1="12" x2="22" y2="12"/></svg>')
                                                        : MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.6"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg>');
                                                }
                                            }
                                        }
                                    },
                                    Text {
                                        anchors.left: parent.left
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: -2
                                        anchors.bottomMargin: -6
                                        text: WeatherService.cityText
                                        color: "#ffffff"
                                        opacity: 0.95
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 16
                                    }
                                ]

                                backContent: [
                                    RowLayout {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.verticalCenterOffset: -10
                                        spacing: 12

                                        Repeater {
                                            model: WeatherService.forecast
                                            Column {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                spacing: 4
                                                Text {
                                                    text: modelData.day
                                                    color: "#ffffff"
                                                    opacity: 0.88
                                                    font.family: ThemeState.fontFamily
                                                    font.pixelSize: 15
                                                }
                                                Text {
                                                    text: modelData.temp
                                                    color: "#ffffff"
                                                    font.family: ThemeState.fontLight
                                                    font.pixelSize: 40
                                                    font.weight: Font.Light
                                                }
                                            }
                                        }
                                    },
                                    Text {
                                        anchors.left: parent.left
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: -2
                                        anchors.bottomMargin: -6
                                        text: "3-Day Forecast"
                                        color: "#ffffff"
                                        opacity: 0.95
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 16
                                    }
                                ]
                            }

                            // Row 1: Music Player (FULL-BLEED AUDIO-REACTIVE SPECTRUM; Klik Kanan -> Party Mode!)
                            MetroTile {
                                id: musicTile
                                Layout.columnSpan: 2
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                tileColor: ThemeState.tileMagenta
                                label: "Music"
                                onClicked: SystemState.toggleMediaPlay()
                                onRightClicked: ThemeState.openPartyMode()

                                // Full-bleed 28-bar real-time PipeWire visualizer menyatu di dalam tile dengan margin rapi
                                backgroundLayer: [
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.topMargin: 12
                                        anchors.leftMargin: 12
                                        anchors.rightMargin: 12
                                        anchors.bottomMargin: 6
                                        spacing: 3

                                        Repeater {
                                            model: 28
                                            Item {
                                                required property int index
                                                Layout.fillWidth: true
                                                Layout.fillHeight: true

                                                readonly property real level: (root.spectrumBars && root.spectrumBars.length > index)
                                                    ? (root.spectrumBars[index] / 100.0)
                                                    : 0.0

                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.bottom: parent.bottom
                                                    height: SystemState.isPlaying ? Math.round(parent.height * parent.level) : 0
                                                    opacity: (SystemState.isPlaying && parent.level > 0) ? 1.0 : 0.0
                                                    color: Qt.rgba(1, 1, 1, 0.24)
                                                    radius: 0

                                                    Behavior on height {
                                                        NumberAnimation { duration: 60; easing.type: Easing.OutQuad }
                                                    }
                                                    Behavior on opacity {
                                                        NumberAnimation { duration: 180; easing.type: Easing.OutQuad }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                ]

                                Column {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: -10
                                    spacing: 4

                                    Text {
                                        text: SystemState.musicStatusText
                                        color: "#ffffff"
                                        opacity: 0.88
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 12
                                        font.letterSpacing: 1.4
                                        font.weight: Font.DemiBold
                                    }
                                    Text {
                                        text: SystemState.musicTitle
                                        color: "#ffffff"
                                        font.family: ThemeState.fontLight
                                        font.pixelSize: 32
                                        font.weight: Font.Light
                                        elide: Text.ElideRight
                                        width: parent.width
                                    }
                                    Text {
                                        text: SystemState.musicSub
                                        color: "#ffffff"
                                        opacity: 0.90
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 15
                                        elide: Text.ElideRight
                                        width: parent.width
                                    }
                                }
                            }

                            // Row 2 Left: Live Tile SSD & Daya/Jaringan (Klik Kiri buka Filelight)
                            FlipTile {
                                Layout.columnSpan: 1
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                tileColor: ThemeState.tileTeal
                                phaseDelayMs: 5600
                                onClicked: ThemeState.launchTileAppByName("org.kde.filelight", ["filelight"], "Filelight")

                                frontContent: [
                                    ColumnLayout {
                                        anchors.fill: parent
                                        spacing: 6

                                        Column {
                                            Layout.fillWidth: true
                                            spacing: 2

                                            Text {
                                                text: SystemState.diskFreeGb
                                                color: "#ffffff"
                                                font.family: ThemeState.fontLight
                                                font.pixelSize: 40
                                                font.weight: Font.Light
                                            }

                                            Text {
                                                text: SystemState.diskSummary
                                                color: "#ffffff"
                                                opacity: 0.90
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 13
                                                elide: Text.ElideRight
                                                width: parent.width
                                            }
                                        }

                                        Rectangle {
                                            Layout.fillWidth: true
                                            Layout.bottomMargin: 24
                                            height: 6
                                            color: Qt.rgba(1, 1, 1, 0.25)

                                            Rectangle {
                                                width: parent.width * Math.min(1, SystemState.diskPercent / 100.0)
                                                height: parent.height
                                                color: "#ffffff"
                                            }
                                        }
                                    },
                                    Text {
                                        anchors.left: parent.left
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: -2
                                        anchors.bottomMargin: -6
                                        text: "SSD Storage"
                                        color: "#ffffff"
                                        opacity: 0.95
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 16
                                    }
                                ]

                                backContent: [
                                    Image {
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: -10
                                        width: 78
                                        height: 64
                                        sourceSize: Qt.size(156, 128)
                                        fillMode: Image.PreserveAspectFit
                                        smooth: true
                                        opacity: SystemState.wifiConnected ? 1.0 : 0.65
                                        source: MetroIcons.uri(
                                            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="20" viewBox="0 0 24 20" fill="none" stroke="#ffffff" stroke-width="2.4" stroke-linecap="butt">' +
                                            '<path d="M1.4 6.6 A 14.8 14.8 0 0 1 22.6 6.6"/>' +
                                            '<path d="M5.1 10.5 A 9.6 9.6 0 0 1 18.9 10.5"/>' +
                                            '<path d="M8.8 14.2 A 4.6 4.6 0 0 1 15.2 14.2"/>' +
                                            '<circle cx="12" cy="17.8" r="2.0" fill="#ffffff" stroke="none"/>' +
                                            (SystemState.wifiConnected ? '' : '<line x1="3" y1="2" x2="21" y2="18.5" stroke-width="2.4"/>') +
                                            '</svg>'
                                        )
                                    },
                                    Text {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: -2
                                        anchors.bottomMargin: -6
                                        text: SystemState.wifiConnected ? SystemState.wifiSsid : "Wi-Fi Off"
                                        color: "#ffffff"
                                        opacity: 0.95
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 16
                                        elide: Text.ElideRight
                                    }
                                ]
                            }

                            // Row 2 Right: 4 Small Tiles Cluster (Klik Kanan untuk ganti aplikasi/warna)
                            GridLayout {
                                Layout.columnSpan: 1
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                columns: 2
                                rows: 2
                                columnSpacing: 12
                                rowSpacing: 12
                                uniformCellWidths: true
                                uniformCellHeights: true

                                // Small 1: Package Installer
                                AppSlotTile {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    isSmall: true
                                    slotId: "small_pkg"
                                    defaultLabel: "Package Installer"
                                    defaultColor: ThemeState.tileAmber
                                    defaultSvgSource: MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.8"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>')
                                    onDefaultTriggered: ThemeState.launchTileAppByName("cachyos-pi", ["/usr/bin/cachyos-pi"], "Package Installer")
                                }

                                // Small 2: Galeri (Pictures)
                                AppSlotTile {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    isSmall: true
                                    slotId: "small_gallery"
                                    defaultLabel: "Gallery"
                                    defaultColor: "#1ba1e2"
                                    defaultSvgSource: MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.8"><rect x="3" y="3" width="18" height="18"/><circle cx="8.5" cy="8.5" r="1.5"/><polyline points="21 15 16 10 5 21"/></svg>')
                                    onDefaultTriggered: ThemeState.launchCommand(["dolphin", Quickshell.env("HOME") + "/Pictures"], "Gallery")
                                }

                                // Small 3: Battery Info (Big Centered Metro Battery Icon + Time Remaining)
                                MetroTile {
                                    id: batteryTile
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    tileColor: !SystemState.onBattery
                                        ? ThemeState.tileEmerald
                                        : (SystemState.batteryPercent <= 20
                                            ? ThemeState.dangerColor
                                            : (SystemState.batteryPercent <= 35 ? ThemeState.warningColor : ThemeState.tileCobalt))
                                    contentPadding: 8
                                    onClicked: ThemeState.activeTab = "system"
                                    onRightClicked: SystemState.cyclePowerProfile()

                                    // Giant centered Metro battery glyph (bolt inside when plugged/charging, % inside on battery)
                                    Item {
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: -7
                                        width: 62
                                        height: 30

                                        Rectangle {
                                            x: 0; y: 0
                                            width: 58; height: 30
                                            color: "transparent"
                                            border.width: 3
                                            border.color: "#ffffff"
                                            radius: 0

                                            // Proportional inner level fill (translucent so white bolt/% stays crisp at any %)
                                            Rectangle {
                                                anchors.left: parent.left
                                                anchors.top: parent.top
                                                anchors.bottom: parent.bottom
                                                anchors.leftMargin: 5
                                                anchors.topMargin: 5
                                                anchors.bottomMargin: 5
                                                width: Math.max(2, Math.round(48 * Math.max(0, Math.min(1, SystemState.batteryPercent / 100.0))))
                                                color: Qt.rgba(1, 1, 1, 0.34)
                                                radius: 0
                                            }

                                            // Lightning bolt when plugged in / charging
                                            Image {
                                                visible: !SystemState.onBattery
                                                anchors.centerIn: parent
                                                width: 18
                                                height: 18
                                                sourceSize: Qt.size(36, 36)
                                                fillMode: Image.PreserveAspectFit
                                                smooth: true
                                                source: MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="#ffffff"><polygon points="13 2 4 14 11.5 14 10.5 22 20 10 12.5 10 13 2"/></svg>')
                                            }

                                            // Battery percentage centered when on battery
                                            Text {
                                                visible: SystemState.onBattery
                                                anchors.centerIn: parent
                                                text: SystemState.batteryPercent + "%"
                                                color: "#ffffff"
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 13
                                                font.weight: Font.Bold
                                            }
                                        }

                                        // Positive battery terminal cap
                                        Rectangle {
                                            x: 58
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 4; height: 12
                                            color: "#ffffff"
                                            radius: 0
                                        }
                                    }

                                    // Bottom-left status / runtime (matches Wi-Fi & other Metro tiles)
                                    Text {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: 0
                                        anchors.bottomMargin: -1
                                        text: !SystemState.onBattery
                                            ? (SystemState.batteryPercent + "%  " + (SystemState.batteryTimeText || "On AC"))
                                            : (SystemState.batteryTimeText || SystemState.batteryStatusText)
                                        color: "#ffffff"
                                        opacity: 0.94
                                        font.family: ThemeState.fontFamily
                                        font.pixelSize: 12
                                        elide: Text.ElideRight
                                    }
                                }

                                // Small 4: Kunci Layar
                                AppSlotTile {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    isSmall: true
                                    slotId: "small_lock"
                                    defaultLabel: "Lock Screen"
                                    defaultColor: ThemeState.tileIndigo
                                    defaultShowBorder: false
                                    defaultSvgSource: MetroIcons.uri('<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="#ffffff" stroke-width="1.8"><rect x="5" y="11" width="14" height="10"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/></svg>')
                                    onDefaultTriggered: {
                                        ThemeState.closeStart();
                                        Quickshell.execDetached(["qs", "ipc", "-c", "metro", "call", "metro", "lockScreen"]);
                                    }
                                }
                            }

                            // Row 3 Left: Discord (Default Discord monokrom, Klik Kanan untuk ganti aplikasi/warna)
                            AppSlotTile {
                                Layout.columnSpan: 1
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                slotId: "slot_discord"
                                defaultLabel: "Discord"
                                defaultIconName: "discord"
                                defaultColor: ThemeState.tileIndigo
                                defaultSvgSource: MetroIcons.discord("#ffffff")
                                onDefaultTriggered: ThemeState.launchTileAppByName("discord", ["discord"], "Discord")
                            }

                            // Row 3 Right: Octopi Package Manager (Klik Kanan untuk ganti aplikasi/warna)
                            AppSlotTile {
                                Layout.columnSpan: 1
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.preferredWidth: 0
                                Layout.preferredHeight: 0
                                slotId: "slot_octopi"
                                defaultLabel: "Octopi"
                                defaultColor: ThemeState.tileEmerald
                                defaultSvgSource: MetroIcons.octopi("#ffffff")
                                onDefaultTriggered: ThemeState.launchCommand(["octopi"], "Octopi Package Manager")
                            }
                        }
                    }
                }

                // === FULL-PAGE SEARCH & BIG METRO APP TILES (MENGAMBIL SATU HALAMAN PENUH) ===
                ColumnLayout {
                    visible: ThemeState.searchOpen
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 18

                    // Search Bar Header
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 14

                        TextField {
                            id: searchInput
                            Layout.fillWidth: true
                            implicitHeight: 50
                            visible: ThemeState.searchOpen
                            text: ThemeState.searchQuery
                            placeholderText: "Search apps, calc (120 km to mi), or translate (tr: hello)..."
                            placeholderTextColor: ThemeState.textMuted
                            color: ThemeState.text
                            font.family: ThemeState.fontLight
                            font.pixelSize: 24
                            font.weight: Font.Light
                            leftPadding: 4
                            rightPadding: 12
                            verticalAlignment: Text.AlignVCenter
                            background: Item {
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 2
                                    color: ThemeState.hiAccent
                                }
                            }
                            onTextEdited: {
                                ThemeState.searchQuery = text;
                            }
                            Keys.onDownPressed: root.moveSearchVertical(1)
                            Keys.onUpPressed: root.moveSearchVertical(-1)
                            Keys.onTabPressed: root.moveSearchSelection(1)
                            Keys.onBacktabPressed: root.moveSearchSelection(-1)
                            Keys.onRightPressed: function(event) {
                                if (cursorPosition >= text.length || text.length === 0) {
                                    event.accepted = true;
                                    root.moveSearchSelection(1);
                                } else {
                                    event.accepted = false;
                                }
                            }
                            Keys.onLeftPressed: function(event) {
                                if (cursorPosition === 0 || text.length === 0) {
                                    event.accepted = true;
                                    root.moveSearchSelection(-1);
                                } else {
                                    event.accepted = false;
                                }
                            }
                            Keys.onReturnPressed: root.launchSelectedOrFirst()
                            Keys.onEnterPressed: root.launchSelectedOrFirst()
                            Keys.onEscapePressed: closeSearchBox()
                        }

                        Text {
                            visible: root.searchModel.count > 0
                            text: root.searchModel.count + (root.searchModel.count === 1 ? " app" : " apps")
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontMono
                            font.pixelSize: 12
                        }

                        Rectangle {
                            Layout.preferredWidth: 38
                            Layout.preferredHeight: 38
                            radius: 0
                            color: closeSrchM.containsMouse ? ThemeState.hiAccent : ThemeState.surface

                            Text {
                                anchors.centerIn: parent
                                text: "✕"
                                color: closeSrchM.containsMouse ? ThemeState.hiAccentText : ThemeState.text
                                font.family: ThemeState.fontFamily
                                font.pixelSize: 14
                            }

                            MouseArea {
                                id: closeSrchM
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.closeSearchBox()
                            }
                        }
                    }

                    // Instant Calculator & Unit / Base Converter Hero Bar
                    Rectangle {
                        id: calcCard
                        visible: root.calcResult !== null
                        Layout.fillWidth: true
                        implicitHeight: 74
                        radius: 0
                        color: ThemeState.hiAccent

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 20
                            anchors.rightMargin: 20
                            spacing: 14

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: root.calcResult ? (root.calcResult.expr + " =") : ""
                                    textFormat: Text.PlainText
                                    color: ThemeState.hiAccentSubText
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: root.calcResult ? root.calcResult.display : ""
                                    textFormat: Text.PlainText
                                    color: ThemeState.hiAccentText
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 28
                                    font.weight: Font.DemiBold
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                implicitWidth: copyTagLbl.implicitWidth + 18
                                implicitHeight: 28
                                radius: 0
                                color: ThemeState.monochromeMode && ThemeState.darkTheme ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(0, 0, 0, 0.24)

                                Text {
                                    id: copyTagLbl
                                    anchors.centerIn: parent
                                    text: "ENTER TO COPY"
                                    color: ThemeState.hiAccentText
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: 0.8
                                }
                            }
                        }

                        MouseArea {
                            id: calcCardM
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.copyCalcResult()
                        }
                    }

                    // Instant Translate Hero Card (`tr: text`, `tr:en text`, `tr:id text`)
                    Rectangle {
                        id: trCard
                        visible: root.trQuerySpec !== null
                        Layout.fillWidth: true
                        implicitHeight: Math.max(76, trOutLbl.implicitHeight + 42)
                        radius: 0
                        color: ThemeState.hiAccent

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 20
                            anchors.rightMargin: 20
                            spacing: 14

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 3

                                Text {
                                    Layout.fillWidth: true
                                    text: root.trLoading
                                        ? "TRANSLATING..."
                                        : (root.trErrorText ? "TRANSLATE ERROR" : ("TRANSLATE • " + (root.trLangLabel || "EN ↔ ID")))
                                    color: ThemeState.hiAccentSubText
                                    font.family: ThemeState.fontMono
                                    font.pixelSize: 11
                                    font.weight: Font.Bold
                                    font.letterSpacing: 0.7
                                }

                                Text {
                                    id: trOutLbl
                                    Layout.fillWidth: true
                                    text: root.trLoading
                                        ? (root.trQuerySpec ? root.trQuerySpec.text : "")
                                        : (root.trErrorText || root.trResultText || "...")
                                    textFormat: Text.PlainText
                                    color: ThemeState.hiAccentText
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 21
                                    font.weight: Font.DemiBold
                                    wrapMode: Text.Wrap
                                    maximumLineCount: 3
                                    elide: Text.ElideRight
                                }
                            }

                            Rectangle {
                                visible: root.trResultText.length > 0 && !root.trLoading
                                implicitWidth: trCopyLbl.implicitWidth + 18
                                implicitHeight: 28
                                radius: 0
                                color: ThemeState.monochromeMode && ThemeState.darkTheme ? Qt.rgba(0, 0, 0, 0.14) : Qt.rgba(0, 0, 0, 0.24)

                                Text {
                                    id: trCopyLbl
                                    anchors.centerIn: parent
                                    text: "ENTER TO COPY"
                                    color: ThemeState.hiAccentText
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: 0.8
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.copyTranslateResult()
                        }
                    }

                    // Full-Page Big Metro App Tiles Grouped A–Z with Signature Accent Letter Boxes
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        Flickable {
                            id: appGridFlick
                            readonly property int cols: Math.max(4, Math.floor((width - 24) / 184))
                            readonly property int tileW: Math.floor((width - 24 - (cols - 1) * 12) / cols)
                            anchors.fill: parent
                            clip: true
                            flickableDirection: Flickable.VerticalFlick
                            contentWidth: width
                            contentHeight: Math.max(groupsCol.height, groupsCol.implicitHeight) + 28
                            boundsBehavior: Flickable.StopAtBounds
                            visible: root.searchModel.groups.length > 0

                            WheelHandler {
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                onWheel: function(ev) {
                                    const maxY = Math.max(0, appGridFlick.contentHeight - appGridFlick.height);
                                    if (maxY <= 0) return;
                                    let dy = ev.pixelDelta.y;
                                    if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 110.0;
                                    appGridFlick.contentY = Math.max(0, Math.min(maxY, appGridFlick.contentY - dy));
                                    ev.accepted = true;
                                }
                            }

                            ScrollBar.vertical: ScrollBar {
                                width: 4
                                policy: ScrollBar.AsNeeded
                                contentItem: Rectangle {
                                    color: ThemeState.hiAccent
                                    radius: 0
                                }
                            }

                            Column {
                                id: groupsCol
                                x: 6
                                y: 6
                                width: appGridFlick.width - 24
                                spacing: 22

                                Repeater {
                                    model: root.searchModel.groups

                                    Column {
                                        id: grpCol
                                        required property var modelData
                                        width: groupsCol.width
                                        spacing: 10

                                        // Signature Windows Phone / Metro Accent Letter Box
                                        Rectangle {
                                            width: 36
                                            height: 36
                                            radius: 0
                                            color: ThemeState.hiAccent

                                            Text {
                                                anchors.left: parent.left
                                                anchors.bottom: parent.bottom
                                                anchors.leftMargin: 7
                                                anchors.bottomMargin: 3
                                                text: grpCol.modelData.letter
                                                color: ThemeState.hiAccentText
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 20
                                            }
                                        }

                                        Grid {
                                            width: grpCol.width
                                            columns: appGridFlick.cols
                                            columnSpacing: 12
                                            rowSpacing: 12

                                            Repeater {
                                                model: grpCol.modelData.items

                                                Rectangle {
                                                    id: appTileCard
                                                    required property var modelData
                                                    readonly property bool isSelected: modelData.flatIndex === root.selectedRowIndex
                                                    readonly property bool isActive: isSelected || tileM.containsMouse
                                                    width: appGridFlick.tileW
                                                    height: 124
                                                    radius: 0
                                                    z: isActive ? 2 : 0
                                                    color: isActive ? ThemeState.hiAccent : ThemeState.surface
                                                    border.width: ThemeState.monochromeMode && !isActive ? 1 : 0
                                                    border.color: "#2c2c2c"
                                                    scale: tileM.pressed ? 0.97 : (isActive ? 1.05 : 1.0)

                                                    Behavior on scale {
                                                        NumberAnimation { duration: 130; easing.type: Easing.OutCubic }
                                                    }

                                                    // Pinned subtle corner indicator
                                                    Rectangle {
                                                        visible: ThemeState.isPinned(appTileCard.modelData.entry.id || appTileCard.modelData.entry.name)
                                                        anchors.top: parent.top
                                                        anchors.right: parent.right
                                                        anchors.topMargin: 10
                                                        anchors.rightMargin: 10
                                                        width: 6
                                                        height: 6
                                                        radius: 0
                                                        color: appTileCard.isActive ? ThemeState.hiAccentText : ThemeState.hiAccent
                                                    }

                                                    MetroAppIcon {
                                                        anchors.horizontalCenter: parent.horizontalCenter
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        anchors.verticalCenterOffset: -12
                                                        iconName: appTileCard.modelData.entry.icon || ""
                                                        appName: appTileCard.modelData.entry.name || ""
                                                        iconSize: 44
                                                        iconColor: appTileCard.isActive ? ThemeState.hiAccentText : ThemeState.text
                                                    }

                                                    Text {
                                                        anchors.left: parent.left
                                                        anchors.right: parent.right
                                                        anchors.bottom: parent.bottom
                                                        anchors.leftMargin: 14
                                                        anchors.rightMargin: 14
                                                        anchors.bottomMargin: 12
                                                        text: appTileCard.modelData.entry.name || ""
                                                        textFormat: Text.PlainText
                                                        color: appTileCard.isActive ? ThemeState.hiAccentText : ThemeState.text
                                                        font.family: ThemeState.fontFamily
                                                        font.pixelSize: 13
                                                        font.weight: appTileCard.isActive ? Font.DemiBold : Font.Normal
                                                        elide: Text.ElideRight
                                                    }

                                                    MouseArea {
                                                        id: tileM
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                        propagateComposedEvents: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onEntered: root.selectedRowIndex = appTileCard.modelData.flatIndex
                                                        onClicked: function(mouse) {
                                                            const e = appTileCard.modelData.entry;
                                                            if (mouse.button === Qt.RightButton) {
                                                                ThemeState.togglePin(
                                                                    e.id || e.name,
                                                                    e.name,
                                                                    e.icon || "",
                                                                    (e.command && e.command.length > 0) ? e.command : [e.id || e.name]
                                                                );
                                                            } else {
                                                                ThemeState.launchEntry(e);
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: root.searchModel.count === 0 && root.calcResult === null && root.trQuerySpec === null
                            anchors.centerIn: parent
                            text: "No matching apps"
                            color: ThemeState.textMuted
                            font.family: ThemeState.fontLight
                            font.pixelSize: 22
                            font.weight: Font.Light
                        }
                    }
                }
            }

            // -------------------------------------
            // VIEW 2: SETTINGS (Lazy-loaded ONLY when Settings tab is open!)
            // -------------------------------------
            Loader {
                id: settingsLoader
                anchors.fill: parent
                active: ThemeState.activeTab === "system" && root.visible && ThemeState.overlayOpen
                sourceComponent: SettingsView {
                    anchors.fill: parent
                    visible: true
                    wallpaperGallery: root.wallpaperGallery
                    screenRatio: (root.width > 0 && root.height > 0) ? (root.width / root.height) : (16.0 / 9.0)
                    onFocusReturned: root.forceActiveFocus()
                }
            }
        }
    }

    // === MODAL KLIK KANAN KUSTOMISASI TILE (Lazy-loaded ONLY when editing a tile!) ===
    Loader {
        id: tileEditorLoader
        anchors.fill: parent
        active: ThemeState.editingTileSlot.length > 0
        source: "TileEditorModal.qml"
    }
}
