#!/usr/bin/env bash
# ==============================================================================
# Stage 1: CachyOS Repositories, Optimized Kernel, Early KMS (xe) & Limine
#
# Improvements over the original manual notes:
#   1. Uses `pacman -Syu` instead of partial-upgrade `pacman -Sy`.
#   2. Replaces only native repo packages cleanly (`pacman -Qqn`) so AUR/local
#      packages don't break pacman.
#   3. Relies on mkinitcpio's default `kms` hook for Early KMS with Intel's `xe`
#      driver (only adds `xe` to MODULES if that hook was removed) before
#      generating the CachyOS initramfs.
#   4. Auto-detects the actual `limine.conf` path across archinstall layouts,
#      preserves your existing root `cmdline:`, adds CachyOS as the default
#      entry, and keeps the original stock `linux` entry as a safe fallback
#      until Stage 2 confirms boot into CachyOS.
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

add_cachyos_repo() {
    if grep -Eq '^\[cachyos' /etc/pacman.conf; then
        log_ok "CachyOS repositories are already configured in /etc/pacman.conf"
        return 0
    fi

    log_step "Adding CachyOS repositories (x86-64-v3/v4 optimized packages)"
    pac_install curl tar

    local tmpdir
    tmpdir="$(mktemp -d /tmp/cachyos-repo.XXXXXX)"

    curl -fsSL "https://mirror.cachyos.org/cachyos-repo.tar.xz" -o "${tmpdir}/cachyos-repo.tar.xz"
    tar -xf "${tmpdir}/cachyos-repo.tar.xz" -C "${tmpdir}"

    pushd "${tmpdir}/cachyos-repo" >/dev/null
    sudo ./cachyos-repo.sh
    popd >/dev/null

    rm -rf "${tmpdir}"
    log_ok "CachyOS repositories installed and signing keys imported"
}

clear_pacman_cache() {
    # Interrupted pacman downloads leave behind `download-*` subdirectories in
    # /var/cache/pacman/pkg/, which cause `pacman -Scc` to fail with "Is a directory".
    if [[ -d /var/cache/pacman/pkg ]]; then
        sudo find /var/cache/pacman/pkg -mindepth 1 -maxdepth 1 -type d -name 'download-*' -exec rm -rf -- {} +
    fi
    # `--noconfirm` answers -Scc's "remove ALL files from cache? [y/N]" with "No",
    # so feed "y" explicitly. (`|| true` prevents yes's SIGPIPE from tripping pipefail.)
    { yes || true; } | sudo pacman -Scc >/dev/null
}

refresh_keyrings() {
    log_info "Refreshing Arch and CachyOS keyrings..."
    sudo pacman -Syy --noconfirm
    if ! sudo pacman -S --needed --noconfirm archlinux-keyring cachyos-keyring; then
        log_warn "Keyring package sync failed; re-importing CachyOS master key (F3B607488DB35A47)..."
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
    if sudo pacman "$@"; then
        return 0
    fi

    log_warn "pacman transaction failed (stale cache, keyring, or mid-sync mirror). Cleaning cache, refreshing mirrors/keyrings, and retrying once..."
    clear_pacman_cache
    if command -v cachyos-rate-mirrors >/dev/null 2>&1; then
        sudo cachyos-rate-mirrors || true
    fi
    refresh_keyrings
    sudo pacman "$@"
}

