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
}
