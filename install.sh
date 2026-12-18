#!/usr/bin/env bash
# Arch Linux UEFI installer: GPT + Btrfs + systemd-boot. Selected disk is erased.
set -Eeuo pipefail
trap 'echo "Installation failed near line $LINENO."; exit 1' ERR
[[ $EUID -eq 0 ]] || { echo "Run as root from official Arch ISO."; exit 1; }
[[ -d /sys/firmware/efi/efivars ]] || { echo "Boot USB in UEFI mode."; exit 1; }
for c in lsblk sgdisk wipefs mkfs.fat mkfs.btrfs btrfs pacstrap arch-chroot genfstab; do command -v "$c" >/dev/null || { echo "Missing: $c"; exit 1; }; done

echo "ARCH LINUX / BTRFS INSTALLER — THIS ERASES THE SELECTED DISK"
lsblk -dpno NAME,SIZE,MODEL,TYPE | awk '$4=="disk" {print}'
read -r -p "Target whole disk (e.g. /dev/nvme0n1): " DISK
[[ -b "$DISK" && "$(lsblk -dnro TYPE "$DISK")" == disk ]] || { echo "Invalid whole disk."; exit 1; }
lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$DISK"
read -r -p "Type exact disk path to confirm erasure ($DISK): " CONFIRM
[[ "$CONFIRM" == "$DISK" ]] || { echo "Cancelled."; exit 0; }

