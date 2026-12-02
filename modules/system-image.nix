# Builds the image of the system partition for installing from macOS, where
# Gravity's installer writes it into the partition, for systems whose one
# disko disk holds btrfs or ext4 directly. The image's filesystem holds the
# system's closure, registered in Nix's database, and grows to fill the
# partition at boot.
{
  config,
  lib,
  options,
  pkgs,
  ...
}:

let
  cfg = config.hardware.m4mini;

  disks = if options ? disko then config.disko.devices.disk else { };
  content = (lib.head (lib.attrValues disks)).content;

  # The filesystem of the image, when the system has one disko disk holding
  # btrfs or ext4 directly.
  filesystem =
    if lib.length (lib.attrNames disks) != 1 then
      null
    else if content.type == "btrfs" then
      "btrfs"
    else if content.type == "filesystem" && content.format == "ext4" then
      "ext4"
    else
      null;

  closure = pkgs.closureInfo { rootPaths = [ config.system.build.toplevel ]; };

  # Moves the root tree's files under each btrfs subvolume's mount point into
  # the subvolume's directory, the subvolumes with the longest mount points
  # first, and what remains into the subvolume mounted at /, if any.
  distributeSubvolumes =
    let
      subvolumes = lib.sort (a: b: lib.stringLength a.mountpoint > lib.stringLength b.mountpoint) (
        lib.mapAttrsToList (name: subvolume: {
          inherit name;
          mountpoint = if subvolume.mountpoint == null then "" else subvolume.mountpoint;
        }) content.subvolumes
      );
      move = subvolume: ''
        mkdir -p "$tree"/${lib.escapeShellArg subvolume.name}
        ${lib.optionalString (subvolume.mountpoint != "") ''
          source="$root"${lib.escapeShellArg subvolume.mountpoint}
          mkdir -p "$source"
          find "$source" -mindepth 1 -maxdepth 1 -exec mv -t "$tree"/${lib.escapeShellArg subvolume.name} {} +
        ''}
      '';
    in
    lib.concatMapStrings move subvolumes
    + lib.optionalString (content.mountpoint or null != null) ''
      find "$root" -mindepth 1 -maxdepth 1 -exec mv -t "$tree" {} +
    '';

  makeFilesystem =
    if filesystem == "btrfs" then
      ''
        tree=$PWD/tree
        mkdir "$tree"
        ${distributeSubvolumes}
        truncate -s "$size" "$out"
        mkfs.btrfs --rootdir "$tree" --shrink \
          ${
            lib.concatMapStringsSep " " (name: "--subvol ${lib.escapeShellArg name}") (
              lib.attrNames content.subvolumes
            )
          } \
          ${lib.escapeShellArgs content.extraArgs} "$out"
      ''
    else
      ''
        truncate -s "$size" "$out"
        mkfs.ext4 -d "$root" ${lib.escapeShellArgs content.extraArgs} "$out"
        e2fsck -fy "$out"
        resize2fs -M "$out"
        blocks=$(dumpe2fs -h "$out" | sed -n 's/^Block count: *//p')
        block_size=$(dumpe2fs -h "$out" | sed -n 's/^Block size: *//p')
        truncate -s $((blocks * block_size)) "$out"
      '';
in
{
  config = lib.mkIf cfg.enable {
    system.build.m4miniSystemImage =
      if filesystem == null then
        throw "The system partition's image needs one disko disk holding btrfs or ext4 directly."
      else
        pkgs.runCommand "m4mini-system-partition.img"
          {
            nativeBuildInputs = with pkgs; [
              btrfs-progs
              config.nix.package
              e2fsprogs
              fakeroot
            ];
          }
          ''
            export HOME=$TMPDIR
            export root=$PWD/root
            mkdir -p "$root/nix/store" "$root/nix/var/nix/profiles" "$root/etc"
            xargs -r cp -a -t "$root/nix/store" < ${closure}/store-paths

            export NIX_STATE_DIR=$root/nix/var/nix
            nix-store --load-db --option build-users-group "" < ${closure}/registration
            ln -s ${config.system.build.toplevel} "$root/nix/var/nix/profiles/system-1-link"
            ln -s system-1-link "$root/nix/var/nix/profiles/system"
            touch "$root/etc/NIXOS"

            # The filesystem gets room for its metadata, then shrinks to fit.
            export size=$(($(du -sb "$root" | cut -f1) * 3 / 2 + 512 * 1024 * 1024))
            fakeroot sh -c ${lib.escapeShellArg ''
              set -e
              chown -R 0:0 "$root"
              ${makeFilesystem}
            ''}
          '';

    # An image installed by Gravity's installer is smaller than its partition.
    fileSystems = lib.mkIf (filesystem == "ext4") {
      ${content.mountpoint}.autoResize = true;
    };
    systemd.services.m4mini-grow-system-filesystem = lib.mkIf (filesystem == "btrfs") {
      description = "Grow the system partition's btrfs filesystem to the partition";
      wantedBy = [ "multi-user.target" ];
      serviceConfig.Type = "oneshot";
      script = ''
        ${lib.getExe' pkgs.btrfs-progs "btrfs"} filesystem resize max /nix/store
      '';
    };
  };
}
