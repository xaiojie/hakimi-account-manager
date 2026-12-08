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
            return "未安装 Mihomo 代理内核，请先在「代理」中安装或导入内核"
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

/// Internal authenticated Mihomo upstream tunnel consumed by `LocalProxyRouter`.
public struct MihomoUpstreamTunnel: Sendable, Equatable {
    public let host: String
    public let port: UInt16
    public let username: String
    public let password: String

    public init(host: String = "127.0.0.1", port: UInt16, username: String, password: String) {
        self.host = host
        self.port = port
        self.username = username
        self.password = password
    }

    public var socks5hURL: String {
        if username.isEmpty {
            return "socks5h://\(host):\(port)"
        }
        return "socks5h://\(username):\(password)@\(host):\(port)"
    }
}

/// Manages isolated Mihomo upstream tunnels per `(sourceId, nodeName)`.
/// - Continuously drains BOTH `stdout` and `stderr` for the entire process lifetime so Mihomo
///   can NEVER deadlock on macOS's 64 KB pipe buffer.
/// - Normalizes BOTH YAML and JSON subscriptions onto native `mixed-port` + dedicated `AGY_EXIT`
///   select group + `MATCH,AGY_EXIT`, with self-contained DoH DNS (zero `GeoSite.dat` downloads)
///   and real SOCKS5 handshake readiness verification (matching Cockpit Tools).
public final class MihomoRuntimeService: @unchecked Sendable {
    public static let shared = MihomoRuntimeService()

    public static let defaultDelayTestURL = "https://www.gstatic.com/generate_204"
    private static let controlNodeTypes: Set<String> = [
        "direct", "reject", "rejectdrop", "pass", "passrule", "pass-rule", "compatible", "dns", "global"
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
        let authUsername: String
        let authPassword: String
        let stdoutPipe: Pipe
        let stderrPipe: Pipe
        let logBox: BoundedLogBuffer

        init(
            configHash: Int,
            process: Process,
            runtimeDir: URL,
            controllerPort: UInt16,
            secret: String,
            proxyPort: UInt16?,
            authUsername: String,
            authPassword: String,
            stdoutPipe: Pipe,
            stderrPipe: Pipe,
            logBox: BoundedLogBuffer
        ) {
            self.configHash = configHash
            self.process = process
            self.runtimeDir = runtimeDir
            self.controllerPort = controllerPort
            self.secret = secret
            self.proxyPort = proxyPort
            self.authUsername = authUsername
            self.authPassword = authPassword
            self.stdoutPipe = stdoutPipe
            self.stderrPipe = stderrPipe
            self.logBox = logBox
        }

        var isAlive: Bool { process.isRunning }

        func terminate() {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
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
            try? stdoutPipe.fileHandleForReading.close()
            try? stderrPipe.fileHandleForReading.close()
            try? FileManager.default.removeItem(at: runtimeDir)
        }
    }

    private let lock = NSLock()
    /// Dedicated long-lived upstream tunnels keyed by `(sourceId, nodeName)` — NEVER touched by delay tests.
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

    /// Returns the currently live internal Mihomo port for a given `(sourceId, nodeName)`, if running.
    public func activeTunnelPort(sourceId: UUID, nodeName: String) -> UInt16? {
        lock.withLock {
            let key = TunnelKey(sourceId: sourceId, nodeName: nodeName)
            guard let daemon = tunnels[key], daemon.isAlive else { return nil }
            return daemon.proxyPort
        }
    }

    /// Returns recent stdout/stderr diagnostics from the active Mihomo tunnel (if any).
    public func recentTunnelLogs(sourceId: UUID, nodeName: String) -> String {
        lock.withLock {
            let key = TunnelKey(sourceId: sourceId, nodeName: nodeName)
            return tunnels[key]?.logBox.snapshotText() ?? ""
        }
    }

