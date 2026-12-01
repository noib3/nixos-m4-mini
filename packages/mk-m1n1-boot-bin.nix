# Writes the stage-2 boot object m1n1 loads from m1n1/boot.bin on the EFI
# system partition. The file is m1n1 followed by its payloads: the device tree,
# the gzipped kernel, the gzipped initrd, and a `chosen.bootargs=` line m1n1
# copies into the device tree's /chosen node as the kernel command line. The
# initrd is the system's, or the optional INITRD argument, which must be a single
# gzip stream. DEVICE_TREE is a path relative to SYSTEM's dtbs directory, or an
# absolute path.
{
  writeShellApplication,
  coreutils,
  gzip,
}:

writeShellApplication {
  name = "mk-m1n1-boot-bin";
  runtimeInputs = [
    coreutils
    gzip
  ];
  text = ''
    if [ "$#" -ne 4 ] && [ "$#" -ne 5 ]; then
      echo "usage: mk-m1n1-boot-bin M1N1_BIN DEVICE_TREE SYSTEM OUT [INITRD]" >&2
      exit 2
    fi

    m1n1=$1
    dtb=$2
    system=$3
    out=$4
    initrd=''${5:-$system/initrd}

    case "$dtb" in
      /*) ;;
      *) dtb=$system/dtbs/$dtb ;;
    esac

    if [ ! -f "$dtb" ]; then
      echo "mk-m1n1-boot-bin: there is no device tree $dtb" >&2
      exit 1
    fi

    # m1n1 recognizes gzip and xz payloads only.
    if [ "$(head -c 2 "$initrd" | od -An -tx1 | tr -d ' ')" != "1f8b" ]; then
      echo "mk-m1n1-boot-bin: $initrd is not gzip-compressed" >&2
      exit 1
    fi

    bootargs="init=$system/init $(cat "$system/kernel-params")"

    # m1n1 ignores a variable whose value is longer than 1024 bytes.
    if [ "''${#bootargs}" -gt 1024 ]; then
      echo "mk-m1n1-boot-bin: the kernel command line is longer than m1n1's 1024-byte limit" >&2
      exit 1
    fi

    {
      cat "$m1n1"
      cat "$dtb"
      gzip -n -c "$system/kernel"
      cat "$initrd"
      printf 'chosen.bootargs=%s\n' "$bootargs"
    } > "$out"
  '';
}
