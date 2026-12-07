#!/usr/bin/env bash
# ==============================================================================
# Module: 07-verify.sh (verify)
#
# Read-only diagnostics suite (always unlocked; best run inside Kitty on
# Hyprland). Verifies the CachyOS kernel, Intel Panther Lake hardware drivers
# (Xe3, VA-API, Vulkan, NPU, IPU7, SOF, Wi-Fi 7), power/thermal daemons, Zsh
# configuration, Hyprland/UWSM user services, and idle/backlight readiness.
# ==============================================================================

MODULE_ID="verify"
MODULE_NAME="System Verify"
MODULE_DESC="Read-only diagnostics for kernel, Intel hardware, TLP, Zsh, and Hyprland"
MODULE_NEEDS_SUDO=0
MODULE_NEEDS_NETWORK=0
MODULE_NEEDS_SYNC=0
MODULE_INCLUDE_IN_ALL=0

module_check_prereqs() { return 0; }
module_status() { printf 'diagnostics\n'; }

PASS_COUNT=0
WARN_COUNT=0
check_pass() { PASS_COUNT=$((PASS_COUNT + 1)); log_ok "$*"; }
check_warn() { WARN_COUNT=$((WARN_COUNT + 1)); log_warn "$*"; }

check_kernel() {
    log_step "1. Kernel, Microcode & Sleep Mode"

    local kver
    kver="$(uname -r)"
    if [[ "${kver}" == *cachyos* ]]; then
        check_pass "Kernel: ${kver} (CachyOS active)"
    else
        check_warn "Kernel: ${kver} (NOT CachyOS)"
    fi

    if grep -qi 'microcode' < <(journalctl -k -b 0 --no-pager 2>/dev/null || true); then
        check_pass "Intel microcode updates detected in boot log"
    else
        check_warn "Could not confirm microcode in boot log"
    fi

    [[ -r /sys/power/mem_sleep ]] && check_pass "Sleep mode: $(cat /sys/power/mem_sleep)"

    if is_pkg_installed linux; then
        check_warn "Stock 'linux' kernel still installed (run './install.sh cleanup')"
    else
        check_pass "Stock 'linux' kernel removed"
    fi
}

check_hardware() {
    log_step "2. Intel Core Ultra Hardware (GPU, Media, NPU, Camera, Audio, Wi-Fi)"

    local lsmod_out
    lsmod_out="$(lsmod 2>/dev/null || true)"

    if grep -Eq '^xe\b' <<< "${lsmod_out}"; then
        check_pass "Intel 'xe' GPU driver loaded"
    elif grep -Eq '^i915\b' <<< "${lsmod_out}"; then
        check_warn "Legacy 'i915' driver loaded instead of 'xe'"
    else
        check_warn "Neither 'xe' nor 'i915' driver detected"
    fi

    local va_out va_driver
    if command -v vainfo >/dev/null 2>&1 && va_out="$(vainfo 2>/dev/null)"; then
        va_driver="$(awk '/Driver version:/ { sub(/^.*Driver version:[[:space:]]*/, ""); print; exit }' <<< "${va_out}")"
        check_pass "VA-API working (${va_driver:-iHD})"
    else
        check_warn "VA-API check failed (run 'vainfo')"
    fi

    local vk_summary vk_gpu
    vk_summary="$(command -v vulkaninfo >/dev/null 2>&1 && vulkaninfo --summary 2>/dev/null || true)"
    if [[ -n "${vk_summary}" ]] && grep -qi 'intel' <<< "${vk_summary}"; then
        vk_gpu="$(awk -F'= ' '/deviceName/ { print $2; exit }' <<< "${vk_summary}")"
        check_pass "Vulkan Intel ANV working (${vk_gpu:-Intel GPU})"
    else
        check_warn "Vulkan Intel check failed (run 'vulkaninfo --summary')"
    fi

    if grep -Eq '^intel_vpu\b' <<< "${lsmod_out}" || [[ -e /dev/accel/accel0 ]]; then
        check_pass "Intel AI Boost NPU (intel_vpu) detected"
    else
        check_warn "Intel NPU (intel_vpu) not detected"
    fi

    if grep -Eq '^intel_ipu7' <<< "${lsmod_out}"; then
        check_pass "Intel IPU7 camera driver loaded"
    elif grep -Eq '^uvcvideo\b' <<< "${lsmod_out}"; then
        check_pass "UVC camera driver loaded"
    else
        log_info "No IPU7 or UVC camera driver loaded"
    fi

    grep -Eq '^snd_sof' <<< "${lsmod_out}" \
        && check_pass "Intel SOF audio driver loaded" \
        || check_warn "snd_sof audio module not detected"

    if grep -Eq '^iwlmld\b' <<< "${lsmod_out}"; then
        check_pass "Intel Wi-Fi 7 driver (iwlmld) loaded"
    elif grep -Eq '^iwlmvm\b' <<< "${lsmod_out}"; then
        check_pass "Intel Wi-Fi driver (iwlmvm) loaded"
    else
        check_warn "Intel Wi-Fi driver (iwlmld/iwlmvm) not detected"
    fi

    grep -Eq '^(intel_pmc_core|processor_thermal_device|int340x_thermal)' <<< "${lsmod_out}" \
        && check_pass "Intel platform power/thermal modules (PMC/INT340X) loaded" \
        || check_warn "Intel PMC/INT340X modules not seen in lsmod"
}

