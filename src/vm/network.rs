use anyhow::{Context, Result};
use std::process::Command;

/// Host-side network setup: create a tap device with an IP, bring it up.
///
/// Each guest gets a dedicated tap device and a /30 subnet:
/// - Host side:  10.<idx_hi>.<idx_lo>.1/30
/// - Guest side: 10.<idx_hi>.<idx_lo>.2/30
///
/// The guest is configured via kernel cmdline `ip=` parameter in start.rs.
pub struct TapDevice {
    pub name: String,
    pub host_ip: String,   // e.g., "10.0.1.1"
    pub guest_ip: String,  // e.g., "10.0.1.2"
    pub netmask: String,   // "255.255.255.252" (/30)
    pub gateway: String,   // same as host_ip
}

impl TapDevice {
    /// Derive a stable tap name + IPs from an instance name.
    /// Uses a hash of the name to get a unique /30 subnet.
    pub fn for_instance(instance: &str) -> Self {
        // Truncate instance name for tap (kernel limit is IFNAMSIZ=16, tap- prefix leaves 11)
        let short = &instance[..std::cmp::min(instance.len(), 11)];
        let name = format!("tap-{short}");

        // Hash the instance name to get a stable subnet index (0-65535)
        let mut hash: u32 = 5381;
        for byte in instance.bytes() {
            hash = hash.wrapping_mul(33).wrapping_add(byte as u32);
        }
        let idx = hash % 16384; // 0-16383 (fits in 14 bits, avoids collisions with 10.0.0/16)
        let hi = (idx / 64) & 0xff;
        let lo = (idx % 64) * 4; // /30 boundary

        let host_ip = format!("10.{}.{}.{}", hi, lo / 256, (lo % 256) + 1);
        let guest_ip = format!("10.{}.{}.{}", hi, lo / 256, (lo % 256) + 2);

        Self {
            name,
            host_ip,
            guest_ip,
            netmask: "255.255.255.252".to_string(),
            gateway: format!("10.{}.{}.{}", hi, lo / 256, (lo % 256) + 1),
        }
    }

    /// Create the tap device and bring it up with host IP assigned.
    /// Idempotent: if tap already exists with correct config, succeeds.
    pub fn create(&self, uid: u32) -> Result<()> {
        // Check if tap already exists
        let exists = Command::new("ip")
            .args(["link", "show", &self.name])
            .output()
            .context("running 'ip link show'")?
            .status
            .success();

        if !exists {
            run_sudo(&["ip", "tuntap", "add", &self.name, "mode", "tap", "user", &uid.to_string()])
                .context("creating tap device")?;
        }

        // Ensure IP is assigned (ignore "File exists" errors for idempotency)
        let _ = run_sudo(&[
            "ip", "addr", "add",
            &format!("{}/30", self.host_ip),
            "dev", &self.name,
        ]);

        // Bring up
        run_sudo(&["ip", "link", "set", &self.name, "up"])
            .context("bringing tap device up")?;

        Ok(())
    }

    /// Remove the tap device.
    pub fn destroy(&self) -> Result<()> {
        let exists = Command::new("ip")
            .args(["link", "show", &self.name])
            .output()
            .context("running 'ip link show'")?
            .status
            .success();
        if exists {
            run_sudo(&["ip", "link", "del", &self.name])
                .context("deleting tap device")?;
        }
        Ok(())
    }

    /// Kernel cmdline `ip=` parameter for the guest.
    /// Format: ip=<client-ip>::<gw-ip>:<netmask>::eth0:off
    pub fn kernel_ip_arg(&self) -> String {
        format!(
            "ip={}::{}:{}::eth0:off",
            self.guest_ip, self.gateway, self.netmask
        )
    }
}

fn run_sudo(args: &[&str]) -> Result<()> {
    let status = Command::new("sudo")
        .args(args)
        .status()
        .context("running sudo command")?;
    if !status.success() {
        anyhow::bail!("command failed: sudo {}", args.join(" "));
    }
    Ok(())
}
