import AntigravityCore
import AppKit
import Foundation
import Observation
import UniformTypeIdentifiers

public enum MainSection: String, CaseIterable, Identifiable {
    case accounts = "账号管理"
    case usage = "用量统计"
    case proxy = "代理"
    case twoFactor = "2FA 验证"
    case plugins = "插件管理"

    public var id: String { rawValue }
}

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
    public var activeSection: MainSection = .accounts
    public var accounts: [AntigravityAccount] = []
    public var currentAccountId: String?
    public var systemActiveEmail: String?
    public var settings: AppSettings = AppSettings()
    public var twoFactorItems: [TwoFactorEntry] = []
    public var installedPlugins: [InstalledAntigravityPlugin] = []
    public var detectedNodeVersion: String?
    public var pluginBusyId: String?
    public var pluginLogTitle: String = ""
    public var pluginLogs: [String] = []
    public var showPluginLogConsole: Bool = false

    // In-App Auto Update State
    public var currentAppVersion: String = AppUpdateService.currentAppVersion()
    public var availableUpdate: AppReleaseInfo?
    public var isCheckingUpdate: Bool = false
    public var isInstallingUpdate: Bool = false
    public var isQuittingForUpdate: Bool = false
    public var updateProgress: Double = 0
    public var updateStatusText: String = ""
    public var updateError: String?

    // Local Token Usage & Client Version State
    public var tokenUsage: TokenUsageDashboardSnapshot = .empty
    public var tokenUsageRange: TokenUsageRangePreset = .thirtyDays
    public var tokenUsageSource: TokenUsageSourceFilter = .all
    public var tokenUsageGranularity: TokenUsageGranularity = .day
    public var isLoadingTokenUsage: Bool = false
    public var clientVersions: ClientVersionStatus = ClientVersionStatus()
    public var isCheckingClientVersions: Bool = false

    // Login Item, Exit IP, Failover & Local Port Mapping State
    public var loginItemState: LoginItemState = LoginItemService.currentState()
    public var exitInfoByAccountId: [String: ProxyExitInfo] = [:]
    public var checkingExitAccountIds: Set<String> = []
    public var globalExitInfo: ProxyExitInfo?
    public var isCheckingGlobalExit: Bool = false
    public var failoverSuggestion: ProxyFailoverSuggestion?
    public var isFindingFailover: Bool = false
    public var busyPortMappingIds: Set<UUID> = []
    public var exitInfoByMappingId: [UUID: ProxyExitInfo] = [:]
    public var checkingExitMappingIds: Set<UUID> = []
    public var portMappingErrorById: [UUID: String] = [:]

    // Mihomo Kernel & Subscription State
    public var mihomoStatus: MihomoEngineStatus = MihomoEngineStatus(isInstalled: false)
    public var isDownloadingMihomo: Bool = false
    public var mihomoDownloadProgress: Double = 0
    public var isImportingProxySource: Bool = false
    public var refreshingSourceIds: Set<UUID> = []
    public var testingNodeKeys: Set<String> = [] // "\(sourceId)::\(nodeName)"

    // UI State
    public var searchText: String = ""
    public var sortOption: AccountSortOption = .defaultOrder
    public var layoutMode: ViewLayoutMode = .list
    public var selectedAccountIds: Set<String> = []
    public var refreshingAccountIds: Set<String> = []
    public var isRefreshingAll: Bool = false
    public var isSwitching: Bool = false
    public var switchError: String?
    public var liveTunnelVersion: Int = 0
    public var runningDesktopProxyStatus: RunningAntigravityProxyStatus?
    public var avatarImages: [String: NSImage] = [:]
    public var toast: ToastMessage?

    // Modal Presentation State
    public var switchSheetAccount: AntigravityAccount?
    public var editSheetAccount: AntigravityAccount?
    public var oauthTargetAccount: AntigravityAccount?
    public var showOAuthSheet: Bool = false
    public var showBatchProxySheet: Bool = false
    public var showAddMihomoProxySheet: Bool = false
    public var showSettingsSheet: Bool = false
    public var showAddTwoFactorSheet: Bool = false
    public var editingTwoFactorEntry: TwoFactorEntry?
    public var showInstallPluginSheet: Bool = false
    public var showUpdateSheet: Bool = false

    // Active OAuth Session
    public var oauthSession: OAuthSessionInfo?
    public var oauthBusy: Bool = false
    public var oauthError: String?

    private let store: AccountStore
    private let oauthService = GoogleOAuthService()
    private var toastTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?
    private var telemetryTask: Task<Void, Never>?
    private var fetchingAvatarIds: Set<String> = []

    public init(store: AccountStore = AccountStore()) {
        self.store = store
        loadInitialState()
        AppLifecycleBridge.shared.viewModel = self
    }

    // MARK: - Computed Properties

    public var recommendedBestAccount: RecommendedAccountCandidate? {
        QuotaAdvisor.recommendBestAccount(
            accounts: accounts,
            excludingAccountId: currentAccount?.id
        )
    }

    public var isCurrentAccountLowQuota: Bool {
        guard let current = currentAccount, let lowest = current.quota?.lowestPercentage else { return false }
        return lowest <= max(10, settings.lowQuotaThresholdPercent)
    }

    public var shouldPromptQuitConfirmation: Bool {
        guard !isQuittingForUpdate, settings.confirmQuitWhenProxyActive else { return false }
        if settings.proxyEnabled,
           let current = currentAccount,
           let stats = activeRouteStats(for: current),
           stats.isListening {
            if let liveStatus = runningDesktopProxyStatus, liveStatus.isRunning {
                return true
            }
            if stats.activeConnections > 0 {
                return true
            }
        }
        // Also protect active BitBrowser / third-party local port mappings
        for mapping in settings.localPortMappings where mapping.enabled {
            if portMappingStats(for: mapping)?.isListening == true {
                return true
            }
        }
        return false
    }

    public var hasCockpitImportAvailable: Bool {
        CockpitImporter.hasImportableAccounts()
    }

    public var hasCockpitProxyImportAvailable: Bool {
        MihomoSubscriptionService.hasCockpitProxySources()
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
        if let currentAccountId, account.id == currentAccountId { return true }
        if let email = systemActiveEmail,
           account.email.caseInsensitiveCompare(email) == .orderedSame { return true }
        return false
    }

    public func nodeTestKey(sourceId: UUID, nodeName: String) -> String {
        "\(sourceId.uuidString)::\(nodeName)"
    }

    // MARK: - Load & Persist

    private func loadInitialState() {
        let state = store.load()
        self.accounts = state.accounts
        self.currentAccountId = state.currentAccountId
        self.settings = state.settings
        self.twoFactorItems = state.twoFactorItems

        var settingsChanged = false
        // Backfill proxy group members & strip legacy built-in control nodes (e.g. PASS-RULE)
        for sIdx in settings.mihomoSources.indices {
            let source = settings.mihomoSources[sIdx]
            let needsMembers = source.nodes.contains { $0.isGroup && $0.members.isEmpty }
            let hasControlNodes = source.nodes.contains { $0.isBuiltInControlNode }
            if needsMembers || hasControlNodes {
                let extracted = needsMembers
                    ? MihomoRuntimeService.extractGroupMembers(from: source.rawConfigText, isJSON: source.configIsJSON)
                    : [:]
                var cleaned: [MihomoNode] = []
                for var node in source.nodes where !node.isBuiltInControlNode {
                    if node.isGroup && node.members.isEmpty, let m = extracted[node.name] {
                        node.members = m
                    }
                    cleaned.append(node)
                }
                settings.mihomoSources[sIdx].nodes = cleaned
                settingsChanged = true
            }
        }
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
        refreshMihomoStatus()
        refreshInstalledPlugins()
        loadCachedAvatars()
        if settingsChanged {
            persist()
        }
        if settings.lowQuotaNotificationEnabled {
            SystemNotificationService.requestAuthorizationIfNeeded()
        }
        refreshLoginItemState()
        scheduleAutoRefreshIfNeeded()
        prewarmActiveTunnelIfNeeded()
        startEnabledPortMappingsIfNeeded()
        startTelemetryMonitor()
        Task {
            await self.refreshClientVersions()
            await self.refreshTokenUsage(forceRescan: false)
        }
    }

    // MARK: - Local Token Usage & Client Version Detection

    public func refreshTokenUsage(forceRescan: Bool = false) async {
        guard !isLoadingTokenUsage else { return }
        isLoadingTokenUsage = true
        let range = tokenUsageRange
        let source = tokenUsageSource
        let granularity = tokenUsageGranularity
        let snapshot = await Task.detached(priority: .utility) {
            LocalTokenUsageService.shared.buildDashboard(
                range: range,
                sourceFilter: source,
                granularity: granularity,
                forceRescan: forceRescan
            )
        }.value
        self.tokenUsage = snapshot
        self.isLoadingTokenUsage = false
    }

    public func setTokenUsageRange(_ range: TokenUsageRangePreset) {
        tokenUsageRange = range
        if range == .today && tokenUsageGranularity == .week {
            tokenUsageGranularity = .hour
        } else if range != .today && tokenUsageGranularity == .hour {
            tokenUsageGranularity = .day
        }
        Task { await refreshTokenUsage(forceRescan: false) }
    }

    public func setTokenUsageSource(_ source: TokenUsageSourceFilter) {
        tokenUsageSource = source
        Task { await refreshTokenUsage(forceRescan: false) }
    }

    public func setTokenUsageGranularity(_ granularity: TokenUsageGranularity) {
        tokenUsageGranularity = granularity
        Task { await refreshTokenUsage(forceRescan: false) }
    }

    public func refreshClientVersions() async {
        guard !isCheckingClientVersions else { return }
        isCheckingClientVersions = true
        let dPath = settings.desktopLaunchPath
        let cPath = settings.cliLaunchPath
        let status = await Task.detached(priority: .utility) {
            AntigravityLauncherService.detectClientVersions(desktopPath: dPath, cliPath: cPath)
        }.value
        self.clientVersions = status
        self.isCheckingClientVersions = false
    }

    public func launchCLIUpdate() async {
        let cliPath = settings.cliLaunchPath
        let terminal = settings.defaultTerminal
        let proxy = (try? await resolveLiveProxy(for: currentAccount)) ?? .followSystem
        do {
            try await Task.detached(priority: .userInitiated) {
                try AntigravityLauncherService.launchCLIUpdateInTerminal(
                    cliPath: cliPath,
                    terminal: terminal,
                    proxy: proxy
                )
            }.value
            showToast("已在终端启动 agy CLI 更新命令，完成后点击「检测」刷新版本")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    /// Launches an isolated multi-account `agy CLI` session in a new terminal without modifying
    /// the global Antigravity Desktop or default CLI login credentials.
    public func launchIsolatedCLI(for account: AntigravityAccount) async {
        guard !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }

        let proxy: ResolvedProxy
        do {
            proxy = try await resolveLiveProxy(for: account)
        } catch {
            showToast("启动独立 CLI 代理失败：\(error.localizedDescription)", isError: true)
            return
        }

        var workingAccount = account
        if workingAccount.token.isExpiredOrExpiringSoon {
            do {
                let renewed = try await oauthService.refreshAccessToken(
                    for: workingAccount,
                    cliPath: settings.cliLaunchPath,
                    proxy: proxy
                )
                workingAccount.token = renewed
                if let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }) {
                    accounts[idx].token = renewed
                    accounts[idx].disabled = false
                    accounts[idx].disabledReason = nil
                }
                persist()
            } catch {
                showToast("独立 CLI 刷新令牌失败（\(error.localizedDescription)），请先重新授权", isError: true)
                return
            }
        }

        let cliPath = settings.cliLaunchPath
        let cliWorkDir = settings.cliWorkingDirectory
        let terminal = settings.defaultTerminal
        do {
            try await Task.detached(priority: .userInitiated) {
                try AntigravityLauncherService.launchIsolatedCLIInTerminal(
                    account: workingAccount,
                    cliPath: cliPath,
                    workingDirectory: cliWorkDir,
                    terminal: terminal,
                    proxy: proxy
                )
            }.value

            let proxyHint: String
            if !settings.proxyEnabled {
                proxyHint = " · 未启用代理"
            } else if case .proxyURL(let u) = proxy, let p = URLComponents(string: u)?.port {
                proxyHint = " · 代理 127.0.0.1:\(p)"
            } else {
                proxyHint = ""
            }
            showToast("已独立多开 agy CLI：\(workingAccount.email)\(proxyHint)（不影响桌面端登录）")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    private func loadCachedAvatars() {
        var loaded: [String: NSImage] = [:]
        for account in accounts {
            if let fileURL = GoogleAvatarService.existingCachedAvatarURL(for: account.id),
               let image = NSImage(contentsOf: fileURL) {
                loaded[account.id] = image
            }
        }
        self.avatarImages = loaded
    }

    public func avatarImage(for account: AntigravityAccount) -> NSImage? {
        avatarImages[account.id]
    }

    public func syncMissingAvatars(force: Bool = false) async {
        let targets = accounts.filter { account in
            force || avatarImages[account.id] == nil
        }
        guard !targets.isEmpty else { return }

        let maxConcurrency = 3
        await withTaskGroup(of: Void.self) { group in
            var iterator = targets.makeIterator()
            for _ in 0..<min(maxConcurrency, targets.count) {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.fetchAvatarIfNeeded(for: next, force: force)
                    }
                }
            }
            while await group.next() != nil {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.fetchAvatarIfNeeded(for: next, force: force)
                    }
                }
            }
        }
    }

    public func fetchAvatarIfNeeded(for account: AntigravityAccount, force: Bool = false) async {
        guard force || avatarImages[account.id] == nil else { return }
        guard !fetchingAvatarIds.contains(account.id) else { return }
        fetchingAvatarIds.insert(account.id)
        defer { fetchingAvatarIds.remove(account.id) }

        let proxy = (try? await resolveLiveProxy(for: account)) ?? .followSystem

        // 1. Try existing saved URL or id_token JWT picture claim first (zero extra API call)
        var pictureURL = account.avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        if pictureURL?.isEmpty ?? true {
            pictureURL = GoogleAvatarService.extractPictureFromJWT(account.token.idToken)
        }

        var workingAccount = account
        var stateDirty = false

        // 2. If still missing (or forced refresh), call Google OAuth2 userinfo endpoint
        if force || (pictureURL?.isEmpty ?? true) {
            var accessToken = workingAccount.token.accessToken
            var didRefreshToken = false

            if workingAccount.token.isExpiredOrExpiringSoon,
               !workingAccount.token.refreshToken.isEmpty {
                if let renewed = try? await oauthService.refreshAccessToken(
                    for: workingAccount,
                    cliPath: settings.cliLaunchPath,
                    proxy: proxy
                ) {
                    workingAccount.token = renewed
                    accessToken = renewed.accessToken
                    didRefreshToken = true
                    if let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }) {
                        accounts[idx].token = renewed
                        stateDirty = true
                    }
                    if pictureURL?.isEmpty ?? true {
                        pictureURL = GoogleAvatarService.extractPictureFromJWT(renewed.idToken)
                    }
                }
            }

            if (force || (pictureURL?.isEmpty ?? true)), !accessToken.isEmpty {
                var profile = try? await oauthService.fetchUserProfile(accessToken: accessToken, proxy: proxy)
                // If accessToken returned 401 even though local expiry timestamp looked valid, refresh once & retry
                if profile == nil, !didRefreshToken, !workingAccount.token.refreshToken.isEmpty {
                    if let renewed = try? await oauthService.refreshAccessToken(
                        for: workingAccount,
                        cliPath: settings.cliLaunchPath,
                        proxy: proxy
                    ) {
                        workingAccount.token = renewed
                        accessToken = renewed.accessToken
                        if let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }) {
                            accounts[idx].token = renewed
                            stateDirty = true
                        }
                        if pictureURL?.isEmpty ?? true {
                            pictureURL = GoogleAvatarService.extractPictureFromJWT(renewed.idToken)
                        }
                        if force || (pictureURL?.isEmpty ?? true) {
                            profile = try? await oauthService.fetchUserProfile(accessToken: accessToken, proxy: proxy)
                        }
                    }
                }

                if let profile {
                    if let pic = profile.picture, !pic.isEmpty {
                        pictureURL = pic
                    }
                    if let name = profile.name, !name.isEmpty,
                       let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }),
                       accounts[idx].name?.isEmpty ?? true {
                        accounts[idx].name = name
                        stateDirty = true
                    }
                }
            }
        }

        guard let finalURL = pictureURL, !finalURL.isEmpty else {
            if stateDirty { persist() }
            return
        }

        if let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }),
           accounts[idx].avatarURL != finalURL {
            accounts[idx].avatarURL = finalURL
            stateDirty = true
        }
        if stateDirty { persist() }

        do {
            let localURL = try await GoogleAvatarService.downloadAndCacheAvatar(
                urlString: finalURL,
                accountId: workingAccount.id,
                proxy: proxy
            )
            if let image = NSImage(contentsOf: localURL) {
                avatarImages[workingAccount.id] = image
            }
        } catch {
            DiagnosticLog.warn("avatar", "download failed for \(workingAccount.email): \(error.localizedDescription)")
        }
    }

    private func startTelemetryMonitor() {
        telemetryTask?.cancel()
        telemetryTask = Task { [weak self] in
            var tickCount = 0
            var dirtyTraffic = false
            while !Task.isCancelled {
                let status = await Task.detached(priority: .utility) {
                    AntigravityLauncherService.inspectRunningAntigravityProxyStatus()
                }.value
                await MainActor.run {
                    guard let self else { return }
                    self.runningDesktopProxyStatus = status
                    if self.applyPendingAppTrafficDeltas() {
                        dirtyTraffic = true
                    }
                    tickCount &+= 1
                    if dirtyTraffic && tickCount % 5 == 0 {
                        dirtyTraffic = false
                        self.persist()
                    }
                    self.liveTunnelVersion &+= 1
                }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    public func prewarmActiveTunnelIfNeeded() {
        let targetAccount = currentAccount
        let shouldPrewarmProxy = settings.proxyEnabled && mihomoStatus.isInstalled
        Task {
            if shouldPrewarmProxy {
                _ = try? await resolveLiveProxy(for: targetAccount)
                self.liveTunnelVersion &+= 1
            }
            await self.syncMissingAvatars()
            await self.checkForUpdates(silent: true)
        }
    }

    public func setProxyEnabled(_ enabled: Bool) {
        guard settings.proxyEnabled != enabled else { return }
        settings.proxyEnabled = enabled
        persist()

        if !enabled {
            for stats in LocalProxyRouter.shared.allStats() where !stats.routeKey.hasPrefix("portmap:") {
                LocalProxyRouter.shared.stopRoute(routeKey: stats.routeKey)
            }
            globalExitInfo = nil
            exitInfoByAccountId.removeAll()
            failoverSuggestion = nil
            liveTunnelVersion &+= 1
            showToast("已关闭全局代理：后续启动 Antigravity / agy CLI 将不走代理")
        } else {
            liveTunnelVersion &+= 1
            if mihomoStatus.isInstalled {
                let targetAccount = currentAccount
                Task {
                    _ = try? await resolveLiveProxy(for: targetAccount)
                    self.liveTunnelVersion &+= 1
                }
            }
            showToast("已开启全局代理")
        }
    }

    public func activeRouteStats(for account: AntigravityAccount) -> ProxyRouteStats? {
        _ = liveTunnelVersion
        guard settings.proxyEnabled else { return nil }
        if let stats = LocalProxyRouter.shared.stats(for: ProxyResolver.routeKey(for: account)) {
            return stats
        }
        return LocalProxyRouter.shared.stats(for: ProxyResolver.globalRouteKey)
    }

    public func activeTunnelPort(for account: AntigravityAccount) -> UInt16? {
        activeRouteStats(for: account)?.port
    }

    public func refreshSystemActiveEmail() {
        systemActiveEmail = AntigravityCredentialService.detectCurrentActiveEmail()
        if let email = systemActiveEmail,
           let match = accounts.first(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            currentAccountId = match.id
        }
    }

    @discardableResult
    private func applyPendingAppTrafficDeltas() -> Bool {
        let deltas = LocalProxyRouter.shared.drainAppTrafficDeltas()
        guard !deltas.isEmpty else { return false }
        var changed = false
        for (sourceId, bytes) in deltas where bytes > 0 {
            if let idx = settings.mihomoSources.firstIndex(where: { $0.id == sourceId }) {
                settings.mihomoSources[idx].appTrackedBytes &+= bytes
                changed = true
            }
        }
        return changed
    }

    public func resetAppTrackedTraffic(for source: MihomoProxySource) {
        _ = applyPendingAppTrafficDeltas()
        if let idx = settings.mihomoSources.firstIndex(where: { $0.id == source.id }) {
            settings.mihomoSources[idx].appTrackedBytes = 0
            persist()
            showToast("已清零「\(source.name)」的本工具/agy 流量统计")
        }
    }

    public func persist() {
        _ = applyPendingAppTrafficDeltas()
        let state = PersistedState(
            version: 1,
            currentAccountId: currentAccountId,
            accounts: accounts,
            settings: settings,
            twoFactorItems: twoFactorItems
        )
        do {
            try store.save(state)
        } catch {
            showToast("保存数据失败: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Mihomo Engine Management

    public func refreshMihomoStatus() {
        mihomoStatus = MihomoEngineManager.detectStatus(customPath: settings.customMihomoBinaryPath)
    }

    public func downloadMihomoKernel() async {
        guard !isDownloadingMihomo else { return }
        isDownloadingMihomo = true
        mihomoDownloadProgress = 0.02
        defer { isDownloadingMihomo = false }

        do {
            let status = try await MihomoEngineManager.downloadOfficialKernel { [weak self] prog in
                Task { @MainActor in
                    self?.mihomoDownloadProgress = prog
                }
            }
            mihomoStatus = status
            showToast("Mihomo \(status.version ?? MihomoEngineManager.pinnedVersion) 内核安装成功")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func importLocalMihomoKernel(from url: URL) {
        do {
            let status = try MihomoEngineManager.importLocalFile(from: url)
            mihomoStatus = status
            showToast("已导入本地 Mihomo \(status.version ?? "") 内核")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Mihomo Subscriptions & Nodes

    public func importCockpitProxySources() async {
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else {
            showToast("请先安装或检测 Mihomo 内核", isError: true)
            return
        }
        guard !isImportingProxySource else { return }
        isImportingProxySource = true
        defer { isImportingProxySource = false }

        do {
            let imported = try await MihomoSubscriptionService.importCockpitProxySources(binaryPath: binary)
            var added = 0
            var updated = 0
            for src in imported {
                if let idx = settings.mihomoSources.firstIndex(where: {
                    ($0.subscriptionURL != nil && $0.subscriptionURL == src.subscriptionURL) || $0.name == src.name
                }) {
                    var merged = src
                    merged.id = settings.mihomoSources[idx].id
                    merged.appTrackedBytes = settings.mihomoSources[idx].appTrackedBytes
                    settings.mihomoSources[idx] = merged
                    updated += 1
                } else {
                    settings.mihomoSources.append(src)
                    added += 1
                }
            }
            persist()
            showToast("已从 Cockpit Tools 导入代理订阅：新增 \(added) 个，更新 \(updated) 个")
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func addPastedOrSubscriptionProxy(input: String, customName: String?) async throws {
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else {
            throw MihomoEngineError.binaryNotFound
        }
        isImportingProxySource = true
        defer { isImportingProxySource = false }

        let source = try await MihomoSubscriptionService.importFromPastedInput(
            input,
            customName: customName,
            binaryPath: binary
        )
        settings.mihomoSources.append(source)
        persist()
        showToast("已导入「\(source.name)」（\(source.leafNodes.count) 个可用节点）")
    }

    public func addManualMihomoNode(
        name: String,
        protocolType: String,
        host: String,
        port: Int,
        username: String?,
        password: String?,
        useTLS: Bool
    ) async throws {
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else {
            throw MihomoEngineError.binaryNotFound
        }
        isImportingProxySource = true
        defer { isImportingProxySource = false }

        let source = try await MihomoSubscriptionService.createManualNodeSource(
            name: name,
            protocolType: protocolType,
            host: host,
            port: port,
            username: username,
            password: password,
            useTLS: useTLS,
            binaryPath: binary
        )
        settings.mihomoSources.append(source)
        persist()
        showToast("已添加手动节点「\(source.name)」")
    }

    public func refreshMihomoSource(_ source: MihomoProxySource) async {
        guard let url = source.subscriptionURL, !url.isEmpty else {
            showToast("该代理不是订阅链接，无需远程更新", isError: true)
            return
        }
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else {
            showToast("请先安装 Mihomo 内核", isError: true)
            return
        }
        guard !refreshingSourceIds.contains(source.id) else { return }
        refreshingSourceIds.insert(source.id)
        defer { refreshingSourceIds.remove(source.id) }

        do {
            let refreshed = try await MihomoSubscriptionService.fetchSubscription(
                urlString: url,
                customName: source.name,
                existingId: source.id,
                binaryPath: binary
            )
            if let idx = settings.mihomoSources.firstIndex(where: { $0.id == source.id }) {
                var merged = refreshed
                merged.appTrackedBytes = settings.mihomoSources[idx].appTrackedBytes
                settings.mihomoSources[idx] = merged
                MihomoRuntimeService.shared.stopSource(source.id)
                persist()
                hotRebindActiveRoutesIfNeeded()
                checkMissingNodesAfterSubscriptionRefresh(merged)
            }
            showToast("已更新订阅「\(refreshed.name)」（\(refreshed.leafNodes.count) 个节点）")
        } catch {
            if let idx = settings.mihomoSources.firstIndex(where: { $0.id == source.id }) {
                settings.mihomoSources[idx].lastError = error.localizedDescription
                persist()
            }
            showToast("刷新订阅失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func deleteMihomoSource(_ source: MihomoProxySource) {
        MihomoRuntimeService.shared.stopSource(source.id)
        settings.mihomoSources.removeAll { $0.id == source.id }
        if settings.globalMihomoSourceId == source.id {
            settings.globalMihomoSourceId = nil
            settings.globalMihomoNodeName = nil
        }
        for idx in accounts.indices where accounts[idx].proxyConfig.mihomoSourceId == source.id {
            accounts[idx].proxyConfig = .followGlobal
        }
        let removedMappings = settings.localPortMappings.filter { $0.sourceId == source.id }
        for mapping in removedMappings {
            LocalProxyRouter.shared.stopRoute(routeKey: portMappingRouteKey(for: mapping))
            exitInfoByMappingId.removeValue(forKey: mapping.id)
            portMappingErrorById.removeValue(forKey: mapping.id)
        }
        settings.localPortMappings.removeAll { $0.sourceId == source.id }
        persist()
        liveTunnelVersion &+= 1
        showToast("已删除代理源「\(source.name)」")
    }

    public func testMihomoNodeDelay(source: MihomoProxySource, nodeName: String) async {
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else {
            showToast("请先安装 Mihomo 内核", isError: true)
            return
        }
        let key = nodeTestKey(sourceId: source.id, nodeName: nodeName)
        guard !testingNodeKeys.contains(key) else { return }
        testingNodeKeys.insert(key)
        defer { testingNodeKeys.remove(key) }

        do {
            let ms = try await MihomoRuntimeService.shared.testNodeDelay(
                source: source,
                nodeName: nodeName,
                binaryPath: binary
            )
            updateNodeDelay(sourceId: source.id, nodeName: nodeName, delayMs: ms)
        } catch {
            updateNodeDelay(sourceId: source.id, nodeName: nodeName, delayMs: -1)
        }
    }

    public func testAllNodes(in source: MihomoProxySource) async {
        await testNodes(source.leafNodes.map(\.name), in: source, groupLabel: source.name)
    }

    public func testNodes(_ nodeNames: [String], in source: MihomoProxySource, groupLabel: String? = nil) async {
        guard mihomoStatus.binaryPath != nil, mihomoStatus.isInstalled else {
            showToast("请先安装 Mihomo 内核", isError: true)
            return
        }
        let leafSet = Set(source.leafNodes.map(\.name))
        let targets = nodeNames.filter { leafSet.contains($0) }
        guard !targets.isEmpty else {
            showToast("当前分组下没有可直接测速的叶子节点", isError: true)
            return
        }

        let maxConcurrency = 6
        await withTaskGroup(of: Void.self) { group in
            var iterator = targets.makeIterator()
            for _ in 0..<min(maxConcurrency, targets.count) {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.testMihomoNodeDelay(source: source, nodeName: next)
                    }
                }
            }
            while await group.next() != nil {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.testMihomoNodeDelay(source: source, nodeName: next)
                    }
                }
            }
        }
        let label = groupLabel ?? source.name
        showToast("已完成「\(label)」\(targets.count) 个节点测速")
    }

    private func updateNodeDelay(sourceId: UUID, nodeName: String, delayMs: Int) {
        guard let sIdx = settings.mihomoSources.firstIndex(where: { $0.id == sourceId }),
              let nIdx = settings.mihomoSources[sIdx].nodes.firstIndex(where: { $0.name == nodeName }) else {
            return
        }
        settings.mihomoSources[sIdx].nodes[nIdx].delayMs = delayMs
        settings.mihomoSources[sIdx].nodes[nIdx].lastTestedAt = Int64(Date().timeIntervalSince1970)
        persist()
    }

    public func setGlobalMihomoNode(sourceId: UUID?, nodeName: String?) {
        settings.globalMihomoSourceId = sourceId
        settings.globalMihomoNodeName = nodeName
        persist()
        hotRebindActiveRoutesIfNeeded()
        if let sourceId, let nodeName,
           let src = settings.mihomoSources.first(where: { $0.id == sourceId }) {
            showToast("已将全局默认代理设为：\(src.name) · \(nodeName)")
        } else {
            showToast("已清除全局默认 Mihomo 节点")
        }
    }

    public func assignMihomoNode(sourceId: UUID, nodeName: String, toAccountIds targetIds: Set<String>) {
        let count = AccountStore.applyBatchProxy(
            accounts: &accounts,
            targetIds: targetIds,
            proxyConfig: .mihomo(sourceId: sourceId, nodeName: nodeName)
        )
        persist()
        hotRebindActiveRoutesIfNeeded()
        showToast("已将节点「\(nodeName)」分配给 \(count) 个账号")
    }

    /// Hot-rebinds any already-listening `LocalProxyRouter` routes when node/subscription changes
    /// so running Antigravity windows seamlessly continue using their existing loopback port.
    private func hotRebindActiveRoutesIfNeeded() {
        let listeningKeys = Set(LocalProxyRouter.shared.allStats().map(\.routeKey))
        let enabledMappings = settings.localPortMappings.filter(\.enabled)
        guard !listeningKeys.isEmpty || !enabledMappings.isEmpty else { return }
        let snapshotAccounts = accounts
        Task {
            for account in snapshotAccounts where listeningKeys.contains(ProxyResolver.routeKey(for: account)) {
                _ = try? await resolveLiveProxy(for: account)
            }
            if listeningKeys.contains(ProxyResolver.globalRouteKey) {
                _ = try? await resolveLiveProxy(for: nil)
            }
            for mapping in enabledMappings {
                await startPortMappingTunnel(mapping, silent: true)
            }
            self.liveTunnelVersion &+= 1
        }
    }

    // MARK: - Local Fixed-Port Proxy Mappings (BitBrowser / Third-Party SOCKS5 & HTTP)

    public func portMappingRouteKey(for mapping: LocalProxyPortMapping) -> String {
        "portmap:\(mapping.id.uuidString)"
    }

    public func portMappingStats(for mapping: LocalProxyPortMapping) -> ProxyRouteStats? {
        _ = liveTunnelVersion
        return LocalProxyRouter.shared.stats(for: portMappingRouteKey(for: mapping))
    }

    public func existingPortMapping(sourceId: UUID, nodeName: String) -> LocalProxyPortMapping? {
        settings.localPortMappings.first { $0.sourceId == sourceId && $0.nodeName == nodeName }
    }

    public func nextAvailableMappingPort(startingAt startPort: UInt16 = 18001) -> UInt16 {
        let used = Set(settings.localPortMappings.map(\.port))
            .union(Set(LocalProxyRouter.shared.allStats().map(\.port)))
        var candidate = max(UInt16(1024), startPort)
        while used.contains(candidate) && candidate < 65000 {
            candidate &+= 1
        }
        return candidate
    }

    private func startEnabledPortMappingsIfNeeded() {
        let enabled = settings.localPortMappings.filter(\.enabled)
        guard !enabled.isEmpty, mihomoStatus.isInstalled else { return }
        Task {
            for mapping in enabled {
                await startPortMappingTunnel(mapping, silent: true)
            }
        }
    }

    private func startPortMappingTunnel(_ mapping: LocalProxyPortMapping, silent: Bool) async {
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else {
            portMappingErrorById[mapping.id] = "请先安装 Mihomo 内核"
            if !silent { showToast("请先安装 Mihomo 内核", isError: true) }
            return
        }
        guard let source = settings.mihomoSources.first(where: { $0.id == mapping.sourceId }) else {
            portMappingErrorById[mapping.id] = "所属订阅源已不存在"
            if !silent { showToast("所属订阅源已不存在", isError: true) }
            return
        }
        busyPortMappingIds.insert(mapping.id)
        defer { busyPortMappingIds.remove(mapping.id) }

        do {
            _ = try await MihomoRuntimeService.shared.ensureFixedPortProxyURL(
                source: source,
                nodeName: mapping.nodeName,
                binaryPath: binary,
                routeKey: portMappingRouteKey(for: mapping),
                fixedPort: mapping.port
            )
            portMappingErrorById.removeValue(forKey: mapping.id)
            liveTunnelVersion &+= 1
        } catch {
            portMappingErrorById[mapping.id] = error.localizedDescription
            if !silent {
                showToast("启动端口 \(String(mapping.port)) 映射失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    public func addOrStartPortMapping(
        source: MihomoProxySource,
        nodeName: String,
        preferredPort: UInt16? = nil,
        label: String = ""
    ) async {
        guard mihomoStatus.isInstalled else {
            showToast("请先在代理中心安装 Mihomo 内核", isError: true)
            return
        }

        if let idx = settings.localPortMappings.firstIndex(where: { $0.sourceId == source.id && $0.nodeName == nodeName }) {
            settings.localPortMappings[idx].enabled = true
            let existing = settings.localPortMappings[idx]
            persist()
            await startPortMappingTunnel(existing, silent: false)
            if portMappingErrorById[existing.id] == nil {
                copyBitBrowserProxy(for: existing, scheme: "socks5")
            }
            return
        }

        let port = preferredPort ?? nextAvailableMappingPort()
        let newMapping = LocalProxyPortMapping(
            sourceId: source.id,
            nodeName: nodeName,
            port: port,
            enabled: true,
            label: label.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        settings.localPortMappings.append(newMapping)
        persist()
        await startPortMappingTunnel(newMapping, silent: false)
        if portMappingErrorById[newMapping.id] == nil {
            copyBitBrowserProxy(for: newMapping, scheme: "socks5")
            showToast("已映射 \(nodeName) → 127.0.0.1:\(String(port))，并复制 Socks5 地址")
        }
    }

    public func togglePortMapping(_ mapping: LocalProxyPortMapping, enabled: Bool) async {
        guard let idx = settings.localPortMappings.firstIndex(where: { $0.id == mapping.id }) else { return }
        settings.localPortMappings[idx].enabled = enabled
        let updated = settings.localPortMappings[idx]
        persist()

        if enabled {
            await startPortMappingTunnel(updated, silent: false)
            if portMappingErrorById[updated.id] == nil {
                showToast("已启动本地代理端口 127.0.0.1:\(String(updated.port))")
            }
        } else {
            LocalProxyRouter.shared.stopRoute(routeKey: portMappingRouteKey(for: updated))
            portMappingErrorById.removeValue(forKey: updated.id)
            liveTunnelVersion &+= 1
            showToast("已停用本地代理端口 127.0.0.1:\(String(updated.port))")
        }
    }

    public func updatePortMapping(_ mapping: LocalProxyPortMapping, newPort: UInt16, newLabel: String) async {
        guard newPort >= 1024 else {
            showToast("端口号需在 1024–65535 之间", isError: true)
            return
        }
        if settings.localPortMappings.contains(where: { $0.id != mapping.id && $0.port == newPort }) {
            showToast("端口 \(String(newPort)) 已被另一条映射占用", isError: true)
            return
        }
        guard let idx = settings.localPortMappings.firstIndex(where: { $0.id == mapping.id }) else { return }
        let oldPort = settings.localPortMappings[idx].port
        settings.localPortMappings[idx].port = newPort
        settings.localPortMappings[idx].label = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let updated = settings.localPortMappings[idx]
        persist()

        if updated.enabled {
            if oldPort != newPort {
                LocalProxyRouter.shared.stopRoute(routeKey: portMappingRouteKey(for: updated))
            }
            await startPortMappingTunnel(updated, silent: false)
            if portMappingErrorById[updated.id] == nil {
                showToast("已更新端口映射为 127.0.0.1:\(String(newPort))")
            }
        } else {
            showToast("已保存端口映射设置")
        }
    }

    public func deletePortMapping(_ mapping: LocalProxyPortMapping) {
        LocalProxyRouter.shared.stopRoute(routeKey: portMappingRouteKey(for: mapping))
        settings.localPortMappings.removeAll { $0.id == mapping.id }
        exitInfoByMappingId.removeValue(forKey: mapping.id)
        portMappingErrorById.removeValue(forKey: mapping.id)
        persist()
        liveTunnelVersion &+= 1
        showToast("已移除端口映射 127.0.0.1:\(String(mapping.port))")
    }

    public func copyBitBrowserProxy(for mapping: LocalProxyPortMapping, scheme: String = "socks5") {
        let value = scheme.lowercased() == "http" ? mapping.httpURL : mapping.socks5URL
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        showToast("已复制 \(value)（可直接粘贴至比特浏览器「代理主机」框）")
    }

    public func copyAllEnabledPortMappingsForBitBrowser() {
        let active = settings.localPortMappings.filter(\.enabled)
        guard !active.isEmpty else {
            showToast("暂无已启用的本地端口映射", isError: true)
            return
        }
        let text = active.map(\.socks5URL).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("已批量复制 \(active.count) 条 Socks5 代理地址")
    }

    public func checkExitIP(for mapping: LocalProxyPortMapping) async {
        guard !checkingExitMappingIds.contains(mapping.id) else { return }
        checkingExitMappingIds.insert(mapping.id)
        defer { checkingExitMappingIds.remove(mapping.id) }

        if portMappingStats(for: mapping)?.isListening != true {
            await startPortMappingTunnel(mapping, silent: false)
        }
        guard portMappingStats(for: mapping)?.isListening == true else { return }

        do {
            let info = try await ProxyExitCheckService.checkExitIP(proxy: .proxyURL(mapping.socks5URL))
            exitInfoByMappingId[mapping.id] = info
            if info.isRestrictedRegion {
                showToast("⚠️ 端口 :\(String(mapping.port)) 出口 \(info.flagEmoji) \(info.localizedCountryName)（\(info.ip)）可能受限", isError: true)
            } else {
                showToast("端口 :\(String(mapping.port)) 出口验真：\(info.compactBadge)")
            }
        } catch {
            showToast("端口 :\(String(mapping.port)) \(error.localizedDescription)", isError: true)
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

    // MARK: - Portable Accounts Export & Import (Supports Selected Batch Export)

    public func exportAccountsToFile(onlySelected: Bool) {
        let targets: [AntigravityAccount]
        if onlySelected && !selectedAccountIds.isEmpty {
            targets = accounts.filter { selectedAccountIds.contains($0.id) }
        } else {
            targets = accounts
        }
        guard !targets.isEmpty else {
            showToast("暂无可导出的账号", isError: true)
            return
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let stamp = formatter.string(from: Date())
        let defaultName = (onlySelected && !selectedAccountIds.isEmpty)
            ? "hakimi-accounts-selected-\(targets.count)-\(stamp).json"
            : "hakimi-accounts-all-\(targets.count)-\(stamp).json"

        let panel = NSSavePanel()
        panel.title = (onlySelected && !selectedAccountIds.isEmpty)
            ? "批量导出已勾选的 \(targets.count) 个账号"
            : "导出全部 \(targets.count) 个账号（含关联 2FA）"
        panel.nameFieldStringValue = defaultName
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try AccountStore.encodeTransferBundle(
                accounts: targets,
                twoFactorItems: twoFactorItems
            )
            try data.write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            let modeText = (onlySelected && !selectedAccountIds.isEmpty) ? "批量导出" : "导出"
            showToast("已\(modeText) \(targets.count) 个账号至 \(url.lastPathComponent)")
        } catch {
            showToast("导出账号失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func importAccountsFromFile() {
        let panel = NSOpenPanel()
        panel.title = "导入账号 JSON 文件（支持多选批量导入）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        var totalAdded = 0
        var totalUpdated = 0
        var total2FAAdded = 0
        var errors: [String] = []

        for fileURL in panel.urls {
            do {
                let data = try Data(contentsOf: fileURL)
                let bundle = try AccountStore.decodeTransferBundle(from: data)

                for incoming in bundle.accounts {
                    if let idx = accounts.firstIndex(where: {
                        $0.email.caseInsensitiveCompare(incoming.email) == .orderedSame
                    }) {
                        var existing = accounts[idx]
                        existing.token = incoming.token
                        if existing.notes == nil || existing.notes?.isEmpty == true { existing.notes = incoming.notes }
                        if existing.tags.isEmpty { existing.tags = incoming.tags }
                        if existing.name == nil { existing.name = incoming.name }
                        if existing.avatarURL == nil { existing.avatarURL = incoming.avatarURL }
                        if existing.quota == nil { existing.quota = incoming.quota }
                        if existing.subscriptionTier == nil { existing.subscriptionTier = incoming.subscriptionTier }
                        existing.disabled = incoming.disabled
                        existing.disabledReason = incoming.disabledReason
                        accounts[idx] = existing
                        totalUpdated += 1
                    } else {
                        accounts.append(incoming)
                        totalAdded += 1
                    }
                }

                for var tfa in bundle.twoFactorItems {
                    tfa.secret = TwoFactorService.normalizeBase32(tfa.secret)
                    if let matchedAcc = accounts.first(where: { $0.email.caseInsensitiveCompare(tfa.label) == .orderedSame }) {
                        tfa.linkedAccountId = matchedAcc.id
                    }
                    let exists = twoFactorItems.contains {
                        $0.secret == tfa.secret && $0.label.caseInsensitiveCompare(tfa.label) == .orderedSame
                    }
                    if !exists {
                        twoFactorItems.append(tfa)
                        total2FAAdded += 1
                    }
                }
            } catch {
                errors.append("\(fileURL.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if totalAdded > 0 || totalUpdated > 0 || total2FAAdded > 0 {
            persist()
            Task { await self.syncMissingAvatars() }
            let tfaHint = total2FAAdded > 0 ? "，2FA +\(total2FAAdded)" : ""
            showToast("导入完成：新增 \(totalAdded) 个，更新 \(totalUpdated) 个账号\(tfaHint)")
        } else if !errors.isEmpty {
            showToast("导入失败：\(errors.first!)", isError: true)
        } else {
            showToast("所选文件中没有新的账号或 2FA 数据")
        }
    }

    // MARK: - Import Accounts from Cockpit Tools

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
                    if existing.notes == nil || existing.notes?.isEmpty == true { existing.notes = incoming.notes }
                    if existing.tags.isEmpty { existing.tags = incoming.tags }
                    if existing.name == nil { existing.name = incoming.name }
                    if existing.quota == nil { existing.quota = incoming.quota }
                    if existing.subscriptionTier == nil { existing.subscriptionTier = incoming.subscriptionTier }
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
            Task { await self.syncMissingAvatars() }
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Live Proxy Resolution Helper

    public func resolveLiveProxy(for account: AntigravityAccount?) async throws -> ResolvedProxy {
        if let account {
            return try await ProxyResolver.resolveLive(
                account: account,
                settings: settings,
                mihomoBinaryPath: mihomoStatus.binaryPath
            )
        }
        return try await ProxyResolver.resolveGlobalLive(
            settings: settings,
            mihomoBinaryPath: mihomoStatus.binaryPath
        )
    }

    // MARK: - OAuth Add & In-Place Re-authorization (Official agy Unified OAuth)

    public func beginOAuth(reauthorizeAccount: AntigravityAccount? = nil) {
        oauthTargetAccount = reauthorizeAccount
        oauthSession = nil
        oauthError = nil
        oauthBusy = true
        showOAuthSheet = true

        let cliPath = settings.cliLaunchPath
        Task {
            do {
                let proxy = (try? await resolveLiveProxy(for: reauthorizeAccount)) ?? .followSystem
                let session = try await oauthService.startUnifiedCLISession(
                    cliPath: cliPath,
                    expectedEmail: reauthorizeAccount?.email,
                    proxy: proxy
                )
                self.oauthSession = session
                self.oauthBusy = false
                NSWorkspace.shared.open(session.authURL)
            } catch OAuthError.cancelled {
                // Cancelled by user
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

        Task {
            do {
                let proxy = (try? await resolveLiveProxy(for: oauthTargetAccount)) ?? .followSystem
                let result = try await oauthService.completeManually(input: input, session: session, proxy: proxy)
                handleOAuthSuccess(result)
            } catch {
                self.oauthBusy = false
                self.oauthError = error.localizedDescription
                // For unified CLI mode, once stdin is submitted the child process exits;
                // clear stale session so user can click "重新生成链接" cleanly if code was invalid.
                if session.mode == .unifiedCLI {
                    self.oauthSession = nil
                }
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
            if let name = result.name, !name.isEmpty { accounts[idx].name = name }
            if let pic = result.picture, !pic.isEmpty { accounts[idx].avatarURL = pic }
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
            if let name = result.name, !name.isEmpty { accounts[idx].name = name }
            if let pic = result.picture, !pic.isEmpty { accounts[idx].avatarURL = pic }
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
                avatarURL: result.picture,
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

        if let acc = accounts.first(where: { $0.id == targetAccountId }) {
            Task {
                await refreshQuota(for: acc)
                await fetchAvatarIfNeeded(for: acc, force: true)
            }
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
        switchError = nil
        defer { isSwitching = false }

        let proxy: ResolvedProxy
        do {
            proxy = try await resolveLiveProxy(for: account)
        } catch {
            let msg = "启动代理隧道失败：\(error.localizedDescription)"
            switchError = msg
            showToast(msg, isError: true)
            Task { await self.proposeFailover(for: account, reason: error.localizedDescription) }
            return
        }

        var workingAccount = account
        if workingAccount.token.isExpiredOrExpiringSoon {
            do {
                let renewed = try await oauthService.refreshAccessToken(
                    for: workingAccount,
                    cliPath: settings.cliLaunchPath,
                    proxy: proxy
                )
                workingAccount.token = renewed
                if let idx = accounts.firstIndex(where: { $0.id == workingAccount.id }) {
                    accounts[idx].token = renewed
                    accounts[idx].disabled = false
                    accounts[idx].disabledReason = nil
                }
            } catch {
                let msg = "切换前刷新令牌失败（\(error.localizedDescription)），请先重新授权"
                switchError = msg
                showToast(msg, isError: true)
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
            switchError = nil
            switchSheetAccount = nil
            liveTunnelVersion &+= 1

            let portHint: String
            if launchAfterSwitch && !settings.proxyEnabled {
                portHint = " · 未启用代理"
            } else if launchAfterSwitch, case .proxyURL(let u) = proxy,
               let p = URLComponents(string: u)?.port {
                portHint = " · 代理 127.0.0.1:\(p)"
            } else {
                portHint = ""
            }
            let actionLabel = launchAfterSwitch ? "已切换并启动 \(client.title)" : "已切换账号（\(client.title)）"
            showToast("\(actionLabel)：\(workingAccount.email)\(portHint)")

            // Refresh read-only proxy telemetry shortly after launching Desktop
            if launchAfterSwitch && client == .desktop {
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1.5))
                    let status = await Task.detached(priority: .utility) {
                        AntigravityLauncherService.inspectRunningAntigravityProxyStatus()
                    }.value
                    await MainActor.run {
                        self?.runningDesktopProxyStatus = status
                        self?.liveTunnelVersion &+= 1
                    }
                }
            }
        } catch {
            switchError = error.localizedDescription
            showToast(error.localizedDescription, isError: true)
        }
    }

    // MARK: - Quota Refresh

    public func refreshQuota(for account: AntigravityAccount, silent: Bool = false) async {
        guard !refreshingAccountIds.contains(account.id) else { return }
        refreshingAccountIds.insert(account.id)
        defer { refreshingAccountIds.remove(account.id) }

        let cliPath = settings.cliLaunchPath
        do {
            let proxy = try await resolveLiveProxy(for: account)
            let result = try await AgyQuotaService.fetchQuota(for: account, cliPath: cliPath, proxy: proxy)
            var previousQuota: QuotaSnapshot?
            var updatedAccount: AntigravityAccount?
            if let idx = accounts.firstIndex(where: { $0.id == account.id }) {
                previousQuota = accounts[idx].quota
                accounts[idx].quota = result.quota
                accounts[idx].quotaError = nil
                accounts[idx].disabled = false
                accounts[idx].disabledReason = nil
                if let renewed = result.renewedToken {
                    accounts[idx].token = renewed
                }
                updatedAccount = accounts[idx]
            }
            persist()
            if settings.lowQuotaNotificationEnabled, let updatedAccount {
                let events = QuotaAdvisor.detectAlerts(
                    account: updatedAccount,
                    previous: previousQuota,
                    current: result.quota,
                    thresholdPercent: settings.lowQuotaThresholdPercent,
                    isCurrentAccount: isCurrent(updatedAccount)
                )
                for event in events {
                    SystemNotificationService.deliver(event)
                }
            }
            if avatarImages[account.id] == nil,
               let latest = accounts.first(where: { $0.id == account.id }) {
                Task { await self.fetchAvatarIfNeeded(for: latest) }
            }
        } catch {
            if let idx = accounts.firstIndex(where: { $0.id == account.id }) {
                accounts[idx].quotaError = error.localizedDescription
                if case AgyQuotaError.invalidGrant = error {
                    accounts[idx].disabled = true
                    accounts[idx].disabledReason = "invalid_grant"
                }
            }
            persist()
            if !silent {
                showToast("\(account.email) 配额刷新失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    public func refreshAllQuotas(onlySelected: Bool = false, silent: Bool = false) async {
        guard !isRefreshingAll else { return }
        let targets = onlySelected
            ? accounts.filter { selectedAccountIds.contains($0.id) }
            : accounts
        guard !targets.isEmpty else { return }

        isRefreshingAll = true
        defer { isRefreshingAll = false }

        let maxConcurrency = 3
        await withTaskGroup(of: Void.self) { group in
            var iterator = targets.makeIterator()
            for _ in 0..<min(maxConcurrency, targets.count) {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.refreshQuota(for: next, silent: silent)
                    }
                }
            }
            while await group.next() != nil {
                if let next = iterator.next() {
                    group.addTask { [weak self] in
                        await self?.refreshQuota(for: next, silent: silent)
                    }
                }
            }
        }
        if !silent {
            showToast("已完成 \(targets.count) 个账号的配额刷新")
        }
    }

    // MARK: - Account CRUD & Settings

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
        avatarImages.removeValue(forKey: account.id)
        GoogleAvatarService.deleteCachedAvatar(for: account.id)
        if currentAccountId == account.id { currentAccountId = nil }
        persist()
        showToast("已删除账号：\(account.email)")
    }

    public func updateSettings(_ newSettings: AppSettings) {
        let wasNotifyEnabled = settings.lowQuotaNotificationEnabled
        let wasProxyEnabled = settings.proxyEnabled
        settings = newSettings
        persist()
        refreshMihomoStatus()
        scheduleAutoRefreshIfNeeded()
        Task { await self.refreshClientVersions() }
        if wasProxyEnabled && !settings.proxyEnabled {
            for stats in LocalProxyRouter.shared.allStats() where !stats.routeKey.hasPrefix("portmap:") {
                LocalProxyRouter.shared.stopRoute(routeKey: stats.routeKey)
            }
            globalExitInfo = nil
            exitInfoByAccountId.removeAll()
            failoverSuggestion = nil
            liveTunnelVersion &+= 1
        } else if !wasProxyEnabled && settings.proxyEnabled {
            prewarmActiveTunnelIfNeeded()
        }
        if !wasNotifyEnabled && settings.lowQuotaNotificationEnabled {
            SystemNotificationService.requestAuthorizationIfNeeded()
        }
    }

    // MARK: - Login Item, Smart Switch, Proxy Env Copy, Exit IP & Failover

    public func refreshLoginItemState() {
        loginItemState = LoginItemService.currentState()
        if loginItemState == .enabled && !settings.launchAtLogin {
            settings.launchAtLogin = true
        }
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            let state = try LoginItemService.setEnabled(enabled)
            loginItemState = state
            settings.launchAtLogin = (state == .enabled || state == .requiresApproval)
            persist()
            if state == .requiresApproval {
                showToast("已注册登录项，请在「系统设置 → 通用 → 登录项」中允许")
            } else {
                showToast(enabled ? "已开启开机自启动" : "已关闭开机自启动")
            }
        } catch {
            loginItemState = LoginItemService.currentState()
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func copyProxyEnvCommand(for account: AntigravityAccount?) {
        let target = account ?? currentAccount
        guard let target, let stats = activeRouteStats(for: target), stats.isListening else {
            showToast("当前账号尚未建立本地代理端口，请先绑定节点并启动或刷新一次", isError: true)
            return
        }
        let port = String(stats.port)
        let cmd = "export http_proxy=http://127.0.0.1:\(port) https_proxy=http://127.0.0.1:\(port) all_proxy=socks5h://127.0.0.1:\(port)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        showToast("已复制终端代理命令（127.0.0.1:\(port)）")
    }

    public func switchToBestRecommendedAccount(client: LaunchClient? = nil) async {
        guard let candidate = recommendedBestAccount else {
            showToast("暂无更优的可用满血账号", isError: true)
            return
        }
        let targetClient = client ?? settings.defaultClient
        await performSwitch(account: candidate.account, client: targetClient, launchAfterSwitch: true)
    }

    public func checkExitIP(for account: AntigravityAccount) async {
        guard !checkingExitAccountIds.contains(account.id) else { return }
        checkingExitAccountIds.insert(account.id)
        defer { checkingExitAccountIds.remove(account.id) }

        do {
            let proxy = try await resolveLiveProxy(for: account)
            let info = try await ProxyExitCheckService.checkExitIP(proxy: proxy)
            exitInfoByAccountId[account.id] = info
            if info.isRestrictedRegion {
                showToast("⚠️ 出口地区 \(info.flagEmoji) \(info.localizedCountryName)（\(info.ip)）可能受区域限制，建议切换节点", isError: true)
            } else {
                showToast("出口验真通过：\(info.compactBadge)")
            }
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func checkGlobalExitIP() async {
        guard !isCheckingGlobalExit else { return }
        isCheckingGlobalExit = true
        defer { isCheckingGlobalExit = false }

        do {
            let proxy = try await resolveLiveProxy(for: currentAccount)
            let info = try await ProxyExitCheckService.checkExitIP(proxy: proxy)
            globalExitInfo = info
            if let current = currentAccount {
                exitInfoByAccountId[current.id] = info
            }
            if info.isRestrictedRegion {
                showToast("⚠️ 出口地区 \(info.flagEmoji) \(info.localizedCountryName)（\(info.ip)）可能受区域限制", isError: true)
            } else {
                showToast("当前出口：\(info.compactBadge)")
            }
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func autoSelectFastestNodeInSameGroup(for account: AntigravityAccount) async {
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else {
            showToast("请先在「代理」中安装 Mihomo 内核", isError: true)
            return
        }
        guard let resolvedBinding = resolvedMihomoBinding(for: account),
              let source = settings.mihomoSources.first(where: { $0.id == resolvedBinding.sourceId }) else {
            showToast("当前账号未绑定 Mihomo 订阅节点，无法自动优选", isError: true)
            return
        }
        guard !isFindingFailover else { return }
        isFindingFailover = true
        defer { isFindingFailover = false }

        let candidates = ProxyFailoverAdvisor.candidateReplacementNodes(
            in: source,
            replacing: resolvedBinding.nodeName,
            limit: 8
        )
        guard !candidates.isEmpty else {
            showToast("订阅「\(source.name)」中没有其他可用节点", isError: true)
            return
        }

        let measured = await probeCandidates(candidates, in: source, binaryPath: binary)
        guard let fastest = ProxyFailoverAdvisor.pickFastestHealthyNode(from: measured) else {
            showToast("同组候选节点全部测速超时，请刷新订阅后重试", isError: true)
            return
        }

        applyNodeSelection(
            nodeName: fastest.name,
            sourceId: source.id,
            toAccountId: account.id,
            wasGlobal: resolvedBinding.isGlobal
        )
        let delayText = (fastest.delayMs ?? 0) > 0 ? "（\(fastest.delayMs!)ms）" : ""
        showToast("已自动切换至同组最快节点：\(fastest.name)\(delayText)")
    }

    public func applyFailoverSuggestion(_ suggestion: ProxyFailoverSuggestion, retrySwitch: Bool = true) async {
        let isGlobal = accounts.first(where: { $0.id == suggestion.accountId })?.proxyConfig.mode == .followGlobal
        applyNodeSelection(
            nodeName: suggestion.suggestedNodeName,
            sourceId: suggestion.sourceId,
            toAccountId: suggestion.accountId,
            wasGlobal: isGlobal
        )
        failoverSuggestion = nil
        let delayHint = suggestion.suggestedDelayMs.map { "（\($0)ms）" } ?? ""
        showToast("已将 \(suggestion.accountEmail) 切换至可用节点 \(suggestion.suggestedNodeName)\(delayHint)")

        if retrySwitch, let latestAccount = accounts.first(where: { $0.id == suggestion.accountId }) {
            await performSwitch(account: latestAccount, client: settings.defaultClient, launchAfterSwitch: true)
        }
    }

    public func dismissFailoverSuggestion() {
        failoverSuggestion = nil
    }

    private func resolvedMihomoBinding(for account: AntigravityAccount) -> (sourceId: UUID, nodeName: String, isGlobal: Bool)? {
        switch account.proxyConfig.mode {
        case .mihomoNode:
            if let sid = account.proxyConfig.mihomoSourceId,
               let node = account.proxyConfig.mihomoNodeName, !node.isEmpty {
                return (sid, node, false)
            }
            return nil
        case .followGlobal:
            if let sid = settings.globalMihomoSourceId,
               let node = settings.globalMihomoNodeName, !node.isEmpty {
                return (sid, node, true)
            }
            return nil
        default:
            return nil
        }
    }

    private func applyNodeSelection(nodeName: String, sourceId: UUID, toAccountId: String, wasGlobal: Bool) {
        if wasGlobal {
            settings.globalMihomoSourceId = sourceId
            settings.globalMihomoNodeName = nodeName
        } else if let idx = accounts.firstIndex(where: { $0.id == toAccountId }) {
            accounts[idx].proxyConfig = AccountProxyConfig(
                mode: .mihomoNode,
                mihomoSourceId: sourceId,
                mihomoNodeName: nodeName
            )
        }
        exitInfoByAccountId.removeValue(forKey: toAccountId)
        persist()
        hotRebindActiveRoutesIfNeeded()
    }

    private func probeCandidates(
        _ candidates: [MihomoNode],
        in source: MihomoProxySource,
        binaryPath: String
    ) async -> [MihomoNode] {
        var results: [MihomoNode] = []
        let maxConcurrency = 4
        await withTaskGroup(of: MihomoNode.self) { group in
            var iter = candidates.makeIterator()
            for _ in 0..<min(maxConcurrency, candidates.count) {
                if let next = iter.next() {
                    group.addTask {
                        var copy = next
                        if let ms = try? await MihomoRuntimeService.shared.testNodeDelay(
                            source: source,
                            nodeName: next.name,
                            binaryPath: binaryPath
                        ) {
                            copy.delayMs = ms
                            copy.lastTestedAt = Int64(Date().timeIntervalSince1970)
                        } else {
                            copy.delayMs = -1
                            copy.lastTestedAt = Int64(Date().timeIntervalSince1970)
                        }
                        return copy
                    }
                }
            }
            while let finished = await group.next() {
                results.append(finished)
                updateNodeDelay(sourceId: source.id, nodeName: finished.name, delayMs: finished.delayMs ?? -1)
                if let next = iter.next() {
                    group.addTask {
                        var copy = next
                        if let ms = try? await MihomoRuntimeService.shared.testNodeDelay(
                            source: source,
                            nodeName: next.name,
                            binaryPath: binaryPath
                        ) {
                            copy.delayMs = ms
                            copy.lastTestedAt = Int64(Date().timeIntervalSince1970)
                        } else {
                            copy.delayMs = -1
                            copy.lastTestedAt = Int64(Date().timeIntervalSince1970)
                        }
                        return copy
                    }
                }
            }
        }
        return results
    }

    private func proposeFailover(for account: AntigravityAccount, reason: String) async {
        guard let binary = mihomoStatus.binaryPath, mihomoStatus.isInstalled else { return }
        guard let binding = resolvedMihomoBinding(for: account),
              let source = settings.mihomoSources.first(where: { $0.id == binding.sourceId }) else { return }
        guard !isFindingFailover else { return }
        isFindingFailover = true
        defer { isFindingFailover = false }

        let candidates = ProxyFailoverAdvisor.candidateReplacementNodes(
            in: source,
            replacing: binding.nodeName,
            limit: 6
        )
        guard !candidates.isEmpty else { return }
        let measured = await probeCandidates(candidates, in: source, binaryPath: binary)
        guard let fastest = ProxyFailoverAdvisor.pickFastestHealthyNode(from: measured) else { return }

        failoverSuggestion = ProxyFailoverSuggestion(
            accountId: account.id,
            accountEmail: account.email,
            sourceId: source.id,
            sourceName: source.name,
            failedNodeName: binding.nodeName,
            suggestedNodeName: fastest.name,
            suggestedDelayMs: (fastest.delayMs ?? -1) > 0 ? fastest.delayMs : nil,
            reason: reason
        )
    }

    private func checkMissingNodesAfterSubscriptionRefresh(_ refreshed: MihomoProxySource) {
        let validNames = Set(refreshed.nodes.map(\.name))
        if let affected = accounts.first(where: { acc in
            guard let binding = resolvedMihomoBinding(for: acc), binding.sourceId == refreshed.id else { return false }
            return !validNames.contains(binding.nodeName)
        }) {
            Task {
                await self.proposeFailover(for: affected, reason: "订阅更新后原绑定节点已下线或改名")
            }
        }
    }

    public func setAppearanceOpacity(backgroundOpacity: Double? = nil, cardOpacity: Double? = nil, persistNow: Bool = true) {
        if let backgroundOpacity {
            settings.backgroundOpacity = max(0.05, min(1.0, backgroundOpacity))
        }
        if let cardOpacity {
            settings.cardOpacity = max(0.20, min(1.0, cardOpacity))
        }
        if persistNow {
            persist()
        }
    }

    public func setAutoRefreshMinutes(_ minutes: Int) {
        settings.autoRefreshMinutes = max(0, minutes)
        persist()
        scheduleAutoRefreshIfNeeded()
        if minutes > 0 {
            showToast("已开启后台自动刷新额度：每 \(minutes) 分钟静默更新")
        } else {
            showToast("已关闭后台自动刷新额度")
        }
    }

    private func scheduleAutoRefreshIfNeeded() {
        autoRefreshTask?.cancel()
        let minutes = settings.autoRefreshMinutes
        guard minutes > 0 else { return }
        autoRefreshTask = Task { [weak self] in
            // Gentle startup sync 5 seconds after launch so quotas stay fresh immediately
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, let self, !self.accounts.isEmpty {
                await self.refreshAllQuotas(onlySelected: false, silent: true)
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(minutes * 60))
                guard !Task.isCancelled, let self else { break }
                if !self.accounts.isEmpty {
                    await self.refreshAllQuotas(onlySelected: false, silent: true)
                }
            }
        }
    }

    public func showToast(_ text: String, isError: Bool = false) {
        toastTask?.cancel()
        toast = ToastMessage(text: text, isError: isError)
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(isError ? 5 : 3))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    // MARK: - 2FA (TOTP) Management

    public func twoFactorEntry(for account: AntigravityAccount) -> TwoFactorEntry? {
        if let bound = twoFactorItems.first(where: { $0.linkedAccountId == account.id }) {
            return bound
        }
        return twoFactorItems.first(where: {
            $0.label.caseInsensitiveCompare(account.email) == .orderedSame
        })
    }

    public func addTwoFactorEntries(_ incoming: [TwoFactorEntry]) {
        guard !incoming.isEmpty else { return }
        var added = 0
        var updated = 0
        for var entry in incoming {
            entry.secret = TwoFactorService.normalizeBase32(entry.secret)
            if entry.linkedAccountId == nil,
               let match = accounts.first(where: { $0.email.caseInsensitiveCompare(entry.label) == .orderedSame }) {
                entry.linkedAccountId = match.id
            }
            if let idx = twoFactorItems.firstIndex(where: {
                $0.secret == entry.secret && $0.label.caseInsensitiveCompare(entry.label) == .orderedSame
            }) {
                var merged = twoFactorItems[idx]
                merged.issuer = entry.issuer
                merged.label = entry.label
                merged.digits = entry.digits
                merged.period = entry.period
                merged.algorithm = entry.algorithm
                if entry.linkedAccountId != nil { merged.linkedAccountId = entry.linkedAccountId }
                if let notes = entry.notes, !notes.isEmpty { merged.notes = notes }
                twoFactorItems[idx] = merged
                updated += 1
            } else {
                twoFactorItems.append(entry)
                added += 1
            }
        }
        persist()
        if added > 0 && updated > 0 {
            showToast("2FA 导入完成：新增 \(added) 条，更新 \(updated) 条")
        } else if added > 0 {
            showToast("已添加 \(added) 条 2FA 验证器")
        } else {
            showToast("已更新 \(updated) 条 2FA 验证器")
        }
    }

    public func updateTwoFactorEntry(_ updated: TwoFactorEntry) {
        if let idx = twoFactorItems.firstIndex(where: { $0.id == updated.id }) {
            var cleaned = updated
            cleaned.secret = TwoFactorService.normalizeBase32(updated.secret)
            twoFactorItems[idx] = cleaned
            persist()
            showToast("已保存 2FA 条目：\(cleaned.displayTitle)")
        }
    }

    public func deleteTwoFactorEntry(_ entry: TwoFactorEntry) {
        twoFactorItems.removeAll { $0.id == entry.id }
        persist()
        showToast("已删除 2FA 条目：\(entry.displayTitle)")
    }

    public func copyTwoFactorCode(for entry: TwoFactorEntry) {
        guard let result = TwoFactorService.generateCode(for: entry) else {
            showToast("2FA 密钥无效，无法生成验证码", isError: true)
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(result.code, forType: .string)
        showToast("已复制验证码 \(result.code)（剩余 \(result.remainingSeconds)s）")
    }

    // MARK: - Antigravity Plugins Management

    public func refreshInstalledPlugins() {
        installedPlugins = AntigravityPluginService.scanInstalledPlugins()
        if detectedNodeVersion == nil {
            Task.detached(priority: .utility) {
                let ver = AntigravityPluginService.detectNodeVersion()
                await MainActor.run { [weak self] in
                    self?.detectedNodeVersion = ver
                }
            }
        }
    }

    public func togglePluginEnabled(_ plugin: InstalledAntigravityPlugin) {
        let next = !plugin.isEnabled
        do {
            try AntigravityPluginService.setPluginEnabled(pluginId: plugin.id, enabled: next)
            refreshInstalledPlugins()
            showToast("已\(next ? "启用" : "禁用")插件「\(plugin.displayName)」（重启 Antigravity 后生效）")
        } catch {
            showToast("修改插件状态失败：\(error.localizedDescription)", isError: true)
        }
    }

    public func installPluginFromGitHub(repoURL: String, label: String? = nil) async {
        guard pluginBusyId == nil else { return }
        let busyKey = label ?? repoURL
        pluginBusyId = busyKey
        pluginLogTitle = "正在安装 \(label ?? repoURL)"
        pluginLogs = []
        showPluginLogConsole = true
        defer { pluginBusyId = nil }

        let proxy = (try? await resolveLiveProxy(for: currentAccount)) ?? .followSystem
        do {
            let installedName = try await AntigravityPluginService.installFromGitHub(
                repoInput: repoURL,
                proxy: proxy
            ) { [weak self] line in
                Task { @MainActor in
                    self?.appendPluginLog(line)
                }
            }
            refreshInstalledPlugins()
            showToast("插件「\(installedName)」安装/更新成功，重启 Antigravity 后生效")
        } catch {
            appendPluginLog("ERROR: \(error.localizedDescription)")
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func installPluginFromLocalFolder(_ url: URL) async {
        guard pluginBusyId == nil else { return }
        pluginBusyId = url.lastPathComponent
        pluginLogTitle = "正在从本地目录安装 \(url.lastPathComponent)"
        pluginLogs = []
        showPluginLogConsole = true
        defer { pluginBusyId = nil }

        let proxy = (try? await resolveLiveProxy(for: currentAccount)) ?? .followSystem
        do {
            let installedName = try await AntigravityPluginService.installFromLocalDirectory(
                url,
                proxy: proxy
            ) { [weak self] line in
                Task { @MainActor in
                    self?.appendPluginLog(line)
                }
            }
            refreshInstalledPlugins()
            showToast("已从本地目录安装插件「\(installedName)」，重启 Antigravity 后生效")
        } catch {
            appendPluginLog("ERROR: \(error.localizedDescription)")
            showToast(error.localizedDescription, isError: true)
        }
    }

    public func uninstallPlugin(_ plugin: InstalledAntigravityPlugin, purgeData: Bool) async {
        guard pluginBusyId == nil else { return }
        pluginBusyId = plugin.id
        pluginLogTitle = "正在卸载 \(plugin.displayName)"
        pluginLogs = []
        showPluginLogConsole = true
        defer { pluginBusyId = nil }

        do {
            try await AntigravityPluginService.uninstallPlugin(plugin, purgeData: purgeData) { [weak self] line in
                Task { @MainActor in
                    self?.appendPluginLog(line)
                }
            }
            refreshInstalledPlugins()
            showToast("已卸载插件「\(plugin.displayName)」，重启 Antigravity 后生效")
        } catch {
            appendPluginLog("ERROR: \(error.localizedDescription)")
            showToast(error.localizedDescription, isError: true)
        }
    }

    private func appendPluginLog(_ line: String) {
        pluginLogs.append(line)
        if pluginLogs.count > 200 {
            pluginLogs.removeFirst(pluginLogs.count - 200)
        }
    }

    // MARK: - In-App Self Update

    public func checkForUpdates(silent: Bool = false) async {
        guard !isCheckingUpdate && !isInstallingUpdate else { return }
        isCheckingUpdate = true
        updateError = nil
        defer { isCheckingUpdate = false }

        let proxy = (try? await resolveLiveProxy(for: currentAccount)) ?? .followSystem
        do {
            let result = try await AppUpdateService.checkForUpdates(
                proxy: proxy,
                currentVersion: currentAppVersion
            )
            switch result {
            case .updateAvailable(_, let release):
                availableUpdate = release
                let isSkipped = AppUpdateService.compareVersions(settings.skippedUpdateVersion, release.version) == .orderedSame
                let hasAnyOtherModalOpen = switchSheetAccount != nil || editSheetAccount != nil || showOAuthSheet || showBatchProxySheet || showAddMihomoProxySheet || showSettingsSheet || showAddTwoFactorSheet || editingTwoFactorEntry != nil || showInstallPluginSheet
                if !silent || (!isSkipped && !hasAnyOtherModalOpen) {
                    showUpdateSheet = true
                }
            case .upToDate(_, let latest):
                availableUpdate = nil
                if !silent {
                    showToast("当前已是最新版本 v\(latest)")
                }
            }
        } catch {
            if !silent {
                updateError = error.localizedDescription
                showToast(error.localizedDescription, isError: true)
            }
        }
    }

    public func skipAvailableUpdateVersion() {
        guard let release = availableUpdate else { return }
        settings.skippedUpdateVersion = release.version
        persist()
        showUpdateSheet = false
        showToast("已跳过 v\(release.version) 自动弹窗（仍可在顶栏或设置中手动升级）")
    }

    public func downloadAndInstallUpdate() async {
        guard let release = availableUpdate, !isInstallingUpdate else { return }
        updateError = nil

        let targetAppURL: URL
        do {
            targetAppURL = try AppUpdateService.validateInstallTarget()
        } catch {
            updateError = error.localizedDescription
            return
        }

        isInstallingUpdate = true
        updateProgress = 0.02
        updateStatusText = "正在准备下载新版本 \(release.tagName)..."

        let proxy = (try? await resolveLiveProxy(for: currentAccount)) ?? .followSystem
        do {
            let stagedApp = try await AppUpdateService.downloadAndStageUpdate(
                release: release,
                proxy: proxy
            ) { [weak self] prog, msg in
                Task { @MainActor in
                    self?.updateProgress = prog
                    self?.updateStatusText = msg
                }
            }

            updateStatusText = "正在替换应用并自动重启..."
            try AppUpdateService.launchDetachedSelfUpdater(
                stagedAppURL: stagedApp,
                targetAppURL: targetAppURL
            )

            // Dismiss modal sheet first (an open SwiftUI sheet blocks NSApp.terminate on macOS),
            // cleanly shut down local proxy & Mihomo daemons, then guarantee process exit.
            isQuittingForUpdate = true
            showUpdateSheet = false
            LocalProxyRouter.shared.shutdownAll()
            MihomoRuntimeService.shared.shutdownAll()
            try? await Task.sleep(for: .milliseconds(150))
            for window in NSApp.windows {
                window.orderOut(nil)
            }
            NSApp.terminate(nil)
            // Guaranteed exit fallback in case AppKit defers termination
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                exit(0)
            }
        } catch {
            isInstallingUpdate = false
            updateError = error.localizedDescription
        }
    }
}
