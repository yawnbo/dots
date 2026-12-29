# Aurora workstation: keep the installer and disk layout in /etc/nixos.
{ pkgs, inputs, ... }: {
  imports = [ ./desktop.nix ];

  # boot critical
  networking.hostName = "aurora";
  aurora.firstboot.passwordHooks = false;
  users.users."yan" = {
    isNormalUser = true;
    extraGroups = [ "wheel" "uinput" ];
    hashedPasswordFile = "/var/lib/aurora/owner-password.hash";
  };

  # hw conf
  hardware.uinput.enable = true;

  # services
  services.tailscale.enable = true;
  # M5 Air internal trackpad. Keep normal clicks (observed up to 738)
  # while rejecting broad thumb contacts below the stock limit of 1600.
  environment.etc."libinput/local-overrides.quirks".text = ''
    [MacBook Air M5 internal trackpad]
    MatchUdevType=touchpad
    MatchName=Apple MTP multi-touch
    MatchVendor=0x05AC
    MatchProduct=0x035B
    AttrPalmSizeThreshold=900
  '';

  services.udev.extraHwdb = ''
    evdev:input:b0019v05ACp035Be0520*
     KEYBOARD_KEY_70039=esc
  '';

  # pkgs
  # NOTE: Firefox stable needs to be installed here due to having aurora specific hw acceleration patches. As of 12/27/26
  environment.systemPackages = with pkgs; [
    tailscale awscli2
    codex
    vim btop
    kitty thunar wofi waybar mako hyprpaper hypridle hyprshot firefox
    hyprpolkitagent libnotify killall qt6Packages.qt6ct
    # careful using this one, doesn't have hw accel for video playback
    inputs.firefox-nightly.packages.${pkgs.stdenv.hostPlatform.system}.firefox-nightly-bin
  ];

  # program enables
  programs.niri.enable = true;
  programs.zsh.enable = true;

  programs.steam.enable = true;
  programs.gamemode.enable = true;
  programs.nix-ld.enable = true;

  users.defaultUserShell = pkgs.zsh;

  programs.nh = {
    enable = true;
    clean.enable = true;
    clean.extraArgs = "--keep-since 4d --keep 3";
    flake = "/home/yan/dots";
  };

  programs.hyprland = {
    enable = true;
    withUWSM = true;
    xwayland.enable = true;
  };

  fonts.packages = with pkgs.nerd-fonts; [
    roboto-mono
    symbols-only
  ];
}
