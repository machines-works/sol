use anyhow::{bail, Context, Result};
use std::fs;
use std::path::Path;
use std::process::Command;

use crate::config::SolConfig;
use crate::state::{InstanceState, InstanceStatus, StateStore};
use crate::vm::jailer::Jailer;

pub fn run_create(name: &str, config_path: &Path, state_dir: &Path) -> Result<()> {
    // Load and validate config
    let config = SolConfig::load(config_path)
        .with_context(|| format!("failed to load config from {}", config_path.display()))?;

    let instance_config = config.instance.get(name).with_context(|| {
        let available: Vec<&String> = config.instance.keys().collect();
        format!(
            "instance '{}' not found in config. Available: {:?}",
            name, available
        )
    })?;

    // Check instance doesn't already exist in state store
    let store = StateStore::new(state_dir.to_path_buf());
    if store.load(name).is_ok() {
        bail!(
            "instance '{}' already exists. Use 'sol destroy {}' first.",
            name,
            name
        );
    }

    // Validate rootfs exists
    if !instance_config.rootfs.exists() {
        bail!(
            "rootfs not found at '{}'. Build it with 'sol image build' or provide a valid path in sol.toml.",
            instance_config.rootfs.display()
        );
    }

    // Create workspace volume if it doesn't exist (sparse file + mkfs.ext4)
    let workspace = &instance_config.workspace_path;
    if !workspace.exists() {
        if let Some(parent) = workspace.parent() {
            fs::create_dir_all(parent).with_context(|| {
                format!("failed to create workspace parent dir: {}", parent.display())
            })?;
        }

        let size_bytes = u64::from(instance_config.workspace_size_gb) * 1024 * 1024 * 1024;
        let file = fs::File::create(workspace).with_context(|| {
            format!("failed to create workspace file: {}", workspace.display())
        })?;
        file.set_len(size_bytes).with_context(|| {
            format!(
                "failed to set workspace size to {} GB",
                instance_config.workspace_size_gb
            )
        })?;
        drop(file);

        // Format as ext4
        let mkfs_status = Command::new("mkfs.ext4")
            .arg("-F")
            .arg("-q")
            .arg(workspace)
            .status()
            .context("failed to run mkfs.ext4 — is it installed?")?;

        if !mkfs_status.success() {
            bail!("mkfs.ext4 failed with exit code {:?}", mkfs_status.code());
        }
        println!("Created workspace volume: {} ({}GB sparse)", workspace.display(), instance_config.workspace_size_gb);
    }

    // Prepare jailer chroot dir
    let jailer = Jailer {
        firecracker_bin: "firecracker".into(),
        jailer_bin: "jailer".into(),
        chroot_base: config.jailer.chroot_base.clone(),
        uid: config.jailer.uid,
        gid: config.jailer.gid,
    };
    jailer.prepare_chroot(name)?;

    // Save initial state as Stopped
    let state = InstanceState {
        name: name.to_string(),
        status: InstanceStatus::Stopped,
        pid: None,
        socket_path: Some(jailer.socket_path(name)),
        last_snapshot: None,
        created_at: chrono::Utc::now(),
    };
    store.save(name, &state)?;

    println!("Created instance '{}'", name);
    println!("  vCPUs:     {}", instance_config.vcpus);
    println!("  Memory:    {} MiB", instance_config.memory_mib);
    println!("  Rootfs:    {}", instance_config.rootfs.display());
    println!("  Workspace: {}", instance_config.workspace_path.display());
    println!("  Status:    stopped");

    Ok(())
}
