import Foundation

public struct ProxyExitInfo: Sendable, Equatable {
    public let ip: String
    public let countryCode: String
    public let countryName: String
    public let city: String?
    public let isp: String?
    public let latencyMs: Int
    public let checkedAt: Date

    public init(
        ip: String,
        countryCode: String,
        countryName: String,
        city: String? = nil,
        isp: String? = nil,
        latencyMs: Int,
        checkedAt: Date = Date()
    ) {
        self.ip = ip
        self.countryCode = countryCode.uppercased()
        self.countryName = countryName
        self.city = city
        self.isp = isp
        self.latencyMs = latencyMs
        self.checkedAt = checkedAt
    }

    public var flagEmoji: String {
        let code = countryCode.uppercased()
        guard code.count == 2, code.allSatisfy({ $0 >= "A" && $0 <= "Z" }) else { return "🌐" }
        let base: UInt32 = 127397
        var scalars = String.UnicodeScalarView()
        for scalar in code.unicodeScalars {
            if let regional = UnicodeScalar(base + scalar.value) {
                scalars.append(regional)
            }
        }
        return String(scalars)
    }

    /// Google Antigravity / Gemini is geo-restricted in CN, HK, MO, RU, BY, KP, IR, SY, CU.
    public var isRestrictedRegion: Bool {
        Self.restrictedCountryCodes.contains(countryCode.uppercased())
    }

    private static let restrictedCountryCodes: Set<String> = [
        "CN", "HK", "MO", "RU", "BY", "KP", "IR", "SY", "CU"
    ]

    public var localizedCountryName: String {
        let code = countryCode.uppercased()
        if let mapped = Locale(identifier: "zh_Hans").localizedString(forRegionCode: code), !mapped.isEmpty {
            return mapped
        }
        return countryName.isEmpty ? code : countryName
    }

    public var compactBadge: String {
        let region = localizedCountryName
        if latencyMs > 0 {
            return "\(flagEmoji) \(region) · \(ip) · \(latencyMs)ms"
        }
        return "\(flagEmoji) \(region) · \(ip)"
    }

    public var detailTooltip: String {
        var parts: [String] = ["出口 IP：\(ip)", "地区：\(flagEmoji) \(localizedCountryName)\(city.map { " · \($0)" } ?? "")"]
        if let isp, !isp.isEmpty {
            parts.append("运营商：\(isp)")
        }
        if latencyMs > 0 {
            parts.append("耗时：\(latencyMs)ms")
        }
        if isRestrictedRegion {
            parts.append("⚠️ 该出口地区可能受 Google Antigravity 区域限制，建议切换至美国/日本/新加坡等节点")
        }
        return parts.joined(separator: "\n")
    }
}

public enum ProxyExitCheckError: LocalizedError {
    case probeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .probeFailed(let msg):
            return "出口 IP 检测失败：\(msg)"
        }
    }
}

/// Checks real outbound exit IP, country/region, and latency directly through a resolved proxy route.
public enum ProxyExitCheckService {
    private static let endpoints: [String] = [
        "https://ipwho.is/",
        "https://api.ip.sb/geoip",
        "https://ipapi.co/json/"
    ]

    public static func checkExitIP(proxy: ResolvedProxy) async throws -> ProxyExitInfo {
        try await Task.detached(priority: .userInitiated) {
            var lastError = "所有检测接口均超时或返回异常"

            for endpoint in endpoints {
                var args: [String] = [
                    "-fsSL",
                    "--connect-timeout", "5",
                    "--max-time", "8",
                    "-H", "Accept: application/json",
                    "-H", "User-Agent: HakimiAccountManager/1.2"
                ]

                switch proxy {
                case .direct:
                    args.append(contentsOf: ["--noproxy", "*"])
                case .followSystem:
                    break
                case .proxyURL(let rawURL):
                    let effectiveURL = normalizeForCurl(rawURL)
                    args.append(contentsOf: ["--proxy", effectiveURL])
                }

                args.append(endpoint)

                let started = Date()
                do {
                    let result = try ProcessRunner.run(
                        executable: "/usr/bin/curl",
                        arguments: args,
                        timeoutSeconds: 10.0
                    )
                    let elapsedMs = max(1, Int(Date().timeIntervalSince(started) * 1000))
                    guard result.exitCode == 0, !result.stdout.isEmpty else {
                        let err = result.stderrString.trimmingCharacters(in: .whitespacesAndNewlines)
                        lastError = err.isEmpty ? "HTTP 退出码 \(result.exitCode)" : err
                        continue
                    }
                    if let parsed = parseExitJSON(result.stdout, latencyMs: elapsedMs) {
                        return parsed
                    }
                    lastError = "接口返回格式无法解析"
                } catch {
                    lastError = error.localizedDescription
                }
            }

            throw ProxyExitCheckError.probeFailed(lastError)
        }.value
    }

    private static func normalizeForCurl(_ rawURL: String) -> String {
        if rawURL.lowercased().hasPrefix("socks5://") {
            return "socks5h://" + rawURL.dropFirst("socks5://".count)
        }
        return rawURL
    }

    /// Parses JSON returned by `ipwho.is`, `api.ip.sb/geoip`, or `ipapi.co/json/`.
    public static func parseExitJSON(_ data: Data, latencyMs: Int) -> ProxyExitInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        // ipwho.is returns `"success": false` on error
        if let success = obj["success"] as? Bool, !success {
            return nil
        }

