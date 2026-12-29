-- Hyprland 0.57+. Default to the laptop panel and any connected displays.
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
-- Use the Apple panel's native pixels, half the size of its automatic 2x UI.
hl.monitor({ output = "eDP-1", mode = "preferred", position = "auto", scale = "1" })
-- Connector names alone aren't enough to identify the desktop on a laptop dock.
if os.getenv("HYPR_DESKTOP_MONITORS") == "1" then
    hl.monitor({ output = "DP-1", mode = "2560x1440@360", position = "0x0", scale = "1" })
    hl.monitor({ output = "DP-3", mode = "2560x1440@165", position = "-1440x-640", scale = "1", transform = 1 })
    hl.config({ cursor = { default_monitor = "DP-1" } })
    hl.workspace_rule({ workspace = "1", monitor = "DP-3", default = false })
end

hl.env("XCURSOR_THEME", "Adwaita-Small")
hl.env("XCURSOR_SIZE", "18")
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")

hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE && systemctl --user start hyprland-session.target")
end)

hl.config({
    ecosystem = { no_update_news = true },
    cursor = { enable_hyprcursor = false },
    gestures = { workspace_swipe_cancel_ratio = 0.25 },
    input = {
        kb_layout = "us",
        follow_mouse = 1,
        touchpad = { natural_scroll = true, scroll_factor = 0.55, clickfinger_behavior = true },
        accel_profile = "adaptive",
        sensitivity = 0.75,
        repeat_rate = 50,
        repeat_delay = 300,
    },
    general = {
        gaps_in = 0,
        gaps_out = 0,
        border_size = 3,
        col = { active_border = "rgba(e2e2e3c0)", inactive_border = "rgba(494d64ee)" },
        layout = "dwindle",
        allow_tearing = false,
    },
    decoration = {
        rounding = 2,
        blur = { enabled = true, size = 8, passes = 1, xray = true },
        shadow = { enabled = true, range = 4, render_power = 3, color = 0xee1a1a1a },
        active_opacity = 1.0,
        inactive_opacity = 0.8,
    },
    animations = { enabled = true },
    dwindle = { preserve_split = true },
    master = { new_status = "master" },
    misc = { force_default_wallpaper = 0 },
})

-- M5 Air at 1x: static fits to 13 pointer strokes and 8 direct scrolls
-- from the macOS pad captures. No momentum events in the scroll fit.
-- libinput wants output units/ms at fixed input steps (99 counts/mm).
local function padCurve(base, slope)
    local points = { "0.99" } -- 10 mm/s per step
    for speed = 0, 410, 10 do
        -- Keep the last two samples at constant gain for extrapolation.
        local gain = base + slope * math.min(speed, 400)
        points[#points + 1] = string.format("%.6f", speed * gain / 1000)
    end
    return table.concat(points, " ")
end
hl.device({
    name = "apple-mtp-multi-touch",
    sensitivity = 0.0,
    accel_profile = "custom " .. padCurve(3.458, 0.05565),
    scroll_factor = 1.0, -- gain already includes the complete direct delta
    scroll_points = padCurve(3.61, 0.02378),
})

hl.curve("myBezier", { type = "bezier", points = { { 0.05, 0.9 }, { 0.1, 1.05 } } })
hl.animation({ leaf = "windows", enabled = true, speed = 7, bezier = "myBezier" })
hl.animation({ leaf = "windowsMove", enabled = false })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 7, bezier = "default", style = "popin 80%" })
hl.animation({ leaf = "border", enabled = true, speed = 10, bezier = "default" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 8, bezier = "default" })
hl.animation({ leaf = "fade", enabled = true, speed = 7, bezier = "default" })
hl.animation({ leaf = "workspaces", enabled = false, speed = 5, bezier = "default" })

hl.layer_rule({
    name = "glass",
    match = { namespace = "^(wofi|notifications|waybar)$" },
    blur = true,
    ignore_alpha = 0.05,
    xray = false,
})

hl.window_rule({ name = "suppress-maximize-events", match = { class = ".*" }, suppress_event = "maximize" })
hl.window_rule({
    name = "fix-xwayland-drags",
    match = { class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false },
    no_focus = true,
})
hl.window_rule({ name = "move-hyprland-run", match = { class = "hyprland-run" }, move = "20 monitor_h-120", float = true })

hl.gesture({ fingers = 3, direction = "horizontal", action = "workspace" })

local dsp = hl.dsp
hl.bind("CTRL + SUPER + L", dsp.exec_cmd("loginctl lock-session"))
-- Let the focused app handle a normal window close, even in Firefox.
hl.bind("SUPER + Q", dsp.window.close())
local function control(key, action, repeatable)
    hl.bind(key, dsp.exec_cmd("desktop-control " .. action), { repeating = repeatable or false })
