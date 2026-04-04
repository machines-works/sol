use crate::config::SolConfig;
use crate::observe::trajectory::TrajectoryStore;
use anyhow::{Context, Result};
use chrono::{Duration, Utc};
use std::path::Path;

pub fn run_logs(
    name: &str,
    since: Option<&str>,
    event_type: Option<&str>,
    config_path: &Path,
) -> Result<()> {
    let config = SolConfig::load(config_path)
        .with_context(|| format!("failed to load config from {:?}", config_path))?;

    // Strip "sqlite://" prefix from trajectory_db path
    let db_path_str = config
        .observability
        .trajectory_db
        .strip_prefix("sqlite://")
        .unwrap_or(&config.observability.trajectory_db);
    let db_path = Path::new(db_path_str);

    let store = TrajectoryStore::open(db_path)
        .with_context(|| format!("failed to open trajectory database at {:?}", db_path))?;

    let since_dt = since.map(|s| {
        let dur = parse_duration(s);
        Utc::now() - dur
    });

    let steps = store
        .query_steps(name, event_type, since_dt)
        .context("failed to query trajectory steps")?;

    if steps.is_empty() {
        println!("No events found for instance '{}'.", name);
        return Ok(());
    }

    for step in &steps {
        let time = step.created_at.format("%Y-%m-%d %H:%M:%S");
        println!(
            "{} [{}] seq={} {} | tokens: {}/{} | {}ms",
            time, step.action, step.seq, step.detail, step.tokens_in, step.tokens_out,
            step.duration_ms,
        );
    }

    println!("\nTotal: {} events", steps.len());
    Ok(())
}

fn parse_duration(s: &str) -> Duration {
    let s = s.trim();
    if let Some(num) = s.strip_suffix('d') {
        if let Ok(n) = num.parse::<i64>() {
            return Duration::days(n);
        }
    }
    if let Some(num) = s.strip_suffix('h') {
        if let Ok(n) = num.parse::<i64>() {
            return Duration::hours(n);
        }
    }
    if let Some(num) = s.strip_suffix('m') {
        if let Ok(n) = num.parse::<i64>() {
            return Duration::minutes(n);
        }
    }
    // Default: 1 hour
    Duration::hours(1)
}
