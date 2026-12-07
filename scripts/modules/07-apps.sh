#!/usr/bin/env bash
# ==============================================================================
# Module: 07-apps.sh (apps)
#
# Runs inside an active Hyprland session (required for browser-based GitHub
# authentication). Installs `yay` (from the CachyOS repo, or built from
# `yay-bin` as fallback), installs the extra repository and AUR packages
# declared in `PACMAN_APPS` and `AUR_APPS`, and runs interactive GitHub CLI
# (`gh`) authentication when needed. Edit the package arrays and re-run this
# module anytime to add packages.
# ==============================================================================

MODULE_ID="apps"
MODULE_NAME="Extra & AUR Apps"
MODULE_DESC="yay AUR helper, GitHub CLI (gh), and extra packages (zed, antigravity, antigravity-cli)"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=1
MODULE_NEEDS_SYNC=1
MODULE_INCLUDE_IN_ALL=1

# Official Arch / CachyOS repository packages
PACMAN_APPS=(
    github-cli
    zed
)

# AUR packages installed via yay
AUR_APPS=(
    antigravity
    antigravity-cli
)

module_check_prereqs() {
    require_booted_cachyos || return 1
    require_hyprland_session "browser required for GitHub CLI auth"
}

module_status() {
    local all_pkgs=("${PACMAN_APPS[@]}" "${AUR_APPS[@]}")
    local total=${#all_pkgs[@]} installed=0 pkg

    for pkg in "${all_pkgs[@]}"; do
        is_pkg_installed "${pkg}" && installed=$((installed + 1))
    done

    if command -v yay >/dev/null 2>&1 && (( installed == total )); then
        if command -v gh >/dev/null 2>&1 && ! gh auth status >/dev/null 2>&1; then
            printf 'partial (%d/%d, gh login needed)\n' "${installed}" "${total}"
        else
            printf 'installed (%d/%d)\n' "${installed}" "${total}"
        fi
    elif command -v yay >/dev/null 2>&1 || (( installed > 0 )); then
        printf 'partial (%d/%d)\n' "${installed}" "${total}"
    else
        printf 'not installed\n'
    fi
}

ensure_yay() {
    log_step "Ensuring yay AUR helper is installed"
    if command -v yay >/dev/null 2>&1; then
        log_ok "yay is already installed"
        return 0
    fi

    if pacman -Si yay >/dev/null 2>&1; then
        pac_install yay
        return 0
    fi

    pac_install base-devel git
    local tmpdir
    tmpdir="$(mktemp -d /tmp/yay-bin.XXXXXX)"
    git clone --depth=1 https://aur.archlinux.org/yay-bin.git "${tmpdir}/yay-bin"
    (cd "${tmpdir}/yay-bin" && makepkg -si --noconfirm)
    rm -rf "${tmpdir}"
    log_ok "Built and installed yay-bin"
}

# Authenticate GitHub CLI interactively if not already logged in, and configure
# git to use gh for GitHub HTTPS credentials.
setup_github_cli() {
    log_step "Configuring GitHub CLI (gh)"

    if ! command -v gh >/dev/null 2>&1; then
        log_warn "gh not found; skipping GitHub CLI authentication"
        return 0
    fi

    if gh auth status >/dev/null 2>&1; then
        log_ok "GitHub CLI is already authenticated"
    elif [[ ! -t 0 ]]; then
        log_warn "Non-interactive shell; run 'gh auth login' manually to authenticate GitHub CLI"
        return 0
    else
        log_info "Launching 'gh auth login' — follow the prompts to sign in to GitHub..."
        gh auth login
    fi

    if gh auth status >/dev/null 2>&1; then
        gh auth setup-git >/dev/null 2>&1 || true
        log_ok "GitHub CLI git credential helper configured"
    fi
}

module_run() {
    if (( ${#PACMAN_APPS[@]} > 0 )); then
        log_step "Installing extra repository packages"
        pac_install "${PACMAN_APPS[@]}"
    fi

    ensure_yay

    if (( ${#AUR_APPS[@]} > 0 )); then
        log_step "Installing AUR packages via yay"
        yay -S --needed --noconfirm \
            --answerclean None --answerdiff None --answeredit None \
            "${AUR_APPS[@]}"
        log_ok "AUR packages installed: ${AUR_APPS[*]}"
    fi

    setup_github_cli

    log_ok "Extra & AUR apps setup complete!"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
