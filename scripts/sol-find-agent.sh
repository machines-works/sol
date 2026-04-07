#!/bin/bash
# Usage: sol-find-agent.sh [AGENT_NAME]
# Finds the root PID of an agent process tree.
# Default agent: "claude"
set -euo pipefail

AGENT="${1:-claude}"

case "$AGENT" in
    claude)
        # claude runs as node — find the root node process running claude
        # (not a child of another claude/node process)
        pgrep -f 'claude' | while read pid; do
            ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
            pname=$(ps -o comm= -p "$ppid" 2>/dev/null)
            if [ "$pname" != "node" ] && [ "$pname" != "claude" ]; then
                echo "$pid"
                break
            fi
        done
        ;;
    codex)
        pgrep -f 'codex' -o
        ;;
    aider)
        pgrep -f 'aider' -o
        ;;
    *)
        pgrep -f "$AGENT" -o
        ;;
esac
