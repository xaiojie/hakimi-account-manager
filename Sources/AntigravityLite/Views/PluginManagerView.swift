import AntigravityCore
import AppKit
import SwiftUI

struct PluginManagerView: View {
    @Bindable var viewModel: AppViewModel
    @State private var uninstallTarget: InstalledAntigravityPlugin?

    private var cardAlpha: Double {
        max(0.25, min(1.0, viewModel.settings.cardOpacity))
    }

    private let catalogColumns = [
        GridItem(.flexible(minimum: 400), spacing: 14),
        GridItem(.flexible(minimum: 400), spacing: 14)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader

                if viewModel.showPluginLogConsole || viewModel.pluginBusyId != nil {
                    liveLogConsoleCard
                }

                installedPluginsSection
                curatedCatalogSection
            }
            .padding(.top, 20)
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .background(Color.clear)
        .onAppear {
            viewModel.refreshInstalledPlugins()
        }
        .sheet(item: $uninstallTarget) { plugin in
            UninstallPluginSheet(viewModel: viewModel, plugin: plugin)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: - Header Card

    private var pageHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.iris.opacity(0.18))
                    .frame(width: 40, height: 40)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(StudioTheme.iris.opacity(0.38), lineWidth: 1)
                    )
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(StudioTheme.iris)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 8) {
                    Text("Antigravity 插件管理")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)

                    if let nodeVer = viewModel.detectedNodeVersion {
                        Text("Node \(nodeVer)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(StudioTheme.mint.opacity(0.16), in: Capsule())
                            .foregroundStyle(StudioTheme.mint)
                    } else {
                        Text("未检测到 Node 22+")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(StudioTheme.amber.opacity(0.18), in: Capsule())
                            .foregroundStyle(StudioTheme.amber)
                    }
                }
                Text("支持 Agy Powertools、Obsidian Prism 及任意 GitHub / 本地 Antigravity 插件的一键代理安装、更新、开关与干净卸载。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }

            Spacer()

            HStack(spacing: 8) {
                StudioSecondaryButton(title: "打开插件目录", systemImage: "folder", compact: true) {
                    let dir = AntigravityPluginService.pluginsDirectory
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }

                StudioSecondaryButton(title: "刷新", systemImage: "arrow.clockwise", compact: true) {
                    viewModel.refreshInstalledPlugins()
                }

                StudioPrimaryButton(
                    title: "安装自定义插件",
                    systemImage: "plus",
                    isDisabled: viewModel.pluginBusyId != nil,
                    compact: true
                ) {
                    viewModel.showInstallPluginSheet = true
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    // MARK: - Live Command Output Console

    private var liveLogConsoleCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if viewModel.pluginBusyId != nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioTheme.mint)
                }
                Text(viewModel.pluginLogTitle.isEmpty ? "插件执行日志" : viewModel.pluginLogTitle)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Spacer()
                if viewModel.pluginBusyId == nil {
                    Button("收起日志") {
                        viewModel.showPluginLogConsole = false
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
                }
            }

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(viewModel.pluginLogs.enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(
                                    line.hasPrefix("ERROR:") ? StudioTheme.coral :
                                    (line.hasPrefix("==>") ? StudioTheme.amber : StudioTheme.inkSecondary)
                                )
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(idx)
                        }
                    }
                    .padding(10)
                }
                .frame(height: 128)
                .background(StudioTheme.surfaceWell.opacity(max(0.65, cardAlpha)), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairline))
                .onChange(of: viewModel.pluginLogs.count) { _, newCount in
                    if newCount > 0 {
                        proxy.scrollTo(newCount - 1, anchor: .bottom)
                    }
                }
            }
        }
        .padding(14)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(viewModel.pluginBusyId != nil ? StudioTheme.solar.opacity(0.55) : StudioTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - Installed Plugins Section

    private var installedPluginsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("已安装插件（\(viewModel.installedPlugins.count)）")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Spacer()
                Text("安装、开关或卸载完成后，重启 Antigravity 生效（不会强杀当前会话）")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudioTheme.hairline))

            if viewModel.installedPlugins.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 28))
                        .foregroundStyle(StudioTheme.inkMuted)
                    Text("~/.gemini/config/plugins 下尚未检测到插件")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    Text("可在下方精选社区插件一键安装 Agy Powertools / Obsidian Prism，或点击右上角安装任意 GitHub 仓库。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(StudioTheme.hairline))
            } else {
                VStack(spacing: 10) {
                    ForEach(viewModel.installedPlugins) { plugin in
                        installedPluginRow(plugin)
                    }
                }
            }
        }
    }

    private func installedPluginRow(_ plugin: InstalledAntigravityPlugin) -> some View {
        let isBusy = viewModel.pluginBusyId == plugin.id || viewModel.pluginBusyId == plugin.displayName
        let accent = StudioTheme.avatarColor(for: plugin.id)

        return HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accent.opacity(0.18))
                    .frame(width: 42, height: 42)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(plugin.isEnabled ? accent.opacity(0.55) : StudioTheme.hairline, lineWidth: 1.2)
                    )
                Image(systemName: plugin.id.contains("prism") ? "sparkles" : "wrench.and.screwdriver.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(plugin.displayName)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)

                    Text("v\(plugin.version)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.white.opacity(0.10), in: Capsule())
                        .foregroundStyle(StudioTheme.inkSecondary)

                    Text(plugin.isEnabled ? "已启用" : "已禁用")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background((plugin.isEnabled ? StudioTheme.mint : StudioTheme.inkMuted).opacity(0.18), in: Capsule())
                        .foregroundStyle(plugin.isEnabled ? StudioTheme.mint : StudioTheme.inkMuted)

                    if !plugin.launchAgentPaths.isEmpty {
                        Text("含后台守护")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(StudioTheme.iris.opacity(0.18), in: Capsule())
                            .foregroundStyle(StudioTheme.iris)
                    }

                    if !plugin.sidecarKeys.isEmpty {
                        Text("\(plugin.sidecarKeys.count) Sidecar")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(StudioTheme.solar.opacity(0.16), in: Capsule())
                            .foregroundStyle(StudioTheme.amber)
                    }
                }

                Text(plugin.description)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
                    .lineLimit(2)

                Text(plugin.installPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(StudioTheme.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { plugin.isEnabled },
                    set: { _ in viewModel.togglePluginEnabled(plugin) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(StudioTheme.mint)
                .disabled(viewModel.pluginBusyId != nil)
                .help("在 ~/.gemini/config/config.json 中启用或禁用此插件")

                if let repoURL = plugin.repositoryURL {
                    StudioSecondaryButton(
                        title: isBusy ? "处理中..." : "更新",
                        systemImage: "arrow.triangle.2.circlepath",
                        isDisabled: viewModel.pluginBusyId != nil,
                        compact: true
                    ) {
                        Task { await viewModel.installPluginFromGitHub(repoURL: repoURL, label: plugin.displayName) }
                    }
                }

                StudioIconButton(systemName: "folder", tooltip: "在 Finder 中打开插件目录", size: 28) {
                    NSWorkspace.shared.open(URL(fileURLWithPath: plugin.installPath))
                }

                if let repoURL = plugin.repositoryURL, let url = URL(string: repoURL) {
                    StudioIconButton(systemName: "arrow.up.right.square", tooltip: "打开 GitHub 仓库主页", size: 28) {
                        NSWorkspace.shared.open(url)
                    }
                }

                StudioIconButton(
                    systemName: "trash",
                    tooltip: "卸载插件（执行官方卸载脚本并清理 LaunchAgent 与注册表）",
                    hoverTint: StudioTheme.coral,
                    size: 28
                ) {
                    uninstallTarget = plugin
                }
                .disabled(viewModel.pluginBusyId != nil)
            }
        }
        .padding(14)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(plugin.isEnabled ? StudioTheme.hairlineStrong : StudioTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - Curated Community Plugins Section

    private var curatedCatalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("精选 Antigravity 社区插件")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Spacer()
                Text("拉取 GitHub 时自动复用当前 Mihomo 代理加速")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudioTheme.hairline))

            LazyVGrid(columns: catalogColumns, spacing: 14) {
                ForEach(AntigravityPluginService.curatedCatalog) { item in
                    curatedPluginCard(item)
                }
            }
        }
    }

    private func curatedPluginCard(_ item: CuratedPluginItem) -> some View {
        let installed = viewModel.installedPlugins.first(where: { $0.id == item.id })
        let isBusy = viewModel.pluginBusyId == item.displayName || viewModel.pluginBusyId == item.id
        let tint: Color = item.id == "obsidian-prism" ? StudioTheme.iris : StudioTheme.solar

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tint.opacity(0.18))
                        .frame(width: 38, height: 38)
                    Image(systemName: item.id == "obsidian-prism" ? "sparkles" : "bolt.badge.a.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(tint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.displayName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(StudioTheme.inkPrimary)
                        if let installed {
                            Text("已装 v\(installed.version)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(StudioTheme.mint.opacity(0.18), in: Capsule())
                                .foregroundStyle(StudioTheme.mint)
                        }
                    }
                    Text("\(item.author) · \(item.subtitle)")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }

            Text(item.description)
                .font(.caption)
                .foregroundStyle(StudioTheme.inkSecondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                ForEach(item.tags, id: \.self) { tag in
                    Text(tag)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(tint.opacity(0.14), in: Capsule())
                        .foregroundStyle(tint)
                }
                Spacer()

                if let url = URL(string: item.repositoryURL) {
                    StudioIconButton(systemName: "arrow.up.right.square", tooltip: "查看 GitHub 仓库", size: 28) {
                        NSWorkspace.shared.open(url)
                    }
                }

                if installed != nil {
                    StudioSecondaryButton(
                        title: isBusy ? "更新中..." : "更新 / 重装",
                        systemImage: "arrow.triangle.2.circlepath",
                        isDisabled: viewModel.pluginBusyId != nil,
                        compact: true
                    ) {
                        Task { await viewModel.installPluginFromGitHub(repoURL: item.repositoryURL, label: item.displayName) }
                    }
                } else {
                    StudioPrimaryButton(
                        title: isBusy ? "安装中..." : "一键安装",
                        systemImage: "arrow.down.circle.fill",
                        isLoading: isBusy,
                        isDisabled: viewModel.pluginBusyId != nil,
                        compact: true
                    ) {
                        Task { await viewModel.installPluginFromGitHub(repoURL: item.repositoryURL, label: item.displayName) }
                    }
                }
            }
        }
        .padding(14)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(StudioTheme.hairline))
    }
}

