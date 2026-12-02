# A generic system on the mini for the checks: the hardware support, the root
# and EFI system partition filesystems, and a user.
{
  hardware.m4mini.enable = true;

  fileSystems = {
    "/" = {
      device = "/dev/disk/by-partlabel/nixos";
      fsType = "ext4";
    };
    # The device is hardware.m4mini.espDevice, the udev link to the EFI system
    # partition named by the device tree.
    "/boot" = {
      device = "/dev/disk/gravity-esp";
      fsType = "vfat";
    };
  };

  users.users.test = {
    isNormalUser = true;
    initialPassword = "test";
  };

  system.stateVersion = "26.11";
}
