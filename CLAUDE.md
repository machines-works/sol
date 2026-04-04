# Sol

Persistent Firecracker sandbox runtime. Manages microVMs with snapshot/resume for long-lived Claude instances.

## Build & Test

- Build: `cargo build`
- Test: `cargo test`
- Run: `cargo run -- <command>`

## Architecture

- `src/config.rs` — sol.toml parsing
- `src/vm/` — Firecracker API client, snapshot engine, jailer
- `src/observe/` — Audit log (HMAC chain), trajectory store (SQLite)
- `src/cli/` — CLI command implementations
- `images/` — VM rootfs image build
- `tests/` — Integration tests

## Conventions

- Error handling: `anyhow::Result<T>` everywhere, propagate with `?`
- Async: tokio runtime, async fn for all I/O
- Logging: `tracing` crate, structured fields
- Config: `sol.toml` in working directory or `--config` flag
- Tests: `tests/` directory, `*_test.rs` naming
