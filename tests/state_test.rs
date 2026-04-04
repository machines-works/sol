use sol::state::{InstanceState, InstanceStatus, StateStore};
use tempfile::TempDir;

#[test]
fn save_and_load_state() {
    let dir = TempDir::new().unwrap();
    let store = StateStore::new(dir.path().to_path_buf());
    let state = InstanceState {
        name: "sandbox-001".to_string(),
        status: InstanceStatus::Running,
        pid: Some(12345),
        socket_path: Some("/tmp/fc.sock".into()),
        last_snapshot: None,
        created_at: chrono::Utc::now(),
    };
    store.save("sandbox-001", &state).unwrap();
    let loaded = store.load("sandbox-001").unwrap();
    assert_eq!(loaded.name, "sandbox-001");
    assert!(matches!(loaded.status, InstanceStatus::Running));
    assert_eq!(loaded.pid, Some(12345));
}

#[test]
fn list_instances() {
    let dir = TempDir::new().unwrap();
    let store = StateStore::new(dir.path().to_path_buf());
    let state1 = InstanceState {
        name: "sandbox-001".to_string(),
        status: InstanceStatus::Running,
        pid: Some(100),
        socket_path: None,
        last_snapshot: None,
        created_at: chrono::Utc::now(),
    };
    let state2 = InstanceState {
        name: "sandbox-002".to_string(),
        status: InstanceStatus::Paused,
        pid: None,
        socket_path: None,
        last_snapshot: Some("2026-04-04T120000Z".to_string()),
        created_at: chrono::Utc::now(),
    };
    store.save("sandbox-001", &state1).unwrap();
    store.save("sandbox-002", &state2).unwrap();
    let all = store.list().unwrap();
    assert_eq!(all.len(), 2);
}

#[test]
fn load_nonexistent_returns_error() {
    let dir = TempDir::new().unwrap();
    let store = StateStore::new(dir.path().to_path_buf());
    assert!(store.load("nonexistent").is_err());
}
