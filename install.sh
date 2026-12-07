#!/usr/bin/env bash
# ==============================================================================
# install.sh — Interactive & CLI Module Orchestrator
#
# Auto-discovers self-contained setup modules in `scripts/modules/*.sh`, checks
# each module's prerequisites, and presents an interactive menu (or direct CLI
# runner). Locked modules are displayed with their unmet prerequisite and
# cannot be selected until satisfied.
# ==============================================================================

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib.sh
source "${ROOT_DIR}/scripts/lib.sh"

MOD_FILE=()
MOD_ID=()
MOD_NAME=()
MOD_DESC=()
MOD_UNLOCKED=()
MOD_REASON=()
MOD_STATUS=()
MOD_NEEDS_SUDO=()
MOD_NEEDS_NETWORK=()
MOD_NEEDS_SYNC=()
MOD_INCLUDE_ALL=()

usage() {
    cat <<'EOF'
Usage: ./install.sh [OPTIONS] [MODULE...]

  ./install.sh                  Interactive module menu
  ./install.sh <module>...      Run module(s) by ID or number (e.g. hyprland apps)
  ./install.sh --all            Run all unlocked post-kernel setup modules
  ./install.sh --list, -l       List modules, statuses, and prerequisite state
  ./install.sh --help, -h       Show this help

Each script in scripts/modules/*.sh is also self-contained and can be run directly.
EOF
}

# Inspect a module in an isolated subshell (without executing module_run) to
# collect its metadata, prerequisite lock state, and live status badge.
probe_module() {
    local mod_file="$1"
    (
        export _ARCH_SETUP_PROBING=1
        MODULE_ID="" MODULE_NAME="" MODULE_DESC=""
        MODULE_NEEDS_SUDO=0 MODULE_NEEDS_NETWORK=0 MODULE_NEEDS_SYNC=0 MODULE_INCLUDE_IN_ALL=1
        unset -f module_check_prereqs module_status module_run 2>/dev/null || true

        # shellcheck disable=SC1090
        source "${mod_file}"

        MODULE_ID="${MODULE_ID:-$(basename "${mod_file}" .sh)}"
        MODULE_NAME="${MODULE_NAME:-${MODULE_ID}}"

        local unlocked=1 reason="" status=""
        if declare -F module_check_prereqs >/dev/null 2>&1; then
            if ! reason="$(module_check_prereqs 2>/dev/null)"; then
                unlocked=0
                reason="${reason:-prerequisite not met}"
            else
                reason=""
            fi
        fi
        if declare -F module_status >/dev/null 2>&1; then
            status="$(module_status 2>/dev/null || true)"
        fi

        printf '%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\x1f%s\n' \
            "${MODULE_ID}" \
            "${MODULE_NAME//$'\n'/ }" \
            "${MODULE_DESC//$'\n'/ }" \
            "${unlocked}" \
            "${reason//$'\n'/ }" \
            "${status//$'\n'/ }" \
            "${MODULE_NEEDS_SUDO}" \
            "${MODULE_NEEDS_NETWORK}" \
            "${MODULE_NEEDS_SYNC}" \
            "${MODULE_INCLUDE_IN_ALL}"
    )
}

# Discover all scripts/modules/*.sh in sorted order and populate parallel arrays.
discover_modules() {
    MOD_FILE=() MOD_ID=() MOD_NAME=() MOD_DESC=()
    MOD_UNLOCKED=() MOD_REASON=() MOD_STATUS=()
    MOD_NEEDS_SUDO=() MOD_NEEDS_NETWORK=() MOD_NEEDS_SYNC=() MOD_INCLUDE_ALL=()

    local mod_file line id name desc unlocked reason status needs_sudo needs_net needs_sync include_all
    for mod_file in "${MODULES_DIR}"/*.sh; do
        [[ -f "${mod_file}" ]] || continue
        line="$(probe_module "${mod_file}")"
        IFS=$'\x1f' read -r id name desc unlocked reason status needs_sudo needs_net needs_sync include_all <<< "${line}"

        MOD_FILE+=("${mod_file}")
        MOD_ID+=("${id}")
        MOD_NAME+=("${name}")
        MOD_DESC+=("${desc}")
        MOD_UNLOCKED+=("${unlocked}")
        MOD_REASON+=("${reason}")
        MOD_STATUS+=("${status}")
        MOD_NEEDS_SUDO+=("${needs_sudo}")
        MOD_NEEDS_NETWORK+=("${needs_net}")
        MOD_NEEDS_SYNC+=("${needs_sync}")
        MOD_INCLUDE_ALL+=("${include_all}")
    done

    if (( ${#MOD_FILE[@]} == 0 )); then
        log_err "No modules found in ${MODULES_DIR}"
        exit 1
    fi
}

status_color() {
    case "$1" in
        active*|configured|running|clean|installed\ *) printf '%b' "${C_GREEN}" ;;
        partial*|*reboot*|stock\ kernel*)              printf '%b' "${C_YELLOW}" ;;
        diagnostics)                                   printf '%b' "${C_CYAN}" ;;
        *)                                             printf '%b' "${C_DIM}" ;;
    esac
}

# Render system status header and the full list of unlocked & locked modules.
print_menu() {
    local kver session_label
    kver="$(uname -r)"
    if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        session_label="${C_GREEN}Hyprland${C_RESET}"
    else
        session_label="${C_DIM}TTY / non-Hyprland${C_RESET}"
    fi

    printf '\n%b======================================================================%b\n' "${C_BOLD}" "${C_RESET}"
    printf '%b Arch Linux + CachyOS + Intel Core Ultra + Hyprland Setup%b\n' "${C_BOLD}" "${C_RESET}"
    printf '%b======================================================================%b\n' "${C_BOLD}" "${C_RESET}"
    if is_booted_cachyos; then
        printf ' Kernel:  %b%s (CachyOS active)%b\n' "${C_GREEN}" "${kver}" "${C_RESET}"
    else
        printf ' Kernel:  %b%s (CachyOS not active)%b\n' "${C_YELLOW}" "${kver}" "${C_RESET}"
    fi
    printf ' Session: %b\n\n' "${session_label}"

    local i num id_tag scolor
    for (( i = 0; i < ${#MOD_FILE[@]}; i++ )); do
        num=$(( i + 1 ))
        id_tag="(${MOD_ID[i]})"
        if [[ "${MOD_UNLOCKED[i]}" == "1" ]]; then
            scolor="$(status_color "${MOD_STATUS[i]}")"
            printf '  %b[%d]%b %b%-24s%b %b%-16s%b' \
                "${C_CYAN}" "${num}" "${C_RESET}" \
                "${C_BOLD}" "${MOD_NAME[i]}" "${C_RESET}" \
                "${C_DIM}" "${id_tag}" "${C_RESET}"
            [[ -n "${MOD_STATUS[i]}" ]] && printf ' %b[%s]%b' "${scolor}" "${MOD_STATUS[i]}" "${C_RESET}"
            printf '\n'
            [[ -n "${MOD_DESC[i]}" ]] && printf '      %s\n' "${MOD_DESC[i]}"
        else
            printf '  %b[%d] %-24s %-16s%b %b[LOCKED]%b\n' \
                "${C_DIM}" "${num}" "${MOD_NAME[i]}" "${id_tag}" "${C_RESET}" \
                "${C_RED}" "${C_RESET}"
            [[ -n "${MOD_DESC[i]}" ]] && printf '      %b%s%b\n' "${C_DIM}" "${MOD_DESC[i]}" "${C_RESET}"
            printf '      %bRequires: %s%b\n' "${C_YELLOW}" "${MOD_REASON[i]}" "${C_RESET}"
        fi
        printf '\n'
    done
}

find_module_index() {
    local token="$1" i
    if [[ "${token}" =~ ^[0-9]+$ ]]; then
        local idx=$(( 10#${token} - 1 ))
        (( idx >= 0 && idx < ${#MOD_FILE[@]} )) && { printf '%d\n' "${idx}"; return 0; }
        return 1
    fi
    for (( i = 0; i < ${#MOD_ID[@]}; i++ )); do
        [[ "${MOD_ID[i],,}" == "${token,,}" ]] && { printf '%d\n' "${i}"; return 0; }
    done
    return 1
}

# Resolves tokens (numbers or module IDs) into RESOLVED_INDICES.
# Returns non-zero if any token is unknown or points to a locked module.
RESOLVED_INDICES=()
resolve_tokens() {
    RESOLVED_INDICES=()
    local seen=" " tok idx ok=1

    for tok in "$@"; do
        if ! idx="$(find_module_index "${tok}")"; then
            log_err "Unknown option: '${tok}'. Use 1-${#MOD_FILE[@]} or a module ID."
            ok=0
            continue
        fi
        if [[ "${MOD_UNLOCKED[idx]}" != "1" ]]; then
            log_err "Option $(( idx + 1 )) (${MOD_NAME[idx]}) is locked: ${MOD_REASON[idx]}"
            ok=0
            continue
        fi
        if [[ "${seen}" != *" ${idx} "* ]]; then
            RESOLVED_INDICES+=("${idx}")
            seen+="${idx} "
        fi
    done

    (( ok && ${#RESOLVED_INDICES[@]} > 0 ))
}

collect_all_setup_indices() {
    local i
    for (( i = 0; i < ${#MOD_FILE[@]}; i++ )); do
        if [[ "${MOD_UNLOCKED[i]}" == "1" && "${MOD_INCLUDE_ALL[i]}" == "1" ]]; then
            printf '%d\n' "${i}"
        fi
    done
}

# Execute a validated batch of modules with a single upfront network check,
# sudo keepalive session, and one-time `pacman -Syu` sync when needed.
run_selected_modules() {
    local indices=("$@")
    (( ${#indices[@]} == 0 )) && return 0

    require_not_root
    require_arch

    local idx need_net=0 need_sudo=0 need_sync=0
    for idx in "${indices[@]}"; do
        if [[ "${MOD_UNLOCKED[idx]}" != "1" ]]; then
            log_err "Cannot run '${MOD_NAME[idx]}' (${MOD_ID[idx]}): ${MOD_REASON[idx]}"
            return 1
        fi
        [[ "${MOD_NEEDS_NETWORK[idx]}" == "1" ]] && need_net=1
        [[ "${MOD_NEEDS_SUDO[idx]}"    == "1" ]] && need_sudo=1
        [[ "${MOD_NEEDS_SYNC[idx]}"    == "1" ]] && need_sync=1
    done

    (( need_net ))  && require_network
    (( need_sudo )) && init_sudo
    (( need_sync )) && ensure_system_synced

    local completed=()
    for idx in "${indices[@]}"; do
        printf '\n%b----------------------------------------------------------------------%b\n' "${C_BLUE}" "${C_RESET}"
        printf '%b Running [%d/%d]: %s (%s)%b\n' \
            "${C_BOLD}" "$(( ${#completed[@]} + 1 ))" "${#indices[@]}" "${MOD_NAME[idx]}" "${MOD_ID[idx]}" "${C_RESET}"
        printf '%b----------------------------------------------------------------------%b\n' "${C_BLUE}" "${C_RESET}"

        if ! bash "${MOD_FILE[idx]}"; then
            log_err "Module '${MOD_NAME[idx]}' (${MOD_ID[idx]}) failed."
            return 1
        fi
        completed+=("${MOD_ID[idx]}")
    done

    printf '\n'
    log_ok "Completed module(s): ${completed[*]}"
}

# Interactive prompt loop: validates selections, blocks locked modules, and
# refreshes module statuses after each run if the user returns to the menu.
interactive_loop() {
    if [[ ! -t 0 ]]; then
        log_err "Standard input is not interactive. Run './install.sh --list' or pass module IDs."
        exit 1
    fi

    while true; do
        discover_modules
        print_menu

        local all_indices=() prompt_hint
        mapfile -t all_indices < <(collect_all_setup_indices)
        if (( ${#all_indices[@]} > 0 )); then
            prompt_hint="Enter option(s) (e.g. 3 or 2 3 4, 'a' for all setup, 'q' to quit): "
        else
            prompt_hint="Enter option(s) (e.g. 1 or 1 7, 'q' to quit): "
        fi

        local raw_input="" tokens=()
        while true; do
            printf '%b%s%b' "${C_BOLD}" "${prompt_hint}" "${C_RESET}"
            IFS= read -r raw_input || { printf '\n'; return 0; }

            raw_input="${raw_input#"${raw_input%%[![:space:]]*}"}"
            raw_input="${raw_input%"${raw_input##*[![:space:]]}"}"
            [[ -n "${raw_input}" ]] || continue

            case "${raw_input,,}" in
                q|quit|exit) return 0 ;;
                a|all)
                    if (( ${#all_indices[@]} == 0 )); then
                        log_err "No post-kernel setup modules are unlocked yet. Run '1' (cachyos-kernel) and reboot first."
                        continue
                    fi
                    run_selected_modules "${all_indices[@]}" || true
                    break
                    ;;
            esac

            read -r -a tokens <<< "${raw_input//,/ }"
            if resolve_tokens "${tokens[@]}"; then
                run_selected_modules "${RESOLVED_INDICES[@]}" || true
                break
            fi
        done

        printf '\n%bReturn to module menu? [y/N]: %b' "${C_BOLD}" "${C_RESET}"
        local again=""
        IFS= read -r again || { printf '\n'; return 0; }
        [[ "${again,,}" == y || "${again,,}" == yes ]] || return 0
    done
}

main() {
    local mode="" requested=()

    while (( $# > 0 )); do
        case "$1" in
            -h|--help) usage; exit 0 ;;
            -l|--list) [[ -z "${mode}" ]] || { log_err "Conflicting options"; exit 1; }; mode="list" ;;
            --all)     [[ -z "${mode}" ]] || { log_err "Conflicting options"; exit 1; }; mode="all" ;;
            -*)        log_err "Unknown option: $1"; usage; exit 1 ;;
            *)         requested+=("$1") ;;
        esac
        shift
    done

    if [[ -n "${mode}" && ${#requested[@]} -gt 0 ]]; then
        log_err "Cannot combine --${mode} with module names"
        usage
        exit 1
    fi

    case "${mode}" in
        list)
            discover_modules
            print_menu
            ;;
        all)
            discover_modules
            local all_indices=()
            mapfile -t all_indices < <(collect_all_setup_indices)
            if (( ${#all_indices[@]} == 0 )); then
                log_err "No post-kernel setup modules are unlocked yet."
                log_info "Run './install.sh cachyos-kernel', reboot into linux-cachyos, then re-run './install.sh --all'."
                exit 1
            fi
            run_selected_modules "${all_indices[@]}"
            ;;
        "")
            if (( ${#requested[@]} > 0 )); then
                discover_modules
                resolve_tokens "${requested[@]}" || exit 1
                run_selected_modules "${RESOLVED_INDICES[@]}"
            else
                interactive_loop
            fi
            ;;
    esac
}

main "$@"
