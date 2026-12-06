#!/usr/bin/env bash
# ==============================================================================
# Stage 3: Post-Install Verification & Intel Core Ultra Series 3 Diagnostics
#
# Run this from a Kitty terminal inside your newly booted Hyprland session.
# Verifies:
#   - CachyOS kernel, Intel microcode, & s2idle Modern Standby
#   - Intel Core Ultra Series 3 X7 hardware modules:
#       * `xe` GPU driver, VA-API (`iHD`), Vulkan ANV
#       * `intel_vpu` NPU 5 (`/dev/accel/accel0`)
#       * `snd_sof` audio, `iwlmld`/`iwlwifi` Wi-Fi 7, `intel_pmc_core` / `int340x`
#   - Power & thermal daemons:
#       * `intel_lpmd.service` + which intel-lpmd config is loaded
#       * `thermald.service` (confirming `--adaptive`)
#       * `tlp.service` + `tlp-pd.service` (`tlpctl get`)
#       * `bolt.service` & `fwupd`
#   - Hyprland UWSM user services (portal, polkit, hypridle, mako, waybar)
#   - Interactive tests: Mako notification & manual audit hints
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

PASS_COUNT=0
WARN_COUNT=0

check_pass() { PASS_COUNT=$((PASS_COUNT + 1)); log_ok "$*"; }
check_warn() { WARN_COUNT=$((WARN_COUNT + 1)); log_warn "$*"; }

