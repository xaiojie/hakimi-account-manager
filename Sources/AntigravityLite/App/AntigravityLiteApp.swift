import AntigravityCore
import AppKit
import Darwin
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var sigtermSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)

        // Ensure even SIGTERM (`killall`) cleanly tears down router listeners and all Mihomo child daemons
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler {
            LocalProxyRouter.shared.shutdownAll()
            MihomoRuntimeService.shared.shutdownAll()
            NSApp.terminate(nil)
        }
        source.resume()
        self.sigtermSource = source
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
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
        Window("Antigravity Lite", id: "main") {
            MainView(viewModel: viewModel)
                .frame(minWidth: 980, minHeight: 660)
                .preferredColorScheme(.dark)
                .background(WindowPerformanceConfigurator())
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 740)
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
        guard let current = viewModel.currentAccount else { return "AGY" }
        if let note = current.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return note.count > 8 ? "\(note.prefix(7))…" : note
        }
        let prefix = current.email.split(separator: "@").first.map(String.init) ?? "AGY"
        return prefix.count > 8 ? "\(prefix.prefix(7))…" : prefix
    }
}
