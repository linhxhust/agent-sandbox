{
  description = "Sandbox for Claude Code on macOS and Linux";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # Only for Claude Code, so that it can be updated without touching the toolchains:
    #   nix flake update nixpkgs-claude
    nixpkgs-claude.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixpkgs-claude,
    }:
    let
      inherit (nixpkgs) lib;
      config = import ./config.nix;

      # The sandbox is a Linux image, also on a Mac.
      linuxFor = {
        aarch64-darwin = "aarch64-linux";
        aarch64-linux = "aarch64-linux";
        x86_64-linux = "x86_64-linux";
      };

      imageFor =
        system:
        import ./nix/image.nix {
          inherit config;
          pkgs = nixpkgs.legacyPackages.${system};
          claude-code =
            (import nixpkgs-claude {
              inherit system;
              config.allowUnfreePredicate = p: lib.getName p == "claude-code";
            }).claude-code;
        };
    in
    {
      packages = lib.mapAttrs (
        system: linux:
        {
          default = import ./nix/cli.nix {
            inherit config;
            pkgs = nixpkgs.legacyPackages.${system};
            image = imageFor linux;
            src = self;
          };
        }
        // lib.optionalAttrs (system == linux) { image = imageFor linux; }
      ) linuxFor;

      formatter = lib.mapAttrs (system: _: nixpkgs.legacyPackages.${system}.nixfmt) linuxFor;
    };
}
