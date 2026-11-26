# Testing the desktop in a VM (Windows host)

Hyper-V can't do 3D for Linux guests, and niri and Quickshell need GPU acceleration.
Use **VMware Workstation Pro 26H1**. It is free and runs alongside Hyper-V/VBS.

## 1. Check the flake from WSL
One-time setup: install Nix in WSL Arch with flakes enabled.
```sh
nix flake lock                        # first time only: pins the new inputs; commit flake.lock
nix build .#checks.x86_64-linux.vm    # evaluates and builds the whole vm system
```
`hope` only builds on hope, because its app inputs are local `git+file` checkouts.
For the same reason, `nix flake check` only works on hope.

## 2. Create the VM
- New VM, Linux "Other 6.x kernel 64-bit". Hardware version 20 or later, UEFI firmware.
- 4+ vCPU, 8–12 GB RAM, 60 GB NVMe disk.
- Display: tick **Accelerate 3D graphics**.
- On the NVIDIA laptop, set `vmware-vmx.exe` to "High performance" in Windows graphics settings.
- Boot the NixOS minimal ISO (unstable). Then run `passwd` so SSH works, and note the IP from `ip a`.

## 3. Install with nixos-anywhere (from WSL)
```sh
nix run github:nix-community/nixos-anywhere -- --flake .#vm nixos@<vm-ip>
```
- This partitions the disk with `hosts/vm/disko.nix`, so it wipes the VM disk.
- If the disk is not `/dev/nvme0n1`, change `device` in that file first.
- Log in as `undead` with password `nixos` (VM only), then change it with `passwd`.

## 4. Check you have real 3D before judging anything
From the tuigreet TTY (Ctrl+Alt+F2):
```sh
eglinfo -B | grep -i renderer   # want SVGA3D, NOT llvmpipe
```
- If it shows llvmpipe, fix the VMware 3D setting.
- Don't evaluate niri on software rendering.

## 5. Iterate
From WSL (the Nix installer has no `nixos-rebuild`, so run it from nixpkgs):
```sh
nix run nixpkgs#nixos-rebuild-ng -- switch --flake .#vm --target-host undead@<vm-ip> --ask-sudo-password
```
- Shell UI work needs no rebuild. In the VM, first clone this repo:
  `git clone https://github.com/PriyanshuPansari/nixos-config ~/nixos-config && git -C ~/nixos-config switch desktop-rewrite`.
  Then run
  `quickshell -p ~/nixos-config/home/modules/desktop/quickshell/shell`; it reloads on save.
- niri also reloads its config live.

## Known VM limits
- The screen can go black after a Windows UAC prompt or Win+L. Suspend and resume the VM to fix it.
- No host↔guest clipboard on Wayland.
- **Not testable in the VM:** NVIDIA PRIME offload, refresh rate/VRR, suspend/lid, multi-monitor, battery,
  Wi-Fi/audio firmware, disk encryption with TPM, local models on the GPU.
  Use a NixOS live USB on the Legion for these before installing.
