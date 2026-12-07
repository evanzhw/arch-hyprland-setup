#!/usr/bin/env bash
# ==============================================================================
# Module: 05-apps.sh (apps)
#
# Installs `yay` (from the CachyOS repo, or built from `yay-bin` as fallback)
# plus the extra repository and AUR packages declared in `PACMAN_APPS` and
# `AUR_APPS`. Edit those arrays and re-run this module anytime to add packages.
# ==============================================================================

MODULE_ID="apps"
MODULE_NAME="Extra & AUR Apps"
MODULE_DESC="yay AUR helper and additional user packages (antigravity, antigravity-cli)"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=1
MODULE_NEEDS_SYNC=1
MODULE_INCLUDE_IN_ALL=1

# Official Arch / CachyOS repository packages
PACMAN_APPS=()

# AUR packages installed via yay
AUR_APPS=(
    antigravity
    antigravity-cli
)

module_check_prereqs() { require_booted_cachyos; }

module_status() {
    local all_pkgs=("${PACMAN_APPS[@]}" "${AUR_APPS[@]}")
    local total=${#all_pkgs[@]} installed=0 pkg

    for pkg in "${all_pkgs[@]}"; do
        is_pkg_installed "${pkg}" && installed=$((installed + 1))
    done

    if command -v yay >/dev/null 2>&1 && (( installed == total )); then
        printf 'installed (%d/%d)\n' "${installed}" "${total}"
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

    log_ok "Extra & AUR apps setup complete!"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
