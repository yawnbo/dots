## Dotfiles
![macos screenshot](https://github.com/yawnbo/yawnbo/blob/main/media/dots/mac2.png?raw=true)
Clone repo
``` bash
git clone https://github.com/yawnbo/dots.git ~/dots
```
Headless Home Manager setup (for the Aurora desktop, follow [the migration steps](#aurora-workstation) first):
```
cd dots
./install.sh build
./install.sh switch
```

Run the installer as your normal account, not with `sudo`. It detects your
username with `id`, uses your current `$HOME`, and finds this checkout's actual
path. Neither the username nor the checkout directory needs to be `yawnbo` or
`~/dots`.

Profiles are platform-only: `aarch64-darwin`, `aarch64-linux`,
and `x86_64-linux`. The installer selects the matching profile automatically
and prints the target account, home directory, and checkout before proceeding.

Use `./install.sh` for subsequent builds and switches too. It passes
`DOTS_USERNAME`, `DOTS_HOME`, and `DOTS_CHECKOUT` to Home Manager with `--impure`.
These local values choose the installation target; dependency versions remain
pinned by `flake.lock`. Package-only flake outputs do not require local identity.
Activation still asks for confirmation and backs up conflicting files.

### Package sources

Home Manager uses `nixpkgs-unstable` by default. macOS requires Apple Silicon.
The 25.11 `home.stateVersion` controls compatibility defaults, not package versions.

### Headless by default

Home Manager installs the CLI toolchain and Lorri. It sources the checkout's
.zshrc and links the shell, tmux, editor and CLI application files directly.
Edit the checkout and reload the tool; no rebuild needed. Keep the checkout in
place. Home Manager rollback cannot undo Git edits. Neither Linux nor Darwin
profiles install a desktop, its services or its configuration.

On ARM64 NixOS the installer uses Aurora's channel-testing package set and
overlays. NixOS manages Nix and the login shell. Standalone Linux uses the
pinned Nix below. Run the installer as your normal account on either.

### Aurora workstation

The root flake exports both the headless Home Manager profiles and the
NixOS host. Run as your normal user:

```sh
nh os switch ~/dots#aurora
```

Edit `nixos/owner.nix` or `nixos/desktop.nix` and run the same command.
Tracked files use working-tree contents. No commit, lock update, override or
wrapper is needed. Use `git add` once for new files. Keep secrets out of Git.

- `nixos/aurora.nix` assembles the Apple Silicon and Aurora modules. It loads
  only the installer-generated `/etc/nixos/machine.nix` from outside the repo.
  Its hash lets Nix verify the file without committing disk IDs. After a
  reinstall, check the disk layout before replacing the hash with the output
  of `nix hash file /etc/nixos/machine.nix`.
- `nixos/owner.nix` contains account, hardware and package settings. The
  password hash stays on the machine. `nh` and `aurora-update` target this
  checkout after the first switch. The old system flake is not used.
- `nixos/desktop.nix` owns desktop packages, themes, suspend locking and the
  per-user links for `yan` at `/home/yan/dots`. Kitty, Hyprland, Hypridle,
  Hyprpaper, Mako, Wofi and River read the checkout directly. For example,
  edit `.config/hypr/hyprland.lua` and run `hyprctl reload`. Waybar, Hyprlock,
  GTK and Qt are managed by NixOS.

**First migration from desktop Home Manager:** log out of the desktop and
run the NixOS switch above from a TTY **before** switching Home Manager.
After it succeeds, retire the old links and install their replacements:

```sh
cd ~/dots
./install.sh switch
systemd-tmpfiles --user --create /etc/profiles/per-user/yan/etc/xdg/user-tmpfiles.d/00-nixos-yan.conf
systemctl --user daemon-reload
readlink -f ~/.config/hypr/hyprland.lua
```

For another machine, define a separate `nixosConfigurations.<host>` in
`flake.nix` and import that machine's own host module and hardware settings.
Only the selected host is evaluated. Do not reuse Aurora's disk layout.

#### Waybar workspaces

[waybar-spaces](https://github.com/yawnbo/waybar-spaces) supplies the SVG
workspace buttons. NixOS builds the plugin against the host's Waybar and
Hyprland; layout and styling stay in `.config/waybar/`. Update only this
pin with `nix flake update waybar-spaces`. After switching, reload it with
`systemctl --user restart waybar`.

#### Aurora frame scheduling

[hyprland-jit](https://github.com/yawnbo/hyprland-jit) patches Aurora's
Hyprland 0.57.2. After switching, log out and back in to start the new
binary. `hyprctl getoption render:jit_profile` should report 1 (conservative).
For a session-only comparison, run `hyprctl eval 'hl.config({render={jit_profile=0}})'`
for upstream scheduling, then set it back to 1. Remove
`inputs.hyprland-jit.nixosModules.default` from `nixos/aurora.nix` to build
without the patch. Standalone Linux can use `nix build .#hyprland-jit`.

GitHub CLI writes login state to `$XDG_STATE_HOME/gh` on NixOS. Start a fresh
login shell after switching before running `gh auth login`. Do not put tokens,
`hosts.yml` or the writable gh directory in this checkout.

### Linux Nix CLI and daemon (non-NixOS)

Other Linux distributions pin **Nix 2.35.4**, using the exact official release store paths in
`nix/linux-nix.nix`, independently of the Nixpkgs revision. The installer
does not manage the macOS daemon.

`build` downloads the pinned Linux closure through the normal signed binary
cache and builds the Home Manager generation. It does **not** install a system
or user profile, bootstrap missing Nix, restart services, or request sudo.
Run `switch` if Nix is not installed yet.

On Linux, the existing `switch` confirmation also authorizes the Nix transition:

1. Reject a newer CLI, user/system profile Nix, or running daemon rather than
   downgrade it. Unrecognised version formats fail closed.
2. Build the Home Manager generation before changing the host.
3. If needed, use sudo to install the exact release into the official legacy
   system profile, preserving other entries (such as CA certificates). This is
   the same exact-path `nix-env --install` operation used by `nix upgrade-nix`,
   without its `--no-sandbox` flag. Trust and sandbox settings are not changed.
4. Retain the old entire system profile as a GC root under
   `/nix/var/nix/gcroots/dots-nix-rollbacks/<timestamp>-<pid>/profile`, and back
   up any previous `90-dots-nix.conf` drop-in alongside it. Print this rollback
   point before changing the profile.
5. Require an idle systemd daemon with `KillMode=process`. Any daemon child
   (including an idle connected client) aborts the transition: close clients and
   retry. Stop the socket/listener, check for racing workers, and write
   `/etc/systemd/system/nix-daemon.service.d/90-dots-nix.conf` so `ExecStart`
   follows the system profile instead of the installer's old hardcoded store
   path. Reload systemd, start **only** the Nix socket and wait for completion,
   then start the Nix service in a separate command. Racing workers
   are not killed; they cause an abort and restoration of the previous profile.
6. Activate Home Manager, including Nix in the Linux user profile, and verify
   the user CLI and the running daemon both report 2.35.4. Existing Zsh
   registration/login-shell behavior is unchanged.

Linux `switch` accepts a system profile pointing directly to a Nix store package
when the system CLI and running daemon both match the pinned version. Upgrades
require a legacy profile. Both paths require active `nix-daemon.service` and
`nix-daemon.socket`. Modern `nix profile` environments are unsupported by this transition.
The idle checks are conservative, not a global lock against other administrators
or new clients. Failed pre-start transitions attempt restoration, stopping only
any remaining listener before starting the old socket and then service. Once
socket startup is attempted, failures retain the new profile/drop-in and the
rollback point for manual recovery: socket activation may already have launched
the new daemon even when a start command reports failure. The installer does
not automatically roll back or restart after that boundary, avoiding mixed
versions and interruption of new builds. If Home Manager activation fails after the system
transition, the verified upgraded daemon and its rollback point remain in place.

After a successful switch, open a new login session and verify:

```sh
~/.nix-profile/bin/nix --version
/nix/var/nix/profiles/default/bin/nix --version
~/.nix-profile/bin/nix store info --store daemon --json
```

For manual system rollback, first ensure Nix clients/builds are idle, then stop
only Nix in order: `sudo systemctl stop nix-daemon.socket && sudo systemctl stop
nix-daemon.service`. Use the printed `sudo .../bin/nix-env --profile /nix/var/nix/profiles/default --set
.../profile` command, restore the saved `daemon.conf` to the drop-in above (or
remove that drop-in if there was no backup), then run `sudo systemctl
daemon-reload`, then `sudo systemctl start nix-daemon.socket && sudo systemctl
start nix-daemon.service`. Do not combine the two starts into a multi-unit
command: the listener may start before the socket can bind. Inspect both units
if either start fails; do not blindly roll back a potentially running daemon.
The user profile is a separate Home Manager generation; roll it back separately
if desired. Rollback GC roots are deliberately retained until manually removed.

Installer behavior can be checked on Linux without touching real profiles or
services: `python3 tests/test_install.py` and `python3 tests/test_linux_nix.py`.

### Default development tools

Aster follows its default branch. Lorri follows `fix/native-cached-export-watch-resume`
and tmux follows `kitty-keys` to retain the fork-specific changes. Rust and Cargo
use the latest stable toolchain in the locked `rust-overlay`. To refresh just
these inputs, run `nix flake update aster lorri tmux-src rust-overlay`, then
`./install.sh build` before switching. Commit `flake.lock` to share the exact revisions.

The Rust toolchain also includes matching rustfmt and Clippy components, plus
the `aarch64-linux-android` and `wasm32-unknown-unknown` target standard libraries.

Nix installs `libiconv`. On macOS, the default Clang wrapper includes its header
and library paths, so ordinary Cargo builds can link `-liconv` without a project
shell. These flags belong to that compiler wrapper, not global environment
variables; project-specific compilers retain their own configuration.

After switching, check the installed toolchain:

```sh
python3 tests/test_toolchain.py
```

To check a generation before activation, set `DOTS_TEST_BIN` to its
`home-path/bin` directory when running the test.

### fix (still)
---
Maybe switch to typst instead of latex/word/markdown? Needs proper snippets and I don't know if they exist, but a vimtex replacement exists [here](https://github.com/niuiic/typst-preview.nvim)
