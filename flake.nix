{
  description = "Shared CLI tools and dotfiles for macOS and Linux";

  inputs = {
    # Use a matched release pair. 25.11 also supports Intel Macs.
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    # Keep the base stable; use unstable only for tmux.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-25.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    aster = {
      url = "github:yawnbo/aster/2ecbbc36913d8d4c50ccdd242381a9f234c83045";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    lorri = {
      # Native hooks resume cached project watches after daemon restarts.
      url = "github:kovari-industries/lorri/f676b8e4cc0956ed5ba25e9e4f6acf8891c05715";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    tmux-src = {
      url = "github:yawnbo/tmux/7845995229c298fe12028b48aa0f378535d04f20";
      flake = false;
    };
    tpm-src = {
      url = "github:tmux-plugins/tpm";
      flake = false;
    };
  };

  outputs = { nixpkgs, nixpkgs-unstable, home-manager, rust-overlay, aster, lorri, tmux-src, tpm-src, ... }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: import nixpkgs {
        inherit system;
        overlays = [
          rust-overlay.overlays.default
          (_final: prev: {
            # Unstable dropped Intel Macs; build its tmux with stable dependencies there.
            tmux = (if system == "x86_64-darwin" then
              prev.callPackage "${nixpkgs-unstable}/pkgs/by-name/tm/tmux/package.nix" { }
            else nixpkgs-unstable.legacyPackages.${system}.tmux).overrideAttrs (_: {
              src = tmux-src;
            });
          })
        ];
      };
      # Only Home Manager needs local identity. Package outputs remain pure.
      localValue = name:
        let value = builtins.getEnv name;
        in if value != "" then value else
          throw "Missing ${name}. Use ./install.sh build or switch to supply local identity with --impure.";
    in {
      packages = forAllSystems (system: {
        aster = aster.packages.${system}.aster;
        lorri = lorri.packages.${system}.default;
        home-manager = home-manager.packages.${system}.home-manager;
      });

      homeConfigurations = forAllSystems (system:
        home-manager.lib.homeManagerConfiguration {
          pkgs = pkgsFor system;
          extraSpecialArgs = {
            aster = aster.packages.${system}.aster;
            lorri = lorri.packages.${system}.default;
            inherit tpm-src;
          };
          modules = [
            ./home/default.nix
            {
              home.username = localValue "DOTS_USERNAME";
              home.homeDirectory = localValue "DOTS_HOME";
              dots.checkoutPath = localValue "DOTS_CHECKOUT";
            }
          ];
        });
    };
}
