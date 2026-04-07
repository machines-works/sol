FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive

# Base tools
RUN apt-get update && apt-get install -y --no-install-recommends \
    bash ca-certificates curl git gnupg software-properties-common \
    gcc iptables \
    && rm -rf /var/lib/apt/lists/*

# Node.js 22
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

# Claude Code
RUN npm install -g @anthropic-ai/claude-code

# CRIU (checkpoint/restore for agent sessions)
RUN add-apt-repository -y ppa:criu/ppa \
    && apt-get update -qq \
    && apt-get install -y -qq criu \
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
