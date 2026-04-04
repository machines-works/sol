use anyhow::{Context, Result};
use chrono::{DateTime, Utc};
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};
use std::path::Path;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct StepEvent {
    pub id: String,
    pub instance: String,
    pub seq: i32,
    pub action: String,
    pub detail: String,
    pub tokens_in: i32,
    pub tokens_out: i32,
    pub duration_ms: i32,
    pub created_at: DateTime<Utc>,
}

impl StepEvent {
    pub fn new(instance: &str, seq: i32, action: &str, detail: &str) -> Self {
        Self {
            id: uuid::Uuid::new_v4().to_string(),
            instance: instance.to_string(),
            seq,
            action: action.to_string(),
            detail: detail.to_string(),
            tokens_in: 0,
            tokens_out: 0,
            duration_ms: 0,
            created_at: Utc::now(),
        }
    }
}

pub struct TrajectoryStore {
    conn: Connection,
}

impl TrajectoryStore {
    pub fn open(path: &Path) -> Result<Self> {
        let conn = Connection::open(path)
            .with_context(|| format!("Failed to open SQLite database at {:?}", path))?;

        conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS step_events (
                id          TEXT NOT NULL PRIMARY KEY,
                instance    TEXT NOT NULL,
                seq         INTEGER NOT NULL,
                action      TEXT NOT NULL,
                detail      TEXT NOT NULL,
                tokens_in   INTEGER NOT NULL DEFAULT 0,
                tokens_out  INTEGER NOT NULL DEFAULT 0,
                duration_ms INTEGER NOT NULL DEFAULT 0,
                created_at  TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_step_events_instance_created_at
                ON step_events (instance, created_at);
            CREATE INDEX IF NOT EXISTS idx_step_events_instance_action
                ON step_events (instance, action);",
        )
        .context("Failed to initialise step_events table")?;

        Ok(Self { conn })
    }

    pub fn insert_step(&self, event: &StepEvent) -> Result<()> {
        self.conn.execute(
            "INSERT INTO step_events
                (id, instance, seq, action, detail, tokens_in, tokens_out, duration_ms, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
            params![
                event.id,
                event.instance,
                event.seq,
                event.action,
                event.detail,
                event.tokens_in,
                event.tokens_out,
                event.duration_ms,
                event.created_at.to_rfc3339(),
            ],
        )
        .context("Failed to insert step event")?;
        Ok(())
    }

    pub fn query_steps(
        &self,
        instance: &str,
        action: Option<&str>,
        since: Option<DateTime<Utc>>,
    ) -> Result<Vec<StepEvent>> {
        // Build query dynamically based on optional filters
        let mut sql = "SELECT id, instance, seq, action, detail, \
                              tokens_in, tokens_out, duration_ms, created_at \
                       FROM step_events \
                       WHERE instance = ?1"
            .to_string();

        if action.is_some() {
            sql.push_str(" AND action = ?2");
        }
        if since.is_some() {
            let param_idx = if action.is_some() { 3 } else { 2 };
            sql.push_str(&format!(" AND created_at >= ?{}", param_idx));
        }
        sql.push_str(" ORDER BY created_at ASC");

        let mut stmt = self.conn.prepare(&sql).context("Failed to prepare query")?;

        let row_to_event = |row: &rusqlite::Row| -> rusqlite::Result<StepEvent> {
            let created_at_str: String = row.get(8)?;
            let created_at = created_at_str
                .parse::<DateTime<Utc>>()
                .map_err(|e| rusqlite::Error::FromSqlConversionFailure(
                    8,
                    rusqlite::types::Type::Text,
                    Box::new(e),
                ))?;
            Ok(StepEvent {
                id: row.get(0)?,
                instance: row.get(1)?,
                seq: row.get(2)?,
                action: row.get(3)?,
                detail: row.get(4)?,
                tokens_in: row.get(5)?,
                tokens_out: row.get(6)?,
                duration_ms: row.get(7)?,
                created_at,
            })
        };

        let events = match (action, since) {
            (Some(a), Some(s)) => stmt
                .query_map(
                    params![instance, a, s.to_rfc3339()],
                    row_to_event,
                )
                .context("Failed to execute query")?,
            (Some(a), None) => stmt
                .query_map(params![instance, a], row_to_event)
                .context("Failed to execute query")?,
            (None, Some(s)) => stmt
                .query_map(params![instance, s.to_rfc3339()], row_to_event)
                .context("Failed to execute query")?,
            (None, None) => stmt
                .query_map(params![instance], row_to_event)
                .context("Failed to execute query")?,
        };

        events
            .collect::<rusqlite::Result<Vec<_>>>()
            .context("Failed to collect step events")
    }
}
