import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import "../../services"
import "../common"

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

    property bool alphaJumpOpen: false

    function _hashStr(s) {
        let h = 2166136261;
        const str = String(s || "");
        for (let i = 0; i < str.length; i++) {
            h ^= str.charCodeAt(i);
            h = Math.imul(h, 16777619);
        }
        return h >>> 0;
    }

    function _metroTileColor(key) {
        const pal = [
            "#0050ef", "#008299", "#008a00", "#5133ab", "#00aba9",
            "#da532c", "#1ba1e2", "#60a917", "#2d89ef", "#a20025"
        ];
        return pal[_hashStr(key) % pal.length];
    }

    // === Daftar Aplikasi A-Z + Top Apps untuk Full-Page Metro Mosaic (lazy: 0 work saat Search tertutup!) ===
    readonly property var searchModel: {
        if (!ThemeState.searchOpen) {
            return { groups: [], flat: [], bestIndex: -1, count: 0, query: "" };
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
                    flat.push({ entry: used[i].entry, groupIdx: gIdx, indexInGroup: i, isTop: true });
                    items.push({ entry: used[i].entry, flatIndex: fi, isTop: true });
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
            const first = e.name.trim().charAt(0).toUpperCase();
            const letter = /^[A-Z]$/.test(first) ? first : "#";
            if (letter !== curLetter) {
                curLetter = letter;
                curGroup = { letter: letter, items: [] };
                groups.push(curGroup);
            }
            const gIdx = groups.length - 1;
            const fi = flat.length;
            const inG = curGroup.items.length;
            flat.push({ entry: e, groupIdx: gIdx, indexInGroup: inG, isTop: false });
            curGroup.items.push({ entry: e, flatIndex: fi, isTop: false });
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

        return { groups: groups, flat: flat, bestIndex: bestIndex, count: filtered.length, query: q };
    }

    // 2D Strict-Order Zero-Hole Metro Mosaic (100% A-Z reading order, 0 gaps, 1x1 / 2x1 / 2x2 / 4x2 / 4x4)
    readonly property var mosaicLayout: {
        if (!ThemeState.searchOpen || !appGridFlick || appGridFlick.width < 120) {
            return { tiles: [], appPos: [], letterY: ({}), letters: [], contentH: 0 };
        }
        const groups = searchModel.groups;
        if (!groups || groups.length === 0) {
            return { tiles: [], appPos: [], letterY: ({}), letters: [], contentH: 0 };
        }

        const gap = 6;
        const availW = Math.max(320, appGridFlick.width - 24);
        // 2-unit macro lanes (e.g. 10 lanes = 20 cols on 1080p -> 1x1 ~81px, 2x2 ~168px, 4x2 ~342x168)
        const rawCols = Math.max(8, Math.floor((availW + gap) / 82));
        const lanes = Math.max(4, Math.floor(rawCols / 2));
        const cols = lanes * 2;
        const unit = Math.floor((availW - (cols - 1) * gap) / cols);
        const stride = unit + gap;

        // Macro-grid occupancy (1 macro cell = 2x2 units) + strictly monotonic reading-order cursor!
        // Guarantee: NEVER backtracks -> 100% strict A-Z order AND 0 empty holes!
        const occ = [];
        function ensureMacroRow(mr) {
            while (occ.length <= mr) {
                const row = [];
                for (let ml = 0; ml < lanes; ml++) row.push(false);
                occ.push(row);
            }
        }
        let curR = 0;
        let curL = 0;
        function nextFreeMacro() {
            while (true) {
                ensureMacroRow(curR);
                while (curL < lanes && occ[curR][curL]) curL++;
                if (curL < lanes) return { mr: curR, ml: curL };
                curR++;
                curL = 0;
            }
        }
        function markMacro(mr, ml, mw, mh) {
            ensureMacroRow(mr + mh - 1);
            for (let dr = 0; dr < mh; dr++) {
                for (let dc = 0; dc < mw; dc++) {
                    occ[mr + dr][ml + dc] = true;
                }
            }
        }

        const tiles = [];
        const appPos = new Array(searchModel.flat.length);
        const letterY = {};
        const letters = [];
        const isFiltering = (searchModel.query || "").length > 0;
        let maxUnitRow = 0;
        let largeCount = 0;

        function emitApp(item, letter, ur, uc, uw, uh) {
            const e = item.entry;
            const px = uc * stride;
            const py = ur * stride;
            const pw = uw * unit + (uw - 1) * gap;
            const ph = uh * unit + (uh - 1) * gap;
            tiles.push({
                kind: "app",
                letter: letter,
                x: px, y: py, w: pw, h: ph,
                gw: uw, gh: uh,
                flatIndex: item.flatIndex,
                entry: e,
                tileColor: _metroTileColor(e.id || e.name)
            });
            appPos[item.flatIndex] = {
                x: px, y: py, w: pw, h: ph,
                cx: px + pw * 0.5, cy: py + ph * 0.5
            };
            if (ur + uh > maxUnitRow) maxUnitRow = ur + uh;
        }

        for (let g = 0; g < groups.length; g++) {
            const grp = groups[g];
            // Inline 2x2 Alphabet Divider Tile strictly in reading order
            if (!isFiltering) {
                const pos = nextFreeMacro();
                markMacro(pos.mr, pos.ml, 1, 1);
                const ur = pos.mr * 2;
                const uc = pos.ml * 2;
                const lx = uc * stride;
                const ly = ur * stride;
                const lw = 2 * unit + gap;
                const lh = 2 * unit + gap;
                tiles.push({
                    kind: "letter",
                    letter: grp.letter,
                    x: lx, y: ly, w: lw, h: lh,
                    gw: 2, gh: 2,
                    flatIndex: -1,
                    entry: null,
                    tileColor: ""
                });
                letterY[grp.letter] = ly;
                letters.push(grp.letter);
                if (ur + 2 > maxUnitRow) maxUnitRow = ur + 2;
            }

            let i = 0;
            while (i < grp.items.length) {
                const pos = nextFreeMacro();
                const mr = pos.mr;
                const ml = pos.ml;
                const ur = mr * 2;
                const uc = ml * 2;

                const item = grp.items[i];
                const e = item.entry;
                const key = (e.id || e.name) + (item.isTop ? "_top" : "");
                const hval = _hashStr(key);
                const bucket = hval % 100;
                const pinned = ThemeState.isPinned(e.id || e.name);
                const usage = ThemeState.getAppUsage(e);
                const rem = grp.items.length - i;

                ensureMacroRow(mr + 1);
                const canWide = (ml + 1 < lanes) && !occ[mr][ml + 1];
                // Edge-only 4x4 Large tiles (left or right edge) NEVER split another letter's row in half!
                const isEdge = (ml === 0) || (ml === lanes - 2);
                const canLarge = canWide && isEdge && lanes >= 6 && !occ[mr + 1][ml] && !occ[mr + 1][ml + 1];

                // 1. Sub-packed 2x2 macro clusters (4x Small, 3x Trio, 2x Mini-Wide) — 100% same letter, 0 holes!
                if (!isFiltering && !item.isTop && rem >= 4 && bucket >= 72) {
                    markMacro(mr, ml, 1, 1);
                    emitApp(grp.items[i],     grp.letter, ur,     uc,     1, 1);
                    emitApp(grp.items[i + 1], grp.letter, ur,     uc + 1, 1, 1);
                    emitApp(grp.items[i + 2], grp.letter, ur + 1, uc,     1, 1);
                    emitApp(grp.items[i + 3], grp.letter, ur + 1, uc + 1, 1, 1);
                    i += 4;
                    continue;
                }
                if (!isFiltering && !item.isTop && rem >= 3 && bucket >= 58) {
                    markMacro(mr, ml, 1, 1);
                    if ((hval & 1) === 0) {
                        emitApp(grp.items[i],     grp.letter, ur,     uc,     1, 1);
                        emitApp(grp.items[i + 1], grp.letter, ur,     uc + 1, 1, 1);
                        emitApp(grp.items[i + 2], grp.letter, ur + 1, uc,     2, 1);
                    } else {
                        emitApp(grp.items[i],     grp.letter, ur,     uc,     2, 1);
                        emitApp(grp.items[i + 1], grp.letter, ur + 1, uc,     1, 1);
                        emitApp(grp.items[i + 2], grp.letter, ur + 1, uc + 1, 1, 1);
                    }
                    i += 3;
                    continue;
                }
                if (!isFiltering && !item.isTop && rem >= 2 && bucket >= 46 && (!canWide || bucket >= 66)) {
                    markMacro(mr, ml, 1, 1);
                    emitApp(grp.items[i],     grp.letter, ur,     uc, 2, 1);
                    emitApp(grp.items[i + 1], grp.letter, ur + 1, uc, 2, 1);
                    i += 2;
                    continue;
                }

                // 2. Large (4x4 edge-safe), Wide (4x2), or Medium (2x2)
                let mw = 1;
                let mh = 1;
                if (isFiltering && item.flatIndex === searchModel.bestIndex) {
                    if (canWide) { mw = 2; mh = 1; }
                } else if (item.isTop) {
                    if (canLarge && largeCount < 1) {
                        mw = 2; mh = 2;
                        largeCount++;
                    } else if (i % 2 === 0 && canWide) {
                        mw = 2; mh = 1;
                    }
                } else {
                    const allowLarge = canLarge && largeCount < 5 && (
                        ((pinned || usage >= 3) && bucket < 45) ||
                        (grp.items.length >= 2 && bucket < 28)
                    );
                    if (allowLarge) {
                        mw = 2; mh = 2;
                        largeCount++;
                    } else if (canWide && (bucket < 36 || (pinned && bucket < 58))) {
                        mw = 2; mh = 1;
                    }
                }

                markMacro(mr, ml, mw, mh);
                emitApp(item, grp.letter, ur, uc, mw * 2, mh * 2);
                i += 1;
            }
        }

        const contentH = maxUnitRow > 0 ? (maxUnitRow * stride - gap + 24) : 0;
        return {
            tiles: tiles,
            appPos: appPos,
            letterY: letterY,
            letters: letters,
            contentH: contentH
        };
    }

    function jumpToLetter(letter) {
        alphaJumpOpen = false;
        if (!appGridFlick || !mosaicLayout || !mosaicLayout.letterY) return;
        const y = mosaicLayout.letterY[letter];
        if (y === undefined) return;
        const maxY = Math.max(0, appGridFlick.contentHeight - appGridFlick.height);
        appGridFlick.contentY = Math.max(0, Math.min(maxY, y));
    }

    function ensureSelectedTileVisible(idx) {
        if (!appGridFlick || !mosaicLayout || !mosaicLayout.appPos) return;
        if (idx < 0 || idx >= mosaicLayout.appPos.length) return;
        const p = mosaicLayout.appPos[idx];
        if (!p) return;
        const tileTop = p.y;
        const tileBot = p.y + p.h;
        if (tileTop < appGridFlick.contentY) {
            appGridFlick.contentY = Math.max(0, tileTop - 8);
        } else if (tileBot > appGridFlick.contentY + appGridFlick.height) {
            const maxY = Math.max(0, appGridFlick.contentHeight - appGridFlick.height);
            appGridFlick.contentY = Math.min(maxY, tileBot - appGridFlick.height + 16);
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
        const positions = mosaicLayout ? mosaicLayout.appPos : [];
        if (!positions || positions.length === 0) {
            selectedRowIndex = -1;
            return;
        }
        if (selectedRowIndex < 0 || selectedRowIndex >= positions.length || !positions[selectedRowIndex]) {
            selectedRowIndex = 0;
            ensureSelectedTileVisible(0);
            return;
        }
        const cur = positions[selectedRowIndex];
        let bestIdx = selectedRowIndex;
        let bestScore = 1e12;
        for (let i = 0; i < positions.length; i++) {
            const p = positions[i];
            if (!p || i === selectedRowIndex) continue;
            const dy = p.cy - cur.cy;
            if (dir > 0 && dy <= 24) continue;
            if (dir < 0 && dy >= -24) continue;
            const ady = Math.abs(dy);
            const adx = Math.abs(p.cx - cur.cx);
            const score = ady * 2.2 + adx;
            if (score < bestScore) {
                bestScore = score;
                bestIdx = i;
            }
        }
        selectedRowIndex = bestIdx;
        ensureSelectedTileVisible(bestIdx);
    }

    onSearchModelChanged: {
        alphaJumpOpen = false;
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
            if (root.alphaJumpOpen) {
                root.alphaJumpOpen = false;
            } else if (ThemeState.startEditMode) {
                ThemeState.startEditMode = false;
            } else if (ThemeState.searchOpen) {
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

            // Edit Layout Controls (Hybrid Metro chromeless icon -> live DONE / RESET bar)
            Row {
                visible: ThemeState.activeTab === "start" && !ThemeState.searchOpen
                spacing: 8
                Layout.alignment: Qt.AlignVCenter

                Rectangle {
                    visible: ThemeState.startEditMode && ThemeState.startLayout !== null
                    width: resetLayLbl.implicitWidth + 22
                    height: 34
                    radius: 0
                    color: resetLayMa.containsMouse ? "#e51400" : ThemeState.surface2

                    Text {
                        id: resetLayLbl
                        anchors.centerIn: parent
                        text: "RESET LAYOUT"
                        color: resetLayMa.containsMouse ? "#ffffff" : ThemeState.text
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.letterSpacing: 0.8
                    }

                    MouseArea {
                        id: resetLayMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.resetStartLayout()
                    }
                }

                Rectangle {
                    visible: ThemeState.startEditMode
                    width: doneLayLbl.implicitWidth + 26
                    height: 34
                    radius: 0
                    color: ThemeState.hiAccent

                    Text {
                        id: doneLayLbl
                        anchors.centerIn: parent
                        text: "DONE"
                        color: ThemeState.hiAccentText
                        font.family: ThemeState.fontFamily
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.letterSpacing: 1.0
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.startEditMode = false
                    }
                }

                Item {
                    visible: !ThemeState.startEditMode
                    width: 36
                    height: 36

                    Image {
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        sourceSize: Qt.size(40, 40)
                        opacity: editLayMa.containsMouse ? 1.0 : 0.72
                        source: MetroIcons.glyph("application", editLayMa.containsMouse ? ThemeState.hiAccent : ThemeState.text)
                    }

                    MouseArea {
                        id: editLayMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: ThemeState.startEditMode = true
                    }
                }
            }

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
                        visible: ThemeState.avatarPath.length > 0 && status === Image.Ready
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
                    id: startGroupsRow
                    visible: !ThemeState.searchOpen
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 32

                    function packGroup(items, availW, availH) {
                        const gap = 12;
                        if (!items || items.length === 0 || availW < 40 || availH < 40) {
                            return { tiles: [], contentH: availH };
                        }
                        let r = 0;
                        let c = 0;
                        const placed = [];
                        for (let i = 0; i < items.length; i++) {
                            const it = items[i];
                            const sp = (it.span === 2) ? 2 : 1;
                            if (sp === 2 && c > 0) {
                                r++;
                                c = 0;
                            }
                            placed.push({
                                id: it.id,
                                span: sp,
                                row: r,
                                col: c,
                                idx: i,
                                count: items.length
                            });
                            c += sp;
                            if (c >= 2) {
                                r++;
                                c = 0;
                            }
                        }
                        const totalRows = Math.max(1, c > 0 ? (r + 1) : r);
                        const visibleRows = 4;
                        const rowH = Math.max(110, Math.floor((availH - (visibleRows - 1) * gap) / visibleRows));
                        const colW = (availW - gap) / 2.0;

                        const out = [];
                        for (let i = 0; i < placed.length; i++) {
                            const p = placed[i];
                            out.push({
                                id: p.id,
                                span: p.span,
                                idx: p.idx,
                                count: p.count,
                                x: Math.round(p.col * (colW + gap)),
                                y: Math.round(p.row * (rowH + gap)),
                                w: Math.round(p.span === 2 ? availW : colW),
                                h: rowH
                            });
                        }
                        const contentH = totalRows * rowH + (totalRows - 1) * gap;
                        return { tiles: out, contentH: Math.max(availH, contentH) };
                    }

                    function tileCompFor(tileId) {
                        switch (tileId) {
                            case "tile_clock":     return compTileClock;
                            case "tile_ram":       return compTileRam;
                            case "tile_cpu":       return compTileCpu;
                            case "tile_weather":   return compTileWeather;
                            case "tile_music":     return compTileMusic;
                            case "tile_disk":      return compTileDisk;
                            case "tile_small4":    return compTileSmall4;
                            case "slot_alacritty": return compSlotAlacritty;
                            case "slot_dolphin":   return compSlotDolphin;
                            case "slot_firefox":   return compSlotFirefox;
                            case "slot_cachy":     return compSlotCachy;
                            case "slot_discord":   return compSlotDiscord;
                            case "slot_octopi":    return compSlotOctopi;
                            default:               return null;
                        }
                    }

                    // === 12 REUSABLE START SCREEN TILE COMPONENTS ===
                    Component {
                        id: compTileClock
                        MetroTile {
                            id: clockTile
                            property int tileSpan: 2
                            readonly property bool isWide: tileSpan === 2
                            anchors.fill: parent
                            tileColor: ThemeState.hiAccent
                            label: "Calendar"
                            onClicked: ThemeState.showToast(SystemState.dateStr)

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: -10
                                anchors.left: parent.left
                                anchors.right: parent.right
                                spacing: clockTile.isWide ? 6 : 4

                                Text {
                                    text: SystemState.timeStr
                                    color: ThemeState.hiAccentText
                                    font.family: ThemeState.fontLight
                                    font.pixelSize: clockTile.isWide ? 72 : 46
                                    font.weight: Font.ExtraLight
                                }

                                Text {
                                    text: SystemState.dateStr
                                    color: ThemeState.hiAccentSubText
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: clockTile.isWide ? 20 : 13
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                            }
                        }
                    }

                    Component {
                        id: compTileRam
                        MetroTile {
                            id: ramTile
                            property int tileSpan: 1
                            readonly property bool isWide: tileSpan === 2
                            anchors.fill: parent
                            tileColor: ThemeState.tileTeal
                            onClicked: ThemeState.launchTerminal(["btop"], "System Monitor")

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: ramTile.isWide ? 10 : 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    Column {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Text {
                                            text: SystemState.ramUsedGb
                                            color: ramTile.fgColor
                                            font.family: ThemeState.fontLight
                                            font.pixelSize: ramTile.isWide ? 52 : 36
                                            font.weight: Font.Light
                                        }
                                        Text {
                                            text: SystemState.zramActive ? "RAM used (zram)" : "RAM used"
                                            color: ramTile.fgColor
                                            opacity: 0.90
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: ramTile.isWide ? 16 : 13
                                            elide: Text.ElideRight
                                            width: parent.width
                                        }
                                    }
                                    Rectangle {
                                        visible: ramTile.isWide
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
                                    height: 6
                                    color: Qt.rgba(1, 1, 1, 0.25)
                                    Rectangle {
                                        width: parent.width * Math.min(1, SystemState.ramPercent / 100.0)
                                        height: parent.height
                                        color: ramTile.fgColor
                                    }
                                }
                            }

                            Text {
                                anchors.left: parent.left
                                anchors.bottom: parent.bottom
                                anchors.leftMargin: -2
                                anchors.bottomMargin: -6
                                text: ramTile.isWide ? "Memory" : "RAM"
                                color: ramTile.fgColor
                                opacity: 0.95
                                font.family: ThemeState.fontFamily
                                font.pixelSize: ramTile.isWide ? 16 : 15
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.rightMargin: -2
                                anchors.bottomMargin: -5
                                text: SystemState.ramPercent + "%"
                                color: ramTile.fgColor
                                opacity: 0.86
                                font.family: ThemeState.fontMono
                                font.pixelSize: ramTile.isWide ? 13 : 12
                            }
                        }
                    }

                    Component {
                        id: compTileCpu
                        MetroTile {
                            id: cpuTile
                            property int tileSpan: 1
                            readonly property bool isWide: tileSpan === 2
                            anchors.fill: parent
                            tileColor: ThemeState.tileEmerald
                            onClicked: ThemeState.launchTerminal(["btop"], "System Monitor")

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: cpuTile.isWide ? 10 : 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    Column {
                                        Layout.fillWidth: true
                                        spacing: 2
                                        Text {
                                            text: SystemState.cpuPercent + "%"
                                            color: cpuTile.fgColor
                                            font.family: ThemeState.fontLight
                                            font.pixelSize: cpuTile.isWide ? 52 : 36
                                            font.weight: Font.Light
                                        }
                                        Text {
                                            text: (cpuTile.isWide ? "CPU load  " : "Temp  ") + SystemState.cpuTempC + "°C"
                                                + (cpuTile.isWide && SystemState.cpuFanRpm > 0 ? ("  " + SystemState.cpuFanRpm + " rpm") : "")
                                            color: cpuTile.fgColor
                                            opacity: 0.90
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: cpuTile.isWide ? 16 : 13
                                            elide: Text.ElideRight
                                            width: parent.width
                                        }
                                    }
                                    Rectangle {
                                        visible: cpuTile.isWide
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
                                    height: 6
                                    color: Qt.rgba(1, 1, 1, 0.25)
                                    Rectangle {
                                        width: parent.width * Math.min(1, SystemState.cpuPercent / 100.0)
                                        height: parent.height
                                        color: cpuTile.fgColor
                                    }
                                }
                            }

                            Text {
                                anchors.left: parent.left
                                anchors.bottom: parent.bottom
                                anchors.leftMargin: -2
                                anchors.bottomMargin: -6
                                text: cpuTile.isWide ? "CPU Performance" : "CPU"
                                color: cpuTile.fgColor
                                opacity: 0.95
                                font.family: ThemeState.fontFamily
                                font.pixelSize: cpuTile.isWide ? 16 : 15
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                anchors.rightMargin: -2
                                anchors.bottomMargin: -5
                                text: "up " + SystemState.uptimeText
                                color: cpuTile.fgColor
                                opacity: 0.86
                                font.family: ThemeState.fontMono
                                font.pixelSize: cpuTile.isWide ? 13 : 12
                            }
                        }
                    }

                    Component {
                        id: compSlotAlacritty
                        AppSlotTile {
                            property int tileSpan: 1
                            anchors.fill: parent
                            slotId: "slot_alacritty"
                            defaultLabel: "Alacritty"
                            defaultColor: "#2b579a"
                            defaultShowBorder: false
                            defaultSvgSource: MetroIcons.alacritty("#ffffff")
                            onDefaultTriggered: ThemeState.launchTerminal([], "Terminal")
                        }
                    }

                    Component {
                        id: compSlotDolphin
                        AppSlotTile {
                            property int tileSpan: 1
                            anchors.fill: parent
                            slotId: "slot_dolphin"
                            defaultLabel: "Dolphin"
                            defaultColor: ThemeState.hiAccent
                            defaultSvgSource: MetroIcons.dolphin(ThemeState.hiAccentText)
                            onDefaultTriggered: ThemeState.launchCommand([ThemeState.defaultFileManager], "Files")
                        }
                    }

                    Component {
                        id: compSlotFirefox
                        AppSlotTile {
                            property int tileSpan: 1
                            anchors.fill: parent
                            slotId: "slot_firefox"
                            defaultLabel: "Firefox"
                            defaultColor: ThemeState.tileCobalt
                            defaultSvgSource: MetroIcons.firefoxFile()
                            onDefaultTriggered: ThemeState.launchCommand(["firefox"], "Firefox")
                        }
                    }

                    Component {
                        id: compSlotCachy
                        AppSlotTile {
                            property int tileSpan: 1
                            anchors.fill: parent
                            slotId: "slot_cachy"
                            defaultLabel: "CachyOS Hello"
                            defaultColor: ThemeState.tileIndigo
                            defaultSvgSource: MetroIcons.cachyos("#ffffff")
                            onDefaultTriggered: ThemeState.launchCommand(["cachyos-hello"], "CachyOS Hello")
                        }
                    }

                    Component {
                        id: compTileWeather
                        FlipTile {
                            id: wFlip
                            property int tileSpan: 2
                            readonly property bool isWide: tileSpan === 2
                            anchors.fill: parent
                            tileColor: ThemeState.tileCobalt
                            phaseDelayMs: 4200
                            onClicked: {
                                WeatherService.refresh();
                                ThemeState.showToast("Updating weather...");
                            }
                            onRightClicked: {
                                ThemeState.activeTab = "system";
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
                                            font.pixelSize: wFlip.isWide ? 66 : 42
                                            font.weight: Font.ExtraLight
                                        }
                                        Text {
                                            text: WeatherService.conditionText
                                            color: "#ffffff"
                                            opacity: 0.92
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: wFlip.isWide ? 18 : 13
                                            elide: Text.ElideRight
                                            width: parent.width
                                        }
                                    }

                                    Image {
                                        width: wFlip.isWide ? 64 : 40
                                        height: wFlip.isWide ? 64 : 40
                                        opacity: 0.92
                                        sourceSize: Qt.size(64, 64)
                                        source: {
                                            const c = WeatherService.wmoCode;
                                            const day = WeatherService.isDay;
                                            if (c >= 95) {
                                                return MetroIcons.glyph("weather-thunder", "#ffffff");
                                            } else if ((c >= 51 && c <= 67) || (c >= 80 && c <= 82)) {
                                                return MetroIcons.glyph("weather-rain", "#ffffff");
                                            } else if ((c >= 71 && c <= 77) || c === 85 || c === 86) {
                                                return MetroIcons.glyph("weather-snow", "#ffffff");
                                            } else if (c === 45 || c === 48) {
                                                return MetroIcons.glyph("weather-fog", "#ffffff");
                                            } else if (c === 3) {
                                                return MetroIcons.glyph("weather-cloudy", "#ffffff");
                                            } else if (c === 2) {
                                                return MetroIcons.glyph(day ? "weather-partly-day" : "weather-partly-night", "#ffffff");
                                            } else {
                                                return MetroIcons.glyph(day ? "sun" : "moon", "#ffffff");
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
                                    font.pixelSize: wFlip.isWide ? 16 : 14
                                }
                            ]

                            backContent: [
                                RowLayout {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.verticalCenterOffset: -10
                                    spacing: wFlip.isWide ? 12 : 6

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
                                                font.pixelSize: wFlip.isWide ? 15 : 12
                                            }
                                            Text {
                                                text: modelData.temp
                                                color: "#ffffff"
                                                font.family: ThemeState.fontLight
                                                font.pixelSize: wFlip.isWide ? 40 : 22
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
                                    font.pixelSize: wFlip.isWide ? 16 : 14
                                }
                            ]
                        }
                    }

                    Component {
                        id: compTileMusic
                        MetroTile {
                            id: musicTile
                            property int tileSpan: 2
                            readonly property bool isWide: tileSpan === 2
                            anchors.fill: parent
                            tileColor: ThemeState.tileMagenta
                            label: "Music"
                            onClicked: SystemState.toggleMediaPlay()
                            onRightClicked: ThemeState.openLyrics()

                            backgroundLayer: [
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.topMargin: 12
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    anchors.bottomMargin: 6
                                    spacing: 3

                                    Repeater {
                                        model: musicTile.isWide ? 28 : 14
                                        Item {
                                            required property int index
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true

                                            readonly property int barIdx: musicTile.isWide ? index : (index * 2)
                                            readonly property real level: (root.spectrumBars && root.spectrumBars.length > barIdx)
                                                ? (root.spectrumBars[barIdx] / 100.0)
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
                                    font.pixelSize: musicTile.isWide ? 12 : 11
                                    font.letterSpacing: 1.4
                                    font.weight: Font.DemiBold
                                }
                                Text {
                                    text: SystemState.musicTitle
                                    color: "#ffffff"
                                    font.family: ThemeState.fontLight
                                    font.pixelSize: musicTile.isWide ? 32 : 21
                                    font.weight: Font.Light
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                                Text {
                                    text: SystemState.musicSub
                                    color: "#ffffff"
                                    opacity: 0.90
                                    font.family: ThemeState.fontFamily
                                    font.pixelSize: musicTile.isWide ? 15 : 12
                                    elide: Text.ElideRight
                                    width: parent.width
                                }
                            }
                        }
                    }

                    Component {
                        id: compTileDisk
                        FlipTile {
                            property int tileSpan: 1
                            anchors.fill: parent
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
                                    source: MetroIcons.glyph(SystemState.wifiConnected ? "wifi" : "wifi-off", "#ffffff")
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
                    }

                    Component {
                        id: compTileSmall4
                        GridLayout {
                            property int tileSpan: 1
                            anchors.fill: parent
                            columns: tileSpan === 2 ? 4 : 2
                            rows: tileSpan === 2 ? 1 : 2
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
                                defaultSvgSource: MetroIcons.glyph("package", "#ffffff")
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
                                defaultSvgSource: MetroIcons.glyph("gallery", "#ffffff")
                                onDefaultTriggered: ThemeState.openFolder(Quickshell.env("HOME") + "/Pictures", "Gallery")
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

                                Image {
                                    anchors.centerIn: parent
                                    anchors.verticalCenterOffset: -8
                                    width: 48
                                    height: 48
                                    sourceSize: Qt.size(96, 96)
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    source: {
                                        const pct = SystemState.batteryPercent;
                                        const g = SystemState.isCharging
                                            ? "battery-charging"
                                            : (pct <= 5
                                                ? "battery-empty"
                                                : (pct <= 20
                                                    ? "battery-low"
                                                    : (pct <= 45
                                                        ? "battery-quarter"
                                                        : (pct <= 75 ? "battery-half" : "battery-full"))));
                                        return MetroIcons.glyph(g, batteryTile.fgColor);
                                    }
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.leftMargin: 0
                                    anchors.bottomMargin: -1
                                    text: !SystemState.onBattery
                                        ? (SystemState.batteryPercent + "%  " + (SystemState.batteryTimeText || "On AC"))
                                        : (SystemState.batteryPercent + "%  " + (SystemState.batteryTimeText || SystemState.batteryStatusText))
                                    color: batteryTile.fgColor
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
                                defaultSvgSource: MetroIcons.glyph("lock", "#ffffff")
                                onDefaultTriggered: {
                                    ThemeState.closeStart();
                                    Quickshell.execDetached(["qs", "ipc", "-c", "metro", "call", "metro", "lockScreen"]);
                                }
                            }
                        }
                    }

                    Component {
                        id: compSlotDiscord
                        AppSlotTile {
                            property int tileSpan: 1
                            anchors.fill: parent
                            slotId: "slot_discord"
                            defaultLabel: "Discord"
                            defaultIconName: "discord"
                            defaultColor: ThemeState.tileIndigo
                            defaultSvgSource: MetroIcons.discord("#ffffff")
                            onDefaultTriggered: ThemeState.launchTileAppByName("discord", ["discord"], "Discord")
                        }
                    }

                    Component {
                        id: compSlotOctopi
                        AppSlotTile {
                            property int tileSpan: 1
                            anchors.fill: parent
                            slotId: "slot_octopi"
                            defaultLabel: "Octopi"
                            defaultColor: ThemeState.tileEmerald
                            defaultSvgSource: MetroIcons.octopi("#ffffff")
                            onDefaultTriggered: ThemeState.launchCommand(["octopi"], "Octopi Package Manager")
                        }
                    }

                    // === EDIT MODE OVERLAY ON EACH START SCREEN TILE ===
                    Component {
                        id: compTileEditOverlay
                        Rectangle {
                            id: editOv
                            property string tileId: ""
                            property int tileSpan: 1
                            property int tileIdx: 0
                            property int tileCount: 1
                            anchors.fill: parent
                            z: 30
                            radius: 0
                            color: Qt.rgba(0, 0, 0, 0.22)
                            border.width: 2
                            border.color: ThemeState.hiAccent

                            MouseArea {
                                anchors.fill: parent
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: function(mouse) { mouse.accepted = true; }
                            }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: 34
                                radius: 0
                                color: Qt.rgba(0, 0, 0, 0.84)

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    spacing: 4

                                    Rectangle {
                                        Layout.preferredWidth: 28
                                        Layout.preferredHeight: 24
                                        radius: 0
                                        opacity: editOv.tileIdx > 0 ? 1.0 : 0.30
                                        color: eLeftMa.containsMouse && editOv.tileIdx > 0 ? ThemeState.hiAccent : "transparent"

                                        Image {
                                            anchors.centerIn: parent
                                            width: 14; height: 14; sourceSize: Qt.size(28, 28)
                                            source: MetroIcons.glyph("chevron-left", eLeftMa.containsMouse && editOv.tileIdx > 0 ? ThemeState.hiAccentText : "#ffffff")
                                        }

                                        MouseArea {
                                            id: eLeftMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: editOv.tileIdx > 0
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: ThemeState.moveStartTile(editOv.tileId, -1)
                                        }
                                    }

                                    Rectangle {
                                        Layout.preferredWidth: 28
                                        Layout.preferredHeight: 24
                                        radius: 0
                                        opacity: editOv.tileIdx < editOv.tileCount - 1 ? 1.0 : 0.30
                                        color: eRightMa.containsMouse && editOv.tileIdx < editOv.tileCount - 1 ? ThemeState.hiAccent : "transparent"

                                        Image {
                                            anchors.centerIn: parent
                                            width: 14; height: 14; sourceSize: Qt.size(28, 28)
                                            source: MetroIcons.glyph("chevron-right", eRightMa.containsMouse && editOv.tileIdx < editOv.tileCount - 1 ? ThemeState.hiAccentText : "#ffffff")
                                        }

                                        MouseArea {
                                            id: eRightMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            enabled: editOv.tileIdx < editOv.tileCount - 1
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: ThemeState.moveStartTile(editOv.tileId, 1)
                                        }
                                    }

                                    Rectangle {
                                        Layout.preferredWidth: 32
                                        Layout.preferredHeight: 24
                                        radius: 0
                                        color: eSwapMa.containsMouse ? ThemeState.hiAccent : "transparent"

                                        Image {
                                            anchors.centerIn: parent
                                            width: 14; height: 14; sourceSize: Qt.size(28, 28)
                                            source: MetroIcons.glyph("split-screen", eSwapMa.containsMouse ? ThemeState.hiAccentText : "#ffffff")
                                        }

                                        MouseArea {
                                            id: eSwapMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: ThemeState.swapStartTileGroup(editOv.tileId)
                                        }
                                    }

                                    Item { Layout.fillWidth: true }

                                    Rectangle {
                                        Layout.preferredWidth: szLbl.implicitWidth + 14
                                        Layout.preferredHeight: 24
                                        radius: 0
                                        color: eSzMa.containsMouse ? ThemeState.hiAccent : Qt.rgba(1, 1, 1, 0.16)

                                        Text {
                                            id: szLbl
                                            anchors.centerIn: parent
                                            text: editOv.tileSpan === 2 ? "1×1" : "2×1"
                                            color: eSzMa.containsMouse ? ThemeState.hiAccentText : "#ffffff"
                                            font.family: ThemeState.fontMono
                                            font.pixelSize: 11
                                            font.weight: Font.Bold
                                        }

                                        MouseArea {
                                            id: eSzMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: ThemeState.setStartTileSpan(editOv.tileId, editOv.tileSpan === 2 ? 1 : 2)
                                        }
                                    }
                                }
                            }
                        }
                    }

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

                        Flickable {
                            id: g1Flick
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            flickableDirection: Flickable.VerticalFlick
                            boundsBehavior: Flickable.StopAtBounds
                            readonly property var packed: startGroupsRow.packGroup(
                                ThemeState.effectiveStartLayout.group1,
                                width,
                                height
                            )
                            contentWidth: width
                            contentHeight: packed.contentH
                            interactive: packed.contentH > height + 2

                            WheelHandler {
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                enabled: g1Flick.contentHeight > g1Flick.height + 2
                                onWheel: function(ev) {
                                    const maxY = Math.max(0, g1Flick.contentHeight - g1Flick.height);
                                    let dy = ev.pixelDelta.y;
                                    if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 90.0;
                                    g1Flick.contentY = Math.max(0, Math.min(maxY, g1Flick.contentY - dy));
                                    ev.accepted = true;
                                }
                            }

                            Item {
                                width: g1Flick.width
                                height: g1Flick.packed.contentH

                                Repeater {
                                    model: g1Flick.packed.tiles

                                    Item {
                                        id: g1TileWrap
                                        required property var modelData
                                        x: modelData.x
                                        y: modelData.y
                                        width: modelData.w
                                        height: modelData.h

                                        Loader {
                                            id: g1TileLoader
                                            anchors.fill: parent
                                            sourceComponent: startGroupsRow.tileCompFor(g1TileWrap.modelData.id)
                                            onLoaded: {
                                                if (item && item.hasOwnProperty("tileSpan")) item.tileSpan = g1TileWrap.modelData.span;
                                            }
                                            Binding {
                                                target: g1TileLoader.item
                                                property: "tileSpan"
                                                value: g1TileWrap.modelData.span
                                                when: g1TileLoader.item !== null && g1TileLoader.item.hasOwnProperty("tileSpan")
                                            }
                                        }

                                        Loader {
                                            id: g1EditLoader
                                            anchors.fill: parent
                                            active: ThemeState.startEditMode
                                            sourceComponent: compTileEditOverlay
                                            onLoaded: {
                                                item.tileId = g1TileWrap.modelData.id;
                                                item.tileSpan = g1TileWrap.modelData.span;
                                                item.tileIdx = g1TileWrap.modelData.idx;
                                                item.tileCount = g1TileWrap.modelData.count;
                                            }
                                            Binding { target: g1EditLoader.item; property: "tileId";    value: g1TileWrap.modelData.id;    when: g1EditLoader.item !== null }
                                            Binding { target: g1EditLoader.item; property: "tileSpan";  value: g1TileWrap.modelData.span;  when: g1EditLoader.item !== null }
                                            Binding { target: g1EditLoader.item; property: "tileIdx";   value: g1TileWrap.modelData.idx;   when: g1EditLoader.item !== null }
                                            Binding { target: g1EditLoader.item; property: "tileCount"; value: g1TileWrap.modelData.count; when: g1EditLoader.item !== null }
                                        }
                                    }
                                }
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

                        Flickable {
                            id: g2Flick
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            flickableDirection: Flickable.VerticalFlick
                            boundsBehavior: Flickable.StopAtBounds
                            readonly property var packed: startGroupsRow.packGroup(
                                ThemeState.effectiveStartLayout.group2,
                                width,
                                height
                            )
                            contentWidth: width
                            contentHeight: packed.contentH
                            interactive: packed.contentH > height + 2

                            WheelHandler {
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                enabled: g2Flick.contentHeight > g2Flick.height + 2
                                onWheel: function(ev) {
                                    const maxY = Math.max(0, g2Flick.contentHeight - g2Flick.height);
                                    let dy = ev.pixelDelta.y;
                                    if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 90.0;
                                    g2Flick.contentY = Math.max(0, Math.min(maxY, g2Flick.contentY - dy));
                                    ev.accepted = true;
                                }
                            }

                            Item {
                                width: g2Flick.width
                                height: g2Flick.packed.contentH

                                Repeater {
                                    model: g2Flick.packed.tiles

                                    Item {
                                        id: g2TileWrap
                                        required property var modelData
                                        x: modelData.x
                                        y: modelData.y
                                        width: modelData.w
                                        height: modelData.h

                                        Loader {
                                            id: g2TileLoader
                                            anchors.fill: parent
                                            sourceComponent: startGroupsRow.tileCompFor(g2TileWrap.modelData.id)
                                            onLoaded: {
                                                if (item && item.hasOwnProperty("tileSpan")) item.tileSpan = g2TileWrap.modelData.span;
                                            }
                                            Binding {
                                                target: g2TileLoader.item
                                                property: "tileSpan"
                                                value: g2TileWrap.modelData.span
                                                when: g2TileLoader.item !== null && g2TileLoader.item.hasOwnProperty("tileSpan")
                                            }
                                        }

                                        Loader {
                                            id: g2EditLoader
                                            anchors.fill: parent
                                            active: ThemeState.startEditMode
                                            sourceComponent: compTileEditOverlay
                                            onLoaded: {
                                                item.tileId = g2TileWrap.modelData.id;
                                                item.tileSpan = g2TileWrap.modelData.span;
                                                item.tileIdx = g2TileWrap.modelData.idx;
                                                item.tileCount = g2TileWrap.modelData.count;
                                            }
                                            Binding { target: g2EditLoader.item; property: "tileId";    value: g2TileWrap.modelData.id;    when: g2EditLoader.item !== null }
                                            Binding { target: g2EditLoader.item; property: "tileSpan";  value: g2TileWrap.modelData.span;  when: g2EditLoader.item !== null }
                                            Binding { target: g2EditLoader.item; property: "tileIdx";   value: g2TileWrap.modelData.idx;   when: g2EditLoader.item !== null }
                                            Binding { target: g2EditLoader.item; property: "tileCount"; value: g2TileWrap.modelData.count; when: g2EditLoader.item !== null }
                                        }
                                    }
                                }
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

                    // Full-Page Continuous Packed Metro Mosaic (interlocking 1x1 / 2x2 / 4x2 / 4x4 + inline A-Z letter tiles)
                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        Flickable {
                            id: appGridFlick
                            anchors.fill: parent
                            clip: true
                            flickableDirection: Flickable.VerticalFlick
                            contentWidth: width
                            contentHeight: Math.max(root.mosaicLayout.contentH + 24, height)
                            boundsBehavior: Flickable.StopAtBounds
                            visible: root.mosaicLayout.tiles.length > 0 && !root.alphaJumpOpen

                            WheelHandler {
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                onWheel: function(ev) {
                                    const maxY = Math.max(0, appGridFlick.contentHeight - appGridFlick.height);
                                    if (maxY <= 0) return;
                                    let dy = ev.pixelDelta.y;
                                    if (dy === 0) dy = (ev.angleDelta.y / 120.0) * 115.0;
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

                            Item {
                                id: mosaicCanvas
                                x: 6
                                y: 6
                                width: appGridFlick.width - 24
                                height: root.mosaicLayout.contentH

                                Repeater {
                                    model: root.mosaicLayout.tiles

                                    Rectangle {
                                        id: mTile
                                        required property var modelData
                                        readonly property bool isLetter: modelData.kind === "letter"
                                        readonly property bool isSmall: !isLetter && modelData.gw === 1 && modelData.gh === 1
                                        readonly property bool isMiniWide: !isLetter && modelData.gw === 2 && modelData.gh === 1
                                        readonly property bool isLarge: !isLetter && modelData.gw >= 4 && modelData.gh >= 4
                                        readonly property bool isSelected: !isLetter && modelData.flatIndex === root.selectedRowIndex
                                        readonly property bool isActive: isSelected || mTileM.containsMouse

                                        x: modelData.x
                                        y: modelData.y
                                        width: modelData.w
                                        height: modelData.h
                                        radius: 0
                                        z: isActive ? 10 : 0
                                        color: isLetter
                                            ? ThemeState.hiAccent
                                            : (ThemeState.monochromeMode
                                                ? (isActive ? ThemeState.hiAccent : ThemeState.surface)
                                                : modelData.tileColor)
                                        border.width: isActive
                                            ? 2
                                            : (ThemeState.monochromeMode ? 1 : 0)
                                        border.color: isActive
                                            ? (ThemeState.monochromeMode ? ThemeState.hiAccent : "#ffffff")
                                            : (ThemeState.darkTheme ? "#2c2c2c" : "#d0d0d0")
                                        scale: mTileM.pressed ? 0.97 : (isActive ? 1.03 : 1.0)

                                        Behavior on scale {
                                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                        }

                                        // --- INLINE A-Z LETTER TILE (tap to open Windows Phone A-Z Jump Grid!) ---
                                        Text {
                                            visible: mTile.isLetter
                                            anchors.left: parent.left
                                            anchors.bottom: parent.bottom
                                            anchors.leftMargin: 14
                                            anchors.bottomMargin: 8
                                            text: mTile.modelData.letter || ""
                                            color: ThemeState.hiAccentText
                                            font.family: ThemeState.fontLight
                                            font.pixelSize: Math.min(54, Math.max(30, Math.round(mTile.height * 0.38)))
                                            font.weight: Font.Light
                                        }

                                        // --- APP TILE CONTENT ---
                                        Rectangle {
                                            visible: !mTile.isLetter && mTile.modelData.entry && ThemeState.isPinned(mTile.modelData.entry.id || mTile.modelData.entry.name)
                                            anchors.top: parent.top
                                            anchors.right: parent.right
                                            anchors.topMargin: mTile.isSmall ? 6 : 10
                                            anchors.rightMargin: mTile.isSmall ? 6 : 10
                                            width: mTile.isSmall ? 5 : 6
                                            height: mTile.isSmall ? 5 : 6
                                            radius: 0
                                            color: ThemeState.monochromeMode
                                                ? (mTile.isActive ? ThemeState.hiAccentText : ThemeState.hiAccent)
                                                : "#ffffff"
                                        }

                                        // --- MINI-WIDE 2x1 COMPACT HORIZONTAL LAYOUT ---
                                        RowLayout {
                                            visible: mTile.isMiniWide && mTile.modelData.entry !== null
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 10

                                            MetroAppIcon {
                                                iconName: mTile.modelData.entry ? (mTile.modelData.entry.icon || "") : ""
                                                appName: mTile.modelData.entry ? (mTile.modelData.entry.name || "") : ""
                                                iconSize: 32
                                                iconColor: ThemeState.monochromeMode
                                                    ? (mTile.isActive ? ThemeState.hiAccentText : ThemeState.text)
                                                    : "#ffffff"
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                text: mTile.modelData.entry ? (mTile.modelData.entry.name || "") : ""
                                                textFormat: Text.PlainText
                                                color: ThemeState.monochromeMode
                                                    ? (mTile.isActive ? ThemeState.hiAccentText : ThemeState.text)
                                                    : "#ffffff"
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 12
                                                font.weight: mTile.isActive ? Font.DemiBold : Font.Normal
                                                maximumLineCount: 2
                                                wrapMode: Text.Wrap
                                                elide: Text.ElideRight
                                            }
                                        }

                                        MetroAppIcon {
                                            visible: !mTile.isLetter && !mTile.isMiniWide && mTile.modelData.entry !== null
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            anchors.verticalCenter: parent.verticalCenter
                                            anchors.verticalCenterOffset: mTile.isSmall ? 0 : -12
                                            iconName: mTile.modelData.entry ? (mTile.modelData.entry.icon || "") : ""
                                            appName: mTile.modelData.entry ? (mTile.modelData.entry.name || "") : ""
                                            iconSize: mTile.isSmall ? 34 : (mTile.isLarge ? 72 : 48)
                                            iconColor: ThemeState.monochromeMode
                                                ? (mTile.isActive ? ThemeState.hiAccentText : ThemeState.text)
                                                : "#ffffff"
                                        }

                                        Text {
                                            visible: !mTile.isLetter && !mTile.isSmall && !mTile.isMiniWide && mTile.modelData.entry !== null
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.leftMargin: 12
                                            anchors.rightMargin: 12
                                            anchors.bottomMargin: 10
                                            text: mTile.modelData.entry ? (mTile.modelData.entry.name || "") : ""
                                            textFormat: Text.PlainText
                                            color: ThemeState.monochromeMode
                                                ? (mTile.isActive ? ThemeState.hiAccentText : ThemeState.text)
                                                : "#ffffff"
                                            font.family: ThemeState.fontFamily
                                            font.pixelSize: mTile.isLarge ? 15 : 13
                                            font.weight: mTile.isActive ? Font.DemiBold : Font.Normal
                                            elide: Text.ElideRight
                                        }

                                        // Subtle bottom label overlay when hovering/selecting a 1x1 Small tile
                                        Rectangle {
                                            visible: mTile.isSmall && mTile.isActive && mTile.modelData.entry !== null
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            height: 20
                                            radius: 0
                                            color: Qt.rgba(0, 0, 0, 0.72)

                                            Text {
                                                anchors.fill: parent
                                                anchors.leftMargin: 4
                                                anchors.rightMargin: 4
                                                verticalAlignment: Text.AlignVCenter
                                                horizontalAlignment: Text.AlignHCenter
                                                text: mTile.modelData.entry ? (mTile.modelData.entry.name || "") : ""
                                                textFormat: Text.PlainText
                                                color: "#ffffff"
                                                font.family: ThemeState.fontFamily
                                                font.pixelSize: 10
                                                elide: Text.ElideRight
                                            }
                                        }

                                        MouseArea {
                                            id: mTileM
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            propagateComposedEvents: true
                                            cursorShape: Qt.PointingHandCursor
                                            onEntered: {
                                                if (!mTile.isLetter) root.selectedRowIndex = mTile.modelData.flatIndex;
                                            }
                                            onClicked: function(mouse) {
                                                if (mTile.isLetter) {
                                                    root.alphaJumpOpen = true;
                                                    return;
                                                }
                                                const e = mTile.modelData.entry;
                                                if (!e) return;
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

                        // Windows Phone A–Z Jump Overlay (opened by clicking any Letter Tile!)
                        Item {
                            visible: root.alphaJumpOpen
                            anchors.fill: parent

                            MouseArea {
                                anchors.fill: parent
                                onClicked: root.alphaJumpOpen = false
                            }

                            Grid {
                                anchors.centerIn: parent
                                columns: 7
                                spacing: 10

                                Repeater {
                                    model: ["★", "#", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z"]

                                    Rectangle {
                                        required property string modelData
                                        readonly property bool hasGroup: root.mosaicLayout.letterY[modelData] !== undefined
                                        width: 68
                                        height: 68
                                        radius: 0
                                        color: hasGroup
                                            ? (jmpM.containsMouse ? Qt.lighter(ThemeState.hiAccent, 1.15) : ThemeState.hiAccent)
                                            : ThemeState.surface
                                        opacity: hasGroup ? 1.0 : 0.28
                                        border.width: !hasGroup ? 1 : 0
                                        border.color: ThemeState.border

                                        Text {
                                            anchors.left: parent.left
                                            anchors.bottom: parent.bottom
                                            anchors.leftMargin: 10
                                            anchors.bottomMargin: 6
                                            text: modelData
                                            color: hasGroup ? ThemeState.hiAccentText : ThemeState.textMuted
                                            font.family: ThemeState.fontLight
                                            font.pixelSize: 28
                                            font.weight: Font.Light
                                        }

                                        MouseArea {
                                            id: jmpM
                                            anchors.fill: parent
                                            enabled: parent.hasGroup
                                            hoverEnabled: true
                                            cursorShape: parent.hasGroup ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: root.jumpToLetter(modelData)
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            visible: !root.alphaJumpOpen && root.searchModel.count === 0 && root.calcResult === null && root.trQuerySpec === null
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
        source: "../modals/TileEditorModal.qml"
    }
}
