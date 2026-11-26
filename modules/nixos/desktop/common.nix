# Compositor-independent desktop plumbing: login, portals, fonts, keyring, polkit, graphics.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.desktop;
  session = if cfg.compositor == "niri" then "niri-session" else "uwsm start hyprland-uwsm.desktop";
in
{
  config = lib.mkIf cfg.enable {
    hardware.graphics = {
      enable = true;
      enable32Bit = true;
    };

    # Text login that starts the chosen compositor. Swap for a graphical greeter later.
    services.greetd = {
      enable = true;
      useTextGreeter = true; # keep boot messages from drawing over tuigreet
      settings.default_session = {
        command = "${pkgs.tuigreet}/bin/tuigreet --time --remember --cmd '${session}'";
        user = "greeter";
      };
    };

    xdg.portal = {
      enable = true;
      extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
    };

    security.polkit.enable = true;
    # Without this PAM service the Home Manager swaylock can never unlock (falls back to "other" = deny).
    security.pam.services.swaylock = lib.mkIf (cfg.shell == "quickshell") { };
    services.gnome.gnome-keyring.enable = true;
    security.pam.services.greetd.enableGnomeKeyring = true;
    programs.dconf.enable = true;
    services.udisks2.enable = true;
    services.gvfs.enable = true;

    # Electron/Chromium apps use Wayland directly.
    environment.sessionVariables.NIXOS_OZONE_WL = "1";

    fonts = {
      packages = with pkgs; [
        inter
        noto-fonts
        noto-fonts-color-emoji
        nerd-fonts.jetbrains-mono
        nerd-fonts.symbols-only
      ];
      fontconfig.defaultFonts = {
        sansSerif = [ "Inter" ];
        monospace = [ "JetBrainsMono Nerd Font" ];
        emoji = [ "Noto Color Emoji" ];
      };
    };
  };
}
