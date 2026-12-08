import Darwin
import Foundation

public enum LocalProxyRouterError: LocalizedError {
    case portUnavailable
    case invalidUpstream(String)
    case listenerStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .portUnavailable:
            return "无法为本地代理路由分配空闲端口"
        case .invalidUpstream(let msg):
            return "无效的上游代理配置：\(msg)"
        case .listenerStartFailed(let msg):
            return "本地代理入口监听失败：\(msg)"
        }
    }
}

/// Upstream target behind a stable `LocalProxyRouter` loopback entry.
public enum ProxyRouterUpstream: Sendable, Equatable {
    case mihomo(MihomoUpstreamTunnel)
    case httpProxy(host: String, port: UInt16, username: String?, password: String?)
    case socks5Proxy(host: String, port: UInt16, username: String?, password: String?)
    /// Direct TCP dial (used for self-tests or explicit direct testing).
    case directTarget

    public static func fromProxyURL(_ rawURL: String) -> ProxyRouterUpstream? {
        guard let comps = URLComponents(string: rawURL),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host, !host.isEmpty else {
            return nil
        }
        let port = UInt16(comps.port ?? (scheme.hasPrefix("socks") ? 1080 : (scheme == "https" ? 443 : 8080)))
        let user = comps.user
        let pass = comps.password
        switch scheme {
        case "socks5", "socks5h":
            return .socks5Proxy(host: host, port: port, username: user, password: pass)
        case "http":
            return .httpProxy(host: host, port: port, username: user, password: pass)
        default:
            return nil
        }
    }
}

/// Live runtime telemetry for a stable local proxy entry (mirrors Cockpit Tools' entry status).
public struct ProxyRouteStats: Sendable, Equatable {
    public let routeKey: String
    public let port: UInt16
    public let isListening: Bool
    public let upstreamLabel: String
    public let totalConnections: Int
    public let activeConnections: Int
    public let httpConnectCount: Int
    public let socks5Count: Int
    public let lastConnectedAt: Date?
    public let lastError: String?
}

/// Lightweight in-process loopback TCP proxy router (matching Cockpit Tools' `codex_proxy_desktop_router`).
/// - Binds a stable deterministic `127.0.0.1:<port>` per `routeKey` (`44200...48999`).
/// - Auto-detects BOTH **SOCKS5** (Chromium `--proxy-server=socks5://`) and **HTTP CONNECT / HTTP**
///   (Go `language_server` `HTTPS_PROXY=http://`) on the same port.
/// - Dynamically resolves the current upstream tunnel on every connection, so refreshing a subscription
///   or restarting Mihomo NEVER breaks an already-running Antigravity window.
public final class LocalProxyRouter: @unchecked Sendable {
    public static let shared = LocalProxyRouter()

    private static let portRangeStart: UInt16 = 44200
    private static let portRangeSpan: UInt16 = 4800 // 44200...48999
    private static let maxConcurrentConnections = 512

    private struct Destination {
        let host: String
        let port: UInt16

        var authority: String {
            if host.contains(":") && !host.hasPrefix("[") {
                return "[\(host)]:\(port)"
            }
            return "\(host):\(port)"
        }
    }

    private final class RouteEntry {
        let routeKey: String
        let port: UInt16
        let listenFD: Int32
        let lock = NSLock()
        var isStopped = false
        var upstream: ProxyRouterUpstream
        var upstreamLabel: String
        var sourceId: UUID?
        var countsTowardAppTraffic: Bool
        var bytesTransferred: UInt64 = 0
        var totalConnections = 0
        var activeConnections = 0
        var httpConnectCount = 0
        var socks5Count = 0
        var lastConnectedAt: Date?
        var lastError: String?
        let concurrencySemaphore = DispatchSemaphore(value: LocalProxyRouter.maxConcurrentConnections)

        init(
            routeKey: String,
            port: UInt16,
            listenFD: Int32,
            upstream: ProxyRouterUpstream,
            upstreamLabel: String,
            sourceId: UUID? = nil,
            countsTowardAppTraffic: Bool = true
        ) {
            self.routeKey = routeKey
            self.port = port
            self.listenFD = listenFD
            self.upstream = upstream
            self.upstreamLabel = upstreamLabel
            self.sourceId = sourceId
            self.countsTowardAppTraffic = countsTowardAppTraffic
        }

        func snapshotStats() -> ProxyRouteStats {
            lock.withLock {
                ProxyRouteStats(
                    routeKey: routeKey,
                    port: port,
                    isListening: !isStopped,
                    upstreamLabel: upstreamLabel,
                    totalConnections: totalConnections,
                    activeConnections: activeConnections,
                    httpConnectCount: httpConnectCount,
                    socks5Count: socks5Count,
                    lastConnectedAt: lastConnectedAt,
                    lastError: lastError
                )
            }
        }

        func stop() {
            lock.withLock {
                if isStopped { return }
                isStopped = true
            }
            Darwin.shutdown(listenFD, SHUT_RDWR)
            Darwin.close(listenFD)
        }
    }

