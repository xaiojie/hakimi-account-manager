import Foundation

// MARK: - Token & Account Models

public struct TokenInfo: Codable, Equatable, Sendable {
    public static let unifiedOAuthClientKey = "antigravity_unified"
    public static let flexibleAPIScope = "https://www.googleapis.com/auth/flexible-api"
    public static let unifiedCloudClientId = "884354919052-36trc1jjb3tguiac32ov6cod268c5blh.apps.googleusercontent.com"

    public var accessToken: String
    public var refreshToken: String
    public var expiresIn: Int64
    public var expiryTimestamp: Int64
    public var tokenType: String
    public var idToken: String?
    public var grantedScopes: String?
    public var projectId: String?
    public var oauthClientKey: String?

    public init(
        accessToken: String,
        refreshToken: String,
        expiresIn: Int64 = 3600,
        expiryTimestamp: Int64? = nil,
        tokenType: String = "Bearer",
        idToken: String? = nil,
        grantedScopes: String? = nil,
        projectId: String? = nil,
        oauthClientKey: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.expiryTimestamp = expiryTimestamp ?? (Int64(Date().timeIntervalSince1970) + expiresIn)
        self.tokenType = tokenType.isEmpty ? "Bearer" : tokenType
        self.idToken = idToken
        self.grantedScopes = grantedScopes
        self.projectId = projectId
        self.oauthClientKey = oauthClientKey
    }

    public var isExpiredOrExpiringSoon: Bool {
        let now = Int64(Date().timeIntervalSince1970)
        return expiryTimestamp <= now + 180
    }

    public var isUnifiedOAuth: Bool {
        if let key = oauthClientKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           key == Self.unifiedOAuthClientKey {
            return true
        }
        if let scopes = grantedScopes?.split(whereSeparator: { $0.isWhitespace }),
           scopes.contains(where: { $0.caseInsensitiveCompare(Self.flexibleAPIScope) == .orderedSame }) {
            return true
        }
        if let idToken, Self.extractClientIdFromJWT(idToken) == Self.unifiedCloudClientId {
            return true
        }
        return false
    }

    public static func extractClientIdFromJWT(_ jwt: String) -> String? {
        let segments = jwt.split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 {
            base64.append("=")
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let azp = json["azp"] as? String, !azp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return azp.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let aud = json["aud"] as? String, !aud.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return aud.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }
}

public struct QuotaBucket: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var window: String
    public var percentage: Int
    public var remainingFraction: Double
    public var resetTime: String?
    public var isExhausted: Bool

    public init(
        id: String,
        displayName: String,
        window: String,
        percentage: Int,
        remainingFraction: Double,
        resetTime: String? = nil,
        isExhausted: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.window = window
        self.percentage = max(0, min(100, percentage))
        self.remainingFraction = max(0, min(1, remainingFraction))
        self.resetTime = resetTime
        self.isExhausted = isExhausted
    }

    public var windowBadge: String {
        let lower = window.lowercased()
        if lower.contains("5h") || lower.contains("five") { return "5h" }
        if lower.contains("week") || lower.contains("7d") { return "周" }
        return window
    }

    public var resetDate: Date? {
        guard let resetTime, !resetTime.isEmpty else { return nil }
        return ISO8601DateParser.parse(resetTime)
    }
}

public struct QuotaGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var description: String?
    public var buckets: [QuotaBucket]

    public init(name: String, description: String? = nil, buckets: [QuotaBucket]) {
        self.name = name
        self.description = description
        self.buckets = buckets
    }
}

public struct QuotaSnapshot: Codable, Equatable, Sendable {
    public var groups: [QuotaGroup]
    public var creditsRemaining: Int?
    public var subscriptionTier: String?
    public var lastUpdated: Int64
    public var isForbidden: Bool