    /// Deterministic preferred port in 43200...48999 for a `(sourceId, nodeName)` pair.
    public static func preferredPort(sourceId: UUID, nodeName: String) -> UInt16 {
        var hash: UInt64 = 14695981039346656037
        for byte in (sourceId.uuidString + "::" + nodeName).utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return UInt16(43200 + (hash % 5800))
    }

    // MARK: - Unified Runtime Config Builder (Both JSON & YAML use mixed-port + AGY_EXIT + MATCH,AGY_EXIT)

    public static func buildRuntimeConfig(
        rawConfigText: String,
        isJSON: Bool,
        controllerPort: UInt16,
        secret: String,
        nodeListeners: [(nodeName: String, port: UInt16)],
        targetNodeIsGroup: Bool = false,
        authentication: (username: String, password: String)? = nil
    ) throws -> Data {
        if isJSON,
           let rawData = rawConfigText.data(using: .utf8),
           var jsonObj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] {
            for key in [
                "port", "socks-port", "redir-port", "tproxy-port", "mixed-port",
                "external-controller", "external-controller-tls", "external-controller-unix",
                "external-controller-pipe", "external-ui", "external-ui-url", "external-ui-name",
                "secret", "authentication", "skip-auth-prefixes",
                "allow-lan", "bind-address", "tun", "dns", "listeners", "tunnels",
                "rules", "rule-providers", "sub-rules", "mode", "profile", "sniffer",
                "geo-auto-update", "geodata-mode", "geox-url", "find-process-mode",
                "log-level", "iptables", "ebpf", "script", "experimental"
            ] {
                jsonObj.removeValue(forKey: key)
            }
            jsonObj["allow-lan"] = false
            jsonObj["bind-address"] = "127.0.0.1"
            jsonObj["mode"] = "rule"
            jsonObj["log-level"] = "warning"
            jsonObj["ipv6"] = true
            jsonObj["tcp-concurrent"] = true
            jsonObj["find-process-mode"] = "off"
            jsonObj["geo-auto-update"] = false
            jsonObj["external-controller"] = "127.0.0.1:\(controllerPort)"
            jsonObj["secret"] = secret
            jsonObj["profile"] = ["store-selected": false, "store-fake-ip": false]
            jsonObj["tun"] = ["enable": false]
            jsonObj["sniffer"] = ["enable": false]
            jsonObj["dns"] = safeSelfContainedDNSJSON()
            if let auth = authentication, !auth.username.isEmpty {
                jsonObj["authentication"] = ["\(auth.username):\(auth.password)"]
                jsonObj["skip-auth-prefixes"] = []
            } else {
                jsonObj["authentication"] = []
            }

            if let single = nodeListeners.first, nodeListeners.count == 1 {
                let exitGroupName = uniqueExitGroupName(in: jsonObj)
                let hasProviders = (jsonObj["proxy-providers"] as? [String: Any])?.isEmpty == false
                // Strip noisy background url-test/fallback groups when routing directly to a leaf node
                var groups: [[String: Any]] = (targetNodeIsGroup || hasProviders)
                    ? ((jsonObj["proxy-groups"] as? [[String: Any]]) ?? [])
                    : []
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
            }
            return try JSONSerialization.data(withJSONObject: jsonObj)
        }

        // Clash/Mihomo YAML path: unified mixed-port + AGY_EXIT + MATCH,AGY_EXIT (matching Cockpit Tools).
        let hasProxyProviders = containsTopLevelYAMLKey("proxy-providers", in: rawConfigText)
        let shouldStripProxyGroups = (nodeListeners.count == 1) && !targetNodeIsGroup && !hasProxyProviders
        let cleanedYAML = stripConflictingTopLevelYAMLKeys(
            rawConfigText,
            stripProxyGroups: shouldStripProxyGroups
        )

