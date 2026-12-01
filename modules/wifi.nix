# Configures brcmfmac for the firmware of the mini's BCM4388 Wi-Fi.
{
  config,
  lib,
  ...
}:

{
  config = lib.mkIf config.hardware.m4mini.enable {
    # The firmware lists p2p among its capabilities, but answers
    # BCME_UNSUPPORTED to the standard Wi-Fi Direct iovars, p2p_disc and
    # p2p_da_override among them. brcmfmac's P2P feature, bit 4 of
    # BRCMF_FEAT_LIST, stays off, so the driver offers no P2P device that
    # could never come up.
    boot.extraModprobeConfig = ''
      options brcmfmac feature_disable=0x10
    '';
  };
}
