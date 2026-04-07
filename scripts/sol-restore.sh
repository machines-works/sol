#!/bin/bash
# Usage: sol-restore.sh <CHECKPOINT_DIR>
# CRIU restore of an agent process tree.
# Uses timens_exec to fake CLOCK_MONOTONIC so libuv timer assertions pass.
# Assumes timens_exec is pre-compiled at /usr/local/bin/timens_exec.
set -euo pipefail

CKPT_DIR="${1:?Usage: sol-restore.sh <CHECKPOINT_DIR>}"

# Read checkpoint monotonic timestamp
CKPT_MONO=$(cat "$CKPT_DIR/monotonic" 2>/dev/null || echo "0")

# Restore sequence:
# 1. timens_exec creates a time namespace with +offset on CLOCK_MONOTONIC
# 2. CRIU restores inside that namespace with --tcp-close
# 3. Restored process sees CLOCK_MONOTONIC >= its timer_base
# 4. TCP connections are closed (--tcp-close); Claude Code reconnects automatically
timens_exec "$CKPT_MONO" criu restore \
    --shell-job \
    --tcp-established \
    --tcp-close \
    --file-locks \
    --restore-detached \
    --pidfile /tmp/sol-restored.pid \
    --images-dir "$CKPT_DIR" \
    --log-file restore.log \
    -v4 2>/dev/null

# Output restored PID
cat /tmp/sol-restored.pid 2>/dev/null
