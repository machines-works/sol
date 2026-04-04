use sol::observe::audit::{AuditEntry, AuditLog};

#[test]
fn sign_entry_adds_sequence_and_hmac() {
    let mut log = AuditLog::new(b"test-key-32-bytes-long-enough!!!");
    let entry = AuditEntry {
        timestamp: chrono::Utc::now(),
        event_type: "execve".into(),
        instance: "sandbox-001".into(),
        pid: 1234,
        uid: 1000,
        detail: "bash -c echo hello".into(),
        prev_hash: String::new(),
        entry_hash: String::new(),
        hmac_signature: String::new(),
        sequence: 0,
    };
    let signed = log.sign(entry);
    assert_eq!(signed.sequence, 1);
    assert!(!signed.entry_hash.is_empty());
    assert!(!signed.hmac_signature.is_empty());
    assert!(signed.prev_hash.is_empty()); // First entry
}

#[test]
fn chain_links_entries() {
    let mut log = AuditLog::new(b"test-key-32-bytes-long-enough!!!");
    let e1 = log.sign(AuditEntry::new("execve", "sb-001", 100, 1000, "ls"));
    let e2 = log.sign(AuditEntry::new("openat", "sb-001", 100, 1000, "/etc/passwd"));
    assert_eq!(e2.prev_hash, e1.entry_hash);
    assert_eq!(e2.sequence, 2);
}

#[test]
fn verify_valid_chain() {
    let mut log = AuditLog::new(b"test-key-32-bytes-long-enough!!!");
    let e1 = log.sign(AuditEntry::new("execve", "sb-001", 1, 1000, "a"));
    let e2 = log.sign(AuditEntry::new("openat", "sb-001", 1, 1000, "b"));
    let e3 = log.sign(AuditEntry::new("tcp_send", "sb-001", 1, 1000, "c"));
    let result = AuditLog::verify_chain(&[e1, e2, e3], b"test-key-32-bytes-long-enough!!!");
    assert!(result.valid);
    assert_eq!(result.entries_checked, 3);
}

#[test]
fn verify_detects_tampered_entry() {
    let mut log = AuditLog::new(b"test-key-32-bytes-long-enough!!!");
    let e1 = log.sign(AuditEntry::new("execve", "sb-001", 1, 1000, "a"));
    let mut e2 = log.sign(AuditEntry::new("openat", "sb-001", 1, 1000, "b"));
    let e3 = log.sign(AuditEntry::new("tcp_send", "sb-001", 1, 1000, "c"));
    e2.detail = "TAMPERED".to_string();
    let result = AuditLog::verify_chain(&[e1, e2, e3], b"test-key-32-bytes-long-enough!!!");
    assert!(!result.valid);
    assert_eq!(result.first_invalid, Some(2));
}

#[test]
fn verify_detects_wrong_key() {
    let mut log = AuditLog::new(b"test-key-32-bytes-long-enough!!!");
    let e1 = log.sign(AuditEntry::new("execve", "sb-001", 1, 1000, "a"));
    let result = AuditLog::verify_chain(&[e1], b"wrong-key-32-bytes-long-enough!!");
    assert!(!result.valid);
}
