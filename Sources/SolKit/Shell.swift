import Foundation

/// Run a shell command and return (stdout, stderr, exit code).
package func shell(_ command: String, arguments: [String] = []) throws -> (stdout: String, stderr: String, exitCode: Int32) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = [command] + arguments

    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    try process.run()
    process.waitUntilExit()

    let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
    let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()

    return (
        stdout: String(data: stdoutData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
        stderr: String(data: stderrData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
        exitCode: process.terminationStatus
    )
}

/// Run a command that replaces the current process (for interactive exec).
package func execvp(_ command: String, arguments: [String]) -> Never {
    let args = [command] + arguments
    let cArgs = args.map { strdup($0) } + [nil]
    Darwin.execvp(command, cArgs)
    // Only reached on failure
    perror("execvp")
    exit(1)
}
