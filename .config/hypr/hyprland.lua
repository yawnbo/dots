-- Hyprland 0.57+. Default to the laptop panel and any connected displays.
hl.monitor({ output = "", mode = "preferred", position = "auto", scale = "auto" })
-- Connector names alone aren't enough to identify the desktop on a laptop dock.
if os.getenv("HYPR_DESKTOP_MONITORS") == "1" then
    hl.monitor({ output = "DP-1", mode = "2560x1440@360", position = "0x0", scale = "1" })
    hl.monitor({ output = "DP-3", mode = "2560x1440@165", position = "-1440x-640", scale = "1", transform = 1 })
    hl.config({ cursor = { default_monitor = "DP-1" } })
    hl.workspace_rule({ workspace = "1", monitor = "DP-3", default = false })
end

hl.env("XCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")
hl.env("XDG_SESSION_TYPE", "wayland")
hl.env("XDG_CURRENT_DESKTOP", "Hyprland")
hl.env("XDG_SESSION_DESKTOP", "Hyprland")

hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP HYPRLAND_INSTANCE_SIGNATURE && systemctl --user start hyprpolkitagent.service")
    hl.exec_cmd("waybar")
    hl.exec_cmd("mako")
    hl.exec_cmd("hypridle")
    hl.exec_cmd('[ -r "$HOME/Pictures/villawall.png" ] && exec hyprpaper')
end)

hl.config({
    ecosystem = { no_update_news = true },
    input = {
        kb_layout = "us",
        follow_mouse = 1,
        touchpad = { natural_scroll = false },
        sensitivity = -0.4,
        repeat_rate = 50,
        repeat_delay = 300,
        force_no_accel = true,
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

hl.device({ name = "epic-mouse-v1", sensitivity = -0.5 })
hl.curve("myBezier", { type = "bezier", points = { { 0.05, 0.9 }, { 0.1, 1.05 } } })
hl.animation({ leaf = "windows", enabled = true, speed = 7, bezier = "myBezier" })
hl.animation({ leaf = "windowsOut", enabled = true, speed = 7, bezier = "default", style = "popin 80%" })
hl.animation({ leaf = "border", enabled = true, speed = 10, bezier = "default" })
hl.animation({ leaf = "borderangle", enabled = true, speed = 8, bezier = "default" })
hl.animation({ leaf = "fade", enabled = true, speed = 7, bezier = "default" })
hl.animation({ leaf = "workspaces", enabled = false, speed = 5, bezier = "default" })

hl.window_rule({ name = "suppress-maximize-events", match = { class = ".*" }, suppress_event = "maximize" })
hl.window_rule({
    name = "fix-xwayland-drags",
    match = { class = "^$", title = "^$", xwayland = true, float = true, fullscreen = false, pin = false },
    no_focus = true,
})
hl.window_rule({ name = "move-hyprland-run", match = { class = "hyprland-run" }, move = "20 monitor_h-120", float = true })

local dsp = hl.dsp
hl.bind("SUPER + F", dsp.window.fullscreen())
hl.bind("SUPER + Q", dsp.exec_cmd("kitty"))
hl.bind("SUPER + C", dsp.window.close())
hl.bind("SUPER + M", dsp.exit())
hl.bind("SUPER + E", dsp.exec_cmd("thunar"))
hl.bind("SUPER + V", dsp.window.float({ action = "toggle" }))
hl.bind("SUPER + W", dsp.exec_cmd("firefox-devedition"))
hl.bind("SUPER + SHIFT + S", dsp.exec_cmd("hyprshot -m region --clipboard-only"))
-- Signal the optional replay recorder if it is running.
hl.bind("ALT + Z", dsp.exec_cmd("killall -SIGUSR1 gpu-screen-recorder"))
hl.bind("ALT + space", dsp.exec_cmd("wofi --show drun"))
hl.bind("SUPER + P", dsp.window.pseudo())
hl.bind("SUPER + T", dsp.layout("togglesplit"))

local directions = {
    H = { "left", -100, 0 }, L = { "right", 100, 0 },
    K = { "up", 0, -100 }, J = { "down", 0, 100 },
}
for key, delta in pairs(directions) do
    hl.bind("SUPER + " .. key, dsp.focus({ direction = delta[1] }))
    hl.bind("SUPER + SHIFT + " .. key, dsp.window.move({ direction = delta[1] }))
    hl.bind("SUPER + ALT + " .. key, dsp.window.resize({ x = delta[2], y = delta[3], relative = true }))
end
for i = 1, 10 do
    local key = i % 10
    hl.bind("SUPER + " .. key, dsp.focus({ workspace = i }))
    hl.bind("SUPER + SHIFT + " .. key, dsp.window.move({ workspace = i }))
end
hl.bind("ALT + Tab", dsp.workspace.toggle_special("magic"))
hl.bind("ALT + SHIFT + Tab", dsp.window.move({ workspace = "special:magic" }))
hl.bind("SUPER + mouse_down", dsp.focus({ workspace = "e+1" }))
hl.bind("SUPER + mouse_up", dsp.focus({ workspace = "e-1" }))
hl.bind("SUPER + mouse:272", dsp.window.drag(), { mouse = true })
hl.bind("SUPER + mouse:273", dsp.window.resize(), { mouse = true })
