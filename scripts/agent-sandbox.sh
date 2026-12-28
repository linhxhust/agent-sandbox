# Body of the `agent-sandbox` command. nix/cli.nix adds the shebang and options, the settings
# from config.nix as variables, and runs shellcheck on the result.
unset CDPATH

NETWORK=agent-restricted
PROXY=agent-proxy
CLAUDE_VOLUME=agent-sandbox-claude
CACHE_VOLUME=agent-sandbox-cache
TMP_VOLUME=agent-sandbox-tmp
# Marks the proxy with the config that it was started with.
CONFIG_ID="$IMAGE $SQUID_CONF"

die() { echo "error: $*" >&2; exit 1; }
warn() { echo "warning: $*" >&2; }

usage() {
    cat <<TEXT
Usage: agent-sandbox COMMAND

  setup              Build the image if needed and start the proxy. Also applies changes to
                     config.nix and updates.
  setup --if-needed  Same, but leaves everything alone when the image and the proxy are up to
                     date, for use in scripts. Otherwise the proxy is always restarted.
  run [DIR [CMD]]    Open the sandbox in a project, by default the current directory
  verify [DIR]       Check the isolation from inside the sandbox
  status             Show the image and the proxy
  proxy-up           (Re)start the proxy
  proxy-down         Stop the proxy
  proxy-logs         Follow every host that the sandbox contacts
  clean-tmp [DIR]    Delete the kept /tmp of a project
TEXT
    if is_linux; then
        echo "  run-no-gvisor ...  Same as run, without gVisor, for debugging"
    fi
}

is_linux() { [ "$(uname -s)" = Linux ]; }

# Linux: rootless podman with gVisor, since there is no VM around the containers.
# macOS: docker in Colima. The context of a profile other than the default is colima-<profile>.
if is_linux; then
    engine=(podman)
    egress_network=podman
    network_opts=()
else
    CONTEXT="${CONTEXT:-colima}"
    engine=(docker --context "$CONTEXT")
    egress_network=bridge
    # In isolated mode the VM itself has no address on the sandbox's network.
    network_opts=(-o com.docker.network.bridge.gateway_mode_ipv4=isolated)
fi

check_engine() {
    if is_linux; then
        [ "$(id -u)" != 0 ] || die "run this as your normal user, not as root"
        "${engine[@]}" info >/dev/null 2>&1 || die "podman does not work, see: podman info"
    else
        "${engine[@]}" info >/dev/null 2>&1 || die "cannot reach docker context '$CONTEXT', run: colima start"
    fi
}

has_image() { "${engine[@]}" image inspect "$IMAGE" >/dev/null 2>&1; }

build() {
    if has_image; then
        echo "The image is up to date."
        return
    fi
    if is_linux; then
        local stream
        stream="$(nix --extra-experimental-features 'nix-command flakes' \
            build --no-link --print-out-paths "path:$SRC#image")"
        "$stream" | "${engine[@]}" load
    else
        # A Mac cannot build Linux packages, so Nix runs in a container for that. Its store is
        # a volume, which makes later builds fast.
        local memory
        memory="$("${engine[@]}" info -f '{{.MemTotal}}')"
        [ "$memory" -gt 3500000000 ] ||
            warn "the Colima VM has less than 4 GB of memory, the build may be killed; see: colima start --memory"
        # shellcheck disable=SC2016
        tar -C "$SRC" -cf - . |
            "${engine[@]}" run --rm -i -v "$BUILDER_VOLUME:/nix" "${AGENT_SANDBOX_BUILDER:-$BUILDER}" sh -c '
                set -e
                mkdir /src
                tar -xf - -C /src
                stream="$(nix --extra-experimental-features "nix-command flakes" \
                    build --no-link --print-out-paths "path:/src#image")"
                "$stream"' |
            "${engine[@]}" load
    fi
    "${engine[@]}" tag agent-sandbox:latest "$IMAGE"
}

# Earlier versions of the sandbox ran as other users on macOS, whose files the current one
# could not write to.
adopt_volumes() {
    local volume
    "${engine[@]}" volume ls -q | grep -E "^($CLAUDE_VOLUME|$CACHE_VOLUME|$TMP_VOLUME-.*)\$" |
        while read -r volume; do
            "${engine[@]}" run --rm -u 0 --network none -v "$volume:/v" "$IMAGE" \
                find /v ! -user 1000 -exec chown -h 1000:1000 {} + </dev/null
        done || true
}

remove_old_images() {
    local image
    "${engine[@]}" images --format '{{.Repository}}:{{.Tag}}' | grep -E '^(localhost/)?agent-sandbox:' |
        while read -r image; do
            # Fails for an image that a running sandbox still uses.
            [ "${image#localhost/}" = "$IMAGE" ] || "${engine[@]}" rmi "$image" >/dev/null 2>&1 || true
        done || true
}

