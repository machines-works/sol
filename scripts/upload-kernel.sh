#!/bin/bash
set -euo pipefail
# Upload kernel binary to a GitHub release.
# Usage: upload-kernel.sh <kernel-file>
#
# After uploading, update KERNEL_SHA256 in fetch-kernel.sh with the printed hash.

KERNEL_FILE="${1:?Usage: upload-kernel.sh <kernel-file>}"
VERSION="6.12.28"
TAG="sol-kernel-v${VERSION}"

SHA=$(shasum -a 256 "$KERNEL_FILE" | cut -d' ' -f1)
echo "SHA256: $SHA"
echo "Update KERNEL_SHA256 in fetch-kernel.sh with this value."
echo ""

gh release create "$TAG" "$KERNEL_FILE" \
    --repo Sharpi-AI/world \
    --title "sol CRIU kernel v${VERSION}" \
    --notes "CRIU-enabled Linux kernel for Apple Containers checkpoint/restore.

SHA256: ${SHA}
Kernel config: CONFIG_CHECKPOINT_RESTORE, CONFIG_TIME_NS, CONFIG_INET_DIAG, etc.
See tools/sol/docs/criu-kernel.md for build instructions."
