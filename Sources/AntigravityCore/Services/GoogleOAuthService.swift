import Darwin
import Foundation
import Network

public enum OAuthFlowMode: String, Sendable, Equatable {
    case unifiedCLI
    case legacyLoopback
}

public struct OAuthSessionInfo: Sendable {
    public let authURL: URL
    public let redirectURI: String
    public let state: String
    public let expectedEmail: String?
    public let mode: OAuthFlowMode

    public init(
        authURL: URL,
        redirectURI: String,
        state: String,
        expectedEmail: String?,
        mode: OAuthFlowMode = .unifiedCLI
    ) {
        self.authURL = authURL
        self.redirectURI = redirectURI
        self.state = state
        self.expectedEmail = expectedEmail
        self.mode = mode
    }
}

public struct OAuthResult: Sendable {
    public let email: String
    public let name: String?
    public let picture: String?
    public let token: TokenInfo
}

public enum OAuthError: LocalizedError {
    case listenerFailed(String)
    case cliUnavailable(String)
    case cancelled
    case timeout
    case stateMismatch
    case invalidCallback(String)
    case tokenExchangeFailed(String)
    case missingRefreshToken
    case userInfoFailed(String)
    case accountMismatch(expected: String, actual: String)

    public var errorDescription: String? {
        switch self {
        case .listenerFailed(let msg): return "启动本地 OAuth 回调服务失败: \(msg)"
        case .cliUnavailable(let msg): return msg
        case .cancelled: return "已取消 OAuth 授权"
        case .timeout: return "OAuth 授权等待超时，请重试"
        case .stateMismatch: return "OAuth state 校验不匹配，请使用本次生成的授权链接"
        case .invalidCallback(let msg): return "无效的回调链接或授权码: \(msg)"
        case .tokenExchangeFailed(let msg): return "换取 Google OAuth 令牌失败: \(msg)"
        case .missingRefreshToken: return "Google 未返回 refresh_token，请重试并在授权页点击同意"
        case .userInfoFailed(let msg): return "获取 Google 账号信息失败: \(msg)"
        case .accountMismatch(let expected, let actual):
            return "账号不匹配：当前重新授权目标为 \(expected)，但登录了 \(actual)，已拒绝覆盖"
        }
    }
}

private final class UnifiedCLISessionHandle: @unchecked Sendable {
    let process: Process
    let stdinPipe: Pipe
    let stdoutBox: ThreadSafeDataBuffer
    let stderrBox: ThreadSafeDataBuffer
    let tempHome: URL
    let cliBinary: String
    let expectedEmail: String?
    let proxy: ResolvedProxy

    init(
        process: Process,
        stdinPipe: Pipe,
        stdoutBox: ThreadSafeDataBuffer,
        stderrBox: ThreadSafeDataBuffer,
        tempHome: URL,
        cliBinary: String,
        expectedEmail: String?,
        proxy: ResolvedProxy
    ) {
        self.process = process
        self.stdinPipe = stdinPipe
        self.stdoutBox = stdoutBox
        self.stderrBox = stderrBox
        self.tempHome = tempHome
        self.cliBinary = cliBinary
        self.expectedEmail = expectedEmail
        self.proxy = proxy
    }

    func abort() {
        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning {
            process.terminate()
            let pid = process.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.3) {
                if kill(pid, 0) == 0 {
                    kill(pid, SIGKILL)
                }
            }
        }
        try? FileManager.default.removeItem(at: tempHome)
    }
}

public final class GoogleOAuthService: @unchecked Sendable {
    public static let clientId = "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com"
    public static let clientSecret = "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"
    public static let authEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let tokenEndpoint = "https://oauth2.googleapis.com/token"
    public static let userInfoEndpoint = "https://www.googleapis.com/oauth2/v2/userinfo"
    public static let userAgent = "vscode/1.X.X (Antigravity/4.3.0)"
    public static let scopes = [
        "openid",
        "https://www.googleapis.com/auth/cloud-platform",
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/userinfo.profile",
        "https://www.googleapis.com/auth/cclog",
        "https://www.googleapis.com/auth/experimentsandconfigs",
        "https://www.googleapis.com/auth/aicode"
    ].joined(separator: " ")

