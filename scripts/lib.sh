#!/usr/bin/env bash
# ==============================================================================
# scripts/lib.sh — Shared Helper Library
#
# Sourced by `install.sh` and every script in `scripts/modules/`. Provides
# colorized logging, Arch/non-root/network guards, sudo keepalive sharing across
# batches, pacman/Limine helpers, idempotent config installation, and the
# `run_module` lifecycle for standalone execution.
# ==============================================================================

[[ -n "${_ARCH_SETUP_LIB_LOADED:-}" ]] && return 0
_ARCH_SETUP_LIB_LOADED=1

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MODULES_DIR="${SCRIPT_DIR}/modules"
CONFIG_DIR="${REPO_ROOT}/configs"

# Terminal colors (disabled when stdout is not a TTY)
if [[ -t 1 ]]; then
    C_RESET='\033[0m'
    C_BOLD='\033[1m'
    C_DIM='\033[2m'
    C_BLUE='\033[1;34m'
    C_CYAN='\033[1;36m'
    C_GREEN='\033[1;32m'
    C_YELLOW='\033[1;33m'
    C_RED='\033[1;31m'
else
    C_RESET='' C_BOLD='' C_DIM='' C_BLUE='' C_CYAN='' C_GREEN='' C_YELLOW='' C_RED=''
fi

log_info() { printf '%b[INFO]%b  %s\n' "${C_BLUE}"   "${C_RESET}" "$*"; }
log_ok()   { printf '%b[OK]%b    %s\n' "${C_GREEN}"  "${C_RESET}" "$*"; }
log_warn() { printf '%b[WARN]%b  %s\n' "${C_YELLOW}" "${C_RESET}" "$*" >&2; }
log_err()  { printf '%b[ERR]%b   %s\n' "${C_RED}"    "${C_RESET}" "$*" >&2; }
log_step() { printf '\n%b==> %s%b\n'   "${C_BOLD}"   "$*"         "${C_RESET}"; }

if [[ "${_ARCH_SETUP_PROBING:-0}" != "1" ]]; then
    trap 'ec=$?; log_err "Command failed (exit ${ec}) at line ${LINENO}: ${BASH_COMMAND}"; exit "${ec}"' ERR
fi

# --- Environment & privileges -------------------------------------------------
# Basic safety guards plus a shared sudo keepalive so multi-module runs only
# prompt for a password once.

require_not_root() {
    if [[ "${EUID}" -eq 0 ]]; then
        log_err "Run as your regular user, not root or with sudo."
        exit 1
    fi
}

require_arch() {
    if [[ ! -f /etc/arch-release ]]; then
        log_err "This setup targets Arch Linux (/etc/arch-release not found)."
        exit 1
    fi
}

