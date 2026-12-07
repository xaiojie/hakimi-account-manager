import Foundation
import Network

public struct OAuthSessionInfo: Sendable {
    public let authURL: URL
    public let redirectURI: String
    public let state: String
    public let expectedEmail: String?
}

public struct OAuthResult: Sendable {
    public let email: String
    public let name: String?
    public let picture: String?
    public let token: TokenInfo
}

public enum OAuthError: LocalizedError {
    case listenerFailed(String)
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
        case .cancelled: return "已取消 OAuth 授权"
        case .timeout: return "OAuth 授权等待超时，请重试或粘贴回调地址"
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
    private let lock = NSLock()

    public init() {}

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

    /// Start local loopback HTTP callback server on 127.0.0.1 ephemeral port and return session info.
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
            expectedEmail: expectedEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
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

    public func cancelActiveSession() {
        lock.lock()
        let listener = activeListener
        let cont = activeContinuation
        activeListener = nil
        activeContinuation = nil
        lock.unlock()

        listener?.cancel()
        cont?.resume(throwing: OAuthError.cancelled)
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
        // Fallback: allow pasting raw authorization code directly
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

    public func refreshAccessToken(for account: AntigravityAccount, proxy: ResolvedProxy) async throws -> TokenInfo {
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
            projectId: account.token.projectId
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
            // If an explicit custom/preset proxy fails during OAuth, fall back gracefully to system network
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
                    html: Self.htmlPage(title: "授权失败", body: "Google 返回错误：\(error)，你可以关闭此标签页并返回 Antigravity Lite。")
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
                html: Self.htmlPage(title: "授权成功", body: "已完成 Google OAuth 授权，你可以关闭此标签页并返回 Antigravity Lite。")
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
