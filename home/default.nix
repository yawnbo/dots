{ config, lib, pkgs, aster, firefoxDev, tpm-src, ... }:

let
  isNixOS = pkgs.stdenv.hostPlatform.isLinux && builtins.getEnv "DOTS_NIXOS" == "1";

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
    description = "Absolute checkout path for the writable Neovim configuration.";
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
      git curl wget jq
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
    ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
      xsel wl-clipboard
    # machines that are already setup are likely NOT nixos and probably already have a wm and browser.
    # don't manage them here.
    ] ++ lib.optionals isNixOS [
      firefoxDev
    ]
    ] ++ lib.optional (pkgs.stdenv.hostPlatform.isLinux && !isNixOS) config.nix.package;

    home.sessionVariables = {
      EDITOR = "nvim";
      JAVA_HOME = pkgs.jdk.home;
    };

    programs.zsh = {
      enable = true;
      dotDir = config.home.homeDirectory;
      # Keep the existing selective Oh My Zsh loader and completion setup.
      enableCompletion = false;
      initContent = lib.mkOrder 1000 ''
        export ZSH=${pkgs.oh-my-zsh}/share/oh-my-zsh
        export DOTS_ZSH_SYNTAX_HIGHLIGHTING=${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
        source ${../.zshrc}
      '';
    };

    programs.neovim = {
      enable = true;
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
    '';

    home.file = {
      ".clang-format".source = ../.clang-format;
      ".vimrc".source = ../.vimrc;
      ".p10k.zsh".source = ../.p10k.zsh;
      ".tmux.conf".source = ../.tmux.conf;
      ".tmux.conf.local".source = ../.tmux.conf.local;
      ".tmux.conf.remote".source = ../.tmux.conf.remote;
      # TPM still installs the plugins selected by the existing tmux configs.
      ".tmux/plugins/tpm".source = tpm-src;
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
      # Configuration only: existing macOS services remain outside this setup.
      ".yabairc".source = ../.yabairc;
      ".skhdrc".source = ../.skhdrc;
      ".local/bin/yabai-space" = {
        executable = true;
        text = "#!${pkgs.python3}/bin/python3\n" + builtins.readFile ../scripts/yabai-space.py;
      };
    };

    xdg.configFile = {
      # lazy.nvim writes lazy-lock.json here. Plugins stay in Neovim's data dir.
      "nvim".source = config.lib.file.mkOutOfStoreSymlink
        "${config.dots.checkoutPath}/.config/nvim";
      "aster".source = ../.config/aster;
      "kitty".source = ../.config/kitty;
      "opencode".source = ../.config/opencode;
      "spotify-player".source = ../.config/spotify-player;
      "starship.toml".source = ../.config/starship.toml;
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
      "sketchybar".source = ../.config/sketchybar;
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      "hypr".source = ../.config/hypr;
      "river".source = ../.config/river;
      "waybar".source = ../.config/waybar;
    };
  };
}
