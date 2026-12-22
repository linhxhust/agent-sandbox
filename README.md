# Agent sandbox: Claude Code on macOS and Linux

Runs Claude Code in a locked-down container under gVisor. Based on
[nvvu/agent-sandbox](https://github.com/nvvu/agent-sandbox).

| | macOS | Linux |
|---|---|---|
| Container engine | Docker in Colima | rootless Podman |
| Between the sandbox and your machine | gVisor + container + VM | gVisor + container |

The commands are the same on both.

## Setup

The path of this repo must not contain spaces.

**macOS** needs `brew install colima docker docker-buildx`, a running Colima, and `make`
(Xcode command line tools). Your projects must be inside a directory that Colima mounts as
writable; this repo does not need to be. If Colima runs under another profile, set
`CONTEXT=colima-<profile>`.

**Linux** needs `podman` (4.9 or newer), `make` and `git`. Run everything as your normal
user, never with `sudo`. Your user needs entries in `/etc/subuid` and `/etc/subgid`, which
most distributions create for you.

```bash
make setup
```

This builds the image, starts the proxy and downloads gVisor. On macOS it ends by printing a
few lines to put in your Colima config (`colima stop && colima start --edit`). Then:

```bash
make verify DIR=~/code/my-project
```

Every line should say `ok`.

## Daily use

```bash
alias sandbox='make -f ~/agent-sandbox/Makefile'   # in your shell config

cd ~/code/my-project
sandbox run
```

Run `claude` inside, and `/login` the first time. The login is kept in a volume, so it
survives restarts. `make` lists the other commands.

`exit` destroys the container, and so does stopping it. What is kept: the project, Claude's
login and history (continue with `claude --continue`), dependency caches, and `/tmp`, which
each project has its own volume for. Everything else is lost, such as packages installed by
hand and running processes. `make clean-tmp DIR=path` empties a project's `/tmp`.

On Linux, run `make proxy-up` after a reboot: rootless Podman has no daemon that would
restart the proxy.

## Sharing ~/.claude with the host

By default the sandbox has its own Claude config, in a volume. To use the one on your
machine instead, with your `CLAUDE.md`, settings, skills and history, put this in your shell
config:

```bash
export SANDBOX_CLAUDE_DIR="$HOME/.claude"
```

On macOS, Colima also has to share that directory. Run `colima stop && colima start --edit`
and add it to the list you already have:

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

Node.js, npm, Go, Rust (with cargo, clippy and rustfmt) and OpenTofu are installed at the
exact versions set at the top of the `Dockerfile`, and checked against pinned checksums. To
change one, edit its version and checksums there, then `make build`. Claude Code itself is
not pinned: `make build` installs the latest.

- Go does not switch versions on its own (`GOTOOLCHAIN=local`): a `go.mod` that asks for a
  newer Go fails with an error instead.
- There is no `rustup`, so `rust-toolchain.toml` files are ignored.
- Dependencies are cached in the `agent-sandbox-cache` volume, shared by all your sandboxes.
- OpenTofu has no cloud credentials, and cloud APIs are not in `squid.conf`. So `init`,
  `validate` and `fmt` work, but `plan` and `apply` against a real cloud do not. That is
  deliberate; think twice before adding them.

## What isolates the agent

| Layer | What it does |
|---|---|
| Colima VM (macOS) | The agent never runs on the macOS kernel. The VM sees only the directories you mount. |
| Rootless Podman (Linux) | Nothing runs as root on the host. |
| gVisor | The agent's system calls go to a user-space kernel, not to the real Linux kernel. |
| Container | No capabilities that reach outside. The only host directory inside is the project, at `/w`. |
| Network | No route out except a Squid proxy that allows only the domains in `squid.conf`. |

On macOS you are `root` inside the sandbox. That is root of gVisor's own kernel, with only the
capabilities to read and write files whatever their owner. It is needed because Apple's
virtiofs reports every file as owned by whoever accesses it, which for gVisor is root. Files
the sandbox creates belong to your macOS user.

## What it does not protect against

- **The project itself.** The agent can change everything in it, including `.git/hooks`,
  `package.json` scripts and Makefiles, which run on your machine when you use them there.
  Review changes before running things on the host. `.env` files in it are readable.
- **Data leaving through allowed domains.** GitHub and npm accept uploads, so the allowlist
  limits where data can go but does not stop it. Remove the domains you do not need.
- **The Claude login** inside the sandbox, which the agent can read.
- **A full escape** through both gVisor and the container. On macOS that would reach every
  directory your Colima VM mounts, and your other containers; keep the mount list short. On
  Linux it would reach everything your user can read, including `~/.ssh`. So do not use
  `make run-no-gvisor` for real work there.

`git push` does not work inside: no GitHub credentials are passed in. Push from the host.

## Changing things

- **Allowed domains**: edit `squid.conf`, then `make proxy-up`. `make proxy-logs` shows what
  the agent contacts, and what was denied.
- **Tools in the image, or updating Claude Code**: edit `Dockerfile`, then `make build`.
- **Fish config**: edit `config.fish`, then `make build`.
- **Updating gVisor**: `make install-gvisor`.

## Troubleshooting

- `bind source path does not exist` (macOS): the project is not inside a directory Colima
  mounts.
- Processes get killed: on macOS the VM is short of memory; give it more with
  `colima stop && colima start --memory 8`. On Linux the limit is 8 GB, set in
  `scripts/run.sh`.
- `no memory or CPU limits` (Linux): there is no systemd user session. The isolation is not
  affected, but the sandbox can use all of the machine's memory.
- Errors that only happen with gVisor: compare with `make run-no-gvisor`.
- gVisor stops working after a `volume prune`: that deleted it (and the Claude login), run
  `make install-gvisor` again.
