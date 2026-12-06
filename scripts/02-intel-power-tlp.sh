#!/usr/bin/env bash
# ==============================================================================
# Stage 2a: Intel Core Ultra Series 3 X7 Stack, intel-lpmd, thermald
#           & TLP 1.11 + tlp-pd
#
# What this automates:
#   1. (Stock kernel removal + pacman cleanup now live in 05-cleanup.sh, which
#      runs at the end of Stage 2.)
#   2. Installs the complete Intel Core Ultra Series 3 X7 (Panther Lake)
#      hardware & power stack:
#        - Hybrid CPU Low-Power Mode: intel-lpmd (LP E-core island parking)
#        - Thermal / DTT / DPTF: thermald (its stock unit already runs --adaptive)
#        - Xe3 GPU & Vulkan: mesa, vulkan-intel, vulkan-icd-loader, vulkan-tools
#        - Media Encode/Decode: intel-media-driver (iHD), vpl-gpu-rt, libva-utils
#        - GPU Compute (OpenCL/L0): intel-compute-runtime, level-zero-loader
#        - AI Boost NPU 5 (`intel_vpu`): intel-npu-driver
#        - IPU7 MIPI Camera: libcamera, libcamera-ipa, pipewire-libcamera,
#          gst-plugin-libcamera
#        - Audio & Wi-Fi 7 (`iwlmld`): sof-firmware, alsa-ucm-conf, wireless-regdb
#        - Platform & Peripherals: bolt (Thunderbolt 4/USB4), fwupd (EC/BIOS/PMIC)
#        - Power/GPU Diagnostics: intel-gpu-tools, turbostat, powertop
#   3. Lets `intel-lpmd` use its AUTO Low Power Mode in the balanced and
#      power-saver profiles (it follows the profile `tlp-pd` publishes on
#      D-Bus). Only BalancedDef/PowersaverDef change; everything else stays as
#      Intel ships it for the CPU (Panther Lake loads intel_lpmd_config_F6_M204.xml).
#      A pacman hook re-applies this after intel-lpmd upgrades, which
#      overwrite /etc/intel_lpmd/*.xml.
#   4. Configures TLP 1.11 (`tlp`, `tlp-pd`, `tlp-rdw`):
#        - Removes conflicting `power-profiles-daemon` if installed
#        - Masks `systemd-rfkill.service` and `systemd-rfkill.socket`
#        - Installs `/etc/tlp.d/10-core-ultra-battery.conf` with only the
#          settings that differ from TLP's defaults (power-saver on battery)
#   5. Ensures NetworkManager uses the `iwd` backend cleanly and configures a
#      readable HiDPI TTY console font (`terminus-font`, `ter-v32b`).
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

install_intel_core_ultra_stack() {
    log_step "Installing Intel Core Ultra Series 3 X7 (Panther Lake / Xe3 / NPU / IPU7) stack"

    pac_install \
        intel-ucode \
        linux-firmware \
        intel-lpmd \
        thermald \
        sof-firmware \
        alsa-ucm-conf \
        wireless-regdb \
        mesa \
        vulkan-intel \
        vulkan-icd-loader \
        vulkan-tools \
        intel-media-driver \
        vpl-gpu-rt \
        libva-utils \
        intel-compute-runtime \
        level-zero-loader \
        intel-npu-driver \
        libcamera \
        libcamera-ipa \
        pipewire-libcamera \
        gst-plugin-libcamera \
        bolt \
        fwupd \
        upower \
        ethtool \
        smartmontools \
        x86_energy_perf_policy \
        cpupower \
        intel-gpu-tools \
        turbostat \
        powertop \
        brightnessctl

    log_ok "Intel Core Ultra Series 3 X7 packages installed"
}

