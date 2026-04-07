#!/usr/bin/env bash
set -euo pipefail

# E2E tests for sol CLI
# Requires: macOS 26+, Apple Container system service, sol on PATH

SOL="sol"
TEST_NAME="e2e-test-$$"
TEST_MOUNT="e2e-mount-$$"
PASSED=0
FAILED=0
TOTAL=0

red()   { printf "\033[31m%s\033[0m\n" "$1"; }
green() { printf "\033[32m%s\033[0m\n" "$1"; }
bold()  { printf "\033[1m%s\033[0m\n" "$1"; }

assert_eq() {
    TOTAL=$((TOTAL + 1))
    if [ "$1" = "$2" ]; then
        green "  PASS: $3"
        PASSED=$((PASSED + 1))
    else
        red "  FAIL: $3 (expected '$1', got '$2')"
        FAILED=$((FAILED + 1))
    fi
}

assert_contains() {
    TOTAL=$((TOTAL + 1))
    if echo "$1" | grep -q "$2"; then
        green "  PASS: $3"
        PASSED=$((PASSED + 1))
    else
        red "  FAIL: $3 (output does not contain '$2')"
        red "  Output was: $1"
        FAILED=$((FAILED + 1))
    fi
}

assert_exit() {
    TOTAL=$((TOTAL + 1))
    if [ "$1" -eq "$2" ]; then
        green "  PASS: $3"
        PASSED=$((PASSED + 1))
    else
        red "  FAIL: $3 (expected exit $2, got $1)"
        FAILED=$((FAILED + 1))
    fi
}

cleanup() {
    bold "Cleanup..."
    $SOL mcp stop 2>/dev/null || true
    $SOL down "$TEST_NAME" 2>/dev/null || true
    $SOL down "$TEST_MOUNT" 2>/dev/null || true
    $SOL down "e2e-freeze-$$" 2>/dev/null || true
}
trap cleanup EXIT

# ============================================================
bold "=== Sol E2E Tests ==="
echo ""

# ----------------------------------------------------------
bold "1. Binary on PATH"
output=$(which sol 2>&1) || true
assert_contains "$output" "sol" "sol binary is on PATH"

# ----------------------------------------------------------
bold "2. Help output"
output=$($SOL 2>&1) || true
assert_contains "$output" "sol up" "help shows 'up' command"
assert_contains "$output" "sol exec" "help shows 'exec' command"
assert_contains "$output" "sol claude" "help shows 'claude' command"
assert_contains "$output" "sol status" "help shows 'status' command"

# ----------------------------------------------------------
bold "3. Boot + provision a container"
output=$($SOL up "$TEST_NAME" --memory 1G --cpus 2 2>&1)
exit_code=$?
assert_exit "$exit_code" 0 "sol up exits 0"
assert_contains "$output" "is ready" "sol up reports ready"
assert_contains "$output" "Provisioning" "sol up provisions dev environment"

# ----------------------------------------------------------
bold "4. List shows the container"
output=$($SOL ls 2>&1)
assert_contains "$output" "$TEST_NAME" "sol ls shows test container"
assert_contains "$output" "running" "sol ls shows running state"

# ----------------------------------------------------------
bold "5. Status shows memory"
output=$($SOL status 2>&1)
assert_contains "$output" "running" "status shows running count"
assert_contains "$output" "VM overhead" "status shows VM overhead"

# ----------------------------------------------------------
bold "6. Exec non-interactive command"
output=$(container exec "$TEST_NAME" /bin/cat /etc/os-release 2>&1)
assert_contains "$output" "Ubuntu" "container is Ubuntu"

# ----------------------------------------------------------
bold "7. Memory cap is enforced"
output=$(container exec "$TEST_NAME" /bin/bash -c "free -m | grep Mem | awk '{print \$2}'" 2>&1)
mem_total=$(echo "$output" | tr -d '[:space:]')
if [ "$mem_total" -lt 1200 ] 2>/dev/null; then
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: memory capped at ${mem_total}MB (< 1200MB)"
else
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: memory is ${mem_total}MB, expected < 1200MB"
fi

# ----------------------------------------------------------
bold "8. CPU count is correct"
output=$(container exec "$TEST_NAME" /bin/bash -c "nproc" 2>&1)
cpus=$(echo "$output" | tr -d '[:space:]')
assert_eq "2" "$cpus" "container has 2 CPUs"

# ----------------------------------------------------------
bold "9. Dev tools provisioned"
output=$(container exec "$TEST_NAME" /bin/bash -c "node --version" 2>&1)
assert_contains "$output" "v22" "Node.js 22 installed"

output=$(container exec "$TEST_NAME" /bin/bash -c "git --version" 2>&1)
assert_contains "$output" "git version" "git installed"

# ----------------------------------------------------------
bold "10. Claude Code installed and accessible"
output=$(container exec "$TEST_NAME" /bin/bash -c "which claude" 2>&1)
assert_contains "$output" "claude" "claude binary on PATH in container"

