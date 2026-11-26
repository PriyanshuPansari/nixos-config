{
  description = "undead's NixOS hosts: hope (server + desktop), vm (VMware test bed), legion (laptop, later)";

  inputs = {
    # hope stays on stable until it is migrated to the new desktop modules.
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The desktop hosts track unstable: niri, quickshell, claude-code and codex move fast,
    # and programs.mcp / programs.claude-code / programs.codex live in HM master.
    home-manager-unstable = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    nixos-hardware.url = "github:NixOS/nixos-hardware";

    # Ready-made Quickshell desktop shell; used while the custom shell is being built.
    dms = {
      url = "github:AvengeMedia/DankMaterialShell";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    # hope's self-hosted apps. Local checkouts: these only resolve on hope itself, so only
    # build hope there. Building `vm` never reads them (inputs are fetched on first use).
    fiction-tracker = {
      url = "git+file:///home/undead/fiction-tracker";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    paper-server = {
      url = "git+file:///home/undead/paper-server";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    site-shelf = {
      url = "git+file:///home/undead/site-shelf";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    { self, nixpkgs, nixpkgs-unstable, ... }@inputs:
    let
      system = "x86_64-linux";

      # Desktop hosts: unstable nixpkgs + HM master + the shared modules in ./modules and ./home.
      mkDesktop =
        hostModule:
        nixpkgs-unstable.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs self; };
          modules = [
            hostModule
            ./modules/nixos
            inputs.home-manager-unstable.nixosModules.default
            inputs.disko.nixosModules.disko
            inputs.sops-nix.nixosModules.sops
          ];
        };
    in
    {
      nixosConfigurations = {
        # Live machine. Kept exactly as it was before the rewrite (same nixpkgs, same modules).
        hope = nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = inputs;
          modules = [
            ./hosts/hope
            ./servers
            inputs.sops-nix.nixosModules.sops
            inputs.fiction-tracker.nixosModules.default
            inputs.paper-server.nixosModules.default
            inputs.site-shelf.nixosModules.default
          ];
        };

        # VMware Workstation guest used to test the desktop before it goes on real hardware.
        vm = mkDesktop ./hosts/vm;

        # legion = mkDesktop ./hosts/legion;  # enable after running nixos-facter / hardware scan on it
      };

      formatter.${system} = nixpkgs-unstable.legacyPackages.${system}.nixfmt-tree;

      # Build on WSL with `nix build .#checks.x86_64-linux.vm`. `nix flake check` also evaluates
      # hope, whose app inputs are local checkouts, so it only works on hope itself.
      checks.${system}.vm = self.nixosConfigurations.vm.config.system.build.toplevel;
    };
}
