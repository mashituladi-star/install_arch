#!/usr/bin/env bash
# Arch Linux UEFI installer: GPT + Btrfs + systemd-boot. The selected disk is erased.
set -Eeuo pipefail
trap 'status=$?; echo "Installation failed (exit $status) near line $LINENO." >&2; exit "$status"' ERR

[[ $EUID -eq 0 ]] || { echo "Run as root from the official Arch ISO." >&2; exit 1; }
[[ -d /sys/firmware/efi/efivars ]] || { echo "Boot the USB in UEFI mode." >&2; exit 1; }

for c in lsblk sgdisk wipefs partprobe udevadm mkfs.fat mkfs.btrfs btrfs pacstrap arch-chroot genfstab blkid curl findmnt xargs sort head cut awk sed pacman mktemp wc cp; do
  command -v "$c" >/dev/null 2>&1 || { echo "Missing required command: $c" >&2; exit 1; }
done
btrfs filesystem mkswapfile --help >/dev/null 2>&1 || {
  echo "The live ISO's btrfs-progs lacks 'btrfs filesystem mkswapfile'. Update/reboot into a current official Arch ISO." >&2
  exit 1
}

echo "ARCH LINUX / BTRFS INSTALLER — THE SELECTED WHOLE DISK WILL BE ERASED"
echo
lsblk -dpno NAME,SIZE,MODEL,TRAN,RM,TYPE | awk '$6=="disk" {print}'
echo
read -r -p "Target internal whole disk (example /dev/nvme0n1): " DISK
[[ -b "$DISK" && "$(lsblk -dnro TYPE "$DISK")" == "disk" ]] || {
  echo "Invalid target: choose a whole disk, not a partition." >&2; exit 1;
}
[[ "$(lsblk -dnro RM "$DISK" | tr -d ' ')" == "0" ]] || {
  echo "Refusing to erase a removable disk. Select the internal SSD." >&2; exit 1;
}
if lsblk -nrpo MOUNTPOINTS "$DISK" | grep -q '[^[:space:]]'; then
  echo "The selected disk has mounted filesystems. Unmount and inspect it first." >&2; exit 1
fi
echo
lsblk -o NAME,SIZE,MODEL,TRAN,RM,TYPE,FSTYPE,MOUNTPOINTS "$DISK"
read -r -p "Type the exact disk path to confirm erasure ($DISK): " CONFIRM
[[ "$CONFIRM" == "$DISK" ]] || { echo "Cancelled."; exit 0; }

HOSTNAME="arch-reaper"
read -r -p "Hostname [arch-reaper]: " HOSTNAME_INPUT
HOSTNAME="${HOSTNAME_INPUT:-$HOSTNAME}"
[[ "$HOSTNAME" =~ ^[a-zA-Z0-9][a-zA-Z0-9-]{0,62}$ ]] || { echo "Invalid hostname." >&2; exit 1; }
TIMEZONE="Asia/Yekaterinburg"
read -r -p "Timezone [Asia/Yekaterinburg]: " TIMEZONE_INPUT
TIMEZONE="${TIMEZONE_INPUT:-$TIMEZONE}"
[[ -e "/usr/share/zoneinfo/$TIMEZONE" ]] || { echo "Unknown timezone: $TIMEZONE" >&2; exit 1; }

read -r -s -p "Set password for user dima: " USER_PASSWORD; echo
read -r -s -p "Repeat password for user dima: " USER_PASSWORD_2; echo
[[ -n "$USER_PASSWORD" && "$USER_PASSWORD" == "$USER_PASSWORD_2" && "$USER_PASSWORD" != *:* ]] || {
  unset USER_PASSWORD USER_PASSWORD_2
  echo "Passwords must match, be non-empty, and must not contain ':'." >&2
  exit 1
}
unset USER_PASSWORD_2

read -r -s -p "Set root password: " ROOT_PASSWORD; echo
read -r -s -p "Repeat root password: " ROOT_PASSWORD_2; echo
[[ -n "$ROOT_PASSWORD" && "$ROOT_PASSWORD" == "$ROOT_PASSWORD_2" && "$ROOT_PASSWORD" != *:* ]] || {
  unset USER_PASSWORD ROOT_PASSWORD ROOT_PASSWORD_2
  echo "Root passwords must match, be non-empty, and must not contain ':'." >&2
  exit 1
}
unset ROOT_PASSWORD_2

