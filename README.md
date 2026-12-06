# Arch Linux + CachyOS + Intel Core Ultra Series 3 X7 + Minimal Hyprland Setup

Automated, idempotent post-`archinstall` setup tailored for a fresh **Arch Linux** laptop powered by an **Intel Core Ultra Series 3 X7 (Panther Lake / Xe3)** processor, featuring the **CachyOS** optimized kernel & repos, **TLP 1.11 (`tlp-pd`)** laptop battery optimization, and a **minimal Hyprland (v0.55+ native Lua) + UWSM** desktop.

---

## Folder Structure

```text
arch-hyprland-setup/
├── README.md                              # This guide (manual steps + rationale)
├── install.sh                             # Smart orchestrator (auto-detects stage)
├── scripts/
│   ├── lib.sh                             # Shared logging, backup, and pacman helpers
│   ├── 01-cachyos-kernel.sh               # Stage 1: CachyOS repo/kernel, initramfs, Limine entry
│   ├── 02-intel-power-tlp.sh              # Stage 2a: Intel Panther Lake stack, intel-lpmd, thermald, TLP 1.11
│   ├── 03-hyprland-desktop.sh             # Stage 2b: Minimal Hyprland (Lua), UWSM, Waybar, Mako, Zsh, yay + Antigravity
│   ├── 05-cleanup.sh                      # Stage 2c: Remove stock kernel + its Limine entry, orphans, pacman cache
│   └── 04-verify.sh                       # Stage 3: Hardware, GPU/NPU, power, idle, and session diagnostics
└── configs/                               # Upstream default + only the changes we need (except Waybar)
    ├── tlp/10-core-ultra-battery.conf     # TLP drop-in: only values that differ from TLP's defaults
    ├── intel-lpmd/                        # Helper + pacman hook: intel-lpmd AUTO in balanced/power-saver
    ├── uwsm/env                           # The 3 session env vars that aren't defaults (cursor, qt6ct, Dolphin menu)
    ├── uwsm/env-hyprland                  # HYPRCURSOR_SIZE (moved out of hyprland.lua per UWSM wiki)
    ├── hypr/
    │   ├── hyprland.lua                   # Upstream example + [custom]-tagged changes
    │   ├── hypridle.conf                  # Upstream wiki example: dim -> lock -> suspend
    │   ├── hyprlock.conf                  # Upstream example (hyprlock 0.9.7) + $LAYOUT[!] single-layout fix
    │   └── hyprlauncher.conf              # Defaults + `uwsm app --` launch prefix
    ├── waybar/
    │   ├── config.jsonc                   # Our own layout: workspaces, clock, tlp-pd profile, battery watts, etc.
    │   └── style.css                      # Our own minimal dark style
    ├── qt6ct/qt6ct.conf                   # Dark Breeze style + Breeze Dark icon theme for Dolphin/Qt6
    ├── gtk-3.0/settings.ini               # Dark GTK3 theme (adw-gtk3-dark) + Breeze Dark icons
    ├── gtk-4.0/settings.ini               # Dark GTK4 preference + Breeze Dark icons
    └── zsh/
        ├── zprofile                       # UWSM Hyprland TTY1 autostart (wiki snippet)
        └── zshrc                          # History, keys, prompt, Tab completion, autosuggestions, syntax highlighting
```

Not shipped on purpose (the package defaults are used): mako config, Firefox `user.js`, a sysctl drop-in (TLP already sets those), and a thermald drop-in (the stock unit already runs `--adaptive`). Re-running the installer moves old copies of those files aside to `*.bak.<timestamp>`, but only if you never edited them.

---

## Part 1: Manual Steps (Cannot Be Scripted)

These steps happen before Arch is booted (or depend on physical hardware / interactive partitioning / private accounts):

### 1. BIOS / UEFI Preparation
- Flash the latest Arch Linux ISO to a USB drive.
- Enter UEFI setup:
  - **Disable Secure Boot** (at least during installation; if re-enabling later with Limine, pair `sbctl` with `limine enroll-config` + BLAKE2b file hashes or signed UKIs so kernel images are verified too).
  - Ensure storage controller is set to **AHCI / NVMe** (not Intel RST/VMD RAID).
  - Update laptop BIOS/firmware to the latest vendor version — on Intel Core Ultra Series 3 (Panther Lake), early firmware updates frequently fix **S0ix (`s2idle`) deep sleep drain** and ACPI platform profiles.