read -r -p "Hostname [arch-reaper]: " HOSTNAME
HOSTNAME="${HOSTNAME:-arch-reaper}"
[[ "$HOSTNAME" =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$ ]] || { echo "Invalid hostname."; exit 1; }
read -r -p "Username: " USERNAME
[[ "$USERNAME" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] || { echo "Invalid username."; exit 1; }
read -r -s -p "Password for $USERNAME: " USER_PASSWORD; echo
read -r -s -p "Repeat password: " USER_PASSWORD_2; echo
[[ -n "$USER_PASSWORD" && "$USER_PASSWORD" == "$USER_PASSWORD_2" ]] || { unset USER_PASSWORD USER_PASSWORD_2; echo "Passwords do not match."; exit 1; }
unset USER_PASSWORD_2
read -r -p "Timezone [Asia/Yekaterinburg]: " TIMEZONE
TIMEZONE="${TIMEZONE:-Asia/Yekaterinburg}"
[[ -e "/usr/share/zoneinfo/$TIMEZONE" ]] || { unset USER_PASSWORD; echo "Unknown timezone."; exit 1; }
echo "Disk: $DISK WILL BE ERASED | User: $USERNAME | Host: $HOSTNAME | TZ: $TIMEZONE"
read -r -p "Type INSTALL to proceed: " FINAL
[[ "$FINAL" == INSTALL ]] || { unset USER_PASSWORD; echo "Cancelled."; exit 0; }
curl -Is --connect-timeout 8 --max-time 12 https://geo.mirror.pkgbuild.com/ >/dev/null || { unset USER_PASSWORD; echo "No internet. Connect with iwctl and retry."; exit 1; }

if [[ "$DISK" =~ [0-9]$ ]]; then EFI_PART="${DISK}p1"; ROOT_PART="${DISK}p2"; else EFI_PART="${DISK}1"; ROOT_PART="${DISK}2"; fi
umount -R /mnt 2>/dev/null || true
while read -r p; do [[ -n "$p" ]] && umount "$p" 2>/dev/null || true; done < <(lsblk -lnpo NAME "$DISK" | tail -n +2)
wipefs -af "$DISK"
sgdisk --zap-all "$DISK"
sgdisk --clear --new=1:0:+1G --typecode=1:ef00 --change-name=1:EFI --new=2:0:0 --typecode=2:8300 --change-name=2:ARCH "$DISK"
partprobe "$DISK"; udevadm settle; sleep 2
[[ -b "$EFI_PART" && -b "$ROOT_PART" ]] || { echo "Partitions not detected."; exit 1; }
mkfs.fat -F32 -n EFI "$EFI_PART"
mkfs.btrfs -f -L ARCH "$ROOT_PART"
mount "$ROOT_PART" /mnt
for subvol in @ @home @log @pkg @snapshots; do btrfs subvolume create "/mnt/$subvol"; done
umount /mnt

OPTS="noatime,compress=zstd:1,ssd,discard=async,space_cache=v2"
mount -o "$OPTS,subvol=@" "$ROOT_PART" /mnt
mkdir -p /mnt/{boot,home,var/log,var/cache/pacman/pkg,.snapshots}
mount -o "$OPTS,subvol=@home" "$ROOT_PART" /mnt/home
mount -o "$OPTS,subvol=@log" "$ROOT_PART" /mnt/var/log
mount -o "$OPTS,subvol=@pkg" "$ROOT_PART" /mnt/var/cache/pacman/pkg
mount -o "$OPTS,subvol=@snapshots" "$ROOT_PART" /mnt/.snapshots
mount "$EFI_PART" /mnt/boot

# 8 GiB Btrfs swapfile: NOCOW is set before allocating blocks.
# The file lives in the root subvolume and is explicitly added to fstab.
echo "Creating 8 GiB Btrfs swapfile..."
truncate -s 0 /mnt/swapfile
chattr +C /mnt/swapfile
fallocate -l 8G /mnt/swapfile
chmod 600 /mnt/swapfile
mkswap /mnt/swapfile

CPU_VENDOR="$(awk -F': ' '/vendor_id/ {print $2; exit}' /proc/cpuinfo)"
MICROCODE=amd-ucode
[[ "$CPU_VENDOR" == GenuineIntel ]] && MICROCODE=intel-ucode
pacstrap -K /mnt base linux linux-firmware "$MICROCODE" btrfs-progs dosfstools efibootmgr networkmanager iwd sudo vim nano git curl wget man-db man-pages texinfo base-devel mesa vulkan-radeon libva-mesa-driver pipewire pipewire-alsa pipewire-pulse wireplumber bluez bluez-utils power-profiles-daemon zram-generator

genfstab -U /mnt >> /mnt/etc/fstab
printf '/swapfile none swap defaults 0 0\\n' >> /mnt/etc/fstab
arch-chroot /mnt ln -sf "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime
arch-chroot /mnt hwclock --systohc
printf 'en_US.UTF-8 UTF-8\nru_RU.UTF-8 UTF-8\n' > /mnt/etc/locale.gen
arch-chroot /mnt locale-gen
printf 'LANG=ru_RU.UTF-8\n' > /mnt/etc/locale.conf
printf 'KEYMAP=ru\n' > /mnt/etc/vconsole.conf
printf '%s\n' "$HOSTNAME" > /mnt/etc/hostname
printf '127.0.0.1 localhost\n::1 localhost\n127.0.1.1 %s.localdomain %s\n' "$HOSTNAME" "$HOSTNAME" > /mnt/etc/hosts

arch-chroot /mnt bootctl install
ROOT_UUID="$(blkid -s UUID -o value "$ROOT_PART")"
mkdir -p /mnt/boot/loader/entries
printf 'default arch.conf\ntimeout 3\nconsole-mode max\neditor no\n' > /mnt/boot/loader/loader.conf
cat > /mnt/boot/loader/entries/arch.conf <<EOF
title   Arch Linux
linux   /vmlinuz-linux
initrd  /$MICROCODE.img
initrd  /initramfs-linux.img
options root=UUID=$ROOT_UUID rw rootflags=subvol=@ quiet
EOF

arch-chroot /mnt useradd -m -G wheel -s /bin/bash "$USERNAME"
printf '%s:%s\n' "$USERNAME" "$USER_PASSWORD" | arch-chroot /mnt chpasswd
unset USER_PASSWORD
arch-chroot /mnt passwd -l root
mkdir -p /mnt/etc/sudoers.d
printf '%%wheel ALL=(ALL:ALL) ALL\n' > /mnt/etc/sudoers.d/10-wheel
chmod 0440 /mnt/etc/sudoers.d/10-wheel
arch-chroot /mnt systemctl enable NetworkManager bluetooth power-profiles-daemon
mkdir -p /mnt/etc/systemd
cat > /mnt/etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = min(ram / 2, 3072)
compression-algorithm = zstd
swap-priority = 100
EOF
arch-chroot /mnt mkinitcpio -P
sync
umount -R /mnt
echo "Arch Linux installed. Remove USB after reboot. Rebooting in 10 seconds..."
sleep 10
reboot