output=$(container exec "$TEST_NAME" /bin/bash -c "claude --version" 2>&1)
assert_contains "$output" "Claude Code" "claude --version returns Claude Code"

# ----------------------------------------------------------
bold "11. Env vars forwarded into container"
# ANTHROPIC_API_KEY should be present if set on host
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
    output=$(container exec "$TEST_NAME" /bin/bash -c 'echo $ANTHROPIC_API_KEY' 2>&1)
    if [ -n "$output" ] && [ "$output" != "" ]; then
        TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
        green "  PASS: ANTHROPIC_API_KEY forwarded into container"
    else
        TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
        red "  FAIL: ANTHROPIC_API_KEY not found inside container"
    fi
else
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: ANTHROPIC_API_KEY not set on host (skip forward check)"
fi

# ----------------------------------------------------------
bold "12. Host config dirs mounted"
# .gitconfig should be mounted if it exists on host
if [ -f "$HOME/.gitconfig" ]; then
    output=$(container exec "$TEST_NAME" /bin/bash -c 'cat /root/.gitconfig 2>/dev/null | head -1' 2>&1)
    if [ -n "$output" ]; then
        TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
        green "  PASS: .gitconfig mounted at /root/.gitconfig"
    else
        TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
        red "  FAIL: .gitconfig not found at /root/.gitconfig"
    fi
else
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: no .gitconfig on host (skip mount check)"
fi

# .ssh should be mounted if it exists on host
if [ -d "$HOME/.ssh" ]; then
    output=$(container exec "$TEST_NAME" /bin/bash -c 'ls /root/.ssh/ 2>/dev/null' 2>&1)
    if [ -n "$output" ]; then
        TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
        green "  PASS: .ssh mounted at /root/.ssh"
    else
        TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
        red "  FAIL: .ssh not found at /root/.ssh"
    fi
else
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: no .ssh on host (skip mount check)"
fi

# ----------------------------------------------------------
bold "13. Workspace mount"
MOUNT_DIR=$(mktemp -d)
echo "sol-e2e-marker" > "$MOUNT_DIR/marker.txt"

$SOL up "$TEST_MOUNT" --memory 512M --cpus 1 --mount "$MOUNT_DIR:/workspace" 2>&1 >/dev/null
output=$(container exec "$TEST_MOUNT" /bin/cat /workspace/marker.txt 2>&1)
assert_contains "$output" "sol-e2e-marker" "host dir mounted and readable"

$SOL down "$TEST_MOUNT" 2>/dev/null || true
rm -rf "$MOUNT_DIR"

# ----------------------------------------------------------
bold "14. Stop container"
$SOL stop "$TEST_NAME" 2>&1 >/dev/null
output=$($SOL ls 2>&1)
if echo "$output" | grep -q "$TEST_NAME.*running"; then
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: container still running after stop"
else
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: container stopped"
fi

# ----------------------------------------------------------
bold "15. Down (remove) container"
$SOL down "$TEST_NAME" 2>/dev/null || true
output=$($SOL ls 2>&1)
if echo "$output" | grep -q "$TEST_NAME"; then
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: container still listed after down"
else
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: container removed"
fi

# ----------------------------------------------------------
bold "16. Duplicate name fails gracefully"
$SOL up "$TEST_NAME" --memory 512M --cpus 1 2>&1 >/dev/null
exit_code=0
output=$($SOL up "$TEST_NAME" --memory 512M --cpus 1 2>&1) || exit_code=$?
if [ "$exit_code" -ne 0 ]; then
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: duplicate name returns error"
else
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: duplicate name should fail"
fi

# ============================================================
# MCP Pool Tests — need the test container running
# ============================================================
bold ""
bold "=== MCP Pool Tests ==="

# ----------------------------------------------------------
bold "17. MCP status shows servers"
output=$($SOL mcp status 2>&1)
assert_contains "$output" "context7" "mcp status lists context7"
assert_contains "$output" "exa" "mcp status lists exa"

# ----------------------------------------------------------
bold "18. MCP start launches context7"
output=$($SOL mcp start 2>&1)
exit_code=$?
assert_exit "$exit_code" 0 "mcp start exits 0"
assert_contains "$output" "context7" "mcp start reports context7"
# Give it a moment to bind
sleep 2

# ----------------------------------------------------------
bold "19. MCP status shows context7 running"
output=$($SOL mcp status 2>&1)
assert_contains "$output" "running" "mcp status shows running server"

# ----------------------------------------------------------
bold "20. Context7 HTTP endpoint responds"
# Hit the MCP endpoint from host
exit_code=0
output=$(curl -s -o /dev/null -w "%{http_code}" -X POST http://localhost:9001/mcp \
  -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"test","version":"0.1"}}}' 2>&1) || exit_code=$?
