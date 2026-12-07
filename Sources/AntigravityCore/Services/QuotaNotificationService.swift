import Foundation
import UserNotifications

// MARK: - Quota Alert & Smart Account Recommendation

public enum QuotaAlertKind: String, Sendable, Equatable {
    case lowQuota
    case quotaReset
}

public struct QuotaAlertEvent: Sendable, Equatable, Identifiable {
    public let id: String
    public let kind: QuotaAlertKind
    public let accountId: String
    public let accountDisplay: String
    public let bucketLabel: String
    public let percentage: Int

    public init(
        kind: QuotaAlertKind,
        accountId: String,
        accountDisplay: String,
        bucketLabel: String,
        percentage: Int
    ) {
        self.kind = kind
        self.accountId = accountId
        self.accountDisplay = accountDisplay
        self.bucketLabel = bucketLabel
        self.percentage = percentage
        self.id = "\(kind.rawValue)::\(accountId)::\(bucketLabel)"
    }

    public var notificationTitle: String {
        switch kind {
        case .lowQuota:
            return "配额即将耗尽 · \(accountDisplay)"
        case .quotaReset:
            return "配额已重置满血 · \(accountDisplay)"
        }
    }

    public var notificationBody: String {
        switch kind {
        case .lowQuota:
            return "\(bucketLabel) 仅剩 \(percentage)%，建议在「哈基米账号管理助手」一键切换满血账号。"
        case .quotaReset:
            return "\(bucketLabel) 已恢复至 \(percentage)%，随时可切回使用。"
        }
    }
}

public struct RecommendedAccountCandidate: Sendable, Equatable {
    public let account: AntigravityAccount
    public let minPercentage: Int
    public let averagePercentage: Int
    public let claudePercentage: Int
    public let geminiPercentage: Int
    public let reason: String

    public var shortSummary: String {
        let label: String
        if let notes = account.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            label = notes
        } else {
            label = account.email.split(separator: "@").first.map(String.init) ?? account.email
        }
        return "\(label)（最低 \(minPercentage)%）"
    }
}

public enum QuotaAdvisor {
    /// Picks the healthiest non-current account with the highest remaining quota.
    /// Returns `nil` if there is no eligible alternative account or if none improves over a healthy threshold.
    public static func recommendBestAccount(
        accounts: [AntigravityAccount],
        excludingAccountId: String?
    ) -> RecommendedAccountCandidate? {
        var best: (candidate: RecommendedAccountCandidate, score: Double)?

        for account in accounts {
            if let excludingAccountId, account.id == excludingAccountId { continue }
            if account.disabled { continue }
            guard let quota = account.quota, !quota.isForbidden else { continue }
            let allBuckets = quota.groups.flatMap(\.buckets)
            guard !allBuckets.isEmpty else { continue }

            let minPct = allBuckets.map(\.percentage).min() ?? 0
            let avgPct = Int(round(Double(allBuckets.map(\.percentage).reduce(0, +)) / Double(allBuckets.count)))
            let claudePct = groupMinimum(in: quota, keyword: "claude") ?? minPct
            let geminiPct = groupMinimum(in: quota, keyword: "gemini") ?? minPct

            // Skip completely exhausted accounts
            if minPct == 0 && avgPct < 20 { continue }

            // Weighted score: strongly favor high minimum & Claude/Gemini balance, slight tie-break for PRO/ULTRA + dedicated proxy
            var score = Double(minPct) * 2.4 + Double(avgPct) * 1.2 + Double(claudePct) * 0.8 + Double(geminiPct) * 0.6
            if let tier = account.effectiveTier?.uppercased() {
                if tier.contains("ULTRA") { score += 12 }
                else if tier.contains("PRO") { score += 6 }
            }
            if account.proxyConfig.mode == .mihomoNode {
                score += 2
            }

            let reason: String
            if minPct >= 95 {
                reason = "全模型满血（Claude \(claudePct)% · Gemini \(geminiPct)%）"
            } else {
                reason = "当前余量最高（Claude \(claudePct)% · Gemini \(geminiPct)%）"
            }

            let candidate = RecommendedAccountCandidate(
                account: account,
                minPercentage: minPct,
                averagePercentage: avgPct,
                claudePercentage: claudePct,
                geminiPercentage: geminiPct,
                reason: reason
            )

            if let existing = best {
                if score > existing.score {
                    best = (candidate, score)
                }
            } else {
                best = (candidate, score)
            }
        }

        return best?.candidate
    }

