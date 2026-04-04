use serde::Deserialize;
use std::collections::HashMap;
use std::path::PathBuf;

#[derive(Debug, Deserialize)]
pub struct SolConfig {
    pub instance: HashMap<String, InstanceConfig>,
    pub snapshots: SnapshotsConfig,
    pub observability: ObservabilityConfig,
    pub jailer: JailerConfig,
    pub pomba: PombaConfig,
}

#[derive(Debug, Deserialize)]
pub struct InstanceConfig {
    pub vcpus: u32,
    pub memory_mib: u32,
    pub rootfs: PathBuf,
    pub workspace_path: PathBuf,
    pub workspace_size_gb: u32,
    pub source_readonly: PathBuf,
    pub network: String,
    pub pomba_identity: String,
    pub claude_model: String,
    pub seed_files: Vec<String>,
}

#[derive(Debug, Deserialize)]
pub struct SnapshotsConfig {
    pub dir: PathBuf,
    pub retention_days: u32,
    pub diff_interval: String,
}

#[derive(Debug, Deserialize)]
pub struct ObservabilityConfig {
    pub ebpf_enabled: bool,
    pub audit_hmac_key_path: PathBuf,
    pub trajectory_db: String,
    pub otel_endpoint: String,
}

#[derive(Debug, Deserialize)]
pub struct JailerConfig {
    pub uid: u32,
    pub gid: u32,
    pub chroot_base: PathBuf,
}

#[derive(Debug, Deserialize)]
pub struct PombaConfig {
    pub relay: String,
}

impl SolConfig {
    pub fn load(path: &std::path::Path) -> anyhow::Result<Self> {
        let content = std::fs::read_to_string(path)?;
        let config: SolConfig = toml::from_str(&content)?;
        Ok(config)
    }
}
