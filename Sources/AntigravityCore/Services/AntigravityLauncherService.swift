import AppKit
import Darwin
import Foundation

public enum LauncherError: LocalizedError {
    case desktopBinaryNotFound(String)
    case cliBinaryNotFound(String)
    case invalidWorkingDirectory(String)
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .desktopBinaryNotFound(let path):
            return "未找到 Antigravity 应用，请确认路径是否有效: \(path)"
        case .cliBinaryNotFound(let path):
            return "未找到 Antigravity CLI (agy)，请确认路径是否有效: \(path)"
        case .invalidWorkingDirectory(let path):
            return "CLI 工作目录无效: \(path)"
        case .launchFailed(let msg):
            return "启动失败: \(msg)"
        }
    }
}

/// Handles detection, POSIX process closing, and launching of Antigravity Desktop & Antigravity CLI (`agy`) on macOS.
/// Explicitly excludes Antigravity IDE.
public enum AntigravityLauncherService {
    // MARK: - Auto Detection

    public static func detectDesktopPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
            "\(home)/Applications/Antigravity.app/Contents/MacOS/Antigravity"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    public static func detectCLIPath() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var candidates: [String] = [
            "\(home)/.local/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy"
        ]
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/agy"
                if !candidates.contains(candidate) {
                    candidates.append(candidate)
                }
            }
        }
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    public static func resolveAppBundleRoot(from launchPath: String) -> String? {
        let trimmed = launchPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasSuffix(".app") {
            return FileManager.default.fileExists(atPath: trimmed) ? trimmed : nil
        }
        if let range = trimmed.range(of: ".app/") {
            let bundle = String(trimmed[..<range.upperBound].dropLast())
            return FileManager.default.fileExists(atPath: bundle) ? bundle : nil
        }
        return nil
    }

    public static func isValidDesktopPath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed.hasSuffix(".app") {
            let bin = (trimmed as NSString).appendingPathComponent("Contents/MacOS/Antigravity")
            return FileManager.default.isExecutableFile(atPath: bin) || FileManager.default.fileExists(atPath: trimmed)
        }
        return FileManager.default.isExecutableFile(atPath: trimmed)
    }

    public static func isValidCLIPath(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return FileManager.default.isExecutableFile(atPath: trimmed)
    }

    // MARK: - Reliable POSIX Close for Antigravity Desktop & its Embedded Hub

    /// Finds PIDs of running `Antigravity.app` main process and its embedded `language_server` hub
    /// (strictly excluding Antigravity IDE and Antigravity Lite itself).
    public static func findRunningAntigravityDesktopPIDs() -> (mainPids: [Int32], serverPids: [Int32]) {
        let myUid = geteuid()
        let myPid = getpid()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axww", "-o", "uid=,pid=,command="]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return ([], [])
        }

        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        var mainPids: [Int32] = []
        var serverPids: [Int32] = []

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, whereSeparator: { $0.isWhitespace })
            guard parts.count == 3,
                  let uid = UInt32(parts[0]), uid == myUid,
                  let pid = Int32(parts[1]), pid != myPid else { continue }

            let cmd = String(parts[2])
            let lower = cmd.lowercased()
            if lower.contains("antigravity ide.app") || lower.contains("antigravity lite.app") || lower.contains("antigravity tools.app") {
                continue
            }
            if lower.contains("antigravity.app/contents/macos/antigravity")
                && !lower.contains("--type=")
                && !lower.contains("crashpad_handler")
                && !lower.contains("helper") {
                mainPids.append(pid)
            } else if lower.contains("antigravity.app/contents/resources/bin/language_server") {
                serverPids.append(pid)
            }
        }
        return (mainPids, serverPids)
    }

    /// Gracefully terminates Antigravity Desktop + embedded language_server hub and waits until all exit.
    public static func closeRunningAntigravityDesktop(timeoutSeconds: Double = 8.0) {
        let found = findRunningAntigravityDesktopPIDs()
        let allPids = found.mainPids + found.serverPids
        guard !allPids.isEmpty else { return }

        // 1. SIGTERM main app first so Electron shuts down cleanly
        for pid in found.mainPids {
            kill(pid, SIGTERM)
        }
        let gracefulDeadline = Date().addingTimeInterval(min(4.0, timeoutSeconds * 0.6))
        while Date() < gracefulDeadline {
            let remaining = findRunningAntigravityDesktopPIDs()
            if remaining.mainPids.isEmpty && remaining.serverPids.isEmpty {
                return
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // 2. SIGTERM any leftover language_server or main processes
        let stillAlive = findRunningAntigravityDesktopPIDs()
        for pid in stillAlive.mainPids + stillAlive.serverPids {
            kill(pid, SIGTERM)
        }
        let secondDeadline = Date().addingTimeInterval(2.0)
        while Date() < secondDeadline {
            let remaining = findRunningAntigravityDesktopPIDs()
            if remaining.mainPids.isEmpty && remaining.serverPids.isEmpty {
                return
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // 3. SIGKILL stubborn stragglers so new account session never inherits old hub
        let stubborn = findRunningAntigravityDesktopPIDs()
        for pid in stubborn.mainPids + stubborn.serverPids {
            kill(pid, SIGKILL)
        }
        Thread.sleep(forTimeInterval: 0.35)
    }

    public static func launchDesktop(launchPath: String, proxy: ResolvedProxy) throws {
        let effectivePath = launchPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (detectDesktopPath() ?? "/Applications/Antigravity.app/Contents/MacOS/Antigravity")
            : launchPath.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let appRoot = resolveAppBundleRoot(from: effectivePath) else {
            throw LauncherError.desktopBinaryNotFound(effectivePath)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var openArgs: [String] = []

        // Inject proxy environment variables cleanly via `open --env`
        for (key, value) in ProxyResolver.desktopEnvironmentPairs(for: proxy) {
            openArgs.append("--env")
            if value.isEmpty {
                // macOS `open --env VAR` sets an empty/cleared value cleanly
                openArgs.append(key)
            } else {
                openArgs.append("\(key)=\(value)")
            }
        }

        openArgs.append("-n")
        openArgs.append("-a")
        openArgs.append(appRoot)

        let electronArgs = ProxyResolver.desktopLaunchArgs(for: proxy)
        if !electronArgs.isEmpty {
            openArgs.append("--args")
            openArgs.append(contentsOf: electronArgs)
        }

        process.arguments = openArgs
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw LauncherError.launchFailed(error.localizedDescription)
        }

        if process.terminationStatus != 0 {
            let err = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(process.terminationStatus)"
            throw LauncherError.launchFailed(err)
        }

        // Wait briefly to confirm Antigravity Desktop process actually appeared
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            if !findRunningAntigravityDesktopPIDs().mainPids.isEmpty {
                return
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
    }

    // MARK: - CLI (`agy`) Command & Terminal Launch

    public static func buildCLILaunchCommand(
        cliPath: String,
        workingDirectory: String?,
        proxy: ResolvedProxy
    ) throws -> String {
        let resolvedBinary = cliPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (detectCLIPath() ?? "")
            : cliPath.trimmingCharacters(in: .whitespacesAndNewlines)

        guard isValidCLIPath(resolvedBinary) else {
            throw LauncherError.cliBinaryNotFound(resolvedBinary.isEmpty ? "~/.local/bin/agy" : resolvedBinary)
        }

        let dirPath: String
        if let customDir = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines), !customDir.isEmpty {
            let expanded = (customDir as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else {
                throw LauncherError.invalidWorkingDirectory(expanded)
            }
            dirPath = expanded
        } else {
            dirPath = FileManager.default.homeDirectoryForCurrentUser.path
        }

        let envPairs = ProxyResolver.environmentPairs(for: proxy)
        let envPrefix: String
        if envPairs.isEmpty {
            envPrefix = ""
        } else {
            envPrefix = envPairs
                .map { "\($0.0)=\(shellQuote($0.1))" }
                .joined(separator: " ") + " "
        }

        return "cd -- \(shellQuote(dirPath)) && \(envPrefix)\(shellQuote(resolvedBinary))"
    }

    public static func launchCLIInTerminal(
        cliPath: String,
        workingDirectory: String?,
        terminal: TerminalApp,
        proxy: ResolvedProxy
    ) throws {
        let command = try buildCLILaunchCommand(cliPath: cliPath, workingDirectory: workingDirectory, proxy: proxy)

        switch terminal {
        case .terminal:
            let escaped = appleScriptEscape(command)
            let script = """
            tell application "Terminal"
                activate
                do script "\(escaped)"
            end tell
            """
            try runAppleScript(script)

        case .iterm:
            let escaped = appleScriptEscape(command)
            let script = """
            tell application "iTerm"
                activate
                if (count of windows) = 0 then
                    create window with default profile command "\(escaped)"
                else
                    tell current window
                        create tab with default profile command "\(escaped)"
                    end tell
                end if
            end tell
            """
            try runAppleScript(script)

        case .ghostty:
            try launchViaOpenApp(
                appName: "Ghostty",
                args: ["-e", "/bin/zsh", "-lc", "\(command); exec /bin/zsh -i"]
            )

        case .warp:
            let tempScript = FileManager.default.temporaryDirectory
                .appendingPathComponent("antigravity-cli-\(UUID().uuidString).command")
            let scriptBody = "#!/bin/zsh\n\(command)\n"
            try Data(scriptBody.utf8).write(to: tempScript)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempScript.path)
            try launchViaOpenApp(appName: "Warp", args: [tempScript.path])
        }
    }

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func runAppleScript(_ source: String) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        let stderrPipe = Pipe()
        proc.standardError = stderrPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let err = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "osascript exit \(proc.terminationStatus)"
            throw LauncherError.launchFailed(err)
        }
    }

    private static func launchViaOpenApp(appName: String, args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-a", appName, "--args"] + args
        let stderrPipe = Pipe()
        proc.standardError = stderrPipe
        proc.standardOutput = Pipe()
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let err = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "open \(appName) exit \(proc.terminationStatus)"
            throw LauncherError.launchFailed(err)
        }
    }
}
