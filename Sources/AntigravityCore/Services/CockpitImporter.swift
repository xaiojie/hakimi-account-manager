import CryptoKit
import Foundation

public struct CockpitImportResult: Sendable {
    public let accounts: [AntigravityAccount]
    public let currentAccountId: String?
    public let skippedCount: Int
    public let sourceDirectory: URL
}

public enum CockpitImportError: LocalizedError {
    case directoryNotFound(String)
    case noAccountsFound
    case keyReadFailed(String)
    case decryptionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .directoryNotFound(let path):
            return "未找到 Cockpit Tools 数据目录: \(path)"
        case .noAccountsFound:
            return "在 Cockpit Tools 目录中未找到可导入的 Antigravity 账号"
        case .keyReadFailed(let msg):
            return "读取本地加密密钥失败: \(msg)"
        case .decryptionFailed(let msg):
            return "解密账号文件失败: \(msg)"
        }
    }
}

/// Read-only importer for existing `~/.antigravity_cockpit` accounts (supports AES-256-GCM encrypted & plaintext JSON).
public enum CockpitImporter {
    public static var defaultCockpitDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".antigravity_cockpit", isDirectory: true)
    }

    public static func hasImportableAccounts(in directory: URL = defaultCockpitDirectory) -> Bool {
        let accountsDir = directory.appendingPathComponent("accounts", isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(at: accountsDir, includingPropertiesForKeys: nil) else {
            return false
        }
        return items.contains { $0.pathExtension.lowercased() == "json" }
    }

    public static func importAccounts(from directory: URL = defaultCockpitDirectory) throws -> CockpitImportResult {
        let fm = FileManager.default
        let accountsDir = directory.appendingPathComponent("accounts", isDirectory: true)
        guard fm.fileExists(atPath: accountsDir.path) else {
            throw CockpitImportError.directoryNotFound(accountsDir.path)
        }

        let key = try loadKeyIfPresent(in: directory)
        let currentAccountId = readCurrentAccountId(in: directory)

        let files = try fm.contentsOfDirectory(at: accountsDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var imported: [AntigravityAccount] = []
        var skipped = 0

        for file in files {
            do {
                let rawData = try Data(contentsOf: file)
                let decrypted = try decryptIfEncrypted(rawData, key: key)
                let decoded = try JSONDecoder().decode(CockpitAccountPayload.self, from: decrypted)
                if decoded.email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    skipped += 1
                    continue
                }
                imported.append(decoded.toAntigravityAccount())
            } catch {
                skipped += 1
            }
        }

        if imported.isEmpty {
            throw CockpitImportError.noAccountsFound
        }

        imported.sort { lhs, rhs in
            if lhs.id == currentAccountId { return true }
            if rhs.id == currentAccountId { return false }
            return lhs.createdAt < rhs.createdAt
        }

        return CockpitImportResult(
            accounts: imported,
            currentAccountId: currentAccountId,
            skippedCount: skipped,
            sourceDirectory: directory
        )
    }

    // MARK: - AES-256-GCM Envelope Decryption

    public static func decryptEnvelope(_ data: Data, key: SymmetricKey) throws -> Data {
        let envelope = try JSONDecoder().decode(SecureEnvelope.self, from: data)
        guard envelope.algorithm.uppercased() == "AES-256-GCM" else {
            throw CockpitImportError.decryptionFailed("不支持的算法: \(envelope.algorithm)")
        }
        guard let nonceBytes = Data(base64Encoded: envelope.nonce),
              let combinedCiphertext = Data(base64Encoded: envelope.ciphertext),
              combinedCiphertext.count >= 16 else {
            throw CockpitImportError.decryptionFailed("密文或 nonce 格式无效")
        }
        let nonce = try AES.GCM.Nonce(data: nonceBytes)
        let tagStart = combinedCiphertext.count - 16
        let ciphertext = combinedCiphertext.prefix(tagStart)
        let tag = combinedCiphertext.suffix(16)
        let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        return try AES.GCM.open(sealedBox, using: key)
    }

    private static func decryptIfEncrypted(_ data: Data, key: SymmetricKey?) throws -> Data {
        // Check if this JSON is a SecureAccountEnvelope
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           json["algorithm"] as? String != nil,
           json["nonce"] as? String != nil,
           json["ciphertext"] as? String != nil {
            guard let key else {
                throw CockpitImportError.keyReadFailed("缺少 secure-account-storage.key")
            }
            return try decryptEnvelope(data, key: key)
        }
        return data
    }

    private static func loadKeyIfPresent(in directory: URL) throws -> SymmetricKey? {
        let keyFile = directory.appendingPathComponent("secure-account-storage.key")
        guard FileManager.default.fileExists(atPath: keyFile.path) else {
            return nil
        }
        let raw = try String(contentsOf: keyFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = Data(base64Encoded: raw), decoded.count == 32 else {
            throw CockpitImportError.keyReadFailed("密钥长度不是 32 字节")
        }
        return SymmetricKey(data: decoded)
    }

    private static func readCurrentAccountId(in directory: URL) -> String? {
        let indexFile = directory.appendingPathComponent("accounts.json")
        guard let data = try? Data(contentsOf: indexFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj["current_account_id"] as? String
    }
}

// MARK: - Cockpit JSON Decoding Schemas

private struct SecureEnvelope: Decodable {
    let version: Int?
    let kind: String?
    let algorithm: String
    let key_id: String?
    let nonce: String
    let ciphertext: String
}

private struct CockpitTokenPayload: Decodable {
    let access_token: String
    let refresh_token: String
    let expires_in: Int64?
    let expiry_timestamp: Int64?
    let token_type: String?
    let id_token: String?
    let granted_scopes: String?
    let project_id: String?
    let oauth_client_key: String?
}

private struct CockpitSummaryWindow: Decodable {
    let id: String?
    let label: String?
    let display_name: String?
    let window: String?
    let percentage: Int?
    let reset_time: String?
    let summary_exhausted: Bool?
}

private struct CockpitSummaryGroup: Decodable {
    let id: String?
    let name: String?
    let label: String?
    let display_name: String?
    let windows: [CockpitSummaryWindow]?
}

private struct CockpitCreditInfo: Decodable {
    let credit_type: String?
    let credit_amount: String?
}

private struct CockpitQuotaPayload: Decodable {
    let last_updated: Int64?
    let subscription_tier: String?
    let is_forbidden: Bool?
    let quota_summary_groups: [CockpitSummaryGroup]?
    let credits: [CockpitCreditInfo]?
}

private struct CockpitAccountPayload: Decodable {
    let id: String
    let email: String
    let name: String?
    let notes: String?
    let tags: [String]?
    let token: CockpitTokenPayload
    let quota: CockpitQuotaPayload?
    let disabled: Bool?
    let disabled_reason: String?
    let created_at: Int64?
    let last_used: Int64?
    let last_switched_at: Int64?
    let egress_proxy_url: String?

    func toAntigravityAccount() -> AntigravityAccount {
        let tokenInfo = TokenInfo(
            accessToken: token.access_token,
            refreshToken: token.refresh_token,
            expiresIn: token.expires_in ?? 3600,
            expiryTimestamp: token.expiry_timestamp,
            tokenType: token.token_type ?? "Bearer",
            idToken: token.id_token,
            grantedScopes: token.granted_scopes,
            projectId: token.project_id,
            oauthClientKey: token.oauth_client_key
        )

        var snapshot: QuotaSnapshot?
        if let q = quota {
            let groups: [QuotaGroup] = (q.quota_summary_groups ?? []).compactMap { group in
                let groupName = group.display_name ?? group.label ?? group.name ?? "Quota"
                let buckets: [QuotaBucket] = (group.windows ?? []).enumerated().map { idx, win in
                    let pct = win.percentage ?? 0
                    return QuotaBucket(
                        id: win.id ?? "\(groupName)-\(idx)",
                        displayName: win.display_name ?? win.label ?? win.window ?? "Window",
                        window: win.window ?? win.label ?? "5h",
                        percentage: pct,
                        remainingFraction: Double(pct) / 100.0,
                        resetTime: win.reset_time,
                        isExhausted: win.summary_exhausted ?? (pct == 0)
                    )
                }
                guard !buckets.isEmpty else { return nil }
                return QuotaGroup(name: groupName, buckets: buckets)
            }
            let creditsInt = q.credits?
                .compactMap { $0.credit_amount.flatMap { Int($0) } }
                .first
            snapshot = QuotaSnapshot(
                groups: groups,
                creditsRemaining: creditsInt,
                subscriptionTier: q.subscription_tier,
                lastUpdated: q.last_updated ?? Int64(Date().timeIntervalSince1970),
                isForbidden: q.is_forbidden ?? false
            )
        }

        let proxyConfig: AccountProxyConfig
        if let legacyProxy = ProxyResolver.normalizeProxyURL(egress_proxy_url) {
            proxyConfig = AccountProxyConfig(mode: .custom, customURL: legacyProxy)
        } else {
            proxyConfig = .followGlobal
        }

        let now = Int64(Date().timeIntervalSince1970)
        return AntigravityAccount(
            id: id,
            email: email.trimmingCharacters(in: .whitespacesAndNewlines),
            name: name,
            notes: notes,
            tags: tags ?? [],
            token: tokenInfo,
            quota: snapshot,
            proxyConfig: proxyConfig,
            subscriptionTier: quota?.subscription_tier,
            disabled: disabled ?? false,
            disabledReason: disabled_reason,
            createdAt: created_at ?? now,
            lastUsedAt: last_used ?? now,
            lastSwitchedAt: last_switched_at
        )
    }
}