if [ "$output" = "200" ]; then
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: context7 HTTP endpoint responds (HTTP 200)"
else
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: context7 HTTP endpoint returned HTTP $output"
fi

# ----------------------------------------------------------
bold "21. MCP inject writes .mcp.json into container"
# TEST_NAME container should still be running from test 16
$SOL mcp inject "$TEST_NAME" 2>&1 >/dev/null
output=$(container exec "$TEST_NAME" /bin/cat /workspace/.mcp.json 2>&1)
assert_contains "$output" "context7" ".mcp.json contains context7"
assert_contains "$output" "192.168.65.1" ".mcp.json points at host gateway IP"
assert_contains "$output" "9001" ".mcp.json has correct port"

# ----------------------------------------------------------
bold "22. Container can reach MCP server on host"
# Install curl in the test container if not present
container exec "$TEST_NAME" /bin/bash -c "which curl >/dev/null 2>&1 || apt-get install -y -qq curl >/dev/null 2>&1" 2>&1 >/dev/null
output=$(container exec "$TEST_NAME" /bin/bash -c "curl -s -o /dev/null -w '%{http_code}' -X POST http://192.168.65.1:9001/mcp \
  -H 'Content-Type: application/json' \
  -H 'Accept: application/json, text/event-stream' \
  -d '{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"clientInfo\":{\"name\":\"test\",\"version\":\"0.1\"}}}'" 2>&1)
if [ "$output" = "200" ]; then
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: container can reach context7 on host (HTTP 200)"
else
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: container got HTTP $output from context7"
fi

# ----------------------------------------------------------
bold "23. MCP stop cleans up"
$SOL mcp stop 2>&1 >/dev/null
output=$($SOL mcp status 2>&1)
if echo "$output" | grep -q "running"; then
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: MCP server still running after stop"
else
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: MCP servers stopped"
fi

# ============================================================
# Freeze/Thaw Tests
# ============================================================
bold ""
bold "=== Freeze/Thaw Tests ==="

# Need a fresh session with a git workspace for these tests
TEST_FREEZE="e2e-freeze-$$"
FREEZE_DIR=$(mktemp -d)
# Init a git repo in the temp dir
git -C "$FREEZE_DIR" init -q 2>/dev/null
git -C "$FREEZE_DIR" commit --allow-empty -m "init" -q 2>/dev/null

$SOL up "$TEST_FREEZE" --memory 512M --cpus 1 --mount "$FREEZE_DIR:/workspace" 2>&1 >/dev/null

# Make a change inside the container so git shows modified files
container exec "$TEST_FREEZE" /bin/bash -c "cd /workspace && echo 'hello' > test.txt && git add test.txt" 2>&1 >/dev/null

# ----------------------------------------------------------
bold "24. Freeze captures session context"
output=$(cd "$FREEZE_DIR" && $SOL freeze "$TEST_FREEZE" --note "testing freeze" 2>&1)
assert_contains "$output" "Session context saved" "freeze saves session context"
assert_contains "$output" "Session frozen" "freeze removes the session"

# ----------------------------------------------------------
bold "25. Session file written to workspace"
if [ -f "$FREEZE_DIR/.sol-session.json" ]; then
    TOTAL=$((TOTAL + 1)); PASSED=$((PASSED + 1))
    green "  PASS: .sol-session.json exists"
else
    TOTAL=$((TOTAL + 1)); FAILED=$((FAILED + 1))
    red "  FAIL: .sol-session.json not found"
fi

output=$(cat "$FREEZE_DIR/.sol-session.json" 2>&1)
assert_contains "$output" "$TEST_FREEZE" "session file has session name"
assert_contains "$output" "testing freeze" "session file has note"
assert_contains "$output" "test.txt" "session file lists modified files"

# ----------------------------------------------------------
bold "26. Thaw restarts session with context"
output=$(cd "$FREEZE_DIR" && $SOL thaw "$TEST_FREEZE" 2>&1)
assert_contains "$output" "Resuming session" "thaw shows resume context"
assert_contains "$output" "is ready" "thaw reports session ready"

# Verify container is running again
output=$($SOL ls 2>&1)
assert_contains "$output" "$TEST_FREEZE" "session listed after thaw"
assert_contains "$output" "running" "session running after thaw"

# ----------------------------------------------------------
bold "27. Workspace data survives freeze/thaw"
output=$(container exec "$TEST_FREEZE" /bin/bash -c "cat /workspace/test.txt" 2>&1)
assert_contains "$output" "hello" "file content preserved across freeze/thaw"

# Cleanup freeze test
$SOL down "$TEST_FREEZE" 2>/dev/null || true
rm -rf "$FREEZE_DIR"

# ============================================================
echo ""
bold "=== Results: $PASSED/$TOTAL passed, $FAILED failed ==="

if [ "$FAILED" -gt 0 ]; then
    red "SOME TESTS FAILED"
    exit 1
else
    green "ALL TESTS PASSED"
    exit 0
fi
