#!/bin/bash
# Usage: sol-prepare-env.sh
# Prepares container environment for CRIU checkpoint/restore.
# - Disables io_uring (Node.js uses it, CRIU can't serialize it)
# - Switches to iptables-legacy (CRIU doesn't support nftables)
set -euo pipefail

echo 2 > /proc/sys/kernel/io_uring_disabled 2>/dev/null || true
which iptables-legacy >/dev/null 2>&1 && \
    update-alternatives --set iptables /usr/sbin/iptables-legacy 2>/dev/null || true
