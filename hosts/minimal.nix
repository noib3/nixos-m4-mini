# The smallest system to bring up on the mini: a console and SSH login,
# Ethernet, Wi-Fi and Bluetooth, and Nix with flakes for switching to the
# full configuration.
{ pkgs, ... }:

let
  diskLayout = import ./disk-layout.nix;
in
{
  hardware.m4mini.enable = true;

  networking.hostName = "mini";

  boot.initrd.luks.devices = diskLayout.luksDevices;
  fileSystems = diskLayout.fileSystems;

  services.btrfs.autoScrub.enable = true;

  networking.networkmanager.enable = true;
  hardware.bluetooth.enable = true;

  # The Bluetooth keyboard types the LUKS passphrase.
  hardware.m4mini.initrdBluetooth.enable = true;

  # Announces the mini as mini.local on the local network.
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    settings.publish = {
      disable-publishing = false;
      publish-addresses = true;
    };
  };

  services.openssh = {
    enable = true;
    settings.PasswordAuthentication = false;
  };

  users.users.noib3 = {
    isNormalUser = true;
    extraGroups = [
      "networkmanager"
      "wheel"
    ];
    # The password of the first login. Change it with passwd.
    initialPassword = "nixos";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBR0fRHiedXs8UV27LKQjG17SpRJT4taAALl9w5FRhmU noib3@skunk"
    ];
  };

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  environment.systemPackages = with pkgs; [
    git
    iw
    pciutils
    usbutils
  ];

  system.stateVersion = "26.11";
}
