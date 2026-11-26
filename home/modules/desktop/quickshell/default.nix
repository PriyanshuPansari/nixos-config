# Our own Quickshell desktop shell (QML in ./shell). Started by niri (see ../niri/default.nix)
# as `quickshell -c default`. While editing, run `quickshell -p ~/nixos-config/home/modules/desktop/quickshell/shell`
# from a terminal: it hot-reloads on save, no rebuild needed.
{ osConfig, lib, ... }:
let
  desk = osConfig.my.desktop;
in
lib.mkIf (desk.enable && desk.shell == "quickshell") {
  programs.quickshell = {
    enable = true;
    configs.default = ./shell;
    activeConfig = "default";
  };
}
