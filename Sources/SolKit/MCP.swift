import Foundation

/// A shared MCP server definition.
package struct MCPServer: Sendable {
    package let name: String
    package let port: Int
    /// Command to start the server in HTTP mode. nil = needs a bridge.
    package let nativeHTTPCommand: [String]?
    /// Command for stdio mode (used with supergateway bridge).
    package let stdioCommand: [String]?
    /// Required env vars (must be set on host).
    package let requiredEnvVars: [String]
    /// Whether this server is stateless (safe to share across sessions).
    package let stateless: Bool
}

/// Manages shared MCP server pool on the host.
package enum MCPPool {

    /// Host IP as seen from inside containers.
    package static let hostIP = "192.168.65.1"

    /// Registry of known shareable MCP servers.
    package static let servers: [MCPServer] = [
        MCPServer(
            name: "context7",
            port: 9001,
            nativeHTTPCommand: ["npx", "-y", "@upstash/context7-mcp", "--transport", "http", "--port", "9001"],
            stdioCommand: nil,
            requiredEnvVars: [],
            stateless: true
        ),
        MCPServer(
            name: "exa",
            port: 9002,
            nativeHTTPCommand: nil,
            stdioCommand: ["npx", "-y", "exa-mcp-server"],
            requiredEnvVars: ["EXA_API_KEY"],
            stateless: true
        ),
    ]

    /// Path to store PID files for running MCP servers.
    static var pidDir: String {
        let dir = NSHomeDirectory() + "/.sol/mcp"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Start a single MCP server in the background.
    package static func startServer(_ server: MCPServer) throws {
        // Check required env vars
        let env = ProcessInfo.processInfo.environment
        for key in server.requiredEnvVars {
            guard env[key] != nil else {
                throw MCPError.missingEnvVar(server.name, key)
            }
        }

        // Check if already running
        if isRunning(server) {
            return
        }

        let command: [String]
        if let native = server.nativeHTTPCommand {
            command = native
        } else if let stdio = server.stdioCommand {
            // Use supergateway as bridge
            command = [
                "npx", "-y", "supergateway",
                "--stdio", stdio.joined(separator: " "),
                "--outputTransport", "streamableHttp",
                "--port", "\(server.port)",
            ]
        } else {
            throw MCPError.noCommand(server.name)
        }

        // Launch as background process
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        // Forward relevant env vars
        var processEnv = ProcessInfo.processInfo.environment
        processEnv["PORT"] = "\(server.port)"
        process.environment = processEnv

        try process.run()

        // Save PID
        let pidPath = "\(pidDir)/\(server.name).pid"
        try "\(process.processIdentifier)".write(toFile: pidPath, atomically: true, encoding: .utf8)
    }

    /// Stop a single MCP server.
    package static func stopServer(_ server: MCPServer) {
        let pidPath = "\(pidDir)/\(server.name).pid"
        guard let pidStr = try? String(contentsOfFile: pidPath, encoding: .utf8),
              let pid = Int32(pidStr.trimmingCharacters(in: .whitespacesAndNewlines)) else { return }

        kill(pid, SIGTERM)
        try? FileManager.default.removeItem(atPath: pidPath)
    }

    /// Check if a server is running.
    package static func isRunning(_ server: MCPServer) -> Bool {
        let pidPath = "\(pidDir)/\(server.name).pid"
        guard let pidStr = try? String(contentsOfFile: pidPath, encoding: .utf8),
              let pid = Int32(pidStr.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        // Check if process exists
        return kill(pid, 0) == 0
    }

    /// Start all shareable MCP servers.
    package static func startAll() throws -> [MCPServer] {
        var started: [MCPServer] = []
        for server in servers {
            // Skip servers with missing env vars
            let env = ProcessInfo.processInfo.environment
            let hasDeps = server.requiredEnvVars.allSatisfy { env[$0] != nil }
            guard hasDeps else { continue }

            try startServer(server)
            started.append(server)
        }
        return started
    }

    /// Stop all running MCP servers.
    package static func stopAll() {
        for server in servers {
            stopServer(server)
        }
    }

    /// List running servers with status.
    package static func status() -> [(server: MCPServer, running: Bool)] {
        servers.map { ($0, isRunning($0)) }
    }

    /// Generate .mcp.json content for use inside a container.
    package static func mcpJSON(for runningServers: [MCPServer]) -> String {
        var entries: [String] = []
        for server in runningServers {
            entries.append("""
                    "\(server.name)": {
                        "type": "http",
                        "url": "http://\(hostIP):\(server.port)/mcp"
                    }
            """)
        }
        return """
        {
            "mcpServers": {
        \(entries.joined(separator: ",\n"))
            }
        }
        """
    }

    /// Write .mcp.json into a running container at /workspace/.mcp.json.
    package static func injectConfig(name: String, servers: [MCPServer]) throws {
        let json = mcpJSON(for: servers)
        let escaped = json.replacingOccurrences(of: "'", with: "'\\''")
        _ = try ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "cat > /workspace/.mcp.json << 'SOL_EOF'\n\(escaped)\nSOL_EOF"]
        )
    }
}

package enum MCPError: Error, CustomStringConvertible {
    case missingEnvVar(String, String)
    case noCommand(String)

    package var description: String {
        switch self {
        case .missingEnvVar(let server, let key):
            "MCP server '\(server)' requires \(key) to be set"
        case .noCommand(let server):
            "MCP server '\(server)' has no start command configured"
        }
    }
}