    /// Compares a previous and updated quota snapshot to detect low-quota warnings and quota resets.
    public static func detectAlerts(
        account: AntigravityAccount,
        previous: QuotaSnapshot?,
        current: QuotaSnapshot,
        thresholdPercent: Int,
        isCurrentAccount: Bool
    ) -> [QuotaAlertEvent] {
        guard !account.disabled, !current.isForbidden else { return [] }
        let clampedThreshold = max(1, min(50, thresholdPercent))
        let display: String
        if let notes = account.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
            display = notes
        } else {
            display = account.email
        }

        let prevMap = bucketMap(from: previous)
        var events: [QuotaAlertEvent] = []

        for group in current.groups {
            for bucket in group.buckets {
                let key = "\(group.name)::\(bucket.id)"
                let label = "\(shortGroupName(group.name)) \(bucket.windowBadge)"
                let prevPct = prevMap[key]

                // 1. Low-quota warning (primarily for active account, when dropping into <= threshold)
                if isCurrentAccount && bucket.percentage <= clampedThreshold {
                    let crossedBelow = (prevPct == nil) || (prevPct! > clampedThreshold)
                    if crossedBelow {
                        events.append(
                            QuotaAlertEvent(
                                kind: .lowQuota,
                                accountId: account.id,
                                accountDisplay: display,
                                bucketLabel: label,
                                percentage: bucket.percentage
                            )
                        )
                    }
                }

                // 2. Quota reset back to full (any account that was previously <= 50% and just reset to >= 95%)
                if let prevPct, prevPct <= 50 && bucket.percentage >= 95 {
                    events.append(
                        QuotaAlertEvent(
                            kind: .quotaReset,
                            accountId: account.id,
                            accountDisplay: display,
                            bucketLabel: label,
                            percentage: bucket.percentage
                        )
                    )
                }
            }
        }

        return events
    }

    private static func groupMinimum(in snapshot: QuotaSnapshot, keyword: String) -> Int? {
        let lowerKey = keyword.lowercased()
        let buckets = snapshot.groups
            .filter { $0.name.lowercased().contains(lowerKey) }
            .flatMap(\.buckets)
        return buckets.map(\.percentage).min()
    }

    private static func bucketMap(from snapshot: QuotaSnapshot?) -> [String: Int] {
        guard let snapshot else { return [:] }
        var map: [String: Int] = [:]
        for group in snapshot.groups {
            for bucket in group.buckets {
                map["\(group.name)::\(bucket.id)"] = bucket.percentage
            }
        }
        return map
    }

    private static func shortGroupName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("claude") { return "Claude" }
        if lower.contains("gemini") { return "Gemini" }
        return name
    }
}

/// Delivers native macOS UserNotifications when running from an `.app` bundle (safely no-ops during `swift test`).
public enum SystemNotificationService {
    private static var isSupportedBundle: Bool {
        Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    }

    public static func requestAuthorizationIfNeeded() {
        guard isSupportedBundle else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public static func deliver(_ event: QuotaAlertEvent) {
        guard isSupportedBundle else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            let send = {
                let content = UNMutableNotificationContent()
                content.title = event.notificationTitle
                content.body = event.notificationBody
                content.sound = .default
                let req = UNNotificationRequest(
                    identifier: "\(event.id)::\(Int(Date().timeIntervalSince1970 / 300))",
                    content: content,
                    trigger: nil
                )
                center.add(req, withCompletionHandler: nil)
            }
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                send()
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { send() }
                }
            default:
                break
            }
        }
    }
}
