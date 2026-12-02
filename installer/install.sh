# Installs the system that installing from macOS put in the system partition,
# the one right after the EFI system partition, then reboots into it. The
# partition holds a tar archive of the zstd-compressed exports of the system's
# closure and of its disko format script's, and the seed on the EFI system
# partition names both and the partition's GPT name.

esp=/boot
seed=$esp/nixos-install
work=/nixos-install

fail() {
  echo >&2
  echo "The installation failed: $*" >&2
  echo "A shell follows." >&2
  exec bash --login
}

step() {
  echo
  echo "==> $*"
}

for file in system format-mount partition-name; do
  if [ ! -f "$seed/$file" ]; then
    fail "the EFI system partition has no $seed/$file"
  fi
done
system=$(<"$seed/system")
format_mount=$(<"$seed/format-mount")
name=$(<"$seed/partition-name")

step "Finding the system partition"
esp_partition=$(basename "$(readlink -f /dev/disk/gravity-esp)")
disk=$(basename "$(readlink -f "/sys/class/block/$esp_partition/..")")
esp_end=$(($(<"/sys/class/block/$esp_partition/start") + $(<"/sys/class/block/$esp_partition/size")))
target=
target_start=
for partition in "/sys/class/block/$disk/$disk"*; do
  start=$(<"$partition/start")
  if [ "$start" -ge "$esp_end" ] && { [ -z "$target_start" ] || [ "$start" -lt "$target_start" ]; }; then
    target=$(basename "$partition")
    target_start=$start
  fi
done
if [ -z "$target" ]; then
  fail "no partition follows the EFI system partition $esp_partition"
fi
m4mini-name-system-partition "$name"
if [ "$(readlink -f "/dev/disk/by-partlabel/$name")" != "/dev/$target" ]; then
  fail "/dev/disk/by-partlabel/$name isn't /dev/$target, the partition after the EFI system partition"
fi
echo "/dev/$target, /dev/disk/by-partlabel/$name"

step "Reading the system from /dev/$target"
mkdir -p "$work"
tar -xf "/dev/$target" -C "$work" format-mount.zst system.zst ||
  fail "/dev/$target doesn't hold the system. Install from macOS again."
zstd -d -c "$work/format-mount.zst" | nix-store --import > /dev/null ||
  fail "importing the disko format script failed"

step "Formatting /dev/disk/by-partlabel/$name"
wipefs --all --quiet "/dev/$target"
"$format_mount" || fail "disko failed. Install from macOS again."

step "Installing $system"
zstd -d -c "$work/system.zst" | nix-store --store /mnt --import > /dev/null ||
  fail "importing the system failed. Install from macOS again."
rm "$work/system.zst"
mkdir -p /mnt/boot
mount --bind "$esp" /mnt/boot
# The system's boot.bin replaces the installer's.
mv "$esp/m1n1/boot.bin" "$esp/m1n1/installer.bin"
if ! nixos-install --system "$system" --no-root-passwd --no-channel-copy; then
  mv "$esp/m1n1/installer.bin" "$esp/m1n1/boot.bin"
  fail "nixos-install failed. Install from macOS again."
fi

rm -rf "$esp/m1n1/installer.bin" "$seed"
umount -R /mnt

step "NixOS is installed. Rebooting in 10 seconds."
sleep 10
systemctl reboot
