{ config, pkgs, ... }:

let
  # Adwaita's smallest Xcursor is 24px. Supply real 18px frames; libXcursor
  # otherwise picks the 24px images even when XCURSOR_SIZE is set to 18.
  smallCursors = pkgs.runCommand "adwaita-small-cursors" { } ''
    export src=${pkgs.adwaita-icon-theme}/share/icons/Adwaita/cursors
    mkdir -p "$out/share/icons/Adwaita-Small/cursors"
    cd "$out/share/icons/Adwaita-Small"
    printf '[Icon Theme]\nName=Adwaita-Small\nInherits=Adwaita\n' > index.theme
    ${pkgs.python3}/bin/python3 - <<'PY'
    import os, struct
    from pathlib import Path

    for src in Path(os.environ['src']).iterdir():
        dst = Path('cursors') / src.name
        if src.is_symlink():
            dst.symlink_to(src.readlink())
            continue
        data = src.read_bytes()
        magic, header, version, count = struct.unpack_from('<4I', data)
        frames = []
        for i in range(count):
            kind, size, offset = struct.unpack_from('<3I', data, header + 12*i)
            if kind != 0xfffd0002 or size != 36:
                continue
            h, _, _, v, w, height, x, y, ms = struct.unpack_from('<9I', data, offset)
            assert w == height == 36
            # Average 2x2 premultiplied BGRA blocks, preserving animation delays.
            px = data[offset+h:offset+h+36*36*4]
            small = bytes((px[j]+px[j+4]+px[j+144]+px[j+148]+2)//4
                          for row in range(0,36,2) for col in range(0,36,2)
                          for j in range(row*144+col*4, row*144+col*4+4))
            frames.append(struct.pack('<9I', 36, kind, 18, v, 18, 18, x//2, y//2, ms) + small)
        assert frames, src
        pos = 16 + 12*len(frames)
        toc = b"".join(struct.pack('<3I', 0xfffd0002, 18, pos+i*len(f)) for i, f in enumerate(frames))
        dst.write_bytes(struct.pack('<4I', magic, 16, version, len(frames)) + toc + b"".join(frames))
    PY
  '';

  simpleIcons = pkgs.runCommand "simple-icons-16.41.0" {
    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/simple-icons/-/simple-icons-16.41.0.tgz";
      hash = "sha256-HDRJJB0waebNt3j2RHesfk68X/8+MVpGsG1ThuzrQsE=";
    };
  } ''
    mkdir "$out"
    tar -xzf "$src" -C "$out" --strip-components=2 package/icons
  '';
  spaces = pkgs.writeScriptBin "waybar-spaces" (
    "#!${pkgs.python3}/bin/python3\n"
    + builtins.replaceStrings [ "@icons@" ] [ "${simpleIcons}" ] (builtins.readFile ../scripts/waybar-spaces.py)
  );

  spacesModule = pkgs.runCommandCC "waybar-spaces.so" {
    nativeBuildInputs = [ pkgs.pkg-config ];
    buildInputs = [ pkgs.gtk3 ];
  } ''
    $CC -O2 -Wall -shared -fPIC -o "$out" ${../scripts/waybar-spaces.c} \
      -I${pkgs.waybar.src}/resources/custom_modules/cffi_example \
      $(pkg-config --cflags --libs gtk+-3.0 gio-unix-2.0)
  '';
  waybarConfig = pkgs.runCommandLocal "waybar-config" {} ''
    mkdir "$out"
    substitute ${../.config/waybar/config} "$out/config" --replace-fail '@spacesModule@' '${spacesModule}'
    cp ${../.config/waybar/style.css} "$out/style.css"
  '';

  # A stable destination lets the links survive system rebuilds and rollbacks.
  generated = [ "waybar" "hypr/hyprlock.conf" "gtk-3.0/settings.ini" "gtk-4.0/settings.ini" "qt6ct/qt6ct.conf" ];
  editable = [
    "kitty" "hypr/hyprland.lua" "hypr/hypridle.conf" "hypr/hyprpaper.conf"
    "mako/config" "wofi/config" "wofi/style.css" "river"
  ];
  gtk = ''
    [Settings]
    gtk-application-prefer-dark-theme=true
    gtk-cursor-theme-name=Adwaita-Small
    gtk-cursor-theme-size=18
  '';
in {
  environment.systemPackages = with pkgs; [
    xsel wl-clipboard hyprlock smallCursors adwaita-icon-theme spaces
    (writeScriptBin "desktop-control" ("#!${python3}/bin/python3\n" + builtins.readFile ../scripts/desktop-control.py))
  ];
  environment.pathsToLink = [ "/share/icons" ];
  environment.sessionVariables = {
    XCURSOR_THEME = "Adwaita-Small";
    XCURSOR_SIZE = "18";
  };

  # L (not L+) never replaces an existing user file or another manager's link.
  systemd.user.tmpfiles.users.yan.rules =
    map (name: "L %h/.config/${name} - - - - %h/dots/.config/${name}") editable
    ++ map (name: "L %h/.config/${name} - - - - /etc/dots/${name}") generated;

  environment.etc = {
    "dots/waybar".source = waybarConfig;
    "dots/hypr/hyprlock.conf".source = ../.config/hypr/hyprlock.conf;
    "dots/gtk-3.0/settings.ini".text = gtk;
    "dots/gtk-4.0/settings.ini".text = gtk + "gtk-interface-color-scheme=dark\n";
    "dots/qt6ct/qt6ct.conf".text = ''
      [Appearance]
      style=Fusion
      custom_palette=true
      color_scheme_path=${pkgs.qt6Packages.qt6ct}/share/qt6ct/colors/darker.conf
    '';
  };

  systemd.user.targets.hyprland-session = {
    overrideStrategy = "asDropin";
    wants = [
      "waybar.service" "mako.service" "hypridle.service" "hyprpolkitagent.service" "hyprpaper.service"
      "pipewire.service" "pipewire-pulse.service" "wireplumber.service"
    ];
  };
  systemd.user.services.waybar = {
    overrideStrategy = "asDropin";
    serviceConfig.ExecReload = [ "" "${pkgs.procps}/bin/kill -SIGUSR2 $MAINPID" ];
  };

  # Only suspend locks are eligible for the short wake grace.
  systemd.user.services.hypr-sleep-lock = {
    description = "Lock Hyprland before suspend";
    partOf = [ "hyprland-session.target" ];
    serviceConfig = {
      RuntimeDirectory = "hypr-sleep-lock";
      RuntimeDirectoryMode = "0700";
    };
    script = ''
      read -r start _ < /proc/uptime
      echo "$start" > "$RUNTIME_DIRECTORY/start"
      exec ${pkgs.hyprlock}/bin/hyprlock
    '';
  };
  systemd.user.services.hypr-resume = {
    description = "Restore the display and check the suspend duration";
    serviceConfig.Type = "oneshot";
    path = [ config.programs.hyprland.package pkgs.systemd ];
    script = ''
      hyprctl dispatch 'hl.dsp.dpms({action = "on"})'
      stamp="$XDG_RUNTIME_DIR/hypr-sleep-lock/start"
      [[ -r "$stamp" ]] || exit 0
      # /proc/uptime includes suspend time and ignores wall-clock changes.
      if ${pkgs.gawk}/bin/awk '
        NR == 1 { start = $1; valid = ($1 ~ /^[0-9]+[.][0-9]+$/); next }
        NR == 2 { brief = ($1 >= start && $1 - start < 60) }
        END { exit !(valid && NR == 2 && brief) }
      ' "$stamp" /proc/uptime; then
        systemctl --user kill --kill-whom=main --signal=SIGUSR1 hypr-sleep-lock.service
      fi
    '';
  };
}