require_network() {
    if ping -c 1 -W 3 archlinux.org >/dev/null 2>&1 \
        || { command -v curl >/dev/null 2>&1 && curl -fsSI --max-time 5 https://archlinux.org >/dev/null 2>&1; }; then
        return 0
    fi
    log_err "No internet connection (cannot reach archlinux.org). Connect to Wi-Fi and retry."
    exit 1
}

init_sudo() {
    if [[ "${_ARCH_SETUP_SUDO_READY:-0}" == "1" ]] && sudo -n true 2>/dev/null; then
        return 0
    fi
    log_info "Requesting sudo credentials..."
    sudo -v
    while true; do
        sudo -n true 2>/dev/null || exit 0
        sleep 50
        kill -0 "$$" 2>/dev/null || exit 0
    done 2>/dev/null &
    SUDO_KEEPALIVE_PID=$!
    export _ARCH_SETUP_SUDO_READY=1
    trap 'kill "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true' EXIT
}

# --- Prerequisite checks ------------------------------------------------------
# Predicates used by modules' `module_check_prereqs()` hooks. Return 0 when
# satisfied; otherwise print a concise reason for the menu/CLI and return 1.

is_pkg_installed() {
    command -v pacman >/dev/null 2>&1 && [[ "$(pacman -Qq "$1" 2>/dev/null)" == "$1" ]]
}

is_booted_cachyos() {
    [[ "$(uname -r)" == *cachyos* ]] && is_pkg_installed linux-cachyos
}

require_booted_cachyos() {
    if is_booted_cachyos; then
        return 0
    fi
    if is_pkg_installed linux-cachyos; then
        printf 'reboot into linux-cachyos first (currently running %s)\n' "$(uname -r)"
    else
        printf 'install and boot into linux-cachyos first (run cachyos-kernel)\n'
    fi
    return 1
}

is_in_hyprland() {
    [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]
}

require_hyprland_session() {
    if is_in_hyprland; then
        return 0
    fi
    local reason="${1:+ (${1})}"
    if is_pkg_installed hyprland; then
        printf 'run inside an active Hyprland session%s\n' "${reason}"
    else
        printf 'install hyprland and run inside a Hyprland session%s\n' "${reason}"
    fi
    return 1
}

# --- Pacman & boot helpers ----------------------------------------------------
# Ensures `pacman -Syu` runs at most once per session, wraps idempotent installs,
# clears stale cache/download-* dirs cleanly, and locates Limine across layouts.

ensure_system_synced() {
    [[ "${_ARCH_SETUP_SYNCED:-0}" == "1" ]] && return 0
    log_info "Updating package databases and system (pacman -Syu)..."
    sudo pacman -Syu --noconfirm
    export _ARCH_SETUP_SYNCED=1
}

pac_install() {
    (( $# == 0 )) && return 0
    log_info "Installing packages: $*"
    sudo pacman -S --needed --noconfirm "$@"
}

clear_pacman_cache() {
    if [[ -d /var/cache/pacman/pkg ]]; then
        sudo find /var/cache/pacman/pkg -mindepth 1 -maxdepth 1 -type d -name 'download-*' -exec rm -rf -- {} +
    fi
    # --noconfirm answers "No" to -Scc's "remove ALL files", so feed "y" explicitly.
    { yes || true; } | sudo pacman -Scc >/dev/null
}

find_limine_conf() {
    local path
    for path in \
        /boot/limine.conf \
        /boot/limine/limine.conf \
        /boot/EFI/limine/limine.conf \
        /boot/EFI/BOOT/limine.conf; do
        if sudo test -f "${path}"; then
            printf '%s\n' "${path}"
            return 0
        fi
    done
    return 1
}

# --- Config file installation -------------------------------------------------
# Copies repo configs to user or root destinations only when content differs.

_install_file() {
    local owner="$1" src="$2" dst="$3" mode="${4:-0644}"
    local run=()
    [[ "${owner}" == "root" ]] && run=(sudo)

    if "${run[@]}" test -f "${dst}" && "${run[@]}" cmp -s "${src}" "${dst}"; then
        log_ok "Unchanged: ${dst}"
        return 0
    fi

    "${run[@]}" install -Dm"${mode}" "${src}" "${dst}"
    log_ok "Installed: ${dst}"
}

install_root_file() { _install_file root "$@"; }
install_user_file() { _install_file user "$@"; }

# --- Module execution lifecycle -----------------------------------------------
# Entry point invoked when a module script runs directly or via `install.sh`.
# Enforces user/OS safety, module prerequisites, network, sudo, and system sync.

run_module() {
    require_not_root
    require_arch

    if declare -F module_check_prereqs >/dev/null 2>&1; then
        local reason=""
        if ! reason="$(module_check_prereqs)"; then
            log_err "Cannot run '${MODULE_NAME:-${MODULE_ID:-module}}': ${reason:-prerequisite not met}"
            exit 1
        fi
    fi

    [[ "${MODULE_NEEDS_NETWORK:-0}" == "1" ]] && require_network
    [[ "${MODULE_NEEDS_SUDO:-0}"    == "1" ]] && init_sudo
    [[ "${MODULE_NEEDS_SYNC:-0}"    == "1" ]] && ensure_system_synced

    module_run "$@"
}
