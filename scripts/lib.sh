#!/usr/bin/env bash
# ==============================================================================
# Shared Helper Library for Arch + CachyOS + Intel Core Ultra + Hyprland Setup
# ==============================================================================

# Guard against double-sourcing
[[ -n "${_ARCH_SETUP_LIB_LOADED:-}" ]] && return 0
_ARCH_SETUP_LIB_LOADED=1

set -Eeuo pipefail

# Resolve repository root reliably regardless of invocation directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_DIR="${REPO_ROOT}/configs"
STATE_DIR="${HOME}/.local/state/arch-hyprland-setup"

# Terminal colors (disabled automatically if stdout is not a tty)
if [[ -t 1 ]]; then
    C_RESET='\033[0m'
    C_BOLD='\033[1m'
    C_BLUE='\033[1;34m'
    C_GREEN='\033[1;32m'
    C_YELLOW='\033[1;33m'
    C_RED='\033[1;31m'
else
    C_RESET='' C_BOLD='' C_BLUE='' C_GREEN='' C_YELLOW='' C_RED=''
fi

log_info()  { printf '%b[INFO]%b  %s\n' "${C_BLUE}"   "${C_RESET}" "$*"; }
log_ok()    { printf '%b[OK]%b    %s\n' "${C_GREEN}"  "${C_RESET}" "$*"; }
log_warn()  { printf '%b[WARN]%b  %s\n' "${C_YELLOW}" "${C_RESET}" "$*" >&2; }
log_err()   { printf '%b[ERR]%b   %s\n' "${C_RED}"    "${C_RESET}" "$*" >&2; }
log_step()  { printf '\n%b==> %s%b\n'   "${C_BOLD}"   "$*"         "${C_RESET}"; }

on_error() {
    local exit_code=$?
    local line_no=$1
    local cmd=$2
    log_err "Command failed (exit ${exit_code}) at line ${line_no}: ${cmd}"
    exit "${exit_code}"
}
trap 'on_error "${LINENO}" "${BASH_COMMAND}"' ERR

require_not_root() {
    if [[ "${EUID}" -eq 0 ]]; then
        log_err "Do NOT run this script as root or with sudo."
        log_err "Run as your regular user (with sudo privileges) so ~/.config files keep correct ownership."
        exit 1
    fi
}

require_arch() {
    if [[ ! -f /etc/arch-release ]]; then
        log_err "This script is designed for Arch Linux (/etc/arch-release not found)."
        exit 1
    fi
}

require_network() {
    if ping -c 1 -W 3 archlinux.org >/dev/null 2>&1; then
        return 0
    fi
    if command -v curl >/dev/null 2>&1 && curl -fsSI --max-time 5 https://archlinux.org >/dev/null 2>&1; then
        return 0
    fi
    log_err "No internet connection detected (cannot reach archlinux.org via ICMP or HTTPS)."
    log_err "Connect to Wi-Fi first (e.g. 'nmcli device wifi connect <SSID> --ask' or 'nmtui') and retry."
    exit 1
}

init_sudo() {
    log_info "Requesting sudo credentials..."
    sudo -v
    # Keep sudo timestamp alive until script finishes
    while true; do
        sudo -n true 2>/dev/null || exit 0
        sleep 50
        kill -0 "$$" 2>/dev/null || exit 0
    done 2>/dev/null &
    SUDO_KEEPALIVE_PID=$!
    trap 'kill "${SUDO_KEEPALIVE_PID}" 2>/dev/null || true' EXIT
}

# Sync databases and upgrade installed packages once per installer run so
# `pac_install` never hits stale mirror 404s or performs a partial upgrade.
ensure_system_synced() {
    if [[ "${_ARCH_SETUP_SYNCED:-0}" == "1" ]]; then
        return 0
    fi
    log_info "Synchronizing package databases and upgrading system (pacman -Syu)..."
    sudo pacman -Syu --noconfirm
    export _ARCH_SETUP_SYNCED=1
}

# Ensure Early KMS for Intel Xe3 (`xe` module) when mkinitcpio's `kms` hook was removed.
# Sets EARLY_KMS_UPDATED=1 if /etc/mkinitcpio.conf was modified.
EARLY_KMS_UPDATED=0
configure_early_kms_xe() {
    EARLY_KMS_UPDATED=0
    log_step "Checking Early KMS for Intel Xe3 (xe kernel module) in mkinitcpio"
    local conf="/etc/mkinitcpio.conf"

    # Arch's default HOOKS include `kms`, which already puts every DRM driver
    # the machine uses (xe on Panther Lake) into the initramfs. Only add xe to
    # MODULES by hand when that hook has been removed.
    if grep -Eq '^HOOKS=\([^)]*\bkms\b' "${conf}"; then
        log_ok "'kms' hook present in ${conf}; xe is loaded early without changes"
        return 0
    fi

    if grep -Eq '^MODULES=\([^)]*\bxe\b[^)]*\)' "${conf}"; then
        log_ok "'xe' module already present in ${conf}"
        return 0
    fi

    sudo cp -a "${conf}" "${conf}.bak.$(date +%Y%m%d-%H%M%S)"
    sudo sed -i -E 's/^MODULES=\(([^)]*)\)/MODULES=(xe \1)/; s/MODULES=\(xe \)/MODULES=(xe)/' "${conf}"
    EARLY_KMS_UPDATED=1
    log_ok "Added 'xe' to MODULES in ${conf}"
}

