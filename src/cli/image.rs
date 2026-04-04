use crate::cli::ImageAction;
use anyhow::{bail, Context, Result};
use std::path::Path;
use std::process::Command;

pub fn run_image(action: ImageAction) -> Result<()> {
    match action {
        ImageAction::Build { config } => {
            // Run images/build-rootfs.sh
            let script = Path::new("images/build-rootfs.sh");
            if !script.exists() {
                bail!("build script not found at {:?}", script);
            }

            let status = Command::new("bash")
                .arg(script)
                .status()
                .context("failed to run build-rootfs.sh")?;

            if !status.success() {
                bail!(
                    "build-rootfs.sh exited with status {}",
                    status.code().unwrap_or(-1)
                );
            }

            println!("Image build complete (config: {:?})", config);
            Ok(())
        }
        ImageAction::BuildSource { source_dir, output } => {
            if !source_dir.exists() {
                bail!("source directory {:?} does not exist", source_dir);
            }

            // Calculate directory size in MB
            let du_output = Command::new("du")
                .args(["-sm", &source_dir.to_string_lossy()])
                .output()
                .context("failed to run du")?;

            let du_str = String::from_utf8_lossy(&du_output.stdout);
            let size_mb: u64 = du_str
                .split_whitespace()
                .next()
                .and_then(|s| s.parse().ok())
                .unwrap_or(32);

            // 2x headroom, minimum 64 MB
            let image_size_mb = std::cmp::max(size_mb * 2, 64);

            println!(
                "Source: {} MB, creating {} MB ext4 image at {:?}",
                size_mb, image_size_mb, output
            );

            // Create sparse file
            let status = Command::new("dd")
                .args([
                    "if=/dev/zero",
                    &format!("of={}", output.to_string_lossy()),
                    "bs=1M",
                    "count=0",
                    &format!("seek={}", image_size_mb),
                ])
                .status()
                .context("failed to create sparse file with dd")?;
            if !status.success() {
                bail!("dd failed");
            }

            // Create ext4 filesystem
            let status = Command::new("mkfs.ext4")
                .args(["-F", "-q", &output.to_string_lossy()])
                .status()
                .context("failed to run mkfs.ext4")?;
            if !status.success() {
                bail!("mkfs.ext4 failed");
            }

            // Mount, copy, unmount
            let mktemp_output = Command::new("mktemp")
                .arg("-d")
                .output()
                .context("failed to create temp mount dir with mktemp")?;
            if !mktemp_output.status.success() {
                bail!("mktemp -d failed");
            }
            let mount_path_str = String::from_utf8_lossy(&mktemp_output.stdout)
                .trim()
                .to_string();
            let mount_path = Path::new(&mount_path_str);

            let status = Command::new("sudo")
                .args(["mount", &output.to_string_lossy(), &mount_path.to_string_lossy()])
                .status()
                .context("failed to mount image")?;
            if !status.success() {
                bail!("mount failed");
            }

            // Copy contents
            let copy_status = Command::new("sudo")
                .args([
                    "cp",
                    "-a",
                    &format!("{}/.", source_dir.to_string_lossy()),
                    &mount_path.to_string_lossy(),
                ])
                .status();

            // Always try to unmount, even if copy fails
            let umount_status = Command::new("sudo")
                .args(["umount", &mount_path.to_string_lossy()])
                .status();

            copy_status.context("failed to copy files to image")?.success().then_some(()).ok_or_else(|| anyhow::anyhow!("cp failed"))?;
            umount_status.context("failed to unmount image")?.success().then_some(()).ok_or_else(|| anyhow::anyhow!("umount failed"))?;

            // Clean up temp mount directory
            let _ = std::fs::remove_dir(&mount_path_str);

            println!("Done: {:?}", output);
            Ok(())
        }
        ImageAction::List => {
            let images_dir = Path::new("images");
            if !images_dir.exists() {
                println!("No images directory found.");
                return Ok(());
            }

            let mut found = false;
            let mut entries: Vec<_> = std::fs::read_dir(images_dir)
                .context("failed to read images directory")?
                .filter_map(|e| e.ok())
                .filter(|e| {
                    e.path()
                        .extension()
                        .map_or(false, |ext| ext == "ext4")
                })
                .collect();

            entries.sort_by_key(|e| e.file_name());

            for entry in entries {
                let path = entry.path();
                let meta = std::fs::metadata(&path).ok();
                let size = meta
                    .map(|m| format!("{:.1} MB", m.len() as f64 / 1_048_576.0))
                    .unwrap_or_else(|| "?".to_string());
                println!("{:<40} {}", path.display(), size);
                found = true;
            }

            if !found {
                println!("No .ext4 images found in images/.");
            }
            Ok(())
        }
    }
}
