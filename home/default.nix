{ config, lib, pkgs, aster, tpm-src, ... }:

let
  isNixOS = pkgs.stdenv.hostPlatform.isLinux && builtins.getEnv "DOTS_NIXOS" == "1";

  link = path: config.lib.file.mkOutOfStoreSymlink "${config.dots.checkoutPath}/${path}";
  dotfiles = [ ".clang-format" ".vimrc" ".p10k.zsh" ".tmux.conf" ".tmux.conf.local" ".tmux.conf.remote" ];
  configs = [ "nvim" "aster" "opencode" "spotify-player" "starship.toml" ];

  # Home packages do not run development-shell setup hooks. Give the default
  # macOS compiler explicit iconv paths without affecting project compilers.
  defaultClang = pkgs.clang.override (lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
    nixSupport = {
      cc-cflags = "-isystem ${lib.getDev pkgs.libiconv}/include";
      cc-ldflags = "-L${lib.getLib pkgs.libiconv}/lib";
    };
  });
in
{
  imports = [ ./lorri.nix ];

  options.dots.checkoutPath = lib.mkOption {
    type = lib.types.str;
    default = "${config.home.homeDirectory}/dots";
    description = "Absolute checkout path for the writable application configurations.";
  };

  config = {
    # This controls Home Manager compatibility defaults, not package versions.
    home.stateVersion = "25.11";
    programs.home-manager.enable = true;
    xdg.enable = true;
    # NixOS owns Nix and its configuration. Other Linux hosts use the pinned
    # release for both the CLI and daemon; Darwin uses its Nixpkgs.
    nix = lib.mkIf (!isNixOS) {
      package = if pkgs.stdenv.hostPlatform.isLinux then
        let package = lib.toDerivation (import ../nix/linux-nix.nix).${pkgs.stdenv.hostPlatform.system};
        in package // { version = lib.getVersion package; }
      else pkgs.nix;
      settings.extra-experimental-features = [ "nix-command" "flakes" ];
    };

    home.packages = with pkgs; [
      git gh curl wget jq
      tmux ripgrep fd fzf eza lazygit starship zoxide zsh-autosuggestions
      python3 python3Packages.pip lua luarocks luaPackages.luacheck
      # compilers + clang already has priority 10
      defaultClang clang-tools (lib.setPrio 20 gcc) libiconv gnumake cmake unzip
      go (rust-bin.stable.latest.default.override {
        targets = [ "aarch64-linux-android" "wasm32-unknown-unknown" ];
      }) jdk nodejs_22
      # language servers
      eslint eslint_d pyright prettier typescript typescript-language-server
      vscode-langservers-extracted lua-language-server gopls rust-analyzer stylua
      aster
    ] ++ lib.optional (pkgs.stdenv.hostPlatform.isLinux && !isNixOS) config.nix.package;

    home.sessionVariables = {
      EDITOR = "nvim";
      JAVA_HOME = pkgs.jdk.home;
    } // lib.optionalAttrs isNixOS {
      # gh rewrites config.yml and hosts.yml during login. Keep both outside the store.
      GH_CONFIG_DIR = "${config.xdg.stateHome}/gh";
    };

    programs.zsh = {
      enable = true;
      dotDir = config.home.homeDirectory;
      # Keep the existing selective Oh My Zsh loader and completion setup.
      enableCompletion = false;
      initContent = lib.mkOrder 1000 ''
        export ZSH=${pkgs.oh-my-zsh}/share/oh-my-zsh
        export DOTS_ZSH_SYNTAX_HIGHLIGHTING=${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
        source ${lib.escapeShellArg "${config.dots.checkoutPath}/.zshrc"}
      '';
    };

    programs.gh = {
      enable = true;
      gitCredentialHelper.enable = true;
    };

    programs.neovim = {
      enable = true;
      sideloadInitLua = true;
      withPython3 = true;
      withNodeJs = true;
      withRuby = true; # Preserve the pre-26.05 provider default.
      # No Nix-managed plugins: lazy.nvim and Mason retain ownership.
    };

    home.activation.checkDotsCheckout = lib.hm.dag.entryBefore [ "writeBoundary" ] ''
      if [[ ${lib.escapeShellArg config.xdg.configHome} -ef ${lib.escapeShellArg "${config.dots.checkoutPath}/.config"} ]]; then
        echo 'Refusing activation: the XDG config directory points into this dotfiles checkout.' >&2
        echo 'Separate the home config directory from the checkout before switching; keep the source files.' >&2
        exit 1
      fi
      if [[ ! -f ${lib.escapeShellArg "${config.dots.checkoutPath}/.config/nvim/init.lua"} ]]; then
        echo 'Neovim checkout missing. Set dots.checkoutPath to this repository.' >&2
        exit 1
      fi
      ${lib.concatMapStringsSep "\n" (path: ''
        if [[ ! -e ${lib.escapeShellArg "${config.dots.checkoutPath}/${path}"} ]]; then
          echo ${lib.escapeShellArg "Dotfile missing: ${path}. Check dots.checkoutPath."} >&2
          exit 1
        fi
      '') (dotfiles ++ [ ".zshrc" ] ++ map (name: ".config/${name}") configs)}
    '';

    home.file = lib.genAttrs dotfiles (name: { source = link name; }) // {
      ".tmux/plugins/tpm".source = tpm-src;
    };
    xdg.configFile = lib.genAttrs configs (name: { source = link ".config/${name}"; });
  };
}
