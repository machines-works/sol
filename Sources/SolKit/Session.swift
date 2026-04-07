import Foundation

/// Session context that survives session restart.
/// Saved to .sol-session.json in the workspace.
package struct SessionContext: Codable, Sendable {
    package var sessionName: String
    package var branch: String?
    package var lastWorkingDir: String?
    package var modifiedFiles: [String]
    package var activeTask: String?
    package var notes: String?
    package var savedAt: String
    package var hasCheckpoint: Bool
    package var agentPID: Int32?
    package var agentName: String?

    package init(
        sessionName: String,
        branch: String? = nil,
        lastWorkingDir: String? = nil,
        modifiedFiles: [String] = [],
        activeTask: String? = nil,
        notes: String? = nil,
        hasCheckpoint: Bool = false,
        agentPID: Int32? = nil,
        agentName: String? = nil
    ) {
        self.sessionName = sessionName
        self.branch = branch
        self.lastWorkingDir = lastWorkingDir
        self.modifiedFiles = modifiedFiles
        self.activeTask = activeTask
        self.notes = notes
        self.hasCheckpoint = hasCheckpoint
        self.agentPID = agentPID
        self.agentName = agentName

        let fmt = ISO8601DateFormatter()
        self.savedAt = fmt.string(from: Date())
    }
}

/// Manages session context for session crash recovery.
package enum SessionManager {

    package static let contextFile = ".sol-session.json"

    /// Capture current session state from a running container.
    package static func capture(name: String) throws -> SessionContext {
        // Get git branch
        let branch = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "cd /workspace && git rev-parse --abbrev-ref HEAD 2>/dev/null"]
        ).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Get modified files
        let diffOutput = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "cd /workspace && git diff --name-only 2>/dev/null && git diff --staged --name-only 2>/dev/null"]
        ).stdout
        let modifiedFiles = (diffOutput ?? "")
            .split(separator: "\n")
            .map(String.init)
            .filter { !$0.isEmpty }

        // Get current working directory
        let cwd = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "pwd"]
        ).stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        return SessionContext(
            sessionName: name,
            branch: branch,
            lastWorkingDir: cwd,
            modifiedFiles: Array(Set(modifiedFiles)) // dedupe
        )
    }

    /// Save session context to the workspace directory on the host.
    package static func save(_ context: SessionContext, to workspacePath: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(context)
        let path = (workspacePath as NSString).appendingPathComponent(contextFile)
        try data.write(to: URL(fileURLWithPath: path))
    }

    /// Load session context from a workspace directory.
    package static func load(from workspacePath: String) throws -> SessionContext? {
        let path = (workspacePath as NSString).appendingPathComponent(contextFile)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return try JSONDecoder().decode(SessionContext.self, from: data)
    }

    /// Generate a resume prompt for Claude Code from session context.
    package static func resumePrompt(_ context: SessionContext) -> String {
        var lines: [String] = ["Resuming session from crash/restart."]

        if let branch = context.branch, !branch.isEmpty {
            lines.append("Branch: \(branch)")
        }
        if !context.modifiedFiles.isEmpty {
            lines.append("Modified files: \(context.modifiedFiles.joined(separator: ", "))")
        }
        if let task = context.activeTask {
            lines.append("Active task: \(task)")
        }
        if let notes = context.notes {
            lines.append("Notes: \(notes)")
        }
        lines.append("Saved at: \(context.savedAt)")

        return lines.joined(separator: "\n")
    }
}
