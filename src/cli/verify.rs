use crate::config::SolConfig;
use crate::observe::audit::{AuditEntry, AuditLog};
use anyhow::{Context, Result};
use std::path::Path;

pub fn run_verify(name: &str, config_path: &Path) -> Result<()> {
    let config = SolConfig::load(config_path)
        .with_context(|| format!("failed to load config from {:?}", config_path))?;

    // Read HMAC key
    let hmac_key = std::fs::read(&config.observability.audit_hmac_key_path).with_context(|| {
        format!(
            "failed to read HMAC key from {:?}",
            config.observability.audit_hmac_key_path
        )
    })?;

    // Read audit log from .sol/audit/{name}.ndjson
    let audit_path = Path::new(".sol")
        .join("audit")
        .join(format!("{}.ndjson", name));
    let content = std::fs::read_to_string(&audit_path)
        .with_context(|| format!("failed to read audit log at {:?}", audit_path))?;

    // Parse each line as AuditEntry (newline-delimited JSON)
    let entries: Vec<AuditEntry> = content
        .lines()
        .filter(|line| !line.trim().is_empty())
        .enumerate()
        .map(|(i, line)| {
            serde_json::from_str(line)
                .with_context(|| format!("failed to parse audit entry at line {}", i + 1))
        })
        .collect::<Result<Vec<_>>>()?;

    if entries.is_empty() {
        println!("No audit entries found for instance '{}'.", name);
        return Ok(());
    }

    // Verify the chain
    let result = AuditLog::verify_chain(&entries, &hmac_key);

    if result.valid {
        println!("VALID \u{2014} {} entries verified", result.entries_checked);
    } else {
        let seq = result
            .first_invalid
            .map_or("unknown".to_string(), |s| s.to_string());
        let err = result.error.as_deref().unwrap_or("unknown error");
        println!("INVALID \u{2014} chain broken at sequence {} ({})", seq, err);
    }

    Ok(())
}
