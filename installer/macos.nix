# The program that installs NixOS from the M4 Mac mini's macOS. It runs
# Gravity's installer with an installer data file offering NixOS, whose package
# holds the system partition's image and the EFI system partition's files.
{
  lib,
  fetchurl,
  runCommand,
  writeShellApplication,
  writeText,
  coreutils,
  gnutar,
  jq,
  libicns,
  nixos-icons,
  zip,
  zstd,
  installerBootBin,
}:

let
  # Gravity's installer, with the m1n1 stage 1 it installs.
  gravityInstaller = fetchurl {
    url = "https://cdn.gravitylinux.org/installer/installer-gravity-20261111-f54140ea4957-stage1-950e6b7-4838f2c0.tar.gz";
    hash = "sha256-/8e6WaD3bvzAroQUo6grJqZByX5XdoJOPMXMK47w4L0=";
  };

  # The icon of the NixOS volume in the boot picker.
  icon = runCommand "nixos.icns" { nativeBuildInputs = [ libicns ]; } ''
    pngs=()
    for size in 16 32 128 256 512; do
      png=${nixos-icons}/share/icons/hicolor/''${size}x''${size}/apps/nix-snowflake.png
      if [ -e "$png" ]; then
        pngs+=("$png")
      fi
    done
    png2icns "$out" "''${pngs[@]}"
  '';

  # The OS list of Gravity's installer, with NixOS as its only entry: an EFI
  # system partition with the firmware and the package's esp directory, and the
  # system partition after it, whose size and image the installer sets.
  # supported_fw is Gravity Linux's.
  installerData = writeText "installer_data.json" (
    builtins.toJSON {
      os_list = [
        {
          name = "NixOS";
          default_os_name = "NixOS";
          boot_object = "m1n1.bin";
          next_object = "m1n1/boot.bin";
          package = "nixos.zip";
          icon = "nixos.icns";
          supported_fw = [ "26.6.2" ];
          partitions = [
            {
              name = "EFI";
              type = "EFI";
              size = "524288000B";
              format = "fat";
              copy_firmware = true;
              copy_installer_data = true;
              source = "esp";
            }
            {
              name = "NixOS";
              type = "Linux";
              expand = true;
            }
          ];
        }
      ];
    }
  );
in
writeShellApplication {
  name = "install";
  runtimeInputs = [
    coreutils
    gnutar
    jq
    zip
    zstd
  ];
  text = ''
    gravity_installer=${gravityInstaller}
    installer_data=${installerData}
    installer_boot_bin=${installerBootBin}
    icon=${icon}

  ''
  + builtins.readFile ./macos.sh;
  meta.platforms = lib.platforms.darwin;
}
