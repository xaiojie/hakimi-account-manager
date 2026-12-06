import AntigravityCore
import AppKit
import SwiftUI

/// Client Switch & Launch modal modeled cleanly after the user's preferred workflow:
/// Supports Antigravity Desktop and Antigravity CLI (`agy`) — explicitly excluding Antigravity IDE.
struct SwitchLaunchSheet: View {
    @Bindable var viewModel: AppViewModel
    let account: AntigravityAccount
    @Environment(\.dismiss) private var dismiss

    @State private var selectedClient: LaunchClient
    @State private var desktopPath: String
    @State private var cliPath: String
    @State private var cliWorkingDir: String
    @State private var selectedTerminal: TerminalApp
    @State private var pathStatusNote: String?

    init(viewModel: AppViewModel, account: AntigravityAccount) {
        self.viewModel = viewModel
        self.account = account
        _selectedClient = State(initialValue: viewModel.settings.defaultClient)
        _desktopPath = State(initialValue: viewModel.settings.desktopLaunchPath)
        _cliPath = State(initialValue: viewModel.settings.cliLaunchPath)
        _cliWorkingDir = State(initialValue: viewModel.settings.cliWorkingDirectory)
        _selectedTerminal = State(initialValue: viewModel.settings.defaultTerminal)
    }

    private var currentPathBinding: Binding<String> {
        selectedClient == .desktop ? $desktopPath : $cliPath
    }

    private var isPathConfigured: Bool {
        selectedClient == .desktop
            ? AntigravityLauncherService.isValidDesktopPath(desktopPath)
            : AntigravityLauncherService.isValidCLIPath(cliPath)
    }

    private var resolvedProxy: ResolvedProxy {
        ProxyResolver.resolve(account: account, settings: viewModel.settings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.blue.gradient)
                        .frame(width: 28, height: 28)
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text("选择客户端")
                    .font(.headline)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            // Target Account Banner
            HStack(spacing: 8) {
                Text("账号")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(account.email)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let tier = account.effectiveTier {
                    Text(tier)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.2), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.blue)
                }
                Spacer()
                Label(ProxyResolver.displayBadge(for: account, settings: viewModel.settings), systemImage: "network")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(CockpitTheme.surfaceTile.opacity(0.85), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(CockpitTheme.borderSubtle))

            // 2-Tab Client Switcher (Antigravity Desktop + Antigravity CLI, NO IDE)
            HStack(spacing: 6) {
                clientTabButton(client: .desktop, icon: "macwindow")
                clientTabButton(client: .cli, icon: "terminal")
            }
            .padding(4)
            .background(CockpitTheme.surfaceInput, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(CockpitTheme.borderSubtle))

