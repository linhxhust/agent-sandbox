# Claude Code plus basic tools. Builds natively on Apple silicon and Intel.
# Add the toolchains your projects need to the apt list, then run `make build`.
FROM ubuntu:24.04

RUN apt-get update && apt-get install -y --no-install-recommends \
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
    procps \
    python3 \
    ripgrep \
    tree \
    unzip

RUN set -e; \
    case "$(uname -m)" in aarch64) arch=arm64 ;; x86_64) arch=x64 ;; *) exit 1 ;; esac; \
    base=https://nodejs.org/dist/latest-v24.x; \
    curl -fsSL "$base/SHASUMS256.txt" | grep "linux-$arch.tar.gz" > /tmp/node.sum; \
    file="$(awk '{print $2}' /tmp/node.sum)"; \
    curl -fsSL -o "/tmp/$file" "$base/$file"; \
    cd /tmp; \
    sha256sum -c node.sum; \
    tar -xzf "$file" -C /usr/local --strip-components=1 --no-same-owner; \
    : > "$file"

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

# Files shared over virtiofs keep their numeric owner in the Colima VM, so the sandbox user
# needs the uid of the macOS user to be able to write to the project.
ARG HOST_UID=501
ARG HOST_GID=20
RUN (getent group "$HOST_GID" >/dev/null || groupadd -g "$HOST_GID" agent) \
    && useradd -o -m -u "$HOST_UID" -g "$HOST_GID" -s /usr/bin/fish agent \
    && mkdir -p /w /home/agent/.claude /home/agent/.config/fish \
    && chown -R "$HOST_UID:$HOST_GID" /w /home/agent
COPY --chown=agent config.fish /home/agent/.config/fish/config.fish
USER agent
WORKDIR /w

CMD ["fish"]
