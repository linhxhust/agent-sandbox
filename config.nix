# Everything you are likely to change. Apply it with: agent-sandbox setup
{
  # The only hosts the sandbox can reach. A leading dot includes subdomains.
  allowedDomains = [
    # Claude
    ".anthropic.com"
    ".claude.ai"
    ".claude.com"
    # Git hosting
    ".github.com"
    ".githubusercontent.com"
    # Go
    ".golang.org"
    ".go.dev"
    "storage.googleapis.com"
    # Rust crates
    ".crates.io"
    # OpenTofu registry (providers themselves are downloaded from GitHub)
    ".opentofu.org"
    # Python
    ".pypi.org"
    ".files.pythonhosted.org"
    # npm
    ".npmjs.org"
    ".npmjs.com"
  ];

  # Tools in the sandbox, on top of Ubuntu 24.04. Find more at https://search.nixos.org.
  # flake.lock pins the exact versions.
  packages =
    pkgs: with pkgs; [
      # Toolchains
      nodejs_26
      go_1_27
      cargo
      rustc
      clippy
      rustfmt
      opentofu
      python3
      gcc
      gnumake
      pkg-config

      # Command line
      bzip2
      curl
      fd
      file
      fish
      git
      jq
      less
      patch
      procps
      ripgrep
      tree
      unzip
      which
      xz
    ];
}
