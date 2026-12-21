import AntigravityCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsSheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var desktopPath: String = ""
    @State private var cliPath: String = ""
    @State private var cliWorkDir: String = ""
    @State private var defaultClient: LaunchClient = .desktop
    @State private var defaultTerminal: TerminalApp = .terminal
    @State private var globalProxyURL: String = ""
    @State private var proxyEnabled: Bool = true
    @State private var autoRefreshMinutes: Int = 0
    @State private var silentStartInMenuBar: Bool = false
    @State private var confirmQuitWhenProxyActive: Bool = true
    @State private var lowQuotaNotificationEnabled: Bool = true
    @State private var lowQuotaThresholdPercent: Int = 10
    @State private var backgroundImagePath: String = ""
    @State private var backgroundOpacity: Double = 0.42
    @State private var cardOpacity: Double = 0.86
    @State private var initialBgPath: String = ""
    @State private var initialBgOpacity: Double = 0.42
    @State private var initialCardOpacity: Double = 0.86
    @State private var errorMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "gearshape.fill",
                title: "应用设置",
                subtitle: "客户端路径、外观壁纸、网络与数据迁移"
            ) { cancelAndDismiss() }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Section 1: Launch Paths & Client Versions
                    settingsCard(title: "客户端启动路径与版本状态（仅 Antigravity 与 CLI，不含 IDE）") {
                        VStack(alignment: .leading, spacing: 10) {
                            let versions = viewModel.clientVersions
                            HStack(spacing: 8) {
                                versionChip(
                                    label: "桌面版",
                                    version: versions.desktopVersion,
                                    installed: versions.desktopInstalled,
                                    ok: versions.desktopInstalled
                                )
                                versionChip(
                                    label: "agy CLI",
                                    version: versions.cliVersion,
                                    installed: versions.cliInstalled,
                                    ok: !versions.cliNeedsUpgrade
                                )
                                Spacer()
                                StudioSecondaryButton(
                                    title: viewModel.isCheckingClientVersions ? "检测中..." : "检测版本",
                                    systemImage: "arrow.clockwise",
                                    isDisabled: viewModel.isCheckingClientVersions,
                                    compact: true
                                ) {
                                    Task { await viewModel.refreshClientVersions() }
                                }
                            }

                            if versions.cliNeedsUpgrade {
                                HStack(spacing: 10) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(StudioTheme.amber)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(versions.cliInstalled ? "agy CLI 版本过低，可能无法使用最新统一授权" : "尚未检测到 agy CLI")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(StudioTheme.amber)
                                        Text("推荐使用 agy ≥ v\(ClientVersionStatus.minimumUnifiedCLIVersion) 以支持官方统一 OAuth 与独立多开。")
                                            .font(.caption2)
                                            .foregroundStyle(StudioTheme.inkSecondary)
                                    }
                                    Spacer()
                                    StudioPrimaryButton(
                                        title: versions.cliInstalled ? "一键升级 agy" : "一键安装 agy",
                                        systemImage: "arrow.up.circle.fill",
                                        compact: true
                                    ) {
                                        Task { await viewModel.launchCLIUpdate() }
                                    }
                                }
                                .padding(9)
                                .background(StudioTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudioTheme.amber.opacity(0.38)))
                            }

                            labeledRow("Antigravity 路径") {
                                HStack(spacing: 8) {
                                    StudioTextInput(placeholder: "/Applications/Antigravity.app/Contents/MacOS/Antigravity", text: $desktopPath, monospaced: true)
                                    StudioSecondaryButton(title: "检测", compact: true) {
                                        if let found = AntigravityLauncherService.detectDesktopPath() {
                                            desktopPath = found
                                        }
                                    }
                                }
                            }
                            labeledRow("agy CLI 路径") {
                                HStack(spacing: 8) {
                                    StudioTextInput(placeholder: "~/.local/bin/agy", text: $cliPath, monospaced: true)
                                    StudioSecondaryButton(title: "检测", compact: true) {
                                        if let found = AntigravityLauncherService.detectCLIPath() {
                                            cliPath = found
                                        }
                                    }
                                }
                            }
                            labeledRow("CLI 默认目录") {
                                StudioTextInput(placeholder: "留空默认用户主目录 ~", text: $cliWorkDir, monospaced: true)
                            }
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("默认切号客户端")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                    Picker("", selection: $defaultClient) {
                                        ForEach(LaunchClient.allCases) { client in
                                            Text(client.title).tag(client)
                                        }
                                    }
                                    .labelsHidden()
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("CLI 默认启动终端")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                    Picker("", selection: $defaultTerminal) {
                                        ForEach(TerminalApp.allCases) { term in
                                            Text(term.displayName).tag(term)
                                        }
                                    }
                                    .labelsHidden()
                                }
                            }
                        }
                    }

                    // Section 2: Appearance
                    settingsCard(title: "外观壁纸与透明度（静态 GPU 缓存，零拖动卡顿）") {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                StudioTextInput(
                                    placeholder: backgroundImagePath == "none" ? "纯色暗黑背景（无壁纸）" : "留空使用内置默认壁纸",
                                    text: Binding(
                                        get: { backgroundImagePath == "none" ? "" : backgroundImagePath },
                                        set: { backgroundImagePath = $0 }
                                    ),
                                    monospaced: true
                                )
                                StudioSecondaryButton(title: "选择图片", compact: true) {
                                    chooseBackgroundImage()
                                }
                                if backgroundImagePath != "" {
                                    StudioSecondaryButton(title: "默认壁纸", compact: true) {
                                        backgroundImagePath = ""
                                        viewModel.settings.backgroundImagePath = ""
                                    }
                                }
                                if backgroundImagePath != "none" {
                                    StudioSecondaryButton(title: "纯黑", compact: true) {
                                        backgroundImagePath = "none"
                                        viewModel.settings.backgroundImagePath = "none"
                                    }
                                }
                            }

                            if backgroundImagePath != "none" {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("背景壁纸不透明度")
                                            .font(.caption)
                                            .foregroundStyle(StudioTheme.inkSecondary)
                                        Spacer()
                                        Text("\(Int(round(backgroundOpacity * 100)))%")
                                            .font(.caption.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(StudioTheme.amber)
                                    }
                                    Slider(value: $backgroundOpacity, in: 0.05...1.00, step: 0.01)
                                        .tint(StudioTheme.solar)
                                        .onChange(of: backgroundOpacity) { _, newValue in
                                            viewModel.settings.backgroundOpacity = newValue
                                        }
                                }
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("卡片与顶栏不透明度")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                    Spacer()
                                    Text("\(Int(round(cardOpacity * 100)))%")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(StudioTheme.mint)
                                }
                                Slider(value: $cardOpacity, in: 0.25...1.00, step: 0.01)
                                    .tint(StudioTheme.mint)
                                    .onChange(of: cardOpacity) { _, newValue in
                                        viewModel.settings.cardOpacity = newValue
                                    }
                            }

                            HStack {
                                Text("也可随时点击主窗口右上角「外观滑块」图标实时微调透明度")
                                    .font(.caption2)
                                    .foregroundStyle(StudioTheme.inkMuted)
                                Spacer()
                                StudioSecondaryButton(title: "同步 Google 头像", systemImage: "person.crop.circle.badge.checkmark", compact: true) {
                                    Task {
                                        await viewModel.syncMissingAvatars(force: true)
                                        viewModel.showToast("已完成 Google 账号头像同步")
                                    }
                                }
                            }
                        }
                    }

                    // Section 3: Background Persistence, Quit Guard & Quota Alerts
                    settingsCard(title: "常驻后台、防误退与配额通知") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("开机自动启动")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                    Text(viewModel.loginItemState.statusDescription)
                                        .font(.caption2)
                                        .foregroundStyle(StudioTheme.inkMuted)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { viewModel.settings.launchAtLogin },
                                    set: { viewModel.setLaunchAtLogin($0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            }

                            Divider().overlay(StudioTheme.hairline)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("启动时静默收起到菜单栏")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                    Text("开机自启后后台自动拉起本地代理，不弹主窗口打扰")
                                        .font(.caption2)
                                        .foregroundStyle(StudioTheme.inkMuted)
                                }
                                Spacer()
                                Toggle("", isOn: $silentStartInMenuBar)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }

                            Divider().overlay(StudioTheme.hairline)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("代理活跃时退出前提醒（防误退断网）")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                    Text("Antigravity 正在使用本地代理时，按 ⌘Q 将提示隐藏到菜单栏")
                                        .font(.caption2)
                                        .foregroundStyle(StudioTheme.inkMuted)
                                }
                                Spacer()
                                Toggle("", isOn: $confirmQuitWhenProxyActive)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }

                            Divider().overlay(StudioTheme.hairline)

                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("低配额预警与重置满血通知")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                    Text("配额低于阈值或重新恢复 100% 时推送 macOS 系统通知")
                                        .font(.caption2)
                                        .foregroundStyle(StudioTheme.inkMuted)
                                }
                                Spacer()
                                if lowQuotaNotificationEnabled {
                                    Picker("", selection: $lowQuotaThresholdPercent) {
                                        Text("≤ 5%").tag(5)
                                        Text("≤ 10%").tag(10)
                                        Text("≤ 20%").tag(20)
                                    }
                                    .labelsHidden()
                                    .frame(width: 82)
                                }
                                Toggle("", isOn: $lowQuotaNotificationEnabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                        }
                    }

                    // Section 4: Network & Refresh
                    settingsCard(title: "网络与自动刷新") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("启用全局代理")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                    Text("关闭后，启动 Antigravity / agy CLI 及刷新额度均不走代理（不注入代理参数与环境变量）")
                                        .font(.caption2)
                                        .foregroundStyle(StudioTheme.inkMuted)
                                }
                                Spacer()
                                Toggle("", isOn: $proxyEnabled)
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                            }
                            Divider().overlay(StudioTheme.hairline)
                            labeledRow("备用全局代理 URL") {
                                StudioTextInput(placeholder: "未选 Mihomo 全局节点时生效，如 http://127.0.0.1:7890", text: $globalProxyURL, monospaced: true)
                            }
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("后台静默自动刷新额度")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                    Text("推荐每 15 分钟自动刷新，兼顾及时预警与避免频繁请求风控")
                                        .font(.caption2)
                                        .foregroundStyle(StudioTheme.inkMuted)
                                }
                                Spacer()
                                Picker("", selection: $autoRefreshMinutes) {
                                    Text("关闭").tag(0)
                                    Text("每 5 分钟").tag(5)
                                    Text("每 10 分钟").tag(10)
                                    Text("每 15 分钟（推荐）").tag(15)
                                    Text("每 30 分钟").tag(30)
                                    Text("每 60 分钟").tag(60)
                                }
                                .labelsHidden()
                                .frame(width: 155)
                            }
                        }
                    }

                    // Section 4: Migration
                    settingsCard(title: "从 Cockpit Tools 只读迁移（不修改原数据）") {
                        VStack(spacing: 10) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("导入 Antigravity 账号")
                                        .font(.subheadline.weight(.medium))
                                    Text("从 ~/.antigravity_cockpit 导入账号、令牌与配额快照")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                }
                                Spacer()
                                StudioSecondaryButton(title: "导入账号", isDisabled: !viewModel.hasCockpitImportAvailable, compact: true) {
                                    viewModel.importFromCockpitTools()
                                }
                            }
                            Divider().overlay(StudioTheme.hairline)
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("导入代理订阅源")
                                        .font(.subheadline.weight(.medium))
                                    Text("从 ~/.antigravity_cockpit 导入订阅源与节点列表")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                }
                                Spacer()
                                StudioSecondaryButton(
                                    title: "导入订阅",
                                    isDisabled: !viewModel.hasCockpitProxyImportAvailable || !viewModel.mihomoStatus.isInstalled,
                                    compact: true
                                ) {
                                    Task { await viewModel.importCockpitProxySources() }
                                }
                            }
                        }
                    }

                    // Section 5: Software Version & In-App Update
                    settingsCard(title: "软件版本与在线更新") {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 7) {
                                    Text("哈基米账号管理助手")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                    Text("v\(viewModel.currentAppVersion)")
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Color.white.opacity(0.10), in: Capsule())
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                }
                                if let update = viewModel.availableUpdate {
                                    Text("发现新版本 \(update.tagName)（\(update.formattedSize)），支持应用内一键校验更新")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.mint)
                                } else {
                                    Text("自动经由本地 Mihomo 代理检测 GitHub Releases 新版本并原地更新")
                                        .font(.caption)
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                }
                            }

                            Spacer()

                            if let url = URL(string: AppUpdateService.releasesPageURL) {
                                StudioIconButton(systemName: "arrow.up.right.square", tooltip: "打开 GitHub Releases 页面", size: 28) {
                                    NSWorkspace.shared.open(url)
                                }
                            }

                            if let update = viewModel.availableUpdate {
                                StudioPrimaryButton(title: "升级 v\(update.version)", systemImage: "arrow.down.circle.fill", compact: true) {
                                    dismiss()
                                    viewModel.showUpdateSheet = true
                                }
                            } else {
                                StudioSecondaryButton(
                                    title: viewModel.isCheckingUpdate ? "检查中..." : "检查更新",
                                    systemImage: "arrow.clockwise",
                                    isDisabled: viewModel.isCheckingUpdate,
                                    compact: true
                                ) {
                                    Task { await viewModel.checkForUpdates(silent: false) }
                                }
                            }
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
                StudioSecondaryButton(title: "取消") { cancelAndDismiss() }
                    .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(title: "保存设置", systemImage: "checkmark") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 580, height: 640)
        .background(StudioTheme.surface)
        .onAppear {
            desktopPath = viewModel.settings.desktopLaunchPath
            cliPath = viewModel.settings.cliLaunchPath
            cliWorkDir = viewModel.settings.cliWorkingDirectory
            defaultClient = viewModel.settings.defaultClient
            defaultTerminal = viewModel.settings.defaultTerminal
            globalProxyURL = viewModel.settings.globalProxyURL
            proxyEnabled = viewModel.settings.proxyEnabled
            autoRefreshMinutes = viewModel.settings.autoRefreshMinutes
            silentStartInMenuBar = viewModel.settings.silentStartInMenuBar
            confirmQuitWhenProxyActive = viewModel.settings.confirmQuitWhenProxyActive
            lowQuotaNotificationEnabled = viewModel.settings.lowQuotaNotificationEnabled
            lowQuotaThresholdPercent = viewModel.settings.lowQuotaThresholdPercent
            backgroundImagePath = viewModel.settings.backgroundImagePath
            backgroundOpacity = viewModel.settings.backgroundOpacity
            cardOpacity = viewModel.settings.cardOpacity
            initialBgPath = viewModel.settings.backgroundImagePath
            initialBgOpacity = viewModel.settings.backgroundOpacity
            initialCardOpacity = viewModel.settings.cardOpacity
            viewModel.refreshLoginItemState()
            Task { await viewModel.refreshClientVersions() }
        }
    }

    private func versionChip(label: String, version: String?, installed: Bool, ok: Bool) -> some View {
        let tint = ok ? StudioTheme.mint : (installed ? StudioTheme.amber : StudioTheme.coral)
        let text = version.map { "\(label) v\($0)" } ?? (installed ? "\(label) 已安装" : "\(label) 未安装")
        return HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(tint.opacity(0.14), in: Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.38), lineWidth: 1))
        .foregroundStyle(tint)
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(StudioTheme.amber)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(StudioTheme.hairline))
    }

    private func labeledRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(StudioTheme.inkSecondary)
            content()
        }
    }

    private func chooseBackgroundImage() {
        let panel = NSOpenPanel()
        panel.title = "选择背景壁纸图片"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        if panel.runModal() == .OK, let url = panel.url {
            backgroundImagePath = url.path
            viewModel.settings.backgroundImagePath = url.path
        }
    }

    private func cancelAndDismiss() {
        viewModel.settings.backgroundImagePath = initialBgPath
        viewModel.settings.backgroundOpacity = initialBgOpacity
        viewModel.settings.cardOpacity = initialCardOpacity
        dismiss()
    }

    private func save() {
        let trimmedProxy = globalProxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedProxy.isEmpty && ProxyResolver.normalizeProxyURL(trimmedProxy) == nil {
            errorMsg = "全局代理格式无效，请使用 http://、https:// 或 socks5://"
            return
        }
        errorMsg = nil
        var updated = viewModel.settings
        updated.desktopLaunchPath = desktopPath.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.cliLaunchPath = cliPath.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.cliWorkingDirectory = cliWorkDir.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.defaultClient = defaultClient
        updated.defaultTerminal = defaultTerminal
        updated.globalProxyURL = trimmedProxy.isEmpty ? "" : (ProxyResolver.normalizeProxyURL(trimmedProxy) ?? trimmedProxy)
        updated.proxyEnabled = proxyEnabled
        updated.autoRefreshMinutes = autoRefreshMinutes
        updated.silentStartInMenuBar = silentStartInMenuBar
        updated.confirmQuitWhenProxyActive = confirmQuitWhenProxyActive
        updated.lowQuotaNotificationEnabled = lowQuotaNotificationEnabled
        updated.lowQuotaThresholdPercent = lowQuotaThresholdPercent
        updated.backgroundImagePath = backgroundImagePath.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.backgroundOpacity = backgroundOpacity
        updated.cardOpacity = cardOpacity
        viewModel.updateSettings(updated)
        viewModel.showToast("设置已保存")
        dismiss()
    }
}
