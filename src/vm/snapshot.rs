use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum SnapshotTrigger {
    Manual,
    Scheduled,
    PreUpdate,
    CrashRecovery,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SnapshotMetadata {
    pub id: String,
    pub instance: String,
    pub trigger: SnapshotTrigger,
    pub is_diff: bool,
    pub created_at: DateTime<Utc>,
}

pub struct SnapshotEngine {
    base_dir: PathBuf,
}

impl SnapshotEngine {
    pub fn new(base_dir: PathBuf) -> Self {
        Self { base_dir }
    }

    /// Returns the path to a snapshot's directory.
    pub fn snapshot_dir(&self, instance: &str, snapshot_id: &str) -> PathBuf {
        self.base_dir.join(instance).join(snapshot_id)
    }

    /// Creates a snapshot directory and metadata file, returns the metadata.
    pub fn record(
        &self,
        instance: &str,
        trigger: SnapshotTrigger,
        is_diff: bool,
    ) -> Result<SnapshotMetadata> {
        let created_at = Utc::now();
        let id = created_at.format("%Y%m%dT%H%M%S%.3fZ").to_string();

        let snap_dir = self.snapshot_dir(instance, &id);
        fs::create_dir_all(&snap_dir)
            .with_context(|| format!("failed to create snapshot dir: {}", snap_dir.display()))?;

        let metadata = SnapshotMetadata {
            id,
            instance: instance.to_string(),
            trigger,
            is_diff,
            created_at,
        };

        let meta_path = snap_dir.join("metadata.json");
        let json = serde_json::to_string_pretty(&metadata)
            .context("failed to serialize snapshot metadata")?;
        fs::write(&meta_path, json)
            .with_context(|| format!("failed to write metadata to {}", meta_path.display()))?;

        Ok(metadata)
    }

    /// Lists all snapshots for an instance, most recent first.
    pub fn list(&self, instance: &str) -> Result<Vec<SnapshotMetadata>> {
        let instance_dir = self.base_dir.join(instance);
        if !instance_dir.exists() {
            return Ok(vec![]);
        }

        let mut snapshots = Vec::new();
        for entry in fs::read_dir(&instance_dir)
            .with_context(|| format!("failed to read instance dir: {}", instance_dir.display()))?
        {
            let entry = entry.context("failed to read directory entry")?;
            let meta_path = entry.path().join("metadata.json");
            if meta_path.exists() {
                let json = fs::read_to_string(&meta_path)
                    .with_context(|| format!("failed to read {}", meta_path.display()))?;
                let meta: SnapshotMetadata = serde_json::from_str(&json)
                    .with_context(|| format!("failed to parse {}", meta_path.display()))?;
                snapshots.push(meta);
            }
        }

        // Sort most recent first
        snapshots.sort_by(|a, b| b.created_at.cmp(&a.created_at));
        Ok(snapshots)
    }

    /// Returns the most recent snapshot for an instance, if any.
    pub fn latest(&self, instance: &str) -> Result<Option<SnapshotMetadata>> {
        let snapshots = self.list(instance)?;
        Ok(snapshots.into_iter().next())
    }

    /// Removes all but `keep` most recent snapshots. Returns count removed.
    pub fn prune(&self, instance: &str, keep: usize) -> Result<usize> {
        let snapshots = self.list(instance)?;
        if snapshots.len() <= keep {
            return Ok(0);
        }

        let to_remove = &snapshots[keep..];
        let mut removed = 0;
        for meta in to_remove {
            let snap_dir = self.snapshot_dir(instance, &meta.id);
            fs::remove_dir_all(&snap_dir)
                .with_context(|| format!("failed to remove snapshot dir: {}", snap_dir.display()))?;
            removed += 1;
        }
        Ok(removed)
    }
}
