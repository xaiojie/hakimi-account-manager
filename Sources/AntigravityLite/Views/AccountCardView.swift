import AntigravityCore
import SwiftUI

/// Original "Obsidian Studio" Account View:
/// - Default (`compact: true`): Crisp Horizontal Telemetry Row — all 5 accounts visible at once with
///   color-coded monogram avatar, 4 inline radial micro-rings, Mihomo node pill, and direct Switch/Launch button.
/// - Alternate (`compact: false`): Spacious 2-Column Studio Ring Card with radial gauges and clean footer.
struct AccountCardView: View {
    let account: AntigravityAccount
    let isCurrent: Bool
    let isSelected: Bool
    let isRefreshing: Bool
    let proxyBadge: String
    let hasCustomProxy: Bool
    let compact: Bool

    let onToggleSelect: () -> Void
    let onSwitch: () -> Void
    let onRefresh: () -> Void
    let onReauth: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var confirmDelete = false
    @State private var isHovered = false

    private var ringItems: [AccountRingItem] {
        guard let groups = account.quota?.groups else { return [] }
        var items: [AccountRingItem] = []
        for group in groups {
            let gShort = group.name.lowercased().contains("gemini")
                ? "Gem"
                : (group.name.lowercased().contains("claude") ? "Cld" : String(group.name.prefix(3)))
            let gFull = group.name.lowercased().contains("gemini")
                ? "Gemini"
                : (group.name.lowercased().contains("claude") ? "Claude" : group.name)
            for bucket in group.buckets {
                let wShort = bucket.window.lowercased().contains("5h") ? "5h" : (bucket.window.lowercased().contains("week") ? "W" : bucket.windowBadge)
                let wFull = bucket.window.lowercased().contains("5h") ? "5h" : (bucket.window.lowercased().contains("week") ? "周" : bucket.windowBadge)
                items.append(AccountRingItem(
                    id: "\(group.name)-\(bucket.id)",
                    shortLabel: "\(gShort)·\(wShort)",
                    fullLabel: "\(gFull) \(wFull)",
                    percentage: bucket.percentage,
                    countdown: ISO8601DateParser.formatCountdown(to: bucket.resetDate)
                ))
            }
        }
        return Array(items.prefix(4))
    }

