#!/usr/bin/env bash
# Start a sandbox: run.sh gvisor|no-gvisor PROJECT_DIR [CMD...]
# Delete the kept /tmp of a project: run.sh clean-tmp PROJECT_DIR
# Has to work with the bash 3.2 that ships with macOS.
set -euo pipefail
unset CDPATH

die() { echo "error: $*" >&2; exit 1; }

# Linux uses rootless podman, macOS docker in Colima. See the Makefile.
if [ "$(uname -s)" = Linux ]; then
    [ "$(id -u)" != 0 ] || die "run this as your normal user, not as root"
    engine=(podman)
    unreachable="podman does not work, see: podman info"
else
    engine=(docker --context "$CONTEXT")
    unreachable="cannot reach docker context '$CONTEXT', run: colima start"
fi

probe_engine=("${engine[@]}")

runtime="$1"
dir="$(cd "$2" 2>/dev/null && pwd -P)" || die "no such directory: $2"
shift 2
case "$dir" in
    /|"$(cd "$HOME" && pwd -P)") die "refusing to expose all of $dir, use a project directory" ;;
esac

"${engine[@]}" info >/dev/null 2>&1 || die "$unreachable"
# Claude keeps working files in /tmp, which would be lost with the container (and gVisor
# would hold it in memory). One volume per project, since every project is /w inside.
tmp_volume="$IMAGE-tmp-$(basename "$dir" | tr -c 'a-zA-Z0-9\n' -)-$(printf %s "$dir" | git hash-object --stdin | cut -c1-12)"
if [ "$runtime" = clean-tmp ]; then
    exec "${engine[@]}" volume rm "$tmp_volume"
fi

"${engine[@]}" image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE not found, run: make build"

# gVisor has its own network stack, which docker's embedded DNS does not work with, so the
# sandbox gets the proxy's address through /etc/hosts.
proxy_ip="$("${engine[@]}" inspect -f "{{if .State.Running}}{{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}}{{end}}" "$PROXY" 2>/dev/null)" || true
case "$proxy_ip" in
    [0-9]*) ;;
    *) die "proxy is not running, run: make proxy-up (if it keeps failing: make proxy-logs)" ;;
esac

args=(--rm -i
    --network "$NETWORK"
    --add-host "$PROXY:$proxy_ip"
    --cap-drop=ALL
    --security-opt no-new-privileges
    -e "HTTP_PROXY=http://$PROXY:3128" -e "http_proxy=http://$PROXY:3128"
    -e "HTTPS_PROXY=http://$PROXY:3128" -e "https_proxy=http://$PROXY:3128"
    -e "NO_PROXY=localhost,127.0.0.1" -e "no_proxy=localhost,127.0.0.1"
    -e "TERM=${TERM:-xterm-256color}"
    -e "COLORTERM=${COLORTERM:-}"
    # The only host directory in the sandbox. With --mount, docker reports an error when
    # the Colima VM cannot see it, where -v would silently create an empty directory.
    --mount "type=bind,source=$dir,target=/w"
    --mount "type=volume,source=$tmp_volume,target=/tmp"
    # Go, Cargo, npm and OpenTofu downloads, shared by all sandboxes.
    --mount "type=volume,source=$CACHE_VOLUME,target=/home/agent/.cache")

if [ -t 0 ]; then args+=(-t); fi

[ "$runtime" = gvisor ] || echo "warning: running without gVisor, isolation is weaker" >&2
no_gvisor="gVisor is not enabled, run: make install-gvisor"

if [ "${engine[0]}" = podman ]; then
    # Keep the host user's uid in the sandbox, and let SELinux hosts access the project
    # without relabeling its files. Podman would also copy the host's proxy variables in.
    user_args=(--userns=keep-id --security-opt label=disable --http-proxy=false)
    if [ "$runtime" = gvisor ]; then
        runsc="$(podman volume inspect -f '{{.Mountpoint}}' "$GVISOR_VOLUME" 2>/dev/null)/runsc" || die "$no_gvisor"
        [ -x "$runsc" ] || die "$no_gvisor"
        # runsc cannot configure cgroups under rootless podman, so podman's own limits would
        # be ignored. A systemd scope around it applies them instead.
        engine=(podman --runtime "$runsc" --runtime-flag=ignore-cgroups)
        limits=(systemd-run --user --scope --quiet
            -p MemoryMax=8G -p CPUQuota=400% -p TasksMax=4096 --)
        if "${limits[@]}" true >/dev/null 2>&1; then
            engine=("${limits[@]}" "${engine[@]}")
        else
            echo "warning: systemd-run --user does not work here, no memory or CPU limits" >&2
        fi
    else
        args+=(--memory=8g --cpus=4 --pids-limit=4096)
    fi
