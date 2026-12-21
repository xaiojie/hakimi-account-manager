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

/// Read-only snapshot of the currently running Antigravity Desktop + `language_server` proxy state.
public struct RunningAntigravityProxyStatus: Sendable, Equatable {
    public let desktopPid: Int32?
    public let languageServerPid: Int32?
    public let desktopHTTPSProxy: String?
    public let languageServerHTTPSProxy: String?
    public let desktopProxyArg: String?

    public var isRunning: Bool {
        desktopPid != nil
    }

    public var activePort: UInt16? {
        let candidate = languageServerHTTPSProxy ?? desktopHTTPSProxy
        guard let candidate, let port = URLComponents(string: candidate)?.port else { return nil }
        return UInt16(port)
    }
}

/// Read-only snapshot of installed Antigravity Desktop & `agy CLI` versions.
public struct ClientVersionStatus: Sendable, Equatable {
    public static let minimumUnifiedCLIVersion = "1.5.28"
    public static let minimumQuotaCLIVersion = "1.5.22"

    public let desktopInstalled: Bool
    public let desktopVersion: String?
    public let cliInstalled: Bool
    public let cliVersion: String?

    public init(
        desktopInstalled: Bool = false,
        desktopVersion: String? = nil,
        cliInstalled: Bool = false,
        cliVersion: String? = nil
    ) {
        self.desktopInstalled = desktopInstalled
        self.desktopVersion = desktopVersion
        self.cliInstalled = cliInstalled
        self.cliVersion = cliVersion
    }

    public var cliSupportsUnifiedOAuth: Bool {
        guard cliInstalled, let cliVersion else { return false }
        return AntigravityLauncherService.compareVersion(cliVersion, Self.minimumUnifiedCLIVersion) != .orderedAscending
    }

    public var cliSupportsQuota: Bool {
        guard cliInstalled, let cliVersion else { return false }
        return AntigravityLauncherService.compareVersion(cliVersion, Self.minimumQuotaCLIVersion) != .orderedAscending
    }

    public var cliNeedsUpgrade: Bool {
        !cliInstalled || !cliSupportsUnifiedOAuth
    }
}

