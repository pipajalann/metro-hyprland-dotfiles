-- ============================================================================
-- CachyOS — Desktop Metro UI (Windows Phone-Inspired)
-- Hyprland 0.57+ Lua Configuration (~/.config/hypr/hyprland.lua)
-- ============================================================================

------------------
---- MONITORS ----
------------------
-- Laptop 1920x1080 @ 100% scaling (crisp native 1:1)
hl.monitor({
    output   = "eDP-1",
    mode     = "preferred",
    position = "0x0",
    scale    = 1,
})

-- Automatic fallback for external monitors
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = "auto",
})

---------------------
---- MY PROGRAMS ----
---------------------
local terminal    = "alacritty"
local fileManager = "dolphin"
local browser     = "zen-browser"

local function terminal_scratch_cmd(term)
    if term == "kitty" then return "kitty --class metro-scratchpad"
    elseif term == "foot" then return "foot --app-id=metro-scratchpad"
    elseif term == "ghostty" then return "ghostty --class=metro-scratchpad"
    elseif term == "wezterm" then return "wezterm start --class metro-scratchpad"
    else return term .. " --class metro-scratchpad"
    end
end

-------------------------------
---- ENVIRONMENT VARIABLES ----
-------------------------------
hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")
hl.env("QT_QPA_PLATFORM", "wayland;xcb")
hl.env("QT_STYLE_OVERRIDE", "Breeze")
hl.env("QT_QPA_PLATFORMTHEME", "kde")
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
hl.env("GDK_BACKEND", "wayland,x11")
hl.env("XDG_DATA_DIRS", "/home/pipa/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share:/usr/local/share:/usr/share")

-------------------
---- AUTOSTART ----
-------------------
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP XDG_SESSION_TYPE")
    hl.exec_cmd("quickshell -c metro")
    hl.exec_cmd("hypridle")
    -- Metro Companion PWA autostarts quietly if Tailscale is online; USB auto-mounts via metro-core + udisks2
    hl.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/remote-control.sh companion autostart")
    hl.exec_cmd("wl-paste --type text --watch /home/pipa/.local/bin/metro-core clip-store store")
    hl.exec_cmd("wl-paste --type image/png --watch /home/pipa/.local/bin/metro-core clip-store store-image-stdin")
end)

--------------------------------------
---- LOOK AND FEEL (PURE METRO)   ----
--------------------------------------
-- Flat 0px radius, zero blur, zero shadow, zero wobble, pure black + CachyOS Teal
hl.config({
    general = {
        gaps_in     = 4,
        gaps_out    = 6,
        border_size = 1,

        col = {
            active_border   = "rgb(00aba9)",
            inactive_border = "rgb(2a2a2a)",
        },

        resize_on_border = true,
        allow_tearing    = false,
        layout           = "dwindle",
    },

    decoration = {
        rounding         = 0,
        rounding_power   = 2,
        active_opacity   = 1.0,
        inactive_opacity = 1.0,

        shadow = {
            enabled = false,
        },

        blur = {
            enabled = false,
        },

        wobble = {
            enabled = false,
        },
    },

    animations = {
        enabled = true,
    },

    dwindle = {
        preserve_split = true,
    },

    misc = {
        force_default_wallpaper    = 0,
        disable_hyprland_logo      = true,
        disable_splash_rendering   = true,
        background_color           = 0x000000,
        initial_workspace_tracking = 0,
        mouse_move_enables_dpms    = true,
        key_press_enables_dpms     = true,
    },

    ecosystem = {
        no_update_news  = true,
        no_donation_nag = true,
    },

    layers = {
        allow_new_top_layers_over_existing_fullscreen = true,
    },

    xwayland = {
        force_zero_scaling = true,
    },

    cursor = {
        no_warps = true,
    },

    input = {
        kb_layout     = "us",
        follow_mouse  = 1,
        sensitivity   = 0,
        scroll_method = "2fg",

        touchpad = {
            natural_scroll       = true,
            tap_to_click         = true,
            disable_while_typing = false, -- Kept false intentionally for gaming (WASD + touchpad)
            scroll_factor        = 1.0,
        },
    },

    gestures = {
        workspace_swipe_distance           = 180,
        workspace_swipe_cancel_ratio       = 0.2,
        workspace_swipe_min_speed_to_force = 12,
        workspace_swipe_create_new         = true,
        workspace_swipe_forever            = true,
        workspace_swipe_touch              = false, -- Handled cleanly by metro-core touch-gestures (prevents stray 1-finger edge swipes)
    },
})

-- Crisp Metro animations (cubic-bezier 0.1, 0.9, 0.2, 1)
hl.curve("metro",  { type = "bezier", points = { {0.1, 0.9}, {0.2, 1.0} } })
hl.curve("linear", { type = "bezier", points = { {0, 0},     {1, 1}     } })

