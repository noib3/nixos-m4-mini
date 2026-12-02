{
  lib,
  buildLinux,
  runCommand,
  writeText,
  gravity-linux,
  gravity-packages,
  # The buildLinux arguments NixOS and callers override: kernelPatches, applied
  # after Gravity's and this package's patches, structuredExtraConfig, applied
  # after this package's options, and others like features and randstructSeed.
  ...
}@args:

let
  version = "7.3.0";

  # The structured config of a Kconfig fragment's `CONFIG_NAME=value` lines.
  # Options a fragment turns off may be invisible in the final configuration,
  # so they are optional.
  readFragment =
    file:
    lib.listToAttrs (
      lib.concatMap (
        line:
        let
          match = builtins.match "CONFIG_([A-Za-z0-9_]+)=(.*)" line;
          name = lib.elemAt match 0;
          value = lib.elemAt match 1;
        in
        lib.optional (match != null) (
          lib.nameValuePair name (
            if value == "y" then
              lib.kernel.yes
            else if value == "m" then
              lib.kernel.module
            else if value == "n" then
              lib.kernel.option lib.kernel.no
            else
              lib.kernel.freeform (lib.removePrefix "\"" (lib.removeSuffix "\"" value))
          )
        )
      ) (lib.splitString "\n" (builtins.readFile file))
    );

  # Gravity's fragments for its 16K AArch64 kernel, in the order Gravity's
  # packaging applies them. Each fragment's options replace the previous ones'.
  gravityFragments = map (name: "${gravity-packages}/kernel/${name}") [
    "gravity-aarch64.config"
    "gravity.config"
    "gravity-trim.config"
  ];

  gravityConfig = lib.foldl' (config: file: config // readFragment file) { } gravityFragments;

  # The Apple platform options Fedora's 16K AArch64 configuration sets, and
  # Gravity's fragments take as given.
  fedoraAppleConfig = with lib.kernel; {
    ARM64_16K_PAGES = yes;
    ARCH_APPLE = yes;
    APPLE_AIC = yes;
    APPLE_M1_CPU_PMU = yes;
    APPLE_PMGR_PWRSTATE = yes;
    APPLE_TUNABLE = yes;
    PCIE_APPLE = yes;
    RUST_APPLE_RTKIT = yes;
    SPMI = yes;
    DRM_SIMPLEDRM = yes;
    SYSFB_SIMPLEFB = yes;
    BRCMFMAC = module;
    BRCMFMAC_PCIE = yes;
    BT_HCIBCM4377 = module;
    NVMEM_APPLE_EFUSES = module;
    POWER_RESET_MACSMC = module;
    SPI_APPLE = module;
    TYPEC_TPS6598X = module;
  };

  # The generic subsystems that drivers Gravity's fragments build in depend on.
  # Fedora's configuration builds them in, and nixpkgs' common configuration
  # makes them modules.
  builtinSubsystemConfig = with lib.kernel; {
    BACKLIGHT_CLASS_DEVICE = yes;
    HID = yes;
    I2C = yes;
    LEDS_CLASS = yes;
    # The power switch of PCIe port 0, which the Wi-Fi and Bluetooth chip is
    # on, is a regulator-fixed in the device tree.
    REGULATOR_FIXED_VOLTAGE = yes;
    USB4 = yes;
    USB_XHCI_HCD = yes;
  };

  # The Kconfig defaults that arm64's defconfig changes and Fedora's
  # configuration keeps.
  kconfigDefaultConfig = with lib.kernel; {
    # arm64's defconfig picks SHMBRIDGE, the mode in which the qcom_scm and
    # qcom_tzmem modules depend on each other, and depmod rejects the cycle.
    QCOM_TZMEM_MODE_GENERIC = yes;

    BT_LE = yes;
    CORE_DUMP_DEFAULT_ELF_HEADERS = yes;
    DVB_NET = yes;
    SCSI_PROC_FS = yes;
    NET_VENDOR_ADI = yes;
    NET_VENDOR_AGERE = yes;
    NET_VENDOR_AQUANTIA = yes;
    NET_VENDOR_ARC = yes;
    NET_VENDOR_ASIX = yes;
    NET_VENDOR_DAVICOM = yes;
    NET_VENDOR_DLINK = yes;
    NET_VENDOR_ENGLEDER = yes;
    NET_VENDOR_FUNGIBLE = yes;
    NET_VENDOR_GOOGLE = yes;
    NET_VENDOR_LITEX = yes;
    NET_VENDOR_META = yes;
    NET_VENDOR_MICREL = yes;
    NET_VENDOR_MICROCHIP = yes;
    NET_VENDOR_MICROSOFT = yes;
    NET_VENDOR_MYRI = yes;
    NET_VENDOR_NATSEMI = yes;
    NET_VENDOR_NETRONOME = yes;
    NET_VENDOR_NVIDIA = yes;
    NET_VENDOR_OKI = yes;
    NET_VENDOR_QLOGIC = yes;
    NET_VENDOR_RDC = yes;
    NET_VENDOR_ROCKER = yes;
    NET_VENDOR_SILAN = yes;
    NET_VENDOR_SIS = yes;
    NET_VENDOR_TEHUTI = yes;
    NET_VENDOR_VERTEXCOM = yes;
    NET_VENDOR_VIA = yes;
    NET_VENDOR_WANGXUN = yes;
  };

  # The options nixpkgs' common configuration sets for features this
  # configuration leaves out.
  excludedFeatureConfig = with lib.kernel; {
    # gravity.config turns off COMPAT, the 32-bit userspace support these
    # options are part of.
    ARMV8_DEPRECATED = option no;
    COMPAT_ALIGNMENT_FIXUPS = option no;
    CP15_BARRIER_EMULATION = option no;

    # gravity-trim.config leaves out the GPU drivers and SoC families these
    # options belong to.
    DRM_AMDGPU_CIK = option no;
    DRM_AMDGPU_SI = option no;
    DRM_AMDGPU_USERPTR = option no;
    DRM_AMD_ACP = option no;
    DRM_AMD_DC_FP = option no;
    DRM_AMD_DC_SI = option no;
    DRM_AMD_ISP = option no;
    DRM_AMD_SECURE_DISPLAY = option no;
    DRM_NOUVEAU_SVM = option no;
    DRM_VC4_HDMI_CEC = option no;
    FSL_MC_UAPI_SUPPORT = option no;
    HSA_AMD = option no;
    HSA_AMD_P2P = option no;
    ROCKCHIP_DW_HDMI_QP = option no;
    ROCKCHIP_DW_MIPI_DSI2 = option no;
    SUN8I_DE2_CCU = option no;
    USB_XHCI_TEGRA = option no;

    # KERNEL_ZSTD compresses the EFI_ZBOOT image, and NET_SCH_BPF and
    # SCHED_CLASS_EXT need DEBUG_INFO_BTF. nixConfig turns off both.
    KERNEL_ZSTD = option no;
    NET_SCH_BPF = option no;
    SCHED_CLASS_EXT = option no;
  };

  # The options that differ from nixpkgs' common configuration for reasons of
  # this kernel's build or boot.
  nixConfig = with lib.kernel; {
    # The choice of zram's default compressor is gravity.config's LZ4, and
    # nixpkgs' common configuration picks ZSTD.
    ZRAM_DEF_COMP_ZSTD = option no;

    # Debug info and BTF make the build several times slower and need pahole.
    DEBUG_INFO = option no;
    DEBUG_INFO_NONE = yes;
    DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT = option no;
    DEBUG_INFO_BTF = option no;
    DEBUG_INFO_BTF_MODULES = option no;

    # Gravity builds without GCC plugins, and nixpkgs' GCC would enable them.
    GCC_PLUGINS = no;

    # m1n1 and QEMU start the plain Image, and Nix builds only that target.
    # COMPRESSED_INSTALL makes the kernel's install target copy the compressed
    # image instead, and EFI_ZBOOT makes that image the EFI application
    # vmlinuz.efi. m1n1 has no use for an EFI application.
    COMPRESSED_INSTALL = option no;
    EFI_ZBOOT = no;

    # UBSAN makes GCC record each checked source file's path as the compiler
    # received it, and no prefix-map option remaps that record. Nix builds out
    # of tree with the source in the dev output, so the Image would refer to
    # dev, and dev refers to the Image's output.
    UBSAN = option no;
  };

  # The Kconfig fragment m4mini.config, merged into arm64's defconfig as the
  # base configuration nixpkgs' answers refine: Fedora's Apple platform options
  # and built-in subsystems, then Gravity's fragments. Kconfig asks some
  # built-in Apple drivers, like NVME_APPLE, before the options they depend on,
  # so those options must be set before the questions start.
  baseFragment = writeText "m4mini.config" (
    lib.concatStrings (
      lib.mapAttrsToList (name: value: "CONFIG_${name}=${value.tristate}\n") (
        fedoraAppleConfig // builtinSubsystemConfig
      )
    )
    + lib.concatMapStrings builtins.readFile gravityFragments
  );

  # The patch adding baseFragment to the kernel tree as
  # arch/arm64/configs/m4mini.config, where `make m4mini.config` finds it.
  baseFragmentPatch = {
    name = "m4mini-config";
    patch = runCommand "m4mini-config.patch" { } ''
      mkdir -p a b/arch/arm64/configs
      cp ${baseFragment} b/arch/arm64/configs/m4mini.config
      diff -Nru a b > $out || [ $? -eq 1 ]
    '';
  };

  # Gravity's packaging patches, applied after its kernel tree as Gravity's
  # kernel.spec does.
  gravityPatches = lib.pipe (builtins.readDir "${gravity-packages}/kernel") [
    (lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".patch" name))
    lib.attrNames
    (lib.sort lib.lessThan)
    (map (name: {
      inherit name;
      patch = "${gravity-packages}/kernel/${name}";
    }))
  ];

  # Fixes for Apple's Wi-Fi firmware in brcmfmac, applied after Gravity's
  # patches. The first two are backports of patches for mainline Linux, and
  # the third, for Asahi's code, needs the second.
  brcmfmacPatches =
    map
      (name: {
        inherit name;
        patch = ./patches/${name}.patch;
      })
      [
        "brcmfmac-verify-p2p-support"
        "brcmfmac-join-pref-rssi-delta"
        "brcmfmac-join-pref-rssi-delta-bw40"
      ];

  # Fixes for the display engines, applied after Gravity's patches. The first
  # is for Gravity's M4 device tree, and the second for Asahi's DCP driver as
  # Gravity carries it.
  displayPatches =
    map
      (name: {
        inherit name;
        patch = ./patches/${name}.patch;
      })
      [
        "t8132-external-display-darts-in-cpu-domains"
        "afk-drop-messages-for-shut-down-endpoints"
      ];
