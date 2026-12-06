import Foundation

public enum CredentialError: LocalizedError {
    case missingToken
    case keychainWriteFailed(String)
    case fileWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingToken: return "账号缺少有效的 access_token 或 refresh_token，请先重新授权"
        case .keychainWriteFailed(let msg): return "写入 macOS 钥匙串失败: \(msg)"
        case .fileWriteFailed(let msg): return "写入本地凭据文件失败: \(msg)"
        }
    }
}

/// Manages Antigravity Desktop & CLI (`agy`) credentials on macOS:
/// - macOS Keychain: service="gemini", account="antigravity", value="go-keyring-base64:<base64(payload)>" (NEVER passes -A or -T)
/// - Desktop fallback file: ~/.gemini/jetski-standalone-oauth-token
/// - CLI session file: ~/.gemini/antigravity-cli/antigravity-oauth-token
/// - Hub lifecycle: stops and restarts `Antigravity.app` owned `agy --hub --app_data_dir antigravity` processes.
public enum AntigravityCredentialService {
    public static let keychainService = "gemini"
    public static let keychainAccount = "antigravity"
    public static let goKeyringPrefix = "go-keyring-base64:"

    public static var geminiDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini", isDirectory: true)
    }

    public static var desktopTokenFile: URL {
        geminiDirectory.appendingPathComponent("jetski-standalone-oauth-token")
    }

    public static var cliDirectory: URL {
        geminiDirectory.appendingPathComponent("antigravity-cli", isDirectory: true)
    }

    public static var cliTokenFile: URL {
        cliDirectory.appendingPathComponent("antigravity-oauth-token")
    }

    public static func buildCredentialPayloadJSON(for account: AntigravityAccount, includeEmailHint: Bool = false) throws -> String {
        let access = account.token.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let refresh = account.token.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !access.isEmpty, !refresh.isEmpty else {
            throw CredentialError.missingToken
        }

        let expiryDate = Date(timeIntervalSince1970: TimeInterval(account.token.expiryTimestamp))
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let expiryString = formatter.string(from: expiryDate)

        var payload: [String: Any] = [
            "token": [
                "access_token": access,
                "token_type": account.token.tokenType.isEmpty ? "Bearer" : account.token.tokenType,
                "refresh_token": refresh,
                "expiry": expiryString
            ],
            "auth_method": "consumer"
        ]
        if let idToken = account.token.idToken?.trimmingCharacters(in: .whitespacesAndNewlines), !idToken.isEmpty {
            payload["id_token"] = idToken
        }
        if includeEmailHint {
            payload["id_token_email"] = account.email
        }

        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        guard let json = String(data: data, encoding: .utf8) else {
            throw CredentialError.fileWriteFailed("无法编码 JSON")
        }
        return json
    }

    /// Perform credential switch for either Antigravity Desktop or Antigravity CLI (`agy`).
    public static func writeCredentials(for account: AntigravityAccount, target: LaunchClient) throws {
        let payloadJSON = try buildCredentialPayloadJSON(for: account, includeEmailHint: true)

        // 1. Stop any running Antigravity hub daemons so they reload fresh credentials cleanly.
        let stoppedHubs = stopAntigravityHubs()

        // 2. Write macOS Keychain (strictly WITHOUT -A or -T so macOS never prompts for password).
        try writeMacOSKeychain(payloadJSON: payloadJSON)

        // 3. Write Desktop standalone token file.
        try atomicWriteSecretFile(content: payloadJSON, to: desktopTokenFile)

        // 4. Write CLI token file: always for `.cli`; for `.desktop`, write if `~/.gemini/antigravity-cli` already exists.
        if target == .cli || FileManager.default.fileExists(atPath: cliDirectory.path) {
            try atomicWriteSecretFile(content: payloadJSON, to: cliTokenFile)
        }

        // 5. Restart previously stopped Antigravity hubs if any were running.
        if !stoppedHubs.isEmpty {
            restartAntigravityHubs(stoppedHubs)
        }
    }

    /// Detect the currently active email written to `~/.gemini/jetski-standalone-oauth-token` or Keychain.
    public static func detectCurrentActiveEmail() -> String? {
        if let data = try? Data(contentsOf: desktopTokenFile),
           let email = extractEmailFromCredentialJSON(data) {
            return email
        }
        if let data = try? Data(contentsOf: cliTokenFile),
           let email = extractEmailFromCredentialJSON(data) {
            return email
        }
        if let keychainJSON = readMacOSKeychain(),
           let data = keychainJSON.data(using: .utf8),
           let email = extractEmailFromCredentialJSON(data) {
            return email
        }
        return nil
    }

    public static func extractEmailFromCredentialJSON(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let email = obj["id_token_email"] as? String, !email.isEmpty {
            return email
        }
        if let idToken = obj["id_token"] as? String {
            return decodeEmailFromJWT(idToken)
        }
        return nil
    }

    public static func decodeEmailFromJWT(_ jwt: String) -> String? {
        let segments = jwt.split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 {
            base64.append("=")
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let email = json["email"] as? String, !email.isEmpty else {
            return nil
        }
        return email
    }

    // MARK: - Keychain & Atomic File Helpers

    private static func writeMacOSKeychain(payloadJSON: String) throws {
        let encoded = Data(payloadJSON.utf8).base64EncodedString()
        let value = goKeyringPrefix + encoded

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        // IMPORTANT: Do NOT pass -A or -T; doing so triggers macOS Keychain authorization dialogs on every switch.
        process.arguments = [
            "add-generic-password",
            "-U",
            "-s", keychainService,
            "-a", keychainAccount,
            "-w", value
        ]
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "exit \(process.terminationStatus)"
            throw CredentialError.keychainWriteFailed(errStr)
        }
    }

    private static func readMacOSKeychain() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = [
            "find-generic-password",
            "-s", keychainService,
            "-a", keychainAccount,
            "-w"
        ]
        let stdoutPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let raw = String(data: stdoutPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if raw.hasPrefix(goKeyringPrefix) {
                let b64 = String(raw.dropFirst(goKeyringPrefix.count))
                if let decoded = Data(base64Encoded: b64) {
                    return String(data: decoded, encoding: .utf8)
                }
            }
            return raw.isEmpty ? nil : raw
        } catch {
            return nil
        }
    }

    public static func atomicWriteSecretFile(content: String, to destination: URL) throws {
        let fm = FileManager.default
        let parent = destination.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            let tempURL = parent.appendingPathComponent(".\(destination.lastPathComponent).tmp.\(UUID().uuidString)")
            try Data(content.utf8).write(to: tempURL, options: [.atomic])
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
            } else {
                try fm.moveItem(at: tempURL, to: destination)
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        } catch {
            throw CredentialError.fileWriteFailed(error.localizedDescription)
        }
    }

    // MARK: - Antigravity Hub Lifecycle

    private struct RunningHub {
        let pid: Int32
        let executable: String
        let args: [String]
    }

    private static func stopAntigravityHubs() -> [RunningHub] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axww", "-o", "pid=,command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return []
        }

        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        var hubs: [RunningHub] = []

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
            guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
            let command = String(parts[1])
            let lower = command.lowercased()
            // Match `~/.gemini/bin/agy --hub --app_data_dir antigravity` (exclude IDE hub)
            guard lower.contains("/.gemini/bin/agy"),
                  lower.contains("--hub"),
                  lower.contains("--app_data_dir antigravity") || lower.contains("--app_data_dir=antigravity"),
                  !lower.contains("antigravity-ide") else {
                continue
            }
            let tokens = command.split(separator: " ").map(String.init)
            guard let exe = tokens.first else { continue }
            hubs.append(RunningHub(pid: pid, executable: exe, args: Array(tokens.dropFirst())))
        }

        for hub in hubs {
            kill(hub.pid, SIGTERM)
        }
        if !hubs.isEmpty {
            let deadline = Date().addingTimeInterval(2.0)
            while Date() < deadline {
                let alive = hubs.contains { kill($0.pid, 0) == 0 }
                if !alive { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
        return hubs
    }

    private static func restartAntigravityHubs(_ hubs: [RunningHub]) {
        for hub in hubs {
            guard FileManager.default.isExecutableFile(atPath: hub.executable) else { continue }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: hub.executable)
            proc.arguments = hub.args
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            try? proc.run()
        }
    }
}
