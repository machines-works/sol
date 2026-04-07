import Foundation

/// Provisions a session container with dev tools and Claude Code.
package enum Provision {

    /// Install dev tools and Claude Code into a running session.
    /// Idempotent: detects pre-built images and skips install steps.
    package static func devEnvironment(name: String, verbose: Bool = true) throws {
        // If claude is already installed, the image is pre-built — skip provisioning
        if hasClaudeCode(name: name) {
            if verbose { print("  Dev environment already provisioned, skipping...") }
            // Still copy host files (they change per session)
            try ContainerManager.copyHostFiles(name: name)
            return
        }

        let steps: [(description: String, command: String)] = [
            ("Installing base tools", "apt-get update -qq && apt-get install -y -qq curl git ca-certificates gnupg >/dev/null 2>&1"),
            ("Installing Node.js 22", """
                curl -fsSL https://deb.nodesource.com/setup_22.x | bash - >/dev/null 2>&1 && \
                apt-get install -y -qq nodejs >/dev/null 2>&1
                """),
            ("Installing Claude Code", "npm install -g @anthropic-ai/claude-code >/dev/null 2>&1"),
            ("Installing CRIU", """
                apt-get install -y -qq software-properties-common >/dev/null 2>&1 && \
                add-apt-repository -y ppa:criu/ppa >/dev/null 2>&1 && \
                apt-get update -qq >/dev/null 2>&1 && \
                apt-get install -y -qq criu >/dev/null 2>&1
                """),
        ]

        for step in steps {
            if verbose { print("  \(step.description)...") }
            let result = try ContainerManager.run(
                name: name,
                command: ["/bin/bash", "-c", step.command]
            )
            if result.exitCode != 0 {
                throw ProvisionError.stepFailed(step.description, result.stdout)
            }
        }

        // Copy host config files (e.g. .gitconfig) into the container
        if verbose { print("  Copying host config files...") }
        try ContainerManager.copyHostFiles(name: name)

        if verbose { print("  Provisioning complete.") }
    }

    /// Check if a session already has Claude Code installed.
    package static func hasClaudeCode(name: String) -> Bool {
        guard let result = try? ContainerManager.run(
            name: name,
            command: ["/bin/bash", "-c", "which claude"]
        ) else { return false }
        return result.exitCode == 0
    }

    /// Resolve the ANTHROPIC_API_KEY from the host environment.
    package static func anthropicAPIKey() -> String? {
        ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]
    }
}

package enum ProvisionError: Error, CustomStringConvertible {
    case stepFailed(String, String)

    package var description: String {
        switch self {
        case .stepFailed(let step, let output):
            "Provisioning failed at '\(step)': \(output)"
        }
    }
}