hl.animation({ leaf = "global",        enabled = true,  speed = 4,   bezier = "metro" })
hl.animation({ leaf = "border",        enabled = true,  speed = 3,   bezier = "metro" })
hl.animation({ leaf = "windows",       enabled = true,  speed = 3,   bezier = "metro" })
hl.animation({ leaf = "windowsIn",     enabled = true,  speed = 2.8, bezier = "metro",  style = "slide" })
hl.animation({ leaf = "windowsOut",    enabled = true,  speed = 2.0, bezier = "linear", style = "popin 87%" })
hl.animation({ leaf = "fade",          enabled = true,  speed = 2.5, bezier = "linear" })
hl.animation({ leaf = "layers",        enabled = true,  speed = 2.5, bezier = "metro" })
hl.animation({ leaf = "layersIn",      enabled = true,  speed = 2.5, bezier = "metro",  style = "fade" })
hl.animation({ leaf = "layersOut",     enabled = true,  speed = 1.8, bezier = "linear", style = "fade" })
hl.animation({ leaf = "workspaces",    enabled = true,  speed = 2.5, bezier = "metro",  style = "slide" })

-- 3-finger horizontal touchpad swipe for switching workspaces
hl.gesture({
    fingers         = 3,
    direction       = "horizontal",
    action          = "workspace",
    disable_inhibit = true,
})

-- 4-finger swipe down = Toggle Start Screen, 4-finger swipe left = Toggle Action Center
hl.gesture({
    fingers         = 4,
    direction       = "down",
    action          = function()
        hl.exec_cmd("qs ipc -c metro call metro toggleStart")
    end,
    disable_inhibit = true,
})
hl.gesture({
    fingers         = 4,
    direction       = "left",
    action          = function()
        hl.exec_cmd("qs ipc -c metro call metro toggleActionCenter")
    end,
    disable_inhibit = true,
})

---------------------
---- KEYBINDINGS ----
---------------------
local mainMod = "SUPER"

-- Start Screen, Search & Settings (Quickshell Metro IPC)
-- Note: Solo Super tap (Super_L / Super_R) is handled in `input.keyboard.key` below so touchpad scroll inertia / palm contact never cancels it!
hl.bind(mainMod .. " + SPACE", hl.dsp.exec_cmd("qs ipc -c metro call metro toggleStart"))
hl.bind(mainMod .. " + K",     hl.dsp.exec_cmd("qs ipc -c metro call metro openSearch"))
hl.bind(mainMod .. " + S",     hl.dsp.exec_cmd("qs ipc -c metro call metro openSearch"))
hl.bind(mainMod .. " + I",     hl.dsp.exec_cmd("qs ipc -c metro call metro openTheme"))

-- Helper: launch app on a fresh empty workspace if current workspace already has windows
local function exec_on_empty(cmd)
    return function()
        hl.exec_cmd("qs ipc -c metro call metro closeStart")
        local active = hl.get_active_workspace()
        if active ~= nil then
            local wins = hl.get_workspace_windows(active)
            if wins ~= nil and #wins > 0 then
                hl.dispatch(hl.dsp.focus({ workspace = "empty" }))
            end
        end
        hl.exec_cmd(cmd)
    end
end

-- 1) Solo Super Tap -> Toggle Start Screen (100% immune to touchpad scroll inertia, palm brush, & fast-typing key release overlap)
-- 2) Ctrl + Alt Chord -> Open Terminal (works for Left & Right in any order, cancelled if any 3rd key is pressed)
local superTapArmed = false
local superPressMs  = 0

local ctrlAltState = "idle" -- "idle" | "armed" | "cancelled" | "fired"
local ctrlAltCooldown = false
local ctrlAltCooldownTimer = nil
ctrlAltCooldownTimer = hl.timer(function()
    ctrlAltCooldown = false
    ctrlAltCooldownTimer:set_enabled(false)
end, { timeout = 250, type = "repeat" })
ctrlAltCooldownTimer:set_enabled(false)

