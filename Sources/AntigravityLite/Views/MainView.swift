import AntigravityCore
import AppKit
import SwiftUI

enum AccountQuickFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case active = "当前使用"
    case issues = "异常/失效"

    var id: String { rawValue }
}

struct MainView: View {
    @Bindable var viewModel: AppViewModel

    @State private var quickFilter: AccountQuickFilter = .all
    @State private var cachedBgImage: NSImage?
    @State private var cachedBgPath: String = ""
    @State private var showAppearancePopover: Bool = false

    private var cardAlpha: Double {
        max(0.25, min(1.0, viewModel.settings.cardOpacity))
    }

    private var hasCustomBackground: Bool {
        cachedBgImage != nil
    }

    private let twoColumns = [
        GridItem(.flexible(minimum: 420), spacing: 14),
        GridItem(.flexible(minimum: 420), spacing: 14)
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topFloatingCommandBar
                Rectangle()
                    .fill(StudioTheme.hairline)
                    .frame(height: 1)

                switch viewModel.activeSection {
                case .accounts:
                    accountsCanvas
                case .usage:
                    TokenUsageView(viewModel: viewModel)
                case .proxy:
                    MihomoProxyManagerView(viewModel: viewModel)
                case .twoFactor:
                    TwoFactorManagerView(viewModel: viewModel)
                case .plugins:
                    PluginManagerView(viewModel: viewModel)
                }
            }

