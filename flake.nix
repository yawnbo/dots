{
  description = "Shared CLI tools and dotfiles for macOS and Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Intel Macs are no longer supported by unstable.
    nixpkgs-intel.url = "github:NixOS/nixpkgs/nixos-26.05";
    home-manager-intel = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs-intel";
    };
    # Keep Aurora's own Nixpkgs pin and Apple Silicon overlays together.
    aurora.url = "github:aurora-silicon/nixos-aurora/channel-testing";
    firefox = {
      url = "github:nix-community/flake-firefox-nightly";
      inputs.nixpkgs.follows = "nixpkgs";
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
      url = "github:kovari-industries/lorri/fix/native-cached-export-watch-resume";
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

  outputs = { nixpkgs, home-manager, nixpkgs-intel, home-manager-intel, aurora,
              firefox, rust-overlay, aster, lorri, tmux-src, tpm-src, ... }:
    let
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
        "aarch64-linux"
        "x86_64-linux"
      ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      managerFor = system: if system == "x86_64-darwin" then home-manager-intel else home-manager;
      pkgsFor = system: useAurora:
        let
          source = if useAurora then aurora.inputs.nixpkgs
            else if system == "x86_64-darwin" then nixpkgs-intel
            else nixpkgs;
        in import source {
          inherit system;
          overlays = nixpkgs.lib.optionals useAurora [
            aurora.inputs.apple-silicon.overlays.default
            aurora.overlays.default
            # Only add missing names. Never replace Aurora's versions or drivers.
            (_: prev: builtins.removeAttrs nixpkgs.legacyPackages.${system} (builtins.attrNames prev))
          ] ++ [
            rust-overlay.overlays.default
            (_: prev: {
              # Use the newer recipe with 26.05 dependencies on Intel Macs.
              tmux = (if system == "x86_64-darwin" then
                prev.callPackage "${nixpkgs}/pkgs/by-name/tm/tmux/package.nix" { }
              else prev.tmux).overrideAttrs (_: { src = tmux-src; });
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
      packages = forAllSystems (system: toolsFor (pkgsFor system false) // {
        home-manager = (managerFor system).packages.${system}.home-manager;
      });

      homeConfigurations = forAllSystems (system:
        let
          useAurora = system == "aarch64-linux" && builtins.getEnv "DOTS_NIXOS" == "1";
          pkgs = pkgsFor system useAurora;
        in (managerFor system).lib.homeManagerConfiguration {
          inherit pkgs;
          extraSpecialArgs = toolsFor pkgs // {
            inherit tpm-src;
            firefoxDev = firefox.packages.${system}.firefox-devedition-bin;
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