hl.on("input.keyboard.key", function(keycode, timeMs, state)
    local ctrlDown = hl.is_key_down("Control_L") or hl.is_key_down("Control_R")
    local altDown  = hl.is_key_down("Alt_L")     or hl.is_key_down("Alt_R")
    local otherMod = hl.is_key_down("Super_L")   or hl.is_key_down("Super_R")
                  or hl.is_key_down("Shift_L")   or hl.is_key_down("Shift_R")

    -- === Solo Super Tap Detection (XKB keycodes: 133 = Super_L, 134 = Super_R; state: 1 = press, 0 = release) ===
    local isSuperKey = (keycode == 133 or keycode == 134)
    if isSuperKey then
        if state == 1 then
            if not ctrlDown and not altDown then
                superTapArmed = true
                superPressMs = tonumber(timeMs) or 0
            else
                superTapArmed = false
            end
        elseif state == 0 then
            if superTapArmed then
                superTapArmed = false
                local nowMs = tonumber(timeMs) or 0
                local heldMs = (superPressMs > 0 and nowMs >= superPressMs) and (nowMs - superPressMs) or 100
                if heldMs <= 500 then
                    hl.exec_cmd("qs ipc -c metro call metro toggleStart")
                end
            end
        end
    else
        -- Cancel solo Super ONLY when a NEW key is pressed (state == 1) while Super is down;
        -- trailing releases (state == 0) from fast typing right before tapping Super are safely ignored!
        if state == 1 and superTapArmed then
            superTapArmed = false
        end
    end

    -- === Ctrl + Alt Terminal Chord ===
    if otherMod then
        ctrlAltState = "cancelled"
        return
    end

    if ctrlDown and altDown then
        if ctrlAltState == "idle" then
            ctrlAltState = "armed"
        elseif ctrlAltState == "armed" then
            -- Another key event arrived while Ctrl+Alt were already held (e.g. Ctrl+Alt+T) -> cancel
            ctrlAltState = "cancelled"
        end
    else
        if ctrlAltState == "armed" then
            ctrlAltState = "fired"
            if not ctrlAltCooldown then
                ctrlAltCooldown = true
                ctrlAltCooldownTimer:set_enabled(true)
                exec_on_empty(terminal)()
            end
        end
        if not ctrlDown and not altDown then
            ctrlAltState = "idle"
        end
    end
end)

-- Core Applications
hl.bind(mainMod .. " + RETURN",         exec_on_empty(terminal))
hl.bind(mainMod .. " + SHIFT + RETURN", hl.dsp.exec_cmd(terminal)) -- Split terminal in current workspace
hl.bind(mainMod .. " + E",              exec_on_empty(fileManager))
hl.bind(mainMod .. " + T",              exec_on_empty(fileManager .. " trash:/"))
hl.bind(mainMod .. " + B",              exec_on_empty(browser))
hl.bind("CTRL + SHIFT + Escape",        exec_on_empty(terminal .. " -e btop"))

-- Window & Session Management
hl.bind(mainMod .. " + Q",          hl.dsp.window.close())
hl.bind("ALT + F4",                 hl.dsp.window.close())

-- Windows-style Alt + Tab: monitor physical Alt release at 50ms (0% CPU when inactive)
local altTabWatcher = nil
altTabWatcher = hl.timer(function()
    if not hl.is_key_down("Alt_L") and not hl.is_key_down("Alt_R") then
        altTabWatcher:set_enabled(false)
        hl.exec_cmd("qs ipc -c metro call metro altTabCommit")
    end
end, { timeout = 50, type = "repeat" })
altTabWatcher:set_enabled(false)

hl.bind("ALT + Tab", function()
    hl.exec_cmd("qs ipc -c metro call metro altTabNext")
    altTabWatcher:set_enabled(true)
end)
hl.bind("ALT + SHIFT + Tab", function()
    hl.exec_cmd("qs ipc -c metro call metro altTabPrev")
    altTabWatcher:set_enabled(true)
end)

hl.bind(mainMod .. " + D",             hl.dsp.focus({ workspace = "empty" }))
hl.bind(mainMod .. " + L",             hl.dsp.exec_cmd("sh -c 'qs ipc -c metro call metro lockScreen || pidof hyprlock || hyprlock'"))
hl.bind(mainMod .. " + Escape",        hl.dsp.exec_cmd("qs ipc -c metro call metro togglePowerMenu"))
hl.bind(mainMod .. " + C",             hl.dsp.exec_cmd("qs ipc -c metro call metro toggleCacheCleaner"))
hl.bind(mainMod .. " + V",             hl.dsp.exec_cmd("qs ipc -c metro call metro toggleClipboard"))
hl.bind(mainMod .. " + N",             hl.dsp.exec_cmd("qs ipc -c metro call metro toggleNotes"))
hl.bind(mainMod .. " + period",        hl.dsp.exec_cmd("qs ipc -c metro call metro toggleEmoji"))
hl.bind(mainMod .. " + slash",         hl.dsp.exec_cmd("qs ipc -c metro call metro toggleKeybinds"))
hl.bind(mainMod .. " + P",             hl.dsp.exec_cmd("qs ipc -c metro call metro toggleDisplay"))
hl.bind(mainMod .. " + Z",             hl.dsp.exec_cmd("qs ipc -c metro call metro toggleSnapLayout"))
hl.bind(mainMod .. " + SHIFT + F",     hl.dsp.exec_cmd("qs ipc -c metro call metro toggleFileShare"))
hl.bind(mainMod .. " + grave",         hl.dsp.workspace.toggle_special("scratch"))