configure_thermald() {
    log_step "Enabling Intel thermald (stock unit already runs --adaptive for DPTF / INT340X)"

    # Earlier versions of this repo installed a drop-in that only re-added
    # --adaptive, which upstream's thermald.service already passes.
    # (`retire_file` keeps a .bak.<timestamp> file inside .d/, which systemd ignores.)
    retire_file root /etc/systemd/system/thermald.service.d/10-adaptive.conf \
        5d720673ddc5df234627da4ceb44faf7063cd67f5f6bf1adfffc4999a53b94b4

    sudo systemctl daemon-reload
    sudo systemctl enable thermald.service
    if sudo systemctl restart thermald.service && systemctl is-active --quiet thermald.service; then
        log_ok "thermald enabled and running"
    else
        log_warn "thermald did not stay active; check 'journalctl -u thermald.service -b' after reboot."
    fi
}

configure_intel_lpmd() {
    log_step "Configuring Intel Low Power Mode Daemon (intel-lpmd) for the LP E-cores"

    # Intel's per-CPU config sets PerformanceDef/BalancedDef/PowersaverDef to -1
    # (never enter Low Power Mode). intel-lpmd applies the value matching the
    # active tlp-pd profile, so with stock files it stays off all the time.
    # The helper flips balanced + power-saver to 0 (AUTO) and leaves the rest
    # of Intel's tuning alone; the hook re-runs it after package upgrades.
    install_root_file "${CONFIG_DIR}/intel-lpmd/intel-lpmd-auto-profiles" \
        /usr/local/sbin/intel-lpmd-auto-profiles 0755
    install_root_file "${CONFIG_DIR}/intel-lpmd/intel-lpmd-auto-profiles.hook" \
        /etc/pacman.d/hooks/intel-lpmd-auto-profiles.hook 0644
    sudo /usr/local/sbin/intel-lpmd-auto-profiles
    log_ok "intel-lpmd: AUTO in balanced/power-saver, off in performance"

    sudo systemctl enable intel_lpmd.service
    if sudo systemctl restart intel_lpmd.service && systemctl is-active --quiet intel_lpmd.service; then
        log_ok "intel_lpmd.service enabled and active"
    else
        log_warn "intel_lpmd.service enabled but failed to start immediately; check 'journalctl -u intel_lpmd.service -b'."
    fi
}

configure_platform_services() {
    log_step "Configuring UPower, Thunderbolt/USB4 (bolt), LVFS (fwupd), and weekly NVMe TRIM"

    # upower and bolt are static D-Bus/udev-activated units (no [Install] section);
    # start upower now for immediate battery queries, and let udev/D-Bus start boltd
    # on demand when a Thunderbolt/USB4 device is connected.
    sudo systemctl start upower.service 2>/dev/null || true
    # fwupd is D-Bus/timer-activated; refresh metadata timer if present
    sudo systemctl enable fwupd-refresh.timer 2>/dev/null || true
    # Weekly SSD/NVMe TRIM keeps flash healthy and lowers write amplification
    sudo systemctl enable fstrim.timer 2>/dev/null || true
    log_ok "upower, bolt (on-demand), fwupd, and fstrim.timer configured"
}

configure_tlp_power_management() {
    log_step "Installing and configuring TLP 1.11 + tlp-pd + tlp-rdw"

    # Remove power-profiles-daemon if present (conflicts with tlp / tlp-pd)
    if pacman -Qq power-profiles-daemon >/dev/null 2>&1; then
        log_info "Removing conflicting power-profiles-daemon..."
        sudo systemctl disable --now power-profiles-daemon.service 2>/dev/null || true
        sudo pacman -Rns --noconfirm power-profiles-daemon
    fi

    pac_install tlp tlp-pd tlp-rdw

    # Mask systemd-rfkill to prevent radio state race conditions with TLP
    sudo systemctl mask systemd-rfkill.service systemd-rfkill.socket

    # Deploy modular TLP 1.11 drop-in (avoids .pacnew conflicts on /etc/tlp.conf)
    install_root_file \
        "${CONFIG_DIR}/tlp/10-core-ultra-battery.conf" \
        "/etc/tlp.d/10-core-ultra-battery.conf" \
        0644

    # Earlier versions installed a sysctl drop-in that TLP already covers by
    # default (NMI_WATCHDOG=0, MAX_LOST_WORK_SECS_ON_PRF/BAL/SAV=15 -> 15 s dirty writeback).
    retire_file root /etc/sysctl.d/99-laptop-power.conf \
        bc5a4ff88d53969e9420522b240fb90e613b173452c42111f8024518173776f1

    # Enable TLP + TLP Profiles Daemon (also feeds D-Bus profile signals to intel_lpmd & Waybar!)
    sudo systemctl enable --now tlp.service
    sudo systemctl enable --now tlp-pd.service
    sudo systemctl enable NetworkManager-dispatcher.service 2>/dev/null || true

    # Apply immediately
    sudo tlp start >/dev/null 2>&1 || true
    log_ok "TLP 1.11 and tlp-pd configured and active"
}

