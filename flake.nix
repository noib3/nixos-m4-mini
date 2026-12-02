{
  description = "NixOS on the M4 Mac mini (J773g), on Gravity Linux's kernel and boot chain";

  nixConfig = {
    extra-substituters = [ "https://cache.sub60.dev/noib3/nixos-m4-mini" ];
    extra-trusted-public-keys = [
      "cache.sub60.dev/noib3/nixos-m4-mini-1:cwbk93XcvkO5fZesuTLLpMzDMiPj5vHfukFS3EkwLtE="
    ];
  };

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # The three Gravity pins move together. The `gravity-pins` check fails when
    # the kernel or bootloader pin differs from gravity-packages' sources.json.
    gravity-packages = {
      url = "github:GravityLinux/packages/2664badde5808d75644964d00d3b8ebc22abdba4";
      flake = false;
    };
    gravity-linux = {
      url = "github:GravityLinux/linux/c7e7b86aed0c4c052851e5c3b2c02088c0602f02";
      flake = false;
    };
    gravity-bootloader = {
      url = "github:GravityLinux/bootloader/f5f5d4520587b6b8e2d8eb4d866baae129f47765";
      flake = false;
    };
  };

  outputs =
    { self, nixpkgs, ... }@inputs:
    let
      inherit (nixpkgs) lib;

      linuxSystem = "aarch64-linux";
      darwinSystem = "aarch64-darwin";

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ self.overlays.default ];
        };

      linuxPkgs = pkgsFor linuxSystem;
      darwinPkgs = pkgsFor darwinSystem;

      testSystem = lib.nixosSystem {
        modules = [
          self.nixosModules.default
          ./checks/test-system.nix
          { nixpkgs.hostPlatform = linuxSystem; }
        ];
      };

      installerSystem = lib.nixosSystem {
        modules = [
          self.nixosModules.default
          ./installer/system.nix
          { nixpkgs.hostPlatform = linuxSystem; }
        ];
      };
    in
    {
      overlays.default = final: _prev: {
        linux-gravity = final.callPackage ./packages/linux-gravity {
          inherit (inputs) gravity-linux gravity-packages;
        };
        linuxPackages-gravity = final.linuxPackagesFor final.linux-gravity;
        m1n1-gravity = final.callPackage ./packages/m1n1-gravity.nix {
          src = inputs.gravity-bootloader;
        };
        mk-m1n1-boot-bin = final.callPackage ./packages/mk-m1n1-boot-bin.nix { };
      };

      nixosModules.default = import ./modules { overlay = self.overlays.default; };

      packages.${linuxSystem} = {
        inherit (linuxPkgs) linux-gravity m1n1-gravity;
        installer-boot-bin = installerSystem.config.system.build.installerBootBin;
      };

      packages.${darwinSystem} = {
        install = darwinPkgs.callPackage ./installer/macos.nix {
          installerBootBin = self.packages.${linuxSystem}.installer-boot-bin;
        };
      };

      apps.${darwinSystem}.install = {
        type = "app";
        program = lib.getExe self.packages.${darwinSystem}.install;
      };

      checks.${linuxSystem} = {
        gravity-pins = linuxPkgs.callPackage ./checks/gravity-pins.nix { inherit inputs; };
        boot-bin-layout = linuxPkgs.callPackage ./checks/boot-bin-layout.nix {
          system = testSystem.config.system.build.toplevel;
          bootBin = testSystem.config.system.build.m1n1BootBin;
          m1n1 = linuxPkgs.m1n1-gravity;
        };
        vm-boots = linuxPkgs.callPackage ./checks/vm-boots.nix { inherit self; };
        vm-luks = linuxPkgs.callPackage ./checks/vm-luks.nix { inherit self; };
      };

      formatter.${darwinSystem} = darwinPkgs.nixfmt;
    };
}
