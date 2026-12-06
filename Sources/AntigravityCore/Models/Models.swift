import Foundation

// MARK: - Token & Account Models

public struct TokenInfo: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresIn: Int64
    public var expiryTimestamp: Int64
    public var tokenType: String
    public var idToken: String?
    public var grantedScopes: String?
    public var projectId: String?

    public init(
        accessToken: String,
        refreshToken: String,
        expiresIn: Int64 = 3600,
        expiryTimestamp: Int64? = nil,
        tokenType: String = "Bearer",
        idToken: String? = nil,
        grantedScopes: String? = nil,
        projectId: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
        self.expiryTimestamp = expiryTimestamp ?? (Int64(Date().timeIntervalSince1970) + expiresIn)
        self.tokenType = tokenType.isEmpty ? "Bearer" : tokenType
        self.idToken = idToken
        self.grantedScopes = grantedScopes
        self.projectId = projectId
    }

    public var isExpiredOrExpiringSoon: Bool {
        let now = Int64(Date().timeIntervalSince1970)
        return expiryTimestamp <= now + 180
    }
}

public struct QuotaBucket: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var displayName: String
    public var window: String // "5h" or "weekly" or custom
    public var percentage: Int // 0...100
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
        if lower.contains("5h") || lower.contains("five") {
            return "5h"
        }
        if lower.contains("week") || lower.contains("7d") {
            return "周"
        }
        return window
    }

    public var resetDate: Date? {
        guard let resetTime, !resetTime.isEmpty else { return nil }
        return ISO8601DateParser.parse(resetTime)
    }
}

public struct QuotaGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name }
    public var name: String // e.g. "Gemini", "Claude"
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
        let all = groups.flatMap(\.buckets).map(\.percentage)
        return all.min()
    }
}

// MARK: - Proxy Configuration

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
    case preset
    case custom

    public var displayName: String {
        switch self {
        case .followGlobal: return "跟随全局"
        case .direct: return "强制直连"
        case .preset: return "代理节点"
        case .custom: return "自定义代理"
        }
    }
}

public struct AccountProxyConfig: Codable, Equatable, Hashable, Sendable {
    public var mode: AccountProxyMode
    public var presetId: UUID?
    public var customURL: String?

    public init(mode: AccountProxyMode = .followGlobal, presetId: UUID? = nil, customURL: String? = nil) {
        self.mode = mode
        self.presetId = presetId
        self.customURL = customURL
    }

    public static let followGlobal = AccountProxyConfig(mode: .followGlobal)
    public static let direct = AccountProxyConfig(mode: .direct)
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

    public var bundleIdentifier: String {
        switch self {
        case .terminal: return "com.apple.Terminal"
        case .iterm: return "com.googlecode.iterm2"
        case .ghostty: return "com.mitchellh.ghostty"
        case .warp: return "dev.warp.Warp-Stable"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var desktopLaunchPath: String
    public var cliLaunchPath: String
    public var cliWorkingDirectory: String
    public var defaultClient: LaunchClient
    public var defaultTerminal: TerminalApp
    public var globalProxyURL: String
    public var proxyPresets: [ProxyPreset]
    public var autoRefreshMinutes: Int

    public init(
        desktopLaunchPath: String = "/Applications/Antigravity.app/Contents/MacOS/Antigravity",
        cliLaunchPath: String = "",
        cliWorkingDirectory: String = "",
        defaultClient: LaunchClient = .desktop,
        defaultTerminal: TerminalApp = .terminal,
        globalProxyURL: String = "",
        proxyPresets: [ProxyPreset] = [],
        autoRefreshMinutes: Int = 0
    ) {
        self.desktopLaunchPath = desktopLaunchPath
        self.cliLaunchPath = cliLaunchPath
        self.cliWorkingDirectory = cliWorkingDirectory
        self.defaultClient = defaultClient
        self.defaultTerminal = defaultTerminal
        self.globalProxyURL = globalProxyURL
        self.proxyPresets = proxyPresets
        self.autoRefreshMinutes = autoRefreshMinutes
    }
}

public struct PersistedState: Codable, Equatable, Sendable {
    public var version: Int
    public var currentAccountId: String?
    public var accounts: [AntigravityAccount]
    public var settings: AppSettings

    public init(
        version: Int = 1,
        currentAccountId: String? = nil,
        accounts: [AntigravityAccount] = [],
        settings: AppSettings = AppSettings()
    ) {
        self.version = version
        self.currentAccountId = currentAccountId
        self.accounts = accounts
        self.settings = settings
    }
}

// MARK: - Date Parsing Helper

public enum ISO8601DateParser {
    public static func parse(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: trimmed)
    }

    public static func formatCountdown(to date: Date?, now: Date = Date()) -> String {
        guard let date else { return "--" }
        let delta = Int(date.timeIntervalSince(now))
        if delta <= 0 { return "已重置" }
        let days = delta / 86400
        let hours = (delta % 86400) / 3600
        let minutes = (delta % 3600) / 60
        if days > 0 {
            return "\(days)天 \(hours)小时"
        }
        if hours > 0 {
            return "\(hours)小时 \(minutes)分"
        }
        return "\(max(1, minutes))分钟"
    }
}