in
buildLinux (
  removeAttrs args [
    "lib"
    "buildLinux"
    "runCommand"
    "writeText"
    "gravity-linux"
    "gravity-packages"
  ]
  // {
    pname = "linux-gravity";
    inherit version;
    modDirVersion = version;
    src = gravity-linux;

    defconfig = "defconfig m4mini.config";

    # Fedora, and so Gravity, builds drivers as modules unless a fragment
    # builds them in. nixpkgs builds them in on AArch64 by default.
    preferBuiltin = false;

    # Gravity's fragments override nixpkgs' common configuration.
    structuredExtraConfig = lib.mapAttrs (_: lib.mkForce) (
      fedoraAppleConfig
      // builtinSubsystemConfig
      // kconfigDefaultConfig
      // gravityConfig
      // excludedFeatureConfig
      // nixConfig
      // args.structuredExtraConfig or { }
    );

    kernelPatches = [
      baseFragmentPatch
    ]
    ++ gravityPatches
    ++ brcmfmacPatches
    ++ displayPatches
    ++ args.kernelPatches or [ ];
    extraMeta = {
      branch = lib.versions.majorMinor version;
      description = "Gravity Linux's kernel for the Apple M4 Mac mini";
      platforms = [ "aarch64-linux" ];
    };
  }
)
