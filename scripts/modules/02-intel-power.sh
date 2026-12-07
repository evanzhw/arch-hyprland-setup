#!/usr/bin/env bash
# ==============================================================================
# Module: 02-intel-power.sh (intel-power)
#
# Configures the full Intel Core Ultra Series 3 (Panther Lake / Xe3) hardware
# and laptop power stack: GPU/media/compute/NPU/IPU7/SOF/Wi-Fi 7 packages,
# TLP 1.11 + `tlp-pd` power profiles, `thermald` (--adaptive), `intel-lpmd`
# LP E-core parking, NetworkManager (`iwd`) + Bluetooth, and HiDPI TTY font.
# ==============================================================================

MODULE_ID="intel-power"
MODULE_NAME="Intel Core Ultra & TLP"
MODULE_DESC="Panther Lake Xe3/NPU/IPU7 stack, intel-lpmd, thermald, TLP 1.11, Net/BT, TTY font"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=1
MODULE_NEEDS_SYNC=1
MODULE_INCLUDE_IN_ALL=1

module_check_prereqs() { require_booted_cachyos; }

module_status() {
    if is_pkg_installed tlp && is_pkg_installed intel-lpmd && [[ -f /etc/tlp.d/10-core-ultra-battery.conf ]]; then
        printf 'configured\n'
    else
        printf 'not configured\n'
    fi
}

install_intel_packages() {
    log_step "Installing Intel Core Ultra hardware, GPU/NPU/camera, and power packages"

    pac_install \
        intel-ucode linux-firmware sof-firmware alsa-ucm-conf wireless-regdb \
        intel-lpmd thermald \
        mesa vulkan-intel vulkan-icd-loader vulkan-tools \
        intel-media-driver vpl-gpu-rt libva-utils \
        intel-compute-runtime level-zero-loader intel-npu-driver \
        libcamera libcamera-ipa pipewire-libcamera gst-plugin-libcamera \
        bolt fwupd upower ethtool smartmontools \
        x86_energy_perf_policy cpupower intel-gpu-tools turbostat powertop brightnessctl

    log_ok "Intel hardware and power packages installed"
}

# Install TLP 1.11 + `tlp-pd`, mask systemd-rfkill, and deploy our Panther Lake battery drop-in.
configure_tlp() {
    log_step "Configuring TLP 1.11 + tlp-pd + tlp-rdw"

    pac_install tlp tlp-pd tlp-rdw
    sudo systemctl mask systemd-rfkill.service systemd-rfkill.socket

    install_root_file \
        "${CONFIG_DIR}/tlp/10-core-ultra-battery.conf" \
        "/etc/tlp.d/10-core-ultra-battery.conf"

    sudo systemctl enable --now tlp.service tlp-pd.service
    sudo systemctl enable NetworkManager-dispatcher.service 2>/dev/null || true
    sudo tlp start >/dev/null 2>&1 || true
    log_ok "TLP 1.11 and tlp-pd active"
}

# Enable adaptive DPTF thermal control (`thermald`) and configure `intel-lpmd`
# with AUTO Low Power Mode on balanced/power-saver + a pacman upgrade hook.
configure_thermal_and_lpmd() {
    log_step "Configuring thermald and intel-lpmd"

    sudo systemctl enable thermald.service
    if sudo systemctl restart thermald.service && systemctl is-active --quiet thermald.service; then
        log_ok "thermald active"
    else
        log_warn "thermald failed to start; check 'journalctl -u thermald.service -b'"
    fi

    # Enable AUTO Low Power Mode in balanced and power-saver profiles, and keep
    # it applied across intel-lpmd package upgrades via a pacman hook.
    install_root_file "${CONFIG_DIR}/intel-lpmd/intel-lpmd-auto-profiles" \
        /usr/local/sbin/intel-lpmd-auto-profiles 0755
    install_root_file "${CONFIG_DIR}/intel-lpmd/intel-lpmd-auto-profiles.hook" \
        /etc/pacman.d/hooks/intel-lpmd-auto-profiles.hook
    sudo /usr/local/sbin/intel-lpmd-auto-profiles

    sudo systemctl enable intel_lpmd.service
    if sudo systemctl restart intel_lpmd.service && systemctl is-active --quiet intel_lpmd.service; then
        log_ok "intel-lpmd active (AUTO in balanced/power-saver)"
    else
        log_warn "intel-lpmd failed to start; check 'journalctl -u intel_lpmd.service -b'"
    fi
}

configure_platform_services() {
    log_step "Enabling platform services (upower, fwupd, fstrim)"
    sudo systemctl start upower.service 2>/dev/null || true
    sudo systemctl enable fwupd-refresh.timer fstrim.timer 2>/dev/null || true
    log_ok "Platform services configured"
}

# Switch NetworkManager to the `iwd` Wi-Fi backend and enable Bluetooth (`bluez`/`bluetui`).
configure_network_and_bluetooth() {
    log_step "Configuring NetworkManager (iwd backend) and Bluetooth"

    pac_install networkmanager iwd bluez bluez-utils bluetui

    local tmp_nm
    tmp_nm="$(mktemp /tmp/nm-iwd.XXXXXX)"
    printf '[device]\nwifi.backend=iwd\n' > "${tmp_nm}"
    install_root_file "${tmp_nm}" /etc/NetworkManager/conf.d/wifi_backend.conf
    rm -f "${tmp_nm}"

    # NetworkManager manages iwd directly; wpa_supplicant is only disabled so
    # active Wi-Fi stays up until the next reboot.
    sudo systemctl disable iwd.service wpa_supplicant.service 2>/dev/null || true
    sudo systemctl enable --now NetworkManager.service bluetooth.service
    log_ok "NetworkManager (iwd) and Bluetooth configured"
}

# Set a readable HiDPI console font (`ter-v32b`) and rebuild initramfs if changed.
configure_tty_font() {
    log_step "Configuring HiDPI TTY font (ter-v32b)"
    pac_install terminus-font

    local vconsole="/etc/vconsole.conf"
    if sudo test -f "${vconsole}" && sudo grep -Eq '^FONT=ter-v32b$' "${vconsole}"; then
        log_ok "TTY font already set to ter-v32b"
        return 0
    fi

    if sudo test -f "${vconsole}"; then
        if sudo grep -Eq '^FONT=' "${vconsole}"; then
            sudo sed -i 's/^FONT=.*/FONT=ter-v32b/' "${vconsole}"
        else
            printf 'FONT=ter-v32b\n' | sudo tee -a "${vconsole}" >/dev/null
        fi
    else
        printf 'KEYMAP=us\nFONT=ter-v32b\n' | sudo tee "${vconsole}" >/dev/null
    fi

    sudo mkinitcpio -P
    log_ok "Configured FONT=ter-v32b in ${vconsole}"
}

module_run() {
    install_intel_packages
    configure_tlp
    configure_thermal_and_lpmd
    configure_platform_services
    configure_network_and_bluetooth
    configure_tty_font
    log_ok "Intel Core Ultra & TLP setup complete!"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
