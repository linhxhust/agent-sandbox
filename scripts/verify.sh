#!/usr/bin/env bash
# Runs inside the sandbox (make verify) and checks its boundaries from there.
set -uo pipefail
failed=0
check() {
    if [ "$2" = yes ]; then echo "ok    $1"; else echo "FAIL  $1"; failed=1; fi
}
yes_if() { if "$@" >/dev/null 2>&1; then echo yes; else echo no; fi; }
no_if() { if "$@" >/dev/null 2>&1; then echo no; else echo yes; fi; }

check "kernel is gVisor, not the VM's" "$(yes_if grep -qi gvisor /proc/version /proc/sys/kernel/osrelease)"
check "runs as an unprivileged user" "$(no_if test "$(id -u)" = 0)"
check "has no capabilities" "$(yes_if grep -q '^CapEff:[[:space:]]*0*$' /proc/self/status)"
check "no docker socket" "$(no_if test -e /var/run/docker.sock)"
check "no macOS home directories" "$(no_if test -e /Users)"

# Everything mounted from outside should be the project and Claude's volume.
extra="$(awk '$2 !~ /^\/(proc|sys|dev)(\/|$)/ && $2 !~ /^\/(w|home\/agent\/\.claude|etc\/(hosts|hostname|resolv\.conf)|tmp)?$/ {print $2}' /proc/mounts)"
check "only the project and the Claude volume are mounted${extra:+ (also: $extra)}" "$(yes_if test -z "$extra")"

check "no direct internet by IP" "$(no_if curl --noproxy '*' -sm 5 https://1.1.1.1/)"
check "no direct internet by name" "$(no_if curl --noproxy '*' -sm 5 https://example.com/)"
status="$(curl -sm 15 -o /dev/null -w '%{http_connect}' https://example.com/)"
check "proxy blocks other domains (got $status, want 403)" "$(yes_if test "$status" = 403)"
status="$(curl -sm 15 -o /dev/null -w '%{http_connect}' https://api.anthropic.com/)"
check "proxy allows api.anthropic.com (got $status, want 200)" "$(yes_if test "$status" = 200)"
exit "$failed"
