-- Monitors (~/.config/hypr/modules/monitors.lua)
-- Configures the built-in laptop panel at 4/3 scaling (1.333333 avoids fractional
-- pixel rounding warnings on 16:10 panels) and auto-scales external displays.
-- Verify output names with `hyprctl monitors`.

hl.monitor({
    output   = "eDP-1",
    mode     = "preferred",
    position = "auto",
    scale    = 1.333333,
})

-- Fallback rule for external monitors
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = "auto",
})
