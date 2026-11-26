# NVIDIA hybrid graphics (Intel iGPU + RTX 50 dGPU) for the Legion.
# The desktop renders on the iGPU; the dGPU sleeps (RTD3) until `nvidia-offload <app>`.
{
  config,
  lib,
  ...
}:
let
  cfg = config.my.hardware.nvidiaPrime;
in
{
  options.my.hardware.nvidiaPrime = {
    enable = lib.mkEnableOption "NVIDIA PRIME offload";
    # Fill from `lspci -D | grep -E 'VGA|3D'`, written as PCI:bus:device:function in decimal.
    intelBusId = lib.mkOption {
      type = lib.types.str;
      example = "PCI:0:2:0";
    };
    nvidiaBusId = lib.mkOption {
      type = lib.types.str;
      example = "PCI:1:0:0";
    };
  };

  config = lib.mkIf cfg.enable {
    services.xserver.videoDrivers = [
      "modesetting"
      "nvidia"
    ];
    hardware.nvidia = {
      open = true; # RTX 50 (Blackwell) only works with the open kernel modules
      modesetting.enable = true;
      powerManagement = {
        enable = true;
        finegrained = true;
      };
      prime = {
        offload = {
          enable = true;
          enableOffloadCmd = true;
        };
        inherit (cfg) intelBusId nvidiaBusId;
      };
    };
  };
}
