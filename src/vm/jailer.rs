use anyhow::{Context, Result};
use std::fs;
use std::path::PathBuf;
use std::process::Command;

pub struct Jailer {
    pub firecracker_bin: PathBuf,
    pub jailer_bin: PathBuf,
    pub chroot_base: PathBuf,
    pub uid: u32,
    pub gid: u32,
}

impl Jailer {
    pub fn chroot_dir(&self, instance: &str) -> PathBuf {
        self.chroot_base.join(instance)
    }

    pub fn socket_path(&self, instance: &str) -> PathBuf {
        self.chroot_dir(instance).join("api.sock")
    }

    pub fn prepare_chroot(&self, instance: &str) -> Result<()> {
        let dir = self.chroot_dir(instance);
        fs::create_dir_all(&dir)
            .with_context(|| format!("failed to create chroot dir: {}", dir.display()))?;
        Ok(())
    }

    pub fn spawn(&self, instance: &str) -> Result<std::process::Child> {
        let socket = self.socket_path(instance);
        let child = Command::new(&self.jailer_bin)
            .arg("--id")
            .arg(instance)
            .arg("--exec-file")
            .arg(&self.firecracker_bin)
            .arg("--uid")
            .arg(self.uid.to_string())
            .arg("--gid")
            .arg(self.gid.to_string())
            .arg("--chroot-base-dir")
            .arg(&self.chroot_base)
            .arg("--")
            .arg("--api-sock")
            .arg(&socket)
            .spawn()
            .with_context(|| {
                format!(
                    "failed to spawn jailer: {}",
                    self.jailer_bin.display()
                )
            })?;
        Ok(child)
    }

    pub fn spawn_direct(&self, instance: &str) -> Result<std::process::Child> {
        let socket = self.socket_path(instance);
        let chroot = self.chroot_dir(instance);

        // Remove stale sockets (api.sock and vsock.sock)
        for entry in fs::read_dir(&chroot).into_iter().flatten() {
            if let Ok(entry) = entry {
                let path = entry.path();
                if path.extension().map_or(false, |e| e == "sock") {
                    let _ = fs::remove_file(&path);
                }
            }
        }

        let child = Command::new(&self.firecracker_bin)
            .arg("--api-sock")
            .arg(&socket)
            .spawn()
            .with_context(|| {
                format!(
                    "failed to spawn firecracker: {}",
                    self.firecracker_bin.display()
                )
            })?;
        Ok(child)
    }
}
