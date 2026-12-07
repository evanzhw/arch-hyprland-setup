-- Input & gestures (~/.config/hypr/modules/input.lua)
-- Configures US keyboard layout, pointer sensitivity, natural scrolling with
-- clickfinger touchpad buttons, and 3-finger horizontal workspace swipes.

hl.config({
    input = {
        kb_layout  = "us",
        kb_variant = "",
        kb_model   = "",
        kb_options = "",
        kb_rules   = "",

        follow_mouse = 1,
        sensitivity  = 0.3, -- range: -1.0 to 1.0

        touchpad = {
            natural_scroll       = true,
            clickfinger_behavior = true, -- 2-finger click = right, 3-finger = middle
        },
    },
})

-- 3-finger horizontal swipe to switch workspaces
hl.gesture({
    fingers   = 3,
    direction = "horizontal",
    action    = "workspace",
})