# Install pacman packages idempotently (--needed avoids unnecessary reinstalls)
pac_install() {
    local pkgs=("$@")
    if (( ${#pkgs[@]} == 0 )); then
        return 0
    fi
    log_info "Installing packages: ${pkgs[*]}"
    sudo pacman -S --needed --noconfirm "${pkgs[@]}"
}

# Install a root-owned system config file with timestamped backup if changed
install_root_file() {
    local src="$1"
    local dst="$2"
    local mode="${3:-0644}"

    if sudo test -f "${dst}" && sudo cmp -s "${src}" "${dst}"; then
        log_ok "Unchanged: ${dst}"
        return 0
    fi

    if sudo test -f "${dst}"; then
        local bak="${dst}.bak.$(date +%Y%m%d-%H%M%S)"
        sudo cp -a "${dst}" "${bak}"
        log_warn "Backed up existing ${dst} -> ${bak}"
    fi

    sudo install -Dm"${mode}" "${src}" "${dst}"
    log_ok "Installed: ${dst}"
}

# Install a user-owned config file (NEVER owned by root) with backup if changed
install_user_file() {
    local src="$1"
    local dst="$2"
    local mode="${3:-0644}"

    if [[ -f "${dst}" ]] && cmp -s "${src}" "${dst}"; then
        log_ok "Unchanged: ${dst}"
        return 0
    fi

    if [[ -f "${dst}" ]]; then
        local bak="${dst}.bak.$(date +%Y%m%d-%H%M%S)"
        cp -a "${dst}" "${bak}"
        log_warn "Backed up existing ${dst} -> ${bak}"
    fi

    install -Dm"${mode}" "${src}" "${dst}"
    log_ok "Installed: ${dst}"
}

# Locate active Limine configuration file on /boot
find_limine_conf() {
    local candidates=(
        "/boot/limine.conf"
        "/boot/limine/limine.conf"
        "/boot/EFI/limine/limine.conf"
        "/boot/EFI/BOOT/limine.conf"
    )
    local path
    for path in "${candidates[@]}"; do
        if sudo test -f "${path}"; then
            printf '%s\n' "${path}"
            return 0
        fi
    done
    return 1
}

# Insert or update a managed marker block in a file idempotently
ensure_managed_block() {
    local target="$1"
    local marker="$2"
    local content="$3"
    local begin_tag="# >>> ${marker} >>>"
    local end_tag="# <<< ${marker} <<<"
    local desired_block
    desired_block="$(printf '%s\n%s\n%s' "${begin_tag}" "${content}" "${end_tag}")"

    mkdir -p "$(dirname "${target}")"
    touch "${target}"

    if grep -Fq "${begin_tag}" "${target}" && grep -Fq "${end_tag}" "${target}"; then
        local existing_block
        existing_block="$(awk -v b="${begin_tag}" -v e="${end_tag}" '
            $0 == b { inside=1 }
            inside  { print }
            $0 == e && inside { exit }
        ' "${target}")"
        if [[ "${existing_block}" == "${desired_block}" ]]; then
            log_ok "Managed block '${marker}' unchanged in ${target}"
            return 0
        fi

        local bak="${target}.bak.$(date +%Y%m%d-%H%M%S)"
        cp -a "${target}" "${bak}"
        log_warn "Backed up existing ${target} -> ${bak}"

        local tmp_target
        tmp_target="$(mktemp "${target}.tmp.XXXXXX")"
        REPL_BLOCK="${desired_block}" awk -v b="${begin_tag}" -v e="${end_tag}" '
            $0 == b { print ENVIRON["REPL_BLOCK"]; skip=1; next }
            $0 == e && skip { skip=0; next }
            !skip { print }
        ' "${target}" > "${tmp_target}"
        mv "${tmp_target}" "${target}"
        log_ok "Updated '${marker}' block in ${target}"
        return 0
    fi

    {
        printf '\n%s\n' "${desired_block}"
    } >> "${target}"
    log_ok "Added '${marker}' block to ${target}"
}

# Retire a config file that earlier versions of this repo installed but that is
# now left to the package default. Only acts if the file is byte-identical to
# what we shipped (matched by sha256), so files you edited yourself are kept.
# The file is moved aside to <path>.bak.<timestamp>, never deleted.
#   retire_file <user|root> <path> <sha256>
retire_file() {
    local owner="$1"
    local path="$2"
    local sha="$3"
    local run=()
    [[ "${owner}" == "root" ]] && run=(sudo)

    if ! "${run[@]}" test -f "${path}"; then
        return 0
    fi

    local current
    current="$("${run[@]}" sha256sum "${path}" | awk '{print $1}')"
    if [[ "${current}" != "${sha}" ]]; then
        log_warn "Leaving ${path} in place: it differs from the version this repo installed (edited by you?)."
        return 0
    fi

    local bak="${path}.bak.$(date +%Y%m%d-%H%M%S)"
    "${run[@]}" mv "${path}" "${bak}"
    log_ok "Retired ${path} -> ${bak} (package default applies now)"
}
