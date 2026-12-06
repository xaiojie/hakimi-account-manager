import AntigravityCore
import SwiftUI

struct MainView: View {
    @Bindable var viewModel: AppViewModel

    private let gridColumns = [
        GridItem(.adaptive(minimum: 320, maximum: 440), spacing: 14)
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                headerBar
                Divider()
                if viewModel.activeSection == .accounts {
                    accountsSection
                } else {
                    MihomoProxyManagerView(viewModel: viewModel)
                }
            }

            if let toast = viewModel.toast {
                toastBanner(toast)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.toast?.id)
        .animation(.easeInOut(duration: 0.18), value: viewModel.selectedAccountIds.isEmpty)
        .sheet(item: $viewModel.switchSheetAccount) { account in
            SwitchLaunchSheet(viewModel: viewModel, account: account)
        }
        .sheet(item: $viewModel.editSheetAccount) { account in
            AccountEditSheet(viewModel: viewModel, account: account)
        }
        .sheet(isPresented: $viewModel.showOAuthSheet) {
            OAuthSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showBatchProxySheet) {
            BatchProxySheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showAddMihomoProxySheet) {
            AddMihomoProxySheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.showSettingsSheet) {
            SettingsSheet(viewModel: viewModel)
        }
    }

    // MARK: - Top Header Bar

    private var headerBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(LinearGradient(colors: [.blue, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 34, height: 34)
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Antigravity Lite")
                        .font(.system(size: 15.5, weight: .bold))
                    HStack(spacing: 6) {
                        Text("\(viewModel.accounts.count) 账号")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let active = viewModel.currentAccount {
                            Text("·").foregroundStyle(.tertiary)
                            Text(active.email)
                                .font(.caption)
                                .foregroundStyle(.green)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }

            // Primary Navigation: 账号管理 | 代理管理 (Mihomo)
            HStack(spacing: 4) {
                navTabButton(.accounts, icon: "person.2.fill", badge: nil)
                navTabButton(
                    .proxy,
                    icon: "network",
                    badge: viewModel.mihomoStatus.isInstalled ? "Mihomo" : "未装内核"
                )
            }
            .padding(3)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.primary.opacity(0.08)))

            Spacer()

            HStack(spacing: 8) {
                if viewModel.activeSection == .accounts {
                    if viewModel.hasCockpitImportAvailable {
                        Button {
                            viewModel.importFromCockpitTools()
                        } label: {
                            Label("导入 Cockpit 账号", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                        .help("从 ~/.antigravity_cockpit 只读导入现有 Antigravity 账号，无需重新登录")
                    }

                    Button {
                        Task { await viewModel.refreshAllQuotas() }
                    } label: {
                        if viewModel.isRefreshingAll {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("刷新中...")
                            }
                        } else {
                            Label("刷新全部", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.isRefreshingAll || viewModel.accounts.isEmpty)

                    Button {
                        viewModel.beginOAuth(reauthorizeAccount: nil)
                    } label: {
                        Label("添加账号", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    if viewModel.hasCockpitProxyImportAvailable {
                        Button {
                            Task { await viewModel.importCockpitProxySources() }
                        } label: {
                            Label("导入 Cockpit 订阅", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isImportingProxySource || !viewModel.mihomoStatus.isInstalled)
                    }

                    Button {
                        viewModel.showAddMihomoProxySheet = true
                    } label: {
                        Label("添加代理", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!viewModel.mihomoStatus.isInstalled)
                }

                Button {
                    viewModel.showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.bordered)
                .help("设置启动路径与全局选项")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background(.bar)
    }

    private func navTabButton(_ section: MainSection, icon: String, badge: String?) -> some View {
        let active = viewModel.activeSection == section
        return Button {
            viewModel.activeSection = section
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(section.rawValue)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                if let badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            (viewModel.mihomoStatus.isInstalled ? Color.green : Color.orange).opacity(0.18),
                            in: Capsule()
                        )
                        .foregroundStyle(viewModel.mihomoStatus.isInstalled ? .green : .orange)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                active ? Color.accentColor.opacity(0.16) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .foregroundStyle(active ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Accounts Section

    private var accountsSection: some View {
        VStack(spacing: 0) {
            actionFilterBar
            if !viewModel.selectedAccountIds.isEmpty {
                batchSelectionBar
            }
            Divider()
            contentBody
        }
    }

    private var actionFilterBar: some View {
        HStack(spacing: 12) {
            Button {
                viewModel.toggleSelectAllFiltered()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.isAllFilteredSelected ? "checkmark.square.fill" : "square")
                        .foregroundStyle(viewModel.isAllFilteredSelected ? Color.accentColor : .secondary)
                    Text("全选")
                        .font(.subheadline)
                }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.filteredAccounts.isEmpty)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索邮箱、备注或标签...", text: $viewModel.searchText)
                    .textFieldStyle(.plain)
                if !viewModel.searchText.isEmpty {
                    Button { viewModel.searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
            .frame(maxWidth: 320)

            Spacer()

            Picker("排序", selection: $viewModel.sortOption) {
                ForEach(AccountSortOption.allCases) { option in
                    Text(option.rawValue).tag(option)
                }
            }
            .pickerStyle(.menu)
            .frame(width: 150)

            Picker("视图", selection: $viewModel.layoutMode) {
                Image(systemName: "square.grid.2x2").tag(ViewLayoutMode.grid)
                Image(systemName: "list.bullet").tag(ViewLayoutMode.list)
            }
            .pickerStyle(.segmented)
            .frame(width: 78)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var batchSelectionBar: some View {
        HStack(spacing: 12) {
            Label("已选中 \(viewModel.selectedAccountIds.count) 个账号", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)

            Spacer()

            Button {
                viewModel.showBatchProxySheet = true
            } label: {
                Label("批量分配代理", systemImage: "network.badge.shield.half.filled")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                Task { await viewModel.refreshAllQuotas(onlySelected: true) }
            } label: {
                Label("批量刷新配额", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.isRefreshingAll)

            Button("取消选择") {
                viewModel.clearSelection()
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
    }

    @ViewBuilder
    private var contentBody: some View {
        if viewModel.accounts.isEmpty {
            emptyStateView
        } else if viewModel.filteredAccounts.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 34))
                    .foregroundStyle(.secondary)
                Text("未找到匹配的账号")
                    .font(.headline)
                Button("清空搜索条件") { viewModel.searchText = "" }
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                if viewModel.layoutMode == .grid {
                    LazyVGrid(columns: gridColumns, spacing: 14) {
                        ForEach(viewModel.filteredAccounts) { account in
                            AccountCardView(viewModel: viewModel, account: account, compact: false)
                        }
                    }
                    .padding(18)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(viewModel.filteredAccounts) { account in
                            AccountCardView(viewModel: viewModel, account: account, compact: true)
                        }
                    }
                    .padding(18)
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "paperplane.circle")
                .font(.system(size: 52))
                .foregroundStyle(.blue.gradient)
            Text("欢迎使用 Antigravity Lite")
                .font(.title2.bold())
            Text("纯原生 macOS 轻量版 Antigravity 账号管理器，内置 Mihomo 订阅代理内核，支持桌面端与 CLI (agy) 切号启动与配额刷新。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 480)

            HStack(spacing: 12) {
                if viewModel.hasCockpitImportAvailable {
                    Button {
                        viewModel.importFromCockpitTools()
                    } label: {
                        Label("一键从 Cockpit Tools 导入账号", systemImage: "square.and.arrow.down.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }

                Button {
                    viewModel.beginOAuth(reauthorizeAccount: nil)
                } label: {
                    Label("Google OAuth 登录添加", systemImage: "person.badge.plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func toastBanner(_ toast: ToastMessage) -> some View {
        HStack(spacing: 8) {
            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(toast.isError ? .red : .green)
            Text(toast.text)
                .font(.subheadline)
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(toast.isError ? Color.red.opacity(0.35) : Color.green.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}
