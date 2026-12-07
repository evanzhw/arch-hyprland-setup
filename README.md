# Arch Linux + CachyOS + Hyprland Setup

Modular, idempotent post-`archinstall` setup for an **Arch Linux** laptop powered by an **Intel Core Ultra Series 3 (Panther Lake / Xe3)** CPU, using the **CachyOS** kernel & repos, **TLP 1.11 (`tlp-pd`)** + `intel-lpmd` + `thermald` power management, and a minimal **Hyprland (Lua) + UWSM** desktop.

Every feature is a self-contained, hot-swappable module under `scripts/modules/`. Edit any config or package list and re-run only that module.

---

## Project Structure

```text
arch-hyprland-setup/
├── install.sh                         # Interactive menu & CLI runner (auto-discovers modules)
├── scripts/
│   ├── lib.sh                         # Shared helpers, prerequisite checks, module lifecycle
│   └── modules/
│       ├── 01-cachyos-kernel.sh       # CachyOS repos, linux-cachyos kernel, Early KMS, Limine entry
│       ├── 02-intel-power.sh          # Intel Xe3/NPU/IPU7 stack, TLP 1.11, thermald, intel-lpmd, Net/BT, TTY font
│       ├── 03-hyprland.sh             # Hyprland (Lua), UWSM, Waybar, Mako, dark themes, PipeWire, fonts
│       ├── 04-zsh.sh                  # Zsh default login shell, official plugins, ~/.zprofile & ~/.zshrc
│       ├── 05-cleanup.sh              # Remove stock kernel + dead Limine entries, orphans, pacman cache
│       ├── 06-verify.sh               # Read-only hardware, power, shell, and Hyprland diagnostics
│       └── 07-apps.sh                 # yay AUR helper, GitHub CLI (gh), and extra user packages (Hyprland session)
└── configs/
    ├── tlp/10-core-ultra-battery.conf # TLP battery power-saver drop-in
    ├── intel-lpmd/                    # AUTO profile helper + pacman upgrade hook
    ├── uwsm/                          # Session environment variables (env, env-hyprland)
    ├── hypr/                          # hyprland.lua + modules/*.lua, hypridle/hyprlock/hyprlauncher configs
    ├── waybar/                        # config.jsonc, style.css
    ├── qt6ct/qt6ct.conf               # Dark Breeze Qt6 theme
    ├── gtk-3.0/settings.ini           # Dark GTK3 theme (adw-gtk3-dark + Breeze Dark icons)
    ├── gtk-4.0/settings.ini           # Dark GTK4 theme
    └── zsh/                           # zprofile (UWSM autostart) and zshrc
```

---

## 1. Manual Pre-Install Steps

1. **UEFI / BIOS**
   - Disable Secure Boot (during installation).
   - Set storage controller to **AHCI / NVMe**.
   - Update laptop BIOS/firmware to the latest vendor release for best `s2idle` standby power.

2. **Arch Live ISO Wi-Fi**
   ```bash
   iwctl
   # device list -> station wlan0 scan -> station wlan0 connect "YOUR_SSID" -> exit
   ping -c 3 archlinux.org
   ```

3. **Run `archinstall`**
   - **Disk:** ext4 (or btrfs)
   - **Bootloader:** Limine
   - **User:** Regular user with `sudo` privileges
   - **Profile:** Minimal
   - **Audio:** PipeWire
   - **Network:** NetworkManager
   - **Additional packages:** `git`

4. **First Boot**
   Log in as your regular user, connect to Wi-Fi, and clone this repo:
   ```bash
   nmcli device wifi connect "YOUR_SSID" --ask
   git clone <your-repo-url> arch-hyprland-setup
   cd arch-hyprland-setup
   ```

---

## 2. Usage

> Run as your **regular user** (never with `sudo`). Modules ask for `sudo` only when needed so files in `~` keep user ownership.

