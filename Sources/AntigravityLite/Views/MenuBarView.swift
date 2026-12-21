import AntigravityCore
import AppKit
import SwiftUI

struct MenuBarView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if let current = viewModel.currentAccount {
                activeAccountCard(current)
            }

            if let recommended = viewModel.recommendedBestAccount,
               viewModel.isCurrentAccountLowQuota || (recommended.minPercentage >= 80 && (viewModel.currentAccount?.quota?.lowestPercentage ?? 100) < recommended.minPercentage) {
                smartSwitchBanner(recommended)
            }

            accountListSection

            Divider().overlay(StudioTheme.hairline)

            footerSection
        }
        .padding(14)
        .frame(width: 372)
        .background(StudioTheme.canvas)
        .foregroundStyle(StudioTheme.inkPrimary)
    }

    // MARK: - Top Brand & Live Tunnel Strip

    private var headerSection: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioTheme.solarGradient)
                    .frame(width: 26, height: 26)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 12.5, weight: .black))
                    .foregroundStyle(.black.opacity(0.9))
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("哈基米账号管理助手")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                }

                if !viewModel.settings.proxyEnabled {
                    Text("代理已关闭（不走代理） · 共 \(viewModel.accounts.count) 个账号")
                        .font(.system(size: 10))
                        .foregroundStyle(StudioTheme.inkMuted)
                } else if let current = viewModel.currentAccount,
                   let stats = viewModel.activeRouteStats(for: current) {
                    let isBoundLive = viewModel.runningDesktopProxyStatus?.activePort == stats.port
                    HStack(spacing: 5) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(isBoundLive ? StudioTheme.mint : StudioTheme.amber)
                                .frame(width: 5.5, height: 5.5)
                            Text("127.0.0.1:\(String(stats.port))")
                            if stats.totalConnections > 0 {
                                Text("· \(stats.totalConnections) 连接")
                            }
                        }
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(isBoundLive ? StudioTheme.mint : StudioTheme.amber)

                        Button {
                            viewModel.copyProxyEnvCommand(for: current)
                        } label: {
                            HStack(spacing: 2.5) {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 8.5))
                                Text("复制代理")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.08), in: Capsule())
                            .foregroundStyle(StudioTheme.inkSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("复制 export http_proxy / https_proxy / all_proxy 到剪贴板")
                    }
                } else {
                    Text("代理待机 · 共 \(viewModel.accounts.count) 个账号")
                        .font(.system(size: 10))
                        .foregroundStyle(StudioTheme.inkMuted)
                }
            }

            Spacer()

            Button {
                viewModel.setProxyEnabled(!viewModel.settings.proxyEnabled)
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(viewModel.settings.proxyEnabled ? StudioTheme.mint : StudioTheme.inkMuted)
                        .frame(width: 5.5, height: 5.5)
                    Text(viewModel.settings.proxyEnabled ? "代理开" : "代理关")
                        .font(.system(size: 10, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    viewModel.settings.proxyEnabled ? StudioTheme.mint.opacity(0.15) : StudioTheme.surfaceElevated,
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(
                        viewModel.settings.proxyEnabled ? StudioTheme.mint.opacity(0.4) : StudioTheme.hairlineStrong,
                        lineWidth: 0.9
                    )
                )
                .foregroundStyle(viewModel.settings.proxyEnabled ? StudioTheme.mint : StudioTheme.inkSecondary)
            }
            .buttonStyle(.plain)
            .help("一键开关全局代理（关闭后启动不走代理）")

            StudioIconButton(
                systemName: "arrow.clockwise",
                tooltip: "刷新全部配额",
                isLoading: viewModel.isRefreshingAll,
                size: 28
            ) {
                Task { await viewModel.refreshAllQuotas() }
            }
        }
    }

    // MARK: - Active Account Hero Card

    private func activeAccountCard(_ account: AntigravityAccount) -> some View {
        let proxyBadge = ProxyResolver.displayBadge(for: account, settings: viewModel.settings)
        let quotaPills = extractQuotaPills(from: account)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AccountAvatarView(
                    email: account.email,
                    notes: account.notes,
                    image: viewModel.avatarImage(for: account),
                    size: 38,
                    cornerRadius: nil,
                    ringColor: StudioTheme.mint,
                    ringWidth: 1.8
                )

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 5) {
                        Text("当前账号")
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(StudioTheme.mint.opacity(0.18), in: Capsule())
                            .foregroundStyle(StudioTheme.mint)

                        if let tier = account.effectiveTier {
                            let tc = StudioTheme.tierColors(for: tier)
                            Text(tier)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(tc.bg, in: Capsule())
                                .foregroundStyle(tc.fg)
                        }

                        if let notes = account.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                            Text(notes)
                                .font(.system(size: 10.5))
                                .foregroundStyle(StudioTheme.inkSecondary)
                                .lineLimit(1)
                        }
                    }

                    Text(account.email)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Label(proxyBadge, systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 10))
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }

            // Quick utility pills: live 2FA copy & real exit IP check
            HStack(spacing: 6) {
                if let tfa = viewModel.twoFactorEntry(for: account) {
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        let totp = TwoFactorService.generateCode(for: tfa, at: context.date)
                        Button {
                            viewModel.copyTwoFactorCode(for: tfa)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "lock.shield.fill")
                                    .font(.system(size: 9))
                                Text(totp?.formatted ?? "2FA")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                if let remaining = totp?.remainingSeconds {
                                    Text("\(remaining)s")
                                        .font(.system(size: 9, design: .monospaced))
                                        .opacity(0.75)
                                }
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(StudioTheme.mint.opacity(0.15), in: Capsule())
                            .foregroundStyle(StudioTheme.mint)
                        }
                        .buttonStyle(.plain)
                        .help("点击一键复制当前账号 2FA 验证码")
                    }
                }

                let isCheckingExit = viewModel.checkingExitAccountIds.contains(account.id)
                let exitInfo = viewModel.exitInfoByAccountId[account.id]
                Button {
                    Task { await viewModel.checkExitIP(for: account) }
                } label: {
                    HStack(spacing: 4) {
                        if isCheckingExit {
                            ProgressView().controlSize(.mini).scaleEffect(0.7)
                            Text("验真中...")
                        } else if let exitInfo {
                            Text("\(exitInfo.flagEmoji) \(exitInfo.localizedCountryName) · \(exitInfo.latencyMs)ms")
                        } else {
                            Image(systemName: "globe.asia.australia")
                                .font(.system(size: 9))
                            Text("出口验真")
                        }
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        (exitInfo?.isRestrictedRegion == true ? StudioTheme.coral : StudioTheme.sky).opacity(0.15),
                        in: Capsule()
                    )
                    .foregroundStyle(exitInfo?.isRestrictedRegion == true ? StudioTheme.coral : StudioTheme.sky)
                }
                .buttonStyle(.plain)
                .disabled(isCheckingExit)
                .help(exitInfo?.detailTooltip ?? "检测当前隧道真实出口 IP、国家/地区与延迟")

                Spacer(minLength: 0)
            }

            if !quotaPills.isEmpty {
                HStack(spacing: 6) {
                    ForEach(quotaPills) { pill in
                        VStack(spacing: 2) {
                            Text("\(pill.percentage)%")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(StudioTheme.quotaColor(for: pill.percentage))
                            Text(pill.shortLabel)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .foregroundStyle(StudioTheme.inkMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(StudioTheme.hairline, lineWidth: 0.8)
                        )
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    Task {
                        await viewModel.performSwitch(
                            account: account,
                            client: .desktop,
                            launchAfterSwitch: true
                        )
                    }
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isSwitching {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5))
                        }
                        Text("启动 Antigravity")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(StudioTheme.solarGradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .foregroundStyle(.black.opacity(0.9))
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSwitching)

                Button {
                    Task {
                        await viewModel.performSwitch(
                            account: account,
                            client: .cli,
                            launchAfterSwitch: true
                        )
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10))
                        Text("打开 agy CLI")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(StudioTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(StudioTheme.hairlineStrong, lineWidth: 1)
                    )
                    .foregroundStyle(StudioTheme.inkPrimary)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isSwitching)
            }
        }
        .padding(11)
        .background(StudioTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [StudioTheme.solar.opacity(0.50), StudioTheme.mint.opacity(0.35), StudioTheme.hairline],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
    }

    private func smartSwitchBanner(_ candidate: RecommendedAccountCandidate) -> some View {
        Button {
            Task { await viewModel.switchToBestRecommendedAccount() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(StudioTheme.solar)
                VStack(alignment: .leading, spacing: 1) {
                    Text(viewModel.isCurrentAccountLowQuota ? "当前配额偏低 · 一键切满血号" : "推荐切至满血账号")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    Text(candidate.shortSummary)
                        .font(.system(size: 9.5))
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text("切换")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(StudioTheme.solarGradient, in: Capsule())
                    .foregroundStyle(.black.opacity(0.9))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(StudioTheme.solar.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(StudioTheme.solar.opacity(0.32), lineWidth: 0.9)
            )
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isSwitching)
    }

    // MARK: - Account List (Fixed Non-Collapsing Layout inside MenuBarExtra)

    private var accountListSection: some View {
        let orderedAccounts = viewModel.filteredAccounts

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("快速切换账号")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)
                Spacer()
                Text("\(orderedAccounts.count) 个账号")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(StudioTheme.inkMuted)
            }

            if orderedAccounts.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.plus")
                        .foregroundStyle(StudioTheme.inkMuted)
                    Text("暂无账号，请打开主窗口导入或 OAuth 登录")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(StudioTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.hairline))
            } else if orderedAccounts.count <= 5 {
                // Direct VStack avoids macOS MenuBarExtra(.window) collapsing ScrollView to 0 height
                VStack(spacing: 6) {
                    ForEach(orderedAccounts) { account in
                        menuBarAccountRow(account)
                    }
                }
            } else {
                // Explicit non-zero concrete height prevents MenuBarExtra ScrollView collapse
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 6) {
                        ForEach(orderedAccounts) { account in
                            menuBarAccountRow(account)
                        }
                    }
                    .padding(.trailing, 2)
                }
                .frame(height: 276)
            }
        }
    }

    private func menuBarAccountRow(_ account: AntigravityAccount) -> some View {
        let active = viewModel.isCurrent(account)
        let lowest = account.quota?.lowestPercentage

        return HStack(spacing: 9) {
            AccountAvatarView(
                email: account.email,
                notes: account.notes,
                image: viewModel.avatarImage(for: account),
                size: 30,
                cornerRadius: 8,
                ringColor: active ? StudioTheme.mint : nil,
                ringWidth: active ? 1.5 : 0.9
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(account.email)
                        .font(.system(size: 12, weight: active ? .bold : .medium))
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if active {
                        Circle()
                            .fill(StudioTheme.mint)
                            .frame(width: 5.5, height: 5.5)
                    }
                }

                HStack(spacing: 6) {
                    if let note = account.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                        Text(note)
                            .font(.system(size: 10))
                            .foregroundStyle(StudioTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    if let lowest {
                        Text("最低 \(lowest)%")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.quotaColor(for: lowest))
                    } else {
                        Text("暂无配额")
                            .font(.system(size: 10))
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                }
            }

            Spacer(minLength: 4)

            Button {
                Task {
                    await viewModel.performSwitch(
                        account: account,
                        client: viewModel.settings.defaultClient,
                        launchAfterSwitch: true
                    )
                }
            } label: {
                Text(active ? "启动" : "切号")
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background(
                        active ? AnyShapeStyle(StudioTheme.surfaceElevated) : AnyShapeStyle(StudioTheme.solarGradient),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(active ? StudioTheme.hairlineStrong : Color.clear, lineWidth: 1)
                    )
                    .foregroundStyle(active ? StudioTheme.inkPrimary : .black.opacity(0.9))
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isSwitching)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background(
            active ? StudioTheme.mint.opacity(0.08) : StudioTheme.surface,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(active ? StudioTheme.mint.opacity(0.45) : StudioTheme.hairline, lineWidth: 1)
        )
    }

    // MARK: - Footer

    private var footerSection: some View {
        HStack(spacing: 8) {
            Button {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11))
                    Text("打开主窗口")
                        .font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(StudioTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(StudioTheme.hairlineStrong, lineWidth: 1)
                )
                .foregroundStyle(StudioTheme.inkPrimary)
            }
            .buttonStyle(.plain)

            Spacer()

            Button("退出") {
                LocalProxyRouter.shared.shutdownAll()
                MihomoRuntimeService.shared.shutdownAll()
                NSApp.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(StudioTheme.inkSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
    }

    private func extractQuotaPills(from account: AntigravityAccount) -> [MenuBarQuotaPill] {
        guard let groups = account.quota?.groups else { return [] }
        var result: [MenuBarQuotaPill] = []
        for g in groups {
            let prefix = g.name.lowercased().contains("gemini")
                ? "Gem"
                : (g.name.lowercased().contains("claude") ? "Cld" : String(g.name.prefix(3)))
            for b in g.buckets {
                let win = b.window.lowercased().contains("5h")
                    ? "5h"
                    : (b.window.lowercased().contains("week") ? "W" : b.windowBadge)
                result.append(MenuBarQuotaPill(
                    id: "\(g.name)-\(b.id)",
                    shortLabel: "\(prefix)·\(win)",
                    percentage: b.percentage
                ))
            }
        }
        return Array(result.prefix(4))
    }
}

private struct MenuBarQuotaPill: Identifiable {
    let id: String
    let shortLabel: String
    let percentage: Int
}
