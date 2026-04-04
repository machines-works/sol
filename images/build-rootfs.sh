#!/usr/bin/env bash
set -euo pipefail
OUTPUT="${1:-images/sandbox-base.ext4}"
ROOTFS_SIZE_MB=10240
echo "==> Building container image..."
docker build -t sol-sandbox-base "$(dirname "$0")"
echo "==> Exporting filesystem..."
CONTAINER_ID=$(docker create sol-sandbox-base)
docker export "$CONTAINER_ID" > /tmp/sol-rootfs.tar
docker rm "$CONTAINER_ID" > /dev/null
echo "==> Creating ext4 image (${ROOTFS_SIZE_MB}MB)..."
dd if=/dev/zero of="$OUTPUT" bs=1M count=0 seek="$ROOTFS_SIZE_MB" 2>/dev/null
mkfs.ext4 -F -q "$OUTPUT"
echo "==> Populating rootfs..."
MOUNT_DIR=$(mktemp -d)
sudo mount "$OUTPUT" "$MOUNT_DIR"
sudo tar xf /tmp/sol-rootfs.tar -C "$MOUNT_DIR"
sudo umount "$MOUNT_DIR"
rmdir "$MOUNT_DIR"
rm /tmp/sol-rootfs.tar
echo "==> Done: $OUTPUT"
ls -lh "$OUTPUT"