// MARK: - Install Custom Plugin Sheet

struct InstallPluginSheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    enum SourceTab: String, CaseIterable {
        case github = "GitHub 仓库"
        case local = "本地文件夹"
    }

    @State private var tab: SourceTab = .github
    @State private var repoInput: String = ""
    @State private var localFolderPath: String = ""
    @State private var errorMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "puzzlepiece.extension.fill",
                title: "安装 Antigravity 插件",
                subtitle: "自动识别 install.sh、tools/install-plugin.cjs 或标准 plugin.json 插件包"
            ) { dismiss() }

            StudioSegmentBar(
                items: [
                    (.github, SourceTab.github.rawValue, "globe"),
                    (.local, SourceTab.local.rawValue, "folder")
                ],
                selection: $tab
            )
            .frame(width: 280)

            if tab == .github {
                VStack(alignment: .leading, spacing: 8) {
                    Text("输入 GitHub 仓库地址（支持完整 URL 或 owner/repo 简写）")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    StudioTextInput(
                        placeholder: "例如 https://github.com/WhiteBr1ck/agy-powertools 或 RMvdesi/obsidian-prism",
                        text: $repoInput,
                        monospaced: true
                    )
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.shield.fill")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.mint)
                        Text("拉取仓库与安装依赖时会自动使用当前账号的 Mihomo 代理隧道加速。")
                            .font(.caption2)
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("选择本地插件目录（包含 install.sh、tools/install-plugin.cjs 或 plugin.json）")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    HStack(spacing: 8) {
                        StudioTextInput(placeholder: "/path/to/my-antigravity-plugin", text: $localFolderPath, monospaced: true)
                        StudioSecondaryButton(title: "选择目录", systemImage: "folder", compact: true) {
                            chooseLocalDirectory()
                        }
                    }
                }
            }

            if let errorMsg {
                Text(errorMsg)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.coral)
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(
                    title: "开始安装",
                    systemImage: "arrow.down.circle.fill",
                    isDisabled: viewModel.pluginBusyId != nil
                ) {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 550)
        .background(StudioTheme.surface)
    }

    private func chooseLocalDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择本地 Antigravity 插件目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            localFolderPath = url.path
        }
    }

    private func submit() {
        errorMsg = nil
        if tab == .github {
            guard let normalized = AntigravityPluginService.normalizeGitHubRepoURL(repoInput) else {
                errorMsg = "请输入有效的 GitHub 仓库地址或 owner/repo"
                return
            }
            dismiss()
            Task {
                await viewModel.installPluginFromGitHub(repoURL: normalized)
            }
        } else {
            let trimmed = localFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, FileManager.default.fileExists(atPath: trimmed) else {
                errorMsg = "请选择存在的本地插件目录"
                return
            }
            let url = URL(fileURLWithPath: trimmed, isDirectory: true)
            dismiss()
            Task {
                await viewModel.installPluginFromLocalFolder(url)
            }
        }
    }
}

