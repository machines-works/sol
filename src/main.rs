use anyhow::Result;
use clap::Parser;
use std::path::PathBuf;

#[derive(Parser)]
#[command(name = "sol", about = "Persistent Firecracker sandbox runtime")]
struct App {
    #[command(subcommand)]
    command: sol::cli::Commands,
}

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| "sol=info".into()),
        )
        .init();

    let app = App::parse();
    let state_dir = PathBuf::from(".sol/state");

    match app.command {
        sol::cli::Commands::Create { name, config } => {
            sol::cli::create::run_create(&name, &config, &state_dir)?;
        }
        sol::cli::Commands::Start { name, config } => {
            sol::cli::start::run_start(&name, &config, &state_dir).await?;
        }
        sol::cli::Commands::Pause { name, config } => {
            sol::cli::pause::run_pause(&name, &config, &state_dir).await?;
        }
        sol::cli::Commands::Resume { name, config } => {
            sol::cli::resume::run_resume(&name, &config, &state_dir).await?;
        }
        sol::cli::Commands::Destroy { name, .. } => {
            sol::cli::destroy::run_destroy(&name, &state_dir)?;
        }
        sol::cli::Commands::Snapshot { name, tag, config } => {
            sol::cli::snapshot::run_snapshot(&name, tag.as_deref(), &config, &state_dir).await?;
        }
        sol::cli::Commands::Status { name, .. } => {
            sol::cli::status::run_status(name.as_deref(), &state_dir)?;
        }
        sol::cli::Commands::List { .. } => {
            sol::cli::status::run_list(&state_dir)?;
        }
        sol::cli::Commands::Exec { name, command, .. } => {
            sol::cli::exec::run_exec(&name, &command, &state_dir)?;
        }
        sol::cli::Commands::Logs { name, since, event_type, config } => {
            sol::cli::logs::run_logs(&name, since.as_deref(), event_type.as_deref(), &config)?;
        }
        sol::cli::Commands::Verify { name, config } => {
            sol::cli::verify::run_verify(&name, &config)?;
        }
        sol::cli::Commands::Image { action } => {
            sol::cli::image::run_image(action)?;
        }
    }
    Ok(())
}
