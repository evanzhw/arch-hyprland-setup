#!/usr/bin/env bash
# ==============================================================================
# Stage 2c: Remove the stock Arch kernel + full pacman cleanup
#
# Runs automatically at the end of Stage 2, or on its own with:
#   ./install.sh --stage cleanup
#
# Only does anything kernel-related when you are booted into linux-cachyos:
#   1. Removes the stock `linux` / `linux-headers` packages (pacman's
#      mkinitcpio hook deletes their vmlinuz/initramfs from /boot).
#   2. Removes Limine boot entries whose kernel/UKI file no longer exists, so the
#      boot menu doesn't keep a dead "Arch Linux (linux)" entry.
# Then, regardless of kernel:
#   3. Removes orphaned packages (repeated until none are left).
#   4. Empties the pacman package cache completely (`pacman -Scc`), including
#      the stock Arch builds left over from the CachyOS switch in Stage 1.
#   5. Lists any .pacnew/.pacsave files that need merging (review with `pacdiff`).
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

booted_into_cachyos() {
    [[ "$(uname -r)" == *cachyos* ]] && pacman -Qq linux-cachyos >/dev/null 2>&1
}

remove_stock_kernel() {
    log_step "Removing the stock Arch kernel"

    if ! booted_into_cachyos; then
        log_warn "Not booted into linux-cachyos ($(uname -r)); keeping the stock kernel for safety."
        return 0
    fi

    local stock_pkgs=()
    local pkg
    for pkg in linux linux-headers; do
        if pacman -Qq "${pkg}" >/dev/null 2>&1; then
            stock_pkgs+=("${pkg}")
        fi
    done

    if (( ${#stock_pkgs[@]} == 0 )); then
        log_ok "Stock kernel already removed"
        return 0
    fi

    log_info "Booted into $(uname -r); removing: ${stock_pkgs[*]}"
    sudo pacman -Rns --noconfirm "${stock_pkgs[@]}"
    log_ok "Removed ${stock_pkgs[*]}"
}

prune_limine_entries() {
    log_step "Removing Limine boot entries that point to deleted kernels"

    if ! booted_into_cachyos; then
        log_warn "Not booted into linux-cachyos; leaving Limine entries untouched."
        return 0
    fi

    local limine_conf
    if ! limine_conf="$(find_limine_conf)"; then
        log_warn "limine.conf not found; skipping (non-Limine bootloader?)."
        return 0
    fi

    if ! command -v python3 >/dev/null 2>&1; then
        require_network
        ensure_system_synced
        pac_install python
    fi

    # Paths like `boot():/vmlinuz-linux` or `uuid(<esp-id>):/vmlinuz-linux` are
    # relative to the partition holding limine.conf.
    local esp_mount esp_ids esp_partn
    esp_mount="$(sudo df --output=target "${limine_conf}" | tail -n 1)"
    esp_ids="$(sudo findmnt -no UUID,PARTUUID -T "${limine_conf}" 2>/dev/null || true)"
    esp_partn="$(sudo findmnt -no PARTN -T "${limine_conf}" 2>/dev/null | tr -d '[:space:]' || true)"

    local tmp_conf
    # Create as root so `sudo python3` can write to it under fs.protected_regular=1/2
    tmp_conf="$(sudo mktemp /tmp/limine.conf.XXXXXX)"

    # Prints the removed entry names on stderr; exit 3 = nothing to change.
    local rc=0
    sudo python3 - "${limine_conf}" "${esp_mount}" "${tmp_conf}" "${esp_ids}" "${esp_partn}" <<'PYEOF' || rc=$?
import os, re, sys

conf_path, esp, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
esp_ids = {x.lower() for x in sys.argv[4].split() if x}
esp_partn = sys.argv[5].strip() if len(sys.argv) > 5 else ""
with open(conf_path, encoding="utf-8") as f:
    lines = f.read().split("\n")

header_re = re.compile(r"^\s*:?(/+)")
path_re = re.compile(r"^\s*(?:kernel_|image_)?path\s*:\s*(\S+)", re.I)
default_re = re.compile(r"^(\s*default_entry\s*:\s*)(\d+)(\s*(?:#.*)?)$", re.I)

preamble, blocks, cur = [], [], None
for ln in lines:
    m = header_re.match(ln)
    if m:
        cur = {"depth": len(m.group(1)), "lines": [ln], "path": None}
        blocks.append(cur)
    elif cur is None:
        preamble.append(ln)
    else:
        cur["lines"].append(ln)
        pm = path_re.match(ln)
        if pm and cur["path"] is None:
            cur["path"] = pm.group(1)

def resolve(p):
    """Map a Limine path on the boot partition to a local file; None if unknown volume."""
    # Strip optional #<blake2b-hash> integrity suffix per Limine URI spec.
    p_clean = p.split("#", 1)[0]
    m = re.match(r"^boot\((\d*)\):(/.*)$", p_clean, re.I) or re.match(r"^boot://(\d*)(/.*)$", p_clean, re.I)
    if m:
        part_idx, rel_path = m.group(1), m.group(2)
        if part_idx == "" or (esp_partn and part_idx == esp_partn):
            return os.path.join(esp, rel_path.lstrip("/"))
        return None
    um = re.match(r"^(?:uuid|guid)\(([^)]+)\):(/.*)$", p_clean, re.I)
    if um and um.group(1).lower() in esp_ids:
        return os.path.join(esp, um.group(2).lstrip("/"))
    return None

def is_dead(b):
    if b["path"] is None:
        return False
    local = resolve(b["path"])
    return local is not None and not os.path.exists(local)

keep = [not is_dead(b) for b in blocks]

# Drop directory entries (no path) whose children were all removed.
for i in range(len(blocks) - 1, -1, -1):
    b = blocks[i]
    if b["path"] is not None or not keep[i]:
        continue
    children = []
    for j in range(i + 1, len(blocks)):
        if blocks[j]["depth"] <= b["depth"]:
            break
        children.append(j)
    if children and not any(keep[j] for j in children):
        keep[i] = False

removed = [b["lines"][0].strip() for b, k in zip(blocks, keep) if not k]
if not removed:
    sys.exit(3)

alive = [b for b, k in zip(blocks, keep) if k and b["path"] is not None and not is_dead(b)]
if not any("cachyos" in b["path"].lower() for b in alive):
    print("Refusing: no bootable CachyOS entry would remain.", file=sys.stderr)
    sys.exit(2)

# Adjust 1-based top-level `default_entry` if earlier top-level entries were removed.
top_indices = [idx for idx, b in enumerate(blocks) if b["depth"] == 1]
cachyos_top_new_idx = 1
kept_top_so_far = 0
for pos, idx in enumerate(top_indices):
    if keep[idx]:
        kept_top_so_far += 1
        next_top = top_indices[pos + 1] if pos + 1 < len(top_indices) else len(blocks)
        subtree = [blocks[k] for k in range(idx, next_top) if keep[k]]
        if any(sb["path"] and "cachyos" in sb["path"].lower() for sb in subtree):
            cachyos_top_new_idx = kept_top_so_far
            break

new_preamble = []
for ln in preamble:
    dm = default_re.match(ln)
    if dm:
        old_idx = int(dm.group(2))
        if 1 <= old_idx <= len(top_indices):
            target_block_idx = top_indices[old_idx - 1]
            if keep[target_block_idx]:
                new_idx = sum(1 for ti in top_indices[:old_idx] if keep[ti])
            else:
                new_idx = cachyos_top_new_idx
        else:
            new_idx = cachyos_top_new_idx
        ln = f"{dm.group(1)}{new_idx}{dm.group(3)}"
    new_preamble.append(ln)

out = new_preamble
for b, k in zip(blocks, keep):
    if k:
        out.extend(b["lines"])
with open(out_path, "w", encoding="utf-8") as f:
    f.write("\n".join(out))
for name in removed:
    print(name, file=sys.stderr)
PYEOF

    case "${rc}" in
        0)
            local bak="${limine_conf}.bak.$(date +%Y%m%d-%H%M%S)"
            # Plain cp: /boot is usually vfat, where cp -a / chmod fail.
            sudo cp "${limine_conf}" "${bak}"
            sudo cp "${tmp_conf}" "${limine_conf}"
            log_ok "Removed the dead entries above from ${limine_conf} (backup: ${bak})"
            ;;
        3)
            log_ok "No dead Limine entries in ${limine_conf}"
            ;;
        *)
            log_warn "Left ${limine_conf} unchanged (see message above)."
            ;;
    esac
    sudo rm -f "${tmp_conf}"
}