-- Universal Scratchpad / Kantong Aplikasi (Super + Shift + ~): stash or restore ANY active app!
hl.bind(mainMod .. " + SHIFT + grave", function()
    local w = hl.get_active_window()
    if w == nil then return end
    local label = tostring(w.class or w.title or "App")
    local inScratch = (w.workspace ~= nil and (w.workspace.name == "special:scratch" or (w.workspace.id ~= nil and w.workspace.id < 0)))
    if inScratch then
        local mon = hl.get_active_monitor()
        local targetId = (mon ~= nil and mon.active_workspace ~= nil and mon.active_workspace.id ~= nil and mon.active_workspace.id > 0)
            and mon.active_workspace.id or 1
        hl.dispatch(hl.dsp.window.move({ workspace = targetId }))
        local cls = tostring(w.class or ""):lower()
        if w.floating and cls ~= "scrcpy" and cls ~= "metro-scratchpad" then
            hl.dispatch(hl.dsp.window.float({ action = "unset" }))
        end
        hl.exec_cmd("qs ipc -c metro call metro showToast 'Restored " .. label:gsub("'", "") .. " to Page " .. targetId .. "'")
    else
        local m = hl.get_active_monitor()
        local mw = (m and m.width) or 1920
        local mh = (m and m.height) or 1080
        local tw = math.floor(mw * 0.72)
        local th = math.floor(mh * 0.78)
        local tx = math.floor((mw - tw) / 2)
        local ty = math.floor((mh - th) / 2)
        if w.pinned then
            hl.dispatch(hl.dsp.window.pin())
        end
        if not w.floating then
            hl.dispatch(hl.dsp.window.float({ action = "set" }))
        end
        hl.dispatch(hl.dsp.window.resize({ x = tw, y = th }))
        hl.dispatch(hl.dsp.window.move({ x = tx, y = ty }))
        hl.dispatch(hl.dsp.window.move({ workspace = "special:scratch", silent = true }))
        hl.exec_cmd("qs ipc -c metro call metro showToast 'Stashed " .. label:gsub("'", "") .. "'")
    end
end)

-- Zen / Focus Mode (Super + Shift + Z): 0 gaps, 0 border, quiet hours ON
local zenModeActive = false
local gameModeAuto = false
local gameModeManual = false
local gameModeApplied = false

local function applyGameModeState(force)
    local want = gameModeAuto or gameModeManual
    if not force and want == gameModeApplied then return end
    gameModeApplied = want
    if want then
        hl.config({
            animations = { enabled = false },
            general = {
                gaps_in     = 0,
                gaps_out    = 0,
                border_size = 0,
            },
        })
        hl.exec_cmd("qs ipc -c metro call metro setGameMode true")
    else
        hl.config({
            animations = { enabled = true },
            general = {
                gaps_in     = zenModeActive and 0 or 4,
                gaps_out    = zenModeActive and 0 or 6,
                border_size = zenModeActive and 0 or 1,
            },
        })
        hl.exec_cmd("qs ipc -c metro call metro setGameMode false")
    end
end

local GAME_EXCLUDED_CLASSES = {
    zen = true, ["zen-browser"] = true, ["zen-alpha"] = true,
    firefox = true, chromium = true, ["google-chrome"] = true, ["brave-browser"] = true,
    mpv = true, vlc = true, alacritty = true, kitty = true, foot = true,
    ["org.kde.dolphin"] = true, dolphin = true, obs = true, ["com.obsproject.studio"] = true,
    code = true, discord = true, vesktop = true, spotify = true,
}

local GAME_PATTERNS = {
    "^steam_app_", "^gamescope$", "^minecraft", "^retroarch$", "^ppsspp",
    "^rpcs3$", "^duckstation", "^pcsx2", "^dolphin%-emu$", "^yuzu$",
    "^ryujinx$", "^citra", "^cemu$", "^osu!$", "^hl2_linux$", "^cs2$",
    "^dota2$", "^factorio$", "^stardew", "^terraria$", "^celeste$",
    "^hollow_knight", "^undertale$", "^valheim$", "^eldenring$",
    "^cyberpunk", "^witcher", "^sober$", "^aces$", "war thunder", "%.exe$",
}

local function isFullscreenWin(w)
    if w == nil then return false end
    local fs = w.fullscreen
    if type(fs) == "boolean" then return fs end
    if type(fs) == "number" then return fs > 0 end
    return false
end

