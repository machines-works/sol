use crate::state::{InstanceStatus, StateStore};
use anyhow::{bail, Context, Result};
use std::io::{Read, Write};
use std::os::unix::net::UnixStream;
use std::path::Path;

pub fn run_exec(name: &str, command: &[String], state_dir: &Path) -> Result<()> {
    let store = StateStore::new(state_dir.to_path_buf());
    let state = store
        .load(name)
        .with_context(|| format!("failed to load state for instance '{}'", name))?;

    match state.status {
        InstanceStatus::Running => {}
        InstanceStatus::Paused => bail!("instance '{}' is paused — resume it first", name),
        InstanceStatus::Stopped => bail!("instance '{}' is stopped — start it first", name),
    }

    // Determine socket directory from instance socket_path or default
    let socket_dir = state
        .socket_path
        .as_ref()
        .and_then(|p| p.parent().map(|pp| pp.to_path_buf()))
        .unwrap_or_else(|| Path::new(".sol").join("sockets").join(name));

    let vsock_path = socket_dir.join("vsock.sock_1024");

    let mut stream = UnixStream::connect(&vsock_path)
        .with_context(|| format!("failed to connect to vsock at {:?}", vsock_path))?;

    // Build command string from args
    let cmd_str = command.join(" ");
    let payload = serde_json::json!({
        "type": "exec",
        "command": cmd_str,
    });

    let payload_bytes = serde_json::to_vec(&payload).context("failed to serialize exec payload")?;

    stream
        .write_all(&payload_bytes)
        .context("failed to send exec command")?;

    // Shutdown write side to signal end of request
    stream
        .shutdown(std::net::Shutdown::Write)
        .context("failed to shutdown write side of stream")?;

    // Read response
    let mut response = String::new();
    stream
        .read_to_string(&mut response)
        .context("failed to read exec response")?;

    print!("{}", response);
    Ok(())
}