select_fastest_mirrors() {
  local tmpdir candidates ranked selected original
  tmpdir="$(mktemp -d)"
  candidates="$tmpdir/candidates"
  ranked="$tmpdir/ranked"
  selected="$tmpdir/selected"
  original="$tmpdir/original-mirrorlist"

  echo
  echo "Fetching the current HTTPS mirror list from the official Arch Linux mirrorlist generator..."
  if ! curl -fsSL --connect-timeout 10 --max-time 30 \
      "https://archlinux.org/mirrorlist/?country=all&protocol=https&ip_version=4&use_mirror_status=on" \
      -o "$tmpdir/mirrorlist"; then
    echo "Could not download the official mirror list." >&2
    rm -rf "$tmpdir"
    return 1
  fi

  sed -nE 's/^[[:space:]]*#?Server[[:space:]]*=[[:space:]]*(https:\/\/[^[:space:]]+).*$/\1/p' \
    "$tmpdir/mirrorlist" | awk '!seen[$0]++' > "$candidates"
  if [[ ! -s "$candidates" ]]; then
    echo "The official mirror list contained no HTTPS servers." >&2
    rm -rf "$tmpdir"
    return 1
  fi

  echo "Testing $(wc -l < "$candidates") HTTPS mirrors in parallel (up to 12 at a time)..."
  xargs -r -P 12 -I '{}' bash -c '
    server="$1"
    test_url="${server//\$repo/core}"
    test_url="${test_url//\$arch/x86_64}"
    metrics="$(curl -LfsS --range 0-262143 --connect-timeout 5 --max-time 15 \
      -o /dev/null -w "%{http_code} %{speed_download}" \
      "$test_url/core.db" 2>/dev/null)" || exit 0
    read -r code speed <<< "$metrics"
    [[ "$code" == "200" || "$code" == "206" ]] || exit 0
    awk -v speed="$speed" -v server="$server" \
      "BEGIN { if (speed > 0) printf \"%.0f\\t%s\\n\", speed, server }"
  ' _ '{}' < "$candidates" > "$ranked"

  if [[ ! -s "$ranked" ]]; then
    echo "No mirror passed the download test. The internal SSD has not been modified." >&2
    rm -rf "$tmpdir"
    return 1
  fi

  sort -nr -k1,1 "$ranked" | cut -f2- | head -n 20 > "$selected"
  echo
  echo "Fastest reachable mirrors (ranked by measured download speed):"
  sed -E 's#^https?://##; s#/$##' "$selected" | head -n 5
  cp /etc/pacman.d/mirrorlist "$original"
  sed 's#^#Server = #' "$selected" > /etc/pacman.d/mirrorlist

  echo
  echo "Verifying the ranked mirror list with pacman database synchronization..."
  if ! pacman -Sy --noconfirm; then
    cp "$original" /etc/pacman.d/mirrorlist
    echo "Pacman could not synchronize using the tested mirrors. The internal SSD has not been modified." >&2
    rm -rf "$tmpdir"
    return 1
  fi

  echo "Mirror selection and pacman synchronization succeeded."
  rm -rf "$tmpdir"
  return 0
}

if ! select_fastest_mirrors; then
  unset USER_PASSWORD ROOT_PASSWORD
  echo "Mirror setup failed. Fix the network connection and rerun the installer; no disk changes were made." >&2
  exit 1
fi

echo
echo "Target disk: $DISK — WILL BE COMPLETELY ERASED"
echo "User: dima | Hostname: $HOSTNAME | Timezone: $TIMEZONE"
echo "Layout: 1 GiB EFI + Btrfs (@, @home, @log, @pkg, @snapshots, @swap)"
read -r -p "Type INSTALL to proceed: " FINAL
[[ "$FINAL" == "INSTALL" ]] || {
  unset USER_PASSWORD ROOT_PASSWORD
  echo "Cancelled. No disk changes were made."; exit 0;
}

if [[ "$DISK" =~ [0-9]$ ]]; then
  EFI_PART="${DISK}p1"; ROOT_PART="${DISK}p2"
else
  EFI_PART="${DISK}1"; ROOT_PART="${DISK}2"
fi

umount -R /mnt 2>/dev/null || true
while read -r part; do
  [[ -n "$part" ]] && umount "$part" 2>/dev/null || true
done < <(lsblk -lnpo NAME "$DISK" | tac)

wipefs -af "$DISK"
sgdisk --zap-all "$DISK"
sgdisk --clear \
  --new=1:0:+1G --typecode=1:ef00 --change-name=1:EFI \
  --new=2:0:0 --typecode=2:8300 --change-name=2:ARCH "$DISK"