remove_orphans() {
    log_step "Removing orphaned packages"

    local orphans total=0
    # -Rns can expose new orphans (e.g. make-deps of removed packages), so repeat.
    while mapfile -t orphans < <(pacman -Qdtq 2>/dev/null || true); (( ${#orphans[@]} > 0 )); do
        log_info "Removing ${#orphans[@]} orphan(s): ${orphans[*]}"
        sudo pacman -Rns --noconfirm "${orphans[@]}"
        total=$(( total + ${#orphans[@]} ))
    done
    log_ok "Orphans removed: ${total}"
}

clean_package_cache() {
    log_step "Emptying the pacman package cache"

    local before
    before="$(du -sh /var/cache/pacman/pkg 2>/dev/null | awk '{print $1}')"

    # Interrupted pacman downloads can leave `download-*` directories behind,
    # which make `pacman -Scc` fail with "Is a directory".
    if [[ -d /var/cache/pacman/pkg ]]; then
        sudo find /var/cache/pacman/pkg -mindepth 1 -maxdepth 1 -type d -name 'download-*' -exec rm -rf -- {} +
    fi

    # `--noconfirm` answers the -Scc prompts with their default, which is "No"
    # for "remove ALL files from cache", so answer every prompt with "y".
    # (`|| true` stops yes's SIGPIPE from tripping pipefail.)
    { yes || true; } | sudo pacman -Scc >/dev/null

    local after
    after="$(du -sh /var/cache/pacman/pkg 2>/dev/null | awk '{print $1}')"
    log_ok "Package cache emptied (${before:-?} -> ${after:-?})"
}

report_pacnew() {
    log_step "Checking for unmerged .pacnew / .pacsave files"

    local files
    mapfile -t files < <(sudo find /etc /boot -xdev \( -name '*.pacnew' -o -name '*.pacsave' \) 2>/dev/null | sort)
    if (( ${#files[@]} == 0 )); then
        log_ok "None found"
        return 0
    fi

    log_warn "${#files[@]} file(s) need a look (merge with: sudo pacdiff, from pacman-contrib):"
    local f
    for f in "${files[@]}"; do
        log_info "  ${f}"
    done
}

main() {
    require_not_root
    require_arch
    init_sudo

    remove_stock_kernel
    prune_limine_entries
    remove_orphans
    clean_package_cache
    report_pacnew

    mkdir -p "${STATE_DIR}"
    date -Iseconds > "${STATE_DIR}/stage2c.done"
    log_ok "Stage 2c (stock kernel removal + pacman cleanup) complete!"
}

main "$@"
