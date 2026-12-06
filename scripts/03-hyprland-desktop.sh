#!/usr/bin/env bash
# ==============================================================================
# Stage 2b: Minimal Hyprland (Lua v0.55+) + UWSM + Zsh + Ecosystem Setup
#
# Improvements over the original manual notes:
#   1. Installs missing essentials for a seamless minimal Hyprland desktop:
#        - `libnotify` (provides `notify-send` used to test Mako!)
#        - `xdg-desktop-portal-gtk`, `dconf`, `adw-gtk-theme` (GTK3/4/Electron/Firefox file picker + dark theme)
#        - `archlinux-xdg-menu`, `qt6ct`, `breeze`, `breeze-icons` (dark Qt6/Dolphin + "Open With")
#        - `wl-clipboard`, `grim`, `slurp` (Wayland clipboard + screenshots)
#        - `playerctl`, `pavucontrol` (media keys + audio GUI mixer)
#        - `pipewire`, `pipewire-alsa`, `pipewire-pulse`, `pipewire-jack`, `wireplumber`
#        - `noto-fonts`, `noto-fonts-cjk`, `noto-fonts-emoji`, `ttf-jetbrains-mono-nerd`
#          (the Nerd Font also supplies the Waybar icons)
#        - `zsh`, `zsh-completions`, `zsh-autosuggestions`,
#          `zsh-syntax-highlighting` (default shell + native Arch plugins)
#        - `yay` (from CachyOS repo or built via `yay-bin` AUR fallback) +
#          AUR apps: `antigravity`, `antigravity-cli`
#   2. Never runs `sudo` on `~/.config/*` (fixes root-owned config bug).
#   3. Configures UWSM cleanly with Zsh as default login shell:
#        - Sets `/usr/bin/zsh` as default login shell (`chsh`)
#        - Deploys `~/.zprofile` (UWSM TTY1 autostart) + `~/.zshrc` (plugins,
#          history, keybinds, Git-aware prompt) and keeps `~/.bash_profile`
#          synced as a fallback
#        - `~/.config/uwsm/env` (+ `env-hyprland`) holds the few session env
#          vars that aren't defaults already
#        - Enables `hyprpolkitagent`, `hypridle`, `mako`, and `waybar` as
#          `systemd --user` services tied to `graphical-session.target` instead
#          of ad-hoc startup shell commands.
#   4. Deploys configs that start from each tool's upstream default and only
#      change what this setup needs (hyprland.lua = upstream example + [custom]
#      tagged lines; mako and Firefox are left fully default). Waybar uses
#      this repo's own config + dark style.
#   5. Retires files earlier versions of this repo installed that are now
#      defaults (mako config, Firefox user.js) and removes zsh-autocomplete.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

install_hyprland_packages() {
    log_step "Installing Hyprland, UWSM, ecosystem, portals, audio, and fonts"

    pac_install \
        hyprland \
        uwsm \
        kitty \
        hyprlauncher \
        hyprlock \
        hypridle \
        hyprpolkitagent \
        mako \
        libnotify \
        waybar \
        xdg-desktop-portal-hyprland \
        xdg-desktop-portal-gtk \
        dconf \
        adw-gtk-theme \
        qt5-wayland \
        qt6-wayland \
        qt6ct \
        breeze \
        breeze-icons \
        archlinux-xdg-menu \
        dolphin \
        firefox \
        wl-clipboard \
        grim \
        slurp \
        playerctl \
        pavucontrol \
        pipewire \
        pipewire-alsa \
        pipewire-pulse \
        pipewire-jack \
        wireplumber \
        noto-fonts \
        noto-fonts-cjk \
        noto-fonts-emoji \
        ttf-jetbrains-mono-nerd \
        zsh \
        zsh-completions \
        zsh-autosuggestions \
        zsh-syntax-highlighting

    log_ok "Hyprland minimal desktop and Zsh packages installed"
}

