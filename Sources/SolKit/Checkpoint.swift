import Foundation

/// CRIU-based process checkpoint/restore for AI agent sessions.
/// Shell logic lives in standalone scripts at /usr/local/lib/sol/ (baked into container image)
/// or falls back to the scripts/ directory relative to the sol binary for development.
package enum Checkpoint {

    /// Directory inside the container where checkpoints are stored.
    /// This lives on the mounted workspace so it survives container teardown.
    static let checkpointDir = "/workspace/.sol/checkpoint"

    /// Base path for scripts inside the container image.
    private static let containerScriptDir = "/usr/local/lib/sol"

    /// Resolve the path to a sol script inside the container.
    /// Prefers the baked-in container path; falls back to dev path for local iteration.
    private static func scriptPath(_ name: String) -> String {
        // Container image path (pre-built)
        return "\(containerScriptDir)/\(name)"
    }

    /// Run a sol script inside the container, with fallback to inline command for dev.
    /// If the script exists in the container image, runs it directly.
    /// Otherwise, falls back to running the inline command.
    private static func runScript(
        name containerName: String,
        script: String,
        args: [String] = [],
        fallback: String
    ) throws -> (stdout: String, exitCode: Int32) {
        // Try the baked-in script first
        let scriptFile = scriptPath(script)
        let checkResult = try? ContainerManager.run(
            name: containerName,
            command: ["/bin/bash", "-c", "test -x \(scriptFile) && echo ok"]
        )

        if checkResult?.exitCode == 0,
           checkResult?.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) == "ok" {
            let cmd = (["/bin/bash", scriptFile] + args)
            return try ContainerManager.run(name: containerName, command: cmd)
        }

        // Fallback: run inline command (dev mode, script not baked into image)
        return try ContainerManager.run(
            name: containerName,
            command: ["/bin/bash", "-c", fallback]
        )
    }

    /// Install CRIU in a running container.
    package static func installCRIU(name: String) throws {
        let result = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "which criu >/dev/null 2>&1 || apt-get install -y -qq criu >/dev/null 2>&1"]
        )
        if result.exitCode != 0 {
            throw CheckpointError.installFailed(result.stdout)
        }
    }

    /// Check if CRIU is available in the container.
    package static func hasCRIU(name: String) -> Bool {
        guard let result = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "which criu"]
        ) else { return false }
        return result.exitCode == 0
    }

    /// PID file path inside the container, written at agent launch.
    static let pidFile = "/workspace/.sol/agent.pid"

    /// Find the root PID of the agent process tree inside the container.
    /// Tries the PID file first (reliable, written at launch), then falls back to pgrep.
    package static func findAgentPID(name: String, agent: String = "claude") -> Int32? {
        // Try PID file first — written at agent launch, most reliable
        if let result = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "cat \(pidFile) 2>/dev/null"]
        ) {
            let pidStr = result.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            if let pid = Int32(pidStr) {
                // Validate PID is still alive
                if let check = try? ContainerManager.run(
                    name: name,
                    command: ["/bin/bash", "-c", "kill -0 \(pid) 2>/dev/null && echo alive"]
                ), check.stdout.contains("alive") {
                    return pid
                }
            }
        }

        // Fall back to script/pgrep (for sessions started before PID tracking)
        let result = try? runScript(
            name: name,
            script: "sol-find-agent.sh",
            args: [agent],
            fallback: {
                switch agent {
                case "claude":
                    return """
                        pgrep -f 'claude' | while read pid; do
                            ppid=$(ps -o ppid= -p $pid 2>/dev/null | tr -d ' ')
                            pname=$(ps -o comm= -p $ppid 2>/dev/null)
                            if [ "$pname" != "node" ] && [ "$pname" != "claude" ]; then
                                echo $pid
                                break
                            fi
                        done
                        """
                case "codex":
                    return "pgrep -f 'codex' -o"
                case "aider":
                    return "pgrep -f 'aider' -o"
                default:
                    return "pgrep -f '\(agent)' -o"
                }
            }()
        )

        guard let result else { return nil }
        let pidStr = result.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        return Int32(pidStr)
    }

    /// Ensure the container environment supports CRIU checkpoint/restore.
    /// io_uring is disabled per-process via UV_USE_IO_URING=0 (set at container boot in ContainerManager).
    /// This only handles iptables-legacy, which CRIU needs for network checkpoint/restore.
    package static func prepareEnvironment(name: String) throws {
        _ = try runScript(
            name: name,
            script: "sol-prepare-env.sh",
            fallback: """
                which iptables-legacy >/dev/null 2>&1 && \
                    update-alternatives --set iptables /usr/sbin/iptables-legacy 2>/dev/null || true
                """
        )
    }

    /// Dump (checkpoint) the agent process tree using CRIU.
    /// The process tree is frozen and serialized to disk.
    /// Also saves a timestamp so restore can fake the clock to avoid libuv timer assertions.
    package static func dump(name: String, pid: Int32) throws -> CheckpointResult {
        // Prepare environment
        try prepareEnvironment(name: name)

        // Run dump script (or inline fallback)
        let result = try runScript(
            name: name,
            script: "sol-dump.sh",
            args: ["\(pid)", checkpointDir],
            fallback: """
                rm -rf \(checkpointDir) && mkdir -p \(checkpointDir)
                date -u +%Y-%m-%dT%H:%M:%SZ > \(checkpointDir)/timestamp
                cut -d' ' -f1 /proc/uptime | cut -d. -f1 > \(checkpointDir)/monotonic
                criu dump \
                    --tree \(pid) \
                    --shell-job \
                    --tcp-established \
                    --file-locks \
                    --images-dir \(checkpointDir) \
                    --log-file dump.log \
                    -v4 2>&1
                du -sh \(checkpointDir)
                """
        )

        if result.exitCode != 0 {
            let log = try? ContainerManager.run(
                name: name,
                command: ["/bin/bash", "-c", "tail -20 \(checkpointDir)/dump.log 2>/dev/null"]
            )
            throw CheckpointError.dumpFailed(
                pid: pid,
                output: result.stdout,
                log: log?.stdout ?? ""
            )
        }

        // Get checkpoint size
        let sizeResult = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "du -sh \(checkpointDir) | cut -f1"]
        )
        let size = sizeResult?.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? "unknown"

        return CheckpointResult(pid: pid, size: size, path: checkpointDir)
    }

    /// Restore the agent process tree from a CRIU checkpoint.
    /// Uses timens_exec to fake CLOCK_MONOTONIC so libuv timer assertions pass.
    /// Assumes timens_exec is pre-compiled at /usr/local/bin/timens_exec.
    /// Returns the new root PID of the restored process tree.
    package static func restore(name: String) throws -> Int32 {
        // Verify checkpoint exists
        let check = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "ls \(checkpointDir)/core-*.img 2>/dev/null | head -1"]
        )
        guard check.exitCode == 0, !check.stdout.isEmpty else {
            throw CheckpointError.noCheckpoint
        }

        // Prepare environment (io_uring disable, iptables)
        try prepareEnvironment(name: name)

        // Restore using script (or inline fallback)
        let result = try runScript(
            name: name,
            script: "sol-restore.sh",
            args: [checkpointDir],
            fallback: """
                CKPT_MONO=$(cat \(checkpointDir)/monotonic 2>/dev/null || echo "0")
                timens_exec $CKPT_MONO criu restore \
                    --shell-job \
                    --tcp-established \
                    --tcp-close \
                    --file-locks \
                    --restore-detached \
                    --pidfile /tmp/sol-restored.pid \
                    --images-dir \(checkpointDir) \
                    --log-file restore.log \
                    -v4 2>/dev/null
                cat /tmp/sol-restored.pid 2>/dev/null
                """
        )

        if result.exitCode != 0 {
            let log = try? ContainerManager.run(
                name: name,
                command: ["/bin/bash", "-c", "tail -20 \(checkpointDir)/restore.log 2>/dev/null"]
            )
            throw CheckpointError.restoreFailed(
                output: result.stdout,
                log: log?.stdout ?? ""
            )
        }

        // Read the restored PID from script output
        let pidStr = result.stdout.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            .components(separatedBy: CharacterSet.newlines).last ?? ""
        guard let pid = Int32(pidStr.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)) else {
            throw CheckpointError.restoreFailed(
                output: "Could not read restored PID from output: \(result.stdout)",
                log: ""
            )
        }

        return pid
    }

    /// Check if a checkpoint exists on the workspace (survives container teardown).
    package static func hasCheckpoint(workspacePath: String) -> Bool {
        let path = (workspacePath as NSString).appendingPathComponent(".sol/checkpoint")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return false }
        // Check for actual CRIU image files
        let contents = try? FileManager.default.contentsOfDirectory(atPath: path)
        return contents?.contains(where: { $0.hasSuffix(".img") }) ?? false
    }

    /// Remove checkpoint data from workspace.
    package static func clean(workspacePath: String) {
        let path = (workspacePath as NSString).appendingPathComponent(".sol/checkpoint")
        try? FileManager.default.removeItem(atPath: path)
    }
}

package struct CheckpointResult: Sendable {
    package let pid: Int32
    package let size: String
    package let path: String
}

package enum CheckpointError: Error, CustomStringConvertible {
    case installFailed(String)
    case dumpFailed(pid: Int32, output: String, log: String)
    case restoreFailed(output: String, log: String)
    case noCheckpoint
    case noAgentProcess(String)

    package var description: String {
        switch self {
        case .installFailed(let output):
            "Failed to install CRIU: \(output)"
        case .dumpFailed(let pid, let output, let log):
            "CRIU dump failed for PID \(pid): \(output)\nLog: \(log)"
        case .restoreFailed(let output, let log):
            "CRIU restore failed: \(output)\nLog: \(log)"
        case .noCheckpoint:
            "No checkpoint found. Run 'sol freeze' first."
        case .noAgentProcess(let agent):
            "No \(agent) process found running in the session."
        }
    }
}
