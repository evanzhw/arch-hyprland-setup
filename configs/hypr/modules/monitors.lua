-- Monitors (~/.config/hypr/modules/monitors.lua)
-- Configures eDP-1 at 4/3 scaling, disables it while the primary external display
-- is connected, and falls back to auto-scaling for other external displays.

local INTERNAL = "eDP-1"
local EXT_DESC = "Dell Inc. AW3225QF CF126B4"

local function ext_connected()
    for _, mon in ipairs(hl.get_monitors() or {}) do
        if mon.description == EXT_DESC then
            return true
        end
    end
    return false
end

hl.monitor({
    output   = "desc:" .. EXT_DESC,
    mode     = "highres",
    position = "auto-center-up",
    scale    = 2,
})

hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = "auto",
})

if ext_connected() then
    hl.monitor({ output = INTERNAL, disabled = true })
else
    hl.monitor({
        output   = INTERNAL,
        mode     = "preferred",
        position = "auto",
        scale    = 1.333333,
    })
end

hl.on("hyprland.start", function()
    if ext_connected() then
        hl.monitor({ output = INTERNAL, disabled = true })
    end
end)

hl.on("monitor.added", function(mon)
    if mon and mon.description == EXT_DESC then
        hl.monitor({ output = INTERNAL, disabled = true })
    end
end)

hl.on("monitor.removed", function(mon)
    if mon and mon.description == EXT_DESC then
        hl.dispatch(hl.dsp.reload_config())
    end
end)

hl.on("config.reloaded", function()
    if not ext_connected() then
        hl.dispatch(hl.dsp.dpms({ action = "enable" }))
    end
end)
