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
    @State private var autoRefreshMinutes: Int = 0
    @State private var backgroundImagePath: String = ""
    @State private var backgroundOpacity: Double = 0.28
    @State private var errorMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(CockpitTheme.accentBlue)
                Text("设置")
                    .font(.headline)
                Spacer()
            }

            Form {
                Section("客户端启动路径（仅 Antigravity 与 CLI，不含 IDE）") {
                    HStack {
                        TextField("Antigravity 路径", text: $desktopPath)
                        Button("检测") {
                            if let found = AntigravityLauncherService.detectDesktopPath() {
                                desktopPath = found
                            }
                        }
                    }
                    HStack {
                        TextField("agy CLI 路径", text: $cliPath)
                        Button("检测") {
                            if let found = AntigravityLauncherService.detectCLIPath() {
                                cliPath = found
                            }
                        }
                    }
                    TextField("CLI 默认工作目录（留空为 ~）", text: $cliWorkDir)

                    Picker("默认切号客户端", selection: $defaultClient) {
                        ForEach(LaunchClient.allCases) { client in
                            Text(client.title).tag(client)
                        }
                    }

                    Picker("CLI 默认启动终端", selection: $defaultTerminal) {
                        ForEach(TerminalApp.allCases) { term in
                            Text(term.displayName).tag(term)
                        }
                    }
                }

                Section("外观与背景壁纸（静态 GPU 缓存，不影响拖动流畅度）") {
                    HStack {
                        TextField("留空使用默认深海暗夜渐变", text: $backgroundImagePath)
                        Button("选择图片") {
                            chooseBackgroundImage()
                        }
                        if !backgroundImagePath.isEmpty {
                            Button("清除") {
                                backgroundImagePath = ""
                            }
                        }
                    }
                    if !backgroundImagePath.isEmpty {
                        HStack {
                            Text("壁纸亮度 (\(Int(backgroundOpacity * 100))%)")
                                .font(.caption)
                            Slider(value: $backgroundOpacity, in: 0.10...0.65, step: 0.05)
                        }
                    }
                }

                Section("网络与自动刷新") {
                    TextField("备用全局代理 URL（未选 Mihomo 全局节点时生效）", text: $globalProxyURL)
                    Picker("定时自动刷新配额", selection: $autoRefreshMinutes) {
                        Text("关闭").tag(0)
                        Text("每 10 分钟").tag(10)
                        Text("每 30 分钟").tag(30)
                        Text("每 60 分钟").tag(60)
                    }
                }

                Section("数据迁移（只读导入，不改动原 Cockpit Tools 数据）") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("导入 Antigravity 账号")
                                .font(.subheadline)
                            Text("从 ~/.antigravity_cockpit 导入账号、令牌与配额快照")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("导入账号") {
                            viewModel.importFromCockpitTools()
                        }
                        .disabled(!viewModel.hasCockpitImportAvailable)
                    }

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("导入 Mihomo 代理订阅")
                                .font(.subheadline)
                            Text("从 ~/.antigravity_cockpit 导入订阅源与节点配置")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("导入订阅") {
                            Task { await viewModel.importCockpitProxySources() }
                        }
                        .disabled(!viewModel.hasCockpitProxyImportAvailable || !viewModel.mihomoStatus.isInstalled)
                    }
                }
            }
            .formStyle(.grouped)

            if let errorMsg {
                Text(errorMsg)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存设置") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 580, height: 590)
        .background(CockpitTheme.surfacePanel)
        .onAppear {
            desktopPath = viewModel.settings.desktopLaunchPath
            cliPath = viewModel.settings.cliLaunchPath
            cliWorkDir = viewModel.settings.cliWorkingDirectory
            defaultClient = viewModel.settings.defaultClient
            defaultTerminal = viewModel.settings.defaultTerminal
            globalProxyURL = viewModel.settings.globalProxyURL
            autoRefreshMinutes = viewModel.settings.autoRefreshMinutes
            backgroundImagePath = viewModel.settings.backgroundImagePath
            backgroundOpacity = viewModel.settings.backgroundOpacity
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
        }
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
        updated.autoRefreshMinutes = autoRefreshMinutes
        updated.backgroundImagePath = backgroundImagePath.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.backgroundOpacity = backgroundOpacity
        viewModel.updateSettings(updated)
        viewModel.showToast("设置已保存")
        dismiss()
    }
}