### Interactive Menu
```bash
./install.sh
```
The menu displays every module with its current status and enforces prerequisites automatically:
- **On a fresh stock Arch kernel:** only `cachyos-kernel` and `verify` are unlocked. All post-kernel modules show `[LOCKED]` and cannot be selected until you install and reboot into `linux-cachyos`.
- **After rebooting into `linux-cachyos` (TTY):** core setup modules (`intel-power`, `hyprland`, `zsh`, `cleanup`) unlock. Press `a` to run all unlocked setup modules, or enter specific numbers/IDs (e.g. `3` or `2 3 4`).
- **Inside an active Hyprland session:** `apps` unlocks (requires a GUI browser for interactive GitHub CLI authentication). Run `./install.sh apps` or select `7` from Kitty.

### Direct CLI & Hot-Swapping
Edit any file in `configs/` or package list in `scripts/modules/`, then re-run just that module:

```bash
./install.sh --list              # List all modules, statuses, and lock state
./install.sh hyprland            # Re-deploy Hyprland/Waybar configs and reload live session
./install.sh apps                # Install packages listed in scripts/modules/07-apps.sh (inside Hyprland)
./install.sh hyprland zsh apps   # Run multiple modules (single sudo prompt + single pacman -Syu)
./install.sh --all               # Run all unlocked post-kernel setup modules
./install.sh verify              # Run read-only system diagnostics
```

Every module script is also self-contained and enforces its own prerequisites when run directly:
```bash
./scripts/modules/03-hyprland.sh
./scripts/modules/05-cleanup.sh
./scripts/modules/06-verify.sh
./scripts/modules/07-apps.sh
```

### Adding a New Module
Drop an executable script into `scripts/modules/` (e.g. `08-dev-tools.sh`). `install.sh` discovers it automatically:

```bash
#!/usr/bin/env bash
MODULE_ID="dev-tools"
MODULE_NAME="Dev Tools"
MODULE_DESC="Extra developer tools"
MODULE_NEEDS_SUDO=1
MODULE_NEEDS_NETWORK=1
MODULE_NEEDS_SYNC=1
MODULE_INCLUDE_IN_ALL=1

module_check_prereqs() { require_booted_cachyos; }
module_status()        { is_pkg_installed ripgrep && printf 'installed\n' || printf 'not installed\n'; }
module_run()           { pac_install ripgrep fd; }

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib.sh"
    run_module "$@"
fi
```

---

## 3. Post-Install Checks

- **Verify setup** — Inside Hyprland, press `SUPER + Return` and run `./install.sh verify`.
- **Display scaling** — Built-in `eDP-1` defaults to `1.333333` (4/3). Check `hyprctl monitors` and adjust `configs/hypr/modules/monitors.lua` if needed, then re-run `./install.sh hyprland`.
- **Firmware updates (LVFS)** — `fwupdmgr refresh && fwupdmgr get-updates && fwupdmgr update`.
- **Power & idle checks:**
  ```bash
  sudo tlp-stat -s -p -g
  sudo turbostat --summary --interval 5
  pkexec echo "Polkit OK"
  loginctl lock-session
  ```

---

## 4. Keybindings

| Shortcut | Action |
| :--- | :--- |
| `SUPER + Return` | Open terminal (`kitty`) |
| `SUPER + Space` | Open app launcher (`hyprlauncher`) |
| `SUPER + B` | Open browser (`firefox`) |
| `SUPER + SHIFT + B` | Toggle Waybar visibility |
| `SUPER + E` | Open file manager (`dolphin`) |
| `SUPER + T` | Open Taskwarrior todo list (`task`) |
| `SUPER + W` | Close active window |
| `SUPER + F` | Toggle fullscreen |
| `SUPER + V` / `P` / `J` | Toggle floating / Pseudotile / Toggle split |
| `SUPER + SHIFT + Q` | Exit Hyprland (`uwsm stop`) |
| `SUPER + L` / `SUPER + SHIFT + L` | Lock screen / Suspend |
| `SUPER + Arrows` | Move focus |
| `SUPER + 1..0` / `SHIFT + 1..0` | Switch workspace / Move window to workspace |
| `SUPER + mouse wheel` | Cycle workspaces |
| `Print` / `SHIFT + Print` | Area screenshot to clipboard / Fullscreen to `~/Pictures/Screenshots/` |
| `3-finger horizontal swipe` | Switch workspaces |
| Volume / Brightness / Media keys | Control audio (`wpctl`), backlight (`brightnessctl`), media (`playerctl`) |
