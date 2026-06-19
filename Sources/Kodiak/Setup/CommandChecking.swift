import Foundation

public struct CommandCheckResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public var succeeded: Bool {
        exitCode == 0
    }

    public var displayOutput: String {
        let trimmedOutput = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedOutput.isEmpty {
            return trimmedOutput
        }

        return stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public protocol CommandChecking: Sendable {
    func run(_ command: String) async -> CommandCheckResult
}

public struct ShellCommandChecker: CommandChecking {
    public init() {}

    public func run(_ command: String) async -> CommandCheckResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        return await withCheckedContinuation { continuation in
            process.terminationHandler = { terminatedProcess in
                let stdoutData = (try? stdout.fileHandleForReading.readToEnd()) ?? Data()
                let stderrData = (try? stderr.fileHandleForReading.readToEnd()) ?? Data()

                continuation.resume(returning: CommandCheckResult(
                    exitCode: terminatedProcess.terminationStatus,
                    stdout: String(decoding: stdoutData, as: UTF8.self),
                    stderr: String(decoding: stderrData, as: UTF8.self)
                ))
            }

            do {
                try process.run()
            } catch {
                continuation.resume(returning: CommandCheckResult(
                    exitCode: 127,
                    stdout: "",
                    stderr: error.localizedDescription
                ))
            }
        }
    }
}
