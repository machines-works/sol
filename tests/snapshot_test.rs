use sol::vm::snapshot::{SnapshotEngine, SnapshotTrigger};
use tempfile::TempDir;

#[test]
fn record_snapshot_creates_metadata() {
    let dir = TempDir::new().unwrap();
    let engine = SnapshotEngine::new(dir.path().to_path_buf());
    let meta = engine.record("sandbox-001", SnapshotTrigger::Manual, false).unwrap();
    assert_eq!(meta.instance, "sandbox-001");
    assert!(matches!(meta.trigger, SnapshotTrigger::Manual));
    assert!(!meta.is_diff);
    let snap_dir = dir.path().join("sandbox-001").join(&meta.id);
    assert!(snap_dir.exists());
    assert!(snap_dir.join("metadata.json").exists());
}

#[test]
fn list_snapshots_returns_sorted_by_time() {
    let dir = TempDir::new().unwrap();
    let engine = SnapshotEngine::new(dir.path().to_path_buf());
    let _s1 = engine.record("sandbox-001", SnapshotTrigger::Manual, false).unwrap();
    std::thread::sleep(std::time::Duration::from_millis(10));
    let _s2 = engine.record("sandbox-001", SnapshotTrigger::Scheduled, true).unwrap();
    let list = engine.list("sandbox-001").unwrap();
    assert_eq!(list.len(), 2);
    assert!(list[0].created_at >= list[1].created_at); // Most recent first
}

#[test]
fn latest_returns_most_recent() {
    let dir = TempDir::new().unwrap();
    let engine = SnapshotEngine::new(dir.path().to_path_buf());
    let _s1 = engine.record("sandbox-001", SnapshotTrigger::Manual, false).unwrap();
    std::thread::sleep(std::time::Duration::from_millis(10));
    let s2 = engine.record("sandbox-001", SnapshotTrigger::Manual, false).unwrap();
    let latest = engine.latest("sandbox-001").unwrap().unwrap();
    assert_eq!(latest.id, s2.id);
}

#[test]
fn prune_removes_old_snapshots() {
    let dir = TempDir::new().unwrap();
    let engine = SnapshotEngine::new(dir.path().to_path_buf());
    for _ in 0..5 {
        engine.record("sandbox-001", SnapshotTrigger::Manual, false).unwrap();
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
    assert_eq!(engine.list("sandbox-001").unwrap().len(), 5);
    let removed = engine.prune("sandbox-001", 2).unwrap();
    assert_eq!(removed, 3);
    assert_eq!(engine.list("sandbox-001").unwrap().len(), 2);
}
