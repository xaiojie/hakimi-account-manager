import CryptoKit
import Foundation

public enum MihomoSubscriptionError: LocalizedError {
    case emptyInput
    case downloadFailed(String)
    case parseFailed(String)
    case noNodesFound
    case cockpitSourcesNotFound

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "请输入订阅链接、Clash 配置或节点链接"
        case .downloadFailed(let msg):
            return "拉取订阅失败：\(msg)"
        case .parseFailed(let msg):
            return "解析订阅或节点失败：\(msg)"
        case .noNodesFound:
            return "未在订阅或配置中解析到任何可用代理节点"
        case .cockpitSourcesNotFound:
            return "未在 ~/.antigravity_cockpit 找到可导入的代理订阅"
        }
    }
}

/// Fetches & parses Mihomo subscriptions (Clash YAML, Base64 URI lists, raw proxy URIs,
/// manual SOCKS5/HTTP nodes) and supports read-only import of Cockpit Tools subscriptions.
public enum MihomoSubscriptionService {
    private static let subscriptionUserAgent = "clash-verge/v2.2.3"

    // MARK: - Import Pasted Input (Subscription URL / YAML / Node URIs)

    public static func importFromPastedInput(
        _ rawInput: String,
        customName: String?,
        binaryPath: String
    ) async throws -> MihomoProxySource {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MihomoSubscriptionError.emptyInput
        }

        // Case 1: Single subscription URL (http:// or https:// without proxy credentials & path looks like subscription)
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if lines.count == 1,
           let url = URL(string: lines[0]),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           url.user == nil,
           url.password == nil,
           !(url.path.isEmpty && url.query == nil && url.port != nil) {
            return try await fetchSubscription(
                urlString: lines[0],
                customName: customName,
                existingId: nil,
                binaryPath: binaryPath
            )
        }

        // Case 2: Raw Clash YAML / JSON / Base64 URI list / multi-line node URIs
        let (configText, isJSON) = try normalizeContentToMihomoConfig(trimmed)
        let nodes = try await MihomoRuntimeService.shared.inspectNodes(
            rawConfigText: configText,
            isJSON: isJSON,
            binaryPath: binaryPath
        )
        guard !nodes.isEmpty else {
            throw MihomoSubscriptionError.noNodesFound
        }

        let name = customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? customName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "导入节点 (\(nodes.filter { !$0.isGroup }.count))"

