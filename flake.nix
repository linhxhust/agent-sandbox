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

      # config.nix, with the additions of whoever uses this flake.
      configWith =
        { extraAllowedDomains, extraPackages }:
        let
          base = import ./config.nix;
          find =
            pkgs: name:
            lib.attrByPath (lib.splitString "." name) (throw "agent-sandbox: no package '${name}' in nixpkgs")
              pkgs;
        in
        {
          allowedDomains = lib.unique (base.allowedDomains ++ extraAllowedDomains);
          packages = pkgs: base.packages pkgs ++ map (find pkgs) extraPackages;
        };

      # Only in the copy of this repo that nix/cli.nix makes when there are extra packages.
      # `agent-sandbox setup` evaluates the image from that copy, where it cannot get arguments.
      savedExtraPackages = lib.optionals (builtins.pathExists ./extra-packages.json) (
        lib.importJSON ./extra-packages.json
      );

      # The sandbox is a Linux image, also on a Mac.
      linuxFor = {
        aarch64-darwin = "aarch64-linux";
        aarch64-linux = "aarch64-linux";
        x86_64-linux = "x86_64-linux";
      };

      imageFor =
        system: extraPackages:
        import ./nix/image.nix {
          config = configWith {
            inherit extraPackages;
            extraAllowedDomains = [ ];
          };
          pkgs = nixpkgs.legacyPackages.${system};
          claude-code =
            (import nixpkgs-claude {
              inherit system;
              config.allowUnfreePredicate = p: lib.getName p == "claude-code";
            }).claude-code;
        };

      mkAgentSandbox =
        {
          system,
          extraAllowedDomains ? [ ],
          extraPackages ? [ ],
        }:
        import ./nix/cli.nix {
          inherit extraPackages;
          config = configWith { inherit extraAllowedDomains extraPackages; };
          pkgs = nixpkgs.legacyPackages.${system};
          image = imageFor linuxFor.${system} extraPackages;
          src = self;
        };
    in
    {
      # The command with additions to config.nix, for use from another flake. Packages are
      # names, such as "kubectl", since the image is evaluated again where it is built.
      lib = { inherit mkAgentSandbox; };

      packages = lib.mapAttrs (
        system: linux:
        {
          default = mkAgentSandbox { inherit system; };
        }
        // lib.optionalAttrs (system == linux) { image = imageFor linux savedExtraPackages; }
      ) linuxFor;

      formatter = lib.mapAttrs (system: _: nixpkgs.legacyPackages.${system}.nixfmt) linuxFor;
    };
}
