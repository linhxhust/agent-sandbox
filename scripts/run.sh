#!/usr/bin/env bash
# Start a sandbox: run.sh gvisor|no-gvisor PROJECT_DIR [CMD...]
# Has to work with the bash 3.2 that ships with macOS.
set -euo pipefail
unset CDPATH

die() { echo "error: $*" >&2; exit 1; }
dk() { docker --context "$CONTEXT" "$@"; }

runtime="$1"
dir="$(cd "$2" 2>/dev/null && pwd -P)" || die "no such directory: $2"
shift 2
case "$dir" in
    /|"$(cd "$HOME" && pwd -P)") die "refusing to expose all of $dir, use a project directory" ;;
esac

dk info >/dev/null 2>&1 || die "cannot reach docker context '$CONTEXT', run: colima start"
dk image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE not found, run: make build"

# gVisor has its own network stack, which docker's embedded DNS does not work with, so the
# sandbox gets the proxy's address through /etc/hosts.
proxy_ip="$(dk inspect -f "{{if .State.Running}}{{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}}{{end}}" "$PROXY" 2>/dev/null)" || true
case "$proxy_ip" in
    [0-9]*) ;;
    *) die "proxy is not running, run: make proxy-up (if it keeps failing: make proxy-logs)" ;;
esac

args=(--rm -i
    --network "$NETWORK"
    --add-host "$PROXY:$proxy_ip"
    --cap-drop=ALL
    --security-opt no-new-privileges
    --pids-limit=4096
    -e "HTTP_PROXY=http://$PROXY:3128"
    -e "HTTPS_PROXY=http://$PROXY:3128"
    -e "NO_PROXY=localhost,127.0.0.1"
    -e "TERM=${TERM:-xterm-256color}"
    -e "COLORTERM=${COLORTERM:-}"
    # The only host directory in the sandbox. With --mount, docker reports an error when
    # the VM cannot see it, where -v would silently create an empty directory.
    --mount "type=bind,source=$dir,target=/w"
    # Claude's login and history: a docker volume, separate from ~/.claude on the Mac.
    --mount "type=volume,source=$CLAUDE_VOLUME,target=/home/agent/.claude")

if [ -t 0 ]; then args+=(-t); fi

if [ "$runtime" = gvisor ]; then
    # shellcheck disable=SC2016
    dk info -f '{{range $name, $_ := .Runtimes}}{{println $name}}{{end}}' | grep -x runsc >/dev/null ||
        die "gVisor is not enabled, run: make install-gvisor"
    args+=(--runtime=runsc)
else
    echo "warning: running without gVisor, isolation is weaker" >&2
fi

# Commit identity only; no other git config or credentials from the host.
if name="$(git config --global user.name)"; then
    args+=(-e "GIT_AUTHOR_NAME=$name" -e "GIT_COMMITTER_NAME=$name")
fi
if email="$(git config --global user.email)"; then
    args+=(-e "GIT_AUTHOR_EMAIL=$email" -e "GIT_COMMITTER_EMAIL=$email")
fi

exec docker --context "$CONTEXT" run "${args[@]}" "$IMAGE" "$@"
