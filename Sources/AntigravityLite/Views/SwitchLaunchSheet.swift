import AntigravityCore
import AppKit
import SwiftUI

/// Client Switch & Launch modal for Antigravity Desktop and Antigravity CLI (`agy`) — NO IDE.
/// Displays any switch/launch error directly inline inside the sheet so failures are never hidden.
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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(StudioTheme.solarGradient)
                        .frame(width: 28, height: 28)
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .black))
                        .foregroundStyle(.black.opacity(0.9))
                }
                Text("切换与启动客户端")
                    .font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudioTheme.inkMuted)
                }
                .buttonStyle(.plain)
            }

            // Target Account Banner
            HStack(spacing: 8) {
                Text("目标账号")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkMuted)
                Text(account.email)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let tier = account.effectiveTier {
                    let tc = StudioTheme.tierColors(for: tier)
                    Text(tier)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tc.bg, in: Capsule())
                        .foregroundStyle(tc.fg)
                }
                Spacer()
                Label(ProxyResolver.displayBadge(for: account, settings: viewModel.settings), systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.mint)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))

            // 2-Tab Client Switcher (Antigravity Desktop + Antigravity CLI, NO IDE)
            HStack(spacing: 6) {
                clientTabButton(client: .desktop, icon: "macwindow")
                clientTabButton(client: .cli, icon: "terminal")
            }
            .padding(4)
            .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.hairline))

            // Launch Path Section
            VStack(alignment: .leading, spacing: 8) {
                Text(selectedClient.pathFieldLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)

                HStack(spacing: 8) {
                    TextField(
                        selectedClient == .desktop
                            ? "/Applications/Antigravity.app/Contents/MacOS/Antigravity"
                            : "~/.local/bin/agy",
                        text: currentPathBinding
                    )
                    .textFieldStyle(.roundedBorder)

                    Button { browseForExecutable() } label: {
                        Label("选择", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)

                    Button { autoDetectCurrentPath() } label: {
                        Label("自动检测", systemImage: "viewfinder")
                    }
                    .buttonStyle(.bordered)

                    Button("保存") { savePathsToSettings() }
                        .buttonStyle(.bordered)
                }

                HStack(spacing: 10) {
                    if isPathConfigured {
                        Label("路径有效", systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.mint)
                    } else {
                        Label("未检测到有效路径", systemImage: "exclamationmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.amber)
                    }

                    if !currentPathBinding.wrappedValue.isEmpty {
                        Button("清除") {
                            currentPathBinding.wrappedValue = ""
                            savePathsToSettings(silent: true)
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.solar)
                    }

                    if let note = pathStatusNote {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                    }
                    Spacer()
                }
            }

            // Extra CLI options
            if selectedClient == .cli {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("启动终端")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            Picker("", selection: $selectedTerminal) {
                                ForEach(TerminalApp.allCases) { term in
                                    Text(term.displayName).tag(term)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("工作目录（留空默认 ~）")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            HStack(spacing: 6) {
                                TextField("~", text: $cliWorkingDir)
                                    .textFieldStyle(.roundedBorder)
                                Button("目录") { browseWorkingDirectory() }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }

                    Button { copyCLICommand() } label: {
                        Label("复制带代理的 CLI 启动命令", systemImage: "doc.on.doc")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(10)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8))
            }

            // Inline Error Banner (never hidden behind sheet!)
            if let err = viewModel.switchError, !err.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StudioTheme.coral)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.coral)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.coral.opacity(0.35)))
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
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
                    HStack(spacing: 6) {
                        if viewModel.isSwitching {
                            ProgressView().controlSize(.small)
                            Text("正在切号并启动...")
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 11))
                            Text("切换并启动").fontWeight(.bold)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6.5)
                    .background(
                        isPathConfigured ? AnyShapeStyle(StudioTheme.solarGradient) : AnyShapeStyle(StudioTheme.surfaceHover),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .foregroundStyle(isPathConfigured ? .black.opacity(0.9) : StudioTheme.inkMuted)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSwitching || !isPathConfigured)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 600)
        .background(StudioTheme.surface)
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
                    .font(.system(size: 13, weight: active ? .bold : .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                active ? AnyShapeStyle(StudioTheme.solarGradient) : AnyShapeStyle(Color.clear),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .foregroundStyle(active ? .black.opacity(0.9) : StudioTheme.inkSecondary)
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
        if !silent { pathStatusNote = "路径已保存" }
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
