# Official release fallback-paths.nix, vendored so switches cannot drift:
# https://releases.nixos.org/nix/nix-2.35.4/fallback-paths.nix
# install.sh realises these paths through the normal signed binary cache before
# Home Manager evaluates lib.toDerivation (which requires --impure).
{
  aarch64-linux = "/nix/store/yv1zf3y6all4j99aad30cb8i55dw9zmp-nix-2.35.4";
  x86_64-linux = "/nix/store/jsx1mm71yz1n5k4zybqlsmajp416c5iy-nix-2.35.4";
}