### 2. Live ISO Wi-Fi Connection
Boot the Arch ISO and connect to Wi-Fi with `iwctl`:
```bash
iwctl
# Inside iwctl:
device list
station wlan0 scan
station wlan0 get-networks
station wlan0 connect "YOUR_SSID"
exit

# Verify internet access:
ping -c 3 archlinux.org
```
*(If your Wi-Fi interface is named differently, replace `wlan0` with the name shown by `device list`.)*

### 3. Run `archinstall`
Launch the guided installer:
```bash
archinstall
```
Recommended selections:
- **Disk configuration:** Best-effort default partition layout -> select your NVMe drive -> **ext4** (or **btrfs** if you want snapshots).
- **Bootloader:** **Limine**
- **Hostname / Root password / User account:** Create a regular user with **superuser (`sudo`)** privileges.
- **Profile:** **Minimal** *(do NOT select a desktop environment)*.
- **Audio:** **PipeWire**
- **Network configuration:** **Use NetworkManager** (with `iwd` backend if offered; our script also verifies and configures the `iwd` backend automatically).
- **Additional packages:** `git` (and optionally `neovim`) so you can easily pull or copy this folder after first boot.
- **Optional services:** Bluetooth (our script also installs and enables `bluez` / `bluetui`).

When `archinstall` finishes, reboot into your fresh Arch installation and remove the USB drive.

### 4. First-Boot Wi-Fi & Getting This Folder onto the Laptop
Log in as your **regular user** (not `root`).

Connect to Wi-Fi (NetworkManager is active now, so use `nmcli` or `nmtui` instead of `iwctl`):
```bash
nmcli device wifi connect "YOUR_SSID" --ask
# Or use the interactive TUI:
nmtui
```

Copy this `arch-hyprland-setup` folder onto the laptop (via USB drive, `scp`, or `git clone`), then enter it:
```bash
cd arch-hyprland-setup
chmod +x install.sh scripts/*.sh
```

---

## Part 2: Automated Installation (Run These Commands)

> **Important:** Run `./install.sh` as your **regular user** — **never** with `sudo ./install.sh`. The script requests `sudo` only for system tasks and keeps all `~/.config/*` files properly owned by your user.

