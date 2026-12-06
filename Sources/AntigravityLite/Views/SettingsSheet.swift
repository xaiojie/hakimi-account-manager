import AntigravityCore
import AppKit
import SwiftUI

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
    @State private var errorMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .foregroundStyle(.blue)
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

                Section("网络与自动刷新") {
                    TextField("全局代理（如 http://127.0.0.1:7890）", text: $globalProxyURL)
                    Picker("定时自动刷新配额", selection: $autoRefreshMinutes) {
                        Text("关闭").tag(0)
                        Text("每 10 分钟").tag(10)
                        Text("每 30 分钟").tag(30)
                        Text("每 60 分钟").tag(60)
                    }
                }

                Section("数据迁移") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("从 Cockpit Tools 只读导入")
                                .font(.subheadline)
                            Text("读取 ~/.antigravity_cockpit 中现有的 Antigravity 账号与令牌，不会修改原数据。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("立即导入") {
                            viewModel.importFromCockpitTools()
                        }
                        .disabled(!viewModel.hasCockpitImportAvailable)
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
        .frame(width: 560, height: 500)
        .onAppear {
            desktopPath = viewModel.settings.desktopLaunchPath
            cliPath = viewModel.settings.cliLaunchPath
            cliWorkDir = viewModel.settings.cliWorkingDirectory
            defaultClient = viewModel.settings.defaultClient
            defaultTerminal = viewModel.settings.defaultTerminal
            globalProxyURL = viewModel.settings.globalProxyURL
            autoRefreshMinutes = viewModel.settings.autoRefreshMinutes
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
        viewModel.updateSettings(updated)
        viewModel.showToast("设置已保存")
        dismiss()
    }
}