sync_and_optimize_packages() {
    log_step "Synchronizing databases and replacing packages with CachyOS builds"

    # Clear cached stock Arch tarballs before switching to CachyOS repos: if a
    # CachyOS-rebuilt package (e.g. limine) shares the exact filename of a cached
    # Arch package, pacman reuses the Arch tarball and fails CachyOS PGP verification.
    log_info "Clearing cached stock Arch packages to avoid Arch/CachyOS signature collisions..."
    clear_pacman_cache

    # Ensure Arch & CachyOS keyrings are current and populated before upgrading
    refresh_keyrings

    # Full sync + upgrade first (never use `pacman -Sy` alone on Arch)
    pacman_with_retry -Syu --noconfirm
    export _ARCH_SETUP_SYNCED=1

    # Reinstall all native repo packages from the highest-priority repo (CachyOS)
    local native_pkgs
    mapfile -t native_pkgs < <(pacman -Qqn)
    if (( ${#native_pkgs[@]} > 0 )); then
        log_info "Replacing ${#native_pkgs[@]} native packages with CPU-optimized CachyOS builds..."
        pacman_with_retry -S --noconfirm "${native_pkgs[@]}"
    fi
    log_ok "Native packages upgraded to CachyOS builds"
}

install_cachyos_kernel_and_firmware() {
    log_step "Installing CachyOS kernel, headers, Intel microcode, and firmware"
    pacman_with_retry -S --needed --noconfirm \
        linux-cachyos \
        linux-cachyos-headers \
        intel-ucode \
        linux-firmware \
        neovim \
        base-devel \
        git

    # Rebuild initramfs so Early KMS (xe) is baked into initramfs-linux-cachyos.img
    log_info "Regenerating initramfs images..."
    sudo mkinitcpio -P
    log_ok "CachyOS kernel and firmware ready"
}

update_limine_config() {
    log_step "Updating Limine bootloader configuration"

    local limine_conf
    if ! limine_conf="$(find_limine_conf)"; then
        log_warn "Could not auto-detect limine.conf in /boot."
        log_warn "If you use another bootloader (systemd-boot/GRUB) or custom ESP mount, add linux-cachyos manually."
        return 0
    fi

    log_info "Detected Limine config at: ${limine_conf}"

    if sudo grep -Fiq 'vmlinuz-linux-cachyos' "${limine_conf}"; then
        log_ok "CachyOS entry already exists in ${limine_conf}"
        return 0
    fi

    # Extract existing cmdline (root=UUID=... rw ...) from limine.conf (case-insensitive,
    # supporting both `cmdline:` and `kernel_cmdline:`), falling back to /proc/cmdline
    # (needed when archinstall generated a UKI entry without a cmdline line).
    local existing_cmdline
    existing_cmdline="$(sudo awk '
        tolower($0) ~ /^[[:space:]]*(kernel_)?cmdline[[:space:]]*:/ {
            sub(/^[[:space:]]*[^:]+:[[:space:]]*/, "")
            print
            exit
        }
    ' "${limine_conf}")"

    if [[ -z "${existing_cmdline}" && -r /proc/cmdline ]]; then
        existing_cmdline="$(sed -E 's/(^|[[:space:]])(initrd|BOOT_IMAGE)=[^[:space:]]+//g; s/^[[:space:]]+//; s/[[:space:]]+$//' /proc/cmdline)"
    fi

    if [[ -z "${existing_cmdline}" ]]; then
        log_err "Could not determine kernel cmdline from ${limine_conf} or /proc/cmdline."
        log_err "Refusing to modify bootloader blindly. Please add the CachyOS entry manually."
        exit 1
    fi

    # Reuse the existing cmdline as-is. No extra flags are needed:
    # intel_pstate already runs in active mode on HWP CPUs, and on Modern
    # Standby laptops (ACPI "low power S0" flag) the kernel already defaults
    # to s2idle.
    local target_cmdline="${existing_cmdline}"

    # Determine the mountpoint holding limine.conf (typically /boot) and verify the REAL
    # on-disk paths of vmlinuz-linux-cachyos and initramfs-linux-cachyos.img inside it.
    # Never inherit subdirectories like /EFI/Linux from the stock entry because pacman
    # installs linux-cachyos directly under /boot/.
    local esp_mount esp_search_root esp_strip kernel_file initrd_file ucode_file
    esp_mount="$(sudo df --output=target "${limine_conf}" | tail -n 1)"
    esp_search_root="${esp_mount:-/}"
    esp_strip="${esp_search_root%/}"

    kernel_file="$(sudo find "${esp_search_root}" -maxdepth 3 -type f -name 'vmlinuz-linux-cachyos' -print -quit 2>/dev/null || true)"
    initrd_file="$(sudo find "${esp_search_root}" -maxdepth 3 -type f -name 'initramfs-linux-cachyos.img' -print -quit 2>/dev/null || true)"
    ucode_file=""
    # Arch's default `microcode` mkinitcpio hook already embeds intel-ucode in the
    # initramfs; only load intel-ucode.img separately when that hook is absent.
    if ! grep -Eq '^HOOKS=\([^)]*\bmicrocode\b' /etc/mkinitcpio.conf; then
        ucode_file="$(sudo find "${esp_search_root}" -maxdepth 3 -type f -name 'intel-ucode.img' -print -quit 2>/dev/null || true)"
    fi

    if [[ -z "${kernel_file}" || -z "${initrd_file}" ]]; then
        log_err "Could not locate vmlinuz-linux-cachyos / initramfs-linux-cachyos.img inside ${esp_search_root}."
        log_err "Found kernel='${kernel_file:-none}', initrd='${initrd_file:-none}'."
        log_err "Refusing to write an unbootable limine.conf entry."
        exit 1
    fi

    local kernel_rel="${kernel_file#"${esp_strip}"}"
    local initrd_rel="${initrd_file#"${esp_strip}"}"
    local ucode_rel=""
    if [[ -n "${ucode_file}" ]]; then
        ucode_rel="${ucode_file#"${esp_strip}"}"
    fi

    # Extract ONLY the volume specifier (e.g. "boot():", "boot://", or "uuid(...):") —
    # NEVER any subdirectory like "/EFI/Linux". Limine keys/schemes are case-insensitive.
    local existing_path existing_path_lc vol_prefix
    existing_path="$(sudo awk '
        tolower($0) ~ /^[[:space:]]*(kernel_|image_)?path[[:space:]]*:/ {
            sub(/^[[:space:]]*[^:]+:[[:space:]]*/, "")
            print
            exit
        }
    ' "${limine_conf}")"
    existing_path_lc="$(printf '%s' "${existing_path}" | tr '[:upper:]' '[:lower:]')"
    if [[ "${existing_path_lc}" =~ ^(boot://[0-9]*) ]]; then
        vol_prefix="${BASH_REMATCH[1]}"
    elif [[ "${existing_path}" == *:* ]]; then
        vol_prefix="${existing_path%%:*}:"
    else
        vol_prefix="boot():"
    fi

    local bak="${limine_conf}.bak.$(date +%Y%m%d-%H%M%S)"
    # Use plain `cp` (not `cp -a` or `install -m`) because /boot is typically FAT32 (vfat)
    # where chmod/chown can fail with "Operation not permitted".
    sudo cp "${limine_conf}" "${bak}"
    log_info "Backed up ${limine_conf} -> ${bak}"

    # Build new limine.conf placing CachyOS first while keeping existing entries
    # intact as a safe fallback until Stage 2 verifies boot.
    local tmp_conf
    tmp_conf="$(mktemp /tmp/limine.conf.XXXXXX)"

    # Preserve global header directives before first /Entry (matches /Entry, /+Entry, and :/Entry)
    local header_lines body_lines
    header_lines="$(sudo awk '/^[[:space:]]*:?\// { exit } { print }' "${limine_conf}")"
    body_lines="$(sudo awk '/^[[:space:]]*:?\// { found=1 } found { print }' "${limine_conf}")"

    # If a default_entry directive exists (case-insensitive), point it to 1 so CachyOS boots first
    if [[ -n "${header_lines}" ]]; then
        header_lines="$(printf '%s\n' "${header_lines}" | awk '
            tolower($0) ~ /^[[:space:]]*default_entry[[:space:]]*:/ { print "default_entry: 1"; next }
            { print }
        ')"
    fi

    {
        if [[ -n "${header_lines}" ]]; then
            printf '%s\n' "${header_lines}"
        else
            printf 'timeout: 3\n'
        fi
        printf '\n/Arch Linux (CachyOS)\n'
        printf '    protocol: linux\n'
        printf '    path: %s%s\n' "${vol_prefix}" "${kernel_rel}"
        printf '    cmdline: %s\n' "${target_cmdline}"
        if [[ -n "${ucode_rel}" ]]; then
            printf '    module_path: %s%s\n' "${vol_prefix}" "${ucode_rel}"
        fi
        printf '    module_path: %s%s\n\n' "${vol_prefix}" "${initrd_rel}"
        printf '%s\n' "${body_lines}"
    } > "${tmp_conf}"

    sudo cp "${tmp_conf}" "${limine_conf}"
    rm -f "${tmp_conf}"
    log_ok "Added '/Arch Linux (CachyOS)' -> ${vol_prefix}${kernel_rel} in ${limine_conf}"
    log_info "Your previous stock Arch entry was kept as a fallback; Stage 2 removes it (and the stock kernel) once you've booted CachyOS."
}

main() {
    require_not_root
    require_arch
    require_network
    init_sudo

    add_cachyos_repo
    sync_and_optimize_packages
    configure_early_kms_xe
    install_cachyos_kernel_and_firmware
    update_limine_config

    mkdir -p "${STATE_DIR}"
    date -Iseconds > "${STATE_DIR}/stage1.done"

    printf '\n'
    log_ok "======================================================================"
    log_ok "Stage 1 complete! Reboot now to boot into the CachyOS kernel."
    log_ok "After rebooting, re-run:  ./install.sh"
    log_ok "======================================================================"
}

main "$@"
