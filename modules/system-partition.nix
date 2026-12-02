# Gives the system partition, the one Gravity's installer creates right after
# the EFI system partition, its GPT name. Gravity's installer leaves it
# unnamed, and the initrd names it, so the system can find it as
# /dev/disk/by-partlabel/NAME from its first boot.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardware.m4mini;

  # Names the partition after the EFI system partition $name when it's a Linux
  # filesystem partition with no name. $esp_partuuid_file is the file holding
  # the EFI system partition's PARTUUID.
  nameSystemPartition = ''
    if [ ! -r "$esp_partuuid_file" ]; then
      echo "m4mini: no $esp_partuuid_file, so the system partition keeps its name"
      exit 0
    fi
    esp_link=/dev/disk/by-partuuid/$(tr -d '\0' < "$esp_partuuid_file" | tr '[:upper:]' '[:lower:]')
    for _ in $(seq 100); do
      [ -e "$esp_link" ] && break
      sleep 0.1
    done
    if [ ! -e "$esp_link" ]; then
      echo "m4mini: $esp_link doesn't exist" >&2
      exit 1
    fi

    esp=$(basename "$(readlink -f "$esp_link")")
    disk=$(basename "$(readlink -f "/sys/class/block/$esp/..")")
    esp_end=$(($(cat "/sys/class/block/$esp/start") + $(cat "/sys/class/block/$esp/size")))
    target=
    target_start=
    for partition in "/sys/class/block/$disk/$disk"*; do
      start=$(cat "$partition/start")
      if [ "$start" -ge "$esp_end" ] && { [ -z "$target_start" ] || [ "$start" -lt "$target_start" ]; }; then
        target=$(basename "$partition")
        target_start=$start
      fi
    done
    if [ -z "$target" ]; then
      echo "m4mini: no partition follows the EFI system partition $esp"
      exit 0
    fi

    number=$(cat "/sys/class/block/$target/partition")
    info=$(sgdisk --info="$number" "/dev/$disk")
    if [[ $info != *"Partition GUID code: 0FC63DAF-8483-4772-8E79-3D69D8477DE4 "* ]]; then
      echo "m4mini: /dev/$target isn't a Linux filesystem partition, so it keeps its name"
      exit 0
    fi
    if [[ $info =~ Partition\ name:\ \'([^\']+)\' ]]; then
      exit 0
    fi
    sgdisk --change-name="$number:$name" "/dev/$disk" > /dev/null
    udevadm trigger --action=change --settle "/dev/$target"
    echo "m4mini: named /dev/$target $name"
  '';
in
{
  options.hardware.m4mini = {
    systemPartitionName = lib.mkOption {
      type = lib.types.str;
      default = "nixos";
      description = ''
        The GPT name of the system partition, which the system finds as
        /dev/disk/by-partlabel/NAME.
      '';
    };

    nameSystemPartition = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = ''
        The program giving the system partition the GPT name in its only
        argument.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    hardware.m4mini.nameSystemPartition = pkgs.writeShellApplication {
      name = "m4mini-name-system-partition";
      runtimeInputs = with pkgs; [
        coreutils
        gptfdisk
        systemd
      ];
      text = ''
        name=$1
        esp_partuuid_file=${lib.escapeShellArg cfg.espPartUuidFile}
      ''
      + nameSystemPartition;
    };

    boot.initrd.systemd = {
      extraBin.sgdisk = lib.getExe' pkgs.gptfdisk "sgdisk";

      services.m4mini-name-system-partition = {
        description = "Name the system partition";
        wantedBy = [ "initrd-root-device.target" ];
        before = [
          "initrd-root-device.target"
          "cryptsetup-pre.target"
        ];
        after = [
          "systemd-udevd.service"
          "systemd-udev-trigger.service"
        ];
        unitConfig.DefaultDependencies = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          name=${lib.escapeShellArg cfg.systemPartitionName}
          esp_partuuid_file=${lib.escapeShellArg cfg.espPartUuidFile}
        ''
        + nameSystemPartition;
      };
    };
  };
}
