import AntigravityCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 7) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(StudioTheme.solarGradient)
                            .frame(width: 20, height: 20)
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(.black.opacity(0.9))
                    }
                    Text("Antigravity Lite")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                }
                Spacer()
                StudioIconButton(
                    systemName: "arrow.clockwise",
                    tooltip: "刷新全部配额",
                    isLoading: viewModel.isRefreshingAll,
                    size: 24
                ) {
                    Task { await viewModel.refreshAllQuotas() }
                }
            }

            Divider().overlay(StudioTheme.hairline)

            if viewModel.accounts.isEmpty {
                Text("暂无账号，打开主窗口导入或登录。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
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

            Divider().overlay(StudioTheme.hairline)

            HStack {
                StudioPrimaryButton(title: "打开主窗口", compact: true) {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }

                Spacer()

                Button("退出") {
                    MihomoRuntimeService.shared.shutdownAll()
                    NSApp.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(StudioTheme.inkMuted)
            }
        }
        .padding(12)
        .frame(width: 324)
        .background(StudioTheme.surface)
    }

    private func menuAccountRow(_ account: AntigravityAccount) -> some View {
        let isCurrent = viewModel.isCurrent(account)
        return HStack(spacing: 8) {
            Circle()
                .fill(isCurrent ? StudioTheme.mint : StudioTheme.inkMuted.opacity(0.4))
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 2) {
                Text(account.email)
                    .font(.caption.weight(isCurrent ? .bold : .medium))
                    .foregroundStyle(StudioTheme.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let groups = account.quota?.groups, !groups.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(groups.prefix(2)) { g in
                            if let first = g.buckets.first {
                                Text("\(g.name) \(first.percentage)%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(StudioTheme.inkSecondary)
                            }
                        }
                    }
                }
            }

            Spacer()

            StudioSecondaryButton(title: "切号", isDisabled: viewModel.isSwitching, compact: true) {
                Task {
                    await viewModel.performSwitch(
                        account: account,
                        client: viewModel.settings.defaultClient,
                        launchAfterSwitch: false
                    )
                }
            }

            StudioPrimaryButton(title: "启动", isDisabled: viewModel.isSwitching, compact: true) {
                Task {
                    await viewModel.performSwitch(
                        account: account,
                        client: viewModel.settings.defaultClient,
                        launchAfterSwitch: true
                    )
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            isCurrent ? StudioTheme.mint.opacity(0.08) : StudioTheme.surfaceWell,
            in: RoundedRectangle(cornerRadius: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(isCurrent ? StudioTheme.mint.opacity(0.4) : StudioTheme.hairline, lineWidth: 1)
        )
    }
}
