# Editors. Neovim is the main one; Zed is the GUI with a built-in agent panel.
# Next step: move Neovim to nixvim and add claudecode.nvim (drives the real `claude` CLI)
# and codecompanion.nvim (Codex over ACP, local models later).
{ pkgs, ... }:
{
  programs.neovim = {
    enable = true;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;
    extraPackages = with pkgs; [
      nixd
      nixfmt
      lua-language-server
    ];
  };

  programs.zed-editor = {
    enable = true;
    extraPackages = [ pkgs.nixd ];
    userSettings = {
      vim_mode = true;
      ui_font_size = 15;
      buffer_font_family = "JetBrainsMono Nerd Font";
      buffer_font_size = 14;
    };
  };
}
