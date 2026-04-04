use sol::observe::trajectory::{StepEvent, TrajectoryStore};
use tempfile::TempDir;

#[test]
fn insert_and_query_step_events() {
    let dir = TempDir::new().unwrap();
    let db_path = dir.path().join("test.db");
    let store = TrajectoryStore::open(&db_path).unwrap();
    let event = StepEvent {
        id: "step-001".into(),
        instance: "sandbox-001".into(),
        seq: 1,
        action: "tool_call".into(),
        detail: "Bash: ls /workspace".into(),
        tokens_in: 100,
        tokens_out: 50,
        duration_ms: 250,
        created_at: chrono::Utc::now(),
    };
    store.insert_step(&event).unwrap();
    let events = store.query_steps("sandbox-001", None, None).unwrap();
    assert_eq!(events.len(), 1);
    assert_eq!(events[0].action, "tool_call");
    assert_eq!(events[0].detail, "Bash: ls /workspace");
}

#[test]
fn query_steps_by_action_type() {
    let dir = TempDir::new().unwrap();
    let store = TrajectoryStore::open(&dir.path().join("test.db")).unwrap();
    store.insert_step(&StepEvent::new("sb-001", 1, "tool_call", "bash")).unwrap();
    store.insert_step(&StepEvent::new("sb-001", 2, "llm_turn", "thinking")).unwrap();
    store.insert_step(&StepEvent::new("sb-001", 3, "tool_call", "read")).unwrap();
    let tool_calls = store.query_steps("sb-001", Some("tool_call"), None).unwrap();
    assert_eq!(tool_calls.len(), 2);
}

#[test]
fn query_steps_since_timestamp() {
    let dir = TempDir::new().unwrap();
    let store = TrajectoryStore::open(&dir.path().join("test.db")).unwrap();
    let old = chrono::Utc::now() - chrono::Duration::hours(2);
    let recent = chrono::Utc::now();
    let mut e1 = StepEvent::new("sb-001", 1, "tool_call", "old");
    e1.created_at = old;
    store.insert_step(&e1).unwrap();
    let mut e2 = StepEvent::new("sb-001", 2, "tool_call", "recent");
    e2.created_at = recent;
    store.insert_step(&e2).unwrap();
    let cutoff = chrono::Utc::now() - chrono::Duration::hours(1);
    let results = store.query_steps("sb-001", None, Some(cutoff)).unwrap();
    assert_eq!(results.len(), 1);
    assert_eq!(results[0].detail, "recent");
}