            // Launch Path Section
            VStack(alignment: .leading, spacing: 8) {
                Text(selectedClient.pathFieldLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField(
                        selectedClient == .desktop
                            ? "/Applications/Antigravity.app/Contents/MacOS/Antigravity"
                            : "~/.local/bin/agy",
                        text: currentPathBinding
                    )
                    .textFieldStyle(.roundedBorder)

                    Button {
                        browseForExecutable()
                    } label: {
                        Label("选择", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        autoDetectCurrentPath()
                    } label: {
                        Label("自动检测", systemImage: "viewfinder")
                    }
                    .buttonStyle(.bordered)

                    Button("保存") {
                        savePathsToSettings()
                    }
                    .buttonStyle(.bordered)
                }

                HStack(spacing: 10) {
                    if isPathConfigured {
                        Label("已配置", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        Label("未检测到有效路径", systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if !currentPathBinding.wrappedValue.isEmpty {
                        Button("清除") {
                            currentPathBinding.wrappedValue = ""
                            savePathsToSettings(silent: true)
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.blue)
                    }

                    if let note = pathStatusNote {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }

            // Extra CLI options when Antigravity CLI (agy) is selected
            if selectedClient == .cli {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("启动终端")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $selectedTerminal) {
                                ForEach(TerminalApp.allCases) { term in
                                    Text(term.displayName).tag(term)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("工作目录（留空默认用户主目录）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 6) {
                                TextField("~", text: $cliWorkingDir)
                                    .textFieldStyle(.roundedBorder)
                                Button("目录") {
                                    browseWorkingDirectory()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }

                    HStack {
                        Button {
                            copyCLICommand()
                        } label: {
                            Label("复制带代理的 CLI 启动命令", systemImage: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                    }
                }
                .padding(10)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            // Bottom Actions: 取消 / 仅切号 / 切换并启动
            HStack {
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button {
                    savePathsToSettings(silent: true)
                    Task {
                        await viewModel.performSwitch(
                            account: account,
                            client: selectedClient,
                            launchAfterSwitch: false
                        )
                    }
                } label: {
                    Text("仅切号")
                        .frame(minWidth: 68)
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isSwitching)

                Button {
                    savePathsToSettings(silent: true)
                    Task {
                        await viewModel.performSwitch(
                            account: account,
                            client: selectedClient,
                            launchAfterSwitch: true
                        )
                    }
                } label: {
                    if viewModel.isSwitching {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("正在切换...")
                        }
                    } else {
                        Label("切换并启动", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isSwitching || !isPathConfigured)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 600)
        .background(CockpitTheme.surfacePanel)
    }

    private func clientTabButton(client: LaunchClient, icon: String) -> some View {
        let active = selectedClient == client
        return Button {
            selectedClient = client
            pathStatusNote = nil
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(client.title)
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                active ? Color.accentColor.opacity(0.18) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(active ? Color.accentColor.opacity(0.6) : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(active ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func autoDetectCurrentPath() {
        switch selectedClient {
        case .desktop:
            if let found = AntigravityLauncherService.detectDesktopPath() {
                desktopPath = found
                pathStatusNote = "已自动检测到桌面端"
            } else {
                pathStatusNote = "未在 /Applications 找到 Antigravity.app"
            }
        case .cli:
            if let found = AntigravityLauncherService.detectCLIPath() {
                cliPath = found
                pathStatusNote = "已自动检测到 agy"
            } else {
                pathStatusNote = "未在 ~/.local/bin 或 PATH 找到 agy"
            }
        }
    }

    private func browseForExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if selectedClient == .desktop {
            panel.title = "选择 Antigravity.app 或可执行文件"
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.treatsFilePackagesAsDirectories = false
        } else {
            panel.title = "选择 agy 可执行文件"
            panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin")
            panel.showsHiddenFiles = true
        }
        if panel.runModal() == .OK, let url = panel.url {
            if selectedClient == .desktop && url.pathExtension == "app" {
                let inner = url.appendingPathComponent("Contents/MacOS/Antigravity").path
                desktopPath = FileManager.default.isExecutableFile(atPath: inner) ? inner : url.path
            } else {
                currentPathBinding.wrappedValue = url.path
            }
            savePathsToSettings(silent: true)
        }
    }

    private func browseWorkingDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "选择 CLI 工作目录"
        if panel.runModal() == .OK, let url = panel.url {
            cliWorkingDir = url.path
            savePathsToSettings(silent: true)
        }
    }

    private func savePathsToSettings(silent: Bool = false) {
        var updated = viewModel.settings
        updated.desktopLaunchPath = desktopPath.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.cliLaunchPath = cliPath.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.cliWorkingDirectory = cliWorkingDir.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.defaultClient = selectedClient
        updated.defaultTerminal = selectedTerminal
        viewModel.updateSettings(updated)
        if !silent {
            pathStatusNote = "路径已保存"
        }
    }

    private func copyCLICommand() {
        Task {
            do {
                let liveProxy = try await viewModel.resolveLiveProxy(for: account)
                let cmd = try AntigravityLauncherService.buildCLILaunchCommand(
                    cliPath: cliPath,
                    workingDirectory: cliWorkingDir,
                    proxy: liveProxy
                )
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cmd, forType: .string)
                pathStatusNote = "已复制带代理的 CLI 启动命令"
            } catch {
                pathStatusNote = error.localizedDescription
            }
        }
    }
}