    public init(
        groups: [QuotaGroup] = [],
        creditsRemaining: Int? = nil,
        subscriptionTier: String? = nil,
        lastUpdated: Int64 = Int64(Date().timeIntervalSince1970),
        isForbidden: Bool = false
    ) {
        self.groups = groups
        self.creditsRemaining = creditsRemaining
        self.subscriptionTier = subscriptionTier
        self.lastUpdated = lastUpdated
        self.isForbidden = isForbidden
    }

    public var lowestPercentage: Int? {
        groups.flatMap(\.buckets).map(\.percentage).min()
    }
}

// MARK: - Mihomo Proxy Sources & Nodes

public struct SubscriptionTrafficUsage: Codable, Equatable, Hashable, Sendable {
    public var uploadBytes: UInt64
    public var downloadBytes: UInt64
    public var totalBytes: UInt64
    public var expireTimestamp: Int64? // seconds since epoch

    public init(
        uploadBytes: UInt64 = 0,
        downloadBytes: UInt64 = 0,
        totalBytes: UInt64 = 0,
        expireTimestamp: Int64? = nil
    ) {
        self.uploadBytes = uploadBytes
        self.downloadBytes = downloadBytes
        self.totalBytes = totalBytes
        self.expireTimestamp = expireTimestamp
    }

    public var usedBytes: UInt64 { uploadBytes + downloadBytes }

    public static func formatGB(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / (1024.0 * 1024.0 * 1024.0)
        return String(format: "%.2f GB", gb)
    }

    public var formattedUsageText: String? {
        guard totalBytes > 0 || usedBytes > 0 else { return nil }
        let usedStr = Self.formatGB(usedBytes)
        if totalBytes > 0 {
            return "机场总用 \(usedStr) / \(Self.formatGB(totalBytes))"
        }
        return "机场总用 \(usedStr)"
    }

    public var formattedExpireText: String? {
        guard let expireTimestamp, expireTimestamp > 0 else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(expireTimestamp))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "到期 \(formatter.string(from: date))"
    }
}

public struct MihomoNode: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String { name }
    public var name: String
    public var protocolType: String
    public var isGroup: Bool
    public var members: [String]
    public var delayMs: Int?
    public var lastTestedAt: Int64?

    public init(
        name: String,
        protocolType: String,
        isGroup: Bool = false,
        members: [String] = [],
        delayMs: Int? = nil,
        lastTestedAt: Int64? = nil
    ) {
        self.name = name
        self.protocolType = protocolType
        self.isGroup = isGroup
        self.members = members
        self.delayMs = delayMs
        self.lastTestedAt = lastTestedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        protocolType = try c.decodeIfPresent(String.self, forKey: .protocolType) ?? "unknown"
        isGroup = try c.decodeIfPresent(Bool.self, forKey: .isGroup) ?? false
        members = try c.decodeIfPresent([String].self, forKey: .members) ?? []
        delayMs = try c.decodeIfPresent(Int.self, forKey: .delayMs)
        lastTestedAt = try c.decodeIfPresent(Int64.self, forKey: .lastTestedAt)
    }

    public var groupStrategyLabel: String {
        switch protocolType.lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: "_", with: "") {
        case "selector", "select": return "手动选择"
        case "urltest": return "自动测速"
        case "fallback": return "故障转移"
        case "loadbalance": return "负载均衡"
        case "relay": return "链式代理"
        default: return isGroup ? "策略分组" : protocolType.uppercased()
        }
    }

    public var isBuiltInControlNode: Bool {
        let upper = name.uppercased()
        if ["DIRECT", "REJECT", "REJECT-DROP", "PASS", "PASS-RULE", "COMPATIBLE", "GLOBAL"].contains(upper) {
            return true
        }
        let lowerType = protocolType.lowercased().replacingOccurrences(of: "-", with: "")
        return ["direct", "reject", "rejectdrop", "pass", "passrule", "compatible", "dns", "global"].contains(lowerType)
    }
}

