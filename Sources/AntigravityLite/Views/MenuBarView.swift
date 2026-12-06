import AntigravityCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Antigravity Lite", systemImage: "paperplane.circle.fill")
                    .font(.headline)
                Spacer()
                Button {
                    Task { await viewModel.refreshAllQuotas() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isRefreshingAll)
                .help("刷新全部配额")
            }

            Divider()

            if viewModel.accounts.isEmpty {
                Text("暂无账号，打开主窗口导入或登录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(viewModel.accounts) { account in
                            menuAccountRow(account)
                        }
                    }
                }
                .frame(maxHeight: 280)
            }

            Divider()

            HStack {
                Button("打开主窗口") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()

                Button("退出") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(width: 310)
    }

    private func menuAccountRow(_ account: AntigravityAccount) -> some View {
        let isCurrent = viewModel.isCurrent(account)
        return HStack(spacing: 8) {
            Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                .font(.caption)
                .foregroundStyle(isCurrent ? .green : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.email)
                    .font(.caption.weight(isCurrent ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let groups = account.quota?.groups, !groups.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(groups.prefix(2)) { g in
                            if let first = g.buckets.first {
                                Text("\(g.name) \(first.percentage)%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            Spacer()

            Button("切号") {
                Task {
                    await viewModel.performSwitch(
                        account: account,
                        client: viewModel.settings.defaultClient,
                        launchAfterSwitch: false
                    )
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(viewModel.isSwitching)

            Button("启动") {
                Task {
                    await viewModel.performSwitch(
                        account: account,
                        client: viewModel.settings.defaultClient,
                        launchAfterSwitch: true
                    )
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
            .disabled(viewModel.isSwitching)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(isCurrent ? Color.green.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
    }
}
