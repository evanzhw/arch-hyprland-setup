-- Appearance & layouts (~/.config/hypr/modules/appearance.lua)
-- Configures zero-gap tiling, gradient active borders, rounded corners with blur/shadow,
-- layout defaults (dwindle/master/scrolling), and layer overlay behavior.

hl.config({
    -- Zero outer/inner gaps with a 2px gradient active border
    general = {
        gaps_in          = 0,
        gaps_out         = 0,
        border_size      = 2,
        resize_on_border = false,
        allow_tearing    = false,
        layout           = "dwindle",

        col = {
            active_border   = { colors = { "rgba(33ccffee)", "rgba(00ff99ee)" }, angle = 45 },
            inactive_border = "rgba(595959aa)",
        },
    },

    -- Rounded corners, soft drop shadow, and subtle single-pass blur
    decoration = {
        rounding         = 10,
        rounding_power   = 2,
        active_opacity   = 1.0,
        inactive_opacity = 1.0,

        shadow = {
            enabled      = true,
            range        = 4,
            render_power = 3,
            color        = 0xee1a1a1a,
        },

        blur = {
            enabled  = true,
            size     = 3,
            passes   = 1,
            vibrancy = 0.1696,
        },
    },

    -- Layout behavior (dwindle default, plus master/scrolling options)
    dwindle = {
        preserve_split = true,
    },

    master = {
        new_status = "master",
    },

    scrolling = {
        fullscreen_on_one_column = true,
    },

    misc = {
        force_default_wallpaper = -1,
        disable_hyprland_logo   = false,
    },

    layers = {
        allow_new_top_layers_over_existing_fullscreen = true,
    },
})
