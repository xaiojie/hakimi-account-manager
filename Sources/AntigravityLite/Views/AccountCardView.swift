import AntigravityCore
import SwiftUI

/// High-performance Cockpit Tools inspired account card with 2×2 quota tiles.
/// Uses plain value inputs and zero GeometryReaders so SwiftUI avoids unnecessary
/// re-layouts during window drag and resize.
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

    private let tileColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    private var flattenedTiles: [QuotaTileItem] {
        guard let groups = account.quota?.groups, !groups.isEmpty else { return [] }
        var items: [QuotaTileItem] = []
        for group in groups {
            for bucket in group.buckets {
                let winTitle = normalizedWindowTitle(groupName: group.name, bucket: bucket)
                items.append(QuotaTileItem(
                    id: "\(group.name)-\(bucket.id)",
                    title: winTitle,
                    percentage: bucket.percentage,
                    fraction: bucket.remainingFraction,
                    countdown: ISO8601DateParser.formatCountdown(to: bucket.resetDate)
                ))
            }
        }
        return Array(items.prefix(4))
    }

    var body: some View {
        Group {
            if compact {
                compactRowCard
            } else {
                gridCard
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

    // MARK: - Grid Card (2x2 Quota Tiles, Mirrors Screenshot)

    private var gridCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            // 1. Header: Checkbox + Email + 当前 + PRO
            HStack(spacing: 8) {
                Button(action: onToggleSelect) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14.5))
                        .foregroundStyle(isSelected ? CockpitTheme.accentBlue : CockpitTheme.textMuted)
                }
                .buttonStyle(.plain)

                Text(account.email)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(CockpitTheme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                if isCurrent {
                    Text("当前")
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(CockpitTheme.emerald, in: Capsule())
                        .foregroundStyle(.black.opacity(0.85))
                }

                if let tier = account.effectiveTier {
                    let style = CockpitTheme.tierBadgeStyle(for: tier)
                    Text(tier)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(style.bg, in: Capsule())
                        .foregroundStyle(style.fg)
                }
            }

            // 2. Meta Pill Row: 备注 + 代理
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    let hasNotes = !(account.notes?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    Button(action: onEdit) {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 10))
                            Text(hasNotes ? "账号备注" : "加备注")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            hasNotes ? CockpitTheme.accentBlue.opacity(0.18) : Color.white.opacity(0.05),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().stroke(
                                hasNotes ? CockpitTheme.accentBlue.opacity(0.45) : CockpitTheme.borderSubtle,
                                lineWidth: 1
                            )
                        )
                        .foregroundStyle(hasNotes ? Color(red: 0.56, green: 0.80, blue: 1.0) : CockpitTheme.textSecondary)
                    }
                    .buttonStyle(.plain)

                    Button(action: onEdit) {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.shield")
                                .font(.system(size: 10))
                            Text(shortProxyLabel)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            hasCustomProxy ? CockpitTheme.emerald.opacity(0.15) : Color.white.opacity(0.05),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().stroke(
                                hasCustomProxy ? CockpitTheme.emerald.opacity(0.48) : CockpitTheme.borderSubtle,
                                lineWidth: 1
                            )
                        )
                        .foregroundStyle(hasCustomProxy ? CockpitTheme.emerald : CockpitTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("当前代理：\(proxyBadge)")

                    if account.disabled {
                        Text("已失效")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(CockpitTheme.coral.opacity(0.2), in: Capsule())
                            .foregroundStyle(CockpitTheme.coral)
                    }
                }

                if let notes = account.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    Text(notes)
                        .font(.system(size: 12))
                        .foregroundStyle(CockpitTheme.textSecondary)
                        .lineLimit(1)
                }
            }

            // Optional error banner
            if let error = account.quotaError, !error.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(CockpitTheme.amber)
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(CockpitTheme.amber)
                        .lineLimit(1)
                    Spacer()
                    if error.lowercased().contains("invalid_grant") || error.contains("授权") {
                        Button("重授权", action: onReauth)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(CockpitTheme.accentBlue)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(CockpitTheme.amber.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
            }

            // 3. 2×2 Quota Tiles Grid (Signature Cockpit Tools Look)
            if !flattenedTiles.isEmpty {
                LazyVGrid(columns: tileColumns, spacing: 8) {
                    ForEach(flattenedTiles) { tile in
                        quotaTile(tile)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "chart.bar")
                        .foregroundStyle(CockpitTheme.textMuted)
                    Text("暂无配额快照，点击下方刷新查询")
                        .font(.system(size: 12))
                        .foregroundStyle(CockpitTheme.textMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 84)
                .background(CockpitTheme.surfaceTile.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
            }

            // 4. AI Credits
            Text("可用 AI 积分: \(account.quota?.creditsRemaining ?? 0)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(CockpitTheme.textSecondary)

            Spacer(minLength: 0)

            // 5. Refresh Timestamp Row
            HStack(spacing: 5) {
                Image(systemName: "clock")
                    .font(.system(size: 10.5))
                Text("刷新时间: \(ISO8601DateParser.formatUpdatedTime(account.quota?.lastUpdated ?? 0))")
                    .font(.system(size: 11, design: .monospaced))
                Spacer()
            }
            .foregroundStyle(CockpitTheme.textMuted)
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 7))

            // 6. Footer Icon Action Bar (Matches Screenshot)
            HStack(spacing: 4) {
                Spacer(minLength: 0)
                CardActionIconButton(
                    systemName: "key",
                    tooltip: "原地重新授权（自动带 login_hint 匹配 Chrome 资料）",
                    action: onReauth
                )
                CardActionIconButton(
                    systemName: "play",
                    tooltip: "选择客户端切换 / 启动（Antigravity 或 CLI）",
                    tint: CockpitTheme.accentCyan,
                    hoverTint: .white,
                    action: onSwitch
                )
                CardActionIconButton(
                    systemName: "arrow.clockwise",
                    tooltip: "通过 agy 刷新配额",
                    isLoading: isRefreshing,
                    action: onRefresh
                )
                CardActionIconButton(
                    systemName: "doc.text",
                    tooltip: "编辑备注与标签",
                    action: onEdit
                )
                CardActionIconButton(
                    systemName: "network",
                    tooltip: "配置专属 Mihomo 节点/代理（当前：\(proxyBadge)）",
                    tint: hasCustomProxy ? CockpitTheme.emerald : CockpitTheme.textSecondary,
                    action: onEdit
                )
                CardActionIconButton(
                    systemName: "trash",
                    tooltip: "删除账号",
                    hoverTint: CockpitTheme.coral
                ) {
                    confirmDelete = true
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(CockpitTheme.surfaceCard.opacity(0.92), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(
                    isCurrent
                        ? CockpitTheme.borderActive
                        : (isSelected ? CockpitTheme.accentCyan.opacity(0.75) : (isHovered ? CockpitTheme.borderMedium : CockpitTheme.borderSubtle)),
                    lineWidth: isCurrent ? 1.6 : 1
                )
        )
    }

    private func quotaTile(_ tile: QuotaTileItem) -> some View {
        let barColor = CockpitTheme.quotaColor(for: tile.percentage)
        return VStack(alignment: .leading, spacing: 6) {
            Text(tile.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(CockpitTheme.textSecondary)
                .lineLimit(1)

            HStack(spacing: 8) {
                FastProgressBar(fraction: tile.fraction, color: barColor, height: 5)
                Text("\(tile.percentage)%")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(tile.percentage >= 60 ? CockpitTheme.textPrimary : barColor)
                    .frame(width: 36, alignment: .trailing)
            }

            Text(tile.countdown)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(CockpitTheme.textMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(CockpitTheme.surfaceTile.opacity(0.88), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.white.opacity(0.05)))
    }

    // MARK: - Compact List Row Card

    private var compactRowCard: some View {
        HStack(spacing: 12) {
            Button(action: onToggleSelect) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14.5))
                    .foregroundStyle(isSelected ? CockpitTheme.accentBlue : CockpitTheme.textMuted)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(account.email)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CockpitTheme.textPrimary)
                        .lineLimit(1)
                    if isCurrent {
                        Text("当前")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(CockpitTheme.emerald, in: Capsule())
                            .foregroundStyle(.black.opacity(0.85))
                    }
                    if let tier = account.effectiveTier {
                        let style = CockpitTheme.tierBadgeStyle(for: tier)
                        Text(tier)
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(style.bg, in: Capsule())
                            .foregroundStyle(style.fg)
                    }
                }
                HStack(spacing: 8) {
                    if let notes = account.notes, !notes.isEmpty {
                        Text(notes)
                            .font(.caption2)
                            .foregroundStyle(CockpitTheme.textSecondary)
                    }
                    Text(proxyBadge)
                        .font(.caption2)
                        .foregroundStyle(hasCustomProxy ? CockpitTheme.emerald : CockpitTheme.textMuted)
                }
            }
            .frame(minWidth: 230, alignment: .leading)

            HStack(spacing: 10) {
                ForEach(flattenedTiles) { tile in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(tile.title)
                            .font(.system(size: 10))
                            .foregroundStyle(CockpitTheme.textMuted)
                        Text("\(tile.percentage)%")
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(CockpitTheme.quotaColor(for: tile.percentage))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(CockpitTheme.surfaceTile.opacity(0.85), in: RoundedRectangle(cornerRadius: 7))
                }
            }

            Spacer()

            HStack(spacing: 4) {
                CardActionIconButton(systemName: "play", tooltip: "切换 / 启动", tint: CockpitTheme.accentCyan, action: onSwitch)
                CardActionIconButton(systemName: "arrow.clockwise", tooltip: "刷新配额", isLoading: isRefreshing, action: onRefresh)
                CardActionIconButton(systemName: "key", tooltip: "重新授权", action: onReauth)
                CardActionIconButton(systemName: "slider.horizontal.3", tooltip: "编辑备注与代理", action: onEdit)
                CardActionIconButton(systemName: "trash", tooltip: "删除", hoverTint: CockpitTheme.coral) {
                    confirmDelete = true
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(CockpitTheme.surfaceCard.opacity(0.92), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(isCurrent ? CockpitTheme.borderActive : CockpitTheme.borderSubtle, lineWidth: isCurrent ? 1.5 : 1)
        )
    }

    // MARK: - Helpers

    private var shortProxyLabel: String {
        switch account.proxyConfig.mode {
        case .mihomoNode:
            if let node = account.proxyConfig.mihomoNodeName, !node.isEmpty {
                return node.count > 12 ? "代理 · \(node.prefix(10))…" : "代理 · \(node)"
            }
            return "代理"
        case .direct:
            return "直连"
        case .custom:
            return "自定义代理"
        case .followGlobal:
            return hasCustomProxy ? "代理" : "系统网络"
        case .preset:
            return "代理"
        }
    }

    private func normalizedWindowTitle(groupName: String, bucket: QuotaBucket) -> String {
        let lowerWin = bucket.window.lowercased()
        let lowerName = bucket.displayName.lowercased()
        let shortGroup: String
        if groupName.lowercased().contains("gemini") {
            shortGroup = "Gemini"
        } else if groupName.lowercased().contains("claude") {
            shortGroup = "Claude"
        } else {
            shortGroup = groupName
        }

        if lowerWin.contains("5h") || lowerName.contains("5h") {
            return "\(shortGroup) · 5h"
        }
        if lowerWin.contains("week") || lowerWin.contains("7d") || lowerName.contains("week") {
            return "\(shortGroup) · Weekly"
        }
        return bucket.displayName
    }
}

private struct QuotaTileItem: Identifiable {
    let id: String
    let title: String
    let percentage: Int
    let fraction: Double
    let countdown: String
}