public enum MihomoSourceKind: String, Codable, Equatable, Hashable, Sendable {
    case subscription
    case pasted
    case manual

    public var displayLabel: String {
        switch self {
        case .subscription: return "订阅地址"
        case .pasted: return "粘贴导入"
        case .manual: return "手动节点"
        }
    }
}

public struct MihomoProxySource: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: MihomoSourceKind
    public var subscriptionURL: String?
    /// Raw Clash/Mihomo YAML or JSON config snapshot (stripped of conflicting host ports/tun/dns at runtime).
    public var rawConfigText: String
    public var configIsJSON: Bool
    public var nodes: [MihomoNode]
    public var usage: SubscriptionTrafficUsage?
    /// Cumulative traffic bytes routed exclusively by this app & Antigravity / agy CLI (excludes external apps & BitBrowser port mappings).
    public var appTrackedBytes: UInt64
    public var updatedAt: Int64
    public var lastError: String?

    public init(
        id: UUID = UUID(),
        name: String,
        kind: MihomoSourceKind,
        subscriptionURL: String? = nil,
        rawConfigText: String,
        configIsJSON: Bool = false,
        nodes: [MihomoNode] = [],
        usage: SubscriptionTrafficUsage? = nil,
        appTrackedBytes: UInt64 = 0,
        updatedAt: Int64 = Int64(Date().timeIntervalSince1970),
        lastError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.subscriptionURL = subscriptionURL
        self.rawConfigText = rawConfigText
        self.configIsJSON = configIsJSON
        self.nodes = nodes
        self.usage = usage
        self.appTrackedBytes = appTrackedBytes
        self.updatedAt = updatedAt
        self.lastError = lastError
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        kind = try c.decodeIfPresent(MihomoSourceKind.self, forKey: .kind) ?? .subscription
        subscriptionURL = try c.decodeIfPresent(String.self, forKey: .subscriptionURL)
        rawConfigText = try c.decodeIfPresent(String.self, forKey: .rawConfigText) ?? ""
        configIsJSON = try c.decodeIfPresent(Bool.self, forKey: .configIsJSON) ?? false
        nodes = try c.decodeIfPresent([MihomoNode].self, forKey: .nodes) ?? []
        usage = try c.decodeIfPresent(SubscriptionTrafficUsage.self, forKey: .usage)
        appTrackedBytes = try c.decodeIfPresent(UInt64.self, forKey: .appTrackedBytes) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? Int64(Date().timeIntervalSince1970)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
    }

    public var formattedAppUsageText: String {
        let usedStr = SubscriptionTrafficUsage.formatGB(appTrackedBytes)
        if let total = usage?.totalBytes, total > 0 {
            return "本工具/agy 已用 \(usedStr) / \(SubscriptionTrafficUsage.formatGB(total))"
        }
        return "本工具/agy 已用 \(usedStr)"
    }

    public var leafNodes: [MihomoNode] {
        nodes.filter { !$0.isGroup && !$0.isBuiltInControlNode }
    }

    public var groupNodes: [MihomoNode] {
        nodes.filter { $0.isGroup && !$0.isBuiltInControlNode }
    }
}

// MARK: - Legacy Proxy Preset & Account Proxy Binding

public struct ProxyPreset: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var url: String

    public init(id: UUID = UUID(), name: String, url: String) {
        self.id = id
        self.name = name
        self.url = url
    }
}

public enum AccountProxyMode: String, Codable, CaseIterable, Sendable {
    case followGlobal
    case direct
    case mihomoNode
    case custom
    case preset // backward-compat with earlier saved state

    public static var selectableModes: [AccountProxyMode] {
        [.followGlobal, .mihomoNode, .direct, .custom]
    }

    public var displayName: String {
        switch self {
        case .followGlobal: return "跟随全局"
        case .direct: return "强制直连"
        case .mihomoNode: return "Mihomo 节点"
        case .custom: return "自定义地址"
        case .preset: return "代理预设"
        }
    }
}

