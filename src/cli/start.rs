use anyhow::{bail, Context, Result};
use std::path::{Path, PathBuf};

use crate::config::SolConfig;
use crate::state::{InstanceStatus, StateStore};
use crate::vm::client::FirecrackerClient;
use crate::vm::jailer::Jailer;
use crate::vm::network::TapDevice;
use crate::vm::snapshot::SnapshotEngine;
use crate::vm::types::{
    BootSource, Drive, MachineConfig, MemBackend, NetworkInterface, SnapshotLoad, Vsock,
};

pub async fn run_start(name: &str, config_path: &Path, state_dir: &Path) -> Result<()> {
    // Load config and state
    let config = SolConfig::load(config_path)
        .with_context(|| format!("failed to load config from {}", config_path.display()))?;

    let instance_config = config.instance.get(name).with_context(|| {
        format!("instance '{}' not found in config", name)
    })?;

    let store = StateStore::new(state_dir.to_path_buf());
    let mut state = store.load(name)
        .with_context(|| format!("instance '{}' not found. Run 'sol create {}' first.", name, name))?;

    // Check not already running
    if matches!(state.status, InstanceStatus::Running) {
        bail!("instance '{}' is already running (PID: {:?})", name, state.pid);
    }

    // Check for latest snapshot
    let snap_engine = SnapshotEngine::new(config.snapshots.dir.clone());
    let latest_snap = snap_engine.latest(name)?;

    // Set up jailer
    let jailer = Jailer {
        firecracker_bin: "firecracker".into(),
        jailer_bin: "jailer".into(),
        chroot_base: config.jailer.chroot_base.clone(),
        uid: config.jailer.uid,
        gid: config.jailer.gid,
    };

    // Inject credentials into rootfs before boot
    inject_credentials(&instance_config.rootfs)?;

    // Prepare chroot and spawn firecracker
    jailer.prepare_chroot(name)?;
    let child = jailer.spawn_direct(name)?;
    let pid = child.id();

    // Wait for socket to appear (poll up to 5 seconds)
    let socket = jailer.socket_path(name);
    let deadline = tokio::time::Instant::now() + tokio::time::Duration::from_secs(5);
    while !socket.exists() {
        if tokio::time::Instant::now() >= deadline {
            bail!(
                "timed out waiting for Firecracker socket at {}",
                socket.display()
            );
        }
        tokio::time::sleep(tokio::time::Duration::from_millis(50)).await;
    }

    let client = FirecrackerClient::new(socket.clone());

    // Create tap device for guest networking (both cold boot and snapshot resume need it)
    let tap = TapDevice::for_instance(name);
    tap.create(config.jailer.uid)
        .context("failed to create tap device")?;

    if let Some(snap) = &latest_snap {
        // Restore from snapshot
        let snap_dir = snap_engine.snapshot_dir(name, &snap.id);
        let load_req = SnapshotLoad {
            snapshot_path: snap_dir.join("snapshot"),
            mem_backend: MemBackend {
                backend_type: "File".to_string(),
                backend_path: snap_dir.join("mem"),
            },
            resume_vm: true,
        };
        client.load_snapshot(&load_req).await
            .context("failed to load snapshot")?;
        println!("Restored from snapshot: {}", snap.id);
    } else {
        // Cold boot — configure machine
        client
            .set_machine_config(&MachineConfig {
                vcpu_count: instance_config.vcpus,
                mem_size_mib: instance_config.memory_mib,
                track_dirty_pages: true,
            })
            .await
            .context("failed to set machine config")?;

        // Derive kernel path: same directory as rootfs, named "vmlinux"
        let kernel_path = instance_config
            .rootfs
            .parent()
            .unwrap_or_else(|| Path::new("."))
            .join("vmlinux");

        let boot_args = format!(
            "console=ttyS0 reboot=k panic=1 pci=off {}",
            tap.kernel_ip_arg()
        );
        client
            .set_boot_source(&BootSource {
                kernel_image_path: kernel_path,
                boot_args,
            })
            .await
            .context("failed to set boot source")?;

        // Add rootfs drive
        client
            .add_drive(&Drive {
                drive_id: "rootfs".to_string(),
                path_on_host: instance_config.rootfs.clone(),
                is_root_device: true,
                is_read_only: false,
            })
            .await
            .context("failed to add rootfs drive")?;

        // Add workspace drive
        client
            .add_drive(&Drive {
                drive_id: "workspace".to_string(),
                path_on_host: instance_config.workspace_path.clone(),
                is_root_device: false,
                is_read_only: false,
            })
            .await
            .context("failed to add workspace drive")?;

        // Add source drive if it exists
        if instance_config.source_readonly.exists() {
            client
                .add_drive(&Drive {
                    drive_id: "source".to_string(),
                    path_on_host: instance_config.source_readonly.clone(),
                    is_root_device: false,
                    is_read_only: true,
                })
                .await
                .context("failed to add source drive")?;
        }

        // Add vsock (use absolute path in jailer chroot to avoid CWD issues)
        let vsock_path = config.jailer.chroot_base.join(name).join("vsock.sock");
        // Clean stale vsock socket
        if vsock_path.exists() {
            let _ = std::fs::remove_file(&vsock_path);
        }
        client
            .add_vsock(&Vsock {
                guest_cid: 3,
                uds_path: vsock_path,
            })
            .await
            .context("failed to add vsock")?;

        // Add network interface (tap device already created above)
        client
            .add_network_interface(&NetworkInterface {
                iface_id: "eth0".to_string(),
                host_dev_name: tap.name.clone(),
                guest_mac: None,
            })
            .await
            .context("failed to add network interface")?;

        // Start the instance
        client.start().await.context("failed to start VM")?;
        println!("Cold boot complete.");
    }

    // Update state to Running with PID
    state.status = InstanceStatus::Running;
    state.pid = Some(pid);
    state.socket_path = Some(socket);
    store.save(name, &state)?;

    println!("Instance '{}' is running (PID: {})", name, pid);
    Ok(())
}