        var headerLines: [String] = [
            "allow-lan: false",
            "bind-address: 127.0.0.1",
            "mode: rule",
            "log-level: warning",
            "ipv6: true",
            "tcp-concurrent: true",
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
            "  enable: true",
            "  ipv6: true",
            "  enhanced-mode: redir-host",
            "  use-hosts: true",
            "  use-system-hosts: true",
            "  default-nameserver:",
            "    - 223.5.5.5",
            "    - 119.29.29.29",
            "  nameserver:",
            "    - \"https://223.5.5.5/dns-query\"",
            "    - \"https://1.12.12.12/dns-query\"",
            "    - 223.5.5.5",
            "    - 119.29.29.29",
            "  proxy-server-nameserver:",
            "    - \"https://223.5.5.5/dns-query\"",
            "    - \"https://1.12.12.12/dns-query\"",
            "    - 223.5.5.5",
            "    - 119.29.29.29"
        ]

        if let auth = authentication, !auth.username.isEmpty {
            headerLines.append("authentication:")
            headerLines.append("  - \(yamlDoubleQuoted("\(auth.username):\(auth.password)"))")
            headerLines.append("skip-auth-prefixes: []")
        }

        var bodyYAML = cleanedYAML
        if let single = nodeListeners.first, nodeListeners.count == 1 {
            let exitGroupName = uniqueExitGroupNameInYAML(cleanedYAML)
            headerLines.append("mixed-port: \(single.port)")
            headerLines.append("rules:")
            headerLines.append("  - \(yamlDoubleQuoted("MATCH,\(exitGroupName)"))")

            let groupEntry = "{ name: \(yamlDoubleQuoted(exitGroupName)), type: select, proxies: [\(yamlDoubleQuoted(single.nodeName))] }"
            if containsTopLevelYAMLKey("proxy-groups", in: bodyYAML) {
                bodyYAML = injectGroupEntryIntoYAMLProxyGroups(bodyYAML, entry: groupEntry)
            } else {
                headerLines.append("proxy-groups:")
                headerLines.append("  - \(groupEntry)")
            }
        } else {
            headerLines.append("rules:")
            headerLines.append("  - MATCH,DIRECT")
        }

