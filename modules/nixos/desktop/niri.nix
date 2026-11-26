# niri from nixpkgs (26.04 on unstable). The KDL config itself is in home/modules/desktop/niri.
{
  config,
  lib,
  pkgs,
  ...
}:
lib.mkIf (config.my.desktop.enable && config.my.desktop.compositor == "niri") {
  # Provides niri-session, the GNOME portal for screencasting and xwayland-satellite integration.
  programs.niri.enable = true;

  environment.systemPackages = [ pkgs.xwayland-satellite ];
}
