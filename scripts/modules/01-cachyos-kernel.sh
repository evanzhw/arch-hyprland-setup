#!/usr/bin/env bash
# ==============================================================================
# Module: 01-cachyos-kernel.sh (cachyos-kernel)
#
# Installs the CachyOS repositories (x86-64-v3/v4 optimized packages), switches
# native packages cleanly, installs `linux-cachyos` + Intel firmware/microcode,
# ensures Early KMS for Intel Xe3 (`xe`), and adds a default Limine boot entry
# while keeping the stock Arch entry as a fallback until `cleanup` runs.
# ==============================================================================

MODULE_ID="cachyos-kernel"
MODULE_NAME="CachyOS Kernel"
MODULE_DESC="CachyOS repos, linux-cachyos kernel, Early KMS (xe), Limine boot entry"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=1
MODULE_NEEDS_SYNC=0
MODULE_INCLUDE_IN_ALL=0

module_check_prereqs() { return 0; }

module_status() {
    if is_booted_cachyos; then
        printf 'active (%s)\n' "$(uname -r)"
    elif is_pkg_installed linux-cachyos; then
        printf 'installed (reboot required)\n'
    else
        printf 'not installed\n'
    fi
}

# Download and run CachyOS's official repository installer once.
add_cachyos_repo() {
    if grep -Eq '^\[cachyos' /etc/pacman.conf; then
        log_ok "CachyOS repositories already configured"
        return 0
    fi

    log_step "Adding CachyOS repositories"
    pac_install curl tar

    local tmpdir
    tmpdir="$(mktemp -d /tmp/cachyos-repo.XXXXXX)"
    curl -fsSL "https://mirror.cachyos.org/cachyos-repo.tar.xz" -o "${tmpdir}/cachyos-repo.tar.xz"
    tar -xf "${tmpdir}/cachyos-repo.tar.xz" -C "${tmpdir}"
    (cd "${tmpdir}/cachyos-repo" && sudo ./cachyos-repo.sh)
    rm -rf "${tmpdir}"
    log_ok "CachyOS repositories added"
}

# Refresh Arch & CachyOS keyrings; falls back to importing the CachyOS master
# key directly if mirror/signature state is stale.
refresh_keyrings() {
    log_info "Refreshing Arch and CachyOS keyrings..."
    sudo pacman -Syy --noconfirm
    if ! sudo pacman -S --needed --noconfirm archlinux-keyring cachyos-keyring; then
        log_warn "Keyring sync failed; importing CachyOS master key..."
        sudo pacman-key --recv-keys F3B607488DB35A47 --keyserver keyserver.ubuntu.com
        sudo pacman-key --lsign-key F3B607488DB35A47
        sudo pacman-key --populate archlinux cachyos
        clear_pacman_cache
        sudo pacman -Syy --noconfirm
        sudo pacman -S --needed --noconfirm archlinux-keyring cachyos-keyring
    fi
    sudo pacman-key --populate archlinux cachyos
}

pacman_with_retry() {
    sudo pacman "$@" && return 0

    log_warn "pacman failed; clearing cache, refreshing mirrors/keyrings, and retrying once..."
    clear_pacman_cache
    command -v cachyos-rate-mirrors >/dev/null 2>&1 && sudo cachyos-rate-mirrors || true
    refresh_keyrings
    sudo pacman "$@"
}