public struct AccountProxyConfig: Codable, Equatable, Hashable, Sendable {
    public var mode: AccountProxyMode
    public var mihomoSourceId: UUID?
    public var mihomoNodeName: String?
    public var presetId: UUID?
    public var customURL: String?

    public init(
        mode: AccountProxyMode = .followGlobal,
        mihomoSourceId: UUID? = nil,
        mihomoNodeName: String? = nil,
        presetId: UUID? = nil,
        customURL: String? = nil
    ) {
        self.mode = mode
        self.mihomoSourceId = mihomoSourceId
        self.mihomoNodeName = mihomoNodeName
        self.presetId = presetId
        self.customURL = customURL
    }

    public static let followGlobal = AccountProxyConfig(mode: .followGlobal)
    public static let direct = AccountProxyConfig(mode: .direct)

    public static func mihomo(sourceId: UUID, nodeName: String) -> AccountProxyConfig {
        AccountProxyConfig(mode: .mihomoNode, mihomoSourceId: sourceId, mihomoNodeName: nodeName)
    }
}

public enum ResolvedProxy: Equatable, Sendable {
    case followSystem
    case direct
    case proxyURL(String)

    public var displayLabel: String {
        switch self {
        case .followSystem: return "系统默认"
        case .direct: return "直连"
        case .proxyURL(let url):
            return ProxyResolver.redactedDisplay(url)
        }
    }
}

// MARK: - Account

public struct AntigravityAccount: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var email: String
    public var name: String?
    public var avatarURL: String?
    public var notes: String?
    public var tags: [String]
    public var token: TokenInfo
    public var quota: QuotaSnapshot?
    public var proxyConfig: AccountProxyConfig
    public var subscriptionTier: String?
    public var disabled: Bool
    public var disabledReason: String?
    public var quotaError: String?
    public var createdAt: Int64
    public var lastUsedAt: Int64
    public var lastSwitchedAt: Int64?

    public init(
        id: String = UUID().uuidString,
        email: String,
        name: String? = nil,
        avatarURL: String? = nil,
        notes: String? = nil,
        tags: [String] = [],
        token: TokenInfo,
        quota: QuotaSnapshot? = nil,
        proxyConfig: AccountProxyConfig = .followGlobal,
        subscriptionTier: String? = nil,
        disabled: Bool = false,
        disabledReason: String? = nil,
        quotaError: String? = nil,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970),
        lastUsedAt: Int64 = Int64(Date().timeIntervalSince1970),
        lastSwitchedAt: Int64? = nil
    ) {
        self.id = id
        self.email = email
        self.name = name
        self.avatarURL = avatarURL
        self.notes = notes
        self.tags = tags
        self.token = token
        self.quota = quota
        self.proxyConfig = proxyConfig
        self.subscriptionTier = subscriptionTier
        self.disabled = disabled
        self.disabledReason = disabledReason
        self.quotaError = quotaError
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.lastSwitchedAt = lastSwitchedAt
    }

    public var effectiveTier: String? {
        let raw = [subscriptionTier, quota?.subscriptionTier]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && $0.lowercased() != "unknown" }
        guard let raw else { return nil }
        let lower = raw.lowercased()
        if lower.contains("ultra") { return "ULTRA" }
        if lower.contains("pro") { return "PRO" }
        if lower.contains("free") { return "FREE" }
        return raw.uppercased()
    }
}

// MARK: - Client & Launch Settings

public enum LaunchClient: String, Codable, CaseIterable, Identifiable, Sendable {
    case desktop
    case cli

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .desktop: return "Antigravity"
        case .cli: return "Antigravity CLI (agy)"
        }
    }

    public var pathFieldLabel: String {
        switch self {
        case .desktop: return "Antigravity 启动路径"
        case .cli: return "Antigravity CLI (agy) 路径"
        }
    }
}

