#!/usr/bin/env bash
# Runs inside the sandbox (agent-sandbox verify) and checks its boundaries from there.
# With the argument gvisor, it also checks for that.
set -uo pipefail
failed=0
check() {
    if [ "$2" = yes ]; then echo "ok    $1"; else echo "FAIL  $1"; failed=1; fi
}
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
no_if() { if "$@" >/dev/null 2>&1; then echo no; else echo yes; fi; }

if [ "${1:-}" = gvisor ]; then
    check "kernel is gVisor, not the real one" "$(yes_if grep -qi gvisor /proc/version /proc/sys/kernel/osrelease)"
fi
check "runs as an unprivileged user" "$(no_if test "$(id -u)" = 0)"
check "has no capabilities" "$(yes_if grep -q '^CapEff:[[:space:]]*0*$' /proc/self/status)"
check "cannot gain privileges" "$(yes_if grep -q '^NoNewPrivs:[[:space:]]*1$' /proc/self/status)"
check "no docker or podman socket" "$(no_if test -e /var/run/docker.sock -o -e /run/podman/podman.sock)"
homes="$(find /home /Users -mindepth 1 -maxdepth 1 ! -path /home/agent 2>/dev/null | tr '\n' ' ')"
check "no home directories but the sandbox's own${homes:+ (also: $homes)}" "$(yes_if test -z "$homes")"

# Everything mounted from outside should be the project and our volumes.
extra="$(awk '$2 !~ /^\/(proc|sys|dev)(\/|$)/ && $2 !~ /^\/(w|home\/agent\/\.(claude|cache)|etc\/(hosts|hostname|resolv\.conf)|run\/\.containerenv|tmp)?$/ {print $2}' /proc/mounts)"
check "only the project and the sandbox volumes are mounted${extra:+ (also: $extra)}" "$(yes_if test -z "$extra")"

# shellcheck disable=SC2317
can_write() { echo test > "$1/.sandbox-verify" && rm "$1/.sandbox-verify"; }
check "the project is writable" "$(yes_if can_write /w)"
check "Claude's config directory is writable" "$(yes_if can_write /home/agent/.claude)"
# shellcheck disable=SC2016
check "/tmp is kept in a volume" "$(yes_if awk '$2 == "/tmp" && $3 != "tmpfs" {found=1} END {exit !found}' /proc/mounts)"

check "no direct internet by IP" "$(no_if curl --noproxy '*' -sm 5 https://1.1.1.1/)"
check "no direct internet by name" "$(no_if curl --noproxy '*' -sm 5 https://example.com/)"
status="$(curl -sm 15 -o /dev/null -w '%{http_connect}' https://example.com/)"
check "proxy blocks other domains (got $status, want 403)" "$(yes_if test "$status" = 403)"
status="$(curl -sm 15 -o /dev/null -w '%{http_connect}' https://api.anthropic.com/)"
check "proxy allows api.anthropic.com (got $status, want 200)" "$(yes_if test "$status" = 200)"

exit "$failed"