proxy_up() {
    has_image || die "the image is missing or out of date, run: agent-sandbox setup"
    "${engine[@]}" network inspect "$NETWORK" >/dev/null 2>&1 ||
        "${engine[@]}" network create --internal "${network_opts[@]}" "$NETWORK" >/dev/null ||
        # Docker before version 28 has no isolated mode.
        "${engine[@]}" network create --internal "$NETWORK" >/dev/null

    "${engine[@]}" rm -f "$PROXY" >/dev/null 2>&1 || true
    "${engine[@]}" create --name "$PROXY" --restart unless-stopped --init \
        --cap-drop=ALL --security-opt no-new-privileges -u proxy \
        --network "$egress_network" --dns 1.1.1.1 --label "agent-sandbox.config=$CONFIG_ID" \
        "$IMAGE" /opt/squid/bin/squid -N -f /opt/squid.conf >/dev/null
    # Copied in rather than mounted, so Colima does not have to share the Nix store.
    "${engine[@]}" cp "$SQUID_CONF" "$PROXY:/opt/squid.conf"
    "${engine[@]}" network connect "$NETWORK" "$PROXY"
    "${engine[@]}" start "$PROXY"
}

resolve_dir() {
    dir="$(cd "$1" 2>/dev/null && pwd -P)" || die "no such directory: $1"
    case "$dir" in
        / | "$(cd "$HOME" && pwd -P)") die "refusing to expose all of $dir, use a project directory" ;;
    esac
    # Claude keeps working files in /tmp, which would be lost with the container. One volume
    # per project, since every project is /w inside.
    tmp_volume="$TMP_VOLUME-$(basename "$dir" | tr -c 'a-zA-Z0-9\n' -)-$(printf %s "$dir" | git hash-object --stdin | cut -c1-12)"
}

# The sandbox gets the address of the proxy through /etc/hosts: docker's embedded DNS does
# not work with gVisor, and without it no DNS query leaves the sandbox.
proxy_address() {
    local state
    state="$("${engine[@]}" inspect -f "{{.State.Running}} {{(index .NetworkSettings.Networks \"$NETWORK\").IPAddress}} {{index .Config.Labels \"agent-sandbox.config\"}}" "$PROXY" 2>/dev/null)" || true
    case "$state" in
        "true "[0-9]*" $CONFIG_ID") echo "$state" | cut -d' ' -f2 ;;
        "true "*) die "the proxy runs with an older config, run: agent-sandbox setup" ;;
        *) die "the proxy is not running, run: agent-sandbox proxy-up (if it keeps failing: agent-sandbox proxy-logs)" ;;
    esac
}

# With mountInotify, Colima touches files as root in the VM, which makes writes in the sandbox
# fail at random: https://github.com/abiosoft/colima/issues/1258
check_inotify() {
    local profile="${CONTEXT#colima}"
    profile="${profile#-}"
    if grep -Eqs '^mountInotify: *true' "${COLIMA_HOME:-$HOME/.colima}/${profile:-default}/colima.yaml"; then
        warn "mountInotify is on in Colima, which can cause random 'Permission denied' errors in
the sandbox. Turn it off with: colima stop && colima start --mount-inotify=false"
    fi
}

