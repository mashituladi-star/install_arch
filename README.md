# Arch Linux installer — Btrfs edition

Interactive clean-install script for the official Arch Linux Live ISO (UEFI x86_64).

## Layout and packages

- GPT: 1 GiB FAT32 EFI partition mounted at /boot; Btrfs uses remaining disk space.
- Btrfs subvolumes: `@` (/), `@home` (/home), `@log` (/var/log), `@pkg` (/var/cache/pacman/pkg), `@snapshots` (/.snapshots).
- Mount options: `noatime,compress=zstd:1,ssd,discard=async,space_cache=v2`.
- 8 GiB Btrfs-compatible swapfile (NOCOW, mode 0600, enabled through fstab), plus zram as supplemental compressed swap.\n- systemd-boot, Linux, firmware, CPU microcode, Btrfs tools, NetworkManager, iwd, sudo, Git, curl, base-devel.
- AMD graphics (Mesa/RADV/VA-API), PipeWire, Bluetooth, power-profiles-daemon, zram.
- Russian and English locales, Russian console keymap, Asia/Yekaterinburg timezone default.
- Creates a wheel user, locks root login, enables NetworkManager, Bluetooth and power profiles.
- Reboots automatically when finished. No desktop environment is installed; the system boots to TTY for later Hyprland/Reaper setup.

## WARNING

The selected whole disk is completely erased. This is not a dual-boot or partition-preserving installer. It creates and formats a new EFI partition and Btrfs partition. It asks for the disk path twice and requires typing `INSTALL`. Never select a disk containing data or an EFI bootloader you want to keep.

## Run from Arch Live USB

1. Boot the official Arch ISO in UEFI mode.
2. Connect to the internet. For Wi-Fi use `iwctl`, then `station wlan0 connect "SSID"` (replace wlan0 with your device).
3. Inspect disks using `lsblk -o NAME,SIZE,MODEL,TYPE,MOUNTPOINTS`.
4. Download, inspect and run:

```bash
curl -fL https://raw.githubusercontent.com/mashituladi-star/install_arch/main/install.sh -o install.sh
less install.sh
bash install.sh
```

Or clone this repository and run `bash install.sh`. The official ISO opens a root shell by default.

## First boot

Remove USB, log in with the created account, connect Wi-Fi using `nmtui`, then update with `sudo pacman -Syu`. Install Hyprland and Reaper afterward.

## Limitations

UEFI only; no encryption, swap partition, dual boot, BIOS/CSM, RAID or custom partition preservation. zram is configured instead of a disk swapfile. Live ISO Wi-Fi credentials are not copied. Btrfs snapshots subvolume is prepared, but Snapper/Timeshift is not configured. Review the script before running.