install_yay_and_aur_packages() {
    log_step "Setting up yay AUR helper and installing Antigravity apps"

    if command -v yay >/dev/null 2>&1; then
        log_ok "yay is already installed"
    elif pacman -Si yay >/dev/null 2>&1; then
        # CachyOS repo ships a prebuilt `yay` package
        pac_install yay
    else
        # Fallback for stock Arch (--skip-cachyos): build yay-bin from AUR
        pac_install base-devel git
        local tmpdir
        tmpdir="$(mktemp -d /tmp/yay-bin.XXXXXX)"
        git clone --depth=1 https://aur.archlinux.org/yay-bin.git "${tmpdir}/yay-bin"
        (cd "${tmpdir}/yay-bin" && makepkg -si --noconfirm)
        rm -rf "${tmpdir}"
        log_ok "Built and installed yay-bin from AUR"
    fi

    local aur_pkgs=(antigravity antigravity-cli)
    log_info "Installing AUR packages: ${aur_pkgs[*]}"
    yay -S --needed --noconfirm \
        --answerclean None \
        --answerdiff None \
        --answeredit None \
        "${aur_pkgs[@]}"
    log_ok "AUR packages installed: ${aur_pkgs[*]}"
}

deploy_user_configs() {
    log_step "Deploying user configuration files (owned by ${USER})"

    install_user_file "${CONFIG_DIR}/uwsm/env"                  "${HOME}/.config/uwsm/env"                  0644
    install_user_file "${CONFIG_DIR}/uwsm/env-hyprland"         "${HOME}/.config/uwsm/env-hyprland"         0644
    install_user_file "${CONFIG_DIR}/hypr/hyprland.lua"         "${HOME}/.config/hypr/hyprland.lua"         0644
    install_user_file "${CONFIG_DIR}/hypr/hypridle.conf"        "${HOME}/.config/hypr/hypridle.conf"        0644
    install_user_file "${CONFIG_DIR}/hypr/hyprlock.conf"        "${HOME}/.config/hypr/hyprlock.conf"        0644
    install_user_file "${CONFIG_DIR}/hypr/hyprlauncher.conf"    "${HOME}/.config/hypr/hyprlauncher.conf"    0644
    install_user_file "${CONFIG_DIR}/waybar/config.jsonc"       "${HOME}/.config/waybar/config.jsonc"       0644
    install_user_file "${CONFIG_DIR}/waybar/style.css"          "${HOME}/.config/waybar/style.css"          0644
    install_user_file "${CONFIG_DIR}/qt6ct/qt6ct.conf"          "${HOME}/.config/qt6ct/qt6ct.conf"          0644
    install_user_file "${CONFIG_DIR}/gtk-3.0/settings.ini"      "${HOME}/.config/gtk-3.0/settings.ini"      0644
    install_user_file "${CONFIG_DIR}/gtk-4.0/settings.ini"      "${HOME}/.config/gtk-4.0/settings.ini"      0644

    # Ensure Dolphin's desktop file menu cache is built for XDG_MENU_PREFIX=arch-
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        XDG_MENU_PREFIX=arch- kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
    fi

    # Default Dolphin to BreezeDark so its view background matches `breeze-dark`
    # icons (only when ColorScheme isn't already set, preserving user changes).
    if command -v kwriteconfig6 >/dev/null 2>&1 && command -v kreadconfig6 >/dev/null 2>&1; then
        if [[ -z "$(kreadconfig6 --file "${HOME}/.config/dolphinrc" --group UiSettings --key ColorScheme 2>/dev/null)" ]]; then
            kwriteconfig6 --file "${HOME}/.config/dolphinrc" --group UiSettings --key ColorScheme BreezeDark
            log_ok "Configured Dolphin ColorScheme=BreezeDark in ~/.config/dolphinrc"
        fi
    fi

    # Set system-wide dark theme preferences in dconf for xdg-desktop-portal-gtk
    # (Firefox, GTK3/4, libadwaita, Electron) when still at defaults.
    if command -v gsettings >/dev/null 2>&1; then
        local dbus_env=()
        if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "/run/user/${UID}/bus" ]]; then
            dbus_env=(env "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${UID}/bus")
        elif [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]] && command -v dbus-run-session >/dev/null 2>&1; then
            dbus_env=(dbus-run-session --)
        fi
        local cur_scheme cur_theme cur_icons
        cur_scheme="$("${dbus_env[@]}" gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || true)"
        if [[ -z "${cur_scheme}" || "${cur_scheme}" == "'default'" ]]; then
            "${dbus_env[@]}" gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' >/dev/null 2>&1 || true
            log_ok "Configured dark theme preference (org.gnome.desktop.interface color-scheme='prefer-dark')"
        fi
        cur_theme="$("${dbus_env[@]}" gsettings get org.gnome.desktop.interface gtk-theme 2>/dev/null || true)"
        if [[ -z "${cur_theme}" || "${cur_theme}" == "'Adwaita'" ]]; then
            "${dbus_env[@]}" gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark' >/dev/null 2>&1 || true
            log_ok "Configured GTK3 dark theme (org.gnome.desktop.interface gtk-theme='adw-gtk3-dark')"
        fi
        cur_icons="$("${dbus_env[@]}" gsettings get org.gnome.desktop.interface icon-theme 2>/dev/null || true)"
        if [[ -z "${cur_icons}" || "${cur_icons}" == "'Adwaita'" ]]; then
            "${dbus_env[@]}" gsettings set org.gnome.desktop.interface icon-theme 'breeze-dark' >/dev/null 2>&1 || true
            log_ok "Configured GTK icon theme (org.gnome.desktop.interface icon-theme='breeze-dark')"
        fi
    fi

    # Deploy Zsh login profile (~/.zprofile with UWSM autostart) and ~/.zshrc
    mkdir -p "${HOME}/.local/share/zsh"
    install_user_file "${CONFIG_DIR}/zsh/zprofile" "${HOME}/.zprofile" 0644
    install_user_file "${CONFIG_DIR}/zsh/zshrc"    "${HOME}/.zshrc"    0644

    # Keep UWSM TTY1 autostart in ~/.bash_profile as a fallback if bash is ever used
    local uwsm_block
    uwsm_block='if command -v uwsm >/dev/null 2>&1 && uwsm check may-start -q; then
    exec uwsm start hyprland.desktop
