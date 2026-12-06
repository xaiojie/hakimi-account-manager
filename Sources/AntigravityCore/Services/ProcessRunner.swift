import Darwin
import Foundation

public struct CommandCaptureResult: Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool

    public var stdoutString: String {
        String(data: stdout, encoding: .utf8) ?? ""
    }

    public var stderrString: String {
        String(data: stderr, encoding: .utf8) ?? ""
    }
}

/// Deadlock-free subprocess runner that always drains stdout and stderr concurrently
/// BEFORE waiting for process exit, with an enforced timeout.
public enum ProcessRunner {
    public static func run(
        executable: String,
        arguments: [String],
        environment: [String: String]? = nil,
        currentDirectory: URL? = nil,
        timeoutSeconds: Double = 15.0
    ) throws -> CommandCaptureResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment {
            process.environment = environment
        }
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutBox = CaptureBox()
        let stderrBox = CaptureBox()
        let ioGroup = DispatchGroup()

        let exitSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSem.signal()
        }

        try process.run()

        // Start draining both pipes immediately so child can NEVER block on 64KB pipe buffer
        ioGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdoutBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }
        ioGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderrBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }

        let timedOut = exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut
        if timedOut {
            if process.isRunning {
                process.terminate()
                Thread.sleep(forTimeInterval: 0.15)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            _ = exitSem.wait(timeout: .now() + 1.0)
        }

        _ = ioGroup.wait(timeout: .now() + 2.0)
        return CommandCaptureResult(
            exitCode: timedOut ? -1 : process.terminationStatus,
            stdout: stdoutBox.data,
            stderr: stderrBox.data,
            timedOut: timedOut
        )
    }
}

private final class CaptureBox: @unchecked Sendable {
    var data = Data()
}
