#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

NODE_VERSION="22.14.0"
ARCH=$(uname -m)
if [ "$ARCH" = "arm64" ] || [ "$ARCH" = "aarch64" ]; then
    NODE_ARCH="arm64"
else
    NODE_ARCH="x64"
fi

# Download Node.js on host (avoids BuildKit TLS issues)
if [ ! -f images/node.tar.xz ]; then
    echo "Downloading Node.js v${NODE_VERSION} (${NODE_ARCH})..."
    curl -fsSL "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-${NODE_ARCH}.tar.xz" \
        -o images/node.tar.xz
fi

docker build --network=host -t sol-base:latest -f images/Dockerfile .