fi'
    ensure_managed_block "${HOME}/.bash_profile" "UWSM Hyprland Autostart" "${uwsm_block}"
}

configure_default_shell_zsh() {
    log_step "Setting Zsh (/usr/bin/zsh) as the default login shell for ${USER}"

    local zsh_bin="/usr/bin/zsh"
    if [[ ! -x "${zsh_bin}" ]]; then
        log_err "${zsh_bin} not found even after installation."
        exit 1
    fi

    local current_shell
    current_shell="$(getent passwd "${USER}" | cut -d: -f7)"

    if [[ "${current_shell}" == "${zsh_bin}" ]]; then
        log_ok "Default login shell for ${USER} is already ${zsh_bin}"
        return 0
    fi

    sudo chsh -s "${zsh_bin}" "${USER}"
    log_ok "Changed default login shell for ${USER}: ${current_shell} -> ${zsh_bin}"
}

ensure_user_service() {
    local svc="$1"
    local exec_start="$2"
    local desc="$3"

    # If the package ships a systemd user unit, use it; otherwise create a clean fallback unit.
    if ! systemctl --user cat "${svc}.service" >/dev/null 2>&1; then
        local unit_path="${HOME}/.config/systemd/user/${svc}.service"
        mkdir -p "${HOME}/.config/systemd/user"
        cat <<EOF > "${unit_path}"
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
        log_info "Created fallback user unit: ${unit_path}"
        systemctl --user daemon-reload >/dev/null 2>&1 || true
    fi

    systemctl --user enable "${svc}.service" >/dev/null 2>&1 || true
    log_ok "Enabled user service: ${svc}.service"
}

enable_session_services() {
    log_step "Enabling PipeWire and UWSM-managed Wayland user services"

    systemctl --user enable pipewire.service pipewire-pulse.service wireplumber.service >/dev/null 2>&1 || true

    ensure_user_service "hyprpolkitagent" "/usr/lib/hyprpolkitagent/hyprpolkitagent" "Hyprland Polkit Authentication Agent"
    ensure_user_service "hypridle"        "/usr/bin/hypridle"        "Hyprland Idle Daemon"
    ensure_user_service "waybar"          "/usr/bin/waybar"          "Waybar Status Bar"
    ensure_user_service "mako"            "/usr/bin/mako"            "Mako Notification Daemon"

    # When re-run inside a live session, pick up the new configs right away
    # (try-restart only touches units that are already running).
    systemctl --user try-restart hypridle.service waybar.service mako.service >/dev/null 2>&1 || true

    log_ok "All session user services enabled (they will launch automatically on Hyprland start)"
}

