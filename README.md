# Agent sandbox: Claude Code on macOS with Colima

Runs Claude Code in a locked-down container. A port of
[nvvu/agent-sandbox](https://github.com/nvvu/agent-sandbox) (Podman on Linux) to Docker in
Colima.

## Setup

Requires `brew install colima docker docker-buildx`, a running Colima, and `make` (Xcode command line
tools). Your projects must be inside a directory that Colima mounts as writable. This repo
itself does not need to be, but its path must not contain spaces.

```bash
make setup
```

This builds the image, starts the proxy and downloads gVisor. It ends by printing a few
lines to put in your Colima config (`colima stop && colima start --edit`). Then:

```bash
make verify DIR=~/code/my-project
```

## Daily use

```bash
alias sandbox='make -f ~/agent-sandbox/Makefile'   # in ~/.zshrc

cd ~/code/my-project
sandbox run
```

Run `claude` inside, and `/login` the first time. The login is kept in a docker volume, so
it survives restarts. `exit` destroys the sandbox. `make` lists the other commands.

If Colima runs under another profile, set `CONTEXT=colima-<profile>`.

## What isolates the agent

| Layer | What it does |
|---|---|
| Colima VM | The agent never runs on the macOS kernel. The VM sees only the directories you mount. |
| gVisor | The agent's system calls go to a user-space kernel, not to the VM's Linux kernel. |
| Container | Unprivileged user, no capabilities. The only macOS directory inside is the project, at `/w`. |
| Network | No route out except a Squid proxy that allows only the domains in `squid.conf`. |

## What it does not protect against

- **The project itself.** The agent can change everything in it, including `.git/hooks`,
  `package.json` scripts and Makefiles, which run on your Mac when you use them there.
  Review changes before running things on the host. `.env` files in it are readable.
- **Data leaving through allowed domains.** GitHub and npm accept uploads, so the allowlist
  limits where data can go but does not stop it. Remove the domains you do not need.
- **The Claude login** inside the sandbox, which the agent can read.
- **A full escape** through both gVisor and the container would reach every directory your
  Colima VM mounts, and your other containers. Keep the mount list short.

`git push` does not work inside: no GitHub credentials are passed in. Push from the Mac.

## Changing things

- **Allowed domains**: edit `squid.conf`, then `make proxy-up`. `make proxy-logs` shows what
  the agent contacts, and what was denied.
- **Tools in the image, or updating Claude Code**: edit `Dockerfile`, then `make build`.
- **Fish config**: edit `config.fish`, then `make build`.
- **Updating gVisor**: `make install-gvisor`.

## Troubleshooting

- `bind source path does not exist`: the project is not inside a directory Colima mounts.
- Processes get killed: the VM is short of memory; give it more with
  `colima stop && colima start --memory 8`.
- Errors that only happen with gVisor: compare with `make run-no-gvisor`.
- gVisor stops working after `docker volume prune -a`: that deleted it (and the Claude
  login), run `make install-gvisor` again.
