# The installer system, which runs from RAM on the mini. Its m1n1/boot.bin
# holds m1n1, the device tree, the kernel and an initrd with the whole Nix store
# as a squashfs, so it needs nothing but the EFI system partition. At boot, it
# installs the system that installing from macOS put in the system partition.
{
  config,
  lib,
  modulesPath,
  pkgs,
  ...
}:

let
  cfg = config.hardware.m4mini;

  install = pkgs.writeShellApplication {
    name = "install-nixos";
    runtimeInputs = with pkgs; [
      cfg.nameSystemPartition
      config.nix.package
      config.system.build.nixos-install
      coreutils
      gnutar
      systemd
      util-linux
      zstd
    ];
    text = builtins.readFile ./install.sh;
  };
in
{
  imports = [ "${modulesPath}/installer/netboot/netboot.nix" ];

  hardware.m4mini.enable = true;

  # The installer's boot.bin is built once, not written by each activation.
  hardware.m4mini.writeBootBin = false;

  # m1n1 recognizes gzip and xz payloads only.
  boot.initrd.compressor = "gzip";
  netboot.squashfsCompression = "xz -Xdict-size 100%";

  fileSystems.${cfg.espMountPoint} = {
    device = cfg.espDevice;
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  networking.hostName = "nixos-installer";

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # The installer runs on the screen, and a shell takes over when it fails.
  systemd.services.install-nixos = {
    description = "Install NixOS";
    wantedBy = [ "multi-user.target" ];
    after = [ "local-fs.target" ];
    conflicts = [ "getty@tty1.service" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = lib.getExe install;
      StandardInput = "tty-force";
      StandardOutput = "tty";
      StandardError = "tty";
      TTYPath = "/dev/tty1";
      TTYReset = true;
      TTYVHangup = true;
    };
  };

  documentation.enable = false;
  documentation.man.enable = false;
  documentation.nixos.enable = false;

  system.stateVersion = lib.trivial.release;

  # m1n1/boot.bin with the netboot initrd, recompressed as one gzip stream:
  # the netboot initrd is two compressed archives, and m1n1 may only read the
  # first.
  system.build.installerBootBin =
    pkgs.runCommand "installer-boot.bin"
      {
        nativeBuildInputs = [
          pkgs.gzip
          pkgs.mk-m1n1-boot-bin
        ];
      }
      ''
        gzip -d -c ${config.system.build.netbootRamdisk}/initrd | gzip -n -c > initrd.gz
        mk-m1n1-boot-bin ${pkgs.m1n1-gravity}/lib/m1n1/m1n1.bin ${lib.escapeShellArg cfg.deviceTree} \
          ${config.system.build.toplevel} $out initrd.gz
      '';
}
