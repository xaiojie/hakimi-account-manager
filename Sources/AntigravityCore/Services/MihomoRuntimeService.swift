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
            return "未安装 Mihomo 代理内核，请先在「代理管理」中安装或导入内核"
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

/// Manages live Mihomo processes, per-node local mixed-port listeners, config sanitization,
/// node inspection, and native Mihomo REST delay testing.
public final class MihomoRuntimeService: @unchecked Sendable {
    public static let shared = MihomoRuntimeService()

    public static let defaultDelayTestURL = "https://www.gstatic.com/generate_204"
    private static let controlNodeTypes: Set<String> = [
        "direct", "reject", "rejectdrop", "pass", "compatible", "dns", "global"
    ]
    private static let groupNodeTypes: Set<String> = [
        "selector", "urltest", "fallback", "loadbalance", "relay"
    ]

    private final class RunningDaemon {
        let sourceId: UUID
        let configHash: Int
        let process: Process
        let runtimeDir: URL
        let controllerPort: UInt16
        let secret: String
        let nodePorts: [String: UInt16] // nodeName -> local 127.0.0.1 mixed port

        init(
            sourceId: UUID,
            configHash: Int,
            process: Process,
            runtimeDir: URL,
            controllerPort: UInt16,
            secret: String,
            nodePorts: [String: UInt16]
        ) {
            self.sourceId = sourceId
            self.configHash = configHash
            self.process = process
            self.runtimeDir = runtimeDir
            self.controllerPort = controllerPort
            self.secret = secret
            self.nodePorts = nodePorts
        }

        var isAlive: Bool {
            process.isRunning
        }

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
    private var daemons: [UUID: RunningDaemon] = [:]

    public init() {}

    deinit {
        shutdownAll()
    }

    /// Gracefully stop all running Mihomo daemons (called on app quit).
    public func shutdownAll() {
        let all: [RunningDaemon] = lock.withLock {
            let values = Array(daemons.values)
            daemons.removeAll()
            return values
        }
        for daemon in all {
            daemon.terminate()
        }
    }

    public func stopSource(_ sourceId: UUID) {
        let daemon: RunningDaemon? = lock.withLock {
            daemons.removeValue(forKey: sourceId)
        }
        daemon?.terminate()
    }

    // MARK: - Config Sanitization (YAML & JSON)

    /// Strips host-conflicting top-level keys from raw Clash/Mihomo YAML and prepends safe isolated runtime settings.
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
            return try JSONSerialization.data(withJSONObject: jsonObj)
        }

        // Clash/Mihomo YAML path: strip only conflicting top-level blocks while preserving
        // `proxies:`, `proxy-groups:`, `proxy-providers:`, YAML anchors, reality/tls options byte-for-byte.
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

    /// Launches a short-lived Mihomo process with the given config and queries `/proxies`
    /// to get the authoritative list of nodes & proxy groups parsed by Mihomo itself.
    public func inspectNodes(
        rawConfigText: String,
        isJSON: Bool,
        binaryPath: String
    ) async throws -> [MihomoNode] {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw MihomoRuntimeError.engineMissing
        }
        let ctrlPort = try allocateFreeLoopbackPort()
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let configData = try Self.buildRuntimeConfig(
            rawConfigText: rawConfigText,
            isJSON: isJSON,
            controllerPort: ctrlPort,
            secret: secret,
            nodeListeners: []
        )

