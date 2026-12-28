# Agent sandbox: Claude Code on macOS and Linux

Runs Claude Code in a locked-down container. Everything is built and pinned with
Nix. Based on [nvvu/agent-sandbox](https://github.com/nvvu/agent-sandbox).

| | macOS (Apple silicon) | Linux |
|---|---|---|
| Container engine | Docker in Colima | rootless Podman |
| Between the sandbox and your machine | container + VM | container + gVisor |

## Setup

You need Nix. The commands below assume that flakes are enabled; if not, add
`experimental-features = nix-command flakes` to `~/.config/nix/nix.conf`.

- **macOS** also needs a running Colima with at least 4 GB of memory, and the `docker` command.
  Your projects must be inside a directory that Colima mounts as writable. For a profile other
  than the default, set `CONTEXT=colima-<profile>`.
- **Linux** also needs `podman` (4.9 or newer), and entries for your user in `/etc/subuid` and
  `/etc/subgid`, which most distributions create. Run everything as your normal user.

Then, in this directory:

```bash
nix profile install .
agent-sandbox setup
agent-sandbox verify ~/code/my-project
```

Every line of `verify` should say `ok`. The first `setup` downloads a few GB. A Mac cannot
build Linux packages, so there it runs Nix in a container in Colima.

## Daily use

```bash
cd ~/code/my-project
agent-sandbox run
```

Run `claude` inside, and `/login` the first time. The login is kept in a volume, so it survives
restarts. `agent-sandbox` lists the other commands.

`exit` destroys the container, and so does stopping it. What is kept: the project, Claude's
login and history (continue with `claude --continue`), dependency caches, and `/tmp`, which
each project has its own volume for. `agent-sandbox clean-tmp` empties a project's `/tmp`.

On Linux, run `agent-sandbox proxy-up` after a reboot: rootless Podman has no daemon that would
restart the proxy.

## Changing things

The allowed domains and the tools in the sandbox are in `config.nix`, the shell config is
`fish/config.fish`. After a change, in this directory:

```bash
nix profile upgrade agent-sandbox
agent-sandbox setup
```

`setup` rebuilds the image only when it has to. `run` refuses to start with an outdated image
or proxy, and says so.

`flake.lock` pins every version, including Claude Code. To update, run one of these and then
the two commands above:

```bash
nix flake update nixpkgs-claude   # only Claude Code
nix flake update                  # everything
```

Nix only sees files that git tracks: `git add` new ones.

### From another flake

To add domains and tools without changing this repo, for example in a Home Manager config, install
the result of `lib.mkAgentSandbox` instead of the default package:

```nix
inputs.agent-sandbox.lib.mkAgentSandbox {
  system = "aarch64-darwin";
  extraAllowedDomains = [ ".example.com" ];
  extraPackages = [ "kubectl" "python3Packages.requests" ];
}
```

Both are added to what is in `config.nix`. Packages are names from the nixpkgs that this repo pins,
as strings. Unfree ones, such as `terraform`, are refused. Run `agent-sandbox setup` after a change, or let the other config run
`agent-sandbox setup --if-needed`, which only does something when there is a change.

## Sharing ~/.claude with the host

By default the sandbox has its own Claude config, in a volume. To use the one on your machine
instead, put `export SANDBOX_CLAUDE_DIR="$HOME/.claude"` in your shell config. On macOS, also add
it to the mounts of Colima (`colima stop && colima start --edit`):

```yaml
mounts:
  - location: ~/.claude
    writable: true
```

- **This weakens the sandbox.** The agent can then edit `~/.claude/settings.json`, and hooks
  in there are commands that Claude Code runs on your machine, outside the sandbox. It can
  also read the history of all your other projects.
- On macOS you still have to `/login` in the sandbox once, since the login on the Mac is in
  the Keychain. The sandbox login is saved as a plain file, `~/.claude/.credentials.json`.
- `~/.claude.json` (a file next to the directory) is not shared. MCP servers configured in
  it are not available in the sandbox.
- Hooks, status lines and symlinks that refer to paths on your machine do not work inside.

## Toolchains

- Go does not switch versions on its own (`GOTOOLCHAIN=local`): a `go.mod` that asks for a
  newer Go fails with an error instead.
- There is no `rustup`, so `rust-toolchain.toml` files are ignored.
- The base is Ubuntu 24.04, so ready-made Linux binaries, such as those in npm packages, run.
  Programs compiled in the sandbox link to its Nix store and run only there.
- OpenTofu has no cloud credentials, and cloud APIs are not in the allowed domains. So `init`,
  `validate` and `fmt` work, but `plan` and `apply` against a real cloud do not. That is
  deliberate; think twice before adding them.

## What isolates the agent

| Layer | What it does |
|---|---|
| Colima VM (macOS) | The agent never runs on the macOS kernel. The VM sees only the directories you mount. |
| gVisor (Linux) | The agent's system calls go to a user-space kernel, not to the real one. |
| Rootless Podman (Linux) | Nothing runs as root on the host. |
| Container | An unprivileged user without capabilities. The only host directory inside is the project, at `/w`. |
| Network | No route out except a Squid proxy that allows only the domains in `config.nix` and `extraAllowedDomains`. |

## What it does not protect against

- **The project itself.** The agent can change everything in it, including `.git/hooks`,
  `package.json` scripts and Makefiles, which run on your machine when you use them there.
  Review changes before running things on the host. `.env` files in it are readable.
- **Data leaving through allowed domains.** GitHub and npm accept uploads, so the allowlist
  limits where data can go but does not stop it. Remove the domains you do not need.
- **The Claude login** inside the sandbox, which the agent can read.
- **A bug in the Linux kernel** on macOS, where the sandbox shares the kernel of the Colima VM.
  Using one, the agent could reach every directory that Colima mounts, your other containers
  and the internet, though not macOS itself. Keep the mount list short.
- **An escape through gVisor** on Linux. It would reach everything your user can read, including
  `~/.ssh`. So do not use `agent-sandbox run-no-gvisor` for real work.

`git push` does not work inside: no GitHub credentials are passed in. Push from the host.

## Troubleshooting

- A download fails: `agent-sandbox proxy-logs` shows what was denied. Add the domain to
  `config.nix` if it should be allowed.
- `bind source path does not exist` (macOS): the project is not inside a directory Colima
  mounts.
- Random `Permission denied` errors (macOS): turn off `mountInotify` in Colima, which touches
  files as root ([colima#1258](https://github.com/abiosoft/colima/issues/1258)).
- Processes get killed: on macOS the VM is short of memory; give it more with
  `colima stop && colima start --memory 8`. On Linux the limit is 8 GB, set in
  `scripts/agent-sandbox.sh`.
- The disk of the Colima VM fills up: the volume `agent-sandbox-nix-<version>` is only a build
  cache and can be deleted.
- `no memory or CPU limits` (Linux): there is no systemd user session. The isolation is not
  affected, but the sandbox can use all of the machine's memory.
- A `volume prune` can delete Claude's login and history, and the caches.

## Coming from the Makefile version

- The `make` commands are now `agent-sandbox` commands: `make run` is `agent-sandbox run`.
- Copy your own changes from `squid.conf` to `config.nix`, and from `config.fish` to
  `fish/config.fish`. The old files are no longer used.
- The volumes are kept, so your Claude login and history are still there.
- gVisor is no longer used on macOS. You can delete the volume `agent-sandbox-gvisor`, and the
  `runsc` runtime from your Colima config.
- Intel Macs are not supported, because nixpkgs no longer supports them.
