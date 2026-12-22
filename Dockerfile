# Claude Code, Node.js, Go, Rust and OpenTofu. Builds natively on arm64 and x86-64.
# Add other tools to the apt list, then run `make build`.
FROM docker.io/library/ubuntu:24.04

# Pinned toolchains. To change one, set the version and both checksums, which are published
# at the address given; the build fails if they do not match the download.
# https://nodejs.org/dist/v<version>/SHASUMS256.txt (linux-arm64.tar.gz, linux-x64.tar.gz)
ARG NODE_VERSION=26.15.1
ARG NODE_SHA256_ARM64=445cbe20f8dd106dabd470c81bcb0f7758684dac81dc2b68dffcb8af6de927b5
ARG NODE_SHA256_AMD64=1866b4e5a0116e006cdffd40c32980429760613406df18fa5e8900efd0a662cd
# npm verifies its own downloads
ARG NPM_VERSION=11.21.3
# https://go.dev/dl/ (linux-arm64.tar.gz, linux-amd64.tar.gz)
ARG GO_VERSION=1.27.5
ARG GO_SHA256_ARM64=6646f0fca41f88090aef3ebbfc2b93a80b33c329f16f8a140302809eea0ebbdb
ARG GO_SHA256_AMD64=174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91
# https://static.rust-lang.org/dist/rust-<version>-<aarch64|x86_64>-unknown-linux-gnu.tar.gz.sha256
ARG RUST_VERSION=1.100.1
ARG RUST_SHA256_ARM64=f86f656ac30e656a306e3af48b8333fe9e9616454301714358c05a91dfd2754e
ARG RUST_SHA256_AMD64=0b9af2dbe8d25733adcaac2da452fbe3e43cf4300255102d20d4d1c2e386935d
# https://github.com/opentofu/opentofu/releases (tofu_<version>_SHA256SUMS, .tar.gz)
ARG TOFU_VERSION=1.13.13
ARG TOFU_SHA256_ARM64=379df860e3b0961bb78d25762a6ef2b670a461cf40df4da9684221b4d9625a8e
ARG TOFU_SHA256_AMD64=a3abfbe70027d0fe860b3c47d8fb4cdc7c306a74cc7ffaf1761cd7a99234088f

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    bzip2 \
    ca-certificates \
    curl \
    fd-find \
    file \
    fish \
    git \
    jq \
    less \
    make \
    patch \
    pkg-config \
    procps \
    python3 \
    ripgrep \
    tree \
    unzip

RUN set -e; \
    case "$(uname -m)" in \
      aarch64) arch=arm64; sum="$NODE_SHA256_ARM64" ;; \
      x86_64) arch=x64; sum="$NODE_SHA256_AMD64" ;; \
      *) exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/dl.tar.gz "https://nodejs.org/dist/v$NODE_VERSION/node-v$NODE_VERSION-linux-$arch.tar.gz"; \
    echo "$sum  /tmp/dl.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/dl.tar.gz -C /usr/local --strip-components=1 --no-same-owner; \
    rm /tmp/dl.tar.gz; \
    [ "$(npm --version)" = "$NPM_VERSION" ] || npm install -g "npm@$NPM_VERSION"; \
    node --version; npm --version

RUN set -e; \
    case "$(uname -m)" in \
      aarch64) arch=arm64; sum="$GO_SHA256_ARM64" ;; \
      x86_64) arch=amd64; sum="$GO_SHA256_AMD64" ;; \
      *) exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/dl.tar.gz "https://go.dev/dl/go$GO_VERSION.linux-$arch.tar.gz"; \
    echo "$sum  /tmp/dl.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/dl.tar.gz -C /usr/local --no-same-owner; \
    rm /tmp/dl.tar.gz; \
    /usr/local/go/bin/go version

RUN set -e; \
    case "$(uname -m)" in \
      aarch64) arch=aarch64; sum="$RUST_SHA256_ARM64" ;; \
      x86_64) arch=x86_64; sum="$RUST_SHA256_AMD64" ;; \
      *) exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/dl.tar.gz "https://static.rust-lang.org/dist/rust-$RUST_VERSION-$arch-unknown-linux-gnu.tar.gz"; \
    echo "$sum  /tmp/dl.tar.gz" | sha256sum -c -; \
    mkdir /tmp/rust; \
    tar -xzf /tmp/dl.tar.gz -C /tmp/rust --strip-components=1 --no-same-owner; \
    /tmp/rust/install.sh --components="rustc,cargo,rust-std-$arch-unknown-linux-gnu,clippy-preview,rustfmt-preview"; \
    rm -r /tmp/rust /tmp/dl.tar.gz; \
    rustc --version; cargo --version

RUN set -e; \
    case "$(uname -m)" in \
      aarch64) arch=arm64; sum="$TOFU_SHA256_ARM64" ;; \
      x86_64) arch=amd64; sum="$TOFU_SHA256_AMD64" ;; \
      *) exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/dl.tar.gz "https://github.com/opentofu/opentofu/releases/download/v$TOFU_VERSION/tofu_${TOFU_VERSION}_linux_$arch.tar.gz"; \
    echo "$sum  /tmp/dl.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/dl.tar.gz -C /usr/local/bin --no-same-owner tofu; \
    rm /tmp/dl.tar.gz; \
    tofu version

# Changes on every `make build`, so that this layer is not cached and Claude is updated.
ARG CLAUDE_REFRESH=0
RUN echo "$CLAUDE_REFRESH" >/dev/null \
    && npm install -g @anthropic-ai/claude-code \
    && claude --version

# Node ignores HTTPS_PROXY unless told otherwise. The install is read-only for the
# sandbox user, so Claude cannot update itself.
ENV NODE_USE_ENV_PROXY=1 \
    DISABLE_AUTOUPDATER=1 \
    CLAUDE_CONFIG_DIR=/home/agent/.claude \
    SHELL=/usr/bin/fish

# GOTOOLCHAIN=local keeps a go.mod from replacing the pinned Go with a downloaded one.
# Downloads and build caches go to ~/.cache, a docker volume that outlives the sandbox.
ENV GOTOOLCHAIN=local \
    GOPATH=/home/agent/.cache/go \
    CARGO_HOME=/home/agent/.cache/cargo \
    npm_config_cache=/home/agent/.cache/npm \
    TF_PLUGIN_CACHE_DIR=/home/agent/.cache/tofu-plugins \
    CHECKPOINT_DISABLE=1 \
    PATH=/home/agent/.cache/go/bin:/home/agent/.cache/cargo/bin:/usr/local/go/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# The project keeps its numeric owner inside the sandbox (over virtiofs in the Colima VM, and
# with podman's keep-id), so the sandbox user needs the uid of the host user to write to it.
# The base image comes with a user `ubuntu` with uid 1000, a common uid for a Linux user.
ARG HOST_UID=501
ARG HOST_GID=20
RUN if id ubuntu >/dev/null 2>&1; then userdel --remove ubuntu; fi \
    && (getent group "$HOST_GID" >/dev/null || groupadd -g "$HOST_GID" agent) \
    && useradd -o -m -u "$HOST_UID" -g "$HOST_GID" -s /usr/bin/fish agent \
    && mkdir -p /w /home/agent/.claude /home/agent/.config/fish /home/agent/.cache/tofu-plugins \
    && chown -R "$HOST_UID:$HOST_GID" /w /home/agent
COPY --chown=agent config.fish /home/agent/.config/fish/config.fish
USER agent
WORKDIR /w

CMD ["fish"]
