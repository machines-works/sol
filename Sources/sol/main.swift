import Foundation
import SolKit

@main
struct CLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())

        guard let command = args.first else {
            printUsage()
            exit(1)
        }

        do {
            switch command {
            case "up":
                try cmdUp(Array(args.dropFirst()))
            case "ls", "list":
                try cmdList()
            case "exec":
                try cmdExec(Array(args.dropFirst()))
            case "down":
                try cmdDown(Array(args.dropFirst()))
            case "stop":
                try cmdStop(Array(args.dropFirst()))
            case "status":
                try cmdStatus()
            case "claude":
                try cmdClaude(Array(args.dropFirst()))
            case "mcp":
                try cmdMCP(Array(args.dropFirst()))
            case "freeze":
                try cmdFreeze(Array(args.dropFirst()))
            case "thaw":
                try cmdThaw(Array(args.dropFirst()))
            default:
                print("Unknown command: \(command)")
                printUsage()
                exit(1)
            }
        } catch {
            print("Error: \(error)")
            exit(1)
        }
    }

    // MARK: - Commands

    static func cmdUp(_ args: [String]) throws {
        var name: String?
        var memory = "4G"
        var cpus = 4
        var mountPairs: [(host: String, guest: String)] = []
        var image: String?

        var i = 0
        while i < args.count {
            switch args[i] {
            case "--memory", "-m":
                i += 1; memory = args[i]
            case "--cpus", "-c":
                i += 1; cpus = Int(args[i]) ?? 4
            case "--mount", "-v":
                i += 1
                let parts = args[i].split(separator: ":", maxSplits: 1)
                if parts.count == 2 {
                    mountPairs.append((host: String(parts[0]), guest: String(parts[1])))
                } else {
                    // Mount to same path in guest
                    mountPairs.append((host: String(parts[0]), guest: String(parts[0])))
                }
            case "--image", "-i":
                i += 1; image = args[i]
            default:
                if name == nil { name = args[i] }
            }
            i += 1
        }

        guard let sessionName = name else {
            print("Usage: sol up <name> [--memory 4G] [--cpus 4] [--mount host:guest] [--image img]")
            exit(1)
        }

        // Default mount: current directory → /workspace
        if mountPairs.isEmpty {
            mountPairs.append((host: ".", guest: "/workspace"))
        }

        print("Starting session '\(sessionName)' (memory: \(memory), cpus: \(cpus))...")
        try ContainerManager.ensureSystemStarted()
        let output = try ContainerManager.up(
            name: sessionName,
            memory: memory,
            cpus: cpus,
            mounts: mountPairs,
            image: image
        )
        if !output.isEmpty {
            print("  Container ID: \(output)")
        }
        // Provision dev environment
        print("  Provisioning dev environment...")
        try Provision.devEnvironment(name: sessionName)

        print("  Session '\(sessionName)' is ready.")

        if Provision.anthropicAPIKey() != nil {
            print("  ANTHROPIC_API_KEY detected — will be available inside session.")
            print("  Run: sol claude \(sessionName)")
        } else {
            print("  No ANTHROPIC_API_KEY found. Set it before running claude inside.")
            print("  Run: sol exec \(sessionName)")
        }
    }

    static func cmdList() throws {
        try ContainerManager.ensureSystemStarted()
        let sessions = try ContainerManager.list()

        if sessions.isEmpty {
            print("No sessions running.")
            return
        }

        // Header
        print("NAME".padding(toLength: 20, withPad: " ", startingAt: 0)
            + "IMAGE".padding(toLength: 40, withPad: " ", startingAt: 0)
            + "STATE".padding(toLength: 10, withPad: " ", startingAt: 0)
            + "ADDR")
        for s in sessions {
            print(s.name.padding(toLength: 20, withPad: " ", startingAt: 0)
                + s.image.padding(toLength: 40, withPad: " ", startingAt: 0)
                + s.state.padding(toLength: 10, withPad: " ", startingAt: 0)
                + s.address)
        }
    }

    static func cmdExec(_ args: [String]) throws {
        guard let name = args.first else {
            print("Usage: sol exec <name> [command...]")
            exit(1)
        }
        let cmd = args.count > 1 ? Array(args.dropFirst()) : ["/bin/bash"]
        // This replaces the process — never returns
        ContainerManager.exec(name: name, command: cmd)
    }

    static func cmdStop(_ args: [String]) throws {
        guard let name = args.first else {
            print("Usage: sol stop <name>")
            exit(1)
        }
        print("Stopping session '\(name)'...")
        try ContainerManager.stop(name: name)
        print("  Stopped.")
    }

    static func cmdDown(_ args: [String]) throws {
        guard let name = args.first else {
            print("Usage: sol down <name>")
            exit(1)
        }
        print("Removing session '\(name)'...")
        try ContainerManager.down(name: name)
        print("  Removed.")
    }

    static func cmdStatus() throws {
        try ContainerManager.ensureSystemStarted()
        let sessions = try ContainerManager.list()
        let running = sessions.filter { $0.state == "running" }

        print("Sessions: \(running.count) running / \(sessions.count) total")

        if !running.isEmpty {
            // Get VM memory usage
            let vmUsages = try Monitor.usage()
            let totalMB = vmUsages.reduce(0) { $0 + $1.rssMB }
            print("VM overhead: \(totalMB) MB total (\(vmUsages.count) VZ processes)")
            print("")

            // Per-session
            print("NAME".padding(toLength: 20, withPad: " ", startingAt: 0)
                + "STATE".padding(toLength: 10, withPad: " ", startingAt: 0)
                + "ADDR")
            for s in running {
                print(s.name.padding(toLength: 20, withPad: " ", startingAt: 0)
                    + s.state.padding(toLength: 10, withPad: " ", startingAt: 0)
                    + s.address)
            }
        }
    }

    static func cmdClaude(_ args: [String]) throws {
        guard let name = args.first else {
            print("Usage: sol claude <name>")
            exit(1)
        }

        // Check if claude is installed
        if !Provision.hasClaudeCode(name: name) {
            print("Claude Code not installed in '\(name)'. Provisioning...")
            try Provision.devEnvironment(name: name)
        }

        // Env vars are injected at container creation time via `container run -e`.
        // Just exec claude in /workspace.
        ContainerManager.exec(name: name, command: [
            "/bin/bash", "-c", "cd /workspace && claude"
        ])
    }

    static func cmdMCP(_ args: [String]) throws {
        let subcmd = args.first ?? "status"

        switch subcmd {
        case "start":
            print("Starting shared MCP servers...")
            let started = try MCPPool.startAll()
            if started.isEmpty {
                print("  No servers started (check env vars for exa: EXA_API_KEY)")
            }
            for server in started {
                print("  \(server.name) → http://0.0.0.0:\(server.port)/mcp")
            }

            // Wait a moment for servers to bind
            Thread.sleep(forTimeInterval: 2.0)

            // Inject .mcp.json into all running sessions
            let sessions = try ContainerManager.list().filter { $0.state == "running" }
            for sb in sessions {
                try MCPPool.injectConfig(name: sb.name, servers: started)
                print("  Injected .mcp.json into '\(sb.name)'")
            }

        case "stop":
            print("Stopping shared MCP servers...")
            MCPPool.stopAll()
            print("  All MCP servers stopped.")

        case "status":
            let statuses = MCPPool.status()
            print("MCP Servers:")
            for (server, running) in statuses {
                let status = running ? "running" : "stopped"
                let envNote = server.requiredEnvVars.isEmpty ? "" : " (needs: \(server.requiredEnvVars.joined(separator: ", ")))"
                print("  \(server.name.padding(toLength: 15, withPad: " ", startingAt: 0)) :\(server.port)  \(status)\(envNote)")
            }

        case "inject":
            // Inject config into a specific session
            guard let name = args.dropFirst().first else {
                print("Usage: sol mcp inject <name>")
                exit(1)
            }
            let running = MCPPool.servers.filter { MCPPool.isRunning($0) }
            guard !running.isEmpty else {
                print("No MCP servers running. Run: sol mcp start")
                exit(1)
            }
            try MCPPool.injectConfig(name: name, servers: running)
            print("Injected .mcp.json into '\(name)' with \(running.count) servers")

        default:
            print("Usage: sol mcp [start|stop|status|inject <name>]")
            exit(1)
        }
    }

    static func cmdFreeze(_ args: [String]) throws {
        guard let name = args.first else {
            print("Usage: sol freeze <name> [--note 'what I was doing']")
            exit(1)
        }

        // Parse optional note
        var note: String?
        if let noteIdx = args.firstIndex(of: "--note"), noteIdx + 1 < args.count {
            note = args[noteIdx + 1]
        }

        print("Freezing session '\(name)'...")

        // Capture session context from the running container
        var context = try SessionManager.capture(name: name)
        context.notes = note

        // Attempt CRIU checkpoint of the agent process tree
        if Checkpoint.hasCRIU(name: name) {
            if let pid = Checkpoint.findAgentPID(name: name) {
                print("  Found agent process (PID \(pid)), checkpointing...")
                do {
                    let result = try Checkpoint.dump(name: name, pid: pid)
                    context.hasCheckpoint = true
                    print("  Checkpoint saved (\(result.size))")
                } catch {
                    print("  CRIU checkpoint failed: \(error)")
                    print("  Falling back to context-only freeze.")
                }
            } else {
                print("  No agent process found — context-only freeze.")
            }
        } else {
            print("  CRIU not available — context-only freeze.")
        }

        // Save to the workspace on the host (cwd)
        let cwd = FileManager.default.currentDirectoryPath
        try SessionManager.save(context, to: cwd)
        print("  Session context saved to \(SessionManager.contextFile)")

        if let branch = context.branch, !branch.isEmpty {
            print("  Branch: \(branch)")
        }
        if !context.modifiedFiles.isEmpty {
            print("  Modified files: \(context.modifiedFiles.count)")
        }

        // Remove the container (workspace data survives on host via virtiofs mount)
        try ContainerManager.down(name: name)
        print("  Session frozen\(context.hasCheckpoint ? " (with process checkpoint)" : "").")
        print("  Resume with: sol thaw \(name)")
    }

    static func cmdThaw(_ args: [String]) throws {
        guard let name = args.first else {
            print("Usage: sol thaw <name>")
            exit(1)
        }

        // Load session context
        let cwd = FileManager.default.currentDirectoryPath
        let context = try SessionManager.load(from: cwd)

        // Apple Containers removes the container on stop — always recreate.
        // Workspace data survives via host virtiofs mount.
        print("Thawing session '\(name)'...")
        // Remove stale container if it somehow exists
        _ = try? ContainerManager.down(name: name)
        _ = try ContainerManager.up(name: name, mounts: [(host: ".", guest: "/workspace")])
        try Provision.devEnvironment(name: name)

        // Inject MCP config if servers are running
        let runningMCP = MCPPool.servers.filter { MCPPool.isRunning($0) }
        if !runningMCP.isEmpty {
            try MCPPool.injectConfig(name: name, servers: runningMCP)
            print("  MCP config injected (\(runningMCP.count) servers)")
        }

        // Attempt CRIU restore if checkpoint exists
        var processRestored = false
        if let ctx = context, ctx.hasCheckpoint,
           Checkpoint.hasCheckpoint(workspacePath: cwd) {
            print("  Process checkpoint found. Restoring agent...")
            if Checkpoint.hasCRIU(name: name) {
                do {
                    let pid = try Checkpoint.restore(name: name)
                    processRestored = true
                    print("  Agent process restored (PID \(pid))")
                    print("  Claude Code session is live — conversation context intact.")
                } catch {
                    print("  CRIU restore failed: \(error)")
                    print("  Falling back to context-only resume.")
                }
            } else {
                // CRIU not installed yet in fresh container — install and retry
                print("  Installing CRIU...")
                try? Checkpoint.installCRIU(name: name)
                do {
                    let pid = try Checkpoint.restore(name: name)
                    processRestored = true
                    print("  Agent process restored (PID \(pid))")
                    print("  Claude Code session is live — conversation context intact.")
                } catch {
                    print("  CRIU restore failed: \(error)")
                    print("  Falling back to context-only resume.")
                }
            }
        }

        // Show resume context (always, even if process was restored)
        if let ctx = context {
            print("  Resuming session from \(ctx.savedAt)")
            if let branch = ctx.branch { print("  Branch: \(branch)") }
            if !ctx.modifiedFiles.isEmpty {
                print("  Modified files: \(ctx.modifiedFiles.joined(separator: ", "))")
            }
            if let note = ctx.notes { print("  Note: \(note)") }

            if !processRestored {
                print("")
                print("  Resume prompt for Claude:")
                print("  \(SessionManager.resumePrompt(ctx))")
            }
        }

        print("")
        if processRestored {
            print("  Session '\(name)' restored with live process.")
            print("  Attach: sol exec \(name)")
        } else {
            print("  Session '\(name)' is ready.")
            print("  Run: sol claude \(name)")
        }
    }

    static func printUsage() {
        print("""
        sol — Isolated, governed sessions for AI coding agents

        Usage:
          sol up <name> [--memory 4G] [--cpus 4] [--mount host:guest] [--image img]
          sol ls                      List sessions
          sol exec <name> [cmd]       Shell into session
          sol claude <name>           Launch Claude Code inside session
          sol freeze <name>           Save session context + stop session
          sol thaw <name>             Restart session + show resume context
          sol mcp [start|stop|status|inject <name>]  Manage shared MCP servers
          sol stop <name>             Stop session
          sol down <name>             Stop and remove session
          sol status                  Show running sessions + memory usage
        """)
    }
}
