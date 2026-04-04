use anyhow::{bail, Context, Result};
use std::path::Path;

use crate::config::SolConfig;
use crate::state::{InstanceStatus, StateStore};
use crate::vm::client::FirecrackerClient;
use crate::vm::snapshot::{SnapshotEngine, SnapshotTrigger};
use crate::vm::types::{SnapshotCreate, SnapshotType};

pub async fn run_pause(name: &str, config_path: &Path, state_dir: &Path) -> Result<()> {
    // Load config and state
    let config = SolConfig::load(config_path)
        .with_context(|| format!("failed to load config from {}", config_path.display()))?;

    let store = StateStore::new(state_dir.to_path_buf());
    let mut state = store.load(name)
        .with_context(|| format!("instance '{}' not found", name))?;

    // Check instance is running
    if !matches!(state.status, InstanceStatus::Running) {
        bail!("instance '{}' is not running (status: {:?})", name, state.status);
    }

    let pid = state.pid.ok_or_else(|| {
        anyhow::anyhow!("instance '{}' has no PID recorded", name)
    })?;

    let socket_path = state.socket_path.clone().ok_or_else(|| {
        anyhow::anyhow!("instance '{}' has no socket path recorded", name)
    })?;

    let client = FirecrackerClient::new(socket_path);

    // Pause the VM
    client.pause().await.context("failed to pause VM")?;

    // Create full snapshot
    let snap_engine = SnapshotEngine::new(config.snapshots.dir.clone());
    let snap_meta = snap_engine.record(name, SnapshotTrigger::Manual, false)?;
    let snap_dir = snap_engine.snapshot_dir(name, &snap_meta.id);

    client
        .create_snapshot(&SnapshotCreate {
            snapshot_type: SnapshotType::Full,
            snapshot_path: snap_dir.join("snapshot"),
            mem_file_path: snap_dir.join("mem"),
        })
        .await
        .context("failed to create snapshot")?;

    println!("Snapshot created: {}", snap_meta.id);

    // Kill the Firecracker process
    unsafe {
        libc::kill(pid as i32, libc::SIGTERM);
    }

    // Update state to Paused
    state.status = InstanceStatus::Paused;
    state.pid = None;
    state.last_snapshot = Some(snap_meta.id);
    store.save(name, &state)?;

    // Prune old snapshots (keep 5)
    let pruned = snap_engine.prune(name, 5)?;
    if pruned > 0 {
        println!("Pruned {} old snapshot(s)", pruned);
    }

    println!("Instance '{}' paused.", name);
    Ok(())
}
