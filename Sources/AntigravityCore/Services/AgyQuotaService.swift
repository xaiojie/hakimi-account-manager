import Foundation

public struct AgyQuotaResult: Sendable {
    public let quota: QuotaSnapshot
    public let renewedToken: TokenInfo?
}

public enum AgyQuotaError: LocalizedError {
    case cliNotFound
    case authRequired(String)
    case invalidGrant(String)
    case regionIneligible(String)
    case identityMismatch
    case timeout
    case unsupportedResponse(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .cliNotFound:
            return "未找到 Antigravity CLI (agy)，请在设置中配置 agy 路径"
        case .authRequired(let detail):
            return "需要重新授权 (\(detail))"
        case .invalidGrant(let detail):
            return "授权已失效 (invalid_grant)，请点击「重新授权」(\(detail))"
        case .regionIneligible(let detail):
            return "当前出口地区不支持 Antigravity：\(detail)"
        case .identityMismatch:
            return "CLI 登录身份校验不匹配（可能读取了错误账号），已丢弃本次配额结果"
        case .timeout:
            return "查询配额超时（请检查该账号的代理节点是否连通）"
        case .unsupportedResponse(let detail):
            return "配额响应格式无法解析：\(detail)"
        case .failed(let detail):
            return "查询配额失败：\(detail)"
        }
    }
}

/// Runs `agy usage --json` and `agy -p /credits --output-format json --print-timeout 10s`
/// inside an isolated temporary HOME directory so each account is queried cleanly with its own proxy.
public enum AgyQuotaService {
    private static let regionRejectionSnippet =
        "your current account is not eligible for antigravity, because it is not currently available in your location"

