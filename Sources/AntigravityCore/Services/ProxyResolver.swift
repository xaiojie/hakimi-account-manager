import Foundation
import Network

public enum ProxyResolver {
    public static func normalizeProxyURL(_ raw: String?) -> String? {
        guard var trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if !trimmed.contains("://") {
            trimmed = "http://\(trimmed)"
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              ["http", "https", "socks5", "socks5h"].contains(scheme),
              let host = components.host, !host.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Synchronous resolution (for non-Mihomo modes or unit tests).
    public static func resolve(account: AntigravityAccount, settings: AppSettings) -> ResolvedProxy {
        guard settings.proxyEnabled else {
            return .followSystem
        }
        switch account.proxyConfig.mode {
        case .direct:
            return .direct
        case .mihomoNode:
            // Requires runtime Mihomo listener via `resolveLive(account:settings:binaryPath:)`
            return .followSystem
        case .preset:
            if let presetId = account.proxyConfig.presetId,
               let preset = settings.proxyPresets.first(where: { $0.id == presetId }),
               let normalized = normalizeProxyURL(preset.url) {
                return .proxyURL(normalized)
            }
            if let global = normalizeProxyURL(settings.globalProxyURL) {
                return .proxyURL(global)
            }
            return .followSystem
        case .custom:
            if let normalized = normalizeProxyURL(account.proxyConfig.customURL) {
                return .proxyURL(normalized)
            }
            return .followSystem
        case .followGlobal:
            if let global = normalizeProxyURL(settings.globalProxyURL) {
                return .proxyURL(global)
            }
            return .followSystem
        }
    }

    public static let globalRouteKey = "global"

    public static func routeKey(for account: AntigravityAccount) -> String {
        "account::\(account.id)"
    }

    /// Async live resolution: starts/reuses a stable `LocalProxyRouter` loopback port backed by
    /// an authenticated Mihomo `mixed-port` tunnel (or direct upstream proxy).
    public static func resolveLive(
        account: AntigravityAccount,
        settings: AppSettings,
        mihomoBinaryPath: String?
    ) async throws -> ResolvedProxy {
        guard settings.proxyEnabled else {
            return .followSystem
        }
        let key = routeKey(for: account)
        switch account.proxyConfig.mode {
        case .direct:
            return .direct

        case .mihomoNode:
            if let sourceId = account.proxyConfig.mihomoSourceId,
               let nodeName = account.proxyConfig.mihomoNodeName,
               let source = settings.mihomoSources.first(where: { $0.id == sourceId }) {
                guard let binary = mihomoBinaryPath, !binary.isEmpty else {
                    throw MihomoRuntimeError.engineMissing
                }
                let localURL = try await MihomoRuntimeService.shared.ensureLocalProxyURL(
                    source: source,
                    nodeName: nodeName,
                    binaryPath: binary,
                    routeKey: key
                )
                return .proxyURL(localURL)
            }
            // Fallback to global if referenced source was deleted
            return try await resolveGlobalLive(settings: settings, mihomoBinaryPath: mihomoBinaryPath, routeKey: key)

        case .followGlobal:
            return try await resolveGlobalLive(settings: settings, mihomoBinaryPath: mihomoBinaryPath, routeKey: key)

        case .custom:
            if let normalized = normalizeProxyURL(account.proxyConfig.customURL) {
                if let upstream = ProxyRouterUpstream.fromProxyURL(normalized),
                   let entryPort = try? LocalProxyRouter.shared.ensureEntry(
                       routeKey: key,
                       upstream: upstream,
                       upstreamLabel: redactedDisplay(normalized)
                   ) {
                    return .proxyURL("http://127.0.0.1:\(entryPort)")
                }
                return .proxyURL(normalized)
            }
            return try await resolveGlobalLive(settings: settings, mihomoBinaryPath: mihomoBinaryPath, routeKey: key)

        case .preset:
            let resolved = resolve(account: account, settings: settings)
            if case .proxyURL(let normalized) = resolved,
               let upstream = ProxyRouterUpstream.fromProxyURL(normalized),
               let entryPort = try? LocalProxyRouter.shared.ensureEntry(
                   routeKey: key,
                   upstream: upstream,
                   upstreamLabel: redactedDisplay(normalized)
               ) {
                return .proxyURL("http://127.0.0.1:\(entryPort)")
            }
            return resolved
        }
    }

    public static func resolveGlobalLive(
        settings: AppSettings,
        mihomoBinaryPath: String?,
        routeKey: String = globalRouteKey
    ) async throws -> ResolvedProxy {
        guard settings.proxyEnabled else {
            return .followSystem
        }
        if let sourceId = settings.globalMihomoSourceId,
           let nodeName = settings.globalMihomoNodeName,
           let source = settings.mihomoSources.first(where: { $0.id == sourceId }) {
            guard let binary = mihomoBinaryPath, !binary.isEmpty else {
                throw MihomoRuntimeError.engineMissing
            }
            let localURL = try await MihomoRuntimeService.shared.ensureLocalProxyURL(
                source: source,
                nodeName: nodeName,
                binaryPath: binary,
                routeKey: routeKey
            )
            return .proxyURL(localURL)
        }
        if let global = normalizeProxyURL(settings.globalProxyURL) {
            if let upstream = ProxyRouterUpstream.fromProxyURL(global),
               let entryPort = try? LocalProxyRouter.shared.ensureEntry(
                   routeKey: routeKey,
                   upstream: upstream,
                   upstreamLabel: redactedDisplay(global)
               ) {
                return .proxyURL("http://127.0.0.1:\(entryPort)")
            }
            return .proxyURL(global)
        }
        return .followSystem
    }

    public static func displayBadge(for account: AntigravityAccount, settings: AppSettings) -> String {
        guard settings.proxyEnabled else {
            return "代理已关闭（不走代理）"
        }
        switch account.proxyConfig.mode {
        case .direct:
            return "直连"
        case .mihomoNode:
            if let sourceId = account.proxyConfig.mihomoSourceId,
               let nodeName = account.proxyConfig.mihomoNodeName,
               let source = settings.mihomoSources.first(where: { $0.id == sourceId }) {
                return "\(source.name) · \(nodeName)"
            }
            return "Mihomo 节点已失效"
        case .preset:
            if let presetId = account.proxyConfig.presetId,
               let preset = settings.proxyPresets.first(where: { $0.id == presetId }) {
                return preset.name
            }
            return "预设已删除"
        case .custom:
            if let url = normalizeProxyURL(account.proxyConfig.customURL) {
                return redactedDisplay(url)
            }
            return "系统默认"
        case .followGlobal:
            if let sourceId = settings.globalMihomoSourceId,
               let nodeName = settings.globalMihomoNodeName,
               let source = settings.mihomoSources.first(where: { $0.id == sourceId }) {
                return "全局: \(source.name) · \(nodeName)"
            }
            if let global = normalizeProxyURL(settings.globalProxyURL) {
                return "全局: \(redactedDisplay(global))"
            }
            return "跟随系统"
        }
    }

    public static func redactedDisplay(_ rawURL: String) -> String {
        guard var components = URLComponents(string: rawURL) else { return rawURL }
        components.user = nil
        components.password = nil
        let host = components.host ?? rawURL
        let scheme = components.scheme ?? "http"
        if let port = components.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    public static func environmentPairs(for proxy: ResolvedProxy) -> [(String, String)] {
        switch proxy {
        case .followSystem:
            return []
        case .direct:
            return [
                ("http_proxy", ""),
                ("https_proxy", ""),
                ("all_proxy", ""),
                ("HTTP_PROXY", ""),
                ("HTTPS_PROXY", ""),
                ("ALL_PROXY", ""),
                ("no_proxy", "*"),
                ("NO_PROXY", "*")
            ]
        case .proxyURL(let url):
            let cliURL = url.hasPrefix("socks5://")
                ? url.replacingOccurrences(of: "socks5://", with: "socks5h://")
                : url
            return [
                ("http_proxy", cliURL),
                ("https_proxy", cliURL),
                ("all_proxy", cliURL),
                ("HTTP_PROXY", cliURL),
                ("HTTPS_PROXY", cliURL),
                ("ALL_PROXY", cliURL),
                ("no_proxy", "127.0.0.1,127.0.0.0/8,localhost,::1,::1/128"),
                ("NO_PROXY", "127.0.0.1,127.0.0.0/8,localhost,::1,::1/128")
            ]
        }
    }

    /// Environment variables specifically for Antigravity Desktop (`open --env`).
    /// For local Mihomo mixed ports (`http://127.0.0.1:<port>`), matches Cockpit Tools:
    /// `https_proxy=http://127.0.0.1:<port>` (CONNECT) and `http_proxy`/`all_proxy=socks5h://127.0.0.1:<port>`.
    public static func desktopEnvironmentPairs(for proxy: ResolvedProxy) -> [(String, String)] {
        switch proxy {
        case .followSystem:
            return []
        case .direct:
            return [
                ("http_proxy", ""),
                ("https_proxy", ""),
                ("all_proxy", ""),
                ("HTTP_PROXY", ""),
                ("HTTPS_PROXY", ""),
                ("ALL_PROXY", ""),
                ("no_proxy", "*"),
                ("NO_PROXY", "*")
            ]
        case .proxyURL(let url):
            if let comps = URLComponents(string: url),
               (comps.host == "127.0.0.1" || comps.host == "localhost"),
               let port = comps.port,
               comps.user == nil {
                let socks = "socks5h://127.0.0.1:\(port)"
                let http = "http://127.0.0.1:\(port)"
                return [
                    ("http_proxy", socks),
                    ("https_proxy", http),
                    ("all_proxy", socks),
                    ("HTTP_PROXY", socks),
                    ("HTTPS_PROXY", http),
                    ("ALL_PROXY", socks),
                    ("no_proxy", "127.0.0.1,127.0.0.0/8,localhost,::1,::1/128"),
                    ("NO_PROXY", "127.0.0.1,127.0.0.0/8,localhost,::1,::1/128")
                ]
            }
            return environmentPairs(for: proxy)
        }
    }

    public static func desktopLaunchArgs(for proxy: ResolvedProxy) -> [String] {
        switch proxy {
        case .followSystem:
            return []
        case .direct:
            return ["--no-proxy-server"]
        case .proxyURL(let url):
            // For local Mihomo mixed listeners, pass `socks5://127.0.0.1:<port>` (matching Cockpit Tools)
            if let comps = URLComponents(string: url),
               (comps.host == "127.0.0.1" || comps.host == "localhost"),
               let port = comps.port,
               comps.user == nil {
                return [
                    "--proxy-server=socks5://127.0.0.1:\(port)",
                    "--proxy-bypass-list=localhost;127.0.0.1;[::1]"
                ]
            }
            let sanitized = redactedDisplay(url).replacingOccurrences(of: "socks5h://", with: "socks5://")
            return [
                "--proxy-server=\(sanitized)",
                "--proxy-bypass-list=localhost;127.0.0.1;[::1]"
            ]
        }
    }

    public static func makeSessionConfiguration(proxy: ResolvedProxy, timeout: TimeInterval = 20) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 10

        switch proxy {
        case .followSystem:
            break
        case .direct:
            config.connectionProxyDictionary = [:]
        case .proxyURL(let raw):
            if let components = URLComponents(string: raw),
               let scheme = components.scheme?.lowercased(),
               let host = components.host {
                let port = components.port ?? (scheme.hasPrefix("socks") ? 1080 : (scheme == "https" ? 443 : 8080))
                var dict: [AnyHashable: Any] = [:]
                if scheme == "socks5" || scheme == "socks5h" {
                    dict[kCFNetworkProxiesSOCKSEnable as String] = 1
                    dict[kCFNetworkProxiesSOCKSProxy as String] = host
                    dict[kCFNetworkProxiesSOCKSPort as String] = port
                } else {
                    dict[kCFNetworkProxiesHTTPEnable as String] = 1
                    dict[kCFNetworkProxiesHTTPProxy as String] = host
                    dict[kCFNetworkProxiesHTTPPort as String] = port
                    dict[kCFNetworkProxiesHTTPSEnable as String] = 1
                    dict[kCFNetworkProxiesHTTPSProxy as String] = host
                    dict[kCFNetworkProxiesHTTPSPort as String] = port
                }
                config.connectionProxyDictionary = dict
            }
        }
        return config
    }

    public static func testProxyLatency(rawURL: String, timeoutSeconds: Double = 4.0) async throws -> Int {
        guard let normalized = normalizeProxyURL(rawURL),
              let components = URLComponents(string: normalized),
              let host = components.host,
              let portInt = components.port,
              let port = NWEndpoint.Port(rawValue: UInt16(portInt)) else {
            throw NSError(domain: "ProxyResolver", code: 1, userInfo: [NSLocalizedDescriptionKey: "代理地址格式无效"])
        }

        let start = Date()
        return try await withCheckedThrowingContinuation { continuation in
            let queue = DispatchQueue(label: "antigravity.proxy.probe")
            let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
            let box = ResumeOnceBox()

            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeoutSeconds)
            timer.setEventHandler {
                if box.tryConsume() {
                    connection.cancel()
                    continuation.resume(throwing: NSError(domain: "ProxyResolver", code: 2, userInfo: [NSLocalizedDescriptionKey: "代理连接超时"]))
                }
            }
            timer.resume()

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if box.tryConsume() {
                        timer.cancel()
                        let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                        connection.cancel()
                        continuation.resume(returning: ms)
                    }
                case .failed(let error):
                    if box.tryConsume() {
                        timer.cancel()
                        connection.cancel()
                        continuation.resume(throwing: NSError(domain: "ProxyResolver", code: 3, userInfo: [NSLocalizedDescriptionKey: "连接失败: \(error.localizedDescription)"]))
                    }
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }
}

private final class ResumeOnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var consumed = false

    func tryConsume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if consumed { return false }
        consumed = true
        return true
    }
}