configure_networkmanager_iwd() {
    log_step "Verifying NetworkManager iwd backend and Bluetooth"

    pac_install networkmanager iwd bluez bluez-utils bluetui

    local nm_conf="/etc/NetworkManager/conf.d/wifi_backend.conf"
    local tmp_nm
    tmp_nm="$(mktemp /tmp/nm-iwd.XXXXXX)"
    cat <<'EOF' > "${tmp_nm}"
[device]
wifi.backend=iwd
EOF
    install_root_file "${tmp_nm}" "${nm_conf}" 0644
    rm -f "${tmp_nm}"

    # Arch wiki (NetworkManager -> Using iwd as the Wi-Fi backend): do NOT enable
    # iwd.service; NetworkManager starts and manages iwd itself. wpa_supplicant
    # is only disabled (not stopped) so the current Wi-Fi session survives
    # until the reboot at the end of Stage 2.
    sudo systemctl disable iwd.service 2>/dev/null || true
    sudo systemctl disable wpa_supplicant.service 2>/dev/null || true

    sudo systemctl enable --now NetworkManager.service
    sudo systemctl enable --now bluetooth.service
    log_ok "NetworkManager (iwd backend, takes effect after reboot) and Bluetooth configured"
}

configure_tty_font() {
    log_step "Configuring HiDPI-friendly TTY console font (ter-v32b)"
    pac_install terminus-font

    local vconsole="/etc/vconsole.conf"
    local need_mkinitcpio="${1:-0}"
    if sudo test -f "${vconsole}" && sudo grep -Eq '^FONT=ter-v32b$' "${vconsole}"; then
        log_ok "TTY font already set to ter-v32b in ${vconsole}"
        if [[ "${need_mkinitcpio}" == "1" ]]; then
            log_info "Regenerating initramfs to include Early KMS (xe)..."
            sudo mkinitcpio -P
        fi
        return 0
    fi

    if sudo test -f "${vconsole}"; then
        sudo cp -a "${vconsole}" "${vconsole}.bak.$(date +%Y%m%d-%H%M%S)"
        if sudo grep -Eq '^FONT=' "${vconsole}"; then
            sudo sed -i 's/^FONT=.*/FONT=ter-v32b/' "${vconsole}"
        else
            printf 'FONT=ter-v32b\n' | sudo tee -a "${vconsole}" >/dev/null
        fi
    else
        printf 'KEYMAP=us\nFONT=ter-v32b\n' | sudo tee "${vconsole}" >/dev/null
    fi

    # Rebuild initramfs so early-boot sd-vconsole/consolefont picks up ter-v32b immediately
    log_info "Regenerating initramfs to embed TTY font ter-v32b..."
    sudo mkinitcpio -P
    log_ok "Configured FONT=ter-v32b in ${vconsole}"
}

main() {
    require_not_root
    require_arch
    require_network
    init_sudo
    ensure_system_synced

    configure_early_kms_xe
    local need_mkinitcpio="${EARLY_KMS_UPDATED}"

    install_intel_core_ultra_stack
    configure_tlp_power_management
    configure_thermald
    configure_intel_lpmd
    configure_platform_services
    configure_networkmanager_iwd
    configure_tty_font "${need_mkinitcpio}"

    mkdir -p "${STATE_DIR}"
    date -Iseconds > "${STATE_DIR}/stage2a.done"
    log_ok "Stage 2a (Intel Core Ultra Series 3 + intel-lpmd + thermald + TLP 1.11) complete!"
}

main "$@"
