import AntigravityCore
import AppKit
import Darwin
import SwiftUI

@MainActor
final class AppLifecycleBridge {
    static let shared = AppLifecycleBridge()
    weak var viewModel: AppViewModel?

    func hideMainWindowsToMenuBar() {
        for window in NSApp.windows where window.canBecomeMain {
            window.orderOut(nil)
        }
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let main = NSApp.windows.first(where: { $0.canBecomeMain }) {
            main.makeKeyAndOrderFront(nil)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var sigtermSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)

        let silentStart = MainActor.assumeIsolated {
            AppLifecycleBridge.shared.viewModel?.settings.silentStartInMenuBar ?? false
        }
        if silentStart {
            // Let SwiftUI construct the scene first, then immediately tuck the main window into Menu Bar
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                AppLifecycleBridge.shared.hideMainWindowsToMenuBar()
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }

        // Ensure even SIGTERM (`killall`) cleanly tears down router listeners and all Mihomo child daemons
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                AppLifecycleBridge.shared.viewModel?.isQuittingForUpdate = true
            }
            LocalProxyRouter.shared.shutdownAll()
            MihomoRuntimeService.shared.shutdownAll()
            NSApp.terminate(nil)
        }
        source.resume()
        self.sigtermSource = source
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainActor.assumeIsolated {
                AppLifecycleBridge.shared.showMainWindow()
            }
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let needsConfirm = MainActor.assumeIsolated {
            AppLifecycleBridge.shared.viewModel?.shouldPromptQuitConfirmation ?? false
        }
        guard needsConfirm else { return .terminateNow }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Antigravity 正在使用本地代理隧道"
        alert.informativeText = "退出「哈基米账号管理助手」会立即关闭本地回环代理端口，导致正在运行的 Antigravity 断网。\n\n建议选择「隐藏到菜单栏」，让代理在后台静默保持运行。"
        alert.addButton(withTitle: "隐藏到菜单栏")
        alert.addButton(withTitle: "仍要退出")
        alert.addButton(withTitle: "取消")

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            MainActor.assumeIsolated {
                AppLifecycleBridge.shared.hideMainWindowsToMenuBar()
            }
            return .terminateCancel
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        LocalProxyRouter.shared.shutdownAll()
        MihomoRuntimeService.shared.shutdownAll()
    }
}

@main
struct AntigravityLiteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        Window("哈基米账号管理助手", id: "main") {
            MainView(viewModel: viewModel)
                .frame(minWidth: 1060, minHeight: 660)
                .preferredColorScheme(.dark)
                .background(WindowPerformanceConfigurator())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1160, height: 750)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("添加账号 (OAuth)...") {
                    viewModel.beginOAuth(reauthorizeAccount: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("刷新全部配额") {
                    Task { await viewModel.refreshAllQuotas() }
                }
                .keyboardShortcut("r", modifiers: .command)

                if viewModel.recommendedBestAccount != nil {
                    Button("一键切换满血账号") {
                        Task { await viewModel.switchToBestRecommendedAccount() }
                    }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
                }
            }
        }

        MenuBarExtra {
            MenuBarView(viewModel: viewModel)
                .preferredColorScheme(.dark)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "bolt.circle.fill")
                if let shortTitle = compactMenuBarLabel {
                    Text(shortTitle)
                }
            }
        }
        .menuBarExtraStyle(.window)
    }

    private var compactMenuBarLabel: String? {
        guard let current = viewModel.currentAccount else { return "哈基米" }
        if let note = current.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return note.count > 8 ? "\(note.prefix(7))…" : note
        }
        let prefix = current.email.split(separator: "@").first.map(String.init) ?? "哈基米"
        return prefix.count > 8 ? "\(prefix.prefix(7))…" : prefix
    }
}