### Stage 1 — CachyOS Repo, Kernel & Limine
```bash
./install.sh
```
This automatically detects you are on the stock Arch kernel and runs `scripts/01-cachyos-kernel.sh`. CachyOS's own repo installer asks you to confirm a couple of `pacman` prompts. When it finishes, **reboot**:
```bash
reboot
```
*(Limine will automatically boot `/Arch Linux (CachyOS)`, keeping your old stock Arch entry as a temporary safety fallback. Stage 2 removes it once you're running CachyOS.)*

### Stage 2 — Intel Core Ultra Series 3 + TLP 1.11 + Minimal Hyprland + Cleanup
After rebooting into CachyOS, log in at TTY1 and run the exact same command again:
```bash
cd arch-hyprland-setup
./install.sh
```
It automatically detects `uname -r` is now running `cachyos` and executes:
1. `scripts/02-intel-power-tlp.sh` (installs Intel Core Ultra Series 3 Xe3/SOF/firmware/compute stack, configures `thermald` + TLP 1.11 + `tlp-pd` + `tlp-rdw`, TTY font).
2. `scripts/03-hyprland-desktop.sh` (installs minimal Hyprland + UWSM + ecosystem + portals + fonts + Zsh with autosuggestions/syntax-highlighting plugins, sets `/usr/bin/zsh` as default login shell, deploys `~/.zprofile` UWSM autostart and `~/.zshrc`, enables `systemd --user` services).
3. `scripts/05-cleanup.sh` (removes the stock `linux` + `linux-headers` packages and the now-dead Limine entries that pointed at them, removes orphaned packages until none are left, empties the pacman cache with `pacman -Scc`, and lists any `.pacnew` files to merge). Run it on its own any time with `./install.sh --stage cleanup`.

When Stage 2 finishes, **reboot**:
```bash
reboot
```

### Stage 3 — Boot into Hyprland & Verify
Log in at TTY1 — **UWSM will automatically start Hyprland**!

Press **`SUPER + Return`** to open Kitty and run the verification suite:
```bash
cd arch-hyprland-setup
./install.sh --verify
```

### Updating an Existing Install
Already installed with an older version of this folder? From the CachyOS kernel, just run `./install.sh` again (it's idempotent). It runs `pacman -Syu` first, updates the changed configs (old versions are kept as `*.bak.<timestamp>`), configures dark mode for Dolphin/Qt6 (`breeze`) and GTK/Firefox (`dconf` + `prefer-dark`), retires files that are now package defaults, removes `zsh-autocomplete`, installs the intel-lpmd helper + pacman hook, and runs the stock-kernel + pacman cleanup. Close Firefox first so its old VA-API prefs can be reset. Open a new terminal for the new `~/.zshrc`; hypridle and Waybar restart by themselves, Hyprland reloads its config automatically.

---

## Part 3: Post-Install Manual Steps (Cannot Be Fully Scripted)

1. **Firefox Hardware Video Decoding (check only)**
   - Nothing to configure: current Firefox runs natively on Wayland and uses VA-API hardware decoding on Intel by default. To confirm, play a video and check `about:support` -> **Media** -> **Hardware Video Decoding**.
   - Only if it says blocked (a very new GPU can be missing from Firefox's allowlist), set `media.hardware-video-decoding.force-enabled` to `true` in `about:config`.
2. **Battery Charge Thresholds (OEM Dependent)**
   - Run `sudo tlp-stat -b` to check if your laptop exposes battery charge threshold controls (`charge_control_start_threshold` / `charge_control_end_threshold`).
   - If supported, edit `/etc/tlp.d/10-core-ultra-battery.conf` and uncomment:
     ```ini
     START_CHARGE_THRESH_BAT0=75
     STOP_CHARGE_THRESH_BAT0=80
     ```
     Then run `sudo tlp start`.
3. **Display Scaling**
   - The built-in panel (`eDP-1`) is set to 1.33x (`scale = 1.333333`, i.e. 4/3, which gives whole-pixel logical dimensions without an "invalid scale" warning on panels whose width and height are divisible by 4, such as `1920x1200`, `2560x1600`, `2880x1800`, and `3200x2000`). External monitors use upstream's `auto` rule.
   - If `hyprctl monitors` shows a different panel name (or a resolution not divisible by 4, such as `2160x1350`), adjust `output` / `scale` in `~/.config/hypr/hyprland.lua`. Legacy X11/XWayland apps upscale under fractional scaling unless `xwayland = { force_zero_scaling = true }` is set.
4. **Check Platform Firmware (EC / BIOS / PMIC) via LVFS**
   - Intel Core Ultra laptops frequently receive S0ix deep-sleep and power-controller fixes via LVFS:
     ```bash
     fwupdmgr refresh
     fwupdmgr get-updates
     fwupdmgr update
     ```
5. **Interactive Sanity Tests**
   - Polkit GUI prompt: `pkexec echo "Polkit is working!"`
   - Lock screen: `loginctl lock-session` (or `SUPER + L`)
   - Intel Low Power Mode: `systemctl status intel_lpmd.service` and `journalctl -b -u intel_lpmd.service` (Arch's `intel_lpmd_control` 0.1.0 only accepts `ON|OFF|AUTO`)
   - Battery/power draw & C-state audit (unplug AC, wait 30s idle):
     ```bash
     sudo tlp-stat -s -p -g
     sudo turbostat --summary --interval 5
     ```
     Healthy idle on Panther Lake with `intel-lpmd` + TLP should reach **PC8 / PC10** package C-states and very low package wattage.

---

## Part 4: Key Improvements & Rationale Over the Original Doc

### 1. Arch & CachyOS Safety Fixes
- **Replaced `pacman -Scc && pacman -Sy` with `pacman -Syu`**: Running `-Sy` without `-u` creates partial upgrades on Arch Linux and can break shared libraries. Full `-Syu` before replacing native packages (`pacman -Qqn`) is completely safe.
- **Auto-detecting `limine.conf` + fallback entry**: Depending on `archinstall` version, `limine.conf` lives at `/boot/limine.conf`, `/boot/limine/limine.conf`, `/boot/EFI/limine/limine.conf`, or `/boot/EFI/BOOT/limine.conf`. The script detects the real path, backs it up, reuses your existing `cmdline` unchanged (no extra flags needed: `intel_pstate` is already active on HWP CPUs and Modern Standby laptops already default to `s2idle`), and retains the stock entry as a fallback until Stage 2 removes it.
- **Safe orphan cleanup**: `pacman -Rns $(pacman -Qdtq)` errors out when there are zero orphans; the script checks for non-empty output first and repeats until no orphans remain.
- **Stock kernel removal includes the boot entry**: removing `linux` deletes `/boot/vmlinuz-linux`, so `05-cleanup.sh` also drops every Limine entry whose kernel/UKI file no longer exists (backing up `limine.conf` first, and refusing to write it if no CachyOS entry would remain).
- **Full cache cleanup**: `pacman -Scc --noconfirm` silently does nothing (the "remove ALL files" prompt defaults to No), so the script answers the prompts explicitly.

### 2. Intel Core Ultra Series 3 X7 (Panther Lake) Full Hardware & Power Stack
- **Intel Low Power Mode Daemon (`intel-lpmd`)**: Official Intel daemon (`intel_lpmd.service`) for Intel hybrid SoCs. It can confine light workloads to the SoC **Low-Power E-cores** so the rest of the compute tile can power-gate. intel-lpmd loads Intel's CPU-specific file when one exists (Panther Lake = `intel_lpmd_config_F6_M204.xml`, tuned by Intel with workload-type hints and cgroup cpusets), and it follows the active `tlp-pd` profile over D-Bus. Intel ships `-1` (never enter Low Power Mode) for all three profiles, so stock intel-lpmd stays idle. `/usr/local/sbin/intel-lpmd-auto-profiles` changes only `BalancedDef` and `PowersaverDef` to `0` (AUTO) and leaves Performance at `-1`. The intel-lpmd package doesn't mark `/etc/intel_lpmd/*.xml` as config files, so upgrades overwrite them; a pacman hook (`/etc/pacman.d/hooks/intel-lpmd-auto-profiles.hook`) re-applies the change after every intel-lpmd install/upgrade.
- **Intel `thermald` in `--adaptive` mode**: The stock `thermald.service` already runs `thermald --systemd --dbus-enable --adaptive`, so no drop-in is needed; `thermald` parses your laptop's native ACPI **DPTF / INT340X** adaptive thermal tables to manage PL1/PL2/PL4 limits and skin temperature. *(Fallback: if a laptop's BIOS lacks native adaptive tables, you can optionally run `dptfxtract` from AUR.)*
- **Early KMS with `xe`**: Panther Lake's Xe3 integrated GPU uses the **`xe`** kernel driver (not legacy `i915`). Arch's default mkinitcpio `kms` hook already puts it in the initramfs, so nothing is added; the script only adds `xe` to `MODULES` if you removed that hook.
- **Complete Xe3 GPU, Media & Compute Acceleration**:
  - `intel-media-driver` (iHD; libva picks it automatically for the `xe` driver, so `LIBVA_DRIVER_NAME` isn't needed) + `vpl-gpu-rt` (oneVPL GPU runtime, replacing legacy `intel-media-sdk`): offloads AV1/HEVC/H.264 decode & encode from CPU to the low-power Xe3 media engine.
  - `vulkan-intel` + `mesa`: ANV Vulkan & OpenGL support for Xe3.
  - `intel-compute-runtime` + `level-zero-loader`: OpenCL & Level Zero GPU compute.
- **Intel AI Boost NPU 5 (`intel_vpu` + `intel-npu-driver`)**: Mainline kernel driver `intel_vpu` + firmware + official Arch `[extra]` user-mode Level Zero driver (`intel-npu-driver`) for `/dev/accel/accel0` so the NPU initializes and power-gates cleanly and is ready for AI offload.
- **Intel IPU7 MIPI Camera (`libcamera` + `libcamera-ipa` + `pipewire-libcamera` + `gst-plugin-libcamera`)**: Userspace plumbing for Linux 6.17+'s mainline `intel-ipu7` driver + `libcamera` SoftISP in PipeWire/Firefox/Wayland *(note: laptops whose camera sensor or Intel CVS/LJCA GPIO bridge isn't yet in mainline still require OEM DKMS bridge modules or AUR `ipu7-camera-bins`)*.
- **Audio, Wi-Fi 7 (`iwlmld`), Thunderbolt 4/USB4 & Firmware**:
  - `sof-firmware` + `alsa-ucm-conf`: **Essential** on modern Intel Core Ultra laptops — without Sound Open Firmware, internal speakers and digital microphone arrays will not work.
  - `wireless-regdb` + `linux-firmware`: Proper 6 GHz / Wi-Fi 7 (`iwlmld` sub-driver) regulatory compliance and transmit power management.
  - `bolt` (`bolt.service`, activated on demand by udev/D-Bus): Clean Thunderbolt 4 / USB4 device authorization and PCIe power management.
  - `fwupd`: LVFS firmware updates directly from Arch (`fwupdmgr refresh && fwupdmgr update`) — crucial on Core Ultra laptops for BIOS, EC, and PMIC updates that improve S0ix standby drain.
  - `upower`, `ethtool`, `smartmontools`, `fstrim.timer`: UPower D-Bus battery/profile support (`tlp-pd` + Waybar), TLP's official Arch optional dependencies (Wake-on-LAN control & NVMe S.M.A.R.T. diagnostics in `tlp-stat -d`), and weekly SSD TRIM.
  - `x86_energy_perf_policy`, `cpupower`, `turbostat`, `intel-gpu-tools`, `powertop`, `libva-utils`, `vulkan-tools`: Complete Intel MSR/EPB/EPP, C-state, GPU power, and VA-API/Vulkan diagnostics *(note: `cpupower.service` is intentionally NOT enabled so it never conflicts with TLP)*.

### 3. TLP 1.11 + `tlp-pd` Laptop Battery Optimization
- **TLP 1.11 Drop-In (`/etc/tlp.d/10-core-ultra-battery.conf`)**: Lists only what differs from TLP's intrinsic defaults (avoids `.pacnew` conflicts on `/etc/tlp.conf`). Check the effective result with `sudo tlp-stat -c`.
- **Smart Profile Switching + `tlp-pd`**: TLP's default `TLP_AUTO_SWITCH=2` uses **`PRF` (performance)** on AC; the drop-in changes battery to **`SAV` (power-saver)** (TLP default: balanced). `tlp-pd` provides the standard `org.freedesktop.UPower.PowerProfiles` D-Bus service (plus the legacy `net.hadess.PowerProfiles` name that intel-lpmd and Waybar use) so you can click the Waybar power icon (or run `tlpctl set balanced`) anytime without TLP fighting your manual override.
- **What the drop-in changes**: turbo boost and HWP dynamic boost off in power-saver (`CPU_BOOST_ON_SAV=0`, `CPU_HWP_DYN_BOOST_ON_SAV=0`), and deeper PCIe ASPM on battery (`powersave` / `powersupersave`). Everything else (EPP policies, `INTEL_GPU_POWER_PROFILE`, platform profile, runtime PM, Wi-Fi power save, audio power save, `NMI_WATCHDOG=0`, 15 s dirty writeback) is already TLP's default.
  - Masks `systemd-rfkill.service` / `.socket` and removes conflicting `power-profiles-daemon`.
- **Compositor Battery Savings**: Hyprland's variable frame rate (`misc:vfr`) is on by default. `hypridle` dims the panel at 2.5 min, locks at 5 min, and suspends to `s2idle` at 5.5 min.

### 4. Minimal Hyprland (v0.55+ Native Lua) + UWSM Best Practices
- **Fixed root-owned config bug**: Original doc used `sudo nvim ~/.config/hypr/hyprlock.conf` and `hypridle.conf`, which creates root-owned files in `$HOME`. All user configs are installed with normal user ownership.
- **Native `systemd --user` services under UWSM**: Instead of launching `hyprpolkitagent`, `hypridle`, `waybar`, and `mako` via ad-hoc startup commands in `hyprland.lua`, they are enabled as user units bound to `graphical-session.target` — cleaner lifecycle, automatic restarts, and clean shutdown on `uwsm stop`.
- **Session-wide `~/.config/uwsm/env`**: Only `XCURSOR_SIZE`, `QT_QPA_PLATFORMTHEME=qt6ct` and `XDG_MENU_PREFIX=arch-`; `HYPRCURSOR_SIZE` goes in `~/.config/uwsm/env-hyprland`. Wayland toolkit hints, `MOZ_ENABLE_WAYLAND` and `LIBVA_DRIVER_NAME` are defaults now and no longer set.
- **Zsh as Default Login Shell + Official Arch Plugins (No Framework Bloat)**:
  - Switches your login shell non-interactively via `chsh -s /usr/bin/zsh`.
  - **UWSM autostart migrated to `~/.zprofile`**: Because Zsh login shells read `~/.zprofile` instead of `~/.bash_profile`, UWSM Hyprland TTY1 autostart (`uwsm check may-start -q`, silent on TTY2+ and SSH) is configured in `~/.zprofile` (while keeping `~/.bash_profile` updated as a fallback).
  - Installs all plugins directly from Arch `[extra]` (`zsh`, `zsh-completions`, `zsh-autosuggestions`, `zsh-syntax-highlighting`) — zero external git repos or Oh-My-Zsh overhead.
  - No live candidate list while typing: `zsh-autosuggestions` shows **one** grey inline completion (from history, falling back to what Tab would complete); accept it with → or End. `zsh-autocomplete` is not used because the list under the prompt is what that plugin does, and it's removed if present. Tab behaves as in plain zsh.
  - `zsh-syntax-highlighting` is sourced strictly **last** so all ZLE widgets highlight cleanly.
- **Missing Minimal Desktop Essentials Added**:
  - `libnotify` (provides `notify-send` for Mako notifications)
  - `xdg-desktop-portal-gtk`, `dconf` (required alongside `xdg-desktop-portal-hyprland` for GTK/Firefox file dialogs & persistent `prefer-dark` color-scheme preference)
  - `archlinux-xdg-menu`, `breeze`, `breeze-icons`, `qt6ct` (dark Breeze palette + `BreezeDark` Dolphin color scheme so `breeze-dark` icons are crisp, plus populated "Open With" menu in Dolphin)
  - `wl-clipboard`, `grim`, `slurp` (clipboard & Wayland screenshots)
  - `playerctl`, `pavucontrol`, `bluetui` (media controls, audio mixer, minimal TUI Bluetooth manager)
  - Hyprland-native **Waybar** with this repo's own config and dark style: workspaces, window title, clock, clickable `tlp-pd` power profile switcher, brightness scroll, audio, network (`nmtui`), Bluetooth (`bluetui`), battery with live wattage, tray.

---

## Keybindings Cheatsheet (`hyprland.lua`)

Upstream's binds are kept, except terminal / close window / exit (marked *changed*). Binds marked *added* are not in upstream.

| Shortcut | Action |
| :--- | :--- |
| `SUPER + Return` | Open terminal (`kitty`) — *changed, upstream: `SUPER + Q`* |
| `SUPER + W` | Close active window — *changed, upstream: `SUPER + C`* |
| `SUPER + M` | Exit Hyprland cleanly (`uwsm stop`) — *changed command, same key* |
| `SUPER + Space` | Open app launcher (`hyprlauncher`) — *changed, upstream: `SUPER + R`* |
| `SUPER + E` | Open file manager (`dolphin`) |
| `SUPER + V` / `SUPER + P` / `SUPER + J` | Toggle floating / Pseudotile / Toggle split |
| `SUPER + Arrows` | Move focus |
| `SUPER + 1..0` | Switch workspace 1-10 |
| `SUPER + SHIFT + 1..0` | Move window to workspace 1-10 |
| `SUPER + S` / `SUPER + SHIFT + S` | Toggle scratchpad / Move window to scratchpad |
| `SUPER + mouse wheel` | Cycle through existing workspaces |
| `SUPER + B` | Open browser (`firefox`) — *added* |
| `SUPER + F` | Toggle fullscreen — *added* |
| `SUPER + L` | Lock screen (`hyprlock` via `loginctl lock-session`) — *added* |
| `SUPER + SHIFT + L` | Suspend immediately (`systemctl suspend`, locks before sleep) — *added* |
| `Print` | Area screenshot -> clipboard (`grim` + `slurp` + `wl-copy`) — *added* |
| `SHIFT + Print` | Fullscreen screenshot -> `~/Pictures/Screenshots/` — *added* |
| `3-finger horizontal swipe` | Switch workspaces |
| Volume / Brightness / Media keys | Control PipeWire (`wpctl`), backlight (`brightnessctl`), media (`playerctl`) |
