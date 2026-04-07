#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
docker build -t sol-base:latest -f images/Dockerfile .
