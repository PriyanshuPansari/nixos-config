# Hyprland as the alternative compositor. Its config (Lua since 0.55) would go in
# home/modules/desktop/hyprland.nix; only the system side is wired up so far.
{
  config,
  lib,
  ...
}:
lib.mkIf (config.my.desktop.enable && config.my.desktop.compositor == "hyprland") {
  programs.hyprland = {
    enable = true;
    withUWSM = true;
  };
}
