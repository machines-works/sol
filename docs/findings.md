# Local Sol Experiment — Findings

Date: 2026-04-06

## Problem

Multiple parallel Claude Code sessions on macOS consume unbounded RAM (observed 180GB crash from tmux/Claude sessions). No isolation, no caps, one bad session OOMs the entire machine.

## Hypothesis

Apple Containers (macOS 26 Virtualization.framework) can serve as lightweight, memory-capped workstation soles — "heavy tmux panes" with hard resource limits.

## Benchmark Results (macOS 26.3, Apple Silicon, 36GB RAM)

### Apple Container Overhead (idle Alpine, 512MB cap)

| Metric | Value |
|--------|-------|
| Single boot time | ~850ms |
| 6 containers parallel boot | ~930ms |
| Per-VM host memory (idle) | ~132 MB |
| 6 VMs total overhead | ~790 MB |
| Guest visible memory | 489 MB of 512 MB allocation |
| Exec latency | ~50ms |

### Bare-Metal Claude Sessions (current state, 7 sessions)

| Component | Count | Memory |
|-----------|-------|--------|
| Claude Code processes | 7 | 1.8 GB |
| MCP server processes (node/npm) | 84 | 3.2 GB |
| gopls instances | 6 | 766 MB |
| **Total** | | **5.9 GB** |

### Container Math

6 soles × 4GB cap = 24GB hard max + 800MB VM overhead = ~25GB on 36GB machine.
vs. today: 6 bare sessions = unbounded → 180GB crash.

## Verdict

**Overhead is negligible.** 132MB per VM is noise vs. 850MB per Claude session. Sub-second boot. The value is isolation and crash safety, not memory efficiency.

## MCP Server Sharing

Each Claude Code session spawns ~12 MCP node processes (context7, chrome-devtools, exa, backlog, etc). 84 processes across 7 sessions = 3.2GB.

MCP spec (2025-11-25) supports remote servers via streamable-HTTP with `MCP-Session-Id` isolation.

| Server | Stateful? | Shareable? |
|--------|-----------|------------|
| context7 | No | Yes — pure HTTP lookup |
| exa | No | Yes — search API proxy |
| chrome-devtools | Yes (browser state) | No — needs per-session isolation |
| backlog.md | Yes (filesystem) | No — concurrent write corruption |

**Architecture:** Run stateless MCPs once on host behind a gateway (Bifrost), containers connect via streamable-HTTP. Stateful MCPs stay per-session stdio inside container.

No existing MCP gateway does smart stateless/stateful routing — this is a gap arpi can own.

## v0.1 Proof of Concept — Verified

- Swift CLI wrapping `container` CLI: `sol up/ls/exec/stop/down/status`
- Ubuntu 24.04 container with host directory mount: works
- Claude Code installed and running inside container: works (v2.1.92)
- Memory capping enforced by hypervisor: confirmed

## Next Steps

- v0.2: Shared MCP pool (stateless servers on host, streamable-HTTP into containers)
- v0.3: Snapshot/restore via VZVirtualMachine.saveMachineStateTo/restoreMachineStateFrom
- v0.4: Bridge to arpi — sessions that outgrow local get `arpi spawn`'d to remote workers
