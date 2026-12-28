# agent-sandbox

A Nix flake that builds the `agent-sandbox` command and the container image it runs. The README
describes usage and the security model; read it before changing either.

## Layout

- `config.nix`: allowed domains and tools in the image. Most requests need only this file.
- `flake.nix`: also has `lib.mkAgentSandbox`, with which other flakes add domains and tools.
- `nix/image.nix`: the image, also used for the proxy. Ubuntu, with everything else from Nix.
- `nix/squid-conf.nix`: config of the proxy.
- `nix/cli.nix`: wraps `scripts/agent-sandbox.sh`, the command itself, which runs on the host.
- `scripts/verify.sh`: checks the isolation, from inside the sandbox.

## Checking a change

Nix only sees files that git tracks, so `git add` new files first.

```bash
nix fmt -- flake.nix config.nix nix/*.nix
nix build .                                           # also runs shellcheck on the command
nix eval .#packages.aarch64-darwin.default.drvPath    # the other platforms still evaluate
nix eval .#packages.x86_64-linux.default.drvPath
nix build .#image                                     # Linux only
```

Changes to the image, the network or how containers start also need
`agent-sandbox setup && agent-sandbox verify <project>`, where every line must say `ok`. Ask
before running that: it restarts the proxy that open sandboxes use. None of this works inside
the sandbox, which has no Nix and no container engine. If you could not test something, say so.

## Rules

- **Do not weaken the isolation** to make something work: no added capabilities, privileged
  mode, engine socket, extra host mounts or direct network access. If a task seems to need it,
  explain the trade-off and ask.
- A new boundary gets a check in `scripts/verify.sh`. A change to what is protected also goes
  into the README, including what is *not* protected.
- Both platforms count: Docker in Colima without gVisor on macOS, rootless Podman with gVisor
  on Linux. Keep differences behind `is_linux`.
- Docker's embedded DNS does not work with gVisor. The sandbox finds the proxy through
  `--add-host`.
- On macOS only directories in Colima's mount list exist in the VM, and the Nix store is not
  one of them. Pass files to containers with `cp` or stdin, not with a mount.
- In `nix/image.nix`, refer to files of this repo with `own`. A plain path rebuilds the image
  on every change to the repo.
- The image tag comes from the image's derivation, and has to be the same when evaluated on a
  Mac and on Linux.
- Versions are pinned by `flake.lock`. Update it only when asked: `nix flake update
  nixpkgs-claude` for Claude Code alone.

## Public repo

- No keys, internal URLs, company names or personal paths, also not in examples or history.
- Commit messages: a short summary, then why. Do not mention AI tools or add co-author lines
  for them, in commits or in pull requests.
- Push to a branch and leave merging to the owner.