        guard let ip = (obj["ip"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !ip.isEmpty else {
            return nil
        }

        let countryCode = ((obj["country_code"] as? String)
            ?? (obj["countryCode"] as? String)
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()

        let countryName = ((obj["country"] as? String)
            ?? (obj["country_name"] as? String)
            ?? countryCode)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let city = (obj["city"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        var isp = (obj["isp"] as? String)
            ?? (obj["organization"] as? String)
            ?? (obj["org"] as? String)
        if isp == nil, let connection = obj["connection"] as? [String: Any] {
            isp = (connection["isp"] as? String) ?? (connection["org"] as? String)
        }
        let cleanISP = isp?.trimmingCharacters(in: .whitespacesAndNewlines)

        return ProxyExitInfo(
            ip: ip,
            countryCode: countryCode,
            countryName: countryName,
            city: (city?.isEmpty == true) ? nil : city,
            isp: (cleanISP?.isEmpty == true) ? nil : cleanISP,
            latencyMs: latencyMs
        )
    }
}

// MARK: - Proxy Node Failover & Sibling Advisor

public struct ProxyFailoverSuggestion: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public let accountId: String
    public let accountEmail: String
    public let sourceId: UUID
    public let sourceName: String
    public let failedNodeName: String
    public let suggestedNodeName: String
    public let suggestedDelayMs: Int?
    public let reason: String

    public init(
        accountId: String,
        accountEmail: String,
        sourceId: UUID,
        sourceName: String,
        failedNodeName: String,
        suggestedNodeName: String,
        suggestedDelayMs: Int?,
        reason: String
    ) {
        self.accountId = accountId
        self.accountEmail = accountEmail
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.failedNodeName = failedNodeName
        self.suggestedNodeName = suggestedNodeName
        self.suggestedDelayMs = suggestedDelayMs
        self.reason = reason
    }
}

public enum ProxyFailoverAdvisor {
    private static let regionHints: [(keywords: [String], tag: String)] = [
        (["美国", "美西", "美东", "洛杉矶", "圣何塞", "硅谷", "西雅图", "纽约", "us", "usa", "🇺🇸"], "US"),
        (["日本", "东京", "大阪", "jp", "japan", "🇯🇵"], "JP"),
        (["新加坡", "狮城", "sg", "singapore", "🇸🇬"], "SG"),
        (["台湾", "台北", "tw", "taiwan", "🇹🇼"], "TW"),
        (["英国", "伦敦", "uk", "gb", "🇬🇧"], "GB"),
        (["德国", "法兰克福", "de", "germany", "🇩🇪"], "DE"),
        (["韩国", "首尔", "kr", "korea", "🇰🇷"], "KR"),
        (["加拿大", "ca", "canada", "🇨🇦"], "CA"),
        (["香港", "hk", "hong kong", "🇭🇰"], "HK")
    ]

    /// Finds candidate replacement leaf nodes in the same subscription, prioritizing:
    /// 1) Sibling leaf nodes in the same proxy group(s) that contain `failedNodeName`
    /// 2) Leaf nodes in the same region (e.g. 美国 / 日本 / 新加坡)
    /// 3) All remaining leaf nodes in the subscription
    public static func candidateReplacementNodes(
        in source: MihomoProxySource,
        replacing failedNodeName: String,
        limit: Int = 12
    ) -> [MihomoNode] {
        let leafByName = Dictionary(uniqueKeysWithValues: source.leafNodes.map { ($0.name, $0) })
        var ordered: [MihomoNode] = []
        var seen: Set<String> = [failedNodeName]

        // 1. Sibling nodes in any proxy group that contains failedNodeName
        for group in source.groupNodes where group.members.contains(failedNodeName) {
            for member in group.members where !seen.contains(member) {
                if let leaf = leafByName[member] {
                    ordered.append(leaf)
                    seen.insert(member)
                }
            }
        }

        // 2. Same region keyword match (especially useful when a subscription renamed a node!)
        if let targetRegion = detectRegionTag(in: failedNodeName) {
            for leaf in source.leafNodes where !seen.contains(leaf.name) {
                if detectRegionTag(in: leaf.name) == targetRegion {
                    ordered.append(leaf)
                    seen.insert(leaf.name)
                }
            }
        }

        // 3. Remaining leaf nodes sorted by known positive delay first
        let remaining = source.leafNodes
            .filter { !seen.contains($0.name) }
            .sorted { lhs, rhs in
                let lDelay = (lhs.delayMs ?? 999_999) > 0 ? (lhs.delayMs ?? 999_999) : 999_999
                let rDelay = (rhs.delayMs ?? 999_999) > 0 ? (rhs.delayMs ?? 999_999) : 999_999
                return lDelay < rDelay
            }
        ordered.append(contentsOf: remaining)

        // Within the top priority pool, sort already-measured healthy nodes ahead of unmeasured/failed ones
        let capped = Array(ordered.prefix(max(1, limit)))
        return capped
    }

    /// Picks the fastest healthy node from already-measured candidates (positive `delayMs`), or first available if none tested.
    public static func pickFastestHealthyNode(from candidates: [MihomoNode]) -> MihomoNode? {
        let healthy = candidates
            .filter { ($0.delayMs ?? -1) > 0 }
            .sorted { ($0.delayMs ?? Int.max) < ($1.delayMs ?? Int.max) }
        return healthy.first ?? candidates.first(where: { ($0.delayMs ?? 0) >= 0 }) ?? candidates.first
    }

    public static func detectRegionTag(in nodeName: String) -> String? {
        let lower = nodeName.lowercased()
        for hint in regionHints {
            if hint.keywords.contains(where: { lower.contains($0) }) {
                return hint.tag
            }
        }
        return nil
    }
}