local function isGameWindow(w)
    if w == nil or not w.mapped then return false end
    local cls = tostring(w.class or w.initial_class or ""):lower()
    if cls == "" or GAME_EXCLUDED_CLASSES[cls] then return false end
    local ct = tostring(w.content_type or ""):lower()
    if ct == "game" then return true end
    if not isFullscreenWin(w) then return false end
    for _, pat in ipairs(GAME_PATTERNS) do
        if cls:match(pat) then return true end
    end
    return false
end

local function evaluateAutoGameMode(closingWin)
    local active = hl.get_active_window()
    if closingWin ~= nil and active ~= nil and active.address == closingWin.address then
        active = nil
    end
    gameModeAuto = isGameWindow(active)
    applyGameModeState(false)
end

-- Cap empty workspaces to at most ONE empty Desktop Home beyond the last occupied workspace
local function getWorkspaceCapInfo()
    local active = hl.get_active_workspace()
    local activeId = (active ~= nil and active.id ~= nil) and active.id or 1
    local maxOccupied = 0
    local activeNonPinned = 0
    local allWins = hl.get_windows()
    if allWins ~= nil then
        for _, w in ipairs(allWins) do
            if w.mapped and not w.pinned
               and w.workspace ~= nil and w.workspace.id ~= nil and w.workspace.id > 0 then
                local wid = w.workspace.id
                if wid > maxOccupied then maxOccupied = wid end
                if wid == activeId then activeNonPinned = activeNonPinned + 1 end
            end
        end
    end
    return activeId, maxOccupied, maxOccupied + 1, activeNonPinned
end

local _clampingWs = false
local function clampEmptyWorkspace(ws)
    if _clampingWs then return end
    local activeId, _, maxAllowed = getWorkspaceCapInfo()
    local wid = (ws ~= nil and ws.id ~= nil) and ws.id or activeId
    if wid > 1 and wid > maxAllowed then
        _clampingWs = true
        hl.dispatch(hl.dsp.focus({ workspace = maxAllowed }))
        _clampingWs = false
    end
end

hl.on("window.active", function() evaluateAutoGameMode(nil) end)
hl.on("window.fullscreen", function() evaluateAutoGameMode(nil) end)
hl.on("workspace.active", function(ws)
    clampEmptyWorkspace(ws)
    evaluateAutoGameMode(nil)
end)

-- Allow Quickshell Action Center badge to exit Game Mode cleanly in sync with Lua state
_G.metroExitGameMode = function()
    gameModeManual = false
    gameModeAuto = false
    applyGameModeState(true)
end

hl.bind(mainMod .. " + SHIFT + G", function()
    gameModeManual = not gameModeManual
    applyGameModeState(true)
end)

hl.bind(mainMod .. " + SHIFT + Z", function()
    zenModeActive = not zenModeActive
    if zenModeActive then
        hl.config({
            general = {
                gaps_in     = 0,
                gaps_out    = 0,
                border_size = 0,
            },
        })
        hl.exec_cmd("qs ipc -c metro call metro setZenMode true")
    else
        hl.config({
            general = {
                gaps_in     = gameModeApplied and 0 or 4,
                gaps_out    = gameModeApplied and 0 or 6,
                border_size = gameModeApplied and 0 or 1,
            },
        })
        hl.exec_cmd("qs ipc -c metro call metro setZenMode false")
    end
end)

