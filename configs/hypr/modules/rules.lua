-- Window rules (~/.config/hypr/modules/rules.lua)
-- Prevents apps from forcing maximize state, fixes empty XWayland drag popups,
-- and positions the floating hyprland-run launcher.

-- Ignore maximize requests from apps
hl.window_rule({
    name           = "suppress-maximize-events",
    match          = { class = ".*" },
    suppress_event = "maximize",
})

-- Prevent focus stealing on empty floating XWayland drag popups
hl.window_rule({
    name = "fix-xwayland-drags",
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

-- Float and position hyprland-run
hl.window_rule({
    name  = "move-hyprland-run",
    match = { class = "hyprland-run" },
    move  = "20 monitor_h-120",
    float = true,
})

-- Float and center Taskwarrior terminal
hl.window_rule({
    name   = "taskwarrior-float",
    match  = { class = "^taskwarrior$" },
    float  = true,
    center = true,
    size   = "(monitor_w*0.65) (monitor_h*0.65)",
})
