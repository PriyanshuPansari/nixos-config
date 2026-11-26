# Disk layout for the VM, applied by nixos-anywhere. Btrfs subvolumes match what the
# Legion will use later, so snapshots/impermanence can be tried here first.
{ lib, ... }:
{
  disko.devices.disk.main = {
    type = "disk";
    # VMware's default disk for a new Linux VM is NVMe. If yours is SCSI/SATA, change this
    # to "/dev/sda" before running nixos-anywhere (it has no flag for this).
    device = lib.mkDefault "/dev/nvme0n1";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "btrfs";
            extraArgs = [ "-f" ];
            subvolumes = {
              "@root" = {
                mountpoint = "/";
                mountOptions = [ "compress=zstd" "noatime" ];
              };
              "@home" = {
                mountpoint = "/home";
                mountOptions = [ "compress=zstd" "noatime" ];
              };
              "@nix" = {
                mountpoint = "/nix";
                mountOptions = [ "compress=zstd" "noatime" ];
              };
            };
          };
        };
      };
    };
  };
}
