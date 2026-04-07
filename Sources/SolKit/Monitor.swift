import Foundation

/// Per-session resource usage.
package struct SessionUsage: Sendable {
    package let name: String
    package let vmPid: Int32
    package let rssMB: Int
}

/// Monitors resource usage of session VMs.
package enum Monitor {

    /// Get memory usage for all running session VMs.
    package static func usage() throws -> [SessionUsage] {
        // Find VZ VM process PIDs
        let pgrep = try shell("pgrep", arguments: ["-f", "com.apple.Virtualization.VirtualMachine$"])
        guard pgrep.exitCode == 0, !pgrep.stdout.isEmpty else { return [] }

        let pids = pgrep.stdout.split(separator: "\n").map(String.init)
        guard !pids.isEmpty else { return [] }

        // Get RSS for those PIDs
        let ps = try shell("ps", arguments: ["-o", "pid,rss"] + ["-p"] + [pids.joined(separator: ",")])
        guard ps.exitCode == 0 else { return [] }

        var usages: [SessionUsage] = []
        for line in ps.stdout.split(separator: "\n") {
            let cols = String(line).trimmingCharacters(in: .whitespaces).split(separator: " ")
            guard cols.count >= 2,
                  let pid = Int32(cols[0]),
                  let rssKB = Int(cols[1]) else { continue }

            usages.append(SessionUsage(
                name: "vm-\(pid)",
                vmPid: pid,
                rssMB: rssKB / 1024
            ))
        }
        return usages
    }

    /// Get total memory used by all session VMs.
    package static func totalMB() throws -> Int {
        try usage().reduce(0) { $0 + $1.rssMB }
    }
}
