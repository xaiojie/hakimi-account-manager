import Darwin
import Foundation

public enum MihomoRuntimeError: LocalizedError {
    case engineMissing
    case portAllocationFailed
    case startupFailed(String)
    case controllerRequestFailed(String)
    case nodeNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .engineMissing:
            return "未安装 Mihomo 代理内核，请先在「Mihomo 代理」中安装或导入内核"
        case .portAllocationFailed:
            return "无法分配本地空闲端口"
        case .startupFailed(let msg):
            return "Mihomo 启动失败：\(msg)"
        case .controllerRequestFailed(let msg):
            return "Mihomo 控制器请求失败：\(msg)"
        case .nodeNotFound(let name):
            return "订阅中未找到节点：\(name)"
        }
    }
}

/// Manages isolated Mihomo tunnels with STABLE deterministic local ports per (sourceId, nodeName).
/// - Each bound (sourceId, nodeName) gets its own dedicated Mihomo process + stable `mixed-port`,
///   so testing delays or switching another account NEVER restarts or breaks an already-launched Antigravity window!
/// - Uses `AGY_EXIT` select group + `MATCH,AGY_EXIT` (matching Cockpit Tools' `mixed-port` routing) for JSON configs,
///   and dedicated `listeners` for raw YAML configs.
public final class MihomoRuntimeService: @unchecked Sendable {
    public static let shared = MihomoRuntimeService()

    public static let defaultDelayTestURL = "https://www.gstatic.com/generate_204"
    private static let controlNodeTypes: Set<String> = [
        "direct", "reject", "rejectdrop", "pass", "compatible", "dns", "global"
    ]
    private static let groupNodeTypes: Set<String> = [
        "selector", "urltest", "fallback", "loadbalance", "relay"
    ]

    private struct TunnelKey: Hashable {
        let sourceId: UUID
        let nodeName: String
    }

    private final class RunningDaemon {
        let configHash: Int
        let process: Process
        let runtimeDir: URL
        let controllerPort: UInt16
        let secret: String
        let proxyPort: UInt16?

        init(
            configHash: Int,
            process: Process,
            runtimeDir: URL,
            controllerPort: UInt16,
            secret: String,
            proxyPort: UInt16?
        ) {
            self.configHash = configHash
            self.process = process
            self.runtimeDir = runtimeDir
            self.controllerPort = controllerPort
            self.secret = secret
            self.proxyPort = proxyPort
        }

        var isAlive: Bool { process.isRunning }

