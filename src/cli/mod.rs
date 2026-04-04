pub mod create;
pub mod destroy;
pub mod exec;
pub mod image;
pub mod logs;
pub mod pause;
pub mod resume;
pub mod snapshot;
pub mod start;
pub mod status;
pub mod verify;

use clap::Subcommand;
use std::path::PathBuf;

#[derive(Debug, Subcommand)]
pub enum Commands {
    /// Create a new VM instance
    Create {
        name: String,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Start a VM instance
    Start {
        name: String,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Pause a running VM instance
    Pause {
        name: String,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Resume a paused VM instance
    Resume {
        name: String,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Destroy a VM instance and clean up resources
    Destroy {
        name: String,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Show status of a VM instance (or all instances if no name given)
    Status {
        name: Option<String>,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// List all VM instances in a compact table
    List {
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Take a snapshot of a running VM instance
    Snapshot {
        name: String,
        #[arg(long)]
        tag: Option<String>,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Execute a command inside a VM instance
    Exec {
        name: String,
        #[arg(last = true)]
        command: Vec<String>,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Show audit logs for a VM instance
    Logs {
        name: String,
        #[arg(long)]
        since: Option<String>,
        #[arg(long, name = "type")]
        event_type: Option<String>,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Verify the integrity of a VM instance's audit log
    Verify {
        name: String,
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Manage VM images
    Image {
        #[command(subcommand)]
        action: ImageAction,
    },
}

#[derive(Debug, Subcommand)]
pub enum ImageAction {
    /// Build a VM image from the current sol.toml config
    Build {
        #[arg(long, default_value = "sol.toml")]
        config: PathBuf,
    },
    /// Build a VM image from a source directory
    BuildSource {
        source_dir: PathBuf,
        output: PathBuf,
    },
    /// List available VM images
    List,
}
