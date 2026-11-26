# The login user and its Home Manager config.
{
  config,
  pkgs,
  inputs,
  self,
  ...
}:
let
  user = config.my.user;
in
{
  users.users.${user} = {
    isNormalUser = true;
    description = config.my.fullName;
    extraGroups = [
      "networkmanager"
      "wheel"
      "video"
      "input"
    ];
    shell = pkgs.zsh;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIElhsq+eAcazdG4aenHTRvGi2PhrIJvLwjWpkfMSRE69 incre-windows-to-hope"
    ];
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "backup";
    # Home modules read host switches (my.desktop.*) through the `osConfig` argument HM provides.
    extraSpecialArgs = { inherit inputs self; };
    users.${user} = import ../../home;
  };
}
