use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Debug, Serialize, Deserialize)]
pub struct MachineConfig {
    pub vcpu_count: u32,
    pub mem_size_mib: u32,
    pub track_dirty_pages: bool,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct BootSource {
    pub kernel_image_path: PathBuf,
    pub boot_args: String,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Drive {
    pub drive_id: String,
    pub path_on_host: PathBuf,
    pub is_root_device: bool,
    pub is_read_only: bool,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct NetworkInterface {
    pub iface_id: String,
    pub host_dev_name: String,
    pub guest_mac: Option<String>,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Vsock {
    pub guest_cid: u32,
    pub uds_path: PathBuf,
}

#[derive(Debug, Serialize, Deserialize)]
pub enum SnapshotType {
    Full,
    Diff,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct SnapshotCreate {
    pub snapshot_type: SnapshotType,
    pub snapshot_path: PathBuf,
    pub mem_file_path: PathBuf,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct MemBackend {
    pub backend_type: String,
    pub backend_path: PathBuf,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct SnapshotLoad {
    pub snapshot_path: PathBuf,
    pub mem_backend: MemBackend,
    pub resume_vm: bool,
}

#[derive(Debug, Serialize, Deserialize)]
pub enum VmState {
    Paused,
    Resumed,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct VmStateRequest {
    pub state: VmState,
}

#[derive(Debug, Serialize, Deserialize)]
pub enum ActionType {
    InstanceStart,
}

#[derive(Debug, Serialize, Deserialize)]
pub struct Action {
    pub action_type: ActionType,
}
