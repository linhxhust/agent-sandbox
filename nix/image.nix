# The image for the sandbox and for the proxy: Ubuntu, with everything else from Nix.
# The result is a script that writes the image to stdout.
{
  pkgs,
  config,
  claude-code,
}:
let
  inherit (pkgs) lib;

  # A file of this repo by its own content, so that other changes do not rebuild the image.
  own = path: builtins.path { inherit path; };

  # https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/SHA256SUMS
  ubuntuTarball = pkgs.fetchurl (
    {
      x86_64-linux = {
        url = "https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-amd64.tar.gz";
        sha256 = "e77b6f10c2590cef872b33ee9f635a0e3fd1f57fb074c0e52b5c7f56147a0c86";
      };
      aarch64-linux = {
        url = "https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz";
        sha256 = "a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2";
      };
    }
    .${pkgs.stdenv.hostPlatform.system}
  );

  # The tarball is a plain root directory; this wraps it as an image with one layer.
  ubuntu = pkgs.runCommand "ubuntu-image.tar" { } ''
    mkdir image && cd image
    gunzip -c ${ubuntuTarball} > layer.tar
    diff_id=$(sha256sum layer.tar | cut -d' ' -f1)
    cat > config.json <<JSON
    {"architecture":"${pkgs.go.GOARCH}","os":"linux","config":{},"rootfs":{"type":"layers","diff_ids":["sha256:$diff_id"]},"history":[{"created_by":"ubuntu-base"}]}
    JSON
    echo '[{"Config":"config.json","RepoTags":["ubuntu-base:24.04"],"Layers":["layer.tar"]}]' > manifest.json
    tar --sort=name --mtime=@1 --owner=0 --group=0 -cf $out manifest.json config.json layer.tar
  '';

  tools = pkgs.buildEnv {
    name = "sandbox-tools";
    paths = config.packages pkgs ++ [ claude-code ];
    pathsToLink = [
      "/bin"
      "/share/fish"
    ];
  };

  cache = "/home/agent/.cache";
  env = {
    CLAUDE_CONFIG_DIR = "/home/agent/.claude";
    DISABLE_AUTOUPDATER = "1";
    # Node ignores HTTPS_PROXY unless told otherwise.
    NODE_USE_ENV_PROXY = "1";
    HOME = "/home/agent";
    SHELL = "/opt/tools/bin/fish";
    LANG = "C.UTF-8";
    # GOTOOLCHAIN=local keeps a go.mod from replacing the pinned Go with a downloaded one.
    # Downloads and build caches go to ~/.cache, a volume that outlives the sandbox.
    GOTOOLCHAIN = "local";
    GOPATH = "${cache}/go";
    CARGO_HOME = "${cache}/cargo";
    npm_config_cache = "${cache}/npm";
    npm_config_prefix = "${cache}/npm-global";
    TF_PLUGIN_CACHE_DIR = "${cache}/tofu-plugins";
    CHECKPOINT_DISABLE = "1";
    PATH = "${cache}/go/bin:${cache}/cargo/bin:${cache}/npm-global/bin:/opt/tools/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
  };
in
pkgs.dockerTools.streamLayeredImage {
  name = "agent-sandbox";
  tag = "latest";
  fromImage = ubuntu;
  maxLayers = 100;

  # Only this script's own files; the packages are layers of their own, found through the
  # links to them. Ubuntu's /bin is a link, so nothing may be put there.
  fakeRootCommands = ''
    mkdir -p opt etc/ssl/certs w home/agent/.claude \
      home/agent/.config/fish home/agent/.cache/tofu-plugins
    ln -s ${tools} opt/tools
    ln -s ${pkgs.squid} opt/squid
    ln -s ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt etc/ssl/certs/ca-certificates.crt
    install -m 644 ${own ../fish/config.fish} home/agent/.config/fish/config.fish

    tar -xzf ${ubuntuTarball} --wildcards '*etc/passwd' '*etc/group'
    echo 'agent:x:1000:1000::/home/agent:/opt/tools/bin/fish' >> etc/passwd
    echo 'agent:x:1000:' >> etc/group
    chown -R 1000:1000 w home/agent
  '';

  config = {
    Env = lib.mapAttrsToList (name: value: "${name}=${value}") env;
    User = "1000:1000";
    WorkingDir = "/w";
    Cmd = [ "/opt/tools/bin/fish" ];
  };
}
