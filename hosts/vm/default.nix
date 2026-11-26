# VMware Workstation guest: the test bed for the desktop. See docs/VM.md for the setup.
{ lib, modulesPath, ... }:
{
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix") # virtio modules too, so the same disk also boots under QEMU
    ./disko.nix
  ];

  networking.hostName = "vm";
  system.stateVersion = "26.05";

  my.desktop = {
    enable = true;
    compositor = "niri";
    shell = "quickshell";
  };

  # VMware: open-vm-tools, the vmwgfx 3D driver early in boot.
  virtualisation.vmware.guest = {
    enable = true;
    # Default is headless when X11 is off; we want vmware-user for clipboard (works via XWayland only).
    headless = false;
  };
  boot.initrd.kernelModules = [ "vmwgfx" ];
  boot.initrd.availableKernelModules = [
    "ahci"
    "xhci_pci"
    "nvme"
    "sd_mod"
    "sr_mod"
    "vmw_pvscsi"
  ];

  # Throwaway test password for the VM only (change with `passwd`). Real hosts use sops.
  users.users.undead.initialPassword = "nixos";
  # nixos-anywhere / `nixos-rebuild --target-host` from WSL need SSH in.
  networking.firewall.allowedTCPPorts = [ 22 ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
}
