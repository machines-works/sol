import Foundation

/// A running or stopped session container.
package struct Session: Sendable {
    package let name: String
    package let image: String
    package let state: String
    package let address: String
}

/// Manages Apple Container lifecycle.
package enum ContainerManager {

    static let defaultImage = "docker.io/library/ubuntu:24.04"

    /// Ensure the container system service is running.
    package static func ensureSystemStarted() throws {
        let result = try shell("container", arguments: ["list"])
        if result.exitCode != 0 {
            // System not started — start it
            let start = try shell("container", arguments: ["system", "start"])
            if start.exitCode != 0 {
                throw SessionError.systemStartFailed(start.stderr)
            }
        }
    }

    /// Env vars to forward from host into the session.
    static let forwardedEnvVars = [
        "ANTHROPIC_API_KEY",
        "GITHUB_TOKEN",
        "GH_TOKEN",
    ]

    /// Host config directories to mount into the session (dirs only — files are copied post-boot).
    static let hostDirMounts: [(hostSuffix: String, guest: String)] = [
        (".ssh", "/root/.ssh"),
        (".claude", "/root/.claude"),
    ]

    /// Host config files to copy into the session after boot.
    static let hostFileCopies: [(hostSuffix: String, guest: String)] = [
        (".gitconfig", "/root/.gitconfig"),
    ]

    /// Resolve the path to the CRIU-enabled kernel shipped with sol.
    /// Looks next to the sol binary, then in common install locations.
    package static func criuKernelPath() -> String? {
        // 1. Next to the running binary
        let execURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let candidates = [
            execURL.appendingPathComponent("../share/sol/kernel-criu").path,
            execURL.appendingPathComponent("kernel-criu").path,
            // 2. Build tree (development)
            execURL.appendingPathComponent("../../images/kernel-criu").path,
            // 3. Homebrew
            "/opt/homebrew/share/sol/kernel-criu",
            "/usr/local/share/sol/kernel-criu",
        ]
        for path in candidates {
            let resolved = (path as NSString).standardizingPath
            if FileManager.default.fileExists(atPath: resolved) {
                return resolved
            }
        }
        return nil
    }

    /// Create and start a new session.
    package static func up(
        name: String,
        memory: String = "4G",
        cpus: Int = 4,
        mounts: [(host: String, guest: String)] = [],
        envVars: [String: String] = [:],
        image: String? = nil,
        kernel: String? = nil
    ) throws -> String {
        let img = image ?? defaultImage
        let home = FileManager.default.homeDirectoryForCurrentUser.path

        var args = [
            "run",
            "--name", name,
            "--cpus", "\(cpus)",
            "--memory", memory,
            "-d",  // detach
        ]

        // Use CRIU-enabled kernel if available
        let kernelPath = kernel ?? criuKernelPath()
        if let k = kernelPath {
            args += ["--kernel", k]
        }

        // Forward env vars from host
        let env = ProcessInfo.processInfo.environment
        for key in forwardedEnvVars {
            if let val = envVars[key] ?? env[key] {
                args += ["-e", "\(key)=\(val)"]
            }
        }
        // Forward any extra env vars passed explicitly
        for (key, val) in envVars where !forwardedEnvVars.contains(key) {
            args += ["-e", "\(key)=\(val)"]
        }

        // Mount host config directories (only actual directories)
        for cfg in hostDirMounts {
            let hostPath = "\(home)/\(cfg.hostSuffix)"
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: hostPath, isDirectory: &isDir), isDir.boolValue {
                args += ["--volume", "\(hostPath):\(cfg.guest)"]
            }
        }

        // User-specified mounts
        for mount in mounts {
            let hostPath = (mount.host as NSString).expandingTildeInPath
            let absHost = hostPath.hasPrefix("/") ? hostPath : FileManager.default.currentDirectoryPath + "/" + hostPath
            args += ["--volume", "\(absHost):\(mount.guest)"]
        }

        args.append(img)
        args += ["sleep", "infinity"]

        let result = try shell("container", arguments: args)
        if result.exitCode != 0 {
            throw SessionError.createFailed(result.stderr)
        }
        return result.stdout
    }

    /// Copy host config files into a running session.
    package static func copyHostFiles(name: String) throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for cfg in hostFileCopies {
            let hostPath = "\(home)/\(cfg.hostSuffix)"
            guard FileManager.default.fileExists(atPath: hostPath) else { continue }
            guard let content = try? String(contentsOfFile: hostPath, encoding: .utf8) else { continue }
            // Escape single quotes in content
            let escaped = content.replacingOccurrences(of: "'", with: "'\\''")
            _ = try? run(name: name, command: [
                "/bin/bash", "-c", "cat > '\(cfg.guest)' << 'SOL_EOF'\n\(escaped)\nSOL_EOF"
            ])
        }
    }

    /// List all session containers.
    package static func list() throws -> [Session] {
        let result = try shell("container", arguments: ["list"])
        if result.exitCode != 0 {
            throw SessionError.listFailed(result.stderr)
        }

        var sessiones: [Session] = []
        let lines = result.stdout.split(separator: "\n")

        // Skip header line
        for line in lines.dropFirst() {
            let cols = line.split(separator: " ", omittingEmptySubsequences: true)
            guard cols.count >= 5 else { continue }
            sessiones.append(Session(
                name: String(cols[0]),
                image: String(cols[1]),
                state: String(cols[4]),
                address: cols.count > 5 ? String(cols[5]) : ""
            ))
        }
        return sessiones
    }

    /// Stop a session.
    package static func stop(name: String) throws {
        let result = try shell("container", arguments: ["stop", name])
        if result.exitCode != 0 {
            throw SessionError.stopFailed(result.stderr)
        }
    }

    /// Remove a stopped session.
    package static func remove(name: String) throws {
        let result = try shell("container", arguments: ["rm", name])
        if result.exitCode != 0 {
            throw SessionError.removeFailed(result.stderr)
        }
    }

    /// Stop and remove a session.
    package static func down(name: String) throws {
        // Stop first (ignore error if already stopped)
        _ = try? shell("container", arguments: ["stop", name])
        try remove(name: name)
    }

    /// Exec into a session (interactive — replaces current process).
    package static func exec(name: String, command: [String] = ["/bin/bash"]) -> Never {
        var args = ["exec", "-it", name]
        args += command
        execvp("container", arguments: args)
    }

    /// Exec a non-interactive command and return output.
    package static func run(name: String, command: [String]) throws -> (stdout: String, exitCode: Int32) {
        var args = ["exec", name]
        args += command
        let result = try shell("container", arguments: args)
        return (result.stdout, result.exitCode)
    }
}

package enum SessionError: Error, CustomStringConvertible {
    case systemStartFailed(String)
    case createFailed(String)
    case listFailed(String)
    case stopFailed(String)
    case removeFailed(String)

    package var description: String {
        switch self {
        case .systemStartFailed(let msg): "Failed to start container system: \(msg)"
        case .createFailed(let msg): "Failed to create session: \(msg)"
        case .listFailed(let msg): "Failed to list sessiones: \(msg)"
        case .stopFailed(let msg): "Failed to stop session: \(msg)"
        case .removeFailed(let msg): "Failed to remove session: \(msg)"
        }
    }
}