# Perform a full `-Syu` upgrade and reinstall native repo packages from the
# higher-priority CachyOS repos (AUR/foreign packages are untouched).
switch_to_cachyos_packages() {
    log_step "Syncing databases and switching native packages to CachyOS builds"

    # Drop cached stock Arch tarballs to avoid PGP signature collisions with CachyOS rebuilds.
    clear_pacman_cache
    refresh_keyrings
    pacman_with_retry -Syu --noconfirm
    export _ARCH_SETUP_SYNCED=1

    local native_pkgs=()
    mapfile -t native_pkgs < <(pacman -Qqn)
    if (( ${#native_pkgs[@]} > 0 )); then
        log_info "Reinstalling ${#native_pkgs[@]} native packages from CachyOS repos..."
        pacman_with_retry -S --noconfirm "${native_pkgs[@]}"
    fi
    log_ok "Native packages switched to CachyOS builds"
}

# Arch's default `kms` mkinitcpio hook already loads `xe` early; only add `xe`
# to MODULES manually if that hook has been removed.
ensure_early_kms_xe() {
    local conf="/etc/mkinitcpio.conf"
    if grep -Eq '^HOOKS=\([^)]*\bkms\b' "${conf}" || grep -Eq '^MODULES=\([^)]*\bxe\b' "${conf}"; then
        return 0
    fi
    sudo sed -i -E 's/^MODULES=\(([^)]*)\)/MODULES=(xe \1)/; s/MODULES=\(xe \)/MODULES=(xe)/' "${conf}"
    log_ok "Added 'xe' to MODULES in ${conf}"
}

install_kernel() {
    log_step "Installing linux-cachyos, firmware, and base tools"
    ensure_early_kms_xe
    pacman_with_retry -S --needed --noconfirm \
        linux-cachyos \
        linux-cachyos-headers \
        intel-ucode \
        linux-firmware \
        base-devel \
        git \
        neovim

    log_info "Regenerating initramfs..."
    sudo mkinitcpio -P
    log_ok "CachyOS kernel ready"
}

# Ensure Limine's boot menu timeout is set to 3 seconds.
set_limine_timeout() {
    local limine_conf="$1" target="3"
    local current
    current="$(sudo awk '
        /^[[:space:]]*:?\// { exit }
        tolower($0) ~ /^[[:space:]]*timeout[[:space:]]*:/ {
            sub(/^[[:space:]]*[^:]+:[[:space:]]*/, "")
            sub(/[[:space:]]*(#.*)?$/, "")
            print
            exit
        }
    ' "${limine_conf}")"

    if [[ "${current}" == "${target}" ]]; then
        log_ok "Limine timeout already set to ${target}s"
        return 0
    fi

    local tmp_conf
    tmp_conf="$(mktemp /tmp/limine.conf.XXXXXX)"
    sudo awk -v t="${target}" '
        BEGIN { in_header = 1; updated = 0 }
        in_header && /^[[:space:]]*:?\// {
            if (!updated) { print "timeout: " t; updated = 1 }
            in_header = 0
        }
        in_header && tolower($0) ~ /^[[:space:]]*timeout[[:space:]]*:/ {
            print "timeout: " t
            updated = 1
            next
        }
        { print }
        END { if (!updated) print "timeout: " t }
    ' "${limine_conf}" > "${tmp_conf}"

    sudo cp "${tmp_conf}" "${limine_conf}"
    rm -f "${tmp_conf}"
    log_ok "Set Limine timeout to ${target}s in ${limine_conf}"
}

# Prepend a `/Arch Linux (CachyOS)` entry to limine.conf reusing the existing
# kernel cmdline and boot volume prefix, keeping stock Arch as a fallback.
update_limine_config() {
    log_step "Configuring Limine boot entry"

    local limine_conf
    if ! limine_conf="$(find_limine_conf)"; then
        log_warn "limine.conf not found in /boot; configure your bootloader manually."
        return 0
    fi

    if sudo grep -Fiq 'vmlinuz-linux-cachyos' "${limine_conf}"; then
        log_ok "CachyOS entry already exists in ${limine_conf}"
        set_limine_timeout "${limine_conf}"
        return 0
    fi

    # Reuse the existing kernel cmdline from limine.conf, falling back to /proc/cmdline.
    local cmdline
    cmdline="$(sudo awk 'tolower($0) ~ /^[[:space:]]*(kernel_)?cmdline[[:space:]]*:/ { sub(/^[[:space:]]*[^:]+:[[:space:]]*/, ""); print; exit }' "${limine_conf}")"
    if [[ -z "${cmdline}" && -r /proc/cmdline ]]; then
        cmdline="$(sed -E 's/(^|[[:space:]])(initrd|BOOT_IMAGE)=[^[:space:]]+//g; s/^[[:space:]]+//; s/[[:space:]]+$//' /proc/cmdline)"
    fi
    if [[ -z "${cmdline}" ]]; then
        log_err "Could not determine kernel cmdline from ${limine_conf} or /proc/cmdline."
        exit 1
    fi

    # Locate the actual kernel & initramfs paths on the boot partition.
    local esp_mount esp_strip kernel_file initrd_file ucode_file=""
    esp_mount="$(sudo df --output=target "${limine_conf}" | tail -n 1)"
    esp_strip="${esp_mount%/}"

    kernel_file="$(sudo find "${esp_mount}" -maxdepth 3 -type f -name 'vmlinuz-linux-cachyos' -print -quit 2>/dev/null || true)"
    initrd_file="$(sudo find "${esp_mount}" -maxdepth 3 -type f -name 'initramfs-linux-cachyos.img' -print -quit 2>/dev/null || true)"
    if ! grep -Eq '^HOOKS=\([^)]*\bmicrocode\b' /etc/mkinitcpio.conf; then
        ucode_file="$(sudo find "${esp_mount}" -maxdepth 3 -type f -name 'intel-ucode.img' -print -quit 2>/dev/null || true)"
    fi
    if [[ -z "${kernel_file}" || -z "${initrd_file}" ]]; then
        log_err "Could not find vmlinuz-linux-cachyos or initramfs-linux-cachyos.img under ${esp_mount}."
        exit 1
    fi

    # Match the volume prefix used by existing entries (e.g. boot():, boot://, uuid(...):).
    local existing_path vol_prefix="boot():"
    existing_path="$(sudo awk 'tolower($0) ~ /^[[:space:]]*(kernel_|image_)?path[[:space:]]*:/ { sub(/^[[:space:]]*[^:]+:[[:space:]]*/, ""); print; exit }' "${limine_conf}")"
    if [[ "${existing_path,,}" =~ ^(boot://[0-9]*) ]]; then
        vol_prefix="${BASH_REMATCH[1]}"
    elif [[ "${existing_path}" == *:* ]]; then
        vol_prefix="${existing_path%%:*}:"
    fi

    local header_lines body_lines tmp_conf
    header_lines="$(sudo awk '/^[[:space:]]*:?\// { exit } { print }' "${limine_conf}")"
    body_lines="$(sudo awk '/^[[:space:]]*:?\// { found=1 } found { print }' "${limine_conf}")"
    if [[ -n "${header_lines}" ]]; then
        header_lines="$(printf '%s\n' "${header_lines}" | awk 'tolower($0) ~ /^[[:space:]]*default_entry[[:space:]]*:/ { print "default_entry: 1"; next } { print }')"
    fi

    tmp_conf="$(mktemp /tmp/limine.conf.XXXXXX)"
    {
        if [[ -n "${header_lines}" ]]; then
            printf '%s\n' "${header_lines}"
        else
            printf 'timeout: 3\n'
        fi
        printf '\n/Arch Linux (CachyOS)\n'
        printf '    protocol: linux\n'
        printf '    path: %s%s\n' "${vol_prefix}" "${kernel_file#"${esp_strip}"}"
        printf '    cmdline: %s\n' "${cmdline}"
        [[ -n "${ucode_file}" ]] && printf '    module_path: %s%s\n' "${vol_prefix}" "${ucode_file#"${esp_strip}"}"
        printf '    module_path: %s%s\n\n' "${vol_prefix}" "${initrd_file#"${esp_strip}"}"
        printf '%s\n' "${body_lines}"
    } > "${tmp_conf}"

    sudo cp "${tmp_conf}" "${limine_conf}"
    rm -f "${tmp_conf}"
    log_ok "Added '/Arch Linux (CachyOS)' to ${limine_conf} (stock entry kept as fallback)"
    set_limine_timeout "${limine_conf}"
}

module_run() {
    add_cachyos_repo
    switch_to_cachyos_packages
    install_kernel
    update_limine_config

    printf '\n'
    log_ok "CachyOS kernel setup complete!"
    if ! is_booted_cachyos; then
        log_ok "Reboot into linux-cachyos, then re-run ./install.sh to unlock the remaining modules."
    fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