end
control("XF86AudioRaiseVolume", "volume-up", true)
control("XF86AudioLowerVolume", "volume-down", true)
control("XF86AudioMute", "mute")
control("XF86AudioMicMute", "mic")
control("XF86MonBrightnessUp", "brighter", true)
control("XF86MonBrightnessDown", "dimmer", true)
control("SUPER + F2", "brighter", true)
control("SUPER + F1", "dimmer", true)
hl.bind("ALT + F", dsp.window.fullscreen())
-- Let Hyprland pace presentation; avoid a second refresh wait in Kitty.
hl.bind("ALT + Q", dsp.exec_cmd("kitty -o sync_to_monitor=no -o input_delay=1 -o repaint_delay=4"))
-- Avoid logging out when reaching for macOS Minimize.
hl.bind("SUPER + SHIFT + M", dsp.exit())
hl.bind("SUPER + E", dsp.exec_cmd("thunar"))
hl.bind("ALT + W", dsp.exec_cmd("firefox"))
hl.bind("SUPER + SHIFT + S", dsp.exec_cmd("hyprshot -m region --clipboard-only"))
-- Signal the optional replay recorder if it is running.
hl.bind("ALT + Z", dsp.exec_cmd("killall -SIGUSR1 gpu-screen-recorder"))
hl.bind("ALT + space", dsp.exec_cmd("wofi --show drun"))

-- These window controls stay available even when Firefox owns Command.
local toggleFloat = dsp.window.float({ action = "toggle" })
hl.bind("ALT + T", dsp.layout("togglesplit"))
hl.bind("ALT + V", toggleFloat)
hl.bind("ALT + B", toggleFloat)

-- Kitty uses Ctrl+Shift for the clipboard. Plain Ctrl+C interrupts a process.
local function clipboard(key, description)
    hl.bind("SUPER + " .. key, function()
        local window = hl.get_active_window()
        local mods = window and window.class == "kitty" and "CTRL SHIFT" or "CTRL"
        hl.dispatch(dsp.send_shortcut({ mods = mods, key = key }))
    end, { description = description })
end
clipboard("c", "Copy")
clipboard("v", "Paste")

-- Firefox owns Command+P while focused.
local pseudo = hl.bind("SUPER + P", dsp.window.pseudo())
local firefox = {}
local function command(chord, mods, key)
    local shortcut = dsp.send_shortcut({ mods = mods, key = key })
    local bind = hl.bind("SUPER + " .. chord, shortcut, { description = "Firefox " .. mods .. " " .. key })
    bind:set_enabled(false)
    firefox[#firefox + 1] = bind
end

-- Tabs, windows, address bar, editing, bookmarks, printing and zoom.
for key in ("a b d f g i k l n o p r s t u w x z 0 equal minus Return"):gmatch("%S+") do
    command(key, "CTRL", key)
end
for key in ("a b d g j n o p r t v w z equal Return"):gmatch("%S+") do
    command("SHIFT + " .. key, "CTRL SHIFT", key)
end
-- Linux Firefox uses Alt for numbered tabs and Ctrl+Shift+Y for downloads.
for i = 1, 9 do
    command(tostring(i), "ALT", tostring(i))
end
command("j", "CTRL SHIFT", "y")
command("SHIFT + h", "CTRL", "h")
command("SHIFT + e", "CTRL SHIFT", "f") -- Add-ons Manager
command("bracketleft", "ALT", "Left")
command("bracketright", "ALT", "Right")
command("Left", "ALT", "Left")
command("Right", "ALT", "Right")
command("Up", "CTRL", "Home")
command("Down", "CTRL", "End")
command("SHIFT + bracketleft", "CTRL", "Page_Up")
command("SHIFT + bracketright", "CTRL", "Page_Down")
command("ALT + Left", "CTRL", "Page_Up")
command("ALT + Right", "CTRL", "Page_Down")
command("CTRL + f", "", "F11")
for key in ("i k c e m"):gmatch("%S+") do
    command("ALT + " .. key, "CTRL SHIFT", key)
end

local function updateCommandKeys(window)
    local browser = window ~= nil and (window.class == "firefox-nightly" or window.class == "firefox")
    pseudo:set_enabled(not browser)
    for _, bind in ipairs(firefox) do bind:set_enabled(browser) end
end
hl.on("window.active", updateCommandKeys)
hl.on("config.reloaded", function() updateCommandKeys(hl.get_active_window()) end)
hl.on("window.class", function() updateCommandKeys(hl.get_active_window()) end)

local directions = {
    H = { "left", -100, 0 }, L = { "right", 100, 0 },
    K = { "up", 0, -100 }, J = { "down", 0, 100 },
}
for key, delta in pairs(directions) do
    hl.bind("ALT + " .. key, dsp.focus({ direction = delta[1] }))
    hl.bind("ALT + SHIFT + " .. key, dsp.window.move({ direction = delta[1] }))
    hl.bind("CTRL + ALT + " .. key, dsp.window.resize({ x = delta[2], y = delta[3], relative = true }))
end
for i = 1, 10 do
    local key = i % 10
    hl.bind("ALT + " .. key, dsp.focus({ workspace = i }))
    hl.bind("ALT + SHIFT + " .. key, dsp.window.move({ workspace = i }))
end
hl.bind("SUPER + Tab", dsp.workspace.toggle_special("magic"))
hl.bind("SUPER + SHIFT + Tab", dsp.window.move({ workspace = "special:magic" }))
hl.bind("SUPER + mouse_down", dsp.focus({ workspace = "e+1" }))
hl.bind("SUPER + mouse_up", dsp.focus({ workspace = "e-1" }))
hl.bind("ALT + mouse:272", dsp.window.drag(), { mouse = true })
hl.bind("SUPER + mouse:273", dsp.window.resize(), { mouse = true })
