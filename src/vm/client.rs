use anyhow::{Context, Result};
use serde::Serialize;
use std::path::PathBuf;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::UnixStream;

use super::types::{
    Action, BootSource, Drive, MachineConfig, NetworkInterface, SnapshotCreate, SnapshotLoad,
    VmState, VmStateRequest, Vsock,
};

pub struct FirecrackerClient {
    socket_path: PathBuf,
}

impl FirecrackerClient {
    pub fn new(socket_path: PathBuf) -> Self {
        Self { socket_path }
    }

    pub fn socket_path(&self) -> PathBuf {
        self.socket_path.clone()
    }

    async fn put(&self, path: &str, body: &impl Serialize) -> Result<()> {
        self.request("PUT", path, body).await
    }

    async fn patch(&self, path: &str, body: &impl Serialize) -> Result<()> {
        self.request("PATCH", path, body).await
    }

    async fn request(&self, method: &str, path: &str, body: &impl Serialize) -> Result<()> {
        let json = serde_json::to_string(body).context("failed to serialize request body")?;
        let request = format!(
            "{} {} HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: {}\r\nAccept: */*\r\n\r\n{}",
            method,
            path,
            json.len(),
            json
        );

        let mut stream = UnixStream::connect(&self.socket_path)
            .await
            .with_context(|| format!("failed to connect to socket {:?}", self.socket_path))?;

        stream
            .write_all(request.as_bytes())
            .await
            .context("failed to write HTTP request")?;

        // Read response status line to check for errors
        let mut response = Vec::new();
        let mut buf = [0u8; 4096];
        loop {
            let n = stream.read(&mut buf).await.context("failed to read response")?;
            if n == 0 {
                break;
            }
            response.extend_from_slice(&buf[..n]);
            // Stop once we have the status line (ends with \r\n)
            if response.windows(2).any(|w| w == b"\r\n") {
                break;
            }
        }

        let status_line = std::str::from_utf8(&response)
            .unwrap_or("")
            .lines()
            .next()
            .unwrap_or("");

        // Firecracker returns 204 No Content on success
        if !status_line.contains("204") && !status_line.contains("200") {
            anyhow::bail!("Firecracker API error: {}", status_line);
        }

        Ok(())
    }

    pub async fn set_machine_config(&self, config: &MachineConfig) -> Result<()> {
        self.put("/machine-config", config).await
    }

    pub async fn set_boot_source(&self, boot: &BootSource) -> Result<()> {
        self.put("/boot-source", boot).await
    }

    pub async fn add_drive(&self, drive: &Drive) -> Result<()> {
        let path = format!("/drives/{}", drive.drive_id);
        self.put(&path, drive).await
    }

    pub async fn add_network_interface(&self, iface: &NetworkInterface) -> Result<()> {
        let path = format!("/network-interfaces/{}", iface.iface_id);
        self.put(&path, iface).await
    }

    pub async fn add_vsock(&self, vsock: &Vsock) -> Result<()> {
        self.put("/vsock", vsock).await
    }

    pub async fn start(&self) -> Result<()> {
        let action = Action {
            action_type: super::types::ActionType::InstanceStart,
        };
        self.put("/actions", &action).await
    }

    pub async fn pause(&self) -> Result<()> {
        let req = VmStateRequest {
            state: VmState::Paused,
        };
        self.patch("/vm", &req).await
    }

    pub async fn resume(&self) -> Result<()> {
        let req = VmStateRequest {
            state: VmState::Resumed,
        };
        self.patch("/vm", &req).await
    }

    pub async fn create_snapshot(&self, snap: &SnapshotCreate) -> Result<()> {
        self.put("/snapshot/create", snap).await
    }

    pub async fn load_snapshot(&self, load: &SnapshotLoad) -> Result<()> {
        self.put("/snapshot/load", load).await
    }
}
