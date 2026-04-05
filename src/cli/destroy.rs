use anyhow::{Context, Result};
use std::path::Path;

use crate::state::{InstanceStatus, StateStore};
use crate::vm::network::TapDevice;

pub fn run_destroy(name: &str, state_dir: &Path) -> Result<()> {
    let store = StateStore::new(state_dir.to_path_buf());
    let state = store.load(name)
        .with_context(|| format!("instance '{}' not found", name))?;

    // Kill process if running
    if let Some(pid) = state.pid {
        if matches!(state.status, InstanceStatus::Running) {
            // Send SIGTERM first
            unsafe {
                libc::kill(pid as i32, libc::SIGTERM);
            }

            // Wait 500ms then SIGKILL if still alive
            std::thread::sleep(std::time::Duration::from_millis(500));
            unsafe {
                // kill with signal 0 checks if process exists
                if libc::kill(pid as i32, 0) == 0 {
                    libc::kill(pid as i32, libc::SIGKILL);
                }
            }
        }
    }

    // Clean up tap device
    let tap = TapDevice::for_instance(name);
    if let Err(e) = tap.destroy() {
        eprintln!("warning: failed to remove tap device {}: {}", tap.name, e);
    }

    // Remove state file (keeps workspace + snapshots)
    store.remove(name)?;

    println!("Destroyed instance '{}'. Workspace and snapshots retained.", name);
    Ok(())
}