/// Inject AWS credentials into the rootfs so claude-session.service can read them.
/// Mounts the rootfs ext4, writes /etc/sol/credentials, unmounts.
fn inject_credentials(rootfs: &Path) -> Result<()> {
    use std::process::Command;

    // Read credentials from environment (set by the operator)
    let aws_key = std::env::var("AWS_ACCESS_KEY_ID")
        .context("AWS_ACCESS_KEY_ID not set — needed for Bedrock credentials injection")?;
    let aws_secret = std::env::var("AWS_SECRET_ACCESS_KEY")
        .context("AWS_SECRET_ACCESS_KEY not set — needed for Bedrock credentials injection")?;
    let aws_region = std::env::var("AWS_REGION").unwrap_or_else(|_| "us-east-1".to_string());

    let creds_content = format!(
        "AWS_ACCESS_KEY_ID={}\nAWS_SECRET_ACCESS_KEY={}\nAWS_REGION={}\n",
        aws_key, aws_secret, aws_region
    );

    // Mount rootfs, write credentials, unmount
    let mount_dir = tempfile::TempDir::new().context("creating temp mount dir")?;
    let mount_path = mount_dir.path();

    let status = Command::new("sudo")
        .args(["mount", "-o", "loop", &rootfs.to_string_lossy(), &mount_path.to_string_lossy()])
        .status()
        .context("mounting rootfs")?;
    if !status.success() {
        anyhow::bail!("failed to mount rootfs for credential injection");
    }

    // Write credentials file
    let creds_dir = mount_path.join("etc/sol");
    Command::new("sudo").args(["mkdir", "-p", &creds_dir.to_string_lossy()]).status()?;
    Command::new("sudo")
        .args(["bash", "-c", &format!("echo '{}' > {}/credentials", creds_content.trim(), creds_dir.display())])
        .status()?;
    Command::new("sudo")
        .args(["chmod", "600", &format!("{}/credentials", creds_dir.display())])
        .status()?;

    // Unmount
    Command::new("sudo")
        .args(["umount", &mount_path.to_string_lossy()])
        .status()
        .context("unmounting rootfs")?;

    tracing::info!("Injected AWS credentials into rootfs");
    Ok(())
}