hl.bind(mainMod .. " + F",             hl.dsp.window.fullscreen())
hl.bind(mainMod .. " + J",             hl.dsp.layout("togglesplit"))
hl.bind(mainMod .. " + SHIFT + S",     hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/screenshot.sh area 0"))
hl.bind(mainMod .. " + SHIFT + T",     hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/screenshot.sh ocr 0"))
hl.bind(mainMod .. " + ALT + T",       hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/screenshot.sh translate 0"))
hl.bind(mainMod .. " + SHIFT + R",     hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/screenshot.sh record 0"))
hl.bind(mainMod .. " + SHIFT + C",     hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/color-picker.sh"))

-- Monochrome Mode (Super + Shift + M): WM & Metro Shell only (apps stay full color)
hl.bind(mainMod .. " + SHIFT + M",     hl.dsp.exec_cmd("qs ipc -c metro call metro toggleMonochrome"))

-- Window Focus & Swap
hl.bind(mainMod .. " + left",          hl.dsp.focus({ direction = "left" }))
hl.bind(mainMod .. " + right",         hl.dsp.focus({ direction = "right" }))
hl.bind(mainMod .. " + up",            hl.dsp.focus({ direction = "up" }))
hl.bind(mainMod .. " + down",          hl.dsp.focus({ direction = "down" }))
hl.bind(mainMod .. " + SHIFT + left",  hl.dsp.window.swap({ direction = "left" }))
hl.bind(mainMod .. " + SHIFT + right", hl.dsp.window.swap({ direction = "right" }))
hl.bind(mainMod .. " + SHIFT + up",    hl.dsp.window.swap({ direction = "up" }))
hl.bind(mainMod .. " + SHIFT + down",  hl.dsp.window.swap({ direction = "down" }))

-- Virtual Desktop Navigation (horizontal slide vs vertical slidevert)
local wsAnimStyle = "slide"
local wsAnimResetTimer = nil
wsAnimResetTimer = hl.timer(function()
    wsAnimResetTimer:set_enabled(false)
    if wsAnimStyle ~= "slide" then
        wsAnimStyle = "slide"
        hl.animation({ leaf = "workspaces", enabled = true, speed = 2.5, bezier = "metro", style = "slide" })
    end
end, { timeout = 350, type = "repeat" })
wsAnimResetTimer:set_enabled(false)

local function switchWorkspaceAnimated(target, style, moveWin)
    local activeId, maxOccupied, maxAllowed, activeNonPinned = getWorkspaceCapInfo()
    if not moveWin then
        if target == "r+1" and activeId >= maxAllowed then return end
        if target == "r-1" and activeId <= 1 then return end
        if type(target) == "number" and target > maxAllowed then target = maxAllowed end
    else
        if target == "r-1" and activeId <= 1 then return end
        if target == "r+1" then
            if activeId >= maxAllowed then return end
            if activeId == maxOccupied and activeNonPinned <= 1 then return end
        end
        if type(target) == "number" and target > maxAllowed then target = maxAllowed end
    end

    if wsAnimStyle ~= style then
        wsAnimStyle = style
        hl.animation({ leaf = "workspaces", enabled = true, speed = 2.5, bezier = "metro", style = style })
    end
    if style ~= "slide" then
        wsAnimResetTimer:set_enabled(false)
        wsAnimResetTimer:set_enabled(true)
    else
        wsAnimResetTimer:set_enabled(false)
    end
    if moveWin then
        hl.dispatch(hl.dsp.window.move({ workspace = target }))
    else
        hl.dispatch(hl.dsp.focus({ workspace = target }))
    end
end

-- Quick One-Hand Workspace Navigation:
--   Super + 1 / 2 -> Back / Next (Horizontal slide)
--   Super + 3 / 4 -> Up / Down   (Vertical slidevert)
hl.bind(mainMod .. " + 1",         function() switchWorkspaceAnimated("r-1", "slide",     false) end)
hl.bind(mainMod .. " + 2",         function() switchWorkspaceAnimated("r+1", "slide",     false) end)
hl.bind(mainMod .. " + 3",         function() switchWorkspaceAnimated("r-1", "slidevert", false) end)
hl.bind(mainMod .. " + 4",         function() switchWorkspaceAnimated("r+1", "slidevert", false) end)
hl.bind(mainMod .. " + SHIFT + 1", function() switchWorkspaceAnimated("r-1", "slide",     true)  end)
hl.bind(mainMod .. " + SHIFT + 2", function() switchWorkspaceAnimated("r+1", "slide",     true)  end)
hl.bind(mainMod .. " + SHIFT + 3", function() switchWorkspaceAnimated("r-1", "slidevert", true)  end)
hl.bind(mainMod .. " + SHIFT + 4", function() switchWorkspaceAnimated("r+1", "slidevert", true)  end)

-- Virtual Desktop Arrow Navigation (always horizontal slide)
hl.bind(mainMod .. " + CTRL + right",         function() switchWorkspaceAnimated("r+1", "slide", false) end)
hl.bind(mainMod .. " + CTRL + left",          function() switchWorkspaceAnimated("r-1", "slide", false) end)
hl.bind(mainMod .. " + ALT + right",          function() switchWorkspaceAnimated("r+1", "slide", true)  end)
hl.bind(mainMod .. " + ALT + left",           function() switchWorkspaceAnimated("r-1", "slide", true)  end)
hl.bind(mainMod .. " + CTRL + SHIFT + right", function() switchWorkspaceAnimated("r+1", "slide", true)  end)
hl.bind(mainMod .. " + CTRL + SHIFT + left",  function() switchWorkspaceAnimated("r-1", "slide", true)  end)
hl.bind(mainMod .. " + SHIFT + N",            hl.dsp.window.move({ workspace = "empty" }))

-- Direct Workspace Jump 5–9
for i = 5, 9 do
    hl.bind(mainMod .. " + " .. i,         function() switchWorkspaceAnimated(i, "slide", false) end)
    hl.bind(mainMod .. " + SHIFT + " .. i, function() switchWorkspaceAnimated(i, "slide", true)  end)
end

-- Mouse Workspace Scroll & Drag/Resize
hl.bind(mainMod .. " + mouse_down", function()
    superTapArmed = false
    switchWorkspaceAnimated("r+1", "slide", false)
end)
hl.bind(mainMod .. " + mouse_up", function()
    superTapArmed = false
    switchWorkspaceAnimated("r-1", "slide", false)
end)
hl.bind(mainMod .. " + mouse:272",          hl.dsp.window.drag(),                              { mouse = true })
hl.bind(mainMod .. " + mouse:273",          hl.dsp.window.resize(),                            { mouse = true })
hl.bind(mainMod .. " + SHIFT + mouse:273",  hl.dsp.window.resize({ keep_aspect_ratio = true }), { mouse = true })

-- Laptop Hardware Keys (Audio & Brightness in multiples of 2, Mic OSD, Caps Lock OSD, Media, Screenshot)
hl.bind("XF86AudioRaiseVolume",  hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/step-level.sh vol up"),   { locked = true, repeating = true })
hl.bind("XF86AudioLowerVolume",  hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/step-level.sh vol down"), { locked = true, repeating = true })
hl.bind("XF86AudioMute",         hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"),     { locked = true })
hl.bind("XF86AudioMicMute",      hl.dsp.exec_cmd(
    "sh -c 'wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle && OUT=$(wpctl get-volume @DEFAULT_AUDIO_SOURCE@) && " ..
    "MUTED=$(printf \"%s\" \"$OUT\" | grep -q MUTED && echo true || echo false) && " ..
    "PCT=$(printf \"%s\" \"$OUT\" | awk \"{printf \\\"%.0f\\\", \\$2*100}\") && " ..
    "qs ipc -c metro call metro showMicMute \"$MUTED\" \"$PCT\"'"
), { locked = true })
hl.bind("Caps_Lock", hl.dsp.exec_cmd(
    "sh -c 'sleep 0.04; ON=$(cat /sys/class/leds/*capslock/brightness 2>/dev/null | head -n1); " ..
    "[ \"${ON:-0}\" = \"1\" ] && qs ipc -c metro call metro showCapsLock true || qs ipc -c metro call metro showCapsLock false'"
), { release = true, ignore_mods = true, non_consuming = true })
hl.bind("XF86MonBrightnessUp",   hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/step-level.sh bright up"),   { locked = true, repeating = true })
hl.bind("XF86MonBrightnessDown", hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/step-level.sh bright down"), { locked = true, repeating = true })
hl.bind("XF86AudioNext",         hl.dsp.exec_cmd("playerctl next"),       { locked = true })
hl.bind("XF86AudioPause",        hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPlay",         hl.dsp.exec_cmd("playerctl play-pause"), { locked = true })
hl.bind("XF86AudioPrev",         hl.dsp.exec_cmd("playerctl previous"),   { locked = true })
hl.bind("Print",                 hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/screenshot.sh area 0"))
hl.bind("SHIFT + Print",         hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/screenshot.sh screen 0"))
hl.bind("CTRL + Print",          hl.dsp.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/screenshot.sh area 0"))

-- Laptop Lid Switch (Clamshell external monitor support; locks reliably even when hypridle is paused for Keep Awake)
hl.bind("switch:on:Lid Switch", function()
    local mons = hl.get_monitors()
    if mons ~= nil and #mons > 1 then
        hl.monitor({ output = "eDP-1", disabled = true })
    else
        hl.exec_cmd("/home/pipa/.config/quickshell/metro/scripts/remote-control.sh lock")
    end
end, { locked = true })

hl.bind("switch:off:Lid Switch", function()
    hl.monitor({
        output   = "eDP-1",
        mode     = "preferred",
        position = "0x0",
        scale    = 1,
    })
    hl.dispatch(hl.dsp.dpms({ action = "on" }))
    hl.exec_cmd("sh -c '[ -f /tmp/metro-locked-devices.json ] && /home/pipa/.config/quickshell/metro/scripts/remote-control.sh input unlock || true'")
end, { locked = true })

--------------------------------
---- WINDOW & LAYER RULES   ----
--------------------------------
hl.window_rule({
    name           = "suppress-maximize-events",
    match          = { class = ".*" },
    suppress_event = "maximize",
})

hl.window_rule({
    name  = "fix-xwayland-drags",
    match = {
        class      = "^$",
        title      = "^$",
        xwayland   = true,
        float      = true,
        fullscreen = false,
        pin        = false,
    },
    no_focus = true,
})

-- Floating rules for system dialogs, auth prompts, and Picture-in-Picture
hl.window_rule({
    name   = "metro-float-dialogs",
    match  = {
        class = "^(org\\.kde\\.kdialog|org\\.freedesktop\\.impl\\.portal\\.desktop\\.kde|org\\.pulseaudio\\.pavucontrol|nm-connection-editor|xdg-desktop-portal-gtk)$",
    },
    float  = true,
    center = true,
})

hl.window_rule({
    name   = "metro-float-file-dialogs",
    match  = {
        title = "^(Open File|Save File|Save As|Choose Files|Select file.*)$",
    },
    float  = true,
    center = true,
})

hl.window_rule({
    name              = "metro-pip",
    match             = {
        title = "^(Picture-in-Picture|Gambar dalam [Gg]ambar)$",
    },
    float             = true,
    pin               = true,
    keep_aspect_ratio = true,
    size              = "480 270",
    move              = "16 monitor_h-286",
})

-- Dropdown Scratchpad Terminal (Super + ~)
hl.on("workspace.created", function(ws)
    if ws ~= nil and ws.name == "special:scratch" and ws.is_empty then
        hl.exec_cmd(terminal_scratch_cmd(terminal))
    end
end)
hl.window_rule({
    name      = "metro-scratchpad",
    match     = {
        class = "^metro-scratchpad$",
    },
    workspace = "special:scratch",
    float     = true,
    size      = "1100 660",
    center    = true,
})

hl.window_rule({
    name              = "metro-float-scrcpy",
    match             = {
        class = "^scrcpy$",
    },
    float             = true,
    center            = true,
    keep_aspect_ratio = true,
})

hl.window_rule({
    name              = "metro-float-media-aspect",
    match             = {
        class = "^(mpv|vlc|imv|swayimg)$",
        float = true,
    },
    keep_aspect_ratio = true,
})

hl.window_rule({
    name   = "metro-security-dialog",
    match  = {
        title = "^Metro Security$",
    },
    float  = true,
    center = true,
})

hl.window_rule({
    name   = "metro-file-drop",
    match  = {
        title = "^Metro File Drop$",
    },
    float  = true,
    center = true,
})

hl.layer_rule({
    name    = "metro-static-layers",
    match   = { namespace = "^metro-(taskbar|homescreen|tooltip|wallpaper)$" },
    no_anim = true,
})

-- Automatically compact workspaces (1, 2, 3...) when a tiled window closes; ignore transient floating popups
local function compactAndFocusOnClose(closedWin)
    local active = hl.get_active_workspace()
    local activeId = (active ~= nil and active.id ~= nil) and active.id or 1

    local byWs = {}
    local usedIds = {}
    local activeRemaining = 0
    local activeTiledRemaining = 0

    local allWins = hl.get_windows()
    if allWins ~= nil then
        for _, w in ipairs(allWins) do
            if w.mapped and (closedWin == nil or w.address ~= closedWin.address)
               and w.workspace ~= nil and w.workspace.id ~= nil and w.workspace.id > 0 then
                local wid = w.workspace.id
                if wid == activeId then
                    activeRemaining = activeRemaining + 1
                    if not w.floating then
                        activeTiledRemaining = activeTiledRemaining + 1
                    end
                end
                if byWs[wid] == nil then
                    byWs[wid] = {}
                    table.insert(usedIds, wid)
                end
                table.insert(byWs[wid], w)
            end
        end
    end

    -- Skip workspace compaction if a floating dialog/popup closed while tiled windows remain in place
    if closedWin ~= nil and closedWin.floating and activeTiledRemaining > 0 then
        return
    end

    if #usedIds == 0 then
        if activeId ~= 1 then
            hl.dispatch(hl.dsp.focus({ workspace = 1 }))
        end
        return
    end

    table.sort(usedIds)

    for newId, oldId in ipairs(usedIds) do
        if oldId ~= newId then
            for _, w in ipairs(byWs[oldId]) do
                hl.dispatch(hl.dsp.window.move({ workspace = newId, window = w, silent = true }))
            end
        end
    end

    if activeRemaining == 0 then
        local targetId = math.min(activeId, #usedIds)
        if targetId < 1 then targetId = 1 end
        hl.dispatch(hl.dsp.focus({ workspace = targetId }))
    end
end

hl.on("window.close", function(closedWin)
    compactAndFocusOnClose(closedWin)
    evaluateAutoGameMode(closedWin)
end)

------------------------------------------
---- OPTIONAL USER OVERRIDES (SAFE!)  ----
------------------------------------------
-- Place personal keybinds, monitors, gaps, or autostart in ~/.config/hypr/user.lua
-- (never overwritten by install.sh or git updates)
local userLua = (os.getenv("HOME") or "") .. "/.config/hypr/user.lua"
local uf = io.open(userLua, "r")
if uf then
    uf:close()
    pcall(dofile, userLua)
end