# run_sandbox gvisor|no-gvisor DIR [CMD...]
run_sandbox() {
    local runtime="$1" dir tmp_volume
    resolve_dir "$2"
    shift 2
    has_image || die "the image is missing or out of date, run: agent-sandbox setup"
    local proxy_ip
    proxy_ip="$(proxy_address)"

    local args=(--rm -i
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

    local user_args=() probe_engine=("${engine[@]}")
    if is_linux; then
        # Your user on the host is the user `agent` in the sandbox. SELinux hosts access the
        # project without relabeling its files. Podman would also copy the host's proxy
        # variables in.
        user_args=("--userns=keep-id:uid=1000,gid=1000" --security-opt label=disable --http-proxy=false)
        if [ "$runtime" = gvisor ]; then
            # runsc cannot configure cgroups under rootless podman, so podman's own limits
            # would be ignored. A systemd scope around it applies them instead.
            engine=(podman --runtime "${RUNSC:-runsc}" --runtime-flag=ignore-cgroups)
            local limits=(systemd-run --user --scope --quiet
                -p MemoryMax=8G -p CPUQuota=400% -p TasksMax=4096 --)
            if "${limits[@]}" true >/dev/null 2>&1; then
                engine=("${limits[@]}" "${engine[@]}")
            else
                warn "systemd-run --user does not work here, no memory or CPU limits"
            fi
        else
            warn "running without gVisor, isolation is weaker"
            args+=(--memory=8g --cpus=4 --pids-limit=4096)
        fi
    else
        check_inotify
        # Memory and CPU are limited by the size of the Colima VM.
        args+=(--pids-limit=4096)
    fi
    args+=("${user_args[@]}")

    # Claude's settings, login and history: by default a volume, separate from ~/.claude on the host.
    # SANDBOX_CLAUDE_DIR shares a host directory instead; see the README for the risk.
    if [ -n "${SANDBOX_CLAUDE_DIR:-}" ]; then
        local claude_dir
        claude_dir="$(cd "${SANDBOX_CLAUDE_DIR/#\~\//$HOME/}" 2>/dev/null && pwd -P)" ||
            die "SANDBOX_CLAUDE_DIR: no such directory: $SANDBOX_CLAUDE_DIR"
        check_claude_dir
        args+=(--mount "type=bind,source=$claude_dir,target=/home/agent/.claude")
    else
        args+=(--mount "type=volume,source=$CLAUDE_VOLUME,target=/home/agent/.claude")
    fi

    # Commit identity only; no other git config or credentials from the host.
    local name email
    if name="$(git config --global user.name)"; then
        args+=(-e "GIT_AUTHOR_NAME=$name" -e "GIT_COMMITTER_NAME=$name")
    fi
    if email="$(git config --global user.email)"; then
        args+=(-e "GIT_AUTHOR_EMAIL=$email" -e "GIT_COMMITTER_EMAIL=$email")
    fi
    # On macOS the owner of /w can look different from the sandbox user, which git would refuse.
    args+=(-e GIT_CONFIG_COUNT=1 -e GIT_CONFIG_KEY_0=safe.directory -e GIT_CONFIG_VALUE_0=/w)

    exec "${engine[@]}" run "${args[@]}" "$IMAGE" "$@"
}

# Colima only passes on the directories in its own mount list. For others, docker may find a
# directory of the same name inside the VM and use that without complaint. So leave a file in
# the directory, and see whether a container can find it and write to it.
check_claude_dir() {
    local probe hint status=0
    probe="$(mktemp "$claude_dir/.sandbox-probe.XXXXXX")" || die "cannot write to $claude_dir"
    if is_linux; then
        hint="check the owner and permissions of the directory"
    else
        hint="run 'colima stop && colima start --edit' and add under mounts:
  - location: $claude_dir
    writable: true"
    fi
    # shellcheck disable=SC2016
    "${probe_engine[@]}" run --rm --network none --cap-drop=ALL "${user_args[@]}" \
        --mount "type=bind,source=$claude_dir,target=/probe" "$IMAGE" \
        sh -c 'test -e "/probe/$1" || exit 3; echo ok > "/probe/$1" || exit 4' \
        sh "${probe##*/}" </dev/null >/dev/null 2>&1 || status=$?
    rm -f "$probe"
    case "$status" in
        0) ;;
        4) die "$claude_dir is read-only for the sandbox; $hint" ;;
        *) die "$claude_dir is not visible to the sandbox; $hint" ;;
    esac
}

command="${1:-help}"
[ $# = 0 ] || shift
case "$command" in
    help | -h | --help) usage; exit ;;
esac
check_engine
case "$command" in
    setup)
        case "${1:-}" in
            "") ;;
            --if-needed)
                # In a subshell, since proxy_address exits when the proxy is not right.
                if has_image && (proxy_address) >/dev/null 2>&1; then
                    echo "The sandbox is up to date."
                    exit
                fi
                ;;
            *) usage >&2; exit 2 ;;
        esac
        build
        is_linux || adopt_volumes
        proxy_up
        remove_old_images
        ;;
    run) run_sandbox gvisor "${1:-.}" "${@:2}" ;;
    run-no-gvisor) run_sandbox no-gvisor "${1:-.}" "${@:2}" ;;
    verify)
        if is_linux; then expect=gvisor; else expect=; fi
        run_sandbox gvisor "${1:-.}" bash -s -- $expect <"$SRC/scripts/verify.sh"
        ;;
    status)
        if has_image; then echo "image:   up to date"; else echo "image:   missing or out of date"; fi
        "${engine[@]}" ps -a --filter "name=$PROXY" \
            --format 'proxy:   {{.Names}} {{.Status}}'
        ;;
    proxy-up) proxy_up ;;
    proxy-down) "${engine[@]}" rm -f "$PROXY" ;;
    proxy-logs) exec "${engine[@]}" logs -f "$PROXY" ;;
    clean-tmp)
        resolve_dir "${1:-.}"
        exec "${engine[@]}" volume rm "$tmp_volume"
        ;;
    *) usage >&2; exit 2 ;;
esac