        let daemon = try await startDaemon(
            sourceId: UUID(),
            configHash: 0,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            nodePorts: [:]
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

        // Preserve order from GLOBAL.all if Mihomo provides it
        let globalOrder: [String] = (proxiesMap["GLOBAL"]?["all"] as? [String]) ?? []
        let orderIndex = Dictionary(uniqueKeysWithValues: globalOrder.enumerated().map { ($1, $0) })

        var nodes: [MihomoNode] = []
        for (name, detail) in proxiesMap {
            if name == "GLOBAL" || name == "DIRECT" || name == "REJECT" || name == "REJECT-DROP" || name == "PASS" || name == "COMPATIBLE" {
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
                return !lhs.isGroup // show leaf nodes first, then groups
            }
            let li = orderIndex[lhs.name] ?? Int.max
            let ri = orderIndex[rhs.name] ?? Int.max
            if li != ri { return li < ri }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return nodes
    }

    // MARK: - Ensure Live Local Proxy URL for a Bound Node

    /// Ensures a live Mihomo daemon is running for `source` with a local mixed-port listener bound to `nodeName`,
    /// returning `http://127.0.0.1:<port>` (which supports both HTTP CONNECT and SOCKS5 on the same port).
    public func ensureLocalProxyURL(
        source: MihomoProxySource,
        nodeName: String,
        binaryPath: String
    ) async throws -> String {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw MihomoRuntimeError.engineMissing
        }
        let configHash = source.rawConfigText.hashValue

        // Fast path: already running with a listener for this exact nodeName & config
        let existing: (alive: Bool, port: UInt16?, existingNodes: [String: UInt16]) = lock.withLock {
            guard let daemon = daemons[source.id], daemon.isAlive, daemon.configHash == configHash else {
                return (false, nil, [:])
            }
            return (true, daemon.nodePorts[nodeName], daemon.nodePorts)
        }
        if existing.alive, let port = existing.port {
            return "http://127.0.0.1:\(port)"
        }

        // Preserve any already-allocated node names for this source so concurrent accounts share one Mihomo process
        var neededNodes = Set(existing.existingNodes.keys)
        neededNodes.insert(nodeName)

        var listeners: [(nodeName: String, port: UInt16)] = []
        var portMap: [String: UInt16] = [:]
        for name in neededNodes.sorted() {
            let port = try allocateFreeLoopbackPort()
            listeners.append((name, port))
            portMap[name] = port
        }

        let ctrlPort = try allocateFreeLoopbackPort()
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let configData = try Self.buildRuntimeConfig(
            rawConfigText: source.rawConfigText,
            isJSON: source.configIsJSON,
            controllerPort: ctrlPort,
            secret: secret,
            nodeListeners: listeners
        )

        let newDaemon = try await startDaemon(
            sourceId: source.id,
            configHash: configHash,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            nodePorts: portMap
        )

        let oldDaemon: RunningDaemon? = lock.withLock {
            let prev = daemons[source.id]
            daemons[source.id] = newDaemon
            return prev
        }
        oldDaemon?.terminate()

        guard let assignedPort = portMap[nodeName] else {
            throw MihomoRuntimeError.nodeNotFound(nodeName)
        }
        return "http://127.0.0.1:\(assignedPort)"
    }

    // MARK: - Native Mihomo Delay Test

    /// Measures real end-to-end delay through Mihomo's controller `/proxies/{name}/delay`.
    public func testNodeDelay(
        source: MihomoProxySource,
        nodeName: String,
        binaryPath: String,
        timeoutMs: Int = 5000
    ) async throws -> Int {
        let controller = try await ensureControllerRunning(source: source, binaryPath: binaryPath)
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

    private func ensureControllerRunning(
        source: MihomoProxySource,
        binaryPath: String
    ) async throws -> (port: UInt16, secret: String) {
        let configHash = source.rawConfigText.hashValue
        let existing: (port: UInt16, secret: String)? = lock.withLock {
            guard let daemon = daemons[source.id], daemon.isAlive, daemon.configHash == configHash else {
                return nil
            }
            return (daemon.controllerPort, daemon.secret)
        }
        if let existing {
            return existing
        }

        let ctrlPort = try allocateFreeLoopbackPort()
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let configData = try Self.buildRuntimeConfig(
            rawConfigText: source.rawConfigText,
            isJSON: source.configIsJSON,
            controllerPort: ctrlPort,
            secret: secret,
            nodeListeners: []
        )
        let daemon = try await startDaemon(
            sourceId: source.id,
            configHash: configHash,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            nodePorts: [:]
        )
        let oldDaemon: RunningDaemon? = lock.withLock {
            let prev = daemons[source.id]
            daemons[source.id] = daemon
            return prev
        }
        oldDaemon?.terminate()
        return (ctrlPort, secret)
    }

    // MARK: - Process Spawn & Controller HTTP

    private func startDaemon(
        sourceId: UUID,
        configHash: Int,
        binaryPath: String,
        configData: Data,
        controllerPort: UInt16,
        secret: String,
        nodePorts: [String: UInt16]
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

        // Write config via stdin and close stdin so Mihomo reads EOF and starts immediately
        stdinPipe.fileHandleForWriting.write(configData)
        try? stdinPipe.fileHandleForWriting.close()

        let daemon = RunningDaemon(
            sourceId: sourceId,
            configHash: configHash,
            process: proc,
            runtimeDir: runtimeDir,
            controllerPort: controllerPort,
            secret: secret,
            nodePorts: nodePorts
        )

        // Poll external-controller `/version` until ready (up to 6s)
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
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                return daemon
            }
            try? await Task.sleep(for: .milliseconds(120))
        }

        stderrPipe.fileHandleForReading.readabilityHandler = nil
        let errText = String(data: stderrBox.snapshot(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        daemon.terminate()
        throw MihomoRuntimeError.startupFailed(errText.isEmpty ? "等待 Mihomo 控制器就绪超时" : String(errText.prefix(300)))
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
        config.connectionProxyDictionary = [:] // never proxy localhost controller requests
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

    /// Allocates an available ephemeral TCP port on 127.0.0.1.
    private func allocateFreeLoopbackPort() throws -> UInt16 {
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
