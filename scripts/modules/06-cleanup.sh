#!/usr/bin/env bash
# ==============================================================================
# Module: 06-cleanup.sh (cleanup)
#
# Post-CachyOS cleanup (locked until booted into `linux-cachyos`): removes the
# stock `linux` / `linux-headers` packages, prunes dead Limine boot entries
# safely, removes orphaned packages, empties the pacman cache, and lists any
# unmerged `.pacnew` / `.pacsave` files.
# ==============================================================================

MODULE_ID="cleanup"
MODULE_NAME="System Cleanup"
MODULE_DESC="Remove stock kernel + dead Limine entries, orphans, pacman cache, .pacnew check"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=0
MODULE_NEEDS_SYNC=0
MODULE_INCLUDE_IN_ALL=1

module_check_prereqs() { require_booted_cachyos; }

module_status() {
    if is_pkg_installed linux || is_pkg_installed linux-headers; then
        printf 'stock kernel present\n'
    else
        printf 'clean\n'
    fi
}

remove_stock_kernel() {
    log_step "Removing stock Arch kernel"

    local pkg stock_pkgs=()
    for pkg in linux linux-headers; do
        is_pkg_installed "${pkg}" && stock_pkgs+=("${pkg}")
    done

    if (( ${#stock_pkgs[@]} == 0 )); then
        log_ok "Stock kernel already removed"
        return 0
    fi

    sudo pacman -Rns --noconfirm "${stock_pkgs[@]}"
    log_ok "Removed ${stock_pkgs[*]}"
}

# Parse limine.conf and drop entries pointing to missing kernel files, refusing
# to overwrite if no bootable CachyOS entry would remain, and updating default_entry.
prune_limine_entries() {
    log_step "Pruning dead Limine boot entries"

    local limine_conf
    if ! limine_conf="$(find_limine_conf)"; then
        log_warn "limine.conf not found; skipping."
        return 0
    fi

    if ! command -v python3 >/dev/null 2>&1; then
        require_network
        ensure_system_synced
        pac_install python
    fi

    local esp_mount esp_ids esp_partn tmp_conf rc=0
    esp_mount="$(sudo df --output=target "${limine_conf}" | tail -n 1)"
    esp_ids="$(sudo findmnt -no UUID,PARTUUID -T "${limine_conf}" 2>/dev/null || true)"
    esp_partn="$(sudo findmnt -no PARTN -T "${limine_conf}" 2>/dev/null | tr -d '[:space:]' || true)"
    tmp_conf="$(sudo mktemp /tmp/limine.conf.XXXXXX)"

    # Exit codes: 0 = updated, 3 = nothing to change, 2 = refused (no CachyOS entry left).
    sudo python3 - "${limine_conf}" "${esp_mount}" "${tmp_conf}" "${esp_ids}" "${esp_partn}" <<'PYEOF' || rc=$?
import os, re, sys

conf_path, esp, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
esp_ids = {x.lower() for x in sys.argv[4].split() if x}
esp_partn = sys.argv[5].strip() if len(sys.argv) > 5 else ""
lines = open(conf_path, encoding="utf-8").read().split("\n")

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

def local_path(uri):
    clean = uri.split("#", 1)[0]
    m = re.match(r"^boot\((\d*)\):(/.*)$", clean, re.I) or re.match(r"^boot://(\d*)(/.*)$", clean, re.I)
    if m:
        part, rel = m.group(1), m.group(2)
        return os.path.join(esp, rel.lstrip("/")) if (part == "" or part == esp_partn) else None
    m = re.match(r"^(?:uuid|guid)\(([^)]+)\):(/.*)$", clean, re.I)
    if m and m.group(1).lower() in esp_ids:
        return os.path.join(esp, m.group(2).lstrip("/"))
    return None

def is_dead(b):
    p = local_path(b["path"]) if b["path"] else None
    return p is not None and not os.path.exists(p)

keep = [not is_dead(b) for b in blocks]

# Drop folder entries whose children were all removed.
for i in range(len(blocks) - 1, -1, -1):
    if blocks[i]["path"] is not None or not keep[i]:
        continue
    children = []
    for j in range(i + 1, len(blocks)):
        if blocks[j]["depth"] <= blocks[i]["depth"]:
            break
        children.append(j)
    if children and not any(keep[j] for j in children):
        keep[i] = False

removed = [b["lines"][0].strip() for b, k in zip(blocks, keep) if not k]
if not removed:
    sys.exit(3)

if not any(k and b["path"] and "cachyos" in b["path"].lower() for b, k in zip(blocks, keep)):
    print("Refusing: no bootable CachyOS entry would remain.", file=sys.stderr)
    sys.exit(2)

# Recompute 1-based default_entry if top-level entries shifted.
top = [i for i, b in enumerate(blocks) if b["depth"] == 1]
cachy_idx, kept_top = 1, 0
for pos, idx in enumerate(top):
    if keep[idx]:
        kept_top += 1
        end = top[pos + 1] if pos + 1 < len(top) else len(blocks)
        if any(keep[k] and blocks[k]["path"] and "cachyos" in blocks[k]["path"].lower() for k in range(idx, end)):
            cachy_idx = kept_top
            break

out = []
for ln in preamble:
    dm = default_re.match(ln)
    if dm:
        old = int(dm.group(2))
        if 1 <= old <= len(top) and keep[top[old - 1]]:
            new = sum(1 for ti in top[:old] if keep[ti])
        else:
            new = cachy_idx
        ln = f"{dm.group(1)}{new}{dm.group(3)}"
    out.append(ln)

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
            sudo cp "${tmp_conf}" "${limine_conf}"
            log_ok "Pruned dead entries from ${limine_conf}"
            ;;
        3) log_ok "No dead Limine entries found" ;;
        *) log_warn "Left ${limine_conf} unchanged" ;;
    esac
    sudo rm -f "${tmp_conf}"
}

remove_orphans() {
    log_step "Removing orphaned packages"
    local orphans=() total=0
    while mapfile -t orphans < <(pacman -Qdtq 2>/dev/null || true); (( ${#orphans[@]} > 0 )); do
        sudo pacman -Rns --noconfirm "${orphans[@]}"
        total=$(( total + ${#orphans[@]} ))
    done
    log_ok "Orphans removed: ${total}"
}

clean_package_cache() {
    log_step "Emptying pacman cache"
    local before after
    before="$(du -sh /var/cache/pacman/pkg 2>/dev/null | awk '{print $1}')"
    clear_pacman_cache
    after="$(du -sh /var/cache/pacman/pkg 2>/dev/null | awk '{print $1}')"
    log_ok "Package cache emptied (${before:-?} -> ${after:-?})"
}

report_pacnew() {
    log_step "Checking for .pacnew / .pacsave files"
    local files=() f
    mapfile -t files < <(sudo find /etc /boot -xdev \( -name '*.pacnew' -o -name '*.pacsave' \) 2>/dev/null | sort)
    if (( ${#files[@]} == 0 )); then
        log_ok "None found"
        return 0
    fi
    log_warn "${#files[@]} file(s) to review (merge with: sudo pacdiff):"
    for f in "${files[@]}"; do
        log_info "  ${f}"
    done
}

module_run() {
    remove_stock_kernel
    prune_limine_entries
    remove_orphans
    clean_package_cache
    report_pacnew
    log_ok "System cleanup complete!"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    # shellcheck source=../lib.sh
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
