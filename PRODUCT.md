# Sol

Isolated, governed sessions for AI coding agents on Mac.

Sister project to [arpi](../arpi/) — same team, shared philosophy, independent product. Sol applies arpi's workstation governance model to the local developer machine.

## Problem

Developers running multiple AI coding agents (Claude Code, Cursor, Codex, Aider) on a single Mac hit three failure modes weekly:

1. **Invisible resource blowup.** Agent process trees grow unbounded. No tool tracks aggregate memory across N concurrent sessions. The Mac crashes with no post-mortem.
2. **Total context loss on crash.** Every active workstream — conversation state, mental map, terminal history — dies simultaneously. Single point of failure.
3. **File conflicts between agents.** Multiple agents working on the same repo stomp each other's files. Worktrees are the current workaround — slow to create, fragile, painful to merge.

## Solution

Sol manages AI agent sessions with two complementary layers:

**Watchdog** — always-on process tree monitoring. Tracks per-session memory/CPU, alerts at thresholds, gracefully kills before OOM. Zero config, immediate value.

**Containers** — opt-in Apple Container isolation per agent session. Hard resource caps, filesystem isolation via APFS copy-on-write repo clones, VM-level snapshot/resume.

```
┌──────────────────────────────────────────┐
│  sol daemon                              │
│                                          │
│  Watchdog layer (always on)              │
│  ├── process tree walking                │
│  ├── per-session RSS/CPU tracking        │
│  ├── alerts at configurable thresholds   │
│  └── graceful kill before OOM            │
│                                          │
│  Container layer (opt-in per session)    │
│  ├── Apple Container per agent session   │
│  ├── hard memory/CPU caps                │
│  ├── APFS CoW repo mount (not worktree)  │
│  ├── snapshot / resume (VM-level)        │
│  └── merge changes back to host          │
│                                          │
│  Session model                           │
│  ├── session = one AI agent instance     │
│  ├── labeled by workdir + agent type     │
│  ├── bare (monitored only)               │
│  └── contained (isolated + governed)     │
└──────────────────────────────────────────┘
```

## CLI

```bash
# Watchdog
sol watch                              # live dashboard of all agent sessions
sol ps                                 # snapshot: session name, agent, RSS, CPU, status

# Contained sessions
sol start <name> [--mem 16g] [--agent claude]   # new session in Apple Container
sol ls                                 # list all sessions (bare + contained)
sol snap <name>                        # checkpoint VM state to disk
sol resume <name>                      # restore from checkpoint
sol merge <name>                       # bring container changes back to host repo
sol kill <name>                        # graceful teardown

# Info
sol status                             # system overview: total RAM, session count, alerts
sol logs <name>                        # tail session activity
```

## Session model

A **session** is one AI agent instance working on one project. Sol discovers sessions two ways:

- **Bare sessions**: detected by scanning process trees rooted at terminal multiplexer panes (tmux, zellij). Labeled by working directory and agent type. Monitored but not isolated.
- **Contained sessions**: created explicitly via `sol start`. Run inside an Apple Container with resource caps and filesystem isolation.

Both types appear in the same dashboard. Bare sessions can be promoted to contained sessions.

## Agent detection

Sol identifies and understands these AI coding agents:

| Agent | Process signature | Notes |
|-------|------------------|-------|
| Claude Code | `claude` process tree | Spawns subagents, each with shell sessions |
| Cursor | `cursor` + node workers | Background AI processes |
| Codex | `codex` process tree | OpenAI CLI agent |
| Aider | `aider` python process | Single process, moderate memory |
| Goose | `goose` process tree | Block CLI agent |
| Cline | VS Code extension + node | Runs inside VS Code process tree |

## File isolation via Apple Containers

The key advantage over git worktrees:

| Dimension | Worktrees | Sol containers |
|-----------|-----------|----------------|
| Setup time | `git worktree add` (seconds, scales with repo) | APFS clone (instant, any repo size) |
| Isolation | Git-level (shared .git, lockfile conflicts) | Filesystem-level (full copy-on-write) |
| Build cache | Shared or duplicated | Per-container, isolated |
| Process isolation | None | Full (separate VM) |
| Resource governance | None | Hard memory/CPU caps |
| Crash blast radius | Shared — one crash kills all | Contained — one crash, one session |
| Merge | `git merge` from worktree (conflicts accumulate) | `sol merge` — standard git merge, one time |
| Cleanup | Manual `git worktree remove` | `sol kill` — container gone |

## Snapshot/resume

When Apple Containers support VM checkpointing (via Virtualization.framework):

- `sol snap <name>` freezes the entire VM state: processes, memory, file changes
- `sol resume <name>` restores from the checkpoint — the Claude Code process, its conversation context, subagents, all restored
- This is session durability at the infrastructure layer, not the application layer

Fallback if VM checkpointing isn't available: sol snapshots the surrounding context (branch, uncommitted files, active tasks, recent diffs) so a new session can re-orient quickly.

## Architecture

```
sol (Rust binary)
├── cli/           — clap command implementations
├── watchdog/      — process tree discovery, RSS tracking, alerting
├── container/     — Apple Container lifecycle (Virtualization.framework via objc2)
├── session/       — session model, labeling, state persistence
├── merge/         — bring container changes back to host
├── config/        — sol.toml parsing
└── tui/           — terminal dashboard (ratatui)
```

## Tech stack

- **Language**: Rust
- **macOS integration**: objc2 + Virtualization.framework bindings
- **TUI**: ratatui for the watch dashboard
- **Config**: TOML (zero config by default, optional sol.toml for overrides)
- **Distribution**: `brew install sol`, standalone binary, no runtime dependencies

## Relationship to arpi

Sol and arpi share a philosophy: governed, isolated sessions for AI work. They differ in scope:

| | Sol | arpi |
|---|---|---|
| Target | Developer's Mac | Platform (server) |
| Runtime | Apple Containers | Firecracker microVMs |
| Users | The developer themselves | AI workers at scale |
| Governance | Resource caps + watchdog | Full IAM, secrets, audit, eBPF |
| Network | Local | Multi-node, NATS |

Sol is arpi's local-first entry point. Developers who use Sol already understand arpi's concepts (sessions, templates, resource governance, snapshots) when they're ready for remote workers.

**GTM loop**: developer hits RAM wall -> installs sol -> isolates workstreams -> wants this for AI workers at scale -> arpi.

## Non-goals

- Not a container runtime (not competing with Docker/OrbStack/Lima)
- Not a general-purpose VM manager
- Not a CI/CD tool
- No server component, no cloud dependency
- No dependency on arpi packages or APIs

## Open questions

1. Apple Container API maturity — Virtualization.framework bindings in Rust via objc2 vs calling `container` CLI as subprocess
2. VM checkpointing support — does Virtualization.framework expose save/restore VM state on Apple Silicon?
3. CoW mount semantics — APFS clonefile for instant repo copies, or bind-mount with overlay?
4. Agent detection heuristics — process name matching is fragile, need reliable signatures per agent
