# kitty is the main terminal: it can be scripted over a socket and its quick-access
# kitten is a layer-shell drop-down, which the AI side panel (ai.nix) is built on.
# ghostty stays installed for comparison.
{ pkgs, ... }:
{
  programs.kitty = {
    enable = true;
    font = {
      name = "JetBrainsMono Nerd Font";
      size = 11;
    };
    settings = {
      allow_remote_control = "socket-only";
      listen_on = "unix:\${XDG_RUNTIME_DIR}/kitty";
      confirm_os_window_close = 0;
      enable_audio_bell = "no";
      window_padding_width = 6;
      background_opacity = "0.95";
    };
  };

  programs.ghostty = {
    enable = true;
    settings = {
      font-family = "JetBrainsMono Nerd Font";
      font-size = 11;
      window-padding-x = 6;
    };
  };

  home.packages = [ pkgs.wl-clipboard ];
}
