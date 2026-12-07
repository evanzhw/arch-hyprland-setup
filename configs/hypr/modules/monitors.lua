-- Monitors (~/.config/hypr/modules/monitors.lua)
-- Configures the built-in laptop panel at 4/3 scaling (1.333333 avoids fractional
-- pixel rounding warnings on 16:10 panels), known external displays, and an
-- auto-scaled fallback for any other external display.
-- Verify output names and descriptions with `hyprctl monitors`.

hl.monitor({
    output   = "eDP-1",
    mode     = "preferred",
    position = "auto",
    scale    = 1.333333,
})

-- Primary external monitor (centered directly above built-in display)
hl.monitor({
    output   = "desc:Dell Inc. AW3225QF CF126B4",
    mode     = "highres",
    position = "auto-center-up",
    scale    = 2,
})

-- Fallback rule for external monitors
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = "auto",
})
