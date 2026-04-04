use crate::state::{InstanceState, InstanceStatus, StateStore};
use anyhow::Result;
use std::path::Path;

pub fn run_status(name: Option<&str>, state_dir: &Path) -> Result<()> {
    let store = StateStore::new(state_dir.to_path_buf());
    match name {
        Some(n) => {
            let state = store.load(n)?;
            print_instance(&state);
        }
        None => {
            let all = store.list()?;
            if all.is_empty() {
                println!("No instances found.");
                return Ok(());
            }
            for state in &all {
                print_instance(state);
                println!();
            }
        }
    }
    Ok(())
}

pub fn run_list(state_dir: &Path) -> Result<()> {
    let store = StateStore::new(state_dir.to_path_buf());
    let all = store.list()?;
    if all.is_empty() {
        println!("No instances.");
        return Ok(());
    }
    println!("{:<20} {:<10} {:<10} {}", "NAME", "STATUS", "PID", "LAST SNAPSHOT");
    println!("{}", "-".repeat(60));
    for state in &all {
        let status = match state.status {
            InstanceStatus::Running => "running",
            InstanceStatus::Paused => "paused",
            InstanceStatus::Stopped => "stopped",
        };
        let pid = state.pid.map_or("-".to_string(), |p| p.to_string());
        let snap = state.last_snapshot.as_deref().unwrap_or("-");
        println!("{:<20} {:<10} {:<10} {}", state.name, status, pid, snap);
    }
    Ok(())
}

fn print_instance(state: &InstanceState) {
    let status = match state.status {
        InstanceStatus::Running => "running",
        InstanceStatus::Paused => "paused",
        InstanceStatus::Stopped => "stopped",
    };
    println!("Name:          {}", state.name);
    println!("Status:        {}", status);
    println!(
        "PID:           {}",
        state.pid.map_or("-".to_string(), |p| p.to_string())
    );
    println!(
        "Last Snapshot: {}",
        state.last_snapshot.as_deref().unwrap_or("-")
    );
    println!("Created At:    {}", state.created_at.format("%Y-%m-%d %H:%M:%S UTC"));
}
