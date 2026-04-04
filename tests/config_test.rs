use sol::config::SolConfig;
use std::path::PathBuf;

#[test]
fn parse_minimal_config() {
    let toml_str = r#"
[instance.test-001]
vcpus = 2
memory_mib = 4096
rootfs = "images/base.ext4"
workspace_path = "volumes/test.ext4"
workspace_size_gb = 50
source_readonly = "/src"
network = "outbound-only"
pomba_identity = "test@pomba.dev"
claude_model = "claude-opus-4-6"
seed_files = ["WINDOW.md"]

[snapshots]
dir = "snapshots/"
retention_days = 7
diff_interval = "1h"

[observability]
ebpf_enabled = false
audit_hmac_key_path = "/tmp/key"
trajectory_db = "sqlite:///tmp/traj.db"
otel_endpoint = ""

[jailer]
uid = 1000
gid = 1000
chroot_base = "/tmp/jailer"

[pomba]
relay = "pomba.dev"
"#;

    let config: SolConfig = toml::from_str(toml_str).unwrap();
    let inst = config.instance.get("test-001").unwrap();
    assert_eq!(inst.vcpus, 2);
    assert_eq!(inst.memory_mib, 4096);
    assert_eq!(inst.rootfs, PathBuf::from("images/base.ext4"));
    assert_eq!(inst.seed_files, vec!["WINDOW.md".to_string()]);
    assert_eq!(config.snapshots.retention_days, 7);
    assert_eq!(config.pomba.relay, "pomba.dev");
}

#[test]
fn parse_multiple_instances() {
    let toml_str = r#"
[instance.sandbox-001]
vcpus = 4
memory_mib = 8192
rootfs = "images/base.ext4"
workspace_path = "volumes/001.ext4"
workspace_size_gb = 100
source_readonly = "/src"
network = "outbound-only"
pomba_identity = "s001@pomba.dev"
claude_model = "claude-opus-4-6"
seed_files = []

[instance.sandbox-002]
vcpus = 4
memory_mib = 8192
rootfs = "images/base.ext4"
workspace_path = "volumes/002.ext4"
workspace_size_gb = 100
source_readonly = "/src"
network = "outbound-only"
pomba_identity = "s002@pomba.dev"
claude_model = "claude-opus-4-6"
seed_files = []

[snapshots]
dir = "snap/"
retention_days = 3
diff_interval = "30m"

[observability]
ebpf_enabled = true
audit_hmac_key_path = "/key"
trajectory_db = "sqlite:///traj.db"
otel_endpoint = "http://otel:4317"

[jailer]
uid = 1000
gid = 1000
chroot_base = "/jailer"

[pomba]
relay = "pomba.dev"
"#;

    let config: SolConfig = toml::from_str(toml_str).unwrap();
    assert_eq!(config.instance.len(), 2);
    assert!(config.instance.contains_key("sandbox-001"));
    assert!(config.instance.contains_key("sandbox-002"));
}
