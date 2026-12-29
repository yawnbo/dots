{
  description = "Shared CLI tools and dotfiles for macOS and Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    aurora.url = "github:aurora-silicon/nixos-aurora/channel-testing";
    hyprland-jit.url = "github:yawnbo/hyprland-jit";
    waybar-spaces.url = "github:yawnbo/waybar-spaces";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Keep Nightly on the workstation's NixOS package set, separate from CLI tools.
    nixos-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    firefox-nightly = {
      url = "github:nix-community/flake-firefox-nightly";
      inputs.nixpkgs.follows = "nixos-unstable";
    };
    rust-overlay = {
      url = "github:oxalica/rust-overlay";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    aster = {
      url = "github:yawnbo/aster";
      flake = false;
    };
    lorri = {
      # Native hooks resume cached project watches after daemon restarts.
      url = "github:Kovari-Industries/lorri/91c34c000487ec62d70ab08a3048e920d2f21d06";
      flake = false;
    };
    tmux-src = {
      url = "github:yawnbo/tmux/kitty-keys";
      flake = false;
    };
    tpm-src = {
      url = "github:tmux-plugins/tpm";
      flake = false;
    };
  };

  outputs = { nixpkgs, home-manager, hyprland-jit, aurora, rust-overlay,
              aster, lorri, tmux-src, tpm-src, ... }@inputs:
    let
      systems = [ "aarch64-darwin" "aarch64-linux" "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: useAurora:
        import (if useAurora then aurora.inputs.nixpkgs else nixpkgs) {
          inherit system;
          overlays = nixpkgs.lib.optionals useAurora [
            aurora.inputs.apple-silicon.overlays.default
            aurora.overlays.default
            # Only add missing names. Never replace Aurora's versions or drivers.
            (_: prev: builtins.removeAttrs nixpkgs.legacyPackages.${system} (builtins.attrNames prev))
          ] ++ [
            rust-overlay.overlays.default
            (_: prev: {
              tmux = prev.tmux.overrideAttrs (_: {
                src = tmux-src;
                version = "3.7c";
              });
            })
          ];
        };
      # Build the custom tools with the same package set as their host.
      toolsFor = pkgs: {
        aster = pkgs.callPackage "${aster}/package.nix" { src = aster; };
        lorri = pkgs.callPackage "${lorri}/default.nix" { inherit pkgs; };
      };
      # Only Home Manager needs local identity. Package outputs remain pure.
      localValue = name:
        let value = builtins.getEnv name;
        in if value != "" then value else
          throw "Missing ${name}. Use ./install.sh build or switch to supply local identity with --impure.";
    in {
      # Each named host loads its own modules only when selected.
      nixosConfigurations.aurora = import ./nixos/aurora.nix inputs;
      nixosModules.owner = ./nixos/owner.nix;
      # Let NixOS supply the graphics stack. Standalone Linux can build the package directly.
      nixosModules.hyprland-jit = hyprland-jit.nixosModules.default;
      packages = forAllSystems (system:
        let pkgs = pkgsFor system false;
        in toolsFor pkgs // {
          home-manager = home-manager.packages.${system}.home-manager;
        } // nixpkgs.lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
          hyprland-jit = hyprland-jit.lib.patchHyprland pkgs.hyprland;
        });

      homeConfigurations = forAllSystems (system:
        let
          useAurora = system == "aarch64-linux" && builtins.getEnv "DOTS_NIXOS" == "1";
          pkgs = pkgsFor system useAurora;
        in home-manager.lib.homeManagerConfiguration {
          inherit pkgs;
          extraSpecialArgs = toolsFor pkgs // {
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
