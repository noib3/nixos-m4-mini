# Installs NixOS on the M4 Mac mini from its macOS: builds the system FLAKE#HOST,
# then runs Gravity's installer, which sets up the Apple boot chain and writes
# the system partition. A system on btrfs or ext4 boots from an image of its
# filesystem. Any other system, like one on LUKS, is installed at the next boot
# by the installer in m1n1/boot.bin, from its closure in the system partition.

fail() {
  echo "install: $*" >&2
  exit 1
}

if [ "$#" -ne 1 ]; then
  echo "usage: install FLAKE#HOST" >&2
  exit 2
fi
flake=$1
ref=${flake%#*}
host=${flake##*#}
if [ "$ref" = "$flake" ] || [ -z "$host" ]; then
  fail "$flake isn't FLAKE#HOST"
fi
config="$ref#nixosConfigurations.\"$host\".config"

if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
  fail "the installer runs on the M4 Mac mini's macOS"
fi

echo "Checking $flake..."

if [ "$(nix eval "$config.hardware.m4mini.enable")" != true ]; then
  fail "$flake doesn't set hardware.m4mini.enable"
fi

name=$(nix eval --raw "$config.hardware.m4mini.systemPartitionName")
disks=$(nix eval --json "$config.disko.devices.disk" \
  --apply 'builtins.mapAttrs (_: disk: { inherit (disk) device; inherit (disk.content) type; format = disk.content.format or null; })') ||
  fail "$flake has no disko devices. Its system partition is a disko disk."
if [ "$(jq 'length' <<< "$disks")" -ne 1 ]; then
  fail "$flake has $(jq 'length' <<< "$disks") disko disks, not one for its system partition"
fi
device=$(jq --raw-output 'to_entries[0].value.device' <<< "$disks")
if [ "$device" != "/dev/disk/by-partlabel/$name" ]; then
  fail "the disko disk of $flake is $device, not /dev/disk/by-partlabel/$name, after hardware.m4mini.systemPartitionName"
fi
type=$(jq --raw-output 'to_entries[0].value.type' <<< "$disks")
format=$(jq --raw-output 'to_entries[0].value.format' <<< "$disks")
if [ "$type" = gpt ]; then
  fail "the disko disk of $flake has a partition table, but it's a partition of a disk macOS shares"
fi
if [ "$type" = btrfs ] || { [ "$type" = filesystem ] && [ "$format" = ext4 ]; }; then
  method=image
else
  method=installer
fi

echo "Building $flake..."

system=$(nix build --no-link --print-out-paths "$config.system.build.toplevel")

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
package=$tmp/package
mkdir -p "$package/esp/m1n1" "$tmp/repo/os"
cp "$icon" "$package/nixos.icns"

if [ "$method" = image ]; then
  image=$(nix build --no-link --print-out-paths "$config.system.build.m4miniSystemImage")
  boot_bin=$(nix build --no-link --print-out-paths "$config.system.build.m1n1BootBin")
  ln -s "$image" "$package/system.img"
  cp "$boot_bin" "$package/esp/m1n1/boot.bin"
else
  format_mount=$(nix build --no-link --print-out-paths "$config.system.build.formatMount")
  echo "Packing the system's closure..."
  mkdir "$tmp/archive"
  # shellcheck disable=SC2046
  nix-store --export $(nix-store --query --requisites "$format_mount") | zstd -T0 -q > "$tmp/archive/format-mount.zst"
  # shellcheck disable=SC2046
  nix-store --export $(nix-store --query --requisites "$system") | zstd -T0 -q > "$tmp/archive/system.zst"
  tar -cf "$package/system.img" -C "$tmp/archive" format-mount.zst system.zst
  rm -r "$tmp/archive"
  cp "$installer_boot_bin" "$package/esp/m1n1/boot.bin"
  seed=$package/esp/nixos-install
  mkdir "$seed"
  printf '%s\n' "$system" > "$seed/system"
  printf '%s\n' "$format_mount" > "$seed/format-mount"
  printf '%s\n' "$name" > "$seed/partition-name"
fi

# Gravity's installer writes images whose size is a multiple of 4 KiB, into a
# partition at least 16 GiB large.
image_size=$(stat -L -c %s "$package/system.img")
if [ $((image_size % 4096)) -ne 0 ]; then
  if [ -L "$package/system.img" ]; then
    cp --remove-destination "$(readlink "$package/system.img")" "$package/system.img"
    chmod u+w "$package/system.img"
  fi
  truncate -s $((image_size + 4096 - image_size % 4096)) "$package/system.img"
  image_size=$(stat -c %s "$package/system.img")
fi
partition_size=$((16 * 1024 * 1024 * 1024))
if [ "$image_size" -gt "$partition_size" ]; then
  mib=$((1024 * 1024))
  partition_size=$((image_size + (mib - image_size % mib) % mib))
fi
jq --arg size "${partition_size}B" \
  '.os_list[0].partitions[1] += { size: $size, image: "system.img" }' \
  "$installer_data" > "$tmp/installer_data.json"

(cd "$package" && zip -q -0 -r "$tmp/repo/os/nixos.zip" .)
rm -rf "$package"

mkdir "$tmp/installer"
tar -xzf "$gravity_installer" -C "$tmp/installer"
mv "$tmp/installer_data.json" "$tmp/installer/installer_data.json"

echo
echo "Gravity's installer sets up the boot chain and writes the system partition."
if [ "$method" = image ]; then
  echo "After it finishes, the mini boots $flake, and reboots once to add the"
  echo "radios' calibration to its boot.bin."
else
  echo "After it finishes, the mini boots an installer that installs $flake into"
  echo "the system partition, then reboots into it."
  if [ "$(nix eval "$config.boot.initrd.luks.devices" --apply 'devices: devices != { }')" = true ]; then
    echo "The configuration has LUKS, so the installer asks for the passphrase on"
    echo "the mini's screen."
  fi
fi
echo

sudo -E REPO_BASE="$tmp/repo" caffeinate -dis "$tmp/installer/install.sh"
