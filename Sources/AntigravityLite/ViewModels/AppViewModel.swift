import AntigravityCore
import AppKit
import Foundation
import Observation

public enum AccountSortOption: String, CaseIterable, Identifiable {
    case defaultOrder = "默认排序"
    case emailAsc = "邮箱 A-Z"
    case quotaDesc = "剩余配额高→低"
    case recentSwitched = "最近切换"

    public var id: String { rawValue }
}

public enum ViewLayoutMode: String, CaseIterable {
    case grid
    case list
}

public struct ToastMessage: Equatable, Identifiable {
    public let id = UUID()
    public let text: String
    public let isError: Bool
}

@MainActor
@Observable
public final class AppViewModel {
    public var accounts: [AntigravityAccount] = []
    public var currentAccountId: String?
    public var systemActiveEmail: String?
    public var settings: AppSettings = AppSettings()

    // UI State
    public var searchText: String = ""
    public var sortOption: AccountSortOption = .defaultOrder
    public var layoutMode: ViewLayoutMode = .grid
    public var selectedAccountIds: Set<String> = []
    public var refreshingAccountIds: Set<String> = []
    public var isRefreshingAll: Bool = false
    public var isSwitching: Bool = false
    public var toast: ToastMessage?

    // Modal Presentation State
    public var switchSheetAccount: AntigravityAccount?
    public var editSheetAccount: AntigravityAccount?
    public var oauthTargetAccount: AntigravityAccount? // nil = add new, non-nil = reauthorize
    public var showOAuthSheet: Bool = false
    public var showBatchProxySheet: Bool = false
    public var showProxyPresetsSheet: Bool = false
    public var showSettingsSheet: Bool = false

    // Active OAuth Session
    public var oauthSession: OAuthSessionInfo?
    public var oauthBusy: Bool = false
    public var oauthError: String?

    private let store: AccountStore
    private let oauthService = GoogleOAuthService()
    private var toastTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?

    public init(store: AccountStore = AccountStore()) {
        self.store = store
        loadInitialState()
    }

    // MARK: - Computed Properties

    public var hasCockpitImportAvailable: Bool {
        CockpitImporter.hasImportableAccounts()
    }

    public var filteredAccounts: [AntigravityAccount] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = accounts.filter { account in
            guard !query.isEmpty else { return true }
            if account.email.lowercased().contains(query) { return true }
            if let name = account.name?.lowercased(), name.contains(query) { return true }
            if let notes = account.notes?.lowercased(), notes.contains(query) { return true }
            if account.tags.contains(where: { $0.lowercased().contains(query) }) { return true }
            return false
        }