    private var activeListener: NWListener?
    private var activeContinuation: CheckedContinuation<(code: String, state: String?), Error>?
    private var activeUnifiedSession: UnifiedCLISessionHandle?
    private let lock = NSLock()

    public init() {}

    // MARK: - Unified OAuth via Official `agy login --no-browser` (Fixes Google 400 firstparty/nativeapp)

    /// Starts an isolated `agy login --no-browser` session and returns the official Google Unified OAuth URL.
    /// The child process stays alive waiting on stdin for the pasted authorization code (or callback URL).
    public func startUnifiedCLISession(
        cliPath: String,
        expectedEmail: String? = nil,
        proxy: ResolvedProxy = .followSystem
    ) async throws -> OAuthSessionInfo {
        cancelActiveSession()

        let resolvedBinary = cliPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (AntigravityLauncherService.detectCLIPath() ?? "")
            : cliPath.trimmingCharacters(in: .whitespacesAndNewlines)

        guard AntigravityLauncherService.isValidCLIPath(resolvedBinary) else {
            throw OAuthError.cliUnavailable(
                "未找到官方 Antigravity CLI (agy)。Google 已升级统一授权流程，请先安装或更新 agy (v1.5.28+) 并在「设置」中配置路径。"
            )
        }

        let trimmedExpected = expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines)