        return MihomoProxySource(
            name: name,
            kind: .pasted,
            subscriptionURL: nil,
            rawConfigText: configText,
            configIsJSON: isJSON,
            nodes: nodes,
            usage: nil,
            updatedAt: Int64(Date().timeIntervalSince1970)
        )
    }

    /// Fetch (or refresh) a subscription URL, extract traffic usage/expiry headers, and inspect nodes via Mihomo.
    public static func fetchSubscription(
        urlString: String,
        customName: String?,
        existingId: UUID?,
        binaryPath: String
    ) async throws -> MihomoProxySource {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw MihomoSubscriptionError.downloadFailed("订阅 URL 格式无效")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(subscriptionUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("*/*", forHTTPHeaderField: "Accept")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MihomoSubscriptionError.downloadFailed("非 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw MihomoSubscriptionError.downloadFailed("HTTP \(http.statusCode)")
        }
        guard let body = String(data: data, encoding: .utf8), !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw MihomoSubscriptionError.downloadFailed("订阅返回内容为空")
        }

        let usage = parseSubscriptionUserinfoHeader(http.value(forHTTPHeaderField: "Subscription-Userinfo"))
        let headerName = parseFilenameFromContentDisposition(http.value(forHTTPHeaderField: "Content-Disposition"))
        let resolvedName: String = {
            if let custom = customName?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return custom
            }
            if let headerName, !headerName.isEmpty {
                return headerName
            }
            return url.host ?? "订阅源"
        }()

        let (configText, isJSON) = try normalizeContentToMihomoConfig(body)
        let nodes = try await MihomoRuntimeService.shared.inspectNodes(
            rawConfigText: configText,
            isJSON: isJSON,
            binaryPath: binaryPath
        )
        guard !nodes.isEmpty else {
            throw MihomoSubscriptionError.noNodesFound
        }

        return MihomoProxySource(
            id: existingId ?? UUID(),
            name: resolvedName,
            kind: .subscription,
            subscriptionURL: urlString.trimmingCharacters(in: .whitespacesAndNewlines),
            rawConfigText: configText,
            configIsJSON: isJSON,
            nodes: nodes,
            usage: usage,
            updatedAt: Int64(Date().timeIntervalSince1970)
        )
    }

    // MARK: - Manual Single Node (SOCKS5 / HTTP / HTTPS)

    public static func createManualNodeSource(
        name: String,
        protocolType: String, // "socks5" or "http"
        host: String,
        port: Int,
        username: String?,
        password: String?,
        useTLS: Bool = false,
        binaryPath: String
    ) async throws -> MihomoProxySource {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, (1...65535).contains(port) else {
            throw MihomoSubscriptionError.parseFailed("请填写有效的主机地址和端口")
        }
        let nodeName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "\(protocolType.uppercased()) \(trimmedHost):\(port)"
            : name.trimmingCharacters(in: .whitespacesAndNewlines)

        var proxyDict: [String: Any] = [
            "name": nodeName,
            "type": protocolType.lowercased() == "socks5" ? "socks5" : "http",
            "server": trimmedHost,
            "port": port,
            "udp": true
        ]
        if let user = username?.trimmingCharacters(in: .whitespacesAndNewlines), !user.isEmpty {
            proxyDict["username"] = user
        }
        if let pass = password, !pass.isEmpty {
            proxyDict["password"] = pass
        }
        if useTLS {
            proxyDict["tls"] = true
        }

        let configObj: [String: Any] = ["proxies": [proxyDict]]
        let configData = try JSONSerialization.data(withJSONObject: configObj)
        let configText = String(data: configData, encoding: .utf8) ?? "{}"

        let nodes = try await MihomoRuntimeService.shared.inspectNodes(
            rawConfigText: configText,
            isJSON: true,
            binaryPath: binaryPath
        )
        return MihomoProxySource(
            name: nodeName,
            kind: .manual,
            subscriptionURL: nil,
            rawConfigText: configText,
            configIsJSON: true,
            nodes: nodes.isEmpty ? [MihomoNode(name: nodeName, protocolType: protocolType.uppercased())] : nodes,
            usage: nil,
            updatedAt: Int64(Date().timeIntervalSince1970)
        )
    }

    // MARK: - One-Click Read-Only Import from Cockpit Tools

    public static func hasCockpitProxySources(in directory: URL = CockpitImporter.defaultCockpitDirectory) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("codex-proxy-sources.json").path)
    }

    public static func importCockpitProxySources(
        from directory: URL = CockpitImporter.defaultCockpitDirectory,
        binaryPath: String
    ) async throws -> [MihomoProxySource] {
        let sourceFile = directory.appendingPathComponent("codex-proxy-sources.json")
        let keyFile = directory.appendingPathComponent("secure-account-storage.key")
        guard FileManager.default.fileExists(atPath: sourceFile.path),
              FileManager.default.fileExists(atPath: keyFile.path) else {
            throw MihomoSubscriptionError.cockpitSourcesNotFound
        }

        let rawKey = try String(contentsOf: keyFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let keyBytes = Data(base64Encoded: rawKey), keyBytes.count == 32 else {
            throw MihomoSubscriptionError.parseFailed("无法读取 Cockpit 密钥")
        }
        let key = SymmetricKey(data: keyBytes)
        let encrypted = try Data(contentsOf: sourceFile)
        let decrypted = try CockpitImporter.decryptEnvelope(encrypted, key: key)

        guard let root = try JSONSerialization.jsonObject(with: decrypted) as? [String: Any],
              let sourcesArray = root["sources"] as? [[String: Any]] else {
            throw MihomoSubscriptionError.cockpitSourcesNotFound
        }

        var imported: [MihomoProxySource] = []
        for entry in sourcesArray {
            let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Cockpit 订阅"
            let url = (entry["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let kindRaw = (entry["kind"] as? String)?.lowercased() ?? ""
            let updatedAt = (entry["updated_at"] as? Int64) ?? Int64(Date().timeIntervalSince1970)

            // Parse usage if present
            var usage: SubscriptionTrafficUsage?
            if let usageObj = entry["usage"] as? [String: Any] {
                let up = (usageObj["upload"] as? UInt64) ?? UInt64((usageObj["upload"] as? Int64) ?? 0)
                let down = (usageObj["download"] as? UInt64) ?? UInt64((usageObj["download"] as? Int64) ?? 0)
                let total = (usageObj["total"] as? UInt64) ?? UInt64((usageObj["total"] as? Int64) ?? 0)
                let expireMs = usageObj["expireAt"] as? Int64 ?? usageObj["expire_at"] as? Int64
                let expireSec = expireMs.map { $0 > 10_000_000_000 ? $0 / 1000 : $0 }
                usage = SubscriptionTrafficUsage(
                    uploadBytes: up,
                    downloadBytes: down,
                    totalBytes: total,
                    expireTimestamp: expireSec
                )
            }

            // Prefer saved native Mihomo JSON config snapshot (works offline immediately!)
            var configText: String?
            var isJSON = true
            if let catalog = entry["catalog"] as? [String: Any] {
                if let native = catalog["native"] as? [String: Any],
                   let nativeConfig = native["config"] as? [String: Any],
                   let data = try? JSONSerialization.data(withJSONObject: nativeConfig),
                   let str = String(data: data, encoding: .utf8) {
                    configText = str
                    isJSON = true
                } else if let nodesArr = catalog["nodes"] as? [[String: Any]] {
                    let proxies: [[String: Any]] = nodesArr.compactMap { node in
                        guard let outbound = node["outbound"] as? [String: Any],
                              let proxy = outbound["proxy"] as? [String: Any] else { return nil }
                        var copy = proxy
                        if copy["name"] == nil, let nodeName = node["name"] as? String {
                            copy["name"] = nodeName
                        }
                        return copy
                    }
                    if !proxies.isEmpty,
                       let data = try? JSONSerialization.data(withJSONObject: ["proxies": proxies]),
                       let str = String(data: data, encoding: .utf8) {
                        configText = str
                        isJSON = true
                    }
                }
            }

            if let configText {
                let inspected = (try? await MihomoRuntimeService.shared.inspectNodes(
                    rawConfigText: configText,
                    isJSON: isJSON,
                    binaryPath: binaryPath
                )) ?? []
                if !inspected.isEmpty {
                    imported.append(MihomoProxySource(
                        name: name,
                        kind: (url?.isEmpty == false || kindRaw.contains("sub")) ? .subscription : .pasted,
                        subscriptionURL: url,
                        rawConfigText: configText,
                        configIsJSON: isJSON,
                        nodes: inspected,
                        usage: usage,
                        updatedAt: updatedAt > 10_000_000_000 ? updatedAt / 1000 : updatedAt
                    ))
                    continue
                }
            }

            // Fallback: re-fetch by URL if snapshot wasn't present
            if let url, !url.isEmpty,
               let fetched = try? await fetchSubscription(
                urlString: url,
                customName: name,
                existingId: nil,
                binaryPath: binaryPath
               ) {
                imported.append(fetched)
            }
        }

        guard !imported.isEmpty else {
            throw MihomoSubscriptionError.cockpitSourcesNotFound
        }
        return imported
    }

    // MARK: - Header & Format Parsers (Public for Unit Tests)

    public static func parseSubscriptionUserinfoHeader(_ header: String?) -> SubscriptionTrafficUsage? {
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines), !header.isEmpty else {
            return nil
        }
        var upload: UInt64 = 0
        var download: UInt64 = 0
        var total: UInt64 = 0
        var expire: Int64?

        for part in header.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = kv[0].trimmingCharacters(in: .whitespaces).lowercased()
            let valStr = kv[1].trimmingCharacters(in: .whitespaces)
            switch key {
            case "upload": upload = UInt64(valStr) ?? 0
            case "download": download = UInt64(valStr) ?? 0
            case "total": total = UInt64(valStr) ?? 0
            case "expire":
                if let ts = Int64(valStr), ts > 0 {
                    expire = ts > 10_000_000_000 ? ts / 1000 : ts
                }
            default: break
            }
        }
        guard upload > 0 || download > 0 || total > 0 || expire != nil else { return nil }
        return SubscriptionTrafficUsage(
            uploadBytes: upload,
            downloadBytes: download,
            totalBytes: total,
            expireTimestamp: expire
        )
    }

    public static func parseFilenameFromContentDisposition(_ header: String?) -> String? {
        guard let header, !header.isEmpty else { return nil }
        if let range = header.range(of: "filename*=UTF-8''", options: .caseInsensitive) {
            let tail = String(header[range.upperBound...]).split(separator: ";").first.map(String.init) ?? ""
            let decoded = tail.removingPercentEncoding ?? tail
            let cleaned = stripFileExtension(decoded)
            if !cleaned.isEmpty { return cleaned }
        }
        if let range = header.range(of: "filename=", options: .caseInsensitive) {
            let tail = String(header[range.upperBound...])
                .split(separator: ";").first
                .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) } ?? ""
            let decoded = tail.removingPercentEncoding ?? tail
            let cleaned = stripFileExtension(decoded)
            if !cleaned.isEmpty { return cleaned }
        }
        return nil
    }

    private static func stripFileExtension(_ name: String) -> String {
        for ext in [".yaml", ".yml", ".json", ".txt", ".conf"] {
            if name.lowercased().hasSuffix(ext) {
                return String(name.dropLast(ext.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Detects whether input is Clash JSON, Clash YAML, Base64-encoded YAML/URI list, or raw node URIs.
    public static func normalizeContentToMihomoConfig(_ input: String) throws -> (configText: String, isJSON: Bool) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Direct JSON Clash config
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (obj["proxies"] != nil || obj["proxy-providers"] != nil) {
            return (trimmed, true)
        }

        // 2. Direct Clash/Mihomo YAML
        if looksLikeClashYAML(trimmed) {
            return (trimmed, false)
        }

        // 3. Maybe Base64 encoded (either Clash YAML or URI list)
        let candidateText: String
        if let decoded = decodeLooseBase64(trimmed) {
            if looksLikeClashYAML(decoded) {
                return (decoded, false)
            }
            candidateText = decoded
        } else {
            candidateText = trimmed
        }

        // 4. Parse line-by-line proxy URIs into Mihomo JSON proxies
        let uriLines = candidateText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        var proxies: [[String: Any]] = []
        var usedNames: Set<String> = []
        for (idx, line) in uriLines.enumerated() {
            if var parsed = parseProxyURI(line, fallbackIndex: idx + 1) {
                let baseName = (parsed["name"] as? String) ?? "Node-\(idx + 1)"
                var uniqueName = baseName
                var suffix = 2
                while usedNames.contains(uniqueName) {
                    uniqueName = "\(baseName) (\(suffix))"
                    suffix += 1
                }
                usedNames.insert(uniqueName)
                parsed["name"] = uniqueName
                proxies.append(parsed)
            }
        }

        guard !proxies.isEmpty else {
            throw MihomoSubscriptionError.parseFailed("未识别为有效的 Clash YAML 或支持的节点链接（vless/vmess/trojan/ss/hy2/socks5/http）")
        }

        let jsonObj: [String: Any] = ["proxies": proxies]
        let data = try JSONSerialization.data(withJSONObject: jsonObj)
        guard let jsonStr = String(data: data, encoding: .utf8) else {
            throw MihomoSubscriptionError.parseFailed("无法生成 Mihomo JSON 配置")
        }
        return (jsonStr, true)
    }

    private static func looksLikeClashYAML(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
        return lines.contains { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            return l.hasPrefix("proxies:") || l.hasPrefix("proxy-providers:")
        }
    }

    private static func decodeLooseBase64(_ input: String) -> String? {
        let compact = input.components(separatedBy: .whitespacesAndNewlines).joined()
        guard compact.count >= 16, !compact.contains("://") else { return nil }
        var normalized = compact
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while normalized.count % 4 != 0 {
            normalized.append("=")
        }
        guard let data = Data(base64Encoded: normalized),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty else {
            return nil
        }
        return text
    }

    // MARK: - URI Converters (ss, vmess, vless, trojan, hysteria2, socks5, http)

    public static func parseProxyURI(_ raw: String, fallbackIndex: Int) -> [String: Any]? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = line.lowercased()
        if lower.hasPrefix("ss://") { return parseShadowsocksURI(line, index: fallbackIndex) }
        if lower.hasPrefix("vmess://") { return parseVMessURI(line, index: fallbackIndex) }
        if lower.hasPrefix("vless://") { return parseVLESSURI(line, index: fallbackIndex) }
        if lower.hasPrefix("trojan://") { return parseTrojanURI(line, index: fallbackIndex) }
        if lower.hasPrefix("hysteria2://") || lower.hasPrefix("hy2://") { return parseHysteria2URI(line, index: fallbackIndex) }
        if lower.hasPrefix("socks5://") || lower.hasPrefix("socks5h://") || lower.hasPrefix("socks://") {
            return parseDirectURI(line, type: "socks5", index: fallbackIndex)
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return parseDirectURI(line, type: "http", index: fallbackIndex)
        }
        return nil
    }

    private static func parseDirectURI(_ uri: String, type: String, index: Int) -> [String: Any]? {
        guard let comps = URLComponents(string: uri),
              let host = comps.host, !host.isEmpty else { return nil }
        let port = comps.port ?? (type == "socks5" ? 1080 : (comps.scheme == "https" ? 443 : 8080))
        let name = comps.fragment?.removingPercentEncoding ?? "\(type.uppercased())-\(host):\(port)"
        var dict: [String: Any] = [
            "name": name.isEmpty ? "Node-\(index)" : name,
            "type": type,
            "server": host,
            "port": port,
            "udp": true
        ]
        if let u = comps.user, !u.isEmpty { dict["username"] = u }
        if let p = comps.password, !p.isEmpty { dict["password"] = p }
        if comps.scheme?.lowercased() == "https" { dict["tls"] = true }
        return dict
    }

    private static func parseShadowsocksURI(_ uri: String, index: Int) -> [String: Any]? {
        let body = String(uri.dropFirst("ss://".count))
        let hashParts = body.split(separator: "#", maxSplits: 1).map(String.init)
        let name = (hashParts.count == 2 ? hashParts[1].removingPercentEncoding : nil) ?? "SS-\(index)"
        let mainPart = hashParts[0].split(separator: "?", maxSplits: 1).first.map(String.init) ?? hashParts[0]

        let method: String
        let password: String
        let server: String
        let port: Int

        if let atIdx = mainPart.lastIndex(of: "@") {
            let userInfoRaw = String(mainPart[..<atIdx])
            let hostPort = String(mainPart[mainPart.index(after: atIdx)...])
            let decodedUserInfo = decodeLooseBase64(userInfoRaw) ?? (userInfoRaw.removingPercentEncoding ?? userInfoRaw)
            let credParts = decodedUserInfo.split(separator: ":", maxSplits: 1).map(String.init)
            guard credParts.count == 2,
                  let (h, p) = splitHostPort(hostPort) else { return nil }
            method = credParts[0]
            password = credParts[1]
            server = h
            port = p
        } else if let decoded = decodeLooseBase64(mainPart),
                  let atIdx = decoded.lastIndex(of: "@") {
            let userInfo = String(decoded[..<atIdx])
            let hostPort = String(decoded[decoded.index(after: atIdx)...])
            let credParts = userInfo.split(separator: ":", maxSplits: 1).map(String.init)
            guard credParts.count == 2,
                  let (h, p) = splitHostPort(hostPort) else { return nil }
            method = credParts[0]
            password = credParts[1]
            server = h
            port = p
        } else {
            return nil
        }

        return [
            "name": name,
            "type": "ss",
            "server": server,
            "port": port,
            "cipher": method,
            "password": password,
            "udp": true
        ]
    }

    private static func parseVMessURI(_ uri: String, index: Int) -> [String: Any]? {
        let encoded = String(uri.dropFirst("vmess://".count))
        guard let decoded = decodeLooseBase64(encoded),
              let data = decoded.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let server = json["add"] as? String,
              let uuid = json["id"] as? String else { return nil }

        let port: Int = (json["port"] as? Int) ?? Int((json["port"] as? String) ?? "") ?? 443
        let aid: Int = (json["aid"] as? Int) ?? Int((json["aid"] as? String) ?? "") ?? 0
        let name = (json["ps"] as? String)?.isEmpty == false ? (json["ps"] as! String) : "VMess-\(index)"
        let net = (json["net"] as? String) ?? "tcp"
        let tlsEnabled = ((json["tls"] as? String)?.lowercased() == "tls")

        var dict: [String: Any] = [
            "name": name,
            "type": "vmess",
            "server": server,
            "port": port,
            "uuid": uuid,
            "alterId": aid,
            "cipher": (json["scy"] as? String) ?? "auto",
            "udp": true,
            "tls": tlsEnabled
        ]
        if let sni = json["sni"] as? String, !sni.isEmpty {
            dict["servername"] = sni
        }
        if net == "ws" {
            dict["network"] = "ws"
            var wsOpts: [String: Any] = ["path": (json["path"] as? String) ?? "/"]
            if let host = json["host"] as? String, !host.isEmpty {
                wsOpts["headers"] = ["Host": host]
            }
            dict["ws-opts"] = wsOpts
        }
        return dict
    }

    private static func parseVLESSURI(_ uri: String, index: Int) -> [String: Any]? {
        guard let comps = URLComponents(string: uri),
              let server = comps.host,
              let uuid = comps.user, !uuid.isEmpty else { return nil }
        let port = comps.port ?? 443
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item in
            item.value.map { (item.name.lowercased(), $0) }
        })
        let name = comps.fragment?.removingPercentEncoding ?? "VLESS-\(index)"
        let security = q["security"]?.lowercased() ?? "none"

        var dict: [String: Any] = [
            "name": name.isEmpty ? "VLESS-\(index)" : name,
            "type": "vless",
            "server": server,
            "port": port,
            "uuid": uuid,
            "udp": true,
            "tls": security == "tls" || security == "reality"
        ]
        if let flow = q["flow"], !flow.isEmpty { dict["flow"] = flow }
        if let sni = q["sni"], !sni.isEmpty { dict["servername"] = sni }
        if let fp = q["fp"], !fp.isEmpty { dict["client-fingerprint"] = fp }
        if security == "reality", let pbk = q["pbk"], !pbk.isEmpty {
            var reality: [String: Any] = ["public-key": pbk]
            if let sid = q["sid"] { reality["short-id"] = sid }
            dict["reality-opts"] = reality
        }
        if let net = q["type"]?.lowercased(), net == "ws" {
            dict["network"] = "ws"
            var wsOpts: [String: Any] = ["path": q["path"] ?? "/"]
            if let host = q["host"], !host.isEmpty { wsOpts["headers"] = ["Host": host] }
            dict["ws-opts"] = wsOpts
        } else if let net = q["type"]?.lowercased(), net == "grpc" {
            dict["network"] = "grpc"
            if let sn = q["servicename"] { dict["grpc-opts"] = ["grpc-service-name": sn] }
        }
        return dict
    }

    private static func parseTrojanURI(_ uri: String, index: Int) -> [String: Any]? {
        guard let comps = URLComponents(string: uri),
              let server = comps.host,
              let password = comps.user, !password.isEmpty else { return nil }
        let port = comps.port ?? 443
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item in
            item.value.map { (item.name.lowercased(), $0) }
        })
        let name = comps.fragment?.removingPercentEncoding ?? "Trojan-\(index)"
        var dict: [String: Any] = [
            "name": name.isEmpty ? "Trojan-\(index)" : name,
            "type": "trojan",
            "server": server,
            "port": port,
            "password": password,
            "udp": true
        ]
        if let sni = q["sni"], !sni.isEmpty { dict["sni"] = sni }
        if q["allowinsecure"] == "1" || q["insecure"] == "1" { dict["skip-cert-verify"] = true }
        return dict
    }

    private static func parseHysteria2URI(_ uri: String, index: Int) -> [String: Any]? {
        let normalized = uri.lowercased().hasPrefix("hy2://")
            ? "hysteria2://" + String(uri.dropFirst("hy2://".count))
            : uri
        guard let comps = URLComponents(string: normalized),
              let server = comps.host,
              let password = comps.user, !password.isEmpty else { return nil }
        let port = comps.port ?? 443
        let q = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).compactMap { item in
            item.value.map { (item.name.lowercased(), $0) }
        })
        let name = comps.fragment?.removingPercentEncoding ?? "Hysteria2-\(index)"
        var dict: [String: Any] = [
            "name": name.isEmpty ? "Hysteria2-\(index)" : name,
            "type": "hysteria2",
            "server": server,
            "port": port,
            "password": password
        ]
        if let sni = q["sni"], !sni.isEmpty { dict["sni"] = sni }
        if q["insecure"] == "1" { dict["skip-cert-verify"] = true }
        if let obfs = q["obfs"], !obfs.isEmpty {
            dict["obfs"] = obfs
            if let obfsPass = q["obfs-password"] { dict["obfs-password"] = obfsPass }
        }
        return dict
    }

    private static func splitHostPort(_ value: String) -> (String, Int)? {
        guard let colonIdx = value.lastIndex(of: ":") else { return nil }
        let host = String(value[..<colonIdx]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard let port = Int(String(value[value.index(after: colonIdx)...])) else { return nil }
        return (host, port)
    }
}