/// Handles detection, POSIX process closing, and Cockpit-Tools-aligned detached `open --env -n -a`
/// launching of Antigravity Desktop & Antigravity CLI (`agy`) on macOS.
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

    // MARK: - Client & CLI Version Detection

    public static func detectClientVersions(desktopPath: String, cliPath: String) -> ClientVersionStatus {
        let effectiveDesktop = desktopPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (detectDesktopPath() ?? "")
            : desktopPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let desktopInstalled = isValidDesktopPath(effectiveDesktop)
        let desktopVersion = desktopInstalled ? readDesktopBundleVersion(from: effectiveDesktop) : nil

        let effectiveCLI = cliPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (detectCLIPath() ?? "")
            : cliPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let cliInstalled = isValidCLIPath(effectiveCLI)
        let cliVersion = cliInstalled ? readCLIVersion(binaryPath: effectiveCLI) : nil

        return ClientVersionStatus(
            desktopInstalled: desktopInstalled,
            desktopVersion: desktopVersion,
            cliInstalled: cliInstalled,
            cliVersion: cliVersion
        )
    }

    private static func readDesktopBundleVersion(from launchPath: String) -> String? {
        guard let appRoot = resolveAppBundleRoot(from: launchPath) else { return nil }
        let plistURL = URL(fileURLWithPath: appRoot).appendingPathComponent("Contents/Info.plist")
        guard let dict = NSDictionary(contentsOf: plistURL) else { return nil }
        if let short = dict["CFBundleShortVersionString"] as? String, !short.isEmpty {
            return parseSemVer(from: short) ?? short
        }
        if let ver = dict["CFBundleVersion"] as? String, !ver.isEmpty {
            return parseSemVer(from: ver) ?? ver
        }
        return nil
    }

    private static func readCLIVersion(binaryPath: String) -> String? {
        guard let res = try? ProcessRunner.run(
            executable: binaryPath,
            arguments: ["--version"],
            timeoutSeconds: 3.0
        ), !res.timedOut, res.exitCode == 0 else {
            return nil
        }
        return parseSemVer(from: res.stdoutString + " " + res.stderrString)
    }

    public static func parseSemVer(from text: String) -> String? {
        let pattern = #"(?<![0-9.])v?(\d+\.\d+\.\d+)(?![0-9.])"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    public static func compareVersion(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let lp = lhs.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 }
        let rp = rhs.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 }
        let count = max(lp.count, rp.count)
        for i in 0..<count {
            let a = i < lp.count ? lp[i] : 0
            let b = i < rp.count ? rp[i] : 0
            if a < b { return .orderedAscending }
            if a > b { return .orderedDescending }
        }
        return .orderedSame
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

    /// Gracefully terminates Antigravity Desktop + embedded `language_server` hub + helpers,
    /// and waits for macOS LaunchServices to finish unregistering the terminated app.
    public static func closeRunningAntigravityDesktop(timeoutSeconds: Double = 8.0) {
        let initial = findAllAntigravityDesktopPIDs()
        let hadRunning = !(initial.mainPids.isEmpty && initial.serverPids.isEmpty && initial.helperPids.isEmpty)
        guard hadRunning else { return }

        // 1. SIGTERM main app first so Electron shuts down cleanly
        for pid in initial.mainPids {
            kill(pid, SIGTERM)
        }
        let gracefulDeadline = Date().addingTimeInterval(min(4.5, timeoutSeconds * 0.6))
        while Date() < gracefulDeadline {
            let remaining = findAllAntigravityDesktopPIDs()
            if remaining.mainPids.isEmpty && remaining.serverPids.isEmpty && remaining.helperPids.isEmpty {
                Thread.sleep(forTimeInterval: 0.45)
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
                Thread.sleep(forTimeInterval: 0.45)
                return
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // 3. SIGKILL stubborn stragglers so new account session never inherits old hub or stale env
        let stubborn = findAllAntigravityDesktopPIDs()
        for pid in stubborn.mainPids + stubborn.serverPids + stubborn.helperPids {
            kill(pid, SIGKILL)
        }
        Thread.sleep(forTimeInterval: 0.55)
    }

    // MARK: - Cockpit-Aligned Detached `open --env -n -a` Desktop Launch

    /// Matches Cockpit Tools' `sanitize_macos_gui_launch_env` + strips inherited proxy variables.
    public static func sanitizedMacOSGUILaunchEnvironment(
        base: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        var env = base
        let strippedKeys = [
            "__CFBundleIdentifier",
            "XPC_SERVICE_NAME",
            "JETSKI_OAUTH_TOKEN",
            "NODE_OPTIONS",
            "NODE_PATH",
            "NODE_ENV",
            "npm_config_prefix",
            "npm_config_devdir",
            "ELECTRON_RUN_AS_NODE",
            "ELECTRON_NO_ASAR",
            "ELECTRON_FORCE_WINDOW_MENU_BAR",
            "ELECTRON_NO_ATTACH_CONSOLE",
            "CODEX_HOME",
            "CODEX_ELECTRON_USER_DATA_PATH",
            "http_proxy", "https_proxy", "all_proxy", "no_proxy",
            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY"
        ]
        for key in strippedKeys {
            env.removeValue(forKey: key)
        }
        return env
    }

    /// Launches Antigravity Desktop via detached `setsid` `/usr/bin/open --env ... -n -a <App> --args ...`,
    /// matching Cockpit Tools' `spawn_open_app_with_antigravity_proxy` + `spawn_detached_unix`.
    /// Never kills or respawns the freshly launched app as a direct child process.
    @discardableResult
    public static func launchDesktop(launchPath: String, proxy: ResolvedProxy) throws -> Int32? {
        let effectivePath = launchPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (detectDesktopPath() ?? "/Applications/Antigravity.app/Contents/MacOS/Antigravity")
            : launchPath.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let appRoot = resolveAppBundleRoot(from: effectivePath) else {
            throw LauncherError.desktopBinaryNotFound(effectivePath)
        }

        let envPairs = ProxyResolver.desktopEnvironmentPairs(for: proxy)
        let electronArgs = desktopLaunchArguments(for: proxy)
        let sanitizedOpenEnv = sanitizedMacOSGUILaunchEnvironment()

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

        DiagnosticLog.info(
            "Launcher",
            "launchDesktop appRoot=\(appRoot) proxy=\(proxy) openArgs=\(openArgs.joined(separator: " "))"
        )

        try spawnDetachedSession(
            executable: "/usr/bin/open",
            arguments: openArgs,
            environment: sanitizedOpenEnv
        )

        // Wait briefly for Antigravity Desktop main PID to appear (read-only observation only)
        var foundPid: Int32?
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            if let pid = findRunningAntigravityDesktopPIDs().mainPids.first {
                foundPid = pid
                break
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        // Log read-only snapshot 1.8s later so we have exact ground truth of desktop + language_server proxy env
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.8) {
            let status = inspectRunningAntigravityProxyStatus()
            DiagnosticLog.info(
                "Launcher",
                "post-launch snapshot desktopPid=\(status.desktopPid.map(String.init) ?? "nil") desktopHTTPS=\(status.desktopHTTPSProxy ?? "nil") desktopArg=\(status.desktopProxyArg ?? "nil") lsPid=\(status.languageServerPid.map(String.init) ?? "nil") lsHTTPS=\(status.languageServerHTTPSProxy ?? "nil")"
            )
        }
        return foundPid
    }

    /// Builds Electron CLI args for Antigravity Desktop, always including loopback-only
    /// `--remote-debugging-address=127.0.0.1 --remote-debugging-port=0` (matching Cockpit Tools)
    /// so CDP-based theme/plugin watchers (e.g. Obsidian Prism) recognize the debug-enabled launch
    /// and never kill & relaunch Antigravity without proxy environment variables.
    public static func desktopLaunchArguments(for proxy: ResolvedProxy) -> [String] {
        var args = [
            "--remote-debugging-address=127.0.0.1",
            "--remote-debugging-port=0"
        ]
        args.append(contentsOf: ProxyResolver.desktopLaunchArgs(for: proxy))
        return args
    }

    /// Spawns a command in a brand-new session (`POSIX_SPAWN_SETSID`) with stdin/stdout/stderr
    /// redirected to `/dev/null`, and reaps its exit status on a background thread (matching
    /// Cockpit Tools' `spawn_detached_unix` + `background_child_pid`).
    private static func spawnDetachedSession(
        executable: String,
        arguments: [String],
        environment: [String: String]
    ) throws {
        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        let flags = Int16(POSIX_SPAWN_SETSID)
        posix_spawnattr_setflags(&attr, flags)

        let argvStrings = [executable] + arguments
        let envStrings = environment.map { "\($0.key)=\($0.value)" }

        let cArgv = argvStrings.map { strdup($0) } + [nil]
        let cEnvp = envStrings.map { strdup($0) } + [nil]
        defer {
            for ptr in cArgv { free(ptr) }
            for ptr in cEnvp { free(ptr) }
        }

        var childPid: pid_t = 0
        let rc = posix_spawn(&childPid, executable, &fileActions, &attr, cArgv, cEnvp)
        guard rc == 0 else {
            let errMsg = String(cString: strerror(rc))
            throw LauncherError.launchFailed("posix_spawn open 失败: \(errMsg) (\(rc))")
        }

        // Reap the short-lived `/usr/bin/open` process asynchronously so no zombie remains
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            while Darwin.waitpid(childPid, &status, 0) < 0 && errno == EINTR {}
            let exitCode = (status >> 8) & 0xFF
            if exitCode != 0 {
                DiagnosticLog.warn("Launcher", "open pid=\(childPid) exited non-zero status=\(exitCode)")
            }
        }
    }

    // MARK: - Read-Only Live Proxy Diagnostics

    /// Inspects the currently running Antigravity Desktop and `language_server` processes (read-only)
    /// to verify what proxy environment variables and flags are actually active.
    public static func inspectRunningAntigravityProxyStatus() -> RunningAntigravityProxyStatus {
        let found = findRunningAntigravityDesktopPIDs()
        let mainPid = found.mainPids.first
        let lsPid = found.serverPids.first

        var desktopHTTPS: String?
        var desktopArg: String?
        if let mainPid, let envLine = readProcessEnvLine(pid: mainPid) {
            desktopHTTPS = extractEnvValue(named: "HTTPS_PROXY", from: envLine)
                ?? extractEnvValue(named: "https_proxy", from: envLine)
            desktopArg = extractArgValue(prefix: "--proxy-server=", from: envLine)
        }

        var lsHTTPS: String?
        if let lsPid, let envLine = readProcessEnvLine(pid: lsPid) {
            lsHTTPS = extractEnvValue(named: "HTTPS_PROXY", from: envLine)
                ?? extractEnvValue(named: "https_proxy", from: envLine)
        }

        return RunningAntigravityProxyStatus(
            desktopPid: mainPid,
            languageServerPid: lsPid,
            desktopHTTPSProxy: desktopHTTPS,
            languageServerHTTPSProxy: lsHTTPS,
            desktopProxyArg: desktopArg
        )
    }

    private static func readProcessEnvLine(pid: Int32) -> String? {
        guard let res = try? ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-Eww", "-p", "\(pid)"],
            timeoutSeconds: 2.5
        ), !res.timedOut, res.exitCode == 0 else {
            return nil
        }
        return res.stdoutString
    }

    private static func extractEnvValue(named key: String, from text: String) -> String? {
        let tokenPrefix = "\(key)="
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            if token.hasPrefix(tokenPrefix) {
                let val = String(token.dropFirst(tokenPrefix.count))
                return val.isEmpty ? nil : val
            }
        }
        return nil
    }

    private static func extractArgValue(prefix: String, from text: String) -> String? {
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            if token.hasPrefix(prefix) {
                return String(token.dropFirst(prefix.count))
            }
        }
        return nil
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

    // MARK: - Isolated Multi-Account CLI (`agy`) Parallel Launch

    public static func isolatedCLIProfileDirectory(for accountId: String) -> URL {
        let safeId = accountId
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".antigravity-lite", isDirectory: true)
            .appendingPathComponent("cli-profiles", isDirectory: true)
            .appendingPathComponent(safeId.isEmpty ? "default" : safeId, isDirectory: true)
    }

    /// Prepares a persistent isolated HOME profile for `account` so multiple `agy CLI` terminals can run
    /// concurrently with independent credentials & history without modifying Desktop or default CLI login.
    public static func buildIsolatedCLILaunchCommand(
        account: AntigravityAccount,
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

        let profileHome = isolatedCLIProfileDirectory(for: account.id)
        let profileCLIDir = profileHome
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
        try AntigravityCredentialService.writeIsolatedCLIProfile(for: account, into: profileCLIDir)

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

        var envPairs: [(String, String)] = [
            ("HOME", profileHome.path),
            ("GEMINI_HOME", profileHome.appendingPathComponent(".gemini").path),
            ("AGY_CLI_FORCE_FILE_TOKEN_STORAGE", "1")
        ]
        envPairs.append(contentsOf: ProxyResolver.environmentPairs(for: proxy))

        let envPrefix = envPairs
            .map { "\($0.0)=\(shellQuote($0.1))" }
            .joined(separator: " ") + " "

        return "cd -- \(shellQuote(dirPath)) && \(envPrefix)\(shellQuote(resolvedBinary))"
    }

    public static func launchIsolatedCLIInTerminal(
        account: AntigravityAccount,
        cliPath: String,
        workingDirectory: String?,
        terminal: TerminalApp,
        proxy: ResolvedProxy
    ) throws {
        let command = try buildIsolatedCLILaunchCommand(
            account: account,
            cliPath: cliPath,
            workingDirectory: workingDirectory,
            proxy: proxy
        )
        try runCommandInTerminal(command: command, terminal: terminal)
    }

    public static func launchCLIUpdateInTerminal(
        cliPath: String,
        terminal: TerminalApp,
        proxy: ResolvedProxy
    ) throws {
        let resolvedBinary = cliPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (detectCLIPath() ?? "")
            : cliPath.trimmingCharacters(in: .whitespacesAndNewlines)

        let envPairs = ProxyResolver.environmentPairs(for: proxy)
        let envPrefix = envPairs.isEmpty ? "" : envPairs.map { "\($0.0)=\(shellQuote($0.1))" }.joined(separator: " ") + " "
        let command: String
        if isValidCLIPath(resolvedBinary) {
            command = "\(envPrefix)\(shellQuote(resolvedBinary)) update || \(envPrefix)\(shellQuote(resolvedBinary)) --version"
        } else {
            command = "echo '正在检查并安装官方 Antigravity CLI (agy)...'; \(envPrefix)curl -fsSL https://antigravity.google/install.sh | bash"
        }
        try runCommandInTerminal(command: command, terminal: terminal)
    }

    public static func launchCLIInTerminal(
        cliPath: String,
        workingDirectory: String?,
        terminal: TerminalApp,
        proxy: ResolvedProxy
    ) throws {
        let command = try buildCLILaunchCommand(cliPath: cliPath, workingDirectory: workingDirectory, proxy: proxy)
        try runCommandInTerminal(command: command, terminal: terminal)
    }

    private static func runCommandInTerminal(command: String, terminal: TerminalApp) throws {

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