    var body: some View {
        Group {
            if compact {
                telemetryRow
            } else {
                studioRingCard
            }
        }
        .onHover { isHovered = $0 }
        .confirmationDialog("确定删除该账号？", isPresented: $confirmDelete) {
            Button("删除 \(account.email)", role: .destructive) { onDelete() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅从 Antigravity Lite 本地列表中移除，不会影响 Cockpit Tools 数据或 Google 账号本身。")
        }
    }

    // MARK: - Default Mode: High-Density Editorial Telemetry Row

    private var telemetryRow: some View {
        let avatarTint = StudioTheme.avatarColor(for: account.email)

        return HStack(spacing: 14) {
            // Checkbox
            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected ? StudioTheme.solar : StudioTheme.inkMuted)
            }
            .buttonStyle(.plain)

            // Color-coded Avatar Monogram
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(avatarTint.opacity(0.18))
                    .frame(width: 34, height: 34)
                Text(StudioTheme.monogram(for: account.email, notes: account.notes))
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(avatarTint)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isCurrent ? StudioTheme.mint : avatarTint.opacity(0.35), lineWidth: isCurrent ? 1.5 : 1)
            )

            // Email + Notes + Tier + Error
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(account.email)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if isCurrent {
                        Text("当前")
                            .font(.system(size: 9.5, weight: .black))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(StudioTheme.mint, in: Capsule())
                            .foregroundStyle(.black.opacity(0.88))
                    }

                    if let tier = account.effectiveTier {
                        let tc = StudioTheme.tierColors(for: tier)
                        Text(tier)
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(tc.bg, in: Capsule())
                            .foregroundStyle(tc.fg)
                    }

                    if account.disabled {
                        Text("需重授权")
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(StudioTheme.coral.opacity(0.22), in: Capsule())
                            .foregroundStyle(StudioTheme.coral)
                    }
                }

                HStack(spacing: 8) {
                    if let notes = account.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                        Text(notes)
                            .font(.system(size: 11.5))
                            .foregroundStyle(StudioTheme.inkSecondary)
                            .lineLimit(1)
                    }

                    Button(action: onEdit) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(hasCustomProxy ? StudioTheme.mint : StudioTheme.inkMuted)
                                .frame(width: 5, height: 5)
                            Text(shortProxyLabel)
                                .font(.system(size: 11))
                                .foregroundStyle(hasCustomProxy ? StudioTheme.mint : StudioTheme.inkMuted)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("当前代理：\(proxyBadge)")

                    if let err = account.quotaError, !err.isEmpty {
                        Text("· \(err)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudioTheme.amber)
                            .lineLimit(1)
                    }
                }
            }
            .frame(minWidth: 230, maxWidth: .infinity, alignment: .leading)

            // 4 Inline Radial Micro-Rings
            if !ringItems.isEmpty {
                HStack(spacing: 12) {
                    ForEach(ringItems) { item in
                        HStack(spacing: 6) {
                            QuotaRingView(percentage: item.percentage, size: 30, lineWidth: 3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.shortLabel)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(StudioTheme.inkSecondary)
                                Text(item.countdown)
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(StudioTheme.inkMuted)
                            }
                            .frame(width: 48, alignment: .leading)
                        }
                    }
                }
            } else {
                Text("暂无配额")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkMuted)
                    .frame(width: 140)
            }

            // Right Direct Actions
            HStack(spacing: 6) {
                Button(action: onSwitch) {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9.5))
                        Text(isCurrent ? "启动" : "切号")
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isCurrent ? AnyShapeStyle(StudioTheme.surfaceElevated) : AnyShapeStyle(StudioTheme.solarGradient),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule().stroke(isCurrent ? StudioTheme.hairlineStrong : Color.clear, lineWidth: 1)
                    )
                    .foregroundStyle(isCurrent ? StudioTheme.inkPrimary : .black.opacity(0.9))
                }
                .buttonStyle(.plain)
                .help("选择 Antigravity 桌面端或 CLI 切号 / 启动")

                StudioIconButton(
                    systemName: "arrow.clockwise",
                    tooltip: "刷新配额",
                    isLoading: isRefreshing,
                    size: 28,
                    action: onRefresh
                )

                StudioIconButton(
                    systemName: "key",
                    tooltip: "原地重新授权（自动带 login_hint 匹配 Chrome 资料）",
                    size: 28,
                    action: onReauth
                )

                StudioIconButton(
                    systemName: "slider.horizontal.3",
                    tooltip: "编辑备注与代理节点",
                    size: 28,
                    action: onEdit
                )

                StudioIconButton(
                    systemName: "trash",
                    tooltip: "删除账号",
                    hoverTint: StudioTheme.coral,
                    size: 28
                ) {
                    confirmDelete = true
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            (isHovered ? StudioTheme.surfaceElevated : StudioTheme.surface).opacity(0.94),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isCurrent
                        ? StudioTheme.mint.opacity(0.65)
                        : (isSelected ? StudioTheme.solar.opacity(0.70) : StudioTheme.hairline),
                    lineWidth: isCurrent ? 1.4 : 1
                )
        )
    }

    // MARK: - Alternate Mode: Spacious 2-Column Studio Ring Card

    private var studioRingCard: some View {
        let avatarTint = StudioTheme.avatarColor(for: account.email)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? StudioTheme.solar : StudioTheme.inkMuted)
                }
                .buttonStyle(.plain)

                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(avatarTint.opacity(0.18))
                        .frame(width: 34, height: 34)
                    Text(StudioTheme.monogram(for: account.email, notes: account.notes))
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(avatarTint)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.email)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(StudioTheme.inkPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if isCurrent {
                            Text("当前")
                                .font(.system(size: 9.5, weight: .black))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(StudioTheme.mint, in: Capsule())
                                .foregroundStyle(.black.opacity(0.88))
                        }
                        if let tier = account.effectiveTier {
                            let tc = StudioTheme.tierColors(for: tier)
                            Text(tier)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(tc.bg, in: Capsule())
                                .foregroundStyle(tc.fg)
                        }
                    }

                    HStack(spacing: 8) {
                        if let notes = account.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                                .lineLimit(1)
                        }
                        Text(shortProxyLabel)
                            .font(.caption)
                            .foregroundStyle(hasCustomProxy ? StudioTheme.mint : StudioTheme.inkMuted)
                            .lineLimit(1)
                    }
                }

                Spacer()
            }

            // 4 Radial Rings Horizontal Strip
            if !ringItems.isEmpty {
                HStack(spacing: 0) {
                    ForEach(ringItems) { item in
                        VStack(spacing: 5) {
                            QuotaRingView(percentage: item.percentage, size: 46, lineWidth: 4.5)
                            Text(item.fullLabel)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(StudioTheme.inkSecondary)
                            Text(item.countdown)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(StudioTheme.inkMuted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 10)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.hairline))
            }

            HStack {
                Text("积分 \(account.quota?.creditsRemaining ?? 0) · 更新 \(ISO8601DateParser.formatUpdatedTime(account.quota?.lastUpdated ?? 0))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(StudioTheme.inkMuted)
                Spacer()
                HStack(spacing: 6) {
                    Button(action: onSwitch) {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill").font(.system(size: 9.5))
                            Text("切换 / 启动").font(.system(size: 11.5, weight: .bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StudioTheme.solarGradient, in: Capsule())
                        .foregroundStyle(.black.opacity(0.9))
                    }
                    .buttonStyle(.plain)

                    StudioIconButton(systemName: "arrow.clockwise", tooltip: "刷新配额", isLoading: isRefreshing, size: 28, action: onRefresh)
                    StudioIconButton(systemName: "key", tooltip: "重新授权", size: 28, action: onReauth)
                    StudioIconButton(systemName: "slider.horizontal.3", tooltip: "编辑备注与代理", size: 28, action: onEdit)
                    StudioIconButton(systemName: "trash", tooltip: "删除", hoverTint: StudioTheme.coral, size: 28) {
                        confirmDelete = true
                    }
                }
            }
        }
        .padding(16)
        .background(StudioTheme.surface.opacity(0.95), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(
                    isCurrent
                        ? StudioTheme.mint.opacity(0.70)
                        : (isSelected ? StudioTheme.solar.opacity(0.75) : (isHovered ? StudioTheme.hairlineStrong : StudioTheme.hairline)),
                    lineWidth: isCurrent ? 1.5 : 1
                )
        )
    }

    private var shortProxyLabel: String {
        switch account.proxyConfig.mode {
        case .mihomoNode:
            if let node = account.proxyConfig.mihomoNodeName, !node.isEmpty {
                return node.count > 16 ? "\(node.prefix(14))…" : node
            }
            return "Mihomo 节点"
        case .direct: return "强制直连"
        case .custom: return proxyBadge
        case .followGlobal: return proxyBadge
        case .preset: return proxyBadge
        }
    }
}

private struct AccountRingItem: Identifiable {
    let id: String
    let shortLabel: String
    let fullLabel: String
    let percentage: Int
    let countdown: String
}
