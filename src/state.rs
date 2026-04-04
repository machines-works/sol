use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub enum InstanceStatus {
    Running,
    Paused,
    Stopped,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct InstanceState {
    pub name: String,
    pub status: InstanceStatus,
    pub pid: Option<u32>,
    pub socket_path: Option<PathBuf>,
    pub last_snapshot: Option<String>,
    pub created_at: DateTime<Utc>,
}

pub struct StateStore {
    dir: PathBuf,
}

impl StateStore {
    pub fn new(dir: PathBuf) -> Self {
        Self { dir }
    }

    pub fn save(&self, name: &str, state: &InstanceState) -> Result<()> {
        fs::create_dir_all(&self.dir)
            .with_context(|| format!("failed to create state dir {:?}", self.dir))?;
        let path = self.dir.join(format!("{}.json", name));
        let json = serde_json::to_string_pretty(state)
            .with_context(|| format!("failed to serialize state for {}", name))?;
        fs::write(&path, json)
            .with_context(|| format!("failed to write state file {:?}", path))?;
        Ok(())
    }

    pub fn load(&self, name: &str) -> Result<InstanceState> {
        let path = self.dir.join(format!("{}.json", name));
        let json = fs::read_to_string(&path)
            .with_context(|| format!("state file not found for instance {}", name))?;
        let state: InstanceState = serde_json::from_str(&json)
            .with_context(|| format!("failed to parse state file {:?}", path))?;
        Ok(state)
    }

    pub fn list(&self) -> Result<Vec<InstanceState>> {
        if !self.dir.exists() {
            return Ok(vec![]);
        }
        let mut states: Vec<InstanceState> = fs::read_dir(&self.dir)
            .with_context(|| format!("failed to read state dir {:?}", self.dir))?
            .filter_map(|entry| {
                let entry = entry.ok()?;
                let path = entry.path();
                if path.extension()?.to_str()? == "json" {
                    let json = fs::read_to_string(&path).ok()?;
                    serde_json::from_str(&json).ok()
                } else {
                    None
                }
            })
            .collect();
        states.sort_by(|a, b| a.name.cmp(&b.name));
        Ok(states)
    }

    pub fn remove(&self, name: &str) -> Result<()> {
        let path = self.dir.join(format!("{}.json", name));
        fs::remove_file(&path)
            .with_context(|| format!("failed to remove state file for instance {}", name))?;
        Ok(())
    }
}