main() {
    require_not_root
    require_arch

    log_step "1. Kernel, Microcode & Sleep Mode"
    local kver
    kver="$(uname -r)"
    if [[ "${kver}" == *cachyos* ]]; then
        check_pass "Kernel: ${kver} (CachyOS active)"
    else
        check_warn "Kernel: ${kver} (NOT CachyOS)"
    fi

    # Use process substitution `< <(...)` rather than `cmd | grep -q` so early
    # `grep -q` exits cannot cause SIGPIPE (141) to trip `set -o pipefail`.
    if grep -qi 'microcode' < <(journalctl -k -b 0 --no-pager 2>/dev/null || true); then
        check_pass "Intel microcode updates detected in boot log"
    else
        check_warn "Could not confirm microcode message in boot log (check 'dmesg | grep -i microcode')"
    fi

    if [[ -r /sys/power/mem_sleep ]]; then
        check_pass "Sleep mode (/sys/power/mem_sleep): $(cat /sys/power/mem_sleep)"
    fi

    if pacman -Qq linux >/dev/null 2>&1; then
        check_warn "Stock 'linux' kernel is still installed (run './install.sh --stage cleanup' from the CachyOS kernel)"
    else
        check_pass "Stock 'linux' kernel removed"
    fi

    log_step "2. Intel Core Ultra Series 3 X7 (Panther Lake) Hardware Modules"
    local lsmod_out
    lsmod_out="$(lsmod 2>/dev/null || true)"

    if grep -Eq '^xe\b' <<< "${lsmod_out}"; then
        check_pass "Intel 'xe' Xe3 kernel GPU driver is loaded"
    elif grep -Eq '^i915\b' <<< "${lsmod_out}"; then
        check_warn "Legacy 'i915' driver loaded instead of 'xe' (expected on older pre-Xe2 silicon)"
    else
        check_warn "Neither 'xe' nor 'i915' driver detected in lsmod"
    fi

    local va_out
    if command -v vainfo >/dev/null 2>&1 && va_out="$(vainfo 2>/dev/null)"; then
        local va_driver
        va_driver="$(awk -F': ' '/Driver version:/ {print $2; exit}' <<< "${va_out}")"
        check_pass "VA-API hardware video decode working (${va_driver:-iHD})"
    else
        check_warn "VA-API check failed (run 'vainfo' for details)"
    fi

    local vk_summary
    vk_summary="$(command -v vulkaninfo >/dev/null 2>&1 && vulkaninfo --summary 2>/dev/null || true)"
    if [[ -n "${vk_summary}" ]] && grep -qi 'intel' <<< "${vk_summary}"; then
        local vk_gpu
        vk_gpu="$(awk -F'= ' '/deviceName/ {print $2; exit}' <<< "${vk_summary}")"
        check_pass "Vulkan Intel ANV working (${vk_gpu:-Intel GPU})"
    else
        check_warn "Vulkan Intel check failed (run 'vulkaninfo --summary')"
    fi

    if grep -Eq '^intel_vpu\b' <<< "${lsmod_out}" || [[ -e /dev/accel/accel0 ]]; then
        check_pass "Intel AI Boost NPU ('intel_vpu' / /dev/accel/accel0) detected"
    else
        check_warn "Intel NPU ('intel_vpu') not detected (check 'journalctl -kg intel_vpu')"
    fi

    if grep -Eq '^intel_ipu7' <<< "${lsmod_out}"; then
        check_pass "Intel IPU7 MIPI camera driver ('intel_ipu7') loaded"
    elif grep -Eq '^uvcvideo\b' <<< "${lsmod_out}"; then
        check_pass "Standard UVC camera driver ('uvcvideo') loaded"
    else
        log_info "No IPU7 or UVC camera module loaded (ignore if camera is disabled or uses an out-of-tree sensor bridge)"
    fi

    if grep -Eq '^snd_sof' <<< "${lsmod_out}"; then
        check_pass "Intel SOF laptop audio driver loaded"
    else
        check_warn "snd_sof module not detected (ignore if laptop uses standard HDA)"
    fi

    if grep -Eq '^iwlmld\b' <<< "${lsmod_out}"; then
        check_pass "Intel Wi-Fi 7 MLD driver ('iwlmld') loaded"
    elif grep -Eq '^iwlmvm\b' <<< "${lsmod_out}"; then
        check_pass "Intel Wi-Fi driver ('iwlmvm') loaded"
    else
        check_warn "Intel Wi-Fi driver (iwlmld/iwlmvm) not detected"
    fi

    if grep -Eq '^(intel_pmc_core|processor_thermal_device|int340x_thermal)' <<< "${lsmod_out}"; then
        check_pass "Intel platform power/thermal kernel drivers (PMC/INT340X) loaded"
    else
        check_warn "Intel PMC/INT340X kernel modules not seen in lsmod (may be built-in)"
    fi

    log_step "3. Power & Thermal Daemons (intel-lpmd + thermald --adaptive + TLP 1.11)"
    local sys_svc
    for sys_svc in intel_lpmd.service thermald.service tlp.service tlp-pd.service upower.service NetworkManager.service iwd.service bluetooth.service; do
        if systemctl is-active --quiet "${sys_svc}"; then
            check_pass "System service active: ${sys_svc}"
        else
            check_warn "System service NOT active: ${sys_svc}"
        fi
    done

    # bolt.service is a static udev/D-Bus unit; it stays inactive when no Thunderbolt/USB4 device is plugged in.
    if systemctl is-active --quiet bolt.service; then
        check_pass "System service active: bolt.service"
    elif systemctl cat bolt.service >/dev/null 2>&1; then
        check_pass "Thunderbolt daemon installed: bolt.service (activates on demand via udev/D-Bus)"
    else
        check_warn "bolt.service not found"
    fi

    if grep -q -- '--adaptive' < <(pgrep -af thermald 2>/dev/null || true); then
        check_pass "thermald is running with --adaptive (DPTF / INT340X enabled)"
    else
        check_warn "thermald is NOT running with --adaptive (check 'systemctl cat thermald.service')"
    fi

    # intel_lpmd_control in Arch's intel-lpmd 0.1.0 only knows ON|OFF|AUTO (no
    # STATUS), so check the config file(s) the daemon loads instead. It picks
    # intel_lpmd_config_F<family>_M<model>[_T<tdp>].xml before the generic file.
    local cpu_fam cpu_model lpmd_confs=() f
    cpu_fam="$(awk -F': ' '/^cpu family/ {print $2; exit}' /proc/cpuinfo)"
    cpu_model="$(awk -F': ' '/^model[[:space:]]*:/ {print $2; exit}' /proc/cpuinfo)"
    for f in /etc/intel_lpmd/intel_lpmd_config_F"${cpu_fam}"_M"${cpu_model}"_T*.xml \
             /etc/intel_lpmd/intel_lpmd_config_F"${cpu_fam}"_M"${cpu_model}".xml; do
        [[ -f "${f}" ]] && lpmd_confs+=("${f}")
    done
    if (( ${#lpmd_confs[@]} == 0 )) && [[ -f /etc/intel_lpmd/intel_lpmd_config.xml ]]; then
        lpmd_confs=(/etc/intel_lpmd/intel_lpmd_config.xml)
    fi
    if (( ${#lpmd_confs[@]} > 0 )); then
        local lpmd_bad=()
        for f in "${lpmd_confs[@]}"; do
            if ! grep -q '<BalancedDef>0</BalancedDef>' "${f}" || ! grep -q '<PowersaverDef>0</PowersaverDef>' "${f}"; then
                lpmd_bad+=("${f}")
            fi
        done
        if (( ${#lpmd_bad[@]} == 0 )); then
            check_pass "intel-lpmd config (${lpmd_confs[*]}): AUTO in balanced/power-saver"
        else
            check_warn "intel-lpmd config (${lpmd_bad[*]}) isn't AUTO for balanced/power-saver (run: sudo /usr/local/sbin/intel-lpmd-auto-profiles)"
        fi
    else
        check_warn "No intel-lpmd config found in /etc/intel_lpmd"
    fi

    if command -v tlpctl >/dev/null 2>&1; then
        check_pass "Active TLP profile (tlpctl get): $(tlpctl get 2>/dev/null || echo 'unknown')"
    fi

    if [[ -r /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver ]]; then
        check_pass "CPU scaling driver: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver) | EPP: $(cat /sys/devices/system/cpu/cpu0/cpufreq/energy_performance_preference 2>/dev/null || echo 'n/a')"
    fi

    if command -v fwupdmgr >/dev/null 2>&1; then
        check_pass "fwupd installed (run 'fwupdmgr refresh && fwupdmgr get-updates' to check BIOS/EC/PMIC updates)"
    else
        check_warn "fwupd not installed"
    fi

    log_step "4. Default Shell (Zsh + Plugins)"
    local login_shell
    login_shell="$(getent passwd "${USER}" | cut -d: -f7)"
    if [[ "${login_shell}" == */zsh ]]; then
        check_pass "Default login shell for ${USER}: ${login_shell}"
    else
        check_warn "Default login shell is '${login_shell}' (expected /usr/bin/zsh)"
    fi

    if [[ -f "${HOME}/.zprofile" ]] && grep -Fq 'uwsm start hyprland.desktop' "${HOME}/.zprofile"; then
        check_pass "UWSM Hyprland autostart configured in ~/.zprofile"
    else
        check_warn "UWSM autostart missing from ~/.zprofile"
    fi

    if [[ -f "${HOME}/.zshrc" ]]; then
        check_pass "User ~/.zshrc present"
    else
        check_warn "User ~/.zshrc missing"
    fi

    local plugin_path
    for plugin_path in \
        "/usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh" \
        "/usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"; do
        if [[ -r "${plugin_path}" ]]; then
            check_pass "Zsh plugin installed: $(basename "$(dirname "${plugin_path}")")"
        else
            check_warn "Zsh plugin missing: ${plugin_path}"
        fi
    done

    if pacman -Qq zsh-autocomplete >/dev/null 2>&1; then
        check_warn "zsh-autocomplete is still installed (re-run './install.sh --stage hyprland')"
    fi

    log_step "5. Hyprland & UWSM User Session Services"
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        check_pass "Running inside active Hyprland session"
        # Send test notification first so D-Bus-activated mako.service is active before status check
        if command -v notify-send >/dev/null 2>&1; then
            if notify-send "Arch Hyprland Verification" "Mako notifications are working!" 2>/dev/null; then
                check_pass "Sent test notification via Mako (check top-right corner)"
            else
                check_warn "notify-send failed (is mako running?)"
            fi
        fi
    else
        check_warn "Not inside a Hyprland session (run this script inside Kitty on Hyprland for full UI checks)"
    fi

    local usr_svc
    for usr_svc in pipewire.service wireplumber.service xdg-desktop-portal-hyprland.service hyprpolkitagent.service hypridle.service waybar.service mako.service; do
        if systemctl --user is-active --quiet "${usr_svc}"; then
            check_pass "User service active: ${usr_svc}"
        else
            check_warn "User service NOT active: ${usr_svc}"
        fi
    done

    if command -v gsettings >/dev/null 2>&1; then
        local color_scheme
        color_scheme="$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null || true)"
        if [[ "${color_scheme}" == "'prefer-dark'" ]]; then
            check_pass "Desktop portal color-scheme: ${color_scheme}"
        else
            check_warn "Desktop portal color-scheme is ${color_scheme:-unset} (expected 'prefer-dark')"
        fi
    fi

    log_step "6. Idle (dim -> lock -> screen off -> suspend)"
    local idle_conf="${HOME}/.config/hypr/hypridle.conf"
    if [[ -f "${idle_conf}" ]] && grep -Eq '^[[:space:]]*[^#]*dispatch[[:space:]]+dpms[[:space:]]' "${idle_conf}"; then
        check_warn "${idle_conf} uses the pre-Lua 'hyprctl dispatch dpms' syntax, which Hyprland 0.55+ rejects"
    elif [[ -f "${idle_conf}" ]]; then
        check_pass "hypridle.conf uses the Lua dispatcher syntax (hl.dsp.dpms)"
    else
        check_warn "${idle_conf} missing (hypridle will not run without it)"
    fi

    local bl_info
    if command -v brightnessctl >/dev/null 2>&1 && bl_info="$(brightnessctl -m -c backlight info 2>/dev/null)"; then
        check_pass "Backlight dimming available: $(cut -d, -f1,4 <<< "${bl_info}")"
    else
        check_warn "brightnessctl found no backlight device, so the idle dim step can't work"
    fi

    local inhibitors="0"
    if command -v python3 >/dev/null 2>&1; then
        inhibitors="$(systemd-inhibit --list --json=short 2>/dev/null | python3 -c '
import json, sys
try:
    items = json.load(sys.stdin)
except Exception:
    items = []
print(sum(
    1 for it in items
    if str(it.get("mode", "")).lower() == "block"
    and ({"idle", "sleep"} & set(str(it.get("what", "")).split(":")))
))
' 2>/dev/null || echo 0)"
    else
        inhibitors="$(awk '$NF == "block" && /(^|[ :])(idle|sleep)([ :]|$)/ {c++} END {print c+0}' < <(systemd-inhibit --list --no-legend 2>/dev/null || true))"
    fi
    if [[ "${inhibitors:-0}" -gt 0 ]]; then
        check_warn "${inhibitors} systemd inhibitor(s) currently block idle/sleep (see 'systemd-inhibit --list')"
    else
        check_pass "No systemd inhibitors blocking idle/sleep right now"
    fi

    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        log_step "7. Recommended Manual Checks"
        log_info "  1) Polkit GUI prompt:       pkexec echo 'Polkit is working!'"
        log_info "  2) Lockscreen test:         loginctl lock-session"
        log_info "  3) TLP full report:         sudo tlp-stat -s -p -g -b"
        log_info "  4) Idle C-states & watts:   sudo turbostat --summary --interval 5"
        log_info "  5) BIOS/EC/PMIC updates:    fwupdmgr refresh && fwupdmgr get-updates"
    fi

    printf '\n'
    log_step "Summary: ${PASS_COUNT} passed, ${WARN_COUNT} warnings"
}

main "$@"
