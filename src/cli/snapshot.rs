use anyhow::{bail, Context, Result};
use std::path::Path;

use crate::config::SolConfig;
use crate::state::{InstanceStatus, StateStore};
use crate::vm::client::FirecrackerClient;
use crate::vm::snapshot::{SnapshotEngine, SnapshotTrigger};
use crate::vm::types::{SnapshotCreate, SnapshotType};

pub async fn run_snapshot(
    name: &str,
    _tag: Option<&str>,
    config_path: &Path,
    state_dir: &Path,
) -> Result<()> {
    // Load config and state
    let config = SolConfig::load(config_path)
        .with_context(|| format!("failed to load config from {}", config_path.display()))?;

    let store = StateStore::new(state_dir.to_path_buf());
    let mut state = store.load(name)
        .with_context(|| format!("instance '{}' not found", name))?;

    // Check instance is running
    if !matches!(state.status, InstanceStatus::Running) {
        bail!(
            "instance '{}' is not running (status: {:?}). Can only snapshot running instances.",
            name,
            state.status
        );
    }

    let socket_path = state.socket_path.clone().ok_or_else(|| {
        anyhow::anyhow!("instance '{}' has no socket path recorded", name)
    })?;

    let client = FirecrackerClient::new(socket_path);

    // Pause, snapshot, resume
    client.pause().await.context("failed to pause VM")?;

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

    // Resume immediately
    client.resume().await.context("failed to resume VM after snapshot")?;

    // Update state with latest snapshot
    state.last_snapshot = Some(snap_meta.id.clone());
    store.save(name, &state)?;

    println!("Snapshot '{}' created for instance '{}'", snap_meta.id, name);
    Ok(())
}
