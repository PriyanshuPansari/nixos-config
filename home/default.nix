# Home Manager entry for the desktop hosts (vm, legion). hope still uses home/profiles/hope.nix.
{ osConfig, ... }:
{
  imports = [
    ./modules/cli.nix
    ./modules/terminal.nix
    ./modules/browser.nix
    ./modules/editor.nix
    ./modules/ai.nix
    ./modules/desktop
  ];

  home.username = osConfig.my.user;
  home.homeDirectory = "/home/${osConfig.my.user}";
  home.stateVersion = "26.05";
  programs.home-manager.enable = true;
}
