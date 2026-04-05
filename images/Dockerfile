FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    bash ca-certificates curl git jq openssh-client sqlite3 wget unzip \
    ffmpeg imagemagick sudo systemd systemd-sysv dbus \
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
RUN mkdir -p /home/claude/workspace && chown claude:claude /home/claude/workspace
RUN mkdir -p /home/claude/workspace/source
COPY claude-session.service /etc/systemd/system/
COPY pomba-daemon.service /etc/systemd/system/
COPY workspace-commit.service /etc/systemd/system/
COPY workspace-commit.timer /etc/systemd/system/
RUN systemctl enable claude-session.service \
    && systemctl enable pomba-daemon.service \
    && systemctl enable workspace-commit.timer
RUN mkdir -p /home/claude/.claude \
    && echo '{"autoCompactEnabled":true,"autoDreamEnabled":true,"autoMemoryEnabled":true,"effortLevel":"high"}' \
    > /home/claude/.claude/settings.json \
    && chown -R claude:claude /home/claude/.claude
RUN echo 'CLAUDE_CODE_AUTO_COMPACT_WINDOW=1000000' >> /etc/environment
RUN passwd -l root
USER claude
WORKDIR /home/claude/workspace
