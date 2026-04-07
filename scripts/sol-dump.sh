#!/bin/bash
# Usage: sol-dump.sh <PID> <CHECKPOINT_DIR>
# CRIU checkpoint/dump of an agent process tree.
# Saves timestamps needed for clock fakery on restore.
set -euo pipefail

PID="${1:?Usage: sol-dump.sh <PID> <CHECKPOINT_DIR>}"
CKPT_DIR="${2:?Usage: sol-dump.sh <PID> <CHECKPOINT_DIR>}"

# Clean and create checkpoint directory
rm -rf "$CKPT_DIR"
mkdir -p "$CKPT_DIR"

# Save timestamps — needed for clock fakery on restore
date -u +%Y-%m-%dT%H:%M:%SZ > "$CKPT_DIR/timestamp"
cut -d' ' -f1 /proc/uptime | cut -d. -f1 > "$CKPT_DIR/monotonic"

# CRIU dump:
# --tree: checkpoint this PID and all descendants
# --shell-job: process was started from a shell (handles terminal state)
# --tcp-established: save open TCP connections
# --file-locks: handle file locks
criu dump \
    --tree "$PID" \
    --shell-job \
    --tcp-established \
    --file-locks \
    --images-dir "$CKPT_DIR" \
    --log-file dump.log \
    -v4 2>&1

# Report checkpoint size
du -sh "$CKPT_DIR"