partprobe "$DISK"
udevadm settle
sleep 2
[[ -b "$EFI_PART" && -b "$ROOT_PART" ]] || { echo "Partition nodes were not created." >&2; exit 1; }

mkfs.fat -F32 -n EFI "$EFI_PART"
mkfs.btrfs -f -L ARCH "$ROOT_PART"
mount "$ROOT_PART" /mnt
for subvol in @ @home @log @pkg @snapshots @swap; do
  btrfs subvolume create "/mnt/$subvol"
done
umount /mnt

OPTS="noatime,compress=zstd:1,ssd,discard=async,space_cache=v2"
mount -o "$OPTS,subvol=@" "$ROOT_PART" /mnt
mkdir -p /mnt/{boot,home,var/log,var/cache/pacman/pkg,.snapshots,swap}
mount -o "$OPTS,subvol=@home" "$ROOT_PART" /mnt/home
mount -o "$OPTS,subvol=@log" "$ROOT_PART" /mnt/var/log
mount -o "$OPTS,subvol=@pkg" "$ROOT_PART" /mnt/var/cache/pacman/pkg
mount -o "$OPTS,subvol=@snapshots" "$ROOT_PART" /mnt/.snapshots
mount -o "$OPTS,subvol=@swap" "$ROOT_PART" /mnt/swap
mount "$EFI_PART" /mnt/boot

echo "Creating and validating the 8 GiB Btrfs swapfile..."
btrfs filesystem mkswapfile --size 8g --uuid clear /mnt/swap/swapfile
btrfs inspect-internal map-swapfile /mnt/swap/swapfile >/dev/null

CPU_VENDOR="$(awk -F': ' '/vendor_id/ {print $2; exit}' /proc/cpuinfo)"
case "$CPU_VENDOR" in
  AuthenticAMD) MICROCODE=amd-ucode ;;
  GenuineIntel) MICROCODE=intel-ucode ;;
  *) echo "Unsupported/unknown CPU vendor: $CPU_VENDOR" >&2; exit 1 ;;
esac

pacstrap -K /mnt \
  base linux linux-firmware "$MICROCODE" \
  btrfs-progs dosfstools efibootmgr networkmanager iwd sudo vim nano \
  git curl wget man-db man-pages texinfo base-devel \
  mesa vulkan-radeon libva-mesa-driver \
  pipewire pipewire-alsa pipewire-pulse wireplumber \
  bluez bluez-utils power-profiles-daemon zram-generator

genfstab -U /mnt >> /mnt/etc/fstab
printf '/swap/swapfile none swap defaults,pri=10 0 0\n' >> /mnt/etc/fstab

arch-chroot /mnt ln -sf "/usr/share/zoneinfo/$TIMEZONE" /etc/localtime
arch-chroot /mnt hwclock --systohc
printf 'en_US.UTF-8 UTF-8\nru_RU.UTF-8 UTF-8\n' > /mnt/etc/locale.gen
arch-chroot /mnt locale-gen
printf 'LANG=ru_RU.UTF-8\n' > /mnt/etc/locale.conf
printf 'KEYMAP=ru\n' > /mnt/etc/vconsole.conf
printf '%s\n' "$HOSTNAME" > /mnt/etc/hostname
printf '127.0.0.1 localhost\n::1 localhost\n127.0.1.1 %s.localdomain %s\n' "$HOSTNAME" "$HOSTNAME" > /mnt/etc/hosts

arch-chroot /mnt bootctl --esp-path=/boot install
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

arch-chroot /mnt useradd -m -G wheel -s /bin/bash dima
printf 'dima:%s\n' "$USER_PASSWORD" | arch-chroot /mnt chpasswd
unset USER_PASSWORD
printf 'root:%s\n' "$ROOT_PASSWORD" | arch-chroot /mnt chpasswd
unset ROOT_PASSWORD

mkdir -p /mnt/etc/sudoers.d
printf '%%wheel ALL=(ALL:ALL) ALL\n' > /mnt/etc/sudoers.d/10-wheel
chmod 0440 /mnt/etc/sudoers.d/10-wheel
arch-chroot /mnt visudo -cf /etc/sudoers

arch-chroot /mnt systemctl enable NetworkManager bluetooth power-profiles-daemon
cat > /mnt/etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = min(ram / 2, 3072)
compression-algorithm = zstd
swap-priority = 100
EOF

arch-chroot /mnt mkinitcpio -P
sync
umount -R /mnt

echo
echo "Arch Linux base system installed successfully."
echo "Remove the USB drive when the machine restarts."
echo "Rebooting in 10 seconds..."
sleep 10
reboot
