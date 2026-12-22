#!/usr/bin/env bash
# Runs in a container, with a docker volume mounted on /out. Volumes live on the disk of
# the VM that runs dockerd, so dockerd can execute runsc from there.
set -euo pipefail

# The .sha512 comes from the same bucket as the tarball, so this catches a corrupted
# download, not a compromised origin -- for that, replace `latest` with a dated release
# (e.g. release/20260714) and hardcode its hash.
url="https://storage.googleapis.com/gvisor/releases/release/latest/$(uname -m)"
cd "$(mktemp -d)"
curl -fsSL -O "$url/gvisor.tar.bz2" -O "$url/gvisor.tar.bz2.sha512"
sha512sum -c gvisor.tar.bz2.sha512
# runsc needs the gvisor-bin/ directory next to its own binary.
tar -xjf gvisor.tar.bz2 -C /out runsc gvisor-bin
/out/runsc --version | sed -n 1p