    private let lock = NSLock()
    private var entries: [String: RouteEntry] = [:]
    private var pendingAppTrafficBytesBySource: [UUID: UInt64] = [:]

    public init() {
        // Ignore process-wide SIGPIPE as an extra safety net alongside SO_NOSIGPIPE
        Darwin.signal(SIGPIPE, SIG_IGN)
    }

    deinit {
        shutdownAll()
    }

    /// Deterministic preferred port for a route key so restarts re-bind the same loopback port.
    public static func preferredPort(for routeKey: String) -> UInt16 {
        var hash: UInt64 = 14695981039346656037
        for byte in ("agylite-router::" + routeKey).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return portRangeStart + UInt16(hash % UInt64(portRangeSpan))
    }

    /// Ensures a stable loopback listener is running for `routeKey` and points it at `upstream`.
    /// If already listening, atomically hot-swaps the upstream target without dropping the port!
    @discardableResult
    public func ensureEntry(
        routeKey: String,
        upstream: ProxyRouterUpstream,
        upstreamLabel: String,
        sourceId: UUID? = nil,
        countsTowardAppTraffic: Bool = true
    ) throws -> UInt16 {
        let existingPort: UInt16? = lock.withLock {
            guard let entry = entries[routeKey] else { return nil }
            let alive = entry.lock.withLock { () -> Bool in
                if entry.isStopped { return false }
                entry.upstream = upstream
                entry.upstreamLabel = upstreamLabel
                entry.sourceId = sourceId
                entry.countsTowardAppTraffic = countsTowardAppTraffic
                return true
            }
            return alive ? entry.port : nil
        }
        if let existingPort {
            return existingPort
        }

        let usedPorts: Set<UInt16> = lock.withLock {
            Set(entries.values.map(\.port))
        }

        let (listenFD, boundPort) = try bindDeterministicLoopbackListener(routeKey: routeKey, excluding: usedPorts)
        let entry = RouteEntry(
            routeKey: routeKey,
            port: boundPort,
            listenFD: listenFD,
            upstream: upstream,
            upstreamLabel: upstreamLabel,
            sourceId: sourceId,
            countsTowardAppTraffic: countsTowardAppTraffic
        )

        let installedPort: UInt16 = lock.withLock {
            if let raced = entries[routeKey] {
                let alive = raced.lock.withLock { () -> Bool in
                    if raced.isStopped { return false }
                    raced.upstream = upstream
                    raced.upstreamLabel = upstreamLabel
                    raced.sourceId = sourceId
                    raced.countsTowardAppTraffic = countsTowardAppTraffic
                    return true
                }
                if alive {
                    entry.stop()
                    return raced.port
                }
            }
            entries[routeKey] = entry
            return entry.port
        }

        if installedPort == entry.port {
            DiagnosticLog.info("Router", "listening route=\(routeKey) port=127.0.0.1:\(entry.port) upstream=\(upstreamLabel)")
            startAcceptLoop(for: entry)
        } else {
            DiagnosticLog.info("Router", "reused route=\(routeKey) port=127.0.0.1:\(installedPort) upstream=\(upstreamLabel)")
        }
        return installedPort
    }

    /// Ensures a fixed loopback port listener (`127.0.0.1:<fixedPort>`) is running for `routeKey`
    /// (for BitBrowser / third-party apps that require a deterministic, unchanging SOCKS5/HTTP port).
    @discardableResult
    public func ensureFixedPortEntry(
        routeKey: String,
        fixedPort: UInt16,
        upstream: ProxyRouterUpstream,
        upstreamLabel: String
    ) throws -> UInt16 {
        guard fixedPort >= 1024 else {
            throw LocalProxyRouterError.listenerStartFailed("端口号需在 1024–65535 之间")
        }

        // Reuse if already listening on the exact fixedPort; otherwise stop stale entry on old port
        let staleEntry: RouteEntry? = lock.withLock {
            guard let existing = entries[routeKey] else { return nil }
            let sameAlive = existing.lock.withLock { () -> Bool in
                if existing.isStopped { return false }
                if existing.port == fixedPort {
                    existing.upstream = upstream
                    existing.upstreamLabel = upstreamLabel
                    return true
                }
                return false
            }
            if sameAlive { return nil }
            entries.removeValue(forKey: routeKey)
            return existing
        }
        staleEntry?.stop()

        if let existing = lock.withLock({ entries[routeKey] }), existing.port == fixedPort {
            return fixedPort
        }

        let conflict = lock.withLock {
            entries.values.contains { $0.routeKey != routeKey && $0.port == fixedPort }
        }
        if conflict {
            throw LocalProxyRouterError.listenerStartFailed("本地端口 \(String(fixedPort)) 已被另一条映射占用，请换一个端口")
        }

        guard let listenFD = tryBindAndListen(port: fixedPort) else {
            throw LocalProxyRouterError.listenerStartFailed("本地端口 \(String(fixedPort)) 已被其他程序占用，请更换端口")
        }

        let entry = RouteEntry(
            routeKey: routeKey,
            port: fixedPort,
            listenFD: listenFD,
            upstream: upstream,
            upstreamLabel: upstreamLabel,
            sourceId: nil,
            countsTowardAppTraffic: false
        )
        lock.withLock {
            entries[routeKey] = entry
        }
        DiagnosticLog.info("Router", "fixed-port listening route=\(routeKey) port=127.0.0.1:\(fixedPort) upstream=\(upstreamLabel)")
        startAcceptLoop(for: entry)
        return fixedPort
    }

