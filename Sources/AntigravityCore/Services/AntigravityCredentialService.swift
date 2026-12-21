import Darwin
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

/// Manages Antigravity Desktop & CLI (`agy`) credentials on macOS with byte-compatible format:
/// - macOS Keychain: service="gemini", account="antigravity", value="go-keyring-base64:<base64(payload)>" (NEVER passes -A or -T)
/// - Desktop fallback file: ~/.gemini/jetski-standalone-oauth-token
/// - CLI session file: ~/.gemini/antigravity-cli/antigravity-oauth-token
/// - Hub lifecycle: stops and restarts `agy --hub --app_data_dir antigravity` processes cleanly.
public enum AntigravityCredentialService {
    public static let keychainService = "gemini"
    public static let keychainAccount = "antigravity"
    public static let keychainUnifiedAccount = "antigravity-unified"
    public static let goKeyringPrefix = "go-keyring-base64:"

    public static var geminiDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini", isDirectory: true)
    }

    public static var desktopTokenFile: URL {
        geminiDirectory.appendingPathComponent("jetski-standalone-oauth-token")
    }

    public static var desktopUnifiedTokenFile: URL {
        geminiDirectory.appendingPathComponent("jetski-standalone-oauth-token-unified")
    }

    public static var desktopUnifiedSessionFile: URL {
        geminiDirectory.appendingPathComponent("antigravity-unified-session")
    }

    public static var desktopUnifiedFileFlag: URL {
        geminiDirectory.appendingPathComponent("jetski-standalone-oauth-token-unified-session")
    }

    public static var cliDirectory: URL {
        geminiDirectory.appendingPathComponent("antigravity-cli", isDirectory: true)
    }

    public static var cliTokenFile: URL {
        cliDirectory.appendingPathComponent("antigravity-oauth-token")
    }

    public static var cliUnifiedTokenFile: URL {
        cliDirectory.appendingPathComponent("antigravity-oauth-token-unified")
    }

    public static var cliUnifiedSessionFile: URL {
        cliDirectory.appendingPathComponent("antigravity-oauth-token-unified-session")
    }

    public static var desktopCredentialUserScopeFile: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Antigravity/credential-user-scope")
    }

    private struct EncodableToken: Encodable {
        let access_token: String
        let token_type: String
        let refresh_token: String
        let expiry: String
    }

    private struct EncodablePayload: Encodable {
        let token: EncodableToken
        let auth_method: String
        let id_token: String?
        let id_token_email: String?
        let unified: Bool?
    }

    private static let microsecondFormatterLock = NSLock()
    private static let utcDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'.000000Z'"
        return f
    }()

    /// Builds exact Antigravity credential JSON.
    /// IMPORTANT: `includeEmailHint` must stay `false` for Keychain & real Desktop/CLI files
    /// (only `true` for isolated `agy usage` temporary quota profiles).
    public static func buildCredentialPayloadJSON(
        for account: AntigravityAccount,
        includeEmailHint: Bool = false
    ) throws -> String {
        let access = account.token.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let refresh = account.token.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !access.isEmpty, !refresh.isEmpty else {
            throw CredentialError.missingToken
        }

        let expiryDate = Date(timeIntervalSince1970: TimeInterval(account.token.expiryTimestamp))
        let expiryString = microsecondFormatterLock.withLock {
            utcDateFormatter.string(from: expiryDate)
        }

        let trimmedIdToken = account.token.idToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUnified = account.token.isUnifiedOAuth
        let payload = EncodablePayload(
            token: EncodableToken(
                access_token: access,
                token_type: "Bearer",
                refresh_token: refresh,
                expiry: expiryString
            ),
            auth_method: "consumer",
            id_token: (trimmedIdToken?.isEmpty == false) ? trimmedIdToken : nil,
            id_token_email: (includeEmailHint || isUnified) ? account.email : nil,
            unified: isUnified ? true : nil
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(payload)
        guard let json = String(data: data, encoding: .utf8) else {
            throw CredentialError.fileWriteFailed("无法编码 JSON")
        }
        return json
    }

    /// Writes an isolated CLI profile directory (for `agy usage` or unified token renewal)
    /// using the exact legacy or unified file layout expected by `agy v1.5.28+`.
    @discardableResult
    public static func writeIsolatedCLIProfile(
        for account: AntigravityAccount,
        into cliProfileDir: URL
    ) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: cliProfileDir, withIntermediateDirectories: true)
        let isUnified = account.token.isUnifiedOAuth
        let payloadJSON = try buildCredentialPayloadJSON(for: account, includeEmailHint: true)

        let legacyFile = cliProfileDir.appendingPathComponent("antigravity-oauth-token")
        let unifiedFile = cliProfileDir.appendingPathComponent("antigravity-oauth-token-unified")
        let unifiedMarker = cliProfileDir.appendingPathComponent("antigravity-oauth-token-unified-session")

        if isUnified {
            try atomicWriteSecretFile(content: payloadJSON, to: unifiedFile)
            try atomicWriteSecretFile(content: "", to: unifiedMarker)
            try? fm.removeItem(at: legacyFile)
            return unifiedFile
        } else {
            try atomicWriteSecretFile(content: payloadJSON, to: legacyFile)
            try? fm.removeItem(at: unifiedFile)
            try? fm.removeItem(at: unifiedMarker)
            return legacyFile
        }
    }

    /// Perform credential switch for either Antigravity Desktop or Antigravity CLI (`agy`).
    /// Supports both legacy personal OAuth and Antigravity Unified OAuth (`flexible-api`).
    public static func writeCredentials(for account: AntigravityAccount, target: LaunchClient) throws {
        let isUnified = account.token.isUnifiedOAuth
        let payloadJSON = try buildCredentialPayloadJSON(for: account, includeEmailHint: false)
        let fm = FileManager.default

        // 1. Stop any running Antigravity hub daemons so they reload fresh credentials cleanly.
        let stoppedHubs = stopAntigravityHubs()

        // Clear stale desktop credential-user-scope cache so Desktop never sticks to an older user slot.
        if fm.fileExists(atPath: desktopCredentialUserScopeFile.path) {
            try? fm.removeItem(at: desktopCredentialUserScopeFile)
        }

        if isUnified {
            // 2. Write macOS Keychain unified slot (strictly WITHOUT -A or -T so macOS never prompts).
            try writeMacOSKeychain(payloadJSON: payloadJSON, accountName: keychainUnifiedAccount)

            // 3. Write Desktop unified fallback file + unified session marker.
            try atomicWriteSecretFile(content: payloadJSON, to: desktopUnifiedTokenFile)
            try atomicWriteSecretFile(content: "", to: desktopUnifiedSessionFile)

            // 4. Write CLI unified token file + unified session marker.
            if target == .cli || fm.fileExists(atPath: cliDirectory.path) {
                try atomicWriteSecretFile(content: payloadJSON, to: cliUnifiedTokenFile)
                try atomicWriteSecretFile(content: "", to: cliUnifiedSessionFile)
            }
        } else {
            // 2. Write macOS Keychain legacy personal slot (strictly WITHOUT -A or -T).
            try writeMacOSKeychain(payloadJSON: payloadJSON, accountName: keychainAccount)

            // 3. Write Desktop standalone token file & remove unified session markers.
            try atomicWriteSecretFile(content: payloadJSON, to: desktopTokenFile)
            try? fm.removeItem(at: desktopUnifiedSessionFile)
            try? fm.removeItem(at: desktopUnifiedFileFlag)

            // 4. Write CLI token file & remove CLI unified session marker.
            if target == .cli || fm.fileExists(atPath: cliDirectory.path) {
                try atomicWriteSecretFile(content: payloadJSON, to: cliTokenFile)
                try? fm.removeItem(at: cliUnifiedSessionFile)
            }
        }

        // 5. Restart previously stopped Antigravity hubs if any were running.
        if !stoppedHubs.isEmpty {
            restartAntigravityHubs(stoppedHubs)
        }
    }

    /// Detect the currently active email from local token files (NEVER calls `security find-generic-password -w`,
    /// which blocks on macOS Keychain ACL prompts when the item was created by another app).
    public static func detectCurrentActiveEmail() -> String? {
        let fm = FileManager.default
        let isUnifiedActive = fm.fileExists(atPath: desktopUnifiedSessionFile.path)
            || fm.fileExists(atPath: desktopUnifiedFileFlag.path)
            || fm.fileExists(atPath: cliUnifiedSessionFile.path)

        let candidates: [URL] = isUnifiedActive
            ? [desktopUnifiedTokenFile, cliUnifiedTokenFile, desktopTokenFile, cliTokenFile]
            : [desktopTokenFile, cliTokenFile, desktopUnifiedTokenFile, cliUnifiedTokenFile]

        for file in candidates {
            if let data = try? Data(contentsOf: file),
               let email = extractEmailFromCredentialJSON(data) {
                return email
            }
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

    private static func writeMacOSKeychain(payloadJSON: String, accountName: String = keychainAccount) throws {
        let encoded = Data(payloadJSON.utf8).base64EncodedString()
        let value = goKeyringPrefix + encoded

        // IMPORTANT: Do NOT pass -A or -T; doing so triggers macOS Keychain authorization dialogs on every switch.
        let result = try ProcessRunner.run(
            executable: "/usr/bin/security",
            arguments: [
                "add-generic-password",
                "-U",
                "-s", keychainService,
                "-a", accountName,
                "-w", value
            ],
            timeoutSeconds: 15.0
        )
        if result.timedOut {
            throw CredentialError.keychainWriteFailed("写入 macOS 钥匙串超时（15s），请确认系统未弹出钥匙串授权阻塞框")
        }
        if result.exitCode != 0 {
            let errStr = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CredentialError.keychainWriteFailed(errStr.isEmpty ? "exit \(result.exitCode)" : errStr)
        }
    }

    public static func readMacOSKeychain() -> String? {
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
        let myUid = geteuid()
        guard let result = try? ProcessRunner.run(
            executable: "/bin/ps",
            arguments: ["-axww", "-o", "uid=,pid=,command="],
            timeoutSeconds: 5.0
        ), !result.timedOut else {
            return []
        }

        let output = result.stdoutString
        var hubs: [RunningHub] = []

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, whereSeparator: { $0.isWhitespace })
            guard parts.count == 3,
                  let uid = UInt32(parts[0]), uid == myUid,
                  let pid = Int32(parts[1]) else { continue }
            let command = String(parts[2])
            let lower = command.lowercased()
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
            let deadline = Date().addingTimeInterval(3.0)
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