retire_old_defaults() {
    log_step "Retiring configs that are now left at their upstream defaults"

    # mako falls back to its built-in defaults when no config file exists.
    retire_file user "${HOME}/.config/mako/config" \
        6722ccb517a3df3ef5a2a35ba71c7f8e3fb72ca6ce79bc7fd7480b10f32f5e5e

    # zsh-autocomplete draws a live candidate list under the prompt; the inline
    # one-suggestion behavior comes from zsh-autosuggestions instead.
    if pacman -Qq zsh-autocomplete >/dev/null 2>&1; then
        sudo pacman -Rns --noconfirm zsh-autocomplete
        log_ok "Removed zsh-autocomplete"
    fi
}

# Earlier versions copied a VA-API user.js into Firefox profiles. Current Firefox
# already does Wayland + VA-API hardware decoding on Intel by default, so undo it.
# Deleting user.js alone isn't enough: Firefox has already copied those prefs
# into prefs.js, so they are stripped there too (only while Firefox is closed).
retire_firefox_userjs() {
    log_step "Reverting Firefox to its default video/Wayland settings"

    # Firefox 147+ creates new profiles under $XDG_CONFIG_HOME/mozilla; older ones live in ~/.mozilla.
    local profiles=() root
    for root in "${HOME}/.mozilla/firefox" "${XDG_CONFIG_HOME:-${HOME}/.config}/mozilla/firefox"; do
        [[ -d "${root}" ]] || continue
        mapfile -t -O "${#profiles[@]}" profiles < <(find "${root}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null || true)
    done

    local prof found=0
    for prof in "${profiles[@]}"; do
        [[ -f "${prof}/user.js" ]] || continue
        [[ "$(sha256sum "${prof}/user.js" | awk '{print $1}')" == "cdd1b2dcb2b0d28cdaf0c033ba4baa5af394bf1ec98cb9e8abb8bbaaea172dd8" ]] || continue
        found=1

        if pgrep -u "${USER}" -x firefox >/dev/null 2>&1; then
            log_warn "Firefox is running; close it and re-run './install.sh --stage hyprland' to revert ${prof}."
            continue
        fi

        retire_file user "${prof}/user.js" \
            cdd1b2dcb2b0d28cdaf0c033ba4baa5af394bf1ec98cb9e8abb8bbaaea172dd8

        if [[ -f "${prof}/prefs.js" ]]; then
            cp -a "${prof}/prefs.js" "${prof}/prefs.js.bak.$(date +%Y%m%d-%H%M%S)"
            sed -i -E '/^user_pref\("(media\.ffmpeg\.vaapi\.enabled|media\.hardware-video-decoding\.force-enabled|media\.rdd-ffmpeg\.enabled|gfx\.webrender\.all|widget\.use-xdg-desktop-portal\.file-picker)"/d' "${prof}/prefs.js"
            log_ok "Reset the old VA-API prefs to Firefox defaults in ${prof}/prefs.js"
        fi
    done

    (( found )) || log_ok "No Firefox profile uses the old user.js; nothing to revert"
}

main() {
    require_not_root
    require_arch
    require_network
    init_sudo
    ensure_system_synced

    install_hyprland_packages
    install_yay_and_aur_packages
    deploy_user_configs
    retire_old_defaults
    configure_default_shell_zsh
    enable_session_services
    retire_firefox_userjs

    mkdir -p "${STATE_DIR}"
    date -Iseconds > "${STATE_DIR}/stage2b.done"

    if [[ "${_ARCH_SETUP_ORCHESTRATED:-0}" == "1" ]]; then
        log_ok "Stage 2b (Hyprland + UWSM + Minimal Ecosystem) complete!"
    else
        printf '\n'
        log_ok "======================================================================"
        log_ok "Stage 2b (Hyprland + UWSM + Minimal Ecosystem) complete!"
        log_ok "Reboot now, log in at TTY1, and Hyprland will launch automatically."
        log_ok "Inside Hyprland, run:  ./install.sh --verify"
        log_ok "======================================================================"
    fi
}

main "$@"
