#!/bin/bash
set -euo pipefail
# Downloads the CRIU-enabled kernel for sol checkpoint/restore.
# Usage: fetch-kernel.sh [--force]
#
# Caches to ~/.sol/kernels/. Verifies SHA256 integrity.

KERNEL_VERSION="6.12.28"
KERNEL_SHA256="d76899e45091382a670cc1ede059d03ff4c1e15eb8bb41bd4f50e1fdf8e552eb"
DEST_DIR="${SOL_KERNEL_DIR:-${HOME}/.sol/kernels}"
DEST="${DEST_DIR}/kernel-criu-${KERNEL_VERSION}"
RELEASE_URL="https://github.com/Sharpi-AI/world/releases/download/sol-kernel-v${KERNEL_VERSION}/kernel-criu"

if [ -f "$DEST" ] && [ "${1:-}" != "--force" ]; then
    if echo "${KERNEL_SHA256}  ${DEST}" | shasum -a 256 -c --quiet 2>/dev/null; then
        echo "$DEST"
        exit 0
    fi
    echo "Integrity check failed, re-downloading..." >&2
fi

mkdir -p "$DEST_DIR"
echo "Downloading CRIU kernel v${KERNEL_VERSION}..." >&2
curl -fsSL -o "${DEST}.tmp" "$RELEASE_URL"

if ! echo "${KERNEL_SHA256}  ${DEST}.tmp" | shasum -a 256 -c --quiet 2>/dev/null; then
    rm -f "${DEST}.tmp"
    echo "ERROR: SHA256 mismatch — download corrupted or tampered" >&2
    exit 1
fi

mv "${DEST}.tmp" "$DEST"
chmod 644 "$DEST"
echo "$DEST"
