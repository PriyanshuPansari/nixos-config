# Shell and command-line tools.
{ osConfig, pkgs, ... }:
{
  programs.zsh = {
    enable = true;
    autosuggestion.enable = true;
    syntaxHighlighting.enable = true;
    history.size = 50000;
  };
  programs.starship.enable = true;
  programs.zoxide.enable = true;
  programs.fzf.enable = true;
  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };

  programs.git = {
    enable = true;
    settings = {
      user.name = osConfig.my.fullName;
      user.email = "95468479+PriyanshuPansari@users.noreply.github.com";
      init.defaultBranch = "main";
    };
  };
  programs.gh = {
    enable = true;
    settings.git_protocol = "https";
  };

  programs.tmux = {
    enable = true;
    mouse = true;
    keyMode = "vi";
    escapeTime = 0;
    terminal = "tmux-256color";
  };

  programs.yazi.enable = true;

  home.packages = with pkgs; [
    ripgrep
    fd
    jq
    btop
    nh # nicer nixos-rebuild front end: `nh os switch .`
  ];
}
