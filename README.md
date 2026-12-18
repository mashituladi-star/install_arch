# Arch Linux installer — Btrfs edition

Interactive clean-install script for the official Arch Linux Live ISO (UEFI x86_64).

## Target hardware and layout

- Intended for a single internal SSD; removable disks are rejected by the installer.
- GPT: 1 GiB FAT32 EFI System Partition mounted at /boot; remaining space is Btrfs.
- Btrfs subvolumes: `@` (/), `@home` (/home), `@log` (/var/log), `@pkg` (/var/cache/pacman/pkg), `@snapshots` (/.snapshots), `@swap` (/swap).
- Mount options: `noatime,compress=zstd:1,ssd,discard=async,space_cache=v2`.
- 8 GiB Btrfs swapfile at /swap/swapfile, created with `btrfs filesystem mkswapfile` and checked with `btrfs inspect-internal map-swapfile`.
- zram is configured with up to 3 GiB (half of RAM, capped at 3072 MiB), zstd and higher priority than disk swap.
- systemd-boot, Linux, firmware, CPU microcode, Btrfs tools, NetworkManager, iwd, sudo and basic tools.
- AMD graphics stack (Mesa/RADV/VA-API), PipeWire, Bluetooth and power-profiles-daemon.
- Russian and English locales, Russian console keymap, Asia/Yekaterinburg timezone default.
- Creates the fixed user `dima` in `wheel`; prompts securely for separate `dima` and root passwords. Root remains enabled.
- Enables NetworkManager, Bluetooth and power-profiles-daemon.
- Reboots automatically when finished. No desktop environment or display manager is installed; first boot is to TTY.
- Before touching the disk, downloads the current official HTTPS mirror list, probes mirrors in parallel, ranks reachable servers by measured download speed, and verifies pacman database synchronization. The top 20 tested mirrors are retained as fallbacks.

## WARNING

The selected whole disk is completely erased. This is not a dual-boot or partition-preserving installer. The script rejects removable disks, displays the selected disk and requires typing its exact path, then requires typing `INSTALL`. Nevertheless, verify the model and size yourself. Never select the USB installer or a disk containing data you need.

## Run from Arch Live USB

1. Boot the official Arch ISO in UEFI mode.
2. Connect to the internet. For Wi-Fi use `iwctl`, then `station wlan0 connect "SSID"` (replace wlan0 with your device).
3. Inspect disks using `lsblk -o NAME,SIZE,MODEL,TRAN,RM,TYPE,FSTYPE,MOUNTPOINTS`.
4. Download, inspect and run:

```bash
curl -fL https://raw.githubusercontent.com/mashituladi-star/install_arch/main/install.sh -o install.sh
less install.sh
bash install.sh
```

The official ISO opens a root shell by default. The script asks for passwords interactively; passwords are not stored in the repository.

## First boot

Remove the USB when rebooting. Log in as `dima`, connect Wi-Fi using `nmtui`, then update with `sudo pacman -Syu`. Clone and install the separate REAPER / Hyprland rice repository afterward.

## Limitations

UEFI only; no encryption, swap partition, dual boot, BIOS/CSM, RAID or custom partition preservation. The `@snapshots` subvolume is prepared but Snapper/Timeshift is not configured. The installer is destructive and must be reviewed before use.