    /// Stops and removes a single listening route without disturbing any other active tunnels.
    public func stopRoute(routeKey: String) {
        let removed = lock.withLock { entries.removeValue(forKey: routeKey) }
        removed?.stop()
    }

    /// Hot-updates upstream for an existing listening route (no-op if not yet started).
    public func updateUpstreamIfListening(
        routeKey: String,
        upstream: ProxyRouterUpstream,
        upstreamLabel: String
    ) {
        lock.withLock {
            guard let entry = entries[routeKey] else { return }
            entry.lock.withLock {
                if !entry.isStopped {
                    entry.upstream = upstream
                    entry.upstreamLabel = upstreamLabel
                }
            }
        }
    }

    public func stats(for routeKey: String) -> ProxyRouteStats? {
        let entry = lock.withLock { entries[routeKey] }
        return entry?.snapshotStats()
    }

    public func allStats() -> [ProxyRouteStats] {
        let snapshot = lock.withLock { Array(entries.values) }
        return snapshot.map { $0.snapshotStats() }.sorted { $0.port < $1.port }
    }

    /// Atomically drains per-subscription bytes relayed exclusively for this app & Antigravity/agy.
    public func drainAppTrafficDeltas() -> [UUID: UInt64] {
        lock.withLock {
            let snapshot = pendingAppTrafficBytesBySource
            pendingAppTrafficBytesBySource.removeAll(keepingCapacity: true)
            return snapshot
        }
    }

    private func recordRelayedBytes(_ count: UInt64, for entry: RouteEntry) {
        guard count > 0 else { return }
        let (shouldCount, sourceId) = entry.lock.withLock { () -> (Bool, UUID?) in
            entry.bytesTransferred &+= count
            return (entry.countsTowardAppTraffic, entry.sourceId)
        }
        guard shouldCount, let sourceId else { return }
        lock.withLock {
            pendingAppTrafficBytesBySource[sourceId, default: 0] &+= count
        }
    }

    public func shutdownAll() {
        let all = lock.withLock { () -> [RouteEntry] in
            let values = Array(entries.values)
            entries.removeAll()
            return values
        }
        for entry in all {
            entry.stop()
        }
    }

    // MARK: - Socket Binding & Accept Loop

    private func bindDeterministicLoopbackListener(
        routeKey: String,
        excluding: Set<UInt16>
    ) throws -> (fd: Int32, port: UInt16) {
        let start = Self.preferredPort(for: routeKey)
        for offset in 0..<64 {
            let candidate = Self.portRangeStart + UInt16((Int(start - Self.portRangeStart) + offset) % Int(Self.portRangeSpan))
            if excluding.contains(candidate) { continue }
            if let fd = tryBindAndListen(port: candidate) {
                return (fd, candidate)
            }
        }
        // Fallback: let the kernel pick any ephemeral loopback port
        if let (fd, port) = tryBindEphemeralAndListen() {
            return (fd, port)
        }
        throw LocalProxyRouterError.portUnavailable
    }

    private func tryBindAndListen(port: UInt16) -> Int32? {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }

        configureSocket(fd, isListener: true)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                Darwin.bind(fd, ptr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, Darwin.listen(fd, 256) == 0 else {
            Darwin.close(fd)
            return nil
        }
        return fd
    }

    private func tryBindEphemeralAndListen() -> (Int32, UInt16)? {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        configureSocket(fd, isListener: true)

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                Darwin.bind(fd, ptr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, Darwin.listen(fd, 256) == 0 else {
            Darwin.close(fd)
            return nil
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                Darwin.getsockname(fd, ptr, &len)
            }
        }
        guard nameRes == 0 else {
            Darwin.close(fd)
            return nil
        }
        return (fd, UInt16(bigEndian: bound.sin_port))
    }

    private func configureSocket(_ fd: Int32, isListener: Bool) {
        _ = Darwin.fcntl(fd, F_SETFD, FD_CLOEXEC)
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        if isListener {
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        } else {
            setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        }
    }

