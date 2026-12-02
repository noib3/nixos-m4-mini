# Boots the test system's kernel and initrd in QEMU, directly as m1n1 does, and
# checks that it reaches multi-user.target on Gravity's kernel.
{
  testers,
  self,
}:

testers.runNixOSTest {
  name = "vm-boots";

  node.pkgsReadOnly = false;

  nodes.machine = {
    imports = [
      self.nixosModules.default
      ./test-system.nix
    ];

    # The test VM has no EFI system partition, and qemu-vm.nix replaces the
    # test system's filesystems with a plain disk image.
    hardware.m4mini = {
      writeBootBin = false;
      loadVendorFirmware = false;
    };
  };

  testScript = ''
    machine.wait_for_unit("multi-user.target")
    machine.succeed("uname -r | grep -x 7.3.0")
    machine.succeed("grep -w idle=nop /proc/cmdline")
    machine.succeed("getconf PAGESIZE >&2")
  '';
}
