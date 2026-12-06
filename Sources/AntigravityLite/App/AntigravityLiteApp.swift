import AntigravityCore
import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MihomoRuntimeService.shared.shutdownAll()
    }
}

@main
struct AntigravityLiteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var viewModel = AppViewModel()

    var body: some Scene {
        Window("Antigravity Lite", id: "main") {
            MainView(viewModel: viewModel)
                .frame(minWidth: 980, minHeight: 660)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1140, height: 760)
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
            }
        }

        MenuBarExtra {
            MenuBarView(viewModel: viewModel)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "paperplane.circle.fill")
                if let current = viewModel.currentAccount {
                    Text(current.email.split(separator: "@").first.map(String.init) ?? "AGY")
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
