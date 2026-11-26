# User side of the desktop: compositor config + the shell layer chosen in my.desktop.shell.
{
  osConfig,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  desk = osConfig.my.desktop;
  ownShell = desk.shell == "quickshell";
in
{
  imports = [
    ./niri
    ./quickshell
    inputs.dms.homeModules.dank-material-shell
  ];

  config = lib.mkIf desk.enable {
    # DankMaterialShell brings its own bar, launcher, notifications, lock and idle handling.
    programs.dank-material-shell.enable = desk.shell == "dms";

    # With our own shell, these small tools fill the same roles until the shell replaces them.
    services.mako = lib.mkIf ownShell {
      enable = true;
      settings = {
        default-timeout = 6000;
        border-radius = 8;
      };
    };
    programs.fuzzel.enable = ownShell;
    services.polkit-gnome.enable = ownShell; # password prompts for pkexec, mounts, network
    programs.swaylock.enable = ownShell;
    services.swayidle = lib.mkIf ownShell {
      enable = true;
      timeouts = [
        {
          timeout = 600;
          command = "${pkgs.swaylock}/bin/swaylock -f";
        }
      ];
    };

    home.packages = with pkgs; [
      brightnessctl
      playerctl
      grim
      slurp
      cliphist
      swaybg
      pavucontrol
    ];

    home.pointerCursor = {
      enable = true;
      package = pkgs.bibata-cursors;
      name = "Bibata-Modern-Classic";
      size = 24;
      gtk.enable = true;
    };
    gtk = {
      enable = true;
      theme = {
        package = pkgs.adw-gtk3;
        name = "adw-gtk3-dark";
      };
    };
    dconf.settings."org/gnome/desktop/interface".color-scheme = "prefer-dark";
  };
}
