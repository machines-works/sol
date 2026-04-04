use sol::vm::types::*;
use sol::vm::client::FirecrackerClient;
use std::path::PathBuf;

#[test]
fn serialize_machine_config() {
    let config = MachineConfig { vcpu_count: 4, mem_size_mib: 8192, track_dirty_pages: true };
    let json = serde_json::to_string(&config).unwrap();
    assert!(json.contains("\"vcpu_count\":4"));
    assert!(json.contains("\"track_dirty_pages\":true"));
}

#[test]
fn serialize_drive() {
    let drive = Drive {
        drive_id: "rootfs".to_string(),
        path_on_host: PathBuf::from("/images/rootfs.ext4"),
        is_root_device: true,
        is_read_only: false,
    };
    let json = serde_json::to_string(&drive).unwrap();
    assert!(json.contains("\"drive_id\":\"rootfs\""));
    assert!(json.contains("\"is_root_device\":true"));
}

#[test]
fn serialize_boot_source() {
    let boot = BootSource {
        kernel_image_path: PathBuf::from("/kernel/vmlinux"),
        boot_args: "console=ttyS0 reboot=k panic=1 pci=off".to_string(),
    };
    let json = serde_json::to_string(&boot).unwrap();
    assert!(json.contains("\"kernel_image_path\":\"/kernel/vmlinux\""));
}

#[test]
fn serialize_snapshot_create() {
    let snap = SnapshotCreate {
        snapshot_type: SnapshotType::Full,
        snapshot_path: PathBuf::from("./vmstate"),
        mem_file_path: PathBuf::from("./memory"),
    };
    let json = serde_json::to_string(&snap).unwrap();
    assert!(json.contains("\"snapshot_type\":\"Full\""));
}

#[test]
fn serialize_snapshot_load() {
    let load = SnapshotLoad {
        snapshot_path: PathBuf::from("./vmstate"),
        mem_backend: MemBackend {
            backend_type: "File".to_string(),
            backend_path: PathBuf::from("./memory"),
        },
        resume_vm: true,
    };
    let json = serde_json::to_string(&load).unwrap();
    assert!(json.contains("\"resume_vm\":true"));
    assert!(json.contains("\"backend_type\":\"File\""));
}

#[test]
fn serialize_vm_state() {
    let state = VmStateRequest { state: VmState::Paused };
    let json = serde_json::to_string(&state).unwrap();
    assert_eq!(json, r#"{"state":"Paused"}"#);

    let state = VmStateRequest { state: VmState::Resumed };
    let json = serde_json::to_string(&state).unwrap();
    assert_eq!(json, r#"{"state":"Resumed"}"#);
}

#[test]
fn serialize_action() {
    let action = Action { action_type: ActionType::InstanceStart };
    let json = serde_json::to_string(&action).unwrap();
    assert_eq!(json, r#"{"action_type":"InstanceStart"}"#);
}

#[test]
fn client_new_sets_socket_path() {
    let client = FirecrackerClient::new(PathBuf::from("/tmp/fc.sock"));
    assert_eq!(client.socket_path(), PathBuf::from("/tmp/fc.sock"));
}