public enum TerminalApp: String, Codable, CaseIterable, Identifiable, Sendable {
    case terminal
    case iterm
    case ghostty
    case warp

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .terminal: return "终端 (Terminal)"
        case .iterm: return "iTerm2"
        case .ghostty: return "Ghostty"
        case .warp: return "Warp"
        }
    }
}

public struct LocalProxyPortMapping: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var sourceId: UUID
    public var nodeName: String
    public var port: UInt16
    public var enabled: Bool
    public var label: String

    public init(
        id: UUID = UUID(),
        sourceId: UUID,
        nodeName: String,
        port: UInt16,
        enabled: Bool = true,
        label: String = ""
    ) {
        self.id = id
        self.sourceId = sourceId
        self.nodeName = nodeName
        self.port = port
        self.enabled = enabled
        self.label = label
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        sourceId = try c.decode(UUID.self, forKey: .sourceId)
        nodeName = try c.decode(String.self, forKey: .nodeName)
        port = try c.decode(UInt16.self, forKey: .port)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
    }

    public var socks5URL: String {
        "socks5://127.0.0.1:\(String(port))"
    }

    public var httpURL: String {
        "http://127.0.0.1:\(String(port))"
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var desktopLaunchPath: String
    public var cliLaunchPath: String
    public var cliWorkingDirectory: String
    public var defaultClient: LaunchClient
    public var defaultTerminal: TerminalApp
    public var globalProxyURL: String
    public var globalMihomoSourceId: UUID?
    public var globalMihomoNodeName: String?
    public var mihomoSources: [MihomoProxySource]
    public var customMihomoBinaryPath: String
    public var proxyPresets: [ProxyPreset]
    public var autoRefreshMinutes: Int
    public var backgroundImagePath: String
    public var backgroundOpacity: Double
    public var cardOpacity: Double
    public var skippedUpdateVersion: String
    public var launchAtLogin: Bool
    public var silentStartInMenuBar: Bool
    public var confirmQuitWhenProxyActive: Bool
    public var lowQuotaNotificationEnabled: Bool
    public var lowQuotaThresholdPercent: Int
    public var didMigrateDefaultAutoRefresh: Bool
    public var localPortMappings: [LocalProxyPortMapping]
    public var proxyEnabled: Bool

    public init(
        desktopLaunchPath: String = "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
        cliLaunchPath: String = "",
        cliWorkingDirectory: String = "",
        defaultClient: LaunchClient = .desktop,
        defaultTerminal: TerminalApp = .terminal,
        globalProxyURL: String = "",
        globalMihomoSourceId: UUID? = nil,
        globalMihomoNodeName: String? = nil,
        mihomoSources: [MihomoProxySource] = [],
        customMihomoBinaryPath: String = "",
        proxyPresets: [ProxyPreset] = [],
        autoRefreshMinutes: Int = 15,
        backgroundImagePath: String = "",
        backgroundOpacity: Double = 0.72,
        cardOpacity: Double = 0.62,
        skippedUpdateVersion: String = "",
        launchAtLogin: Bool = false,
        silentStartInMenuBar: Bool = false,
        confirmQuitWhenProxyActive: Bool = true,
        lowQuotaNotificationEnabled: Bool = true,
        lowQuotaThresholdPercent: Int = 10,
        didMigrateDefaultAutoRefresh: Bool = true,
        localPortMappings: [LocalProxyPortMapping] = [],
        proxyEnabled: Bool = true
    ) {
        self.desktopLaunchPath = desktopLaunchPath
        self.cliLaunchPath = cliLaunchPath
        self.cliWorkingDirectory = cliWorkingDirectory
        self.defaultClient = defaultClient
        self.defaultTerminal = defaultTerminal
        self.globalProxyURL = globalProxyURL
        self.globalMihomoSourceId = globalMihomoSourceId
        self.globalMihomoNodeName = globalMihomoNodeName
        self.mihomoSources = mihomoSources
        self.customMihomoBinaryPath = customMihomoBinaryPath
        self.proxyPresets = proxyPresets
        self.autoRefreshMinutes = autoRefreshMinutes
        self.backgroundImagePath = backgroundImagePath
        self.backgroundOpacity = backgroundOpacity
        self.cardOpacity = cardOpacity
        self.skippedUpdateVersion = skippedUpdateVersion
        self.launchAtLogin = launchAtLogin
        self.silentStartInMenuBar = silentStartInMenuBar
        self.confirmQuitWhenProxyActive = confirmQuitWhenProxyActive
        self.lowQuotaNotificationEnabled = lowQuotaNotificationEnabled
        self.lowQuotaThresholdPercent = lowQuotaThresholdPercent
        self.didMigrateDefaultAutoRefresh = didMigrateDefaultAutoRefresh
        self.localPortMappings = localPortMappings
        self.proxyEnabled = proxyEnabled
    }

    // Resilient decoding so existing v1 state.json migrates seamlessly
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        desktopLaunchPath = try c.decodeIfPresent(String.self, forKey: .desktopLaunchPath) ?? "/Applications/Antigravity.app/Contents/MacOS/Antigravity"
        cliLaunchPath = try c.decodeIfPresent(String.self, forKey: .cliLaunchPath) ?? ""
        cliWorkingDirectory = try c.decodeIfPresent(String.self, forKey: .cliWorkingDirectory) ?? ""
        defaultClient = try c.decodeIfPresent(LaunchClient.self, forKey: .defaultClient) ?? .desktop
        defaultTerminal = try c.decodeIfPresent(TerminalApp.self, forKey: .defaultTerminal) ?? .terminal
        globalProxyURL = try c.decodeIfPresent(String.self, forKey: .globalProxyURL) ?? ""
        globalMihomoSourceId = try c.decodeIfPresent(UUID.self, forKey: .globalMihomoSourceId)
        globalMihomoNodeName = try c.decodeIfPresent(String.self, forKey: .globalMihomoNodeName)
        mihomoSources = try c.decodeIfPresent([MihomoProxySource].self, forKey: .mihomoSources) ?? []
        customMihomoBinaryPath = try c.decodeIfPresent(String.self, forKey: .customMihomoBinaryPath) ?? ""
        proxyPresets = try c.decodeIfPresent([ProxyPreset].self, forKey: .proxyPresets) ?? []
        autoRefreshMinutes = try c.decodeIfPresent(Int.self, forKey: .autoRefreshMinutes) ?? 15
        backgroundImagePath = try c.decodeIfPresent(String.self, forKey: .backgroundImagePath) ?? ""
        backgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? 0.72
        cardOpacity = try c.decodeIfPresent(Double.self, forKey: .cardOpacity) ?? 0.62
        skippedUpdateVersion = try c.decodeIfPresent(String.self, forKey: .skippedUpdateVersion) ?? ""
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        silentStartInMenuBar = try c.decodeIfPresent(Bool.self, forKey: .silentStartInMenuBar) ?? false
        confirmQuitWhenProxyActive = try c.decodeIfPresent(Bool.self, forKey: .confirmQuitWhenProxyActive) ?? true
        lowQuotaNotificationEnabled = try c.decodeIfPresent(Bool.self, forKey: .lowQuotaNotificationEnabled) ?? true
        lowQuotaThresholdPercent = try c.decodeIfPresent(Int.self, forKey: .lowQuotaThresholdPercent) ?? 10
        didMigrateDefaultAutoRefresh = try c.decodeIfPresent(Bool.self, forKey: .didMigrateDefaultAutoRefresh) ?? false
        if !didMigrateDefaultAutoRefresh && autoRefreshMinutes == 0 {
            autoRefreshMinutes = 15
            didMigrateDefaultAutoRefresh = true
        }
        localPortMappings = try c.decodeIfPresent([LocalProxyPortMapping].self, forKey: .localPortMappings) ?? []
        proxyEnabled = try c.decodeIfPresent(Bool.self, forKey: .proxyEnabled) ?? true
    }
}

