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

    /// Finds PIDs of running `Antigravity.app` main process, embedded `language_server` hub, and helpers
    /// (strictly excluding Antigravity IDE and Antigravity Lite itself).
    public static func findRunningAntigravityDesktopPIDs() -> (mainPids: [Int32], serverPids: [Int32]) {
        let found = findAllAntigravityDesktopPIDs()
        return (found.mainPids, found.serverPids)
    }

    private static func findAllAntigravityDesktopPIDs() -> (mainPids: [Int32], serverPids: [Int32], helperPids: [Int32]) {
        let myUid = geteuid()
        let myPid = getpid()
        guard let result = try? ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-axww", "-o", "uid=,pid=,command="],
            timeoutSeconds: 5.0
        ), !result.timedOut else {
            return ([], [], [])
        }

        let output = result.stdoutString
        var mainPids: [Int32] = []
        var serverPids: [Int32] = []
        var helperPids: [Int32] = []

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
            } else if lower.contains("antigravity.app/contents/frameworks/antigravity helper") {
                helperPids.append(pid)
            }
        }
        return (mainPids, serverPids, helperPids)
    }

    /// Gracefully terminates Antigravity Desktop + embedded language_server hub + helpers,
    /// and ALWAYS waits for macOS LaunchServices to finish unregistering the terminated app.
    public static func closeRunningAntigravityDesktop(timeoutSeconds: Double = 8.0) {
        let initial = findAllAntigravityDesktopPIDs()
        let hadRunning = !(initial.mainPids.isEmpty && initial.serverPids.isEmpty && initial.helperPids.isEmpty)
        guard hadRunning else { return }

        // 1. SIGTERM main app first so Electron shuts down cleanly
        for pid in initial.mainPids {
            kill(pid, SIGTERM)
        }
        let gracefulDeadline = Date().addingTimeInterval(min(4.0, timeoutSeconds * 0.6))
        while Date() < gracefulDeadline {
            let remaining = findAllAntigravityDesktopPIDs()
            if remaining.mainPids.isEmpty && remaining.serverPids.isEmpty && remaining.helperPids.isEmpty {
                // Always give macOS LaunchServices time to unregister so `open --env` won't drop env vars
                Thread.sleep(forTimeInterval: 0.55)
                return
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // 2. SIGTERM any leftover language_server, helper, or main processes
        let stillAlive = findAllAntigravityDesktopPIDs()
        for pid in stillAlive.mainPids + stillAlive.serverPids + stillAlive.helperPids {
            kill(pid, SIGTERM)
        }
        let secondDeadline = Date().addingTimeInterval(2.0)
        while Date() < secondDeadline {
            let remaining = findAllAntigravityDesktopPIDs()
            if remaining.mainPids.isEmpty && remaining.serverPids.isEmpty && remaining.helperPids.isEmpty {
                Thread.sleep(forTimeInterval: 0.55)
                return
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // 3. SIGKILL stubborn stragglers so new account session never inherits old hub or stale env
        let stubborn = findAllAntigravityDesktopPIDs()
        for pid in stubborn.mainPids + stubborn.serverPids + stubborn.helperPids {
            kill(pid, SIGKILL)
        }
        Thread.sleep(forTimeInterval: 0.65)
    }

    @discardableResult
    public static func launchDesktop(launchPath: String, proxy: ResolvedProxy) throws -> Int32? {
        let effectivePath = launchPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (detectDesktopPath() ?? "/Applications/Antigravity.app/Contents/MacOS/Antigravity")
            : launchPath.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let appRoot = resolveAppBundleRoot(from: effectivePath) else {
            throw LauncherError.desktopBinaryNotFound(effectivePath)
        }

        let envPairs = ProxyResolver.desktopEnvironmentPairs(for: proxy)
        let electronArgs = ProxyResolver.desktopLaunchArgs(for: proxy)

        // Build clean sanitized parent environment for `/usr/bin/open`
        // (matching Cockpit Tools' `sanitize_macos_gui_launch_env` + stripping any inherited proxy vars)
        var sanitizedOpenEnv = ProcessInfo.processInfo.environment
        for key in [
            "__CFBundleIdentifier", "XPC_SERVICE_NAME", "JETSKI_OAUTH_TOKEN",
            "http_proxy", "https_proxy", "all_proxy", "no_proxy",
            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY"
        ] {
            sanitizedOpenEnv.removeValue(forKey: key)
        }

        var openArgs: [String] = []
        for (key, value) in envPairs {
            openArgs.append("--env")
            if value.isEmpty {
                openArgs.append(key)
            } else {
                openArgs.append("\(key)=\(value)")
            }
        }
        openArgs.append("-n")
        openArgs.append("-a")
        openArgs.append(appRoot)

        if !electronArgs.isEmpty {
            openArgs.append("--args")
            openArgs.append(contentsOf: electronArgs)
        }

        let result: CommandCaptureResult
        do {
            result = try ProcessRunner.run(
                executable: "/usr/bin/open",
                arguments: openArgs,
                environment: sanitizedOpenEnv,
                timeoutSeconds: 10.0
            )
        } catch {
            throw LauncherError.launchFailed(error.localizedDescription)
        }

        let stderrLower = result.stderrString.lowercased()
        let openRejectedEnv = stderrLower.contains("already running") || stderrLower.contains("could not be set")

        if openRejectedEnv {
            try spawnDesktopDirectly(appRoot: appRoot, fallbackPath: effectivePath, envPairs: envPairs, electronArgs: electronArgs, baseEnv: sanitizedOpenEnv)
        } else {
            if result.timedOut {
                throw LauncherError.launchFailed("调用 macOS open 启动 Antigravity 超时")
            }
            if result.exitCode != 0 {
                let err = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
                throw LauncherError.launchFailed(err.isEmpty ? "exit \(result.exitCode)" : err)
            }
        }

        // Wait for Antigravity Desktop main PID to appear
        var launchedPid: Int32?
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            if let pid = findRunningAntigravityDesktopPIDs().mainPids.first {
                launchedPid = pid
                break
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // Post-launch verification: if a proxy URL was requested, confirm the launched process ACTUALLY
        // received HTTPS_PROXY! If macOS `open --env` silently dropped it, restart cleanly via direct spawn.
        if let pid = launchedPid, case .proxyURL(let expectedURL) = proxy,
           let expectedPort = URLComponents(string: expectedURL)?.port {
            let verified = verifyProcessHasProxyPort(pid: pid, expectedPort: expectedPort)
            if !verified {
                closeRunningAntigravityDesktop(timeoutSeconds: 6.0)
                try spawnDesktopDirectly(appRoot: appRoot, fallbackPath: effectivePath, envPairs: envPairs, electronArgs: electronArgs, baseEnv: sanitizedOpenEnv)
                let retryDeadline = Date().addingTimeInterval(5.0)
                while Date() < retryDeadline {
                    if let newPid = findRunningAntigravityDesktopPIDs().mainPids.first {
                        launchedPid = newPid
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.15)
                }
            }
        }

        return launchedPid
    }

    private static func spawnDesktopDirectly(
        appRoot: String,
        fallbackPath: String,
        envPairs: [(String, String)],
        electronArgs: [String],
        baseEnv: [String: String]
    ) throws {
        let innerExe = (appRoot as NSString).appendingPathComponent("Contents/MacOS/Antigravity")
        let bin = FileManager.default.isExecutableFile(atPath: innerExe) ? innerExe : fallbackPath
        let directProc = Process()
        directProc.executableURL = URL(fileURLWithPath: bin)
        directProc.arguments = electronArgs
        var env = baseEnv
        for (k, v) in envPairs {
            env[k] = v
        }
        directProc.environment = env
        directProc.standardInput = FileHandle.nullDevice
        directProc.standardOutput = FileHandle.nullDevice
        directProc.standardError = FileHandle.nullDevice
        try directProc.run()
    }

    private static func verifyProcessHasProxyPort(pid: Int32, expectedPort: Int) -> Bool {
        guard let res = try? ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-Eww", "-p", "\(pid)"],
            timeoutSeconds: 3.0
        ), !res.timedOut, res.exitCode == 0 else {
            return true // don't fail-loop if ps cannot inspect
        }
        let text = res.stdoutString
        // Strictly verify HTTPS_PROXY env var (not just --proxy-server argv) so `language_server` is guaranteed to use it
        return text.contains("HTTPS_PROXY=http://127.0.0.1:\(expectedPort)")
            || text.contains("https_proxy=http://127.0.0.1:\(expectedPort)")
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
        let result = try ProcessRunner.run(
            executable: "/usr/bin/osascript",
            arguments: ["-e", source],
            timeoutSeconds: 10.0
        )
        if result.timedOut {
            throw LauncherError.launchFailed("调用终端超时（请检查辅助功能/自动化权限）")
        }
        if result.exitCode != 0 {
            let err = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LauncherError.launchFailed(err.isEmpty ? "osascript exit \(result.exitCode)" : err)
        }
    }

    private static func launchViaOpenApp(appName: String, args: [String]) throws {
        let result = try ProcessRunner.run(
            executable: "/usr/bin/open",
            arguments: ["-a", appName, "--args"] + args,
            timeoutSeconds: 10.0
        )
        if result.timedOut || result.exitCode != 0 {
            let err = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LauncherError.launchFailed(err.isEmpty ? "open \(appName) exit \(result.exitCode)" : err)
        }
    }
}
