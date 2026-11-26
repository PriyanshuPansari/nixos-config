# Shared NixOS modules for the desktop hosts (vm, legion). Each feature is behind a `my.*` option,
# so a host file is just a list of switches.
{ lib, ... }:
{
  imports = [
    ./core.nix
    ./users.nix
    ./desktop
    ./hardware/nvidia-prime.nix
  ];

  options.my = {
    user = lib.mkOption {
      type = lib.types.str;
      default = "undead";
      description = "Primary login user.";
    };
    fullName = lib.mkOption {
      type = lib.types.str;
      default = "Priyanshu Pansari";
    };
  };
}
