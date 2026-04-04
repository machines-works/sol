use anyhow::{bail, Context, Result};
use std::path::Path;

use crate::state::{InstanceStatus, StateStore};

use super::start::run_start;

pub async fn run_resume(name: &str, config_path: &Path, state_dir: &Path) -> Result<()> {
    // Check instance is paused
    let store = StateStore::new(state_dir.to_path_buf());
    let state = store.load(name)
        .with_context(|| format!("instance '{}' not found", name))?;

    if !matches!(state.status, InstanceStatus::Paused) {
        bail!(
            "instance '{}' is not paused (status: {:?}). Use 'sol start' for stopped instances.",
            name,
            state.status
        );
    }

    // Delegate to run_start which handles snapshot restore
    run_start(name, config_path, state_dir).await
}