            if let toast = viewModel.toast {
                toastBanner(toast)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background {
            backgroundLayer
        }
        .clipped()
        .foregroundStyle(StudioTheme.inkPrimary)
        .animation(.easeOut(duration: 0.16), value: viewModel.toast?.id)
        .onAppear { reloadBackgroundImageIfNeeded() }
        .onChange(of: viewModel.settings.backgroundImagePath) { _, _ in
            reloadBackgroundImageIfNeeded()
        }
        .sheet(item: $viewModel.switchSheetAccount) { account in
            SwitchLaunchSheet(viewModel: viewModel, account: account)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $viewModel.editSheetAccount) { account in
            AccountEditSheet(viewModel: viewModel, account: account)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $viewModel.showOAuthSheet) {
            OAuthSheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $viewModel.showBatchProxySheet) {
            BatchProxySheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $viewModel.showAddMihomoProxySheet) {
            AddMihomoProxySheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $viewModel.showAddTwoFactorSheet) {
            AddTwoFactorSheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $viewModel.editingTwoFactorEntry) { entry in
            EditTwoFactorSheet(viewModel: viewModel, entry: entry)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $viewModel.showInstallPluginSheet) {
            InstallPluginSheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $viewModel.showUpdateSheet) {
            UpdateSheet(viewModel: viewModel)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: - Single-Layer GPU-Cached Background

    private var backgroundLayer: some View {
        ZStack {
            StudioTheme.canvas

            // Subtle warm top-right solar glow (distinctive warm carbon aesthetic)
            RadialGradient(
                colors: [StudioTheme.solar.opacity(0.08), .clear],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 560
            )
            RadialGradient(
                colors: [StudioTheme.mint.opacity(0.05), .clear],
                center: .bottomLeading,
                startRadius: 20,
                endRadius: 520
            )

            if let bg = cachedBgImage {
                Image(nsImage: bg)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
                    .opacity(max(0.05, min(1.0, viewModel.settings.backgroundOpacity)))
            }
        }
        .ignoresSafeArea()
        .drawingGroup(opaque: true)
        .allowsHitTesting(false)
    }

    private func reloadBackgroundImageIfNeeded() {
        let path = viewModel.settings.backgroundImagePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path != cachedBgPath || (path.isEmpty && cachedBgImage == nil) else { return }
        cachedBgPath = path
        if path == "none" {
            cachedBgImage = nil
        } else if path.isEmpty {
            cachedBgImage = StudioTheme.loadDefaultWallpaper()
        } else {
            cachedBgImage = NSImage(contentsOfFile: path) ?? StudioTheme.loadDefaultWallpaper()
        }
    }

    // MARK: - Top Floating Command Header (Refined Translucent Studio Titlebar)

    private var topFloatingCommandBar: some View {
        let headerBgTop = StudioTheme.canvas.opacity(hasCustomBackground ? max(0.50, cardAlpha * 0.88) : 0.94)
        let headerBgBottom = StudioTheme.surface.opacity(hasCustomBackground ? max(0.42, cardAlpha * 0.78) : 0.90)
        let wellOpacity = hasCustomBackground ? max(0.52, cardAlpha * 0.88) : 1.0

        return HStack(spacing: 12) {
            // Left: Brand emblem + live tunnel status pill aligned cleanly beside traffic lights
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(StudioTheme.solarGradient)
                            .frame(width: 26, height: 26)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Color.white.opacity(0.28), lineWidth: 0.7)
                            )
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 12.5, weight: .black))
                            .foregroundStyle(.black.opacity(0.9))
                    }

                    VStack(alignment: .leading, spacing: 0.5) {
                        Text("哈基米账号管理助手")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(StudioTheme.inkPrimary)
                            .lineLimit(1)
                        if !viewModel.settings.proxyEnabled {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(StudioTheme.inkMuted)
                                    .frame(width: 5, height: 5)
                                Text("代理已关 · 直连")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(StudioTheme.inkMuted)
                            }
                        } else if let current = viewModel.currentAccount,
                           let stats = viewModel.activeRouteStats(for: current) {
                            let isBoundLive = viewModel.runningDesktopProxyStatus?.activePort == stats.port
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(isBoundLive ? StudioTheme.mint : StudioTheme.amber)
                                    .frame(width: 5, height: 5)
                                Text("代理 :\(String(stats.port))")
                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(isBoundLive ? StudioTheme.mint : StudioTheme.amber)
                            }
                        }
                    }
                }
            }
            .padding(.leading, 70) // clean clearance for macOS traffic lights

            Spacer(minLength: 10)

            // Center: Floating Glass-Bordered Segmented Switcher (Accounts / Mihomo Proxy / 2FA / Plugins)
            HStack(spacing: 3) {
                capsuleTab(
                    section: .accounts,
                    title: "账号工作台",
                    icon: "person.crop.rectangle.stack",
                    badge: "\(viewModel.accounts.count)"
                )
                capsuleTab(
                    section: .usage,
                    title: "用量",
                    icon: "chart.bar.xaxis",
                    badge: viewModel.tokenUsage.totals.totalTokens > 0
                        ? TokenUsageFormatter.formatCompactChinese(viewModel.tokenUsage.totals.totalTokens)
                        : "本地"
                )
                capsuleTab(
                    section: .proxy,
                    title: "代理",
                    icon: "dot.radiowaves.left.and.right",
                    badge: viewModel.mihomoStatus.isInstalled ? "\(viewModel.settings.mihomoSources.count)" : "未装"
                )
                capsuleTab(
                    section: .twoFactor,
                    title: "2FA 验证",
                    icon: "lock.shield",
                    badge: "\(viewModel.twoFactorItems.count)"
                )
                capsuleTab(
                    section: .plugins,
                    title: "插件管理",
                    icon: "puzzlepiece.extension",
                    badge: "\(viewModel.installedPlugins.count)"
                )
            }
            .padding(3.5)
            .background(StudioTheme.surfaceWell.opacity(wellOpacity), in: Capsule())
            .overlay(Capsule().stroke(StudioTheme.hairlineStrong.opacity(0.85), lineWidth: 1))

            Spacer(minLength: 8)

            // Right: Contextual Actions + Quick Transparency Control + Settings
            HStack(spacing: 7) {
                switch viewModel.activeSection {
                case .accounts:
                    if viewModel.hasCockpitImportAvailable {
                        StudioIconButton(
                            systemName: "arrow.down.to.line",
                            tooltip: "从 Cockpit Tools 一键只读导入账号"
                        ) { viewModel.importFromCockpitTools() }
                    }

                    StudioIconButton(
                        systemName: "arrow.clockwise",
                        tooltip: "刷新全部账号配额",
                        isLoading: viewModel.isRefreshingAll
                    ) {
                        Task { await viewModel.refreshAllQuotas() }
                    }

                    Button {
                        viewModel.beginOAuth(reauthorizeAccount: nil)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("添加账号")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(StudioTheme.solarGradient, in: Capsule())
                        .foregroundStyle(.black.opacity(0.9))
                    }
                    .buttonStyle(.plain)

                case .usage:
                    StudioIconButton(
                        systemName: "arrow.clockwise",
                        tooltip: "重新扫描本地 Antigravity 与 agy CLI 用量日志",
                        isLoading: viewModel.isLoadingTokenUsage
                    ) {
                        Task { await viewModel.refreshTokenUsage(forceRescan: true) }
                    }

                case .proxy:
                    if viewModel.hasCockpitProxyImportAvailable {
                        Button {
                            Task { await viewModel.importCockpitProxySources() }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 11))
                                Text("导入 Cockpit")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .background(StudioTheme.surfaceElevated.opacity(wellOpacity), in: Capsule())
                            .overlay(Capsule().stroke(StudioTheme.hairlineStrong))
                            .foregroundStyle(StudioTheme.inkPrimary)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isImportingProxySource || !viewModel.mihomoStatus.isInstalled)
                    }

                    Button {
                        viewModel.showAddMihomoProxySheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("添加订阅")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(StudioTheme.solarGradient, in: Capsule())
                        .foregroundStyle(.black.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    .disabled(!viewModel.mihomoStatus.isInstalled)

                case .twoFactor:
                    Button {
                        viewModel.showAddTwoFactorSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("添加 2FA")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(StudioTheme.solarGradient, in: Capsule())
                        .foregroundStyle(.black.opacity(0.9))
                    }
                    .buttonStyle(.plain)

                case .plugins:
                    StudioIconButton(
                        systemName: "arrow.clockwise",
                        tooltip: "重新扫描 ~/.gemini/config/plugins"
                    ) {
                        viewModel.refreshInstalledPlugins()
                    }

                    Button {
                        viewModel.showInstallPluginSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .bold))
                            Text("安装插件")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(StudioTheme.solarGradient, in: Capsule())
                        .foregroundStyle(.black.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.pluginBusyId != nil)
                }

                if let update = viewModel.availableUpdate {
                    Button {
                        viewModel.showUpdateSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text("v\(update.version)")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(StudioTheme.mint.opacity(0.22), in: Capsule())
                        .overlay(Capsule().stroke(StudioTheme.mint.opacity(0.65), lineWidth: 1))
                        .foregroundStyle(StudioTheme.mint)
                    }
                    .buttonStyle(.plain)
                    .help("发现新版本 \(update.tagName)，点击查看并一键更新")
                }

                // Desktop & agy CLI Version Status Pill
                let versions = viewModel.clientVersions
                let desktopBadgeText: String = {
                    if let v = versions.desktopVersion, !v.isEmpty {
                        return "桌面版 v\(v)"
                    }
                    return versions.desktopInstalled ? "桌面版已装" : "桌面版未装"
                }()
                let versionWarn = !versions.desktopInstalled || versions.cliNeedsUpgrade
                Button {
                    viewModel.showSettingsSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(versionWarn ? StudioTheme.amber : StudioTheme.mint)
                            .frame(width: 6, height: 6)
                        Text(desktopBadgeText)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(
                        (versionWarn ? StudioTheme.amber : StudioTheme.sky).opacity(0.14),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(
                            (versionWarn ? StudioTheme.amber : StudioTheme.sky).opacity(0.42),
                            lineWidth: 1
                        )
                    )
                    .foregroundStyle(versionWarn ? StudioTheme.amber : StudioTheme.sky)
                }
                .buttonStyle(.plain)
                .help(
                    "Antigravity 桌面版：\(versions.desktopVersion.map { "v\($0)" } ?? (versions.desktopInstalled ? "已安装" : "未检测到"))\n"
                    + "agy CLI：\(versions.cliVersion.map { "v\($0)" } ?? (versions.cliInstalled ? "已安装" : "未检测到"))"
                    + (versions.cliNeedsUpgrade ? "\n⚠️ 统一授权要求 agy ≥ v\(ClientVersionStatus.minimumUnifiedCLIVersion)，点击打开设置一键升级" : "\n点击打开设置管理客户端路径与版本")
                )

                // Global Proxy Master Switch Pill
                Button {
                    viewModel.setProxyEnabled(!viewModel.settings.proxyEnabled)
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(viewModel.settings.proxyEnabled ? StudioTheme.mint : StudioTheme.inkMuted)
                            .frame(width: 6, height: 6)
                        Text(viewModel.settings.proxyEnabled ? "代理开" : "代理关")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 5.5)
                    .background(
                        viewModel.settings.proxyEnabled
                            ? StudioTheme.mint.opacity(0.16)
                            : StudioTheme.surfaceElevated.opacity(wellOpacity),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(
                            viewModel.settings.proxyEnabled
                                ? StudioTheme.mint.opacity(0.45)
                                : StudioTheme.hairlineStrong,
                            lineWidth: 1
                        )
                    )
                    .foregroundStyle(viewModel.settings.proxyEnabled ? StudioTheme.mint : StudioTheme.inkSecondary)
                }
                .buttonStyle(.plain)
                .help(viewModel.settings.proxyEnabled
                    ? "全局代理已开启：点击关闭（启动 Antigravity / agy CLI 将不走代理）"
                    : "全局代理已关闭：启动 Antigravity / agy CLI 不走代理，点击开启")

                // Quick Appearance / Transparency Popover Button
                StudioIconButton(
                    systemName: "circle.lefthalf.filled",
                    tooltip: "快捷调节壁纸与卡片透明度"
                ) {
                    showAppearancePopover.toggle()
                }
                .popover(isPresented: $showAppearancePopover, arrowEdge: .bottom) {
                    quickAppearancePopover
                        .preferredColorScheme(.dark)
                }

                StudioIconButton(
                    systemName: "gearshape",
                    tooltip: "应用设置（启动路径、壁纸与代理）"
                ) { viewModel.showSettingsSheet = true }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            LinearGradient(
                colors: [headerBgTop, headerBgBottom],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var quickAppearancePopover: some View {
        let bgBinding = Binding<Double>(
            get: { viewModel.settings.backgroundOpacity },
            set: { viewModel.setAppearanceOpacity(backgroundOpacity: $0, persistNow: false) }
        )
        let cardBinding = Binding<Double>(
            get: { viewModel.settings.cardOpacity },
            set: { viewModel.setAppearanceOpacity(cardOpacity: $0, persistNow: false) }
        )

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "sparkles")
                    .foregroundStyle(StudioTheme.solar)
                Text("外观与透明度")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Button("换壁纸") {
                    showAppearancePopover = false
                    viewModel.showSettingsSheet = true
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(StudioTheme.solar)
            }

            if cachedBgImage != nil {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("背景壁纸不透明度")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                        Spacer()
                        Text("\(Int(round(viewModel.settings.backgroundOpacity * 100)))%")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(StudioTheme.amber)
                    }
                    Slider(value: bgBinding, in: 0.05...1.00, step: 0.01) { editing in
                        if !editing { viewModel.persist() }
                    }
                    .tint(StudioTheme.solar)
                }
            } else {
                Text("当前已关闭壁纸（纯色暗黑模式），可在「设置」中恢复默认壁纸或选择自定义图片。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkMuted)
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("卡片与顶栏不透明度")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    Spacer()
                    Text("\(Int(round(viewModel.settings.cardOpacity * 100)))%")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(StudioTheme.mint)
                }
                Slider(value: cardBinding, in: 0.25...1.00, step: 0.01) { editing in
                    if !editing { viewModel.persist() }
                }
                .tint(StudioTheme.mint)
            }

            HStack(spacing: 6) {
                opacityPresetButton(title: "通透", bg: 0.78, card: 0.56)
                opacityPresetButton(title: "均衡", bg: 0.55, card: 0.78)
                opacityPresetButton(title: "深邃", bg: 0.32, card: 0.94)
            }
        }
        .padding(14)
        .frame(width: 268)
        .background(StudioTheme.surface)
    }

    private func opacityPresetButton(title: String, bg: Double, card: Double) -> some View {
        Button {
            viewModel.setAppearanceOpacity(backgroundOpacity: bg, cardOpacity: card, persistNow: true)
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(StudioTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(StudioTheme.hairlineStrong))
                .foregroundStyle(StudioTheme.inkPrimary)
        }
        .buttonStyle(.plain)
    }

    private func capsuleTab(section: MainSection, title: String, icon: String, badge: String) -> some View {
        let active = viewModel.activeSection == section
        return Button {
            viewModel.activeSection = section
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                    .lineLimit(1)
                Text(badge)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(
                        active ? Color.black.opacity(0.22) : Color.white.opacity(0.09),
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                active ? AnyShapeStyle(StudioTheme.solarGradient) : AnyShapeStyle(Color.clear),
                in: Capsule()
            )
            .foregroundStyle(active ? .black.opacity(0.9) : StudioTheme.inkPrimary.opacity(0.86))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Accounts Canvas

    private var visibleAccounts: [AntigravityAccount] {
        let base = viewModel.filteredAccounts
        switch quickFilter {
        case .all: return base
        case .active: return base.filter { viewModel.isCurrent($0) }
        case .issues: return base.filter { $0.disabled || ($0.quotaError?.isEmpty == false) }
        }
    }

    private var accountsCanvas: some View {
        let accountsList = visibleAccounts
        let allSelected = !accountsList.isEmpty && accountsList.allSatisfy { viewModel.selectedAccountIds.contains($0.id) }

        return Group {
            if viewModel.accounts.isEmpty {
                emptyStateView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if let suggestion = viewModel.failoverSuggestion {
                            proxyFailoverBanner(suggestion)
                        }

                        LocalTokenSummaryBar(viewModel: viewModel, cardOpacity: cardAlpha)

                        if let active = viewModel.currentAccount {
                            activeSpotlightCard(active)
                        }

                        filterAndBatchRow(allSelected: allSelected, accountsList: accountsList)

                        if accountsList.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 28))
                                    .foregroundStyle(StudioTheme.inkMuted)
                                Text("没有符合筛选条件的账号")
                                    .font(.subheadline)
                                    .foregroundStyle(StudioTheme.inkSecondary)
                                Button("重置筛选") {
                                    viewModel.searchText = ""
                                    quickFilter = .all
                                }
                                .buttonStyle(.bordered)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                        } else if viewModel.layoutMode == .list {
                            LazyVStack(spacing: 8) {
                                ForEach(accountsList) { account in
                                    makeCard(account: account, compact: true)
                                }
                            }
                        } else {
                            LazyVGrid(columns: twoColumns, spacing: 12) {
                                ForEach(accountsList) { account in
                                    makeCard(account: account, compact: false)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
                }
            }
        }
    }

    // MARK: - Proxy Node Failover Recovery Banner

    private func proxyFailoverBanner(_ suggestion: ProxyFailoverSuggestion) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(StudioTheme.amber)

            VStack(alignment: .leading, spacing: 2) {
                Text("检测到节点异常：\(suggestion.failedNodeName)")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                let delayStr = suggestion.suggestedDelayMs.map { "（\($0)ms）" } ?? ""
                Text("已从同组自动测出最快可用节点：\(suggestion.suggestedNodeName)\(delayStr) · \(suggestion.reason)")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            StudioPrimaryButton(title: "一键切换并重启", systemImage: "bolt.horizontal.fill", compact: true) {
                Task { await viewModel.applyFailoverSuggestion(suggestion, retrySwitch: true) }
            }

            StudioIconButton(systemName: "xmark", tooltip: "忽略此提示", size: 26) {
                viewModel.dismissFailoverSuggestion()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(StudioTheme.amber.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Hero Active Account Spotlight Banner

    private func activeSpotlightCard(_ account: AntigravityAccount) -> some View {
        let proxyBadge = ProxyResolver.displayBadge(for: account, settings: viewModel.settings)
        let tiles = extractQuotaRings(from: account)

        return HStack(spacing: 18) {
            // Active Identity
            HStack(spacing: 12) {
                AccountAvatarView(
                    email: account.email,
                    notes: account.notes,
                    image: viewModel.avatarImage(for: account),
                    size: 46,
                    cornerRadius: nil,
                    ringColor: StudioTheme.mint,
                    ringWidth: 2.0
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(StudioTheme.mint)
                                .frame(width: 6, height: 6)
                            Text("ACTIVE")
                                .font(.system(size: 9.5, weight: .black, design: .monospaced))
                                .foregroundStyle(StudioTheme.mint)
                        }
                        if let tier = account.effectiveTier {
                            let tc = StudioTheme.tierColors(for: tier)
                            Text(tier)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(tc.bg, in: Capsule())
                                .foregroundStyle(tc.fg)
                        }
                        if let notes = account.notes, !notes.isEmpty {
                            Text("· \(notes)")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                        }
                    }

                    Text(account.email)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Label(proxyBadge, systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(size: 11))
                            .foregroundStyle(StudioTheme.mint)
                            .lineLimit(1)
                        if let stats = viewModel.activeRouteStats(for: account) {
                            let desktopStatus = viewModel.runningDesktopProxyStatus
                            let isBoundLive = desktopStatus?.activePort == stats.port
                            Button {
                                viewModel.copyProxyEnvCommand(for: account)
                            } label: {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(isBoundLive ? StudioTheme.mint : StudioTheme.amber)
                                        .frame(width: 5, height: 5)
                                    Text("127.0.0.1:\(String(stats.port))")
                                    if stats.totalConnections > 0 {
                                        Text("· \(stats.totalConnections) 连接")
                                    }
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 8.5))
                                        .opacity(0.75)
                                }
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background((isBoundLive ? StudioTheme.mint : StudioTheme.amber).opacity(0.14), in: Capsule())
                                .foregroundStyle(isBoundLive ? StudioTheme.mint : StudioTheme.amber)
                            }
                            .buttonStyle(.plain)
                            .help(
                                (isBoundLive
                                    ? "Antigravity 与 language_server 已接管此本地路由入口（HTTP CONNECT: \(stats.httpConnectCount) / SOCKS5: \(stats.socks5Count)）"
                                    : "本地路由入口就绪（点击「启动 Antigravity」即可注入代理）")
                                + "\n点击复制终端 export 代理命令"
                            )
                        }

                        // Real Exit IP & Region Verification Pill
                        let isCheckingExit = viewModel.checkingExitAccountIds.contains(account.id)
                        let exitInfo = viewModel.exitInfoByAccountId[account.id]
                        Button {
                            Task { await viewModel.checkExitIP(for: account) }
                        } label: {
                            HStack(spacing: 4) {
                                if isCheckingExit {
                                    ProgressView().controlSize(.mini).scaleEffect(0.7)
                                    Text("验真中...")
                                } else if let exitInfo {
                                    Text(exitInfo.compactBadge)
                                } else {
                                    Image(systemName: "globe.asia.australia")
                                        .font(.system(size: 9.5))
                                    Text("出口验真")
                                }
                            }
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(
                                (exitInfo?.isRestrictedRegion == true ? StudioTheme.coral : StudioTheme.sky).opacity(0.16),
                                in: Capsule()
                            )
                            .foregroundStyle(exitInfo?.isRestrictedRegion == true ? StudioTheme.coral : StudioTheme.sky)
                        }
                        .buttonStyle(.plain)
                        .disabled(isCheckingExit)
                        .help(exitInfo?.detailTooltip ?? "检测当前隧道真实出口 IP、国家/地区与延迟")

                        Text("积分 \(account.quota?.creditsRemaining ?? 0)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(StudioTheme.inkMuted)
                        if let tfa = viewModel.twoFactorEntry(for: account) {
                            Button {
                                viewModel.copyTwoFactorCode(for: tfa)
                            } label: {
                                Label("复制 2FA", systemImage: "lock.shield.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(StudioTheme.mint.opacity(0.16), in: Capsule())
                                    .foregroundStyle(StudioTheme.mint)
                            }
                            .buttonStyle(.plain)
                            .help("一键复制此账号当前 2FA 动态验证码")
                        }
                    }
                }
            }

            Spacer(minLength: 10)

            // 4 Radial Quota Rings
            if !tiles.isEmpty {
                HStack(spacing: 14) {
                    ForEach(tiles) { tile in
                        VStack(spacing: 4) {
                            QuotaRingView(percentage: tile.percentage, size: 42, lineWidth: 4)
                            Text(tile.shortLabel)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(StudioTheme.inkSecondary)
                            Text(tile.countdown)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(StudioTheme.inkMuted)
                        }
                    }
                }
            }

            // Direct Launch Controls
            VStack(alignment: .trailing, spacing: 7) {
                Button {
                    Task {
                        await viewModel.performSwitch(
                            account: account,
                            client: .desktop,
                            launchAfterSwitch: true
                        )
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isSwitching {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 10.5))
                        }
                        Text("启动 Antigravity")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(StudioTheme.solarGradient, in: RoundedRectangle(cornerRadius: 8))
                    .foregroundStyle(.black.opacity(0.9))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSwitching)

                HStack(spacing: 6) {
                    if let best = viewModel.recommendedBestAccount {
                        Button {
                            Task { await viewModel.switchToBestRecommendedAccount() }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 10, weight: .bold))
                                Text("切满血号")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .background(
                                (viewModel.isCurrentAccountLowQuota ? StudioTheme.mint : StudioTheme.solar).opacity(0.18),
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke((viewModel.isCurrentAccountLowQuota ? StudioTheme.mint : StudioTheme.solar).opacity(0.42))
                            )
                            .foregroundStyle(viewModel.isCurrentAccountLowQuota ? StudioTheme.mint : StudioTheme.amber)
                        }
                        .buttonStyle(.plain)
                        .disabled(viewModel.isSwitching)
                        .help("推荐切换至：\(best.shortSummary)\n\(best.reason)")
                    }

                    Button {
                        Task {
                            await viewModel.performSwitch(
                                account: account,
                                client: .cli,
                                launchAfterSwitch: true
                            )
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "terminal")
                                .font(.system(size: 10.5))
                            Text("打开 agy CLI")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(StudioTheme.cardElevated(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairlineStrong))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSwitching)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [StudioTheme.solar.opacity(0.55), StudioTheme.mint.opacity(0.35), StudioTheme.hairline],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        )
    }

    // MARK: - Search, Filter & Batch Strip

    private func filterAndBatchRow(allSelected: Bool, accountsList: [AntigravityAccount]) -> some View {
        HStack(spacing: 10) {
            Button {
                let ids = Set(accountsList.map(\.id))
                if allSelected {
                    viewModel.selectedAccountIds.subtract(ids)
                } else {
                    viewModel.selectedAccountIds.formUnion(ids)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: allSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(allSelected ? StudioTheme.solar : StudioTheme.inkSecondary)
                    Text("全选")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(StudioTheme.inkPrimary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.hairline))
            }
            .buttonStyle(.plain)

            // Search input
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(StudioTheme.inkSecondary)
                TextField("搜索邮箱、备注或标签...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !viewModel.searchText.isEmpty {
                    Button { viewModel.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairlineStrong.opacity(0.9)))
            .frame(maxWidth: 230)

            // Import & Export / Batch Export right beside search box
            let selectedCount = viewModel.selectedAccountIds.count
            HStack(spacing: 6) {
                Button {
                    viewModel.importAccountsFromFile()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.system(size: 11))
                        Text(selectedCount > 0 ? "批量导入" : "导入")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.hairline))
                    .foregroundStyle(StudioTheme.inkPrimary)
                }
                .buttonStyle(.plain)
                .help("从 JSON 文件导入或批量多选导入账号（自动合并并恢复关联 2FA）")

                Button {
                    viewModel.exportAccountsToFile(onlySelected: selectedCount > 0)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 11))
                        Text(selectedCount > 0 ? "批量导出 (\(selectedCount))" : "导出")
                            .font(.system(size: 11.5, weight: selectedCount > 0 ? .bold : .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(
                        selectedCount > 0
                            ? AnyShapeStyle(StudioTheme.mint.opacity(0.18))
                            : AnyShapeStyle(StudioTheme.cardSurface(opacity: cardAlpha)),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(selectedCount > 0 ? StudioTheme.mint.opacity(0.45) : StudioTheme.hairline)
                    )
                    .foregroundStyle(selectedCount > 0 ? StudioTheme.mint : StudioTheme.inkPrimary)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.accounts.isEmpty)
                .help(selectedCount > 0 ? "仅导出已勾选的 \(selectedCount) 个账号及关联 2FA" : "导出全部账号及关联 2FA 密钥为 JSON 文件")
            }

            // Contextual Batch Controls
            if !viewModel.selectedAccountIds.isEmpty {
                Button {
                    viewModel.showBatchProxySheet = true
                } label: {
                    Label("批量代理 (\(viewModel.selectedAccountIds.count))", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5.5)
                        .background(StudioTheme.solarGradient, in: Capsule())
                        .foregroundStyle(.black.opacity(0.9))
                }
                .buttonStyle(.plain)

                Button {
                    Task { await viewModel.refreshAllQuotas(onlySelected: true) }
                } label: {
                    Text("批量刷新")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(StudioTheme.surfaceElevated, in: Capsule())
                        .overlay(Capsule().stroke(StudioTheme.hairline))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isRefreshingAll)

                Button("取消") { viewModel.clearSelection() }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkMuted)
            }

            Spacer()

            // Quick Auto-Refresh Cadence Menu
            Menu {
                ForEach([0, 5, 10, 15, 30, 60], id: \.self) { mins in
                    Button {
                        viewModel.setAutoRefreshMinutes(mins)
                    } label: {
                        HStack {
                            Text(mins == 0 ? "关闭自动刷新" : (mins == 15 ? "每 15 分钟（推荐）" : "每 \(mins) 分钟"))
                            if viewModel.settings.autoRefreshMinutes == mins {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11))
                    Text(viewModel.settings.autoRefreshMinutes > 0 ? "自动 \(viewModel.settings.autoRefreshMinutes)m" : "自动刷新: 关")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5.5)
                .background(
                    (viewModel.settings.autoRefreshMinutes > 0 ? StudioTheme.mint.opacity(0.14) : StudioTheme.cardSurface(opacity: cardAlpha)),
                    in: RoundedRectangle(cornerRadius: 7)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(viewModel.settings.autoRefreshMinutes > 0 ? StudioTheme.mint.opacity(0.36) : StudioTheme.hairline)
                )
                .foregroundStyle(viewModel.settings.autoRefreshMinutes > 0 ? StudioTheme.mint : StudioTheme.inkSecondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("后台静默自动刷新全部账号配额频率（推荐每 15 分钟）")

            // Filter & Sort pills
            Menu {
                ForEach(AccountQuickFilter.allCases) { f in
                    Button(f.rawValue) { quickFilter = f }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(quickFilter.rawValue)
                    Image(systemName: "chevron.down").font(.system(size: 9))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(StudioTheme.inkSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.hairline))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Menu {
                ForEach(AccountSortOption.allCases) { opt in
                    Button(opt.rawValue) { viewModel.sortOption = opt }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down").font(.system(size: 10))
                    Text(viewModel.sortOption.rawValue)
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(StudioTheme.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.hairline))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Layout toggle (Telemetry Rows vs Ring Cards)
            HStack(spacing: 2) {
                layoutPillButton(icon: "rectangle.grid.1x2", mode: .list, tip: "遥测列表视图（默认，一屏尽览）")
                layoutPillButton(icon: "rectangle.grid.2x2", mode: .grid, tip: "双列环形卡片视图")
            }
            .padding(2)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairline))
        }
    }

    private func layoutPillButton(icon: String, mode: ViewLayoutMode, tip: String) -> some View {
        let active = viewModel.layoutMode == mode
        return Button {
            viewModel.layoutMode = mode
        } label: {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(active ? .black.opacity(0.88) : StudioTheme.inkMuted)
                .frame(width: 26, height: 24)
                .background(active ? AnyShapeStyle(StudioTheme.solarGradient) : AnyShapeStyle(Color.clear), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(tip)
    }

    private func makeCard(account: AntigravityAccount, compact: Bool) -> some View {
        let linked2FA = viewModel.twoFactorEntry(for: account)
        return AccountCardView(
            account: account,
            avatarImage: viewModel.avatarImage(for: account),
            cardOpacity: cardAlpha,
            isCurrent: viewModel.isCurrent(account),
            isSelected: viewModel.selectedAccountIds.contains(account.id),
            isRefreshing: viewModel.refreshingAccountIds.contains(account.id),
            hasTwoFactor: linked2FA != nil,
            proxyBadge: ProxyResolver.displayBadge(for: account, settings: viewModel.settings),
            hasCustomProxy: account.proxyConfig.mode != .followGlobal || viewModel.settings.globalMihomoSourceId != nil || !viewModel.settings.globalProxyURL.isEmpty,
            compact: compact,
            onToggleSelect: { viewModel.toggleSelect(account.id) },
            onSwitch: {
                viewModel.switchError = nil
                viewModel.switchSheetAccount = account
            },
            onIsolatedCLI: {
                Task { await viewModel.launchIsolatedCLI(for: account) }
            },
            onCopyTwoFactor: linked2FA.map { entry in { viewModel.copyTwoFactorCode(for: entry) } },
            onRefresh: { Task { await viewModel.refreshQuota(for: account) } },
            onReauth: { viewModel.beginOAuth(reauthorizeAccount: account) },
            onEdit: { viewModel.editSheetAccount = account },
            onDelete: { viewModel.deleteAccount(account) }
        )
    }

    private func extractQuotaRings(from account: AntigravityAccount) -> [SpotlightRingItem] {
        guard let groups = account.quota?.groups else { return [] }
        var result: [SpotlightRingItem] = []
        for g in groups {
            let prefix = g.name.lowercased().contains("gemini") ? "Gem" : (g.name.lowercased().contains("claude") ? "Cld" : String(g.name.prefix(3)))
            for b in g.buckets {
                let win = b.window.lowercased().contains("5h") ? "5h" : (b.window.lowercased().contains("week") ? "W" : b.windowBadge)
                result.append(SpotlightRingItem(
                    id: "\(g.name)-\(b.id)",
                    shortLabel: "\(prefix)·\(win)",
                    percentage: b.percentage,
                    countdown: ISO8601DateParser.formatCountdown(to: b.resetDate)
                ))
            }
        }
        return Array(result.prefix(4))
    }

    // MARK: - Empty State & Toast

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(StudioTheme.solar.opacity(0.14))
                    .frame(width: 70, height: 70)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(StudioTheme.solarGradient)
            }
            Text("哈基米账号管理助手")
                .font(.title2.bold())
            Text("轻量级 macOS 原生 Antigravity 桌面端 & CLI (`agy`) 账号驾驶舱，内置 Mihomo 分组代理内核与 2FA 两步验证。")
                .font(.subheadline)
                .foregroundStyle(StudioTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            HStack(spacing: 12) {
                if viewModel.hasCockpitImportAvailable {
                    Button {
                        viewModel.importFromCockpitTools()
                    } label: {
                        Label("一键从 Cockpit 导入现有账号", systemImage: "square.and.arrow.down.fill")
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(StudioTheme.solarGradient, in: Capsule())
                            .foregroundStyle(.black.opacity(0.9))
                            .font(.subheadline.weight(.bold))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    viewModel.beginOAuth(reauthorizeAccount: nil)
                } label: {
                    Label("Google OAuth 登录", systemImage: "person.badge.plus")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(StudioTheme.surfaceElevated, in: Capsule())
                        .overlay(Capsule().stroke(StudioTheme.hairlineStrong))
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toastBanner(_ toast: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? StudioTheme.coral : StudioTheme.mint)
            Text(toast.text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(StudioTheme.inkPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(StudioTheme.surfaceElevated, in: Capsule())
        .overlay(Capsule().stroke((toast.isError ? StudioTheme.coral : StudioTheme.mint).opacity(0.55), lineWidth: 1))
    }
}

private struct SpotlightRingItem: Identifiable {
    let id: String
    let shortLabel: String
    let percentage: Int
    let countdown: String
}