    private func startAcceptLoop(for entry: RouteEntry) {
        // Dedicated OS thread for accept() and per-connection 128KB threads for poll() relay so
        // long-lived HTTP/2 + gRPC + SOCKS5 tunnels NEVER starve macOS GCD's 64-thread global pool!
        let acceptThread = Thread { [weak self] in
            while true {
                var clientAddr = sockaddr_in()
                var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                        Darwin.accept(entry.listenFD, ptr, &addrLen)
                    }
                }
                if clientFD < 0 {
                    let err = errno
                    if err == EINTR { continue }
                    let stopped = entry.lock.withLock { entry.isStopped }
                    if stopped || err == EBADF || err == EINVAL {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.02)
                    continue
                }

                guard let self else {
                    Darwin.close(clientFD)
                    break
                }

                self.configureSocket(clientFD, isListener: false)

                if entry.concurrencySemaphore.wait(timeout: .now()) == .timedOut {
                    DiagnosticLog.warn("Router", "rejected connection on :\(entry.port) (capacity limit reached)")
                    Darwin.close(clientFD)
                    continue
                }

                let worker = Thread {
                    defer {
                        entry.concurrencySemaphore.signal()
                        Darwin.close(clientFD)
                    }
                    self.handleClient(clientFD: clientFD, entry: entry)
                }
                worker.name = "agylite.relay.\(entry.port)"
                worker.stackSize = 128 * 1024
                worker.qualityOfService = .userInitiated
                worker.start()
            }
        }
        acceptThread.name = "agylite.accept.\(entry.port)"
        acceptThread.stackSize = 128 * 1024
        acceptThread.qualityOfService = .userInitiated
        acceptThread.start()
    }

    // MARK: - Per-Connection Protocol Detection & Relay

    private func handleClient(clientFD: Int32, entry: RouteEntry) {
        entry.lock.withLock {
            entry.totalConnections += 1
            entry.activeConnections += 1
            entry.lastConnectedAt = Date()
        }
        defer {
            entry.lock.withLock {
                entry.activeConnections = max(0, entry.activeConnections - 1)
            }
        }

        // Apply handshake read/write timeout (15s), cleared before long-lived streaming relay
        setSocketTimeout(clientFD, seconds: 15)

        var firstByte: UInt8 = 0
        guard readExact(fd: clientFD, into: &firstByte, count: 1) else {
            return
        }

        do {
            if firstByte == 0x05 {
                entry.lock.withLock { entry.socks5Count += 1 }
                try handleSocks5Client(clientFD: clientFD, entry: entry)
            } else {
                entry.lock.withLock { entry.httpConnectCount += 1 }
                try handleHTTPClient(clientFD: clientFD, firstByte: firstByte, entry: entry)
            }
        } catch {
            DiagnosticLog.warn("Router", "conn error on :\(entry.port): \(error.localizedDescription)")
            entry.lock.withLock {
                entry.lastError = error.localizedDescription
            }
        }
    }

    // MARK: - SOCKS5 Ingress (Chromium --proxy-server=socks5://)

    private func handleSocks5Client(clientFD: Int32, entry: RouteEntry) throws {
        var nMethods: UInt8 = 0
        guard readExact(fd: clientFD, into: &nMethods, count: 1) else {
            throw NSError(domain: "LocalProxyRouter", code: 1, userInfo: [NSLocalizedDescriptionKey: "SOCKS5 greeting truncated"])
        }
        var methods = [UInt8](repeating: 0, count: Int(nMethods))
        if nMethods > 0 {
            guard readExact(fd: clientFD, into: &methods) else {
                throw NSError(domain: "LocalProxyRouter", code: 2, userInfo: [NSLocalizedDescriptionKey: "SOCKS5 methods truncated"])
            }
        }
        guard methods.contains(0x00) else {
            _ = writeAll(fd: clientFD, bytes: [0x05, 0xFF])
            throw NSError(domain: "LocalProxyRouter", code: 3, userInfo: [NSLocalizedDescriptionKey: "SOCKS5 client requires unsupported auth"])
        }
        guard writeAll(fd: clientFD, bytes: [0x05, 0x00]) else { return }

        var head = [UInt8](repeating: 0, count: 4)
        guard readExact(fd: clientFD, into: &head), head[0] == 0x05, head[1] == 0x01 else {
            _ = writeAll(fd: clientFD, bytes: [0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
            throw NSError(domain: "LocalProxyRouter", code: 4, userInfo: [NSLocalizedDescriptionKey: "Unsupported SOCKS5 command"])
        }

        let host: String
        switch head[3] {
        case 0x01: // IPv4
            var octets = [UInt8](repeating: 0, count: 4)
            guard readExact(fd: clientFD, into: &octets) else { return }
            host = octets.map(String.init).joined(separator: ".")
        case 0x03: // Domain
            var lenByte: UInt8 = 0
            guard readExact(fd: clientFD, into: &lenByte, count: 1), lenByte > 0 else { return }
            var domainBytes = [UInt8](repeating: 0, count: Int(lenByte))
            guard readExact(fd: clientFD, into: &domainBytes),
                  let domain = String(bytes: domainBytes, encoding: .utf8) else { return }
            host = domain
        case 0x04: // IPv6
            var octets = [UInt8](repeating: 0, count: 16)
            guard readExact(fd: clientFD, into: &octets) else { return }
            var addr6 = in6_addr()
            withUnsafeMutableBytes(of: &addr6) { $0.copyBytes(from: octets) }
            var strBuf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            inet_ntop(AF_INET6, &addr6, &strBuf, socklen_t(INET6_ADDRSTRLEN))
            host = String(cString: strBuf)
        default:
            _ = writeAll(fd: clientFD, bytes: [0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
            return
        }

        var portBytes = [UInt8](repeating: 0, count: 2)
        guard readExact(fd: clientFD, into: &portBytes) else { return }
        let port = (UInt16(portBytes[0]) << 8) | UInt16(portBytes[1])
        guard port > 0 else { return }

        let target = Destination(host: host, port: port)
        let upstream = entry.lock.withLock { entry.upstream }
        let t0 = Date()

        let upstreamFD: Int32
        do {
            upstreamFD = try dialUpstream(upstream: upstream, target: target)
        } catch {
            DiagnosticLog.warn("Router", "socks5 dial failed port=:\(entry.port) target=\(target.authority) err=\(error.localizedDescription)")
            _ = writeAll(fd: clientFD, bytes: [0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
            throw error
        }
        defer { Darwin.close(upstreamFD) }

        guard writeAll(fd: clientFD, bytes: [0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]) else { return }

        let dialMs = Int(Date().timeIntervalSince(t0) * 1000)
        DiagnosticLog.info("Router", "socks5 relay start port=:\(entry.port) target=\(target.authority) dial_ms=\(dialMs)")
        entry.lock.withLock { entry.lastError = nil }
        setSocketTimeout(clientFD, seconds: 0)
        setSocketTimeout(upstreamFD, seconds: 0)
        relayBidirectional(clientFD: clientFD, upstreamFD: upstreamFD, initialToUpstream: Data(), entry: entry)
    }

    // MARK: - HTTP CONNECT & Plain HTTP Ingress (Go language_server HTTPS_PROXY=http://)

    private func handleHTTPClient(clientFD: Int32, firstByte: UInt8, entry: RouteEntry) throws {
        var buffer = Data([firstByte])
        let headerEndMarker = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
        var chunk = [UInt8](repeating: 0, count: 4096)
        var headerEndRange: Range<Data.Index>?

        while buffer.count < 16384 {
            if let range = buffer.range(of: headerEndMarker) {
                headerEndRange = range
                break
            }
            let n = Darwin.recv(clientFD, &chunk, chunk.count, 0)
            if n <= 0 { return }
            buffer.append(chunk, count: n)
        }

        guard let headerEndRange else {
            _ = writeAll(fd: clientFD, data: Data("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n".utf8))
            return
        }

        let headerData = buffer[..<headerEndRange.lowerBound]
        let leftover = Data(buffer[headerEndRange.upperBound...])
        guard let headerText = String(data: headerData, encoding: .utf8),
              let firstLine = headerText.components(separatedBy: "\r\n").first else {
            _ = writeAll(fd: clientFD, data: Data("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n".utf8))
            return
        }

        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            _ = writeAll(fd: clientFD, data: Data("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n".utf8))
            return
        }

        let method = String(parts[0]).uppercased()
        let requestTarget = String(parts[1])
        let httpVersion = parts.count >= 3 ? String(parts[2]) : "HTTP/1.1"
        let upstream = entry.lock.withLock { entry.upstream }

        if method == "CONNECT" {
            guard let target = parseAuthority(requestTarget, defaultPort: 443) else {
                _ = writeAll(fd: clientFD, data: Data("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n".utf8))
                return
            }

            let t0 = Date()
            let upstreamFD: Int32
            do {
                upstreamFD = try dialUpstream(upstream: upstream, target: target)
            } catch {
                DiagnosticLog.warn("Router", "http_connect dial failed port=:\(entry.port) target=\(target.authority) err=\(error.localizedDescription)")
                _ = writeAll(fd: clientFD, data: Data("HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n".utf8))
                throw error
            }
            defer { Darwin.close(upstreamFD) }

            let reply = Data("\(httpVersion) 200 Connection Established\r\n\r\n".utf8)
            guard writeAll(fd: clientFD, data: reply) else { return }

            let dialMs = Int(Date().timeIntervalSince(t0) * 1000)
            DiagnosticLog.info("Router", "http_connect relay start port=:\(entry.port) target=\(target.authority) dial_ms=\(dialMs)")
            entry.lock.withLock { entry.lastError = nil }
            setSocketTimeout(clientFD, seconds: 0)
            setSocketTimeout(upstreamFD, seconds: 0)
            relayBidirectional(clientFD: clientFD, upstreamFD: upstreamFD, initialToUpstream: leftover, entry: entry)
        } else {
            // Plain HTTP proxy request (e.g. GET http://example.com/path HTTP/1.1)
            guard let url = URL(string: requestTarget), let host = url.host, !host.isEmpty else {
                _ = writeAll(fd: clientFD, data: Data("HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n".utf8))
                return
            }
            let port = UInt16(url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 80))
            let target = Destination(host: host, port: port)

            let upstreamFD: Int32
            do {
                upstreamFD = try dialUpstream(upstream: upstream, target: target)
            } catch {
                _ = writeAll(fd: clientFD, data: Data("HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n".utf8))
                throw error
            }
            defer { Darwin.close(upstreamFD) }

            // Rewrite request line to origin-form path and strip Proxy-Connection header
            let path = url.path.isEmpty ? "/" : url.path
            let fullPath = url.query.map { "\(path)?\($0)" } ?? path
            var lines = headerText.components(separatedBy: "\r\n")
            lines[0] = "\(method) \(fullPath) \(httpVersion)"
            let filteredLines = lines.enumerated().compactMap { idx, line -> String? in
                if idx == 0 { return line }
                let lower = line.lowercased()
                if lower.hasPrefix("proxy-connection:") || lower.hasPrefix("proxy-authorization:") {
                    return nil
                }
                return line
            }
            var forwardPayload = Data((filteredLines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
            if !leftover.isEmpty {
                forwardPayload.append(leftover)
            }

            entry.lock.withLock { entry.lastError = nil }
            setSocketTimeout(clientFD, seconds: 0)
            setSocketTimeout(upstreamFD, seconds: 0)
            relayBidirectional(clientFD: clientFD, upstreamFD: upstreamFD, initialToUpstream: forwardPayload, entry: entry)
        }
    }

    private func parseAuthority(_ authority: String, defaultPort: UInt16) -> Destination? {
        let trimmed = authority.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("[") {
            guard let closeIdx = trimmed.firstIndex(of: "]") else { return nil }
            let host = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let after = trimmed[trimmed.index(after: closeIdx)...]
            if after.hasPrefix(":"), let port = UInt16(after.dropFirst()), port > 0 {
                return Destination(host: host, port: port)
            }
            return Destination(host: host, port: defaultPort)
        }
        if let colonIdx = trimmed.lastIndex(of: ":") {
            let host = String(trimmed[..<colonIdx])
            let portStr = String(trimmed[trimmed.index(after: colonIdx)...])
            if let port = UInt16(portStr), port > 0, !host.isEmpty {
                return Destination(host: host, port: port)
            }
        }
        return Destination(host: trimmed, port: defaultPort)
    }

    // MARK: - Upstream Dialing (SOCKS5h to Mihomo / HTTP CONNECT / Direct)

    private func dialUpstream(upstream: ProxyRouterUpstream, target: Destination) throws -> Int32 {
        switch upstream {
        case .mihomo(let tunnel):
            return try dialViaSocks5(
                proxyHost: tunnel.host,
                proxyPort: tunnel.port,
                username: tunnel.username.isEmpty ? nil : tunnel.username,
                password: tunnel.password.isEmpty ? nil : tunnel.password,
                target: target
            )
        case .socks5Proxy(let host, let port, let username, let password):
            return try dialViaSocks5(
                proxyHost: host,
                proxyPort: port,
                username: username,
                password: password,
                target: target
            )
        case .httpProxy(let host, let port, let username, let password):
            return try dialViaHTTPConnect(
                proxyHost: host,
                proxyPort: port,
                username: username,
                password: password,
                target: target
            )
        case .directTarget:
            return try connectTCP(host: target.host, port: target.port, timeoutSeconds: 15)
        }
    }

    private func dialViaSocks5(
        proxyHost: String,
        proxyPort: UInt16,
        username: String?,
        password: String?,
        target: Destination
    ) throws -> Int32 {
        let fd = try connectTCP(host: proxyHost, port: proxyPort, timeoutSeconds: 15)
        setSocketTimeout(fd, seconds: 15)

        do {
            let hasAuth = (username?.isEmpty == false) || (password?.isEmpty == false)
            let method: UInt8 = hasAuth ? 0x02 : 0x00
            guard writeAll(fd: fd, bytes: [0x05, 0x01, method]) else {
                throw NSError(domain: "LocalProxyRouter", code: 10, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 握手发送失败"])
            }
            var reply = [UInt8](repeating: 0, count: 2)
            guard readExact(fd: fd, into: &reply), reply == [0x05, method] else {
                throw NSError(domain: "LocalProxyRouter", code: 11, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 认证方式不匹配"])
            }

            if hasAuth {
                let uBytes = Array((username ?? "").utf8)
                let pBytes = Array((password ?? "").utf8)
                guard uBytes.count <= 255, pBytes.count <= 255 else {
                    throw NSError(domain: "LocalProxyRouter", code: 12, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 凭据超长"])
                }
                var authReq: [UInt8] = [0x01, UInt8(uBytes.count)]
                authReq.append(contentsOf: uBytes)
                authReq.append(UInt8(pBytes.count))
                authReq.append(contentsOf: pBytes)
                guard writeAll(fd: fd, bytes: authReq) else {
                    throw NSError(domain: "LocalProxyRouter", code: 13, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 认证发送失败"])
                }
                var authReply = [UInt8](repeating: 0, count: 2)
                guard readExact(fd: fd, into: &authReply), authReply == [0x01, 0x00] else {
                    throw NSError(domain: "LocalProxyRouter", code: 14, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 认证被拒绝"])
                }
            }

            // Build SOCKS5 CONNECT request (sending domain name as ATYP=0x03 for remote DNS resolution!)
            var req: [UInt8] = [0x05, 0x01, 0x00]
            var v4 = in_addr()
            var v6 = in6_addr()
            if inet_pton(AF_INET, target.host, &v4) == 1 {
                req.append(0x01)
                withUnsafeBytes(of: &v4) { req.append(contentsOf: $0) }
            } else if inet_pton(AF_INET6, target.host, &v6) == 1 {
                req.append(0x04)
                withUnsafeBytes(of: &v6) { req.append(contentsOf: $0) }
            } else {
                let domainBytes = Array(target.host.utf8)
                guard !domainBytes.isEmpty, domainBytes.count <= 255 else {
                    throw NSError(domain: "LocalProxyRouter", code: 15, userInfo: [NSLocalizedDescriptionKey: "目标域名长度无效"])
                }
                req.append(0x03)
                req.append(UInt8(domainBytes.count))
                req.append(contentsOf: domainBytes)
            }
            req.append(UInt8((target.port >> 8) & 0xFF))
            req.append(UInt8(target.port & 0xFF))

            guard writeAll(fd: fd, bytes: req) else {
                throw NSError(domain: "LocalProxyRouter", code: 16, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 CONNECT 发送失败"])
            }

            var respHead = [UInt8](repeating: 0, count: 4)
            guard readExact(fd: fd, into: &respHead), respHead[0] == 0x05, respHead[1] == 0x00 else {
                throw NSError(domain: "LocalProxyRouter", code: 17, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 建连失败 (code \(respHead[1]))"])
            }
            let skipLen: Int
            switch respHead[3] {
            case 0x01: skipLen = 4
            case 0x04: skipLen = 16
            case 0x03:
                var lenByte: UInt8 = 0
                guard readExact(fd: fd, into: &lenByte, count: 1) else {
                    throw NSError(domain: "LocalProxyRouter", code: 18, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 响应截断"])
                }
                skipLen = Int(lenByte)
            default:
                throw NSError(domain: "LocalProxyRouter", code: 19, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 响应地址类型未知"])
            }
            var tail = [UInt8](repeating: 0, count: skipLen + 2)
            guard readExact(fd: fd, into: &tail) else {
                throw NSError(domain: "LocalProxyRouter", code: 20, userInfo: [NSLocalizedDescriptionKey: "上游 SOCKS5 尾部读取失败"])
            }
            return fd
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    private func dialViaHTTPConnect(
        proxyHost: String,
        proxyPort: UInt16,
        username: String?,
        password: String?,
        target: Destination
    ) throws -> Int32 {
        let fd = try connectTCP(host: proxyHost, port: proxyPort, timeoutSeconds: 15)
        setSocketTimeout(fd, seconds: 15)
        do {
            var authHeader = ""
            if let username, !username.isEmpty {
                let raw = "\(username):\(password ?? "")"
                let encoded = Data(raw.utf8).base64EncodedString()
                authHeader = "Proxy-Authorization: Basic \(encoded)\r\n"
            }
            let auth = target.authority
            let request = "CONNECT \(auth) HTTP/1.1\r\nHost: \(auth)\r\n\(authHeader)\r\n"
            guard writeAll(fd: fd, data: Data(request.utf8)) else {
                throw NSError(domain: "LocalProxyRouter", code: 21, userInfo: [NSLocalizedDescriptionKey: "上游 HTTP CONNECT 发送失败"])
            }
            var resp = Data()
            var byte: UInt8 = 0
            let marker = Data([0x0D, 0x0A, 0x0D, 0x0A])
            while resp.count < 16384 {
                guard readExact(fd: fd, into: &byte, count: 1) else {
                    throw NSError(domain: "LocalProxyRouter", code: 22, userInfo: [NSLocalizedDescriptionKey: "上游 HTTP CONNECT 响应截断"])
                }
                resp.append(byte)
                if resp.count >= 4 && resp.suffix(4) == marker {
                    break
                }
            }
            guard let firstLine = String(data: resp, encoding: .utf8)?.components(separatedBy: "\r\n").first,
                  firstLine.hasPrefix("HTTP/1."),
                  firstLine.contains(" 200") else {
                throw NSError(domain: "LocalProxyRouter", code: 23, userInfo: [NSLocalizedDescriptionKey: "上游 HTTP CONNECT 被拒绝"])
            }
            return fd
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    private func connectTCP(host: String, port: UInt16, timeoutSeconds: Int) throws -> Int32 {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = IPPROTO_TCP

        var resPtr: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &resPtr)
        guard status == 0, let firstAddr = resPtr else {
            throw NSError(domain: "LocalProxyRouter", code: 30, userInfo: [NSLocalizedDescriptionKey: "无法解析代理地址 \(host):\(port)"])
        }
        defer { freeaddrinfo(firstAddr) }

        var lastErrno: Int32 = ECONNREFUSED
        var curr: UnsafeMutablePointer<addrinfo>? = firstAddr
        while let info = curr {
            let fd = Darwin.socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if fd >= 0 {
                configureSocket(fd, isListener: false)
                // Non-blocking connect with poll timeout
                let flags = Darwin.fcntl(fd, F_GETFL, 0)
                _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
                let rc = Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
                var ok = (rc == 0)
                if !ok && errno == EINPROGRESS {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pollRC = Darwin.poll(&pfd, 1, Int32(timeoutSeconds * 1000))
                    if pollRC > 0 {
                        var soError: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len)
                        ok = (soError == 0)
                        if !ok { lastErrno = soError }
                    } else {
                        lastErrno = ETIMEDOUT
                    }
                } else if !ok {
                    lastErrno = errno
                }
                if ok {
                    _ = Darwin.fcntl(fd, F_SETFL, flags)
                    return fd
                }
                Darwin.close(fd)
            }
            curr = info.pointee.ai_next
        }
        throw NSError(
            domain: "LocalProxyRouter",
            code: 31,
            userInfo: [NSLocalizedDescriptionKey: "连接上游 \(host):\(port) 失败 (errno \(lastErrno))"]
        )
    }

    // MARK: - Bidirectional Half-Close TCP Relay (poll-based, zero thread explosion)

    private func relayBidirectional(clientFD: Int32, upstreamFD: Int32, initialToUpstream: Data, entry: RouteEntry) {
        var bufferedBytes: UInt64 = 0
        defer {
            if bufferedBytes > 0 {
                recordRelayedBytes(bufferedBytes, for: entry)
            }
        }

        if !initialToUpstream.isEmpty {
            guard writeAll(fd: upstreamFD, data: initialToUpstream) else { return }
            bufferedBytes &+= UInt64(initialToUpstream.count)
        }

        var clientReadOpen = true
        var upstreamReadOpen = true
        var buffer = [UInt8](repeating: 0, count: 32768)

        while clientReadOpen || upstreamReadOpen {
            var fds = [
                pollfd(fd: clientReadOpen ? clientFD : -1, events: Int16(POLLIN), revents: 0),
                pollfd(fd: upstreamReadOpen ? upstreamFD : -1, events: Int16(POLLIN), revents: 0)
            ]
            let rc = Darwin.poll(&fds, 2, 60_000)
            if rc < 0 {
                if errno == EINTR { continue }
                break
            }
            if rc == 0 {
                if bufferedBytes > 0 {
                    recordRelayedBytes(bufferedBytes, for: entry)
                    bufferedBytes = 0
                }
                continue
            }

            if clientReadOpen && (fds[0].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                let n = Darwin.recv(clientFD, &buffer, buffer.count, 0)
                if n > 0 {
                    if !writeAll(fd: upstreamFD, pointer: buffer, count: n) {
                        break
                    }
                    bufferedBytes &+= UInt64(n)
                } else if n == 0 {
                    clientReadOpen = false
                    Darwin.shutdown(upstreamFD, SHUT_WR)
                } else if errno != EINTR {
                    break
                }
            }

            if upstreamReadOpen && (fds[1].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                let n = Darwin.recv(upstreamFD, &buffer, buffer.count, 0)
                if n > 0 {
                    if !writeAll(fd: clientFD, pointer: buffer, count: n) {
                        break
                    }
                    bufferedBytes &+= UInt64(n)
                } else if n == 0 {
                    upstreamReadOpen = false
                    Darwin.shutdown(clientFD, SHUT_WR)
                } else if errno != EINTR {
                    break
                }
            }

            if bufferedBytes >= 65536 {
                recordRelayedBytes(bufferedBytes, for: entry)
                bufferedBytes = 0
            }
        }
    }

    // MARK: - Low-level Socket I/O Helpers

    private func setSocketTimeout(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    private func readExact(fd: Int32, into buffer: inout [UInt8]) -> Bool {
        let total = buffer.count
        var offset = 0
        while offset < total {
            let n = buffer.withUnsafeMutableBytes { raw in
                Darwin.recv(fd, raw.baseAddress!.advanced(by: offset), total - offset, 0)
            }
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return false }
            offset += n
        }
        return true
    }

    private func readExact(fd: Int32, into value: inout UInt8, count: Int) -> Bool {
        precondition(count == 1)
        while true {
            let n = withUnsafeMutableBytes(of: &value) { raw in
                Darwin.recv(fd, raw.baseAddress!, 1, 0)
            }
            if n < 0 && errno == EINTR { continue }
            return n == 1
        }
    }

    private func writeAll(fd: Int32, bytes: [UInt8]) -> Bool {
        writeAll(fd: fd, pointer: bytes, count: bytes.count)
    }

    private func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < data.count {
                let n = Darwin.send(fd, base.advanced(by: offset), data.count - offset, 0)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }

    private func writeAll(fd: Int32, pointer: [UInt8], count: Int) -> Bool {
        pointer.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < count {
                let n = Darwin.send(fd, base.advanced(by: offset), count - offset, 0)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }
}
