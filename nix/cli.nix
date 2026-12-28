# The `agent-sandbox` command, which runs on the host.
{
  pkgs,
  config,
  image,
  src,
  extraPackages,
}:
let
  inherit (pkgs) lib;
  inherit (pkgs.stdenv.hostPlatform) isLinux;
  # Changes whenever the image would, so that `run` can tell that it has to be rebuilt.
  imageTag = builtins.substring 11 12 (builtins.unsafeDiscardStringContext image.drvPath);
  # `setup` builds the image from this source, so it has to know the extra packages too.
  srcWithExtras = pkgs.runCommand "agent-sandbox-src" { } ''
    cp -r ${src} $out
    chmod u+w $out
    cp ${pkgs.writeText "extra-packages.json" (builtins.toJSON extraPackages)} $out/extra-packages.json
  '';
  settings = {
    IMAGE = "agent-sandbox:${imageTag}";
    SRC = if extraPackages == [ ] then src else srcWithExtras;
    SQUID_CONF = pkgs.writeText "squid.conf" (import ./squid-conf.nix { inherit lib config; });
    # Builds the image on a Mac. The volume with its store is named after the version.
    BUILDER = "docker.io/nixos/nix:2.36.1@sha256:c6d705b3a31501522d4492c4c136d785618a593ea0f30a6be1cbf3e5d8e0fc90";
    BUILDER_VOLUME = "agent-sandbox-nix-2.36.1";
  }
  // lib.optionalAttrs isLinux { RUNSC = "${pkgs.gvisor}/bin/runsc"; };
in
pkgs.writeShellApplication {
  name = "agent-sandbox";
  runtimeInputs = with pkgs; [
    coreutils
    git
    gnugrep
    gnused
    gnutar
  ];
  text = ''
    ${lib.toShellVars settings}
    ${builtins.readFile ../scripts/agent-sandbox.sh}
  '';
}
