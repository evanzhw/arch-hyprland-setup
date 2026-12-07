#!/usr/bin/env bash
# ==============================================================================
# Module: 04-zsh.sh (zsh)
#
# Installs Zsh and official Arch plugins (`zsh-completions`, `zsh-autosuggestions`,
# `zsh-syntax-highlighting`), deploys `~/.zprofile` (UWSM TTY1 autostart) and
# `~/.zshrc`, and switches the user's default login shell to `/usr/bin/zsh`.
# ==============================================================================

MODULE_ID="zsh"
MODULE_NAME="Zsh Shell"
MODULE_DESC="Zsh default login shell, official Arch plugins, ~/.zprofile (UWSM) & ~/.zshrc"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=1
MODULE_NEEDS_SYNC=1
MODULE_INCLUDE_IN_ALL=1

module_check_prereqs() { require_booted_cachyos; }

module_status() {
    local login_shell
    login_shell="$(getent passwd "${USER}" 2>/dev/null | cut -d: -f7 || true)"
    if is_pkg_installed zsh && [[ "${login_shell}" == */zsh && -f "${HOME}/.zshrc" ]]; then
        printf 'configured\n'
    else
        printf 'not configured\n'
    fi
}

module_run() {
    log_step "Installing Zsh and plugins"
    pac_install zsh zsh-completions zsh-autosuggestions zsh-syntax-highlighting

    log_step "Deploying ~/.zprofile and ~/.zshrc"
    mkdir -p "${HOME}/.local/share/zsh"
    install_user_file "${CONFIG_DIR}/zsh/zprofile" "${HOME}/.zprofile"
    install_user_file "${CONFIG_DIR}/zsh/zshrc"    "${HOME}/.zshrc"

    log_step "Setting /usr/bin/zsh as default login shell"
    local current_shell
    current_shell="$(getent passwd "${USER}" | cut -d: -f7)"
    if [[ "${current_shell}" == "/usr/bin/zsh" ]]; then
        log_ok "Default shell is already /usr/bin/zsh"
    else
        sudo chsh -s /usr/bin/zsh "${USER}"
        log_ok "Default shell changed: ${current_shell} -> /usr/bin/zsh"
    fi

    log_ok "Zsh setup complete! Open a new terminal to apply changes."
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