    public static func fetchQuota(
        for account: AntigravityAccount,
        cliPath: String,
        proxy: ResolvedProxy
    ) async throws -> AgyQuotaResult {
        let resolvedBinary = cliPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (AntigravityLauncherService.detectCLIPath() ?? "")
            : cliPath.trimmingCharacters(in: .whitespacesAndNewlines)

        guard AntigravityLauncherService.isValidCLIPath(resolvedBinary) else {
            throw AgyQuotaError.cliNotFound
        }

        if account.token.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AgyQuotaError.authRequired("缺少 refresh_token")
        }

        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let tempHome = fm.temporaryDirectory
                .appendingPathComponent("agylite-quota-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tempHome, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempHome.path)
            defer {
                try? fm.removeItem(at: tempHome)
            }

            let cliProfileDir = tempHome
                .appendingPathComponent(".gemini", isDirectory: true)
                .appendingPathComponent("antigravity-cli", isDirectory: true)
            let tokenFile = try AntigravityCredentialService.writeIsolatedCLIProfile(
                for: account,
                into: cliProfileDir
            )

            let usageOutput = try runAgyCommand(
                binary: resolvedBinary,
                args: ["usage", "--json"],
                tempHome: tempHome,
                proxy: proxy,
                timeoutSeconds: 30
            )

            var snapshot = try parseUsageOutput(
                stdout: usageOutput.stdout,
                stderr: usageOutput.stderr,
                success: usageOutput.exitCode == 0
            )
            snapshot.subscriptionTier = account.effectiveTier

            // Verify cli.log identity if present to prevent cross-account leakage
            let cliLogPath = cliProfileDir.appendingPathComponent("cli.log")
            if let logText = try? String(contentsOf: cliLogPath, encoding: .utf8), !logText.isEmpty {
                try verifyCLILogIdentity(logText: logText, expectedEmail: account.email)
            }

            let renewedToken = readRenewedToken(from: tokenFile, stored: account.token)

            // Best-effort credits fetch (do not fail entire refresh if credits unavailable)
            if let creditsOutput = try? runAgyCommand(
                binary: resolvedBinary,
                args: ["-p", "/credits", "--output-format", "json", "--print-timeout", "10s"],
                tempHome: tempHome,
                proxy: proxy,
                timeoutSeconds: 14
            ), creditsOutput.exitCode == 0 {
                if let credits = try? parseCreditsOutput(stdout: creditsOutput.stdout) {
                    snapshot.creditsRemaining = credits
                }
            }

            return AgyQuotaResult(quota: snapshot, renewedToken: renewedToken)
        }.value
    }

    /// Renews a Unified OAuth token via isolated `agy usage --json` (since unified PKCE tokens
    /// cannot be refreshed through the legacy `client_secret` OAuth endpoint).
    public static func renewUnifiedToken(
        for account: AntigravityAccount,
        cliPath: String,
        proxy: ResolvedProxy
    ) async throws -> TokenInfo {
        let resolvedBinary = cliPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (AntigravityLauncherService.detectCLIPath() ?? "")
            : cliPath.trimmingCharacters(in: .whitespacesAndNewlines)

        guard AntigravityLauncherService.isValidCLIPath(resolvedBinary) else {
            throw AgyQuotaError.cliNotFound
        }
        guard !account.token.refreshToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgyQuotaError.authRequired("缺少 refresh_token")
        }

        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let tempHome = fm.temporaryDirectory
                .appendingPathComponent("agylite-renew-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tempHome, withIntermediateDirectories: true)
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempHome.path)
            defer { try? fm.removeItem(at: tempHome) }

            let cliProfileDir = tempHome
                .appendingPathComponent(".gemini", isDirectory: true)
                .appendingPathComponent("antigravity-cli", isDirectory: true)
            let tokenFile = try AntigravityCredentialService.writeIsolatedCLIProfile(
                for: account,
                into: cliProfileDir
            )

            let output = try runAgyCommand(
                binary: resolvedBinary,
                args: ["usage", "--json"],
                tempHome: tempHome,
                proxy: proxy,
                timeoutSeconds: 25
            )

            if let renewed = readRenewedToken(from: tokenFile, stored: account.token) {
                return renewed
            }

            let combined = (String(data: output.stderr, encoding: .utf8) ?? "")
                + "\n"
                + (String(data: output.stdout, encoding: .utf8) ?? "")
            let lower = combined.lowercased()
            if lower.contains("invalid_grant") {
                throw AgyQuotaError.invalidGrant("统一授权令牌已失效")
            }
            if output.exitCode == 0 && !account.token.accessToken.isEmpty {
                var fallback = account.token
                let now = Int64(Date().timeIntervalSince1970)
                if fallback.expiryTimestamp <= now {
                    fallback.expiryTimestamp = now + 1800
                }
                return fallback
            }
            let detail = extractSafeErrorLine(stdout: output.stdout, stderr: output.stderr)
            throw AgyQuotaError.failed("通过 agy 续期统一授权失败：\(detail)")
        }.value
    }

    // MARK: - Parsers (Public for Unit Tests)

    public static func parseUsageOutput(stdout: Data, stderr: Data, success: Bool) throws -> QuotaSnapshot {
        let decoded = try? JSONDecoder().decode(AgyUsageEnvelope.self, from: stdout)
        if !success || decoded?.status != "SUCCESS" {
            let combined = ((decoded?.error ?? "") + "\n" + (String(data: stderr, encoding: .utf8) ?? "")).lowercased()
            let detail = extractSafeErrorLine(stdout: stdout, stderr: stderr)
            if combined.contains("invalid_grant") {
                throw AgyQuotaError.invalidGrant(detail)
            }
            if combined.contains(regionRejectionSnippet) {
                throw AgyQuotaError.regionIneligible(detail)
            }
            if combined.contains("authentication required")
                || combined.contains("not authenticated")
                || combined.contains("you are not logged into antigravity") {
                throw AgyQuotaError.authRequired(detail)
            }
            if success {
                throw AgyQuotaError.unsupportedResponse(detail)
            }
            throw AgyQuotaError.failed(detail)
        }

        guard let command = decoded?.command,
              command.name.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "usage",
              let rawGroups = command.data?.groups else {
            throw AgyQuotaError.unsupportedResponse("缺少 command.data.groups")
        }

        let groups: [QuotaGroup] = rawGroups.compactMap { rawGroup in
            let buckets: [QuotaBucket] = (rawGroup.buckets ?? []).compactMap { bucket in
                guard bucket.disabled != true,
                      let id = bucket.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
                      let fraction = bucket.remaining_fraction,
                      (0.0...1.0).contains(fraction) else {
                    return nil
                }
                let pct = Int((fraction * 100.0).rounded())
                let window = bucket.window ?? "5h"
                let displayName = bucket.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? bucket.name!
                    : "\(rawGroup.name ?? "Quota") \(window)"
                return QuotaBucket(
                    id: id,
                    displayName: displayName,
                    window: window,
                    percentage: pct,
                    remainingFraction: fraction,
                    resetTime: bucket.reset_time,
                    isExhausted: fraction <= 0.0001
                )
            }
            guard !buckets.isEmpty else { return nil }
            return QuotaGroup(
                name: rawGroup.name ?? "Quota",
                description: rawGroup.description,
                buckets: buckets
            )
        }

        guard !groups.isEmpty else {
            throw AgyQuotaError.unsupportedResponse("配额列表为空")
        }

        return QuotaSnapshot(
            groups: groups,
            creditsRemaining: nil,
            subscriptionTier: nil,
            lastUpdated: Int64(Date().timeIntervalSince1970),
            isForbidden: false
        )
    }

    public static func parseCreditsOutput(stdout: Data) throws -> Int {
        let envelope = try JSONDecoder().decode(AgyCreditsEnvelope.self, from: stdout)
        guard envelope.status == "SUCCESS",
              let command = envelope.command,
              command.name.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "credits",
              let credits = command.data?.remaining_credits else {
            throw AgyQuotaError.unsupportedResponse("无效的 credits 响应")
        }
        return credits
    }

    public static func verifyCLILogIdentity(logText: String, expectedEmail: String) throws {
        let lines = logText.components(separatedBy: .newlines)
        let usesFileStorage = lines.contains {
            $0.contains("composite_token_storage.go:") && $0.contains("Using file-based token storage")
        }
        var foundEmail: String?
        for line in lines.reversed() {
            guard line.contains("server_oauth.go:"),
                  let range = line.range(of: "applyAuthResult: email=") else { continue }
            let tail = String(line[range.upperBound...])
            let token = tail.split(whereSeparator: { $0.isWhitespace }).first
                .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\",;")) }
            if let token, token.contains("@") {
                foundEmail = token
                break
            }
        }
        if let foundEmail {
            if !usesFileStorage || foundEmail.caseInsensitiveCompare(expectedEmail.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame {
                throw AgyQuotaError.identityMismatch
            }
        }
    }

    // MARK: - Subprocess Execution

    private struct ProcessOutput {
        let exitCode: Int32
        let stdout: Data
        let stderr: Data
    }

    private static func runAgyCommand(
        binary: String,
        args: [String],
        tempHome: URL,
        proxy: ResolvedProxy,
        timeoutSeconds: Double
    ) throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        process.currentDirectoryURL = tempHome

        var env = ProcessInfo.processInfo.environment
        for key in [
            "GEMINI_API_KEY",
            "GOOGLE_API_KEY",
            "GOOGLE_APPLICATION_CREDENTIALS",
            "AGY_ADC_AUTH",
            "GOOGLE_GEMINI_BASE_URL",
            "CLOUD_CODE_URL"
        ] {
            env.removeValue(forKey: key)
        }
        env["HOME"] = tempHome.path
        env["USERPROFILE"] = tempHome.path
        env["TMPDIR"] = tempHome.path
        env["TMP"] = tempHome.path
        env["TEMP"] = tempHome.path
        env["GEMINI_HOME"] = tempHome.appendingPathComponent(".gemini").path
        env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
        env["AGY_CLI_NONINTERACTIVE_HEADLESS"] = "1"
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"

        for (k, v) in ProxyResolver.environmentPairs(for: proxy) {
            env[k] = v
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutBox = DataBox()
        let stderrBox = DataBox()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            stdoutBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            stderrBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        try process.run()

        let semaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            semaphore.signal()
        }

        let waitResult = semaphore.wait(timeout: .now() + timeoutSeconds)
        if waitResult == .timedOut {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.2)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            throw AgyQuotaError.timeout
        }

        group.wait()
        return ProcessOutput(exitCode: process.terminationStatus, stdout: stdoutBox.data, stderr: stderrBox.data)
    }

    private static func readRenewedToken(from tokenFile: URL, stored: TokenInfo) -> TokenInfo? {
        guard let data = try? Data(contentsOf: tokenFile),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokenObj = json["token"] as? [String: Any],
              let access = (tokenObj["access_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let refresh = (tokenObj["refresh_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let expiryStr = tokenObj["expiry"] as? String,
              let expiryDate = ISO8601DateParser.parse(expiryStr),
              !access.isEmpty, !refresh.isEmpty else {
            return nil
        }

        let expiryTs = Int64(expiryDate.timeIntervalSince1970)
        let now = Int64(Date().timeIntervalSince1970)
        guard expiryTs > now else { return nil }

        var renewed = stored
        renewed.accessToken = access
        renewed.refreshToken = refresh
        renewed.expiryTimestamp = expiryTs
        renewed.expiresIn = expiryTs - now
        if let idToken = json["id_token"] as? String, !idToken.isEmpty {
            renewed.idToken = idToken
        }
        if (json["unified"] as? Bool) == true || tokenFile.lastPathComponent == "antigravity-oauth-token-unified" {
            renewed.oauthClientKey = TokenInfo.unifiedOAuthClientKey
            if renewed.grantedScopes?.isEmpty ?? true {
                renewed.grantedScopes = TokenInfo.flexibleAPIScope
            }
        }

        return renewed != stored ? renewed : nil
    }

    private static func extractSafeErrorLine(stdout: Data, stderr: Data) -> String {
        let stderrText = String(data: stderr, encoding: .utf8) ?? ""
        let lines = stderrText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if let regionLine = lines.reversed().first(where: { $0.lowercased().contains(regionRejectionSnippet) }) {
            return String(regionLine.prefix(280))
        }
        if let errLine = lines.reversed().first(where: { $0.hasPrefix("Error:") || $0.hasPrefix("AGY_ERROR:") }) {
            return String(errLine.prefix(280))
        }
        if let first = lines.last {
            return String(first.prefix(280))
        }
        if let outText = String(data: stdout, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !outText.isEmpty {
            return String(outText.prefix(280))
        }
        return "未知错误"
    }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

private struct AgyUsageEnvelope: Decodable {
    let status: String?
    let error: String?
    let command: AgyUsageCommand?
}

private struct AgyUsageCommand: Decodable {
    let name: String
    let data: AgyUsageData?
}

private struct AgyUsageData: Decodable {
    let groups: [AgyUsageGroup]?
}

private struct AgyUsageGroup: Decodable {
    let name: String?
    let description: String?
    let buckets: [AgyUsageBucket]?
}

private struct AgyUsageBucket: Decodable {
    let id: String?
    let name: String?
    let window: String?
    let remaining_fraction: Double?
    let reset_time: String?
    let disabled: Bool?
}

private struct AgyCreditsEnvelope: Decodable {
    let status: String?
    let command: AgyCreditsCommand?
}

private struct AgyCreditsCommand: Decodable {
    let name: String
    let data: AgyCreditsData?
}

private struct AgyCreditsData: Decodable {
    let remaining_credits: Int?
}
