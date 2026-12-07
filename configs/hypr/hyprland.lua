-- Hyprland entry point (~/.config/hypr/hyprland.lua)
-- Environment variables live in ~/.config/uwsm/ and background daemons
-- (waybar, mako, hypridle, hyprpolkitagent) run as systemd --user services.

require("modules.monitors")
require("modules.appearance")
require("modules.animations")
require("modules.input")
require("modules.keybinds")
require("modules.rules")
