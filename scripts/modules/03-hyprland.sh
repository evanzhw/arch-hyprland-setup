#!/usr/bin/env bash
# ==============================================================================
# Module: 03-hyprland.sh (hyprland)
#
# Self-contained minimal Hyprland (native Lua) + UWSM desktop setup:
# installs Hyprland, Waybar, Mako, hypridle/hyprlock/hyprlauncher/polkit,
# XDG portals, Qt6/GTK dark themes, PipeWire audio, and fonts; deploys all
# user-owned configs (including `configs/hypr/modules/*.lua`); enables systemd
# user units; and live-reloads a running Hyprland session when re-run.
# ==============================================================================

MODULE_ID="hyprland"
MODULE_NAME="Hyprland Desktop"
MODULE_DESC="Minimal Hyprland (Lua), UWSM, Waybar, Mako, dark themes, PipeWire, fonts"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=1
MODULE_NEEDS_SYNC=1
MODULE_INCLUDE_IN_ALL=1

module_check_prereqs() { require_booted_cachyos; }

module_status() {
    if is_pkg_installed hyprland && [[ -f "${HOME}/.config/hypr/hyprland.lua" ]]; then
        [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && printf 'running\n' || printf 'configured\n'
    else
        printf 'not configured\n'
    fi
}

install_hyprland_packages() {
    log_step "Installing Hyprland, UWSM, portals, theming, audio, and fonts"

    pac_install \
        hyprland uwsm kitty hyprlauncher hyprlock hypridle hyprpolkitagent \
        waybar mako libnotify \
        xdg-desktop-portal-hyprland xdg-desktop-portal-gtk dconf adw-gtk-theme \
        qt5-wayland qt6-wayland qt6ct breeze breeze-icons archlinux-xdg-menu \
        dolphin firefox \
        wl-clipboard grim slurp brightnessctl playerctl pavucontrol \
        pipewire pipewire-alsa pipewire-pulse pipewire-jack wireplumber \
        noto-fonts noto-fonts-cjk noto-fonts-emoji ttf-jetbrains-mono-nerd

    log_ok "Hyprland desktop packages installed"
}

# Deploy all user configs under ~/.config/ (including modular Hyprland Lua files),
# configure Dolphin/GTK dark theme defaults, and ensure bash TTY1 UWSM fallback.
deploy_configs() {
    log_step "Deploying user configs to ~/.config"

    local rel
    local configs=(
        uwsm/env
        uwsm/env-hyprland
        hypr/hyprland.lua
        hypr/hypridle.conf
        hypr/hyprlock.conf
        hypr/hyprlauncher.conf
        waybar/config.jsonc
        waybar/style.css
        qt6ct/qt6ct.conf
        gtk-3.0/settings.ini
        gtk-4.0/settings.ini
    )
    for rel in "${configs[@]}"; do
        install_user_file "${CONFIG_DIR}/${rel}" "${HOME}/.config/${rel}"
    done

    local lua_mod
    for lua_mod in "${CONFIG_DIR}"/hypr/modules/*.lua; do
        [[ -f "${lua_mod}" ]] || continue
        install_user_file "${lua_mod}" "${HOME}/.config/hypr/modules/$(basename "${lua_mod}")"
    done

    # Rebuild Dolphin's "Open With" cache and default it to BreezeDark if unset.
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        XDG_MENU_PREFIX=arch- kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    fi
    if command -v kwriteconfig6 >/dev/null 2>&1 && command -v kreadconfig6 >/dev/null 2>&1; then
        if [[ -z "$(kreadconfig6 --file "${HOME}/.config/dolphinrc" --group UiSettings --key ColorScheme 2>/dev/null)" ]]; then
            kwriteconfig6 --file "${HOME}/.config/dolphinrc" --group UiSettings --key ColorScheme BreezeDark
            log_ok "Set Dolphin ColorScheme=BreezeDark"
        fi
    fi

    # Set dark desktop preferences in dconf when still at upstream defaults.
    if command -v gsettings >/dev/null 2>&1; then
        local dbus_env=()
        if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "/run/user/${UID}/bus" ]]; then
            dbus_env=(env "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${UID}/bus")
        elif [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]] && command -v dbus-run-session >/dev/null 2>&1; then
            dbus_env=(dbus-run-session --)
        fi

        local entry key default_val target_val cur
        for entry in \
            "color-scheme:'default':prefer-dark" \
            "gtk-theme:'Adwaita':adw-gtk3-dark" \
            "icon-theme:'Adwaita':breeze-dark"; do
            IFS=':' read -r key default_val target_val <<< "${entry}"
            cur="$("${dbus_env[@]}" gsettings get org.gnome.desktop.interface "${key}" 2>/dev/null || true)"
            if [[ -z "${cur}" || "${cur}" == "${default_val}" ]]; then
                "${dbus_env[@]}" gsettings set org.gnome.desktop.interface "${key}" "${target_val}" >/dev/null 2>&1 || true
                log_ok "Set gsettings ${key}='${target_val}'"
            fi
        done
    fi

    # Keep UWSM TTY1 autostart in ~/.bash_profile as a fallback when using bash.
    if ! grep -Fq 'uwsm start hyprland.desktop' "${HOME}/.bash_profile" 2>/dev/null; then
        cat <<'EOF' >> "${HOME}/.bash_profile"

if command -v uwsm >/dev/null 2>&1 && uwsm check may-start -q; then
    exec uwsm start hyprland.desktop
fi
EOF
        log_ok "Added UWSM autostart to ~/.bash_profile"
    fi
}

enable_user_service() {
    local svc="$1" exec_start="$2" desc="$3"

    if ! systemctl --user cat "${svc}.service" >/dev/null 2>&1; then
        mkdir -p "${HOME}/.config/systemd/user"
        cat <<EOF > "${HOME}/.config/systemd/user/${svc}.service"
[Unit]
Description=${desc}
PartOf=graphical-session.target
After=graphical-session.target

[Service]
ExecStart=${exec_start}
Restart=on-failure

[Install]
WantedBy=graphical-session.target
EOF
        systemctl --user daemon-reload >/dev/null 2>&1 || true
    fi

    systemctl --user enable "${svc}.service" >/dev/null 2>&1 || true
    log_ok "Enabled user service: ${svc}.service"
}

# Enable PipeWire and UWSM-managed session daemons (creating a clean fallback
# user unit if a package doesn't ship one), and hot-reload if inside Hyprland.
enable_session_services() {
    log_step "Enabling PipeWire and UWSM user services"

    systemctl --user enable pipewire.service pipewire-pulse.service wireplumber.service >/dev/null 2>&1 || true

    enable_user_service hyprpolkitagent /usr/lib/hyprpolkitagent/hyprpolkitagent "Hyprland Polkit Agent"
    enable_user_service hypridle        /usr/bin/hypridle                        "Hyprland Idle Daemon"
    enable_user_service waybar          /usr/bin/waybar                          "Waybar Status Bar"
    enable_user_service mako            /usr/bin/mako                            "Mako Notification Daemon"

    # Apply changes immediately when re-run inside a running Hyprland session.
    systemctl --user try-restart hypridle.service waybar.service mako.service >/dev/null 2>&1 || true
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1; then
        hyprctl reload >/dev/null 2>&1 || true
        log_ok "Reloaded live Hyprland session"
    fi
}

module_run() {
    install_hyprland_packages
    deploy_configs
    enable_session_services
    log_ok "Hyprland desktop setup complete!"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