else
    # Apple's virtiofs shows every file as owned by whoever looks at it. gVisor looks as
    # root, so inside the sandbox the project belongs to root and no other user can write to
    # it. So be root, but only root of gVisor's own kernel, and with nothing but the three
    # capabilities to use files regardless of their owner. On the Mac, files that the sandbox
    # creates still belong to the macOS user.
    user_args=(-u 0:0 --cap-add=CHOWN --cap-add=DAC_OVERRIDE --cap-add=FOWNER
        -e HOME=/home/agent
        # Claude Code refuses --dangerously-skip-permissions as root without this.
        -e IS_SANDBOX=1)
    # Memory and CPU are limited by the size of the Colima VM.
    args+=(--pids-limit=4096)
    if [ "$runtime" = gvisor ]; then
        # shellcheck disable=SC2016
        "${engine[@]}" info -f '{{range $name, $_ := .Runtimes}}{{println $name}}{{end}}' |
            grep -x runsc >/dev/null || die "$no_gvisor"
        user_args+=(--runtime=runsc)
    fi
fi
args+=("${user_args[@]}")

# Claude's settings, login and history: by default a volume, separate from ~/.claude on the
# host. SANDBOX_CLAUDE_DIR shares a host directory instead; see the README for the risk.
if [ -n "${SANDBOX_CLAUDE_DIR:-}" ]; then
    claude_dir="${SANDBOX_CLAUDE_DIR/#\~\//$HOME/}"
    claude_dir="$(cd "$claude_dir" 2>/dev/null && pwd -P)" ||
        die "SANDBOX_CLAUDE_DIR: no such directory: $SANDBOX_CLAUDE_DIR"

    # Colima only passes on the directories in its own mount list. For others, docker may
    # find a directory of the same name inside the VM and use that without complaint. So
    # leave a file here, and see whether a container can find it and write to it.
    probe="$(mktemp "$claude_dir/.sandbox-probe.XXXXXX")" || die "cannot write to $claude_dir"
    trap 'rm -f "$probe"' EXIT
    probe_args=(--rm --network none --cap-drop=ALL "${user_args[@]}"
        --mount "type=bind,source=$claude_dir,target=/probe")
    if [ "$(uname -s)" = Linux ]; then
        hint="check the owner and permissions of the directory"
    else
        hint="run 'colima stop && colima start --edit' and add under mounts:
  - location: $claude_dir
    writable: true"
    fi
    status=0
    # shellcheck disable=SC2016
    "${probe_engine[@]}" run "${probe_args[@]}" "$IMAGE" \
        sh -c 'test -e "/probe/$1" || exit 3; echo ok > "/probe/$1" || exit 4' \
        sh "${probe##*/}" >/dev/null 2>&1 || status=$?
    rm -f "$probe"
    trap - EXIT
    case "$status" in
        0) ;;
        4) die "$claude_dir is read-only for the sandbox; $hint" ;;
        *) die "$claude_dir is not visible to the sandbox; $hint" ;;
    esac
    args+=(--mount "type=bind,source=$claude_dir,target=/home/agent/.claude")
else
    args+=(--mount "type=volume,source=$CLAUDE_VOLUME,target=/home/agent/.claude")
fi

# Commit identity only; no other git config or credentials from the host.
if name="$(git config --global user.name)"; then
    args+=(-e "GIT_AUTHOR_NAME=$name" -e "GIT_COMMITTER_NAME=$name")
fi
if email="$(git config --global user.email)"; then
    args+=(-e "GIT_AUTHOR_EMAIL=$email" -e "GIT_COMMITTER_EMAIL=$email")
fi

# The owner of /w can differ from the sandbox user (see above), which git would refuse.
args+=(-e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/w)

exec "${engine[@]}" run "${args[@]}" "$IMAGE" "$@"
