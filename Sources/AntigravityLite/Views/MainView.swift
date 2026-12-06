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

    @State private var sidebarCollapsed = false
    @State private var quickFilter: AccountQuickFilter = .all
    @State private var cachedBgImage: NSImage?
    @State private var cachedBgPath: String = ""

    private let threeColumns = [
        GridItem(.flexible(minimum: 260), spacing: 14),
        GridItem(.flexible(minimum: 260), spacing: 14),
        GridItem(.flexible(minimum: 260), spacing: 14)
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            backgroundLayer

            HStack(spacing: 0) {
                sidebarView
                Rectangle()
                    .fill(CockpitTheme.borderSubtle)
                    .frame(width: 1)

                VStack(spacing: 0) {
                    if viewModel.activeSection == .accounts {
                        accountsWorkspace
                    } else {
                        MihomoProxyManagerView(viewModel: viewModel)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let toast = viewModel.toast {
                toastBanner(toast)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .foregroundStyle(CockpitTheme.textPrimary)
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
    }

    // MARK: - GPU-Cached Zero-Lag Background

    private var backgroundLayer: some View {
        ZStack {
            CockpitTheme.windowBackground

            // Subtle static ambient glows (GPU cached as one flat opaque bitmap)
            RadialGradient(
                colors: [Color(red: 0.08, green: 0.24, blue: 0.56).opacity(0.28), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 650
            )
            RadialGradient(
                colors: [Color(red: 0.05, green: 0.34, blue: 0.48).opacity(0.18), .clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 620
            )

            if let bg = cachedBgImage {
                Image(nsImage: bg)
                    .resizable()
                    .scaledToFill()
                    .opacity(max(0.05, min(0.75, viewModel.settings.backgroundOpacity)))
            }
        }
        .ignoresSafeArea()
        .drawingGroup(opaque: true)
        .allowsHitTesting(false)
    }

    private func reloadBackgroundImageIfNeeded() {
        let path = viewModel.settings.backgroundImagePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path != cachedBgPath else { return }
        cachedBgPath = path
        if path.isEmpty {
            cachedBgImage = nil
        } else {
            cachedBgImage = NSImage(contentsOfFile: path)
        }
    }

    // MARK: - Left Sidebar (Mirrors Cockpit Tools)

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Brand Row (leaves room for macOS traffic lights above)
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(
                            colors: [CockpitTheme.accentBlue, CockpitTheme.accentCyan],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ))
                        .frame(width: 32, height: 32)
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                }

                if !sidebarCollapsed {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Antigravity")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(CockpitTheme.textPrimary)
                        Text("Lite · Native")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(CockpitTheme.textMuted)
                    }
                    Spacer()
                }

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        sidebarCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 12))
                        .foregroundStyle(CockpitTheme.textMuted)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help(sidebarCollapsed ? "展开侧边栏" : "收起侧边栏")
            }
            .padding(.top, 34) // clear traffic lights
            .padding(.horizontal, sidebarCollapsed ? 10 : 14)
            .padding(.bottom, 20)

            // Primary Navigation
            VStack(spacing: 5) {
                sidebarNavItem(
                    title: "Antigravity",
                    systemImage: "person.2.fill",
                    isSelected: viewModel.activeSection == .accounts,
                    badgeText: "\(viewModel.accounts.count)",
                    badgeColor: CockpitTheme.accentBlue
                ) {
                    viewModel.activeSection = .accounts
                }

                sidebarNavItem(
                    title: "代理管理",
                    systemImage: "network",
                    isSelected: viewModel.activeSection == .proxy,
                    badgeText: viewModel.mihomoStatus.isInstalled ? "Mihomo" : "未安装",
                    badgeColor: viewModel.mihomoStatus.isInstalled ? CockpitTheme.emerald : CockpitTheme.amber
                ) {
                    viewModel.activeSection = .proxy
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            // Active Account Mini Status (when expanded)
            if !sidebarCollapsed, let active = viewModel.currentAccount {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(CockpitTheme.emerald)
                            .frame(width: 6, height: 6)
                        Text("当前登录")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CockpitTheme.emerald)
                    }
                    Text(active.email)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(CockpitTheme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CockpitTheme.surfacePanel.opacity(0.85), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(CockpitTheme.borderSubtle))
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }

            Divider()
                .overlay(CockpitTheme.borderSubtle)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)

            // Bottom Utility Items
            VStack(spacing: 4) {
                if viewModel.hasCockpitImportAvailable {
                    sidebarNavItem(
                        title: "导入 Cockpit",
                        systemImage: "square.and.arrow.down",
                        isSelected: false,
                        badgeText: nil,
                        badgeColor: .clear
                    ) {
                        viewModel.importFromCockpitTools()
                    }
                }

                sidebarNavItem(
                    title: "设置",
                    systemImage: "gearshape",
                    isSelected: false,
                    badgeText: nil,
                    badgeColor: .clear
                ) {
                    viewModel.showSettingsSheet = true
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
        }
        .frame(width: sidebarCollapsed ? 68 : 196)
        .background(CockpitTheme.sidebarBackground.opacity(0.92))
    }

    private func sidebarNavItem(
        title: String,
        systemImage: String,
        isSelected: Bool,
        badgeText: String?,
        badgeColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : CockpitTheme.textSecondary)
                    .frame(width: 20)

                if !sidebarCollapsed {
                    Text(title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .white : CockpitTheme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let badgeText {
                        Text(badgeText)
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(badgeColor.opacity(isSelected ? 0.35 : 0.16), in: Capsule())
                            .foregroundStyle(isSelected ? .white : badgeColor)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: sidebarCollapsed ? .center : .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? CockpitTheme.accentBlue.opacity(0.24) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? CockpitTheme.accentBlue.opacity(0.55) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(title)
    }

    // MARK: - Accounts Workspace (Mirrors Screenshot)

    private var visibleAccounts: [AntigravityAccount] {
        let base = viewModel.filteredAccounts
        switch quickFilter {
        case .all:
            return base
        case .active:
            return base.filter { viewModel.isCurrent($0) }
        case .issues:
            return base.filter { $0.disabled || ($0.quotaError?.isEmpty == false) }
        }
    }

    private var accountsWorkspace: some View {
        let accountsList = visibleAccounts
        let allSelected = !accountsList.isEmpty && accountsList.allSatisfy { viewModel.selectedAccountIds.contains($0.id) }

        return VStack(spacing: 12) {
            topControlToolbar(totalVisible: accountsList.count)
            selectionAndStatusStrip(allSelected: allSelected, accountsList: accountsList)

            if viewModel.accounts.isEmpty {
                emptyStateView
            } else if accountsList.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 32))
                        .foregroundStyle(CockpitTheme.textMuted)
                    Text("未找到匹配的账号")
                        .font(.headline)
                    Button("重置筛选") {
                        viewModel.searchText = ""
                        quickFilter = .all
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    if viewModel.layoutMode == .grid {
                        LazyVGrid(columns: threeColumns, spacing: 14) {
                            ForEach(accountsList) { account in
                                makeCard(account: account, compact: false)
                            }
                        }
                        .padding(.bottom, 22)
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(accountsList) { account in
                                makeCard(account: account, compact: true)
                            }
                        }
                        .padding(.bottom, 22)
                    }
                }
                .scrollIndicators(.automatic)
            }
        }
        .padding(.top, 16)
        .padding(.horizontal, 18)
    }

    private func makeCard(account: AntigravityAccount, compact: Bool) -> some View {
        AccountCardView(
            account: account,
            isCurrent: viewModel.isCurrent(account),
            isSelected: viewModel.selectedAccountIds.contains(account.id),
            isRefreshing: viewModel.refreshingAccountIds.contains(account.id),
            proxyBadge: ProxyResolver.displayBadge(for: account, settings: viewModel.settings),
            hasCustomProxy: account.proxyConfig.mode != .followGlobal || viewModel.settings.globalMihomoSourceId != nil || !viewModel.settings.globalProxyURL.isEmpty,
            compact: compact,
            onToggleSelect: { viewModel.toggleSelect(account.id) },
            onSwitch: { viewModel.switchSheetAccount = account },
            onRefresh: { Task { await viewModel.refreshQuota(for: account) } },
            onReauth: { viewModel.beginOAuth(reauthorizeAccount: account) },
            onEdit: { viewModel.editSheetAccount = account },
            onDelete: { viewModel.deleteAccount(account) }
        )
    }

    // MARK: - Top Control Bar (Pill Toolbar Matching Screenshot)

    private func topControlToolbar(totalVisible: Int) -> some View {
        HStack(spacing: 10) {
            // Search capsule
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5))
                    .foregroundStyle(CockpitTheme.textMuted)
                TextField("搜索账号...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                if !viewModel.searchText.isEmpty {
                    Button { viewModel.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(CockpitTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(CockpitTheme.surfaceInput, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(CockpitTheme.borderSubtle))
            .frame(maxWidth: 260)

            // Layout toggle pills (List / Grid)
            HStack(spacing: 4) {
                CockpitIconButton(
                    systemName: "list.bullet",
                    tooltip: "列表视图",
                    isActive: viewModel.layoutMode == .list
                ) { viewModel.layoutMode = .list }

                CockpitIconButton(
                    systemName: "square.grid.2x2",
                    tooltip: "卡片网格视图",
                    isActive: viewModel.layoutMode == .grid
                ) { viewModel.layoutMode = .grid }
            }

            // Filter menu pill
            Menu {
                ForEach(AccountQuickFilter.allCases) { f in
                    Button(f.rawValue) { quickFilter = f }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 11))
                    Text("\(quickFilter.rawValue) (\(totalVisible))")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(CockpitTheme.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(CockpitTheme.surfacePill, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(CockpitTheme.borderSubtle))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Sort menu pill
            Menu {
                ForEach(AccountSortOption.allCases) { opt in
                    Button(opt.rawValue) { viewModel.sortOption = opt }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11))
                    Text(viewModel.sortOption.rawValue)
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(CockpitTheme.textPrimary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(CockpitTheme.surfacePill, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(CockpitTheme.borderSubtle))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            // Action Icon Cluster
            HStack(spacing: 7) {
                if viewModel.hasCockpitImportAvailable {
                    CockpitIconButton(
                        systemName: "arrow.down.to.line",
                        tooltip: "从 Cockpit Tools 一键导入账号"
                    ) { viewModel.importFromCockpitTools() }
                }

                // Glowing blue "+" Add Account button
                CockpitIconButton(
                    systemName: "plus",
                    tooltip: "Google OAuth 添加账号",
                    isActive: true
                ) { viewModel.beginOAuth(reauthorizeAccount: nil) }

                CockpitIconButton(
                    systemName: "arrow.clockwise",
                    tooltip: "刷新全部账号配额",
                    isLoading: viewModel.isRefreshingAll
                ) {
                    Task { await viewModel.refreshAllQuotas() }
                }

                CockpitIconButton(
                    systemName: "network",
                    tooltip: "打开 Mihomo 代理管理"
                ) { viewModel.activeSection = .proxy }

                CockpitIconButton(
                    systemName: "gearshape",
                    tooltip: "应用设置"
                ) { viewModel.showSettingsSheet = true }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(CockpitTheme.surfacePanel.opacity(0.90), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(CockpitTheme.borderSubtle))
    }

    // MARK: - Selection & Batch Strip

    private func selectionAndStatusStrip(allSelected: Bool, accountsList: [AntigravityAccount]) -> some View {
        HStack(spacing: 12) {
            Button {
                let ids = Set(accountsList.map(\.id))
                if allSelected {
                    viewModel.selectedAccountIds.subtract(ids)
                } else {
                    viewModel.selectedAccountIds.formUnion(ids)
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: allSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(allSelected ? CockpitTheme.accentBlue : CockpitTheme.textMuted)
                    Text("全选")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(CockpitTheme.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .disabled(accountsList.isEmpty)

            if !viewModel.selectedAccountIds.isEmpty {
                Text("已选 \(viewModel.selectedAccountIds.count)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(CockpitTheme.accentBlue.opacity(0.22), in: Capsule())
                    .foregroundStyle(CockpitTheme.accentBlue)

                Button {
                    viewModel.showBatchProxySheet = true
                } label: {
                    Label("批量分配代理", systemImage: "network.badge.shield.half.filled")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(CockpitTheme.accentBlue, in: RoundedRectangle(cornerRadius: 7))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    Task { await viewModel.refreshAllQuotas(onlySelected: true) }
                } label: {
                    Label("批量刷新", systemImage: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(CockpitTheme.surfacePill, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(CockpitTheme.borderSubtle))
                        .foregroundStyle(CockpitTheme.textPrimary)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isRefreshingAll)

                Button("取消") {
                    viewModel.clearSelection()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(CockpitTheme.textMuted)
            } else {
                Spacer()
                HStack(spacing: 6) {
                    Text("全部")
                        .font(.system(size: 12, weight: .medium))
                    Text("\(viewModel.accounts.count)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(CockpitTheme.accentBlue.opacity(0.24), in: Capsule())
                        .foregroundStyle(CockpitTheme.accentBlue)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 4.5)
                .background(CockpitTheme.surfacePill, in: Capsule())
                .overlay(Capsule().stroke(CockpitTheme.borderSubtle))
            }

            Spacer()

            // Mihomo quick status pill
            Button {
                viewModel.activeSection = .proxy
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(viewModel.mihomoStatus.isInstalled ? CockpitTheme.emerald : CockpitTheme.amber)
                        .frame(width: 6.5, height: 6.5)
                    Text(
                        viewModel.mihomoStatus.isInstalled
                            ? "Mihomo \(viewModel.mihomoStatus.version ?? "") · \(viewModel.settings.mihomoSources.count) 订阅"
                            : "Mihomo 未安装"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(CockpitTheme.textSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(CockpitTheme.surfacePill, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(CockpitTheme.borderSubtle))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(CockpitTheme.surfacePanel.opacity(0.86), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(CockpitTheme.borderSubtle))
    }

    // MARK: - Empty State & Toast

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(CockpitTheme.accentBlue.opacity(0.16))
                    .frame(width: 72, height: 72)
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(CockpitTheme.accentCyan)
            }
            Text("欢迎使用 Antigravity Lite")
                .font(.title2.bold())
            Text("纯原生 macOS 轻量级 Antigravity 账号管理器 · 内置 Mihomo 订阅代理内核，支持桌面端与 CLI (agy) 切号启动。")
                .font(.subheadline)
                .foregroundStyle(CockpitTheme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)

            HStack(spacing: 12) {
                if viewModel.hasCockpitImportAvailable {
                    Button {
                        viewModel.importFromCockpitTools()
                    } label: {
                        Label("一键从 Cockpit Tools 导入账号", systemImage: "square.and.arrow.down.fill")
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(
                                LinearGradient(colors: [CockpitTheme.accentBlue, CockpitTheme.accentCyan], startPoint: .leading, endPoint: .trailing),
                                in: RoundedRectangle(cornerRadius: 9)
                            )
                            .foregroundStyle(.white)
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    viewModel.beginOAuth(reauthorizeAccount: nil)
                } label: {
                    Label("Google OAuth 登录添加", systemImage: "person.badge.plus")
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(CockpitTheme.surfacePill, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(CockpitTheme.borderMedium))
                        .foregroundStyle(CockpitTheme.textPrimary)
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func toastBanner(_ toast: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? CockpitTheme.coral : CockpitTheme.emerald)
            Text(toast.text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(CockpitTheme.textPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(CockpitTheme.surfacePanel, in: Capsule())
        .overlay(Capsule().stroke((toast.isError ? CockpitTheme.coral : CockpitTheme.emerald).opacity(0.55), lineWidth: 1))
    }
}
