pragma Singleton
import QtQuick
import Quickshell

Singleton {
    id: root

    function uri(svg) {
        return "data:image/svg+xml;utf8," + encodeURIComponent(svg);
    }

    // Logo Resmi CachyOS (dari /usr/share/icons/cachyos.svg — monokrom satu tema)
    function cachyos(color) {
        const c = color.toString();
        return uri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">' +
            '<g transform="matrix(0.14586725,0,0,0.14586725,-33.936112,-11.122661)">' +
            '<path fill="' + c + '" d="M 340.70181,142.33354 H 527.16034 L 479.95858,224.0895 H 378.83956 l -42.13335,72.97713 42.72023,73.99374 h 197.24578 l -48.40146,83.83394 H 336.69907 L 244.27316,294.80782 332.75762,141.54814 Z"/>' +
            '<circle fill="' + c + '" cx="627.52777" cy="339.7016" r="31.819033"/>' +
            '<circle fill="' + c + '" cx="546.04193" cy="272.72369" r="24.156057"/>' +
            '<circle fill="' + c + '" cx="578.63159" cy="179.49995" r="12.438524"/>' +
            '</g></svg>'
        );
    }

    // Logo Resmi Alacritty (dari /usr/share/pixmaps/Alacritty.svg — monokrom satu tema)
    function alacritty(color) {
        const c = color.toString();
        return uri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="24 -27 48 48">' +
            '<path fill="' + c + '" d="m 44.673625,-23.161141 h 6.65275 L 66.05747,13.39925 H 59.879914 L 48,-14.524464 36.120086,13.39925 H 29.94253 Z"/>' +
            '<path fill="' + c + '" fill-opacity="0.72" d="M 44.994167,1.199154 44.05107,3.4841975 C 46.585268,11.287754 46.585268,11.287754 48,18.095103 49.414732,11.287754 49.414732,11.287754 51.94893,3.4841975 L 51.005833,1.199154 48,-6.0837323 Z"/>' +
            '</svg>'
        );
    }

    // Logo Resmi Firefox (file SVG lokal murni tanpa arc command agar 100% tajam di Quickshell)
    function firefoxFile() {
        return Qt.resolvedUrl("../icons/firefox.svg");
    }

    // Logo Resmi Dolphin File Manager (dari breeze system-file-manager-symbolic.svg)
    function dolphin(color) {
        const c = color.toString();
        return uri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 32 32">' +
            '<path fill="' + c + '" d="m4 4v24h24l-1-1h-22v-13h5l3-3h14v16l1 1v-21h-10l-3-3z"/>' +
            '</svg>'
        );
    }

    // Logo Resmi Octopi (dari /usr/share/icons/hicolor/scalable/apps/octopi.svg — monokrom evenodd)
    function octopi(color) {
        const c = color.toString();
        return uri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="360" height="360" viewBox="20 25 360 360">' +
            '<path fill="' + c + '" fill-rule="evenodd" d="M 70 180 A 130 130 0 0 1 330 180 L 330 340 A 26 26 0 0 1 278 340 A 26 26 0 0 0 226 340 A 26 26 0 0 1 174 340 A 26 26 0 0 0 122 340 A 26 26 0 0 1 70 340 Z M 107 170 A 35 35 0 1 0 177 170 A 35 35 0 1 0 107 170 Z M 229 170 A 35 35 0 1 0 299 170 A 35 35 0 1 0 229 170 Z M 146 173 A 13 13 0 1 0 172 173 A 13 13 0 1 0 146 173 Z M 268 173 A 13 13 0 1 0 294 173 A 13 13 0 1 0 268 173 Z"/>' +
            '</svg>'
        );
    }

    // Logo Resmi Discord (pure cubic-bezier tanpa arc command agar 100% tajam di Quickshell)
    function discord(color) {
        const c = color.toString();
        return uri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 16 16">' +
            '<path fill="' + c + '" d="m 5.7917715,2.289565 c -0.2120809,8.9e-4 -1.9665779,0.0508 -3.8174792,1.42598 0,0 -1.974292465,3.55102 -1.974292465,7.92459 0,0 1.151652065,1.97435 4.181645365,2.0703 0,0 0.5072819,-0.60324 0.9185929,-1.12427 -1.7412179,-0.52099 -2.3993123,-1.60405 -2.3993123,-1.60405 0,0 0.1371325,0.0959 0.3839198,0.23302 0.013719,0 0.027362,0.0161 0.054799,0.0282 0.041133,0.0282 0.082276,0.0411 0.1234053,0.0685 0.3427578,0.1919 0.685508,0.34267 1.0008468,0.46616 0.5621252,0.23342 1.2339543,0.43875 2.0154453,0.58952 1.0282778,0.1919 2.2347695,0.26044 3.5509655,0.0161 0.6443885,-0.12336 1.3025275,-0.30156 1.9880465,-0.58953 0.479863,-0.17819 1.014548,-0.4387 1.576673,-0.80887 0,0 -0.685507,1.11051 -2.481566,1.61783 0.411312,0.50729 0.904893,1.09677 0.904893,1.09677 C 14.848348,13.603815 16,11.629525 16,11.643235 16,7.269625 14.025707,3.718605 14.025707,3.718605 12.065123,2.251615 10.186775,2.292745 10.186775,2.292745 l -0.1919068,0.21931 c 2.3307638,0.69918 3.4138588,1.72754 3.4138588,1.72754 -1.42588,-0.76776 -2.824307,-1.15172 -4.1267924,-1.30254 -0.9871473,-0.10966 -1.9332004,-0.0822 -2.7695327,0.0282 -0.082263,0 -0.150794,0.0161 -0.2330607,0.0282 -0.479863,0.0548 -1.6452351,0.21931 -3.1122457,0.86375 -0.5072837,0.21931 -0.8089396,0.3838 -0.8089396,0.3838 0,0 1.1242513,-1.08319 3.5921188,-1.78237 L 5.8131676,2.294155 c 0,0 -0.00726,-1.2e-4 -0.021407,-8e-5 z m -0.3487688,5.05925 c 0.7814911,0 1.4121755,0.6718 1.398466,1.50814 0,0.83633 -0.6169749,1.50814 -1.398466,1.50814 -0.7677811,0 -1.3984659,-0.67181 -1.3984659,-1.50814 0,-0.83634 0.6169745,-1.50814 1.3984659,-1.50814 z m 5.0042843,0 c 0.767782,0 1.398467,0.6718 1.398467,1.50814 0,0.83633 -0.616975,1.50814 -1.398467,1.50814 -0.7677801,0 -1.3984657,-0.67181 -1.3984657,-1.50814 0,-0.83634 0.6169745,-1.50814 1.3984657,-1.50814 z"/>' +
            '</svg>'
        );
    }

    // Logo Resmi Zen Browser (3 cincin konsentris murni SVG vektor — tajam di semua ukuran tile)
    function zenBrowser(color) {
        const c = color.toString();
        return uri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64" fill="none">' +
            '<circle cx="32" cy="32" r="25.5" stroke="' + c + '" stroke-width="5.6"/>' +
            '<circle cx="32" cy="32" r="16.2" stroke="' + c + '" stroke-width="4.0"/>' +
            '<circle cx="32" cy="32" r="8.6" stroke="' + c + '" stroke-width="2.5"/>' +
            '</svg>'
        );
    }

    // Fallback SVG bersih untuk app tanpa ikon sistem
    function genericApp(color) {
        const c = color.toString();
        return uri(
            '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="' + c + '" stroke-width="1.8">' +
            '<rect x="3" y="3" width="7" height="7"/><rect x="14" y="3" width="7" height="7"/>' +
            '<rect x="3" y="14" width="7" height="7"/><rect x="14" y="14" width="7" height="7"/>' +
            '</svg>'
        );
    }

    // Cek apakah entry/nama app punya SVG resmi monokrom khusus (data URI)
    function curatedFor(iconName, appName, color) {
        const key = ((iconName || "") + " " + (appName || "")).toLowerCase();
        if (key.includes("cachy")) return cachyos(color);
        if (key.includes("alacritty")) return alacritty(color);
        if (key.includes("dolphin")) return dolphin(color);
        if (key.includes("octopi")) return octopi(color);
        if (key.includes("discord")) return discord(color);
        if (key.includes("zen-browser") || key.includes("zen browser") || key.trim() === "zen") return zenBrowser(color);
        return "";
    }

    function isFirefox(iconName, appName) {
        const key = ((iconName || "") + " " + (appName || "")).toLowerCase();
        return key.includes("firefox");
    }
}
