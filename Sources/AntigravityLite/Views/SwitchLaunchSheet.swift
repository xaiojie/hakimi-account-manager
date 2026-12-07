import AntigravityCore
import AppKit
import SwiftUI

/// Client Switch & Launch modal for Antigravity Desktop and Antigravity CLI (`agy`) — NO IDE.
/// 100% unified StudioTheme styling with visible inline error banner.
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
            StudioSheetHeader(
                icon: "bolt.fill",
                title: "切换与启动客户端",
                subtitle: "支持 Antigravity 桌面端与 CLI (agy)"
            ) { dismiss() }

            // Target Account Banner
            HStack(spacing: 10) {
                AccountAvatarView(
                    email: account.email,
                    notes: account.notes,
                    image: viewModel.avatarImage(for: account),
                    size: 28,
                    cornerRadius: 8
                )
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
            StudioSegmentBar(
                items: [
                    (.desktop, LaunchClient.desktop.title, "macwindow"),
                    (.cli, LaunchClient.cli.title, "terminal")
                ],
                selection: $selectedClient
            )

            // Launch Path Section
            VStack(alignment: .leading, spacing: 8) {
                Text(selectedClient.pathFieldLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)

                HStack(spacing: 8) {
                    StudioTextInput(
                        placeholder: selectedClient == .desktop
                            ? "/Applications/Antigravity.app/Contents/MacOS/Antigravity"
                            : "~/.local/bin/agy",
                        text: currentPathBinding,
                        monospaced: true
                    )

                    StudioSecondaryButton(title: "选择", systemImage: "folder", compact: true) {
                        browseForExecutable()
                    }
                    StudioSecondaryButton(title: "自动检测", systemImage: "viewfinder", compact: true) {
                        autoDetectCurrentPath()
                    }
                    StudioSecondaryButton(title: "保存", compact: true) {
                        savePathsToSettings()
                    }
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
                                StudioTextInput(placeholder: "~", text: $cliWorkingDir, monospaced: true)
                                StudioSecondaryButton(title: "目录", compact: true) {
                                    browseWorkingDirectory()
                                }
                            }
                        }
                    }

                    StudioSecondaryButton(title: "复制带代理的 CLI 启动命令", systemImage: "doc.on.doc", compact: true) {
                        copyCLICommand()
                    }
                }
                .padding(11)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))
            }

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

            HStack(spacing: 8) {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                StudioSecondaryButton(title: "仅切号", isDisabled: viewModel.isSwitching) {
                    savePathsToSettings(silent: true)
                    Task {
                        await viewModel.performSwitch(
                            account: account,
                            client: selectedClient,
                            launchAfterSwitch: false
                        )
                    }
                }

                StudioPrimaryButton(
                    title: viewModel.isSwitching ? "正在切号并启动..." : "切换并启动",
                    systemImage: "play.fill",
                    isLoading: viewModel.isSwitching,
                    isDisabled: !isPathConfigured
                ) {
                    savePathsToSettings(silent: true)
                    Task {
                        await viewModel.performSwitch(
                            account: account,
                            client: selectedClient,
                            launchAfterSwitch: true
                        )
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 610)
        .background(StudioTheme.surface)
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