        return try await Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { throw OAuthError.cancelled }
            return try self.startUnifiedCLISessionSync(
                resolvedBinary: resolvedBinary,
                trimmedExpected: trimmedExpected,
                proxy: proxy
            )
        }.value
    }

    private func startUnifiedCLISessionSync(
        resolvedBinary: String,
        trimmedExpected: String?,
        proxy: ResolvedProxy
    ) throws -> OAuthSessionInfo {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory
            .appendingPathComponent("agylite-login-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempHome, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempHome.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: resolvedBinary)
        process.arguments = ["login", "--no-browser"]
        process.currentDirectoryURL = tempHome
        process.environment = Self.buildIsolatedAgyEnv(tempHome: tempHome, proxy: proxy)

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let stdoutBox = ThreadSafeDataBuffer()
        let stderrBox = ThreadSafeDataBuffer()
        let urlSemaphore = DispatchSemaphore(value: 0)
        let urlFound = OnceFlag()
        let extractedURLBox = ThreadSafeValueBox<URL?>(nil)

        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                let text = stdoutBox.stringValue()
                if let url = Self.extractCompleteAuthURL(from: text, reachedEOF: true), urlFound.tryConsume() {
                    extractedURLBox.set(url)
                    urlSemaphore.signal()
                } else if urlFound.tryConsume() {
                    urlSemaphore.signal()
                }
                return
            }
            stdoutBox.append(chunk)
            let text = stdoutBox.stringValue()
            if let url = Self.extractCompleteAuthURL(from: text, reachedEOF: false), urlFound.tryConsume() {
                extractedURLBox.set(url)
                urlSemaphore.signal()
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            stderrBox.append(chunk)
            let text = stderrBox.stringValue()
            if let url = Self.extractCompleteAuthURL(from: text, reachedEOF: false), urlFound.tryConsume() {
                extractedURLBox.set(url)
                urlSemaphore.signal()
            }
        }

        do {
            try process.run()
        } catch {
            try? fm.removeItem(at: tempHome)
            throw OAuthError.cliUnavailable("启动 agy login 失败：\(error.localizedDescription)")
        }

        let waitResult = urlSemaphore.wait(timeout: .now() + 15.0)
        let parsedURL = extractedURLBox.get()
            ?? Self.extractCompleteAuthURL(from: stdoutBox.stringValue() + "\n" + stderrBox.stringValue(), reachedEOF: true)

        guard waitResult != .timedOut, let authURL = parsedURL else {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
            let errDetail = (stderrBox.stringValue() + "\n" + stdoutBox.stringValue())
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try? fm.removeItem(at: tempHome)
            if waitResult == .timedOut {
                throw OAuthError.timeout
            }
            throw OAuthError.cliUnavailable(
                errDetail.isEmpty
                    ? "未能从 agy login 获取授权链接，请确认 agy 版本 ≥ 1.5.28"
                    : "未能从 agy login 获取授权链接：\(String(errDetail.prefix(240)))"
            )
        }

        let handle = UnifiedCLISessionHandle(
            process: process,
            stdinPipe: stdinPipe,
            stdoutBox: stdoutBox,
            stderrBox: stderrBox,
            tempHome: tempHome,
            cliBinary: resolvedBinary,
            expectedEmail: (trimmedExpected?.isEmpty == false) ? trimmedExpected : nil,
            proxy: proxy
        )
        self.setActiveUnifiedSession(handle)

        let comps = URLComponents(url: authURL, resolvingAgainstBaseURL: false)
        let state = comps?.queryItems?.first(where: { $0.name == "state" })?.value ?? ""
        let redirectURI = comps?.queryItems?.first(where: { $0.name == "redirect_uri" })?.value
            ?? "https://antigravity.google/oauth-callback"

        return OAuthSessionInfo(
            authURL: authURL,
            redirectURI: redirectURI,
            state: state,
            expectedEmail: (trimmedExpected?.isEmpty == false) ? trimmedExpected : nil,
            mode: .unifiedCLI
        )
    }

    /// Submits the browser-displayed authorization code (or full callback URL) to the running `agy login --no-browser` process.
    public func completeUnifiedCLISession(input: String) async throws -> OAuthResult {
        let sanitized = try Self.sanitizeUnifiedLoginInput(input)
        guard let handle = takeActiveUnifiedSession() else {
            throw OAuthError.cancelled
        }

        return try await Task.detached(priority: .userInitiated) {
            try Self.completeUnifiedCLISessionSync(handle: handle, sanitized: sanitized)
        }.value
    }

    private static func completeUnifiedCLISessionSync(
        handle: UnifiedCLISessionHandle,
        sanitized: String
    ) throws -> OAuthResult {
        defer {
            try? FileManager.default.removeItem(at: handle.tempHome)
        }

        let payload = Data("\(sanitized)\n".utf8)
        do {
            try handle.stdinPipe.fileHandleForWriting.write(contentsOf: payload)
            try handle.stdinPipe.fileHandleForWriting.close()
        } catch {
            handle.abort()
            throw OAuthError.tokenExchangeFailed("向 agy 提交授权码失败：\(error.localizedDescription)")
        }

        let exitSemaphore = DispatchSemaphore(value: 0)
        handle.process.terminationHandler = { _ in
            exitSemaphore.signal()
        }
        if !handle.process.isRunning {
            exitSemaphore.signal()
        }

        let waitResult = exitSemaphore.wait(timeout: .now() + 45.0)
        if waitResult == .timedOut {
            handle.abort()
            throw OAuthError.timeout
        }

        // Brief drain so readabilityHandlers capture trailing output
        Thread.sleep(forTimeInterval: 0.1)
        let stdoutText = handle.stdoutBox.stringValue()
        let stderrText = handle.stderrBox.stringValue()

        guard handle.process.terminationStatus == 0 else {
            throw Self.mapUnifiedLoginFailure(stdout: stdoutText, stderr: stderrText)
        }

        let profileDir = handle.tempHome
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("antigravity-cli", isDirectory: true)
        let unifiedFile = profileDir.appendingPathComponent("antigravity-oauth-token-unified")
        let legacyFile = profileDir.appendingPathComponent("antigravity-oauth-token")

        let fm = FileManager.default
        let tokenURL: URL
        let isUnifiedFile: Bool
        if fm.fileExists(atPath: unifiedFile.path) {
            tokenURL = unifiedFile
            isUnifiedFile = true
        } else if fm.fileExists(atPath: legacyFile.path) {
            tokenURL = legacyFile
            isUnifiedFile = false
        } else {
            throw OAuthError.tokenExchangeFailed("agy 登录完成但未生成凭据文件")
        }

        let rawData = try Data(contentsOf: tokenURL)
        var (token, parsedEmail) = try Self.parseCLITokenFileJSON(rawData, fromUnifiedFile: isUnifiedFile)
        if token.accessToken.isEmpty {
            throw OAuthError.tokenExchangeFailed("agy 生成的凭据缺少 access_token")
        }

        // Authoritatively verify signed-in email via `agy login --status` in the same isolated HOME
        let statusEmail = try? Self.fetchUnifiedLoginStatusEmail(
            cliBinary: handle.cliBinary,
            tempHome: handle.tempHome,
            proxy: handle.proxy
        )
        let resolvedEmail: String
        if let statusEmail, !statusEmail.isEmpty {
            if let parsedEmail, !parsedEmail.isEmpty,
               parsedEmail.caseInsensitiveCompare(statusEmail) != .orderedSame {
                throw OAuthError.accountMismatch(expected: parsedEmail, actual: statusEmail)
            }
            resolvedEmail = statusEmail
        } else if let parsedEmail, !parsedEmail.isEmpty {
            resolvedEmail = parsedEmail
        } else {
            throw OAuthError.userInfoFailed("未能确认登录邮箱，请重试")
        }

        try Self.verifyExpectedEmail(expected: handle.expectedEmail, actual: resolvedEmail)

        if token.isUnifiedOAuth {
            token.oauthClientKey = TokenInfo.unifiedOAuthClientKey
            if token.grantedScopes?.isEmpty ?? true {
                token.grantedScopes = TokenInfo.flexibleAPIScope
            }
        }

        let picture = GoogleAvatarService.extractPictureFromJWT(token.idToken)
        let name = Self.extractNameFromJWT(token.idToken)
        return OAuthResult(email: resolvedEmail, name: name, picture: picture, token: token)
    }

    // MARK: - Unified OAuth Parsers (Public for Unit Tests)

    public static func extractCompleteAuthURL(from output: String, reachedEOF: Bool) -> URL? {
        if !reachedEOF {
            guard let lastWhitespace = output.lastIndex(where: { $0.isWhitespace }) else {
                return nil
            }
            return extractAuthURL(from: String(output[..<lastWhitespace]))
        }
        return extractAuthURL(from: output)
    }

    public static func extractAuthURL(from output: String) -> URL? {
        let trimChars = CharacterSet(charactersIn: "\"'<>()[],")
        for token in output.split(whereSeparator: { $0.isWhitespace }) {
            let cleaned = String(token).trimmingCharacters(in: trimChars)
            guard cleaned.hasPrefix("https://accounts.google.com/o/oauth2/auth")
                || cleaned.hasPrefix("https://accounts.google.com/o/oauth2/v2/auth"),
                let url = URL(string: cleaned),
                url.scheme?.lowercased() == "https",
                url.host?.lowercased() == "accounts.google.com" else {
                continue
            }
            return url
        }
        return nil
    }

    public static func sanitizeUnifiedLoginInput(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw OAuthError.invalidCallback("请输入浏览器显示的授权码或完整回调链接")
        }
        if trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
            throw OAuthError.invalidCallback("授权码包含非法控制字符，请重新复制")
        }
        return trimmed
    }

    public static func parseStatusEmail(from stdout: String) -> String? {
        let matches = stdout
            .components(separatedBy: .newlines)
            .compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.hasPrefix("Signed in as ") else { return nil }
                let rest = String(trimmed.dropFirst("Signed in as ".count))
                let mail = (rest.components(separatedBy: " (").first ?? rest)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let parts = mail.split(separator: "@", omittingEmptySubsequences: false)
                guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty,
                      !mail.contains(where: { $0.isWhitespace }) else {
                    return nil
                }
                return mail
            }
        guard matches.count == 1 else { return nil }
        return matches[0]
    }

    public static func parseCLITokenFileJSON(
        _ data: Data,
        fromUnifiedFile: Bool
    ) throws -> (token: TokenInfo, email: String?) {
        guard let payload = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokenObj = payload["token"] as? [String: Any] else {
            throw OAuthError.tokenExchangeFailed("agy 凭据 JSON 缺少 token 字段")
        }

        let accessToken = (tokenObj["access_token"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let refreshToken = (tokenObj["refresh_token"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !refreshToken.isEmpty else {
            throw OAuthError.missingRefreshToken
        }

        let now = Int64(Date().timeIntervalSince1970)
        let expiryTimestamp: Int64
        if let expiryStr = tokenObj["expiry"] as? String,
           let parsedDate = ISO8601DateParser.parse(expiryStr) {
            expiryTimestamp = Int64(parsedDate.timeIntervalSince1970)
        } else {
            let expiresIn = (tokenObj["expires_in"] as? NSNumber)?.int64Value ?? 3600
            expiryTimestamp = now + expiresIn
        }
        let expiresIn = max(0, expiryTimestamp - now)
        let tokenType = (tokenObj["token_type"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "Bearer"
        let idToken = (payload["id_token"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

        let email = idToken.flatMap(Self.extractVerifiedEmailFromJWT)
            ?? (payload["id_token_email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty

        let rawScope = (tokenObj["scope"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let isUnified = fromUnifiedFile
            || (payload["unified"] as? Bool) == true
            || (idToken.flatMap(TokenInfo.extractClientIdFromJWT) == TokenInfo.unifiedCloudClientId)
            || (rawScope?.lowercased().contains(TokenInfo.flexibleAPIScope) == true)

        let grantedScopes = rawScope ?? (isUnified ? TokenInfo.flexibleAPIScope : nil)
        let clientKey = isUnified ? TokenInfo.unifiedOAuthClientKey : nil

        let token = TokenInfo(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresIn: expiresIn,
            expiryTimestamp: expiryTimestamp,
            tokenType: tokenType,
            idToken: idToken,
            grantedScopes: grantedScopes,
            projectId: nil,
            oauthClientKey: clientKey
        )
        return (token, email)
    }

    private static func fetchUnifiedLoginStatusEmail(
        cliBinary: String,
        tempHome: URL,
        proxy: ResolvedProxy
    ) throws -> String? {
        let env = buildIsolatedAgyEnv(tempHome: tempHome, proxy: proxy)
        let result = try ProcessRunner.run(
            executable: cliBinary,
            arguments: ["login", "--status"],
            environment: env,
            currentDirectory: tempHome,
            timeoutSeconds: 15.0
        )
        guard !result.timedOut, result.exitCode == 0 else { return nil }
        return parseStatusEmail(from: result.stdoutString)
    }

    private static func buildIsolatedAgyEnv(tempHome: URL, proxy: ResolvedProxy) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in [
            "GEMINI_API_KEY",
            "GOOGLE_API_KEY",
            "GOOGLE_APPLICATION_CREDENTIALS",
            "AGY_ADC_AUTH",
            "GOOGLE_GEMINI_BASE_URL",
            "CLOUD_CODE_URL",
            "http_proxy", "https_proxy", "all_proxy", "no_proxy",
            "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY"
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
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        env["NO_BROWSER"] = "1"

        for (k, v) in ProxyResolver.environmentPairs(for: proxy) {
            env[k] = v
        }
        return env
    }

    private static func mapUnifiedLoginFailure(stdout: String, stderr: String) -> OAuthError {
        let lower = (stderr + "\n" + stdout).lowercased()
        if lower.contains("invalid_grant") || lower.contains("invalid authorization code") {
            return .invalidCallback("授权码无效或已过期，请点击「重新生成链接」并重新复制最新授权码")
        }
        if lower.contains("access_denied") {
            return .invalidCallback("授权被拒绝，请在 Google 页面点击允许")
        }
        if lower.contains("dial tcp") || lower.contains("context deadline exceeded") || lower.contains("connection refused") {
            return .tokenExchangeFailed("网络连接 Google 失败，请检查代理开关/节点或系统网络状态")
        }
        return .tokenExchangeFailed("agy 换取令牌失败，请确认授权码完整粘贴且网络正常")
    }

    private static func extractVerifiedEmailFromJWT(_ jwt: String) -> String? {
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
              (json["email_verified"] as? Bool) == true,
              let email = (json["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !email.isEmpty else {
            return nil
        }
        return email
    }

    private static func extractNameFromJWT(_ jwt: String?) -> String? {
        guard let jwt else { return nil }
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
              let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return nil
        }
        return name
    }

    // MARK: - Legacy Loopback OAuth Helpers (Retained for Compatibility & Tests)

    public static func buildAuthURL(
        redirectURI: String,
        state: String,
        loginHint: String? = nil
    ) -> URL {
        var components = URLComponents(string: authEndpoint)!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "include_granted_scopes", value: "true"),
            URLQueryItem(name: "state", value: state)
        ]
        if let hint = loginHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
            items.append(URLQueryItem(name: "login_hint", value: hint))
        }
        components.queryItems = items
        return components.url!
    }

    public func startSession(expectedEmail: String? = nil) async throws -> OAuthSessionInfo {
        cancelActiveSession()

        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        let queue = DispatchQueue(label: "antigravity.oauth.listener")

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let resumed = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let assignedPort = listener.port?.rawValue, resumed.tryConsume() {
                        continuation.resume(returning: assignedPort)
                    }
                case .failed(let error):
                    if resumed.tryConsume() {
                        continuation.resume(throwing: OAuthError.listenerFailed(error.localizedDescription))
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleCallbackConnection(connection)
            }
            listener.start(queue: queue)
        }

        setActiveListener(listener)

        let redirectURI = "http://localhost:\(port)/oauth-callback"
        let state = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let authURL = Self.buildAuthURL(redirectURI: redirectURI, state: state, loginHint: expectedEmail)
        return OAuthSessionInfo(
            authURL: authURL,
            redirectURI: redirectURI,
            state: state,
            expectedEmail: expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines),
            mode: .legacyLoopback
        )
    }

    public func waitForCallback(session: OAuthSessionInfo, proxy: ResolvedProxy) async throws -> OAuthResult {
        let callback: (code: String, state: String?) = try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.activeContinuation = continuation
            lock.unlock()
        }

        if let returnedState = callback.state, !returnedState.isEmpty, returnedState != session.state {
            throw OAuthError.stateMismatch
        }
        return try await completeWithCode(callback.code, session: session, proxy: proxy)
    }

    public func completeManually(input: String, session: OAuthSessionInfo, proxy: ResolvedProxy) async throws -> OAuthResult {
        if session.mode == .unifiedCLI {
            return try await completeUnifiedCLISession(input: input)
        }
        let parsed = try Self.parseManualCallbackInput(input)
        if let returnedState = parsed.state, !returnedState.isEmpty, returnedState != session.state {
            throw OAuthError.stateMismatch
        }
        cancelActiveSession()
        return try await completeWithCode(parsed.code, session: session, proxy: proxy)
    }

    private func setActiveListener(_ listener: NWListener?) {
        lock.lock()
        self.activeListener = listener
        lock.unlock()
    }

    private func setActiveUnifiedSession(_ handle: UnifiedCLISessionHandle?) {
        lock.lock()
        let previous = self.activeUnifiedSession
        self.activeUnifiedSession = handle
        lock.unlock()
        previous?.abort()
    }

    private func takeActiveUnifiedSession() -> UnifiedCLISessionHandle? {
        lock.lock()
        let handle = self.activeUnifiedSession
        self.activeUnifiedSession = nil
        lock.unlock()
        return handle
    }

    public func cancelActiveSession() {
        lock.lock()
        let listener = activeListener
        let cont = activeContinuation
        let unified = activeUnifiedSession
        activeListener = nil
        activeContinuation = nil
        activeUnifiedSession = nil
        lock.unlock()

        listener?.cancel()
        cont?.resume(throwing: OAuthError.cancelled)
        unified?.abort()
    }

    public static func parseManualCallbackInput(_ raw: String) throws -> (code: String, state: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw OAuthError.invalidCallback("输入为空")
        }
        if let url = URL(string: trimmed),
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = components.queryItems {
            if let error = items.first(where: { $0.name == "error" })?.value {
                throw OAuthError.invalidCallback("Google 返回错误: \(error)")
            }
            if let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty {
                let state = items.first(where: { $0.name == "state" })?.value
                return (code, state)
            }
        }
        if !trimmed.contains(" ") && trimmed.count >= 16 {
            return (trimmed, nil)
        }
        throw OAuthError.invalidCallback("未能从链接中解析出 code 参数")
    }

    public static func verifyExpectedEmail(expected: String?, actual: String) throws {
        guard let expected = expected?.trimmingCharacters(in: .whitespacesAndNewlines), !expected.isEmpty else {
            return
        }
        if expected.caseInsensitiveCompare(actual.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame {
            throw OAuthError.accountMismatch(expected: expected, actual: actual)
        }
    }

    // MARK: - Token Exchange & Refresh

    private func completeWithCode(_ code: String, session: OAuthSessionInfo, proxy: ResolvedProxy) async throws -> OAuthResult {
        let tokenResponse = try await exchangeCode(code: code, redirectURI: session.redirectURI, proxy: proxy)
        guard let refreshToken = tokenResponse.refresh_token?.trimmingCharacters(in: .whitespacesAndNewlines),
              !refreshToken.isEmpty else {
            throw OAuthError.missingRefreshToken
        }
        let userInfo = try await fetchUserInfo(accessToken: tokenResponse.access_token, proxy: proxy)
        try Self.verifyExpectedEmail(expected: session.expectedEmail, actual: userInfo.email)

        let token = TokenInfo(
            accessToken: tokenResponse.access_token,
            refreshToken: refreshToken,
            expiresIn: tokenResponse.expires_in ?? 3600,
            tokenType: tokenResponse.token_type ?? "Bearer",
            idToken: tokenResponse.id_token,
            grantedScopes: tokenResponse.scope
        )
        let picture = userInfo.picture?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? GoogleAvatarService.extractPictureFromJWT(tokenResponse.id_token)
        return OAuthResult(email: userInfo.email, name: userInfo.name, picture: picture, token: token)
    }

    public func refreshAccessToken(
        for account: AntigravityAccount,
        cliPath: String = "",
        proxy: ResolvedProxy
    ) async throws -> TokenInfo {
        if account.token.isUnifiedOAuth {
            return try await AgyQuotaService.renewUnifiedToken(
                for: account,
                cliPath: cliPath,
                proxy: proxy
            )
        }

        let bodyParams: [(String, String)] = [
            ("client_id", Self.clientId),
            ("client_secret", Self.clientSecret),
            ("refresh_token", account.token.refreshToken),
            ("grant_type", "refresh_token")
        ]
        let response: GoogleTokenResponse = try await postForm(
            urlString: Self.tokenEndpoint,
            params: bodyParams,
            proxy: proxy
        )
        let expiresIn = response.expires_in ?? 3600
        return TokenInfo(
            accessToken: response.access_token,
            refreshToken: response.refresh_token?.isEmpty == false ? response.refresh_token! : account.token.refreshToken,
            expiresIn: expiresIn,
            expiryTimestamp: Int64(Date().timeIntervalSince1970) + expiresIn,
            tokenType: response.token_type ?? "Bearer",
            idToken: response.id_token ?? account.token.idToken,
            grantedScopes: response.scope ?? account.token.grantedScopes,
            projectId: account.token.projectId,
            oauthClientKey: account.token.oauthClientKey
        )
    }

    private func exchangeCode(code: String, redirectURI: String, proxy: ResolvedProxy) async throws -> GoogleTokenResponse {
        let bodyParams: [(String, String)] = [
            ("client_id", Self.clientId),
            ("client_secret", Self.clientSecret),
            ("code", code),
            ("redirect_uri", redirectURI),
            ("grant_type", "authorization_code")
        ]
        return try await postForm(urlString: Self.tokenEndpoint, params: bodyParams, proxy: proxy)
    }

    public func fetchUserProfile(accessToken: String, proxy: ResolvedProxy) async throws -> (name: String?, picture: String?) {
        let info = try await fetchUserInfo(accessToken: accessToken, proxy: proxy)
        return (info.name, info.picture?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)
    }

    private func fetchUserInfo(accessToken: String, proxy: ResolvedProxy) async throws -> GoogleUserInfo {
        guard let url = URL(string: Self.userInfoEndpoint) else {
            throw OAuthError.userInfoFailed("无效的 UserInfo URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, httpResp) = try await performRequestWithFallback(request, proxy: proxy)
        guard (200...299).contains(httpResp.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? "HTTP \(httpResp.statusCode)"
            throw OAuthError.userInfoFailed(text)
        }
        return try JSONDecoder().decode(GoogleUserInfo.self, from: data)
    }

    private func postForm<T: Decodable>(
        urlString: String,
        params: [(String, String)],
        proxy: ResolvedProxy
    ) async throws -> T {
        guard let url = URL(string: urlString) else {
            throw OAuthError.tokenExchangeFailed("无效的 Token Endpoint")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        var components = URLComponents()
        components.queryItems = params.map { URLQueryItem(name: $0.0, value: $0.1) }
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        let (data, httpResp) = try await performRequestWithFallback(request, proxy: proxy)
        guard (200...299).contains(httpResp.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? "HTTP \(httpResp.statusCode)"
            throw OAuthError.tokenExchangeFailed(text)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func performRequestWithFallback(
        _ request: URLRequest,
        proxy: ResolvedProxy
    ) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await execute(request, proxy: proxy)
        } catch {
            if case .proxyURL = proxy {
                return try await execute(request, proxy: .followSystem)
            }
            throw error
        }
    }

    private func execute(_ request: URLRequest, proxy: ResolvedProxy) async throws -> (Data, HTTPURLResponse) {
        let config = ProxyResolver.makeSessionConfiguration(proxy: proxy, timeout: 25)
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            throw OAuthError.tokenExchangeFailed("非 HTTP 响应")
        }
        return (data, httpResp)
    }

    // MARK: - HTTP Loopback Connection Handler

    private func handleCallbackConnection(_ connection: NWConnection) {
        let queue = DispatchQueue(label: "antigravity.oauth.conn")
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data, let requestText = String(data: data, encoding: .utf8),
                  let firstLine = requestText.components(separatedBy: "\r\n").first else {
                self.sendHTTPResponse(connection: connection, status: "400 Bad Request", html: "<h3>无效请求</h3>")
                return
            }
            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                self.sendHTTPResponse(connection: connection, status: "400 Bad Request", html: "<h3>无效请求</h3>")
                return
            }
            let pathAndQuery = String(parts[1])
            guard pathAndQuery.hasPrefix("/oauth-callback"),
                  let components = URLComponents(string: "http://localhost\(pathAndQuery)") else {
                self.sendHTTPResponse(connection: connection, status: "404 Not Found", html: "<h3>Not Found</h3>")
                return
            }

            let items = components.queryItems ?? []
            if let error = items.first(where: { $0.name == "error" })?.value {
                self.sendHTTPResponse(
                    connection: connection,
                    status: "400 Bad Request",
                    html: Self.htmlPage(title: "授权失败", body: "Google 返回错误：\(error)，你可以关闭此标签页并返回哈基米账号管理助手。")
                )
                self.resumeCallback(.failure(OAuthError.invalidCallback(error)))
                return
            }
            guard let code = items.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
                self.sendHTTPResponse(
                    connection: connection,
                    status: "400 Bad Request",
                    html: Self.htmlPage(title: "缺少授权码", body: "回调参数中未包含 code。")
                )
                return
            }
            let state = items.first(where: { $0.name == "state" })?.value
            self.sendHTTPResponse(
                connection: connection,
                status: "200 OK",
                html: Self.htmlPage(title: "授权成功", body: "已完成 Google OAuth 授权，你可以关闭此标签页并返回哈基米账号管理助手。")
            )
            self.resumeCallback(.success((code: code, state: state)))
        }
    }

    private func resumeCallback(_ result: Result<(code: String, state: String?), Error>) {
        lock.lock()
        let cont = activeContinuation
        let listener = activeListener
        activeContinuation = nil
        activeListener = nil
        lock.unlock()

        listener?.cancel()
        cont?.resume(with: result)
    }

    private func sendHTTPResponse(connection: NWConnection, status: String, html: String) {
        let body = Data(html.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func htmlPage(title: String, body: String) -> String {
        """
        <!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>\(title)</title>
        <style>body{font-family:-apple-system,BlinkMacSystemFont,sans-serif;background:#0f172a;color:#f8fafc;display:flex;align-items:center;justify-content:center;height:100vh;margin:0}
        .card{background:#1e293b;border:1px solid #334155;border-radius:14px;padding:28px 34px;max-width:460px;text-align:center;box-shadow:0 20px 40px rgba(0,0,0,.4)}
        h2{margin:0 0 10px;font-size:20px}p{margin:0;color:#cbd5e1;font-size:14px;line-height:1.6}</style>
        </head><body><div class="card"><h2>\(title)</h2><p>\(body)</p></div></body></html>
        """
    }
}

private struct GoogleTokenResponse: Decodable {
    let access_token: String
    let refresh_token: String?
    let expires_in: Int64?
    let token_type: String?
    let id_token: String?
    let scope: String?
}

private struct GoogleUserInfo: Decodable {
    let email: String
    let name: String?
    let picture: String?
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func tryConsume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

private final class ThreadSafeDataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    func stringValue() -> String {
        lock.lock()
        let snapshot = data
        lock.unlock()
        return String(data: snapshot, encoding: .utf8) ?? ""
    }
}

private final class ThreadSafeValueBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T

    init(_ initial: T) {
        self.value = initial
    }

    func set(_ newValue: T) {
        lock.lock()
        value = newValue
        lock.unlock()
    }

    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
