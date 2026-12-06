#!/usr/bin/env bash
# ==============================================================================
# Arch Linux + CachyOS + Intel Core Ultra Series 3 X7 + Minimal Hyprland Setup
#
# Smart Orchestrator:
#   ./install.sh              Auto-detects current stage:
#                               - On stock Arch kernel -> runs Stage 1 (CachyOS + Limine)
#                               - On CachyOS kernel    -> runs Stage 2 (Intel/TLP + Hyprland + cleanup)
#   ./install.sh --stage 1    Run Stage 1 only (CachyOS repo, kernel, Early KMS, Limine)
#   ./install.sh --stage 2    Run Stage 2 only (Intel/TLP + Hyprland + UWSM + cleanup)
#   ./install.sh --stage intel    Run Stage 2a only (Intel Core Ultra + TLP + thermald)
#   ./install.sh --stage hyprland Run Stage 2b only (Hyprland + UWSM + configs)
#   ./install.sh --stage cleanup  Run Stage 2c only (remove stock kernel + full pacman cleanup)
#   ./install.sh --verify     Run Stage 3 verification diagnostics
#   ./install.sh --skip-cachyos   Run Stage 2 on stock Arch kernel without CachyOS
# ==============================================================================

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT_DIR}/scripts/lib.sh"

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTION]

Options:
  (no arguments)      Auto-detect stage based on running kernel
  --stage 1           Stage 1: CachyOS repo, linux-cachyos kernel, Early KMS (xe), Limine
  --stage 2           Stage 2: Intel Core Ultra + TLP 1.11 + Hyprland/UWSM + cleanup
  --stage intel       Stage 2a only: Intel Core Ultra Series 3 stack, TLP 1.11, thermald
  --stage hyprland    Stage 2b only: Minimal Hyprland (Lua), UWSM, Zsh + plugins, Waybar, Mako
  --stage cleanup     Stage 2c only: Remove stock kernel + Limine entry, orphans, pacman cache
  --verify            Stage 3: Verify GPU (xe), VA-API, Vulkan, TLP, thermald, Hyprland
  --skip-cachyos      Skip Stage 1 and install Intel/TLP + Hyprland on current kernel
  -h, --help          Show this help message
EOF
}

run_stage2() {
    local skip_cachyos="${1:-0}"
    require_not_root
    require_arch
    require_network
    init_sudo
    ensure_system_synced

    if [[ "${skip_cachyos}" == "1" ]]; then
        pac_install base-devel git neovim
    fi

    export _ARCH_SETUP_ORCHESTRATED=1
    bash "${ROOT_DIR}/scripts/02-intel-power-tlp.sh"
    bash "${ROOT_DIR}/scripts/03-hyprland-desktop.sh"
    bash "${ROOT_DIR}/scripts/05-cleanup.sh"

    printf '\n'
    log_ok "======================================================================"
    log_ok "Stage 2 complete! Reboot now, log in at TTY1, and Hyprland will start."
    log_ok "Inside Hyprland, press SUPER + Return and run:  ./install.sh --verify"
    log_ok "======================================================================"
}

main() {
    local mode=""

    while (( $# > 0 )); do
        case "$1" in
            --stage)
                shift
                [[ $# -gt 0 ]] || { log_err "--stage requires an argument (1|2|intel|hyprland|cleanup)"; exit 1; }
                [[ -z "${mode}" ]] || { log_err "Conflicting options specified"; usage; exit 1; }
                mode="stage:$1"
                ;;
            --stage=*)
                [[ -z "${mode}" ]] || { log_err "Conflicting options specified"; usage; exit 1; }
                mode="stage:${1#--stage=}"
                ;;
            --verify)
                [[ -z "${mode}" ]] || { log_err "Conflicting options specified"; usage; exit 1; }
                mode="verify"
                ;;
            --skip-cachyos)
                [[ -z "${mode}" ]] || { log_err "Conflicting options specified"; usage; exit 1; }
                mode="skip-cachyos"
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                log_err "Unknown argument: $1"
                usage
                exit 1
                ;;
        esac
        shift
    done

    mode="${mode:-auto}"

    case "${mode}" in
        auto)
            if [[ "$(uname -r)" == *cachyos* ]]; then
                log_info "Detected CachyOS kernel ($(uname -r)). Running Stage 2 (Intel/TLP + Hyprland + cleanup)..."
                run_stage2 0
            else
                log_info "Detected non-CachyOS kernel ($(uname -r)). Running Stage 1 (CachyOS repo + kernel + Limine)..."
                bash "${ROOT_DIR}/scripts/01-cachyos-kernel.sh"
            fi
            ;;
        stage:1)
            bash "${ROOT_DIR}/scripts/01-cachyos-kernel.sh"
            ;;
        stage:2)
            run_stage2 0
            ;;
        skip-cachyos)
            run_stage2 1
            ;;
        stage:intel)
            bash "${ROOT_DIR}/scripts/02-intel-power-tlp.sh"
            ;;
        stage:hyprland)
            bash "${ROOT_DIR}/scripts/03-hyprland-desktop.sh"
            ;;
        stage:cleanup)
            bash "${ROOT_DIR}/scripts/05-cleanup.sh"
            ;;
        verify)
            bash "${ROOT_DIR}/scripts/04-verify.sh"
            ;;
        *)
            log_err "Invalid stage: ${mode#stage:}"
            usage
            exit 1
            ;;
    esac
}

main "$@"
