# Boots the system straight from m1n1, without U-Boot or an EFI bootloader.
# Each generation's kernel, initrd and command line go into m1n1/boot.bin on
# the EFI system partition, and the boot.bin it replaces is kept as
# m1n1/boot.bin.prev. The initrd in boot.bin carries boot.initrd.secrets, and
# the device tree the radios' calibration from the EFI system partition, both
# added when boot.bin is written.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardware.m4mini;

  mkBootBin = lib.getExe pkgs.mk-m1n1-boot-bin;
  m1n1Bin = "${pkgs.m1n1-gravity}/lib/m1n1/m1n1.bin";

  installHook = pkgs.writeShellApplication {
    name = "install-m1n1-boot-bin";
    runtimeInputs = with pkgs; [
      coreutils
      diffutils
      dtc
      gnugrep
      gzip
      util-linux
    ];
    text = ''
      system=$1
      esp=${lib.escapeShellArg cfg.espMountPoint}

      if ! mountpoint -q "$esp"; then
        echo "install-m1n1-boot-bin: $esp is not mounted" >&2
        exit 1
      fi

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      # The secrets' sources must exist before they are appended.
      ${cfg.initrdSecretsSetup}

      # append-initrd-secrets adds a second gzip member, and m1n1 may only read
      # the first, so the result is recompressed as one stream.
      cp "$system/initrd" "$tmp/initrd"
      chmod u+w "$tmp/initrd"
      ${config.system.build.initialRamdiskSecretAppender}/bin/append-initrd-secrets "$tmp/initrd"
      gzip -d -c "$tmp/initrd" | gzip -n -c > "$tmp/initrd.gz"

      cp "$system/dtbs/"${lib.escapeShellArg cfg.deviceTree} "$tmp/device-tree.dtb"
      chmod u+w "$tmp/device-tree.dtb"

      # Adds the calibration blob in the single file matching
      # vendorfw/u-boot/brcm/NAME_PREFIX-*-NAME_SUFFIX on the EFI system
      # partition as the property PROPERTY of the radio node the device tree's
      # alias ALIAS names. Gravity's installer saves the M4 radios' factory
      # calibration there from macOS, and Gravity's U-Boot adds the same
      # properties at boot. m1n1 only copies calibration from Apple's device
      # tree.
      add_calibration() {
        local alias=$1 property=$2 name_prefix=$3 name_suffix=$4
        local files bytes node
        shopt -s nullglob
        files=("$esp/vendorfw/u-boot/brcm/$name_prefix-"*"-$name_suffix")
        shopt -u nullglob
        if [ "''${#files[@]}" -ne 1 ]; then
          echo "install-m1n1-boot-bin: found ''${#files[@]} files $name_prefix-*-$name_suffix on $esp, so $alias gets no calibration" >&2
          return 0
        fi
        node=$(fdtget -t s "$tmp/device-tree.dtb" /aliases "$alias")
        # fdtput takes the property's bytes as separate hexadecimal arguments.
        mapfile -t bytes < <(od -An -v -tx1 "''${files[0]}" | tr -s ' ' '\n' | grep -v '^$')
        fdtput -t bx "$tmp/device-tree.dtb" "$node" "$property" "''${bytes[@]}"
      }
      add_calibration wifi0 brcm,cal-blob brcmfmac4388 cal.bin
      add_calibration bluetooth0 brcm,taurus-bf-cal-blob brcmbt4388 bf.bin

      mkdir -p "$esp/m1n1"
      ${mkBootBin} ${m1n1Bin} "$tmp/device-tree.dtb" "$system" "$esp/m1n1/boot.bin.new" "$tmp/initrd.gz"

      if [ -e "$esp/m1n1/boot.bin" ] && cmp -s "$esp/m1n1/boot.bin" "$esp/m1n1/boot.bin.new"; then
        rm "$esp/m1n1/boot.bin.new"
        exit 0
      fi

      if [ -e "$esp/m1n1/boot.bin" ]; then
        mv "$esp/m1n1/boot.bin" "$esp/m1n1/boot.bin.prev"
      fi
      mv "$esp/m1n1/boot.bin.new" "$esp/m1n1/boot.bin"
      sync -f "$esp/m1n1/boot.bin"
    '';
  };

  skipHook = pkgs.writeShellScript "skip-m1n1-boot-bin" ''
    echo "hardware.m4mini.writeBootBin is off, leaving m1n1/boot.bin alone"
  '';
in
{
  options.hardware.m4mini = {
    espMountPoint = lib.mkOption {
      type = lib.types.str;
      default = "/boot";
      description = "The mount point of the EFI system partition.";
    };

    deviceTree = lib.mkOption {
      type = lib.types.str;
      default = "apple/t8132-j773g.dtb";
      description = "The kernel device tree, relative to the kernel's dtbs directory, that goes into boot.bin.";
    };

    writeBootBin = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether installing the bootloader writes m1n1/boot.bin. Off, NixOS
        leaves the EFI system partition alone, as when another system's
        bootloader starts NixOS's kernel.
      '';
    };

    initrdSecretsSetup = lib.mkOption {
      type = lib.types.lines;
      default = "";
      internal = true;
      description = ''
        The shell commands, run as root before boot.bin is written, that
        create missing sources of boot.initrd.secrets.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    boot.loader.external = {
      enable = true;
      installHook = if cfg.writeBootBin then lib.getExe installHook else skipHook;
    };

    boot.loader.supportsInitrdSecrets = cfg.writeBootBin;

    # A boot.bin written before Gravity's installer saved the radios'
    # calibration on the EFI system partition, like the one installing from
    # macOS writes, starts a device tree without it. The bootloader is installed
    # again and the system reboots, once.
    systemd.services.m4mini-complete-boot-bin = lib.mkIf cfg.writeBootBin {
      description = "Add the radios' calibration to boot.bin";
      wantedBy = [ "multi-user.target" ];
      unitConfig.RequiresMountsFor = cfg.espMountPoint;
      serviceConfig.Type = "oneshot";
      script = ''
        esp=${lib.escapeShellArg cfg.espMountPoint}
        attempted=/var/lib/m4mini/calibration-added
        if [ ! -e /proc/device-tree/aliases/wifi0 ]; then
          exit 0
        fi
        node=$(${lib.getExe' pkgs.coreutils "tr"} -d '\0' < /proc/device-tree/aliases/wifi0)
        if [ -e "/proc/device-tree$node/brcm,cal-blob" ] || [ -e "$attempted" ]; then
          exit 0
        fi
        shopt -s nullglob
        files=("$esp/vendorfw/u-boot/brcm/brcmfmac4388-"*"-cal.bin")
        if [ "''${#files[@]}" -eq 0 ]; then
          exit 0
        fi
        mkdir -p "$(dirname "$attempted")"
        touch "$attempted"
        ${lib.getExe installHook} /run/current-system
        systemctl reboot
      '';
    };

    system.build.m1n1BootBin = pkgs.runCommand "m1n1-boot.bin" { } ''
      ${mkBootBin} ${m1n1Bin} ${lib.escapeShellArg cfg.deviceTree} ${config.system.build.toplevel} $out
    '';
  };
}