// MARK: - Uninstall Plugin Confirmation Sheet

struct UninstallPluginSheet: View {
    @Bindable var viewModel: AppViewModel
    let plugin: InstalledAntigravityPlugin
    @Environment(\.dismiss) private var dismiss

    @State private var purgeData: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "trash.fill",
                title: "卸载插件：\(plugin.displayName)",
                subtitle: "v\(plugin.version) · \(plugin.id)"
            ) { dismiss() }

            VStack(alignment: .leading, spacing: 8) {
                Text("将自动执行以下清理步骤：")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)

                VStack(alignment: .leading, spacing: 5) {
                    if plugin.hasUninstallScript {
                        Label("运行插件内置官方卸载脚本（uninstall.sh / remove.js / install-plugin.cjs）", systemImage: "checkmark.circle")
                    }
                    if !plugin.launchAgentPaths.isEmpty {
                        Label("停止并移除 \(plugin.launchAgentPaths.count) 个关联的 macOS 后台守护 LaunchAgent", systemImage: "checkmark.circle")
                    }
                    Label("删除 ~/.gemini/config/plugins/\(URL(fileURLWithPath: plugin.installPath).lastPathComponent)", systemImage: "checkmark.circle")
                    Label("从 ~/.gemini/config/config.json 移除该插件及 Sidecar 注册项（保留其他插件与账号设置）", systemImage: "checkmark.circle")
                }
                .font(.caption)
                .foregroundStyle(StudioTheme.inkPrimary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))

            Toggle("同时清理插件缓存与 Application Support 支持目录（如壁纸/统计缓存）", isOn: $purgeData)
                .font(.caption)
                .tint(StudioTheme.coral)

            Text("提示：卸载过程不会强杀正在运行的 Antigravity，卸载完成后手动重启 Antigravity 即可恢复默认界面。")
                .font(.caption2)
                .foregroundStyle(StudioTheme.inkMuted)

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    dismiss()
                    Task {
                        await viewModel.uninstallPlugin(plugin, purgeData: purgeData)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash.fill").font(.system(size: 11))
                        Text("确认卸载").font(.system(size: 12.5, weight: .bold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7.5)
                    .background(StudioTheme.coral, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .frame(width: 520)
        .background(StudioTheme.surface)
    }
}
