import Foundation

/// CRIU-based process checkpoint/restore for AI agent sessions.
package enum Checkpoint {

    /// Directory inside the container where checkpoints are stored.
    /// This lives on the mounted workspace so it survives container teardown.
    static let checkpointDir = "/workspace/.sol/checkpoint"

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

    /// Find the root PID of the Claude Code process tree inside the container.
    /// Returns the PID of the top-level `claude` process (parent of subagents).
    package static func findAgentPID(name: String, agent: String = "claude") -> Int32? {
        // Find the root claude process (not a child of another claude process)
        let cmd: String
        switch agent {
        case "claude":
            // claude runs as node — find the root node process running claude
            cmd = """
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
            cmd = "pgrep -f 'codex' -o"
        case "aider":
            cmd = "pgrep -f 'aider' -o"
        default:
            cmd = "pgrep -f '\(agent)' -o"
        }

        guard let result = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", cmd]
        ) else { return nil }

        let pidStr = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return Int32(pidStr)
    }

    /// Ensure the container environment supports CRIU checkpoint/restore.
    /// Disables io_uring (Node.js uses it, CRIU can't serialize it) and installs iptables.
    package static func prepareEnvironment(name: String) throws {
        _ = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", """
                echo 2 > /proc/sys/kernel/io_uring_disabled 2>/dev/null || true
                which iptables-legacy >/dev/null 2>&1 && \
                    update-alternatives --set iptables /usr/sbin/iptables-legacy 2>/dev/null || true
                """]
        )
    }

    /// Dump (checkpoint) the agent process tree using CRIU.
    /// The process tree is frozen and serialized to disk.
    /// Also saves a timestamp so restore can fake the clock to avoid libuv timer assertions.
    package static func dump(name: String, pid: Int32) throws -> CheckpointResult {
        // Prepare environment
        try prepareEnvironment(name: name)

        // Ensure checkpoint directory exists
        _ = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "rm -rf \(checkpointDir) && mkdir -p \(checkpointDir)"]
        )

        // Save timestamps — needed for clock fakery on restore
        _ = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", """
                date -u +%Y-%m-%dT%H:%M:%SZ > \(checkpointDir)/timestamp
                cat /proc/uptime | cut -d' ' -f1 | cut -d. -f1 > \(checkpointDir)/monotonic
                """]
        )

        // CRIU dump:
        // --tree: checkpoint this PID and all descendants
        // --shell-job: process was started from a shell (handles terminal state)
        // --tcp-established: save open TCP connections
        // --file-locks: handle file locks
        let result = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", """
                criu dump \
                    --tree \(pid) \
                    --shell-job \
                    --tcp-established \
                    --file-locks \
                    --images-dir \(checkpointDir) \
                    --log-file dump.log \
                    -v4 2>&1
                """]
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
        let size = sizeResult?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown"

        return CheckpointResult(pid: pid, size: size, path: checkpointDir)
    }

    /// Restore the agent process tree from a CRIU checkpoint.
    /// Fakes the system clock to the checkpoint timestamp to prevent libuv timer assertions,
    /// then restores the process and resets the clock to real time.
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

        // Restore sequence using timens_exec helper:
        // 1. Read checkpoint monotonic timestamp
        // 2. timens_exec creates a time namespace with +offset on CLOCK_MONOTONIC
        // 3. CRIU restores inside that namespace with --tcp-close
        // 4. Restored process sees CLOCK_MONOTONIC >= its timer_base, avoiding libuv assertions
        // 5. TCP connections are closed (--tcp-close); Claude Code reconnects automatically
        let result = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", """
                # Compile timens_exec helper if not present
                if [ ! -f /usr/local/bin/timens_exec ]; then
                    apt-get install -y -qq gcc >/dev/null 2>&1
                    cat > /tmp/timens_exec.c << 'CEOF'
                #define _GNU_SOURCE
                #include <sched.h>
                #include <stdio.h>
                #include <stdlib.h>
                #include <unistd.h>
                #include <fcntl.h>
                #include <sys/wait.h>
                int main(int argc, char **argv) {
                    if (argc < 3) return 1;
                    long offset = atol(argv[1]);
                    if (unshare(CLONE_NEWTIME) != 0) { perror("unshare"); return 1; }
                    int fd = open("/proc/self/timens_offsets", O_WRONLY);
                    if (fd < 0) { perror("open"); return 1; }
                    char buf[64];
                    int n = snprintf(buf, sizeof(buf), "monotonic %ld 0\\n", offset);
                    write(fd, buf, n); close(fd);
                    pid_t pid = fork();
                    if (pid == 0) { execvp(argv[2], &argv[2]); return 1; }
                    int st; waitpid(pid, &st, 0);
                    return WIFEXITED(st) ? WEXITSTATUS(st) : 1;
                }
                CEOF
                    gcc -o /usr/local/bin/timens_exec /tmp/timens_exec.c 2>/dev/null
                fi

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
                exit $?
                """]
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

        // Read the restored PID
        let pidResult = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "cat /tmp/sol-restored.pid 2>/dev/null"]
        )
        let pidStr = pidResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let pid = Int32(pidStr) else {
            throw CheckpointError.restoreFailed(
                output: "Could not read restored PID",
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