check_power_services() {
    log_step "3. Power, Thermal & Network Daemons"

    local svc
    for svc in intel_lpmd.service thermald.service tlp.service tlp-pd.service upower.service NetworkManager.service iwd.service bluetooth.service; do
        if systemctl is-active --quiet "${svc}" 2>/dev/null; then
            check_pass "Active: ${svc}"
        else
            check_warn "Inactive: ${svc}"
        fi
    done

    if systemctl is-active --quiet bolt.service 2>/dev/null; then
        check_pass "Active: bolt.service"
    elif systemctl cat bolt.service >/dev/null 2>&1; then
        check_pass "Installed: bolt.service (activates on demand)"
    else
        check_warn "bolt.service not found"
    fi

    if grep -q -- '--adaptive' < <(pgrep -af thermald 2>/dev/null || true); then
        check_pass "thermald running with --adaptive"
    else
        check_warn "thermald not running with --adaptive"
    fi

    # Verify intel-lpmd has AUTO enabled for balanced & power-saver profiles.
    local fam model f lpmd_confs=() lpmd_bad=()
    fam="$(awk -F': ' '/^cpu family/ { print $2; exit }' /proc/cpuinfo)"
    model="$(awk -F': ' '/^model[[:space:]]*:/ { print $2; exit }' /proc/cpuinfo)"
    for f in /etc/intel_lpmd/intel_lpmd_config_F"${fam}"_M"${model}"_T*.xml \
             /etc/intel_lpmd/intel_lpmd_config_F"${fam}"_M"${model}".xml; do
        [[ -f "${f}" ]] && lpmd_confs+=("${f}")
    done
    (( ${#lpmd_confs[@]} == 0 )) && [[ -f /etc/intel_lpmd/intel_lpmd_config.xml ]] && lpmd_confs=(/etc/intel_lpmd/intel_lpmd_config.xml)

    if (( ${#lpmd_confs[@]} > 0 )); then
        for f in "${lpmd_confs[@]}"; do
            if ! grep -q '<BalancedDef>0</BalancedDef>' "${f}" || ! grep -q '<PowersaverDef>0</PowersaverDef>' "${f}"; then
                lpmd_bad+=("${f}")
            fi
        done
        if (( ${#lpmd_bad[@]} == 0 )); then
            check_pass "intel-lpmd AUTO configured (${lpmd_confs[*]})"
        else
            check_warn "intel-lpmd AUTO missing in: ${lpmd_bad[*]}"
        fi
    else
        check_warn "No intel-lpmd config found in /etc/intel_lpmd"
    fi

    command -v tlpctl >/dev/null 2>&1 \
        && check_pass "TLP profile: $(tlpctl get 2>/dev/null || echo 'unknown')"

    if [[ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver ]]; then
        check_pass "CPU driver: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver) | EPP: $(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2>/dev/null || echo 'n/a')"
    fi

    command -v fwupdmgr >/dev/null 2>&1 \
        && check_pass "fwupd installed" \
        || check_warn "fwupd not installed"
}

check_shell() {
    log_step "4. Zsh & Login Profile"

    local login_shell
    login_shell="$(getent passwd "${USER}" | cut -d: -f7)"
    [[ "${login_shell}" == */zsh ]] \
        && check_pass "Default shell: ${login_shell}" \
        || check_warn "Default shell is '${login_shell}' (expected /usr/bin/zsh)"

    [[ -f "${HOME}/.zprofile" ]] && grep -Fq 'uwsm start hyprland.desktop' "${HOME}/.zprofile" \
        && check_pass "UWSM autostart present in ~/.zprofile" \
        || check_warn "UWSM autostart missing from ~/.zprofile"

    [[ -f "${HOME}/.zshrc" ]] \
        && check_pass "~/.zshrc present" \
        || check_warn "~/.zshrc missing"

    local plugin
    for plugin in zsh-autosuggestions zsh-syntax-highlighting; do
        [[ -r "/usr/share/zsh/plugins/${plugin}/${plugin}.zsh" ]] \
            && check_pass "Zsh plugin installed: ${plugin}" \
            || check_warn "Zsh plugin missing: ${plugin}"
    done
}

check_hyprland_and_idle() {
    log_step "5. Hyprland, UWSM Services & Idle"

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        check_pass "Running inside active Hyprland session"
        if command -v notify-send >/dev/null 2>&1 && notify-send "Arch Hyprland Verify" "Mako notifications working!" 2>/dev/null; then
            check_pass "Sent test notification via Mako"
        else
            check_warn "notify-send failed (is mako running?)"
        fi
    else
        check_warn "Not inside a Hyprland session (run from Kitty in Hyprland for full UI checks)"
    fi

    local svc
    for svc in pipewire.service wireplumber.service xdg-desktop-portal-hyprland.service hyprpolkitagent.service hypridle.service waybar.service mako.service; do
        systemctl --user is-active --quiet "${svc}" 2>/dev/null \
            && check_pass "User service active: ${svc}" \
            || check_warn "User service inactive: ${svc}"
    done

    if command -v gsettings >/dev/null 2>&1; then
        local scheme
        scheme="$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || true)"
        [[ "${scheme}" == "'prefer-dark'" ]] \
            && check_pass "Desktop color-scheme: ${scheme}" \
            || check_warn "Desktop color-scheme is ${scheme:-unset} (expected 'prefer-dark')"
    fi

    local idle_conf="${HOME}/.config/hypr/hypridle.conf"
    [[ -f "${idle_conf}" ]] \
        && check_pass "hypridle.conf present" \
        || check_warn "hypridle.conf missing"

    local bl_info
    if command -v brightnessctl >/dev/null 2>&1 && bl_info="$(brightnessctl -m -c backlight info 2>/dev/null)"; then
        check_pass "Backlight control: $(cut -d, -f1,4 <<< "${bl_info}")"
    else
        check_warn "No backlight device found via brightnessctl"
    fi

    if command -v python3 >/dev/null 2>&1; then
        local inhibitors
        inhibitors="$( (systemd-inhibit --list --json=short 2>/dev/null || true) | python3 -c '
import json, sys
try: items = json.load(sys.stdin)
except Exception: items = []
print(sum(1 for i in items if str(i.get("mode","")).lower()=="block" and ({"idle","sleep"} & set(str(i.get("what","")).split(":")))))
' 2>/dev/null || echo 0)"
        if [[ "${inhibitors:-0}" -gt 0 ]]; then
            check_warn "${inhibitors} systemd inhibitor(s) currently block idle/sleep (see 'systemd-inhibit --list')"
        else
            check_pass "No systemd inhibitors blocking idle/sleep"
        fi
    fi
}

module_run() {
    PASS_COUNT=0
    WARN_COUNT=0

    check_kernel
    check_hardware
    check_power_services
    check_shell
    check_hyprland_and_idle

    printf '\n'
    log_step "Summary: ${PASS_COUNT} passed, ${WARN_COUNT} warnings"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
