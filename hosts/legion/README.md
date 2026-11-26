# legion (Lenovo Legion, Core Ultra 7 255HX + RTX 5070 Laptop)

Not wired into the flake yet. When the VM build is settled:

1. Boot a NixOS live USB on the laptop and check Wi-Fi, audio, suspend and both GPUs.
2. Write the hardware facts: `nixos-generate-config --show-hardware-config`, or nixos-facter.
3. Read the GPU bus IDs from `lspci -D | grep -E 'VGA|3D'`. Convert them to `PCI:b:d:f` in decimal.
4. Create `default.nix` here:
   ```nix
   { imports = [ ./hardware-configuration.nix ./disko.nix ];
     networking.hostName = "legion";
     system.stateVersion = "26.11";
     my.desktop.enable = true;
     my.hardware.nvidiaPrime = { enable = true; intelBusId = "PCI:0:2:0"; nvidiaBusId = "PCI:1:0:0"; };
   }
   ```
5. Uncomment `legion = mkDesktop ./hosts/legion;` in `flake.nix`.
