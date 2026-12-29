# Aurora's installer owns disk identities. Keep them out of the public checkout.
{ aurora, ... }@inputs:
let
  machine = builtins.fetchurl {
    name = "aurora-machine.nix";
    url = "file:///etc/nixos/machine.nix";
    sha256 = "sha256-3/+37zbQ3JatZQq4oUQ3KtzrTzaQBIusBIo4kqyRuSc=";
  };
in
  aurora.inputs.nixpkgs.lib.nixosSystem {
    system = "aarch64-linux";
    specialArgs = { inherit inputs; };
    modules = [
      aurora.inputs.apple-silicon.nixosModules.default
      aurora.nixosModules.default
      aurora.nixosModules.image
      aurora.nixosModules.installed
      inputs.hyprland-jit.nixosModules.default
      {
        nixpkgs.overlays = [
          aurora.inputs.apple-silicon.overlays.default
          aurora.overlays.default
        ];
        nix.registry.nixpkgs.flake = aurora.inputs.nixpkgs.lib.mkDefault aurora.inputs.nixpkgs;
        aurora.update.flake = "/home/yan/dots#aurora";
      }
      (import machine)
      ./owner.nix
    ];
  }