// MARK: - 2FA (TOTP) Entries

public enum TwoFactorAlgorithm: String, Codable, CaseIterable, Identifiable, Sendable {
    case sha1 = "SHA1"
    case sha256 = "SHA256"
    case sha512 = "SHA512"

    public var id: String { rawValue }
}

public struct TwoFactorEntry: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var issuer: String
    public var label: String
    public var secret: String
    public var digits: Int
    public var period: Int
    public var algorithm: TwoFactorAlgorithm
    public var linkedAccountId: String?
    public var notes: String?
    public var createdAt: Int64

    public init(
        id: UUID = UUID(),
        issuer: String = "Google",
        label: String,
        secret: String,
        digits: Int = 6,
        period: Int = 30,
        algorithm: TwoFactorAlgorithm = .sha1,
        linkedAccountId: String? = nil,
        notes: String? = nil,
        createdAt: Int64 = Int64(Date().timeIntervalSince1970)
    ) {
        self.id = id
        self.issuer = issuer
        self.label = label
        self.secret = secret
        self.digits = digits
        self.period = period
        self.algorithm = algorithm
        self.linkedAccountId = linkedAccountId
        self.notes = notes
        self.createdAt = createdAt
    }

    public var displayTitle: String {
        let i = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if !i.isEmpty && !l.isEmpty { return "\(i) · \(l)" }
        return !l.isEmpty ? l : (!i.isEmpty ? i : "未命名 2FA")
    }
}

