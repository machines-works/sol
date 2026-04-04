use chrono::{DateTime, Utc};
use hmac::{Hmac, Mac};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

type HmacSha256 = Hmac<Sha256>;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct AuditEntry {
    pub timestamp: DateTime<Utc>,
    pub event_type: String,
    pub instance: String,
    pub pid: u32,
    pub uid: u32,
    pub detail: String,
    pub prev_hash: String,
    pub entry_hash: String,
    pub hmac_signature: String,
    pub sequence: u64,
}

impl AuditEntry {
    pub fn new(
        event_type: &str,
        instance: &str,
        pid: u32,
        uid: u32,
        detail: &str,
    ) -> Self {
        Self {
            timestamp: Utc::now(),
            event_type: event_type.to_string(),
            instance: instance.to_string(),
            pid,
            uid,
            detail: detail.to_string(),
            prev_hash: String::new(),
            entry_hash: String::new(),
            hmac_signature: String::new(),
            sequence: 0,
        }
    }

    pub fn canonical(&self) -> String {
        format!(
            "{}|{}|{}|{}|{}|{}",
            self.timestamp.to_rfc3339(),
            self.event_type,
            self.instance,
            self.pid,
            self.uid,
            self.detail,
        )
    }
}

pub struct AuditLog {
    hmac_key: Vec<u8>,
    prev_hash: String,
    sequence: u64,
}

impl AuditLog {
    pub fn new(key: &[u8]) -> Self {
        Self {
            hmac_key: key.to_vec(),
            prev_hash: String::new(),
            sequence: 0,
        }
    }

    pub fn sign(&mut self, mut entry: AuditEntry) -> AuditEntry {
        self.sequence += 1;
        entry.sequence = self.sequence;
        entry.prev_hash = self.prev_hash.clone();

        // entry_hash = hex(SHA256(canonical))
        let canonical = entry.canonical();
        let mut hasher = Sha256::new();
        hasher.update(canonical.as_bytes());
        let hash_bytes = hasher.finalize();
        let entry_hash = hex::encode(hash_bytes);
        entry.entry_hash = entry_hash.clone();

        // hmac_signature = hex(HMAC-SHA256(entry_hash))
        let mut mac = HmacSha256::new_from_slice(&self.hmac_key)
            .expect("HMAC can take key of any size");
        mac.update(entry_hash.as_bytes());
        let mac_bytes = mac.finalize().into_bytes();
        entry.hmac_signature = hex::encode(mac_bytes);

        self.prev_hash = entry_hash;
        entry
    }

    pub fn verify_chain(entries: &[AuditEntry], hmac_key: &[u8]) -> VerifyResult {
        let mut expected_prev_hash = String::new();

        for (i, entry) in entries.iter().enumerate() {
            // 1. Check prev_hash links correctly
            if entry.prev_hash != expected_prev_hash {
                return VerifyResult {
                    valid: false,
                    entries_checked: i,
                    first_invalid: Some(entry.sequence),
                    error: Some(format!(
                        "sequence {}: prev_hash mismatch",
                        entry.sequence
                    )),
                };
            }

            // 2. Verify entry_hash matches SHA256 of canonical content
            let canonical = entry.canonical();
            let mut hasher = Sha256::new();
            hasher.update(canonical.as_bytes());
            let computed_hash = hex::encode(hasher.finalize());
            if computed_hash != entry.entry_hash {
                return VerifyResult {
                    valid: false,
                    entries_checked: i,
                    first_invalid: Some(entry.sequence),
                    error: Some(format!(
                        "sequence {}: entry_hash mismatch (possible tampering)",
                        entry.sequence
                    )),
                };
            }

            // 3. Verify HMAC signature
            let mut mac = HmacSha256::new_from_slice(hmac_key)
                .expect("HMAC can take key of any size");
            mac.update(entry.entry_hash.as_bytes());
            let expected_mac = hex::encode(mac.finalize().into_bytes());
            if expected_mac != entry.hmac_signature {
                return VerifyResult {
                    valid: false,
                    entries_checked: i,
                    first_invalid: Some(entry.sequence),
                    error: Some(format!(
                        "sequence {}: hmac_signature mismatch (wrong key or tampered)",
                        entry.sequence
                    )),
                };
            }

            expected_prev_hash = entry.entry_hash.clone();
        }

        VerifyResult {
            valid: true,
            entries_checked: entries.len(),
            first_invalid: None,
            error: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct VerifyResult {
    pub valid: bool,
    pub entries_checked: usize,
    pub first_invalid: Option<u64>,
    pub error: Option<String>,
}
