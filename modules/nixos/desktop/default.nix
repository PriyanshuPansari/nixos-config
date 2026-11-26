# Desktop switches. Everything that is not the compositor lives in common.nix, so switching
# compositor is one option: my.desktop.compositor = "hyprland".
{ lib, ... }:
{
  imports = [
    ./common.nix
    ./niri.nix
    ./hyprland.nix
  ];

  options.my.desktop = {
    enable = lib.mkEnableOption "the graphical desktop";

    compositor = lib.mkOption {
      type = lib.types.enum [
        "niri"
        "hyprland"
      ];
      default = "niri";
    };

    shell = lib.mkOption {
      type = lib.types.enum [
        "quickshell" # our own shell: home/modules/desktop/quickshell
        "dms" # DankMaterialShell, a complete Quickshell desktop to start from
      ];
      default = "quickshell";
      description = "Bar, notifications, launcher and widgets layer.";
    };
  };
}