public struct PersistedState: Codable, Equatable, Sendable {
    public var version: Int
    public var currentAccountId: String?
    public var accounts: [AntigravityAccount]
    public var settings: AppSettings
    public var twoFactorItems: [TwoFactorEntry]

    public init(
        version: Int = 1,
        currentAccountId: String? = nil,
        accounts: [AntigravityAccount] = [],
        settings: AppSettings = AppSettings(),
        twoFactorItems: [TwoFactorEntry] = []
    ) {
        self.version = version
        self.currentAccountId = currentAccountId
        self.accounts = accounts
        self.settings = settings
        self.twoFactorItems = twoFactorItems
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        currentAccountId = try c.decodeIfPresent(String.self, forKey: .currentAccountId)
        accounts = try c.decodeIfPresent([AntigravityAccount].self, forKey: .accounts) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        twoFactorItems = try c.decodeIfPresent([TwoFactorEntry].self, forKey: .twoFactorItems) ?? []
    }
}

// MARK: - Cached High-Performance Date Parsing Helper

public enum ISO8601DateParser {
    private static let lock = NSLock()
    private static let fractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let standardFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let displayTimestampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()
    private static var parseCache: [String: Date] = [:]

    public static func parse(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return lock.withLock {
            if let cached = parseCache[trimmed] {
                return cached
            }
            let parsed = fractionalFormatter.date(from: trimmed) ?? standardFormatter.date(from: trimmed)
            if let parsed {
                if parseCache.count > 256 { parseCache.removeAll(keepingCapacity: true) }
                parseCache[trimmed] = parsed
            }
            return parsed
        }
    }

    public static func formatUpdatedTime(_ timestamp: Int64) -> String {
        guard timestamp > 0 else { return "--" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestamp))
        return lock.withLock {
            displayTimestampFormatter.string(from: date)
        }
    }

    public static func formatCountdown(to date: Date?, now: Date = Date()) -> String {
        guard let date else { return "--" }
        let delta = Int(date.timeIntervalSince(now))
        if delta <= 0 { return "已重置" }
        let days = delta / 86400
        let hours = (delta % 86400) / 3600
        let minutes = (delta % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h \(minutes)m" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        return "\(max(1, minutes))m"
    }
}
