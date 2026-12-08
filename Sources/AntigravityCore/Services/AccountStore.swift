import Foundation

public final class AccountStore: @unchecked Sendable {
    public let storageDirectory: URL
    public var stateFileURL: URL { storageDirectory.appendingPathComponent("state.json") }

    private let fileManager = FileManager.default
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(storageDirectory: URL? = nil) {
        if let storageDirectory {
            self.storageDirectory = storageDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageDirectory = appSupport.appendingPathComponent("AntigravityLite", isDirectory: true)
        }
        self.encoder = JSONEncoder()
        self.encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.decoder = JSONDecoder()
    }

    public func load() -> PersistedState {
        guard fileManager.fileExists(atPath: stateFileURL.path),
              let data = try? Data(contentsOf: stateFileURL),
              let state = try? decoder.decode(PersistedState.self, from: data) else {
            return PersistedState()
        }
        return state
    }

    public func save(_ state: PersistedState) throws {
        try fileManager.createDirectory(at: storageDirectory, withIntermediateDirectories: true)
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: storageDirectory.path)

        let data = try encoder.encode(state)
        let tempURL = storageDirectory.appendingPathComponent("state.json.tmp.\(UUID().uuidString)")
        try data.write(to: tempURL, options: [.atomic])
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)

        if fileManager.fileExists(atPath: stateFileURL.path) {
            _ = try fileManager.replaceItemAt(stateFileURL, withItemAt: tempURL)
        } else {
            try fileManager.moveItem(at: tempURL, to: stateFileURL)
        }
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateFileURL.path)
    }

    /// Apply a uniform proxy configuration to a set of account IDs.
    public static func applyBatchProxy(
        accounts: inout [AntigravityAccount],
        targetIds: Set<String>,
        proxyConfig: AccountProxyConfig
    ) -> Int {
        var updated = 0
        for index in accounts.indices where targetIds.contains(accounts[index].id) {
            accounts[index].proxyConfig = proxyConfig
            updated += 1
        }
        return updated
    }

    // MARK: - Portable Account + 2FA Import / Export Bundle

    public struct AccountTransferBundle: Codable, Equatable, Sendable {
        public var format: String
        public var exportedAt: Int64
        public var accounts: [AntigravityAccount]
        public var twoFactorItems: [TwoFactorEntry]

        public init(
            format: String = "hakimi-accounts-v1",
            exportedAt: Int64 = Int64(Date().timeIntervalSince1970),
            accounts: [AntigravityAccount],
            twoFactorItems: [TwoFactorEntry] = []
        ) {
            self.format = format
            self.exportedAt = exportedAt
            self.accounts = accounts
            self.twoFactorItems = twoFactorItems
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            format = try c.decodeIfPresent(String.self, forKey: .format) ?? "hakimi-accounts-v1"
            exportedAt = try c.decodeIfPresent(Int64.self, forKey: .exportedAt) ?? Int64(Date().timeIntervalSince1970)
            accounts = try c.decodeIfPresent([AntigravityAccount].self, forKey: .accounts) ?? []
            twoFactorItems = try c.decodeIfPresent([TwoFactorEntry].self, forKey: .twoFactorItems) ?? []
        }
    }

    public static func encodeTransferBundle(
        accounts: [AntigravityAccount],
        twoFactorItems: [TwoFactorEntry]
    ) throws -> Data {
        let accountIds = Set(accounts.map(\.id))
        let emailSet = Set(accounts.map { $0.email.lowercased() })
        let matched2FA = twoFactorItems.filter { entry in
            if let linked = entry.linkedAccountId, accountIds.contains(linked) { return true }
            return emailSet.contains(entry.label.lowercased())
        }
        let bundle = AccountTransferBundle(
            accounts: accounts,
            twoFactorItems: matched2FA
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(bundle)
    }

    /// Decodes a Hakimi export bundle, a full `state.json`, a plain `[AntigravityAccount]` array,
    /// or generic Cockpit/JSON account entries (`email` + `refresh_token` / `access_token`).
    public static func decodeTransferBundle(from data: Data) throws -> AccountTransferBundle {
        let dec = JSONDecoder()

        // 1. Standard Hakimi transfer bundle or full state.json
        if let bundle = try? dec.decode(AccountTransferBundle.self, from: data),
           (!bundle.accounts.isEmpty || !bundle.twoFactorItems.isEmpty) {
            return bundle
        }

        // 2. Plain array of AntigravityAccount
        if let list = try? dec.decode([AntigravityAccount].self, from: data), !list.isEmpty {
            return AccountTransferBundle(accounts: list, twoFactorItems: [])
        }

        // 3. Fallback: generic JSON array or `{ accounts: [...] }` with snake_case / camelCase token fields
        if let rawObj = try? JSONSerialization.jsonObject(with: data) {
            let rawList: [[String: Any]]
            if let arr = rawObj as? [[String: Any]] {
                rawList = arr
            } else if let dict = rawObj as? [String: Any], let arr = dict["accounts"] as? [[String: Any]] {
                rawList = arr
            } else {
                rawList = []
            }

            let parsed: [AntigravityAccount] = rawList.compactMap { item in
                guard let email = (item["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !email.isEmpty else { return nil }
                let tokenObj = item["token"] as? [String: Any]
                let refresh = (tokenObj?["refreshToken"] as? String)
                    ?? (tokenObj?["refresh_token"] as? String)
                    ?? (item["refreshToken"] as? String)
                    ?? (item["refresh_token"] as? String)
                    ?? ""
                let access = (tokenObj?["accessToken"] as? String)
                    ?? (tokenObj?["access_token"] as? String)
                    ?? (item["accessToken"] as? String)
                    ?? (item["access_token"] as? String)
                    ?? ""
                guard !refresh.isEmpty || !access.isEmpty else { return nil }
                let token = TokenInfo(
                    accessToken: access,
                    refreshToken: refresh,
                    expiresIn: (tokenObj?["expiresIn"] as? Int64) ?? 3600,
                    expiryTimestamp: (tokenObj?["expiryTimestamp"] as? Int64) ?? 0,
                    idToken: (tokenObj?["idToken"] as? String) ?? (tokenObj?["id_token"] as? String)
                )
                return AntigravityAccount(
                    id: (item["id"] as? String) ?? UUID().uuidString,
                    email: email,
                    name: item["name"] as? String,
                    notes: item["notes"] as? String,
                    tags: (item["tags"] as? [String]) ?? [],
                    token: token
                )
            }
            if !parsed.isEmpty {
                return AccountTransferBundle(accounts: parsed, twoFactorItems: [])
            }
        }

        throw NSError(
            domain: "AccountTransfer",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "无法识别该导入文件格式，请选择哈基米导出的 JSON 账号文件或 state.json"]
        )
    }
}
