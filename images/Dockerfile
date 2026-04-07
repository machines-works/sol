FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    bash ca-certificates curl git jq openssh-client sqlite3 wget unzip \
    ffmpeg imagemagick sudo systemd systemd-sysv dbus \
    gcc gnupg software-properties-common iptables \
    && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - \
    && apt-get install -y nodejs && rm -rf /var/lib/apt/lists/*
RUN apt-get update && apt-get install -y --no-install-recommends \
    python3 python3-pip python3-venv && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL https://go.dev/dl/go1.22.5.linux-amd64.tar.gz | tar -C /usr/local -xz
ENV PATH="/usr/local/go/bin:${PATH}"
RUN userdel -r ubuntu 2>/dev/null || true \
    && useradd -m -s /bin/bash -u 1000 claude \
    && mkdir -p /home/claude/.claude && chown -R claude:claude /home/claude
RUN npm install -g @anthropic-ai/claude-code

# CRIU (checkpoint/restore for agent sessions)
RUN add-apt-repository -y ppa:criu/ppa && \
    apt-get update -qq && \
    apt-get install -y -qq criu && \
    rm -rf /var/lib/apt/lists/*

# iptables-legacy as default (required for CRIU network checkpointing)
RUN update-alternatives --set iptables /usr/sbin/iptables-legacy

# Pre-compile timens_exec helper (clock offset for CRIU restore)
COPY scripts/timens_exec.c /tmp/timens_exec.c
RUN gcc -o /usr/local/bin/timens_exec /tmp/timens_exec.c && \
    rm /tmp/timens_exec.c

# Helper scripts directory (other workers add scripts here)
RUN mkdir -p /usr/local/lib/sol

RUN mkdir -p /home/claude/workspace && chown claude:claude /home/claude/workspace
RUN mkdir -p /home/claude/workspace/source
# Mount workspace volume — a oneshot service that polls for /dev/vdb and mounts it.
# The fstab approach and systemd .mount units both fail because udev is slow in Firecracker.
RUN printf '#!/bin/bash\nfor i in $(seq 1 60); do\n  [ -b /dev/vdb ] && mount /dev/vdb /home/claude/workspace && chown claude:claude /home/claude/workspace && echo "Workspace mounted" && exit 0\n  sleep 1\ndone\necho "WARNING: /dev/vdb not found after 60s"\nexit 1\n' > /usr/local/bin/mount-workspace.sh \
    && chmod +x /usr/local/bin/mount-workspace.sh
RUN printf '[Unit]\nDescription=Mount workspace volume\nDefaultDependencies=no\nAfter=local-fs-pre.target\nBefore=local-fs.target\n[Service]\nType=oneshot\nExecStart=/usr/local/bin/mount-workspace.sh\nRemainAfterExit=yes\n[Install]\nWantedBy=local-fs.target\n' > /etc/systemd/system/mount-workspace.service \
    && systemctl enable mount-workspace.service

COPY images/sol-session.sh /usr/local/bin/sol-session.sh
RUN chmod +x /usr/local/bin/sol-session.sh
COPY images/claude-session.service /etc/systemd/system/
COPY images/pomba-daemon.service /etc/systemd/system/
COPY images/workspace-commit.service /etc/systemd/system/
COPY images/workspace-commit.timer /etc/systemd/system/
RUN systemctl enable claude-session.service \
    && systemctl enable pomba-daemon.service \
    && systemctl enable workspace-commit.timer
RUN mkdir -p /home/claude/.claude \
    && echo '{"autoCompactEnabled":true,"autoDreamEnabled":true,"autoMemoryEnabled":true,"effortLevel":"high"}' \
    > /home/claude/.claude/settings.json \
    && chown -R claude:claude /home/claude/.claude
RUN echo 'CLAUDE_CODE_AUTO_COMPACT_WINDOW=1000000' >> /etc/environment

# DNS resolver — /etc/resolv.conf is a Docker bind mount during build, so write
# to a temp location and have a oneshot service copy it on first boot.
RUN echo -e "nameserver 8.8.8.8\nnameserver 1.1.1.1" > /etc/resolv.conf.static
RUN printf '[Unit]\nDescription=Set static DNS\nBefore=network.target\n[Service]\nType=oneshot\nExecStart=/bin/bash -c "cp /etc/resolv.conf.static /etc/resolv.conf"\nRemainAfterExit=yes\n[Install]\nWantedBy=sysinit.target\n' > /etc/systemd/system/static-dns.service \
    && systemctl enable static-dns.service

# Disable systemd-resolved (we use static resolv.conf)
RUN systemctl disable systemd-resolved.service 2>/dev/null || true

RUN passwd -l root
USER claude
WORKDIR /home/claude/workspace

LABEL org.opencontainers.image.source=https://github.com/Sharpi-AI/world