        func terminate() {
            if process.isRunning {
                process.terminate()
                let deadline = Date().addingTimeInterval(1.0)
                while process.isRunning && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.05)
                }
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            try? FileManager.default.removeItem(at: runtimeDir)
        }
    }

    private let lock = NSLock()
    /// Dedicated long-lived tunnels keyed by (sourceId, nodeName) — NEVER touched by delay tests.
    private var tunnels: [TunnelKey: RunningDaemon] = [:]
    /// Separate lightweight controller daemons solely for delay testing / inspection.
    private var controllers: [UUID: RunningDaemon] = [:]

    public init() {}

    deinit {
        shutdownAll()
    }

    /// Gracefully stop all running Mihomo daemons (called on app quit / SIGTERM).
    public func shutdownAll() {
        let all: [RunningDaemon] = lock.withLock {
            let list = Array(tunnels.values) + Array(controllers.values)
            tunnels.removeAll()
            controllers.removeAll()
            return list
        }
        for daemon in all {
            daemon.terminate()
        }
    }

    public func stopSource(_ sourceId: UUID) {
        let doomed: [RunningDaemon] = lock.withLock {
            var list: [RunningDaemon] = []
            for key in Array(tunnels.keys) where key.sourceId == sourceId {
                if let d = tunnels.removeValue(forKey: key) {
                    list.append(d)
                }
            }
            if let c = controllers.removeValue(forKey: sourceId) {
                list.append(c)
            }
            return list
        }
        for d in doomed {
            d.terminate()
        }
    }

    /// Returns the currently live local port for a given (sourceId, nodeName), if running.
    public func activeTunnelPort(sourceId: UUID, nodeName: String) -> UInt16? {
        lock.withLock {
            let key = TunnelKey(sourceId: sourceId, nodeName: nodeName)
            guard let daemon = tunnels[key], daemon.isAlive else { return nil }
            return daemon.proxyPort
        }
    }

    /// Deterministic preferred port in 43200...48999 for a (sourceId, nodeName) pair so
    /// restarting Antigravity Lite automatically re-binds the exact same port for running Antigravity windows.
    public static func preferredPort(sourceId: UUID, nodeName: String) -> UInt16 {
        var hash: UInt64 = 14695981039346656037
        for byte in (sourceId.uuidString + "::" + nodeName).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return UInt16(43200 + (hash % 5800))
    }

    // MARK: - Config Builder (YAML & JSON)

    public static func buildRuntimeConfig(
        rawConfigText: String,
        isJSON: Bool,
        controllerPort: UInt16,
        secret: String,
        nodeListeners: [(nodeName: String, port: UInt16)]
    ) throws -> Data {
        if isJSON,
           let rawData = rawConfigText.data(using: .utf8),
           var jsonObj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] {
            for key in [
                "port", "socks-port", "redir-port", "tproxy-port", "mixed-port",
                "external-controller", "external-controller-tls", "external-controller-unix",
                "secret", "allow-lan", "bind-address", "tun", "dns", "listeners",
                "rules", "rule-providers", "mode", "profile", "sniffer", "geo-auto-update",
                "find-process-mode", "log-level"
            ] {
                jsonObj.removeValue(forKey: key)
            }
            jsonObj["allow-lan"] = false
            jsonObj["bind-address"] = "127.0.0.1"
            jsonObj["mode"] = "rule"
            jsonObj["log-level"] = "warning"
            jsonObj["ipv6"] = true
            jsonObj["find-process-mode"] = "off"
            jsonObj["geo-auto-update"] = false
            jsonObj["external-controller"] = "127.0.0.1:\(controllerPort)"
            jsonObj["secret"] = secret
            jsonObj["profile"] = ["store-selected": false, "store-fake-ip": false]
            jsonObj["tun"] = ["enable": false]
            jsonObj["sniffer"] = ["enable": false]
            jsonObj["dns"] = ["enable": false]

            if let single = nodeListeners.first, nodeListeners.count == 1 {
                // Exact Cockpit Tools pattern: native `mixed-port` + dedicated `AGY_EXIT` select group + `MATCH,AGY_EXIT`.
                // Guarantees 100% of HTTP CONNECT, SOCKS5, TCP, and UDP traffic routes through the chosen node!
                let exitGroupName = uniqueExitGroupName(in: jsonObj)
                var groups = (jsonObj["proxy-groups"] as? [[String: Any]]) ?? []
                groups.append([
                    "name": exitGroupName,
                    "type": "select",
                    "proxies": [single.nodeName]
                ])
                jsonObj["proxy-groups"] = groups
                jsonObj["mixed-port"] = Int(single.port)
                jsonObj["rules"] = ["MATCH,\(exitGroupName)"]
            } else {
                jsonObj["rules"] = ["MATCH,DIRECT"]
                if !nodeListeners.isEmpty {
                    jsonObj["listeners"] = nodeListeners.enumerated().map { idx, item in
                        [
                            "name": "in-\(idx)-\(item.port)",
                            "type": "mixed",
                            "port": Int(item.port),
                            "listen": "127.0.0.1",
                            "proxy": item.nodeName
                        ] as [String: Any]
                    }
                }
            }
            return try JSONSerialization.data(withJSONObject: jsonObj)
        }

        // Clash/Mihomo YAML path: strip conflicting top-level blocks while preserving proxies/groups/anchors byte-for-byte.
        let cleanedYAML = stripConflictingTopLevelYAMLKeys(rawConfigText)
        var headerLines: [String] = [
            "allow-lan: false",
            "bind-address: 127.0.0.1",
            "mode: rule",
            "log-level: warning",
            "ipv6: true",
            "find-process-mode: off",
            "geo-auto-update: false",
            "external-controller: \"127.0.0.1:\(controllerPort)\"",
            "secret: \"\(secret)\"",
            "profile:",
            "  store-selected: false",
            "  store-fake-ip: false",
            "tun:",
            "  enable: false",
            "sniffer:",
            "  enable: false",
            "dns:",
            "  enable: false",
            "rules:",
            "  - MATCH,DIRECT"
        ]
        if !nodeListeners.isEmpty {
            headerLines.append("listeners:")
            for (idx, item) in nodeListeners.enumerated() {
                let escapedProxy = yamlDoubleQuoted(item.nodeName)
                headerLines.append("  - name: \"in-\(idx)-\(item.port)\"")
                headerLines.append("    type: mixed")
                headerLines.append("    port: \(item.port)")
                headerLines.append("    listen: 127.0.0.1")
                headerLines.append("    proxy: \(escapedProxy)")
            }
        }
        let combined = headerLines.joined(separator: "\n") + "\n" + cleanedYAML + "\n"
        return Data(combined.utf8)
    }

    private static func uniqueExitGroupName(in jsonObj: [String: Any]) -> String {
        var existingNames = Set<String>()
        for key in ["proxies", "proxy-groups"] {
            if let list = jsonObj[key] as? [[String: Any]] {
                for item in list {
                    if let name = item["name"] as? String {
                        existingNames.insert(name)
                    }
                }
            }
        }
        var candidate = "AGY_EXIT"
        while existingNames.contains(candidate) {
            candidate.append("_")
        }
        return candidate
    }

    public static func stripConflictingTopLevelYAMLKeys(_ yaml: String) -> String {
        let strippedKeys: Set<String> = [
            "port", "socks-port", "redir-port", "tproxy-port", "mixed-port",
            "external-controller", "external-controller-tls", "external-controller-unix",
            "external-ui", "external-ui-url", "secret",
            "allow-lan", "bind-address", "mode", "log-level", "ipv6",
            "find-process-mode", "geo-auto-update", "geodata-mode",
            "tun", "dns", "sniffer", "profile", "listeners", "rules", "rule-providers",
            "script", "hosts", "ebpf", "experimental"
        ]

        let cleanInput = yaml.hasPrefix("\u{FEFF}") ? String(yaml.dropFirst()) : yaml
        let lines = cleanInput.components(separatedBy: .newlines)
        var result: [String] = []
        var skippingBlock = false

        for line in lines {
            let isTopLevel = !line.isEmpty && !line.hasPrefix(" ") && !line.hasPrefix("\t") && !line.hasPrefix("#") && !line.hasPrefix("-")
            if isTopLevel {
                if let colonIdx = line.firstIndex(of: ":") {
                    let key = String(line[..<colonIdx])
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                        .lowercased()
                    if strippedKeys.contains(key) {
                        skippingBlock = true
                        continue
                    } else {
                        skippingBlock = false
                    }
                } else {
                    skippingBlock = false
                }
            }
            if !skippingBlock {
                result.append(line)
            }
        }
        return result.joined(separator: "\n")
    }

    private static func yamlDoubleQuoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    // MARK: - Inspect Subscription via Native Mihomo

    public func inspectNodes(
        rawConfigText: String,
        isJSON: Bool,
        binaryPath: String
    ) async throws -> [MihomoNode] {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw MihomoRuntimeError.engineMissing
        }
        let ctrlPort = try allocateFreeLoopbackPort(preferred: nil)
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let configData = try Self.buildRuntimeConfig(
            rawConfigText: rawConfigText,
            isJSON: isJSON,
            controllerPort: ctrlPort,
            secret: secret,
            nodeListeners: []
        )

        let daemon = try await startDaemon(
            configHash: 0,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            proxyPort: nil
        )
        defer { daemon.terminate() }

        let proxiesJSON = try await controllerGET(
            port: ctrlPort,
            secret: secret,
            path: "/proxies",
            timeout: 8
        )
        return Self.parseControllerProxiesResponse(proxiesJSON)
    }

    public static func parseControllerProxiesResponse(_ json: [String: Any]) -> [MihomoNode] {
        guard let proxiesMap = json["proxies"] as? [String: [String: Any]] else {
            return []
        }

        let globalOrder: [String] = (proxiesMap["GLOBAL"]?["all"] as? [String]) ?? []
        let orderIndex = Dictionary(uniqueKeysWithValues: globalOrder.enumerated().map { ($1, $0) })

        var nodes: [MihomoNode] = []
        for (name, detail) in proxiesMap {
            if name == "GLOBAL" || name == "DIRECT" || name == "REJECT" || name == "REJECT-DROP" || name == "PASS" || name == "COMPATIBLE" || name.hasPrefix("AGY_EXIT") {
                continue
            }
            let typeRaw = (detail["type"] as? String) ?? "unknown"
            let lowerType = typeRaw.lowercased()
            if controlNodeTypes.contains(lowerType) {
                continue
            }
            let isGroup = groupNodeTypes.contains(lowerType)
            nodes.append(MihomoNode(name: name, protocolType: typeRaw, isGroup: isGroup))
        }

        nodes.sort { lhs, rhs in
            if lhs.isGroup != rhs.isGroup {
                return !lhs.isGroup
            }
            let li = orderIndex[lhs.name] ?? Int.max
            let ri = orderIndex[rhs.name] ?? Int.max
            if li != ri { return li < ri }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return nodes
    }

    // MARK: - Ensure Stable Dedicated Local Proxy Tunnel for a Bound Node

    /// Starts (or reuses) a dedicated Mihomo tunnel on a stable local port for `(source.id, nodeName)`.
    /// NEVER disturbed by delay tests or other nodes!
    public func ensureLocalProxyURL(
        source: MihomoProxySource,
        nodeName: String,
        binaryPath: String
    ) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw MihomoRuntimeError.engineMissing
        }
        let key = TunnelKey(sourceId: source.id, nodeName: nodeName)
        let configHash = source.rawConfigText.hashValue

        // Fast path: dedicated tunnel for this exact (source, node) is already running!
        let existingPort: UInt16? = lock.withLock {
            guard let daemon = tunnels[key], daemon.isAlive, daemon.configHash == configHash else {
                return nil
            }
            return daemon.proxyPort
        }
        if let existingPort {
            return "http://127.0.0.1:\(existingPort)"
        }

        // Try deterministic preferred port first so restarting Antigravity Lite keeps the exact same port
        let preferred = Self.preferredPort(sourceId: source.id, nodeName: nodeName)
        let proxyPort = try allocateFreeLoopbackPort(preferred: preferred)
        let ctrlPort = try allocateFreeLoopbackPort(preferred: nil)
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")

        let configData = try Self.buildRuntimeConfig(
            rawConfigText: source.rawConfigText,
            isJSON: source.configIsJSON,
            controllerPort: ctrlPort,
            secret: secret,
            nodeListeners: [(nodeName: nodeName, port: proxyPort)]
        )

        let newDaemon = try await startDaemon(
            configHash: configHash,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            proxyPort: proxyPort
        )

        let oldDaemon: RunningDaemon? = lock.withLock {
            let prev = tunnels[key]
            tunnels[key] = newDaemon
            return prev
        }
        oldDaemon?.terminate()

        return "http://127.0.0.1:\(proxyPort)"
    }

    // MARK: - Native Mihomo Delay Test (Isolated from Active Tunnels!)

    public func testNodeDelay(
        source: MihomoProxySource,
        nodeName: String,
        binaryPath: String,
        timeoutMs: Int = 5000
    ) async throws -> Int {
        let controller = try await ensureDelayControllerRunning(source: source, binaryPath: binaryPath)
        let encodedName = nodeName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? nodeName
        let encodedURL = Self.defaultDelayTestURL.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? Self.defaultDelayTestURL
        let path = "/proxies/\(encodedName)/delay?url=\(encodedURL)&timeout=\(timeoutMs)"
        let response = try await controllerGET(
            port: controller.port,
            secret: controller.secret,
            path: path,
            timeout: Double(timeoutMs) / 1000.0 + 3.0
        )
        if let delay = response["delay"] as? Int, delay > 0 {
            return delay
        }
        let message = (response["message"] as? String) ?? "节点超时或不可达"
        throw MihomoRuntimeError.controllerRequestFailed(message)
    }

    private func ensureDelayControllerRunning(
        source: MihomoProxySource,
        binaryPath: String
    ) async throws -> (port: UInt16, secret: String) {
        let configHash = source.rawConfigText.hashValue
        let existing: (port: UInt16, secret: String)? = lock.withLock {
            guard let daemon = controllers[source.id], daemon.isAlive, daemon.configHash == configHash else {
                return nil
            }
            return (daemon.controllerPort, daemon.secret)
        }
        if let existing {
            return existing
        }

        let ctrlPort = try allocateFreeLoopbackPort(preferred: nil)
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let configData = try Self.buildRuntimeConfig(
            rawConfigText: source.rawConfigText,
            isJSON: source.configIsJSON,
            controllerPort: ctrlPort,
            secret: secret,
            nodeListeners: []
        )
        let daemon = try await startDaemon(
            configHash: configHash,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            proxyPort: nil
        )
        let oldDaemon: RunningDaemon? = lock.withLock {
            let prev = controllers[source.id]
            controllers[source.id] = daemon
            return prev
        }
        oldDaemon?.terminate()
        return (ctrlPort, secret)
    }

    // MARK: - Process Spawn & Controller HTTP

    private func startDaemon(
        configHash: Int,
        binaryPath: String,
        configData: Data,
        controllerPort: UInt16,
        secret: String,
        proxyPort: UInt16?
    ) async throws -> RunningDaemon {
        let fm = FileManager.default
        let runtimeDir = fm.temporaryDirectory
            .appendingPathComponent("agylite-mihomo-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: runtimeDir.path)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["-f", "-", "-d", runtimeDir.path]
        proc.currentDirectoryURL = runtimeDir

        var env = ProcessInfo.processInfo.environment
        for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "all_proxy", "no_proxy"] {
            env.removeValue(forKey: key)
        }
        for key in env.keys where key.uppercased().hasPrefix("CLASH_") || key.uppercased().hasPrefix("MIHOMO_") {
            env.removeValue(forKey: key)
        }
        proc.environment = env

        let stdinPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = Pipe()
        proc.standardError = stderrPipe

        let stderrBox = SafeDataBox()
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty {
                stderrBox.append(chunk)
            }
        }

        do {
            try proc.run()
        } catch {
            try? fm.removeItem(at: runtimeDir)
            throw MihomoRuntimeError.startupFailed(error.localizedDescription)
        }

        stdinPipe.fileHandleForWriting.write(configData)
        try? stdinPipe.fileHandleForWriting.close()

        let daemon = RunningDaemon(
            configHash: configHash,
            process: proc,
            runtimeDir: runtimeDir,
            controllerPort: controllerPort,
            secret: secret,
            proxyPort: proxyPort
        )

        // Poll external-controller `/version` AND verify proxyPort is accepting TCP connections
        let deadline = Date().addingTimeInterval(6.0)
        while Date() < deadline {
            if !proc.isRunning {
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let errText = String(data: stderrBox.snapshot(), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                daemon.terminate()
                throw MihomoRuntimeError.startupFailed(errText.isEmpty ? "内核提前退出 (exit \(proc.terminationStatus))" : String(errText.prefix(300)))
            }
            if (try? await controllerGET(port: controllerPort, secret: secret, path: "/version", timeout: 1.0)) != nil {
                if let proxyPort {
                    if isLoopbackPortAccepting(proxyPort) {
                        stderrPipe.fileHandleForReading.readabilityHandler = nil
                        return daemon
                    }
                } else {
                    stderrPipe.fileHandleForReading.readabilityHandler = nil
                    return daemon
                }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }

        stderrPipe.fileHandleForReading.readabilityHandler = nil
        let errText = String(data: stderrBox.snapshot(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        daemon.terminate()
        throw MihomoRuntimeError.startupFailed(errText.isEmpty ? "等待 Mihomo 代理端口就绪超时" : String(errText.prefix(300)))
    }

    private func isLoopbackPortAccepting(_ port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                Darwin.connect(fd, ptr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    private func controllerGET(
        port: UInt16,
        secret: String,
        path: String,
        timeout: TimeInterval
    ) async throws -> [String: Any] {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(path)") else {
            throw MihomoRuntimeError.controllerRequestFailed("无效路径 \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")

        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 1
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MihomoRuntimeError.controllerRequestFailed("非 HTTP 响应")
        }
        let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200...299).contains(http.statusCode) else {
            let msg = (parsed["message"] as? String) ?? "HTTP \(http.statusCode)"
            throw MihomoRuntimeError.controllerRequestFailed(msg)
        }
        return parsed
    }

    private func allocateFreeLoopbackPort(preferred: UInt16?) throws -> UInt16 {
        if let preferred, canBindLoopbackPort(preferred) {
            return preferred
        }
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw MihomoRuntimeError.portAllocationFailed }
        defer { Darwin.close(fd) }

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
        guard bindRes == 0 else { throw MihomoRuntimeError.portAllocationFailed }

        var boundAddr = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                Darwin.getsockname(fd, ptr, &len)
            }
        }
        guard nameRes == 0 else { throw MihomoRuntimeError.portAllocationFailed }
        return UInt16(bigEndian: boundAddr.sin_port)
    }

    private func canBindLoopbackPort(_ port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                Darwin.bind(fd, ptr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }
}

private final class SafeDataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()

    func append(_ chunk: Data) {
        lock.lock()
        if data.count < 16384 {
            data.append(chunk)
        }
        lock.unlock()
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}