        let combined = headerLines.joined(separator: "\n") + "\n" + bodyYAML + "\n"
        return Data(combined.utf8)
    }

    private static func safeSelfContainedDNSJSON() -> [String: Any] {
        [
            "enable": true,
            "ipv6": true,
            "enhanced-mode": "redir-host",
            "use-hosts": true,
            "use-system-hosts": true,
            "default-nameserver": ["223.5.5.5", "119.29.29.29"],
            "nameserver": [
                "https://223.5.5.5/dns-query",
                "https://1.12.12.12/dns-query",
                "223.5.5.5",
                "119.29.29.29"
            ],
            "proxy-server-nameserver": [
                "https://223.5.5.5/dns-query",
                "https://1.12.12.12/dns-query",
                "223.5.5.5",
                "119.29.29.29"
            ]
        ]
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

    private static func uniqueExitGroupNameInYAML(_ yaml: String) -> String {
        var candidate = "AGY_EXIT"
        while yaml.contains(candidate) {
            candidate.append("_")
        }
        return candidate
    }

    private static func containsTopLevelYAMLKey(_ targetKey: String, in yaml: String) -> Bool {
        let target = targetKey.lowercased()
        let cleanInput = yaml.hasPrefix("\u{FEFF}") ? String(yaml.dropFirst()) : yaml
        for line in cleanInput.components(separatedBy: .newlines) {
            guard !line.isEmpty,
                  !line.hasPrefix(" "),
                  !line.hasPrefix("\t"),
                  !line.hasPrefix("#"),
                  !line.hasPrefix("-"),
                  let colonIdx = line.firstIndex(of: ":") else {
                continue
            }
            let key = String(line[..<colonIdx])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                .lowercased()
            if key == target {
                return true
            }
        }
        return false
    }

    private static func injectGroupEntryIntoYAMLProxyGroups(_ yaml: String, entry: String) -> String {
        let lines = yaml.components(separatedBy: .newlines)
        var out: [String] = []
        var injected = false

        for (index, line) in lines.enumerated() {
            out.append(line)
            guard !injected,
                  !line.isEmpty,
                  !line.hasPrefix(" "),
                  !line.hasPrefix("\t"),
                  !line.hasPrefix("#"),
                  !line.hasPrefix("-"),
                  let colonIdx = line.firstIndex(of: ":") else {
                continue
            }
            let key = String(line[..<colonIdx])
                .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                .lowercased()
            if key == "proxy-groups" {
                // Detect indentation of the existing list items inside proxy-groups
                var indent = "  "
                if index + 1 < lines.count {
                    for nextIdx in (index + 1)..<lines.count {
                        let nextLine = lines[nextIdx]
                        let trimmed = nextLine.trimmingCharacters(in: .whitespaces)
                        if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                        if trimmed.hasPrefix("-") {
                            let prefixSpaces = nextLine.prefix(while: { $0 == " " || $0 == "\t" })
                            indent = String(prefixSpaces)
                        }
                        break
                    }
                }
                out.append("\(indent)- \(entry)")
                injected = true
            }
        }
        return out.joined(separator: "\n")
    }

    public static func stripConflictingTopLevelYAMLKeys(_ yaml: String, stripProxyGroups: Bool = false) -> String {
        var strippedKeys: Set<String> = [
            "port", "socks-port", "redir-port", "tproxy-port", "mixed-port",
            "external-controller", "external-controller-tls", "external-controller-unix",
            "external-controller-pipe", "external-ui", "external-ui-url", "external-ui-name",
            "secret", "authentication", "skip-auth-prefixes",
            "allow-lan", "bind-address", "mode", "log-level", "ipv6", "tcp-concurrent",
            "find-process-mode", "geo-auto-update", "geodata-mode", "geox-url",
            "tun", "dns", "sniffer", "profile", "listeners", "tunnels",
            "rules", "rule-providers", "sub-rules",
            "script", "ebpf", "experimental", "iptables"
        ]
        if stripProxyGroups {
            strippedKeys.insert("proxy-groups")
        }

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
            nodeListeners: [],
            targetNodeIsGroup: true
        )

        let daemon = try await startDaemon(
            configHash: 0,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            proxyPort: nil,
            authUsername: "",
            authPassword: ""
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
        let ignoredBuiltIns: Set<String> = [
            "GLOBAL", "DIRECT", "REJECT", "REJECT-DROP", "PASS", "PASS-RULE", "COMPATIBLE"
        ]
        for (name, detail) in proxiesMap {
            if ignoredBuiltIns.contains(name.uppercased()) || name.hasPrefix("AGY_EXIT") {
                continue
            }
            let typeRaw = (detail["type"] as? String) ?? "unknown"
            let lowerType = typeRaw.lowercased().replacingOccurrences(of: "-", with: "")
            if controlNodeTypes.contains(lowerType) {
                continue
            }
            let isGroup = groupNodeTypes.contains(lowerType)
            let members: [String]
            if isGroup, let rawAll = detail["all"] as? [String] {
                members = rawAll.filter {
                    !ignoredBuiltIns.contains($0.uppercased()) && !$0.hasPrefix("AGY_EXIT") && $0 != name
                }
            } else {
                members = []
            }
            nodes.append(MihomoNode(name: name, protocolType: typeRaw, isGroup: isGroup, members: members))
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

    /// Extracts `{ groupName: [memberName] }` directly from a Clash/Mihomo YAML or JSON config snapshot
    /// so already-saved subscriptions immediately gain full Group -> Member hierarchy without re-downloading.
    public static func extractGroupMembers(from rawConfigText: String, isJSON: Bool) -> [String: [String]] {
        let ignoredBuiltIns: Set<String> = [
            "GLOBAL", "DIRECT", "REJECT", "REJECT-DROP", "PASS", "PASS-RULE", "COMPATIBLE"
        ]
        func cleanMembers(_ raw: [String], groupName: String) -> [String] {
            var seen = Set<String>()
            var result: [String] = []
            for m in raw {
                let trimmed = unquoteYAMLToken(m)
                guard !trimmed.isEmpty,
                      trimmed != groupName,
                      !ignoredBuiltIns.contains(trimmed.uppercased()),
                      !trimmed.hasPrefix("AGY_EXIT"),
                      !seen.contains(trimmed) else { continue }
                seen.insert(trimmed)
                result.append(trimmed)
            }
            return result
        }

        if isJSON {
            guard let data = rawConfigText.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let groups = obj["proxy-groups"] as? [[String: Any]] else {
                return [:]
            }
            var map: [String: [String]] = [:]
            for g in groups {
                guard let name = g["name"] as? String, !name.isEmpty,
                      let proxies = g["proxies"] as? [String] else { continue }
                map[name] = cleanMembers(proxies, groupName: name)
            }
            return map
        }

        // YAML parser handling both inline flow (`- { name: ..., proxies: [...] }`)
        // and block style (`- name: ...\n  proxies:\n    - ...`).
        let lines = rawConfigText.components(separatedBy: .newlines)
        var inProxyGroups = false
        var map: [String: [String]] = [:]

        var currentBlockName: String?
        var inBlockProxies = false
        var currentBlockMembers: [String] = []

        func flushBlockGroup() {
            if let name = currentBlockName, !name.isEmpty, !currentBlockMembers.isEmpty {
                map[name] = cleanMembers(currentBlockMembers, groupName: name)
            }
            currentBlockName = nil
            inBlockProxies = false
            currentBlockMembers = []
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let leadingSpaces = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count
            if leadingSpaces == 0 && !trimmed.hasPrefix("-") {
                if trimmed == "proxy-groups:" || trimmed.hasPrefix("proxy-groups:") {
                    inProxyGroups = true
                    continue
                } else if inProxyGroups {
                    flushBlockGroup()
                    inProxyGroups = false
                    continue
                }
            }
            guard inProxyGroups else { continue }

            // Inline flow entry: `- { name: ..., proxies: [...] }`
            if trimmed.hasPrefix("- {") || trimmed.hasPrefix("-{") {
                flushBlockGroup()
                if let parsed = parseInlineFlowProxyGroup(trimmed) {
                    map[parsed.name] = cleanMembers(parsed.proxies, groupName: parsed.name)
                }
                continue
            }

            // Block entry start: `- name: Foo`
            if trimmed.hasPrefix("- name:") || trimmed.hasPrefix("-name:") {
                flushBlockGroup()
                if let colon = trimmed.firstIndex(of: ":") {
                    currentBlockName = unquoteYAMLToken(String(trimmed[trimmed.index(after: colon)...]))
                }
                continue
            }

            if trimmed.hasPrefix("- ") && !inBlockProxies {
                // Start of another block item where `name:` may appear on next line
                flushBlockGroup()
                let rest = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix("name:") {
                    currentBlockName = unquoteYAMLToken(String(rest.dropFirst(5)))
                }
                continue
            }

            if trimmed.hasPrefix("name:") && currentBlockName == nil {
                currentBlockName = unquoteYAMLToken(String(trimmed.dropFirst(5)))
                continue
            }

            if trimmed.hasPrefix("proxies:") {
                let after = String(trimmed.dropFirst("proxies:".count)).trimmingCharacters(in: .whitespaces)
                if after.hasPrefix("[") && after.hasSuffix("]") {
                    let inner = String(after.dropFirst().dropLast())
                    currentBlockMembers.append(contentsOf: splitFlowList(inner))
                    inBlockProxies = false
                } else {
                    inBlockProxies = true
                }
                continue
            }

            if inBlockProxies {
                if trimmed.hasPrefix("- ") {
                    let item = String(trimmed.dropFirst(2))
                    currentBlockMembers.append(item)
                } else if trimmed.contains(":") {
                    inBlockProxies = false
                }
            }
        }
        flushBlockGroup()
        return map
    }

    private static func parseInlineFlowProxyGroup(_ line: String) -> (name: String, proxies: [String])? {
        guard let nameRange = line.range(of: #"\bname\s*:\s*"#, options: .regularExpression),
              let proxiesRange = line.range(of: #"\bproxies\s*:\s*\["#, options: .regularExpression) else {
            return nil
        }
        let afterName = line[nameRange.upperBound...]
        let rawName: String
        if afterName.first == "'" || afterName.first == "\"" {
            let quote = afterName.first!
            let inner = afterName.dropFirst()
            if let endQuote = inner.firstIndex(of: quote) {
                rawName = String(inner[..<endQuote])
            } else {
                return nil
            }
        } else if let comma = afterName.firstIndex(of: ",") {
            rawName = String(afterName[..<comma])
        } else {
            return nil
        }

        // Find matching closing `]` respecting quotes
        let afterBracket = line[proxiesRange.upperBound...]
        var inSingle = false
        var inDouble = false
        var endIdx: String.Index?
        var idx = afterBracket.startIndex
        while idx < afterBracket.endIndex {
            let ch = afterBracket[idx]
            if ch == "'" && !inDouble { inSingle.toggle() }
            else if ch == "\"" && !inSingle { inDouble.toggle() }
            else if ch == "]" && !inSingle && !inDouble {
                endIdx = idx
                break
            }
            idx = afterBracket.index(after: idx)
        }
        guard let endIdx else { return nil }
        let listContent = String(afterBracket[..<endIdx])
        let name = unquoteYAMLToken(rawName)
        guard !name.isEmpty else { return nil }
        return (name, splitFlowList(listContent))
    }

    private static func splitFlowList(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inSingle = false
        var inDouble = false
        for ch in text {
            if ch == "'" && !inDouble {
                inSingle.toggle()
                current.append(ch)
            } else if ch == "\"" && !inSingle {
                inDouble.toggle()
                current.append(ch)
            } else if ch == "," && !inSingle && !inDouble {
                let item = unquoteYAMLToken(current)
                if !item.isEmpty { result.append(item) }
                current = ""
            } else {
                current.append(ch)
            }
        }
        let last = unquoteYAMLToken(current)
        if !last.isEmpty { result.append(last) }
        return result
    }

    private static func unquoteYAMLToken(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if (s.hasPrefix("'") && s.hasSuffix("'")) || (s.hasPrefix("\"") && s.hasSuffix("\"")), s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Ensure Authenticated Upstream Mihomo Tunnel

    /// Starts (or reuses) a dedicated authenticated Mihomo `mixed-port` tunnel for `(source.id, nodeName)`.
    /// Consumed by `LocalProxyRouter` so the client-facing loopback port stays 100% stable across restarts.
    public func ensureUpstreamTunnel(
        source: MihomoProxySource,
        nodeName: String,
        binaryPath: String
    ) async throws -> MihomoUpstreamTunnel {
        guard FileManager.default.isExecutableFile(atPath: binaryPath) else {
            throw MihomoRuntimeError.engineMissing
        }
        let key = TunnelKey(sourceId: source.id, nodeName: nodeName)
        let configHash = source.rawConfigText.hashValue

        // Fast path: dedicated tunnel is already alive for this exact config
        let existing: MihomoUpstreamTunnel? = lock.withLock {
            guard let daemon = tunnels[key],
                  daemon.isAlive,
                  daemon.configHash == configHash,
                  let port = daemon.proxyPort else {
                return nil
            }
            return MihomoUpstreamTunnel(
                port: port,
                username: daemon.authUsername,
                password: daemon.authPassword
            )
        }
        if let existing {
            return existing
        }

        let proxyPort = try allocateFreeLoopbackPort(preferred: nil)
        let ctrlPort = try allocateFreeLoopbackPort(preferred: nil)
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let username = "agy" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
        let password = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let isGroup = source.nodes.first(where: { $0.name == nodeName })?.isGroup ?? false

        let configData = try Self.buildRuntimeConfig(
            rawConfigText: source.rawConfigText,
            isJSON: source.configIsJSON,
            controllerPort: ctrlPort,
            secret: secret,
            nodeListeners: [(nodeName: nodeName, port: proxyPort)],
            targetNodeIsGroup: isGroup,
            authentication: (username: username, password: password)
        )

        let newDaemon = try await startDaemon(
            configHash: configHash,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            proxyPort: proxyPort,
            authUsername: username,
            authPassword: password
        )

        let oldDaemon: RunningDaemon? = lock.withLock {
            let prev = tunnels[key]
            tunnels[key] = newDaemon
            return prev
        }
        oldDaemon?.terminate()

        DiagnosticLog.info(
            "Mihomo",
            "tunnel ready source=\(source.name) node=\(nodeName) isGroup=\(isGroup) internal_port=127.0.0.1:\(proxyPort) pid=\(newDaemon.process.processIdentifier)"
        )
        return MihomoUpstreamTunnel(port: proxyPort, username: username, password: password)
    }

    /// Starts (or reuses) a stable local proxy entry URL backed by `LocalProxyRouter` -> `MihomoUpstreamTunnel`.
    public func ensureLocalProxyURL(
        source: MihomoProxySource,
        nodeName: String,
        binaryPath: String,
        routeKey: String? = nil
    ) async throws -> String {
        let upstream = try await ensureUpstreamTunnel(
            source: source,
            nodeName: nodeName,
            binaryPath: binaryPath
        )
        let effectiveRouteKey = routeKey ?? "\(source.id.uuidString)::\(nodeName)"
        let entryPort = try LocalProxyRouter.shared.ensureEntry(
            routeKey: effectiveRouteKey,
            upstream: .mihomo(upstream),
            upstreamLabel: "\(source.name) · \(nodeName)",
            sourceId: source.id,
            countsTowardAppTraffic: true
        )
        return "http://127.0.0.1:\(entryPort)"
    }

    /// Starts (or reuses) a fixed-port local proxy (`127.0.0.1:<fixedPort>`, dual SOCKS5 + HTTP)
    /// backed by `LocalProxyRouter` -> `MihomoUpstreamTunnel` for BitBrowser / third-party tools.
    @discardableResult
    public func ensureFixedPortProxyURL(
        source: MihomoProxySource,
        nodeName: String,
        binaryPath: String,
        routeKey: String,
        fixedPort: UInt16
    ) async throws -> String {
        let upstream = try await ensureUpstreamTunnel(
            source: source,
            nodeName: nodeName,
            binaryPath: binaryPath
        )
        let entryPort = try LocalProxyRouter.shared.ensureFixedPortEntry(
            routeKey: routeKey,
            fixedPort: fixedPort,
            upstream: .mihomo(upstream),
            upstreamLabel: "\(source.name) · \(nodeName)"
        )
        return "socks5://127.0.0.1:\(entryPort)"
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
            nodeListeners: [],
            targetNodeIsGroup: true
        )
        let daemon = try await startDaemon(
            configHash: configHash,
            binaryPath: binaryPath,
            configData: configData,
            controllerPort: ctrlPort,
            secret: secret,
            proxyPort: nil,
            authUsername: "",
            authPassword: ""
        )
        let oldDaemon: RunningDaemon? = lock.withLock {
            let prev = controllers[source.id]
            controllers[source.id] = daemon
            return prev
        }
        oldDaemon?.terminate()
        return (ctrlPort, secret)
    }

    // MARK: - Process Spawn (Continuous stdout + stderr Draining & Real SOCKS5 Readiness Probe)

    private func startDaemon(
        configHash: Int,
        binaryPath: String,
        configData: Data,
        controllerPort: UInt16,
        secret: String,
        proxyPort: UInt16?,
        authUsername: String,
        authPassword: String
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
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        // CRITICAL: Continuously drain BOTH stdout and stderr for the entire daemon lifetime!
        // Never leave a Pipe unread or clear readabilityHandler after startup, or macOS's 64KB
        // pipe buffer will fill up and deadlock Mihomo on write().
        let logBox = BoundedLogBuffer(maxBytes: 16384)
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                logBox.append(chunk)
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                logBox.append(chunk)
            }
        }

        do {
            try proc.run()
        } catch {
            stdoutPipe.fileHandleForReading.readabilityHandler = nil
            stderrPipe.fileHandleForReading.readabilityHandler = nil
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
            proxyPort: proxyPort,
            authUsername: authUsername,
            authPassword: authPassword,
            stdoutPipe: stdoutPipe,
            stderrPipe: stderrPipe,
            logBox: logBox
        )

        // Poll external-controller `/version` AND perform a real SOCKS5 handshake on proxyPort
        let deadline = Date().addingTimeInterval(8.0)
        while Date() < deadline {
            if !proc.isRunning {
                let errText = logBox.snapshotText()
                daemon.terminate()
                throw MihomoRuntimeError.startupFailed(
                    errText.isEmpty ? "内核提前退出 (exit \(proc.terminationStatus))" : String(errText.suffix(400))
                )
            }
            if (try? await controllerGET(port: controllerPort, secret: secret, path: "/version", timeout: 1.0)) != nil {
                if let proxyPort {
                    if verifySocks5Handshake(port: proxyPort, username: authUsername, password: authPassword) {
                        return daemon
                    }
                } else {
                    return daemon
                }
            }
            try? await Task.sleep(for: .milliseconds(80))
        }

        let errText = logBox.snapshotText()
        daemon.terminate()
        throw MihomoRuntimeError.startupFailed(
            errText.isEmpty ? "等待 Mihomo 代理端口就绪超时" : String(errText.suffix(400))
        )
    }

    /// Real SOCKS5 greeting + optional RFC 1929 username/password handshake (matching Cockpit Tools).
    private func verifySocks5Handshake(port: UInt16, username: String, password: String) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        var timeout = timeval(tv_sec: 0, tv_usec: 500_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
                Darwin.connect(fd, ptr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { return false }

        let useAuth = !username.isEmpty
        var greeting: [UInt8] = [5, 1, useAuth ? 2 : 0]
        guard Darwin.send(fd, &greeting, greeting.count, 0) == greeting.count else { return false }

        var reply = [UInt8](repeating: 0, count: 2)
        guard readExact(fd: fd, into: &reply) else { return false }
        if !useAuth {
            return reply == [5, 0]
        }
        guard reply == [5, 2] else { return false }

        let uBytes = Array(username.utf8)
        let pBytes = Array(password.utf8)
        guard uBytes.count <= 255, pBytes.count <= 255 else { return false }
        var authReq: [UInt8] = [1, UInt8(uBytes.count)]
        authReq.append(contentsOf: uBytes)
        authReq.append(UInt8(pBytes.count))
        authReq.append(contentsOf: pBytes)
        guard Darwin.send(fd, &authReq, authReq.count, 0) == authReq.count else { return false }

        var authReply = [UInt8](repeating: 0, count: 2)
        guard readExact(fd: fd, into: &authReply) else { return false }
        return authReply == [1, 0]
    }

    private func readExact(fd: Int32, into buffer: inout [UInt8]) -> Bool {
        let total = buffer.count
        var offset = 0
        while offset < total {
            let n = buffer.withUnsafeMutableBytes { raw in
                Darwin.recv(fd, raw.baseAddress!.advanced(by: offset), total - offset, 0)
            }
            if n <= 0 { return false }
            offset += n
        }
        return true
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

/// Thread-safe bounded ring buffer that keeps the tail of Mihomo stdout/stderr without ever growing unbounded.
private final class BoundedLogBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private let maxBytes: Int
    private var data = Data()

    init(maxBytes: Int) {
        self.maxBytes = maxBytes
    }

    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        if data.count > maxBytes {
            data.removeFirst(data.count - maxBytes)
        }
        lock.unlock()
    }

    func snapshotText() -> String {
        lock.lock()
        let copy = data
        lock.unlock()
        return String(data: copy, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
