FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive

# Base tools
RUN apt-get update \
    && apt-get install -y \
        bash ca-certificates curl git gnupg software-properties-common \
        gcc iptables xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Node.js 22 — downloaded on host by build.sh, copied in
COPY images/node.tar.xz /tmp/node.tar.xz
RUN tar -xJf /tmp/node.tar.xz -C /usr/local --strip-components=1 \
    && rm /tmp/node.tar.xz \
    && node -v && npm -v

# Claude Code (strict-ssl=false to work around BuildKit TLS interception)
RUN npm config set strict-ssl false \
    && npm install -g @anthropic-ai/claude-code \
    && npm config set strict-ssl true

# CRIU (trusted=yes bypasses GPG during build — BuildKit has TLS issues)
RUN echo "deb [trusted=yes] https://ppa.launchpadcontent.net/criu/ppa/ubuntu noble main" \
        > /etc/apt/sources.list.d/criu.list \
    && apt-get -o Acquire::https::Verify-Peer=false update -qq \
    && apt-get -o Acquire::https::Verify-Peer=false install -y -qq criu \
    && rm -rf /var/lib/apt/lists/*

# iptables-legacy as default (required for CRIU network checkpointing)
RUN update-alternatives --set iptables /usr/sbin/iptables-legacy

# Pre-compile timens_exec helper (clock offset for CRIU restore)
COPY scripts/timens_exec.c /tmp/timens_exec.c
RUN gcc -o /usr/local/bin/timens_exec /tmp/timens_exec.c \
    && rm /tmp/timens_exec.c

# Sol helper scripts
RUN mkdir -p /usr/local/lib/sol
COPY scripts/sol-prepare-env.sh /usr/local/lib/sol/
COPY scripts/sol-dump.sh /usr/local/lib/sol/
COPY scripts/sol-restore.sh /usr/local/lib/sol/
COPY scripts/sol-find-agent.sh /usr/local/lib/sol/
RUN chmod +x /usr/local/lib/sol/*.sh

WORKDIR /workspace

LABEL org.opencontainers.image.source=https://github.com/Sharpi-AI/world