        switch sortOption {
        case .defaultOrder:
            list.sort { lhs, rhs in
                let lActive = isCurrent(lhs)
                let rActive = isCurrent(rhs)
                if lActive != rActive { return lActive }
                return lhs.createdAt < rhs.createdAt
            }
        case .emailAsc:
            list.sort { $0.email.localizedCaseInsensitiveCompare($1.email) == .orderedAscending }
        case .quotaDesc:
            list.sort { ($0.quota?.lowestPercentage ?? -1) > ($1.quota?.lowestPercentage ?? -1) }
        case .recentSwitched:
            list.sort { ($0.lastSwitchedAt ?? 0) > ($1.lastSwitchedAt ?? 0) }
        }
        return list
    }

    public var currentAccount: AntigravityAccount? {
        if let currentAccountId, let match = accounts.first(where: { $0.id == currentAccountId }) {
            return match
        }
        if let email = systemActiveEmail {
            return accounts.first(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame })
        }
        return nil
    }

    public var isAllFilteredSelected: Bool {
        let visible = filteredAccounts
        guard !visible.isEmpty else { return false }
        return visible.allSatisfy { selectedAccountIds.contains($0.id) }
    }

    public func isCurrent(_ account: AntigravityAccount) -> Bool {
        if let currentAccountId, account.id == currentAccountId {
            return true
        }
        if let email = systemActiveEmail,
           account.email.caseInsensitiveCompare(email) == .orderedSame {
            return true
        }
        return false
    }

    // MARK: - Load & Persist

    private func loadInitialState() {
        let state = store.load()
        self.accounts = state.accounts
        self.currentAccountId = state.currentAccountId
        self.settings = state.settings

        // Auto-detect missing Desktop / CLI paths on first load
        var settingsChanged = false
        if settings.desktopLaunchPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let detectedDesktop = AntigravityLauncherService.detectDesktopPath() {
            settings.desktopLaunchPath = detectedDesktop
            settingsChanged = true
        }
        if settings.cliLaunchPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let detectedCLI = AntigravityLauncherService.detectCLIPath() {
            settings.cliLaunchPath = detectedCLI
            settingsChanged = true
        }

        refreshSystemActiveEmail()
        if settingsChanged {
            persist()
        }
        scheduleAutoRefreshIfNeeded()
    }

    public func refreshSystemActiveEmail() {
        systemActiveEmail = AntigravityCredentialService.detectCurrentActiveEmail()
        if let email = systemActiveEmail,
           let match = accounts.first(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            currentAccountId = match.id
        }
    }

    public func persist() {
        let state = PersistedState(
            version: 1,
            currentAccountId: currentAccountId,
            accounts: accounts,
            settings: settings
        )
        do {
            try store.save(state)
        } catch {
            showToast("保存数据失败: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Selection & Batch Operations

    public func toggleSelect(_ accountId: String) {
        if selectedAccountIds.contains(accountId) {
            selectedAccountIds.remove(accountId)
        } else {
            selectedAccountIds.insert(accountId)
        }
    }

    public func toggleSelectAllFiltered() {
        let visibleIds = Set(filteredAccounts.map(\.id))
        if visibleIds.isSubset(of: selectedAccountIds) {
            selectedAccountIds.subtract(visibleIds)
        } else {
            selectedAccountIds.formUnion(visibleIds)
        }
    }

    public func clearSelection() {
        selectedAccountIds.removeAll()
    }

    public func applyBatchProxy(_ config: AccountProxyConfig) {
        let count = AccountStore.applyBatchProxy(
            accounts: &accounts,
            targetIds: selectedAccountIds,
            proxyConfig: config
        )
        persist()
        showToast("已为 \(count) 个账号统一分配代理配置")
    }

    // MARK: - Import from Cockpit Tools

    public func importFromCockpitTools() {
        do {
            let result = try CockpitImporter.importAccounts()
            var added = 0
            var updated = 0

            for incoming in result.accounts {
                if let idx = accounts.firstIndex(where: {
                    $0.email.caseInsensitiveCompare(incoming.email) == .orderedSame
                }) {
                    var existing = accounts[idx]
                    existing.token = incoming.token
                    if existing.notes == nil || existing.notes?.isEmpty == true {
                        existing.notes = incoming.notes
                    }
                    if existing.tags.isEmpty {
                        existing.tags = incoming.tags
                    }
                    if existing.name == nil {
                        existing.name = incoming.name
                    }
                    if existing.quota == nil {
                        existing.quota = incoming.quota
                    }
                    if existing.subscriptionTier == nil {
                        existing.subscriptionTier = incoming.subscriptionTier
                    }
                    existing.disabled = incoming.disabled
                    existing.disabledReason = incoming.disabledReason
                    accounts[idx] = existing
                    updated += 1
                } else {
                    accounts.append(incoming)
                    added += 1
                }
            }

            if currentAccountId == nil, let importedCurrent = result.currentAccountId {
                currentAccountId = importedCurrent
            }
            refreshSystemActiveEmail()
            persist()
            showToast("从 Cockpit Tools 导入成功：新增 \(added) 个，更新 \(updated) 个账号")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - OAuth Add & In-Place Re-authorization

    public func beginOAuth(reauthorizeAccount: AntigravityAccount? = nil) {
        oauthTargetAccount = reauthorizeAccount
        oauthSession = nil
        oauthError = nil
        oauthBusy = true
        showOAuthSheet = true

        Task {
            do {
                let session = try await oauthService.startSession(expectedEmail: reauthorizeAccount?.email)
                self.oauthSession = session
                self.oauthBusy = false

                let proxy: ResolvedProxy
                if let reauthorizeAccount {
                    proxy = ProxyResolver.resolve(account: reauthorizeAccount, settings: settings)
                } else if let global = ProxyResolver.normalizeProxyURL(settings.globalProxyURL) {
                    proxy = .proxyURL(global)
                } else {
                    proxy = .followSystem
                }

                // Automatically open in default browser (works seamlessly with Finicky!)
                NSWorkspace.shared.open(session.authURL)

                let result = try await oauthService.waitForCallback(session: session, proxy: proxy)
                handleOAuthSuccess(result)
            } catch OAuthError.cancelled {
                // User closed sheet or switched to manual callback
            } catch {
                self.oauthBusy = false
                self.oauthError = error.localizedDescription
            }
        }
    }

    public func submitManualOAuthCallback(_ input: String) {
        guard let session = oauthSession else { return }
        oauthBusy = true
        oauthError = nil

        let proxy: ResolvedProxy
        if let target = oauthTargetAccount {
            proxy = ProxyResolver.resolve(account: target, settings: settings)
        } else if let global = ProxyResolver.normalizeProxyURL(settings.globalProxyURL) {
            proxy = .proxyURL(global)
        } else {
            proxy = .followSystem
        }

        Task {
            do {
                let result = try await oauthService.completeManually(input: input, session: session, proxy: proxy)
                handleOAuthSuccess(result)
            } catch {
                self.oauthBusy = false
                self.oauthError = error.localizedDescription
            }
        }
    }

    public func cancelOAuth() {
        oauthService.cancelActiveSession()
        oauthSession = nil
        oauthBusy = false
        oauthError = nil
        showOAuthSheet = false
    }

    private func handleOAuthSuccess(_ result: OAuthResult) {
        let now = Int64(Date().timeIntervalSince1970)
        var targetAccountId: String

        if let target = oauthTargetAccount,
           let idx = accounts.firstIndex(where: { $0.id == target.id }) {
            accounts[idx].token = result.token
            if let name = result.name, !name.isEmpty {
                accounts[idx].name = name
            }
            accounts[idx].disabled = false
            accounts[idx].disabledReason = nil
            accounts[idx].quotaError = nil
            accounts[idx].lastUsedAt = now
            targetAccountId = accounts[idx].id
            showToast("已完成 \(result.email) 的原地重新授权")
        } else if let idx = accounts.firstIndex(where: {
            $0.email.caseInsensitiveCompare(result.email) == .orderedSame
        }) {
            accounts[idx].token = result.token
            if let name = result.name, !name.isEmpty {
                accounts[idx].name = name
            }
            accounts[idx].disabled = false
            accounts[idx].disabledReason = nil
            accounts[idx].quotaError = nil
            accounts[idx].lastUsedAt = now
            targetAccountId = accounts[idx].id
            showToast("已更新现有账号 \(result.email) 的授权凭据")
        } else {
            let newAccount = AntigravityAccount(
                email: result.email,
                name: result.name,
                token: result.token,
                createdAt: now,
                lastUsedAt: now
            )
            accounts.append(newAccount)
            targetAccountId = newAccount.id
            showToast("已添加账号 \(result.email)")
        }

        persist()
        oauthSession = nil
        oauthBusy = false
        oauthError = nil
        showOAuthSheet = false

        // Trigger a fresh quota query automatically after login/re-auth
        if let acc = accounts.first(where: { $0.id == targetAccountId }) {
            Task { await refreshQuota(for: acc) }
        }
    }

    // MARK: - Switch & Launch (Antigravity Desktop & CLI Only, No IDE)

    public func performSwitch(
        account: AntigravityAccount,
        client: LaunchClient,
        launchAfterSwitch: Bool
    ) async {
        guard !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }

        let proxy = ProxyResolver.resolve(account: account, settings: settings)
        var workingAccount = account

        // Refresh access token if expired or expiring within 3 minutes
        if workingAccount.token.isExpiredOrExpiringSoon {
            do {
                let renewed = try await oauthService.refreshAccessToken(for: workingAccount, proxy: proxy)
                workingAccount.token = renewed
                if let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }) {
                    accounts[idx].token = renewed
                    accounts[idx].disabled = false
                    accounts[idx].disabledReason = nil
                }
            } catch {
                showToast("切换前刷新令牌失败（\(error.localizedDescription)），请先重新授权", isError: true)
                return
            }
        }

        let desktopPath = settings.desktopLaunchPath
        let cliPath = settings.cliLaunchPath
        let cliWorkDir = settings.cliWorkingDirectory
        let terminal = settings.defaultTerminal

        do {
            try await Task.detached(priority: .userInitiated) {
                if client == .desktop && launchAfterSwitch {
                    AntigravityLauncherService.closeRunningAntigravityDesktop()
                }
                try AntigravityCredentialService.writeCredentials(for: workingAccount, target: client)
                if launchAfterSwitch {
                    switch client {
                    case .desktop:
                        try AntigravityLauncherService.launchDesktop(launchPath: desktopPath, proxy: proxy)
                    case .cli:
                        try AntigravityLauncherService.launchCLIInTerminal(
                            cliPath: cliPath,
                            workingDirectory: cliWorkDir,
                            terminal: terminal,
                            proxy: proxy
                        )
                    }
                }
            }.value

            let now = Int64(Date().timeIntervalSince1970)
            currentAccountId = workingAccount.id
            systemActiveEmail = workingAccount.email
            if let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }) {
                accounts[idx].lastUsedAt = now
                accounts[idx].lastSwitchedAt = now
            }
            settings.defaultClient = client
            persist()
            switchSheetAccount = nil

            let actionLabel = launchAfterSwitch ? "切换并启动 \(client.title)" : "已切换账号（\(client.title)）"
            showToast("\(actionLabel)：\(workingAccount.email)")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Quota Refresh

    public func refreshQuota(for account: AntigravityAccount) async {
        guard !refreshingAccountIds.contains(account.id) else { return }
        refreshingAccountIds.insert(account.id)
        defer { refreshingAccountIds.remove(account.id) }

        let proxy = ProxyResolver.resolve(account: account, settings: settings)
        let cliPath = settings.cliLaunchPath

        do {
            let result = try await AgyQuotaService.fetchQuota(for: account, cliPath: cliPath, proxy: proxy)
            if let idx = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[idx].quota = result.quota
                accounts[idx].quotaError = nil
                accounts[idx].disabled = false
                accounts[idx].disabledReason = nil
                if let renewed = result.renewedToken {
                    accounts[idx].token = renewed
                }
            }
            persist()
        } catch {
            if let idx = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[idx].quotaError = error.localizedDescription
                if case AgyQuotaError.invalidGrant = error {
                    accounts[idx].disabled = true
                    accounts[idx].disabledReason = "invalid_grant"
                }
            }
            persist()
            showToast("\(account.email) 配额刷新失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func refreshAllQuotas(onlySelected: Bool = false) async {
        guard !isRefreshingAll else { return }
        let targets = onlySelected
            ? accounts.filter { selectedAccountIds.contains($0.id) }
            : accounts
        guard !targets.isEmpty else { return }

        isRefreshingAll = true
        defer { isRefreshingAll = false }

        // Bounded concurrency (max 3 simultaneous `agy` processes)
        let maxConcurrency = 3
        await withTaskGroup(of: Void.self) { group in
            var iterator = targets.makeIterator()
            for _ in 0..<min(maxConcurrency, targets.count) {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.refreshQuota(for: next)
                    }
                }
            }
            while await group.next() != nil {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.refreshQuota(for: next)
                    }
                }
            }
        }

        showToast("已完成 \(targets.count) 个账号的配额刷新")
    }

    // MARK: - Account CRUD

    public func updateAccount(_ updated: AntigravityAccount) {
        if let idx = accounts.firstIndex(where: { $0.id == updated.id }) {
            accounts[idx] = updated
            persist()
            showToast("已保存账号设置：\(updated.email)")
        }
    }

    public func deleteAccount(_ account: AntigravityAccount) {
        accounts.removeAll { $0.id == account.id }
        selectedAccountIds.remove(account.id)
        if currentAccountId == account.id {
            currentAccountId = nil
        }
        persist()
        showToast("已删除账号：\(account.email)")
    }

    public func updateSettings(_ newSettings: AppSettings) {
        settings = newSettings
        persist()
        scheduleAutoRefreshIfNeeded()
    }

    // MARK: - Auto Refresh Timer & Toasts

    private func scheduleAutoRefreshIfNeeded() {
        autoRefreshTask?.cancel()
        let minutes = settings.autoRefreshMinutes
        guard minutes > 0 else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled, let self else { break }
                await self.refreshAllQuotas()
            }
        }
    }

    public func showToast(_ text: String, isError: Bool = false) {
        toastTask?.cancel()
        toast = ToastMessage(text: text, isError: isError)
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 5 : 3))
            if !Task.isCancelled {
                self?.toast = nil
            }
        }
    }
}
