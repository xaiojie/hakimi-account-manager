import AntigravityCore
import SwiftUI

// MARK: - Accounts Top Bar: Local Token Summary Strip (Matches Cockpit Tools Layout)

struct LocalTokenSummaryBar: View {
    @Bindable var viewModel: AppViewModel
    let cardOpacity: Double

    var body: some View {
        let snap = viewModel.tokenUsage
        let totals = snap.totals

        HStack(spacing: 14) {
            // Left: Label + Range Picker
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudioTheme.sky)

                Text("本地 Token")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)

                Menu {
                    ForEach(TokenUsageRangePreset.allCases) { preset in
                        Button {
                            viewModel.setTokenUsageRange(preset)
                        } label: {
                            HStack {
                                Text(preset.displayName)
                                if viewModel.tokenUsageRange == preset {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(viewModel.tokenUsageRange.displayName)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(StudioTheme.surfaceElevated.opacity(max(0.55, cardOpacity)), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(StudioTheme.hairlineStrong))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Rectangle()
                .fill(StudioTheme.hairline)
                .frame(width: 1, height: 26)

            // Center: 7 Key Metrics
            HStack(spacing: 18) {
                summaryMetric(label: "输入", value: TokenUsageFormatter.formatCompactChinese(totals.inputTokens), tint: StudioTheme.inkPrimary)
                summaryMetric(label: "思考", value: TokenUsageFormatter.formatCompactChinese(totals.thinkingTokens), tint: StudioTheme.amber)
                summaryMetric(label: "输出", value: TokenUsageFormatter.formatCompactChinese(totals.outputTokens), tint: StudioTheme.mint)
                summaryMetric(label: "缓存", value: TokenUsageFormatter.formatCompactChinese(totals.cacheReadTokens), tint: StudioTheme.sky)
                summaryMetric(label: "缓存命中率", value: "\(totals.cacheHitRatePercent)%", tint: totals.cacheHitRatePercent >= 70 ? StudioTheme.mint : StudioTheme.inkPrimary)
                summaryMetric(label: "合计", value: TokenUsageFormatter.formatCompactChinese(totals.totalTokens), tint: StudioTheme.solar, bold: true)
                summaryMetric(label: "轮次", value: TokenUsageFormatter.formatInteger(UInt64(totals.turnCount)), tint: StudioTheme.inkPrimary)
            }

            Spacer(minLength: 8)

            // Right: Refresh + Details
            HStack(spacing: 7) {
                StudioIconButton(
                    systemName: "arrow.clockwise",
                    tooltip: "重新扫描本地 Antigravity / agy CLI 会话日志",
                    isLoading: viewModel.isLoadingTokenUsage,
                    size: 28
                ) {
                    Task { await viewModel.refreshTokenUsage(forceRescan: true) }
                }

                Button {
                    viewModel.activeSection = .usage
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chart.line.uptrend.xyaxis")
                            .font(.system(size: 11, weight: .semibold))
                        Text("详情")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(StudioTheme.sky.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudioTheme.sky.opacity(0.38)))
                    .foregroundStyle(StudioTheme.sky)
                }
                .buttonStyle(.plain)
                .help("查看 Token 用量趋势图、每日活跃热力图与模型/会话明细")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(StudioTheme.cardSurface(opacity: cardOpacity), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    private func summaryMetric(label: String, value: String, tint: Color, bold: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(StudioTheme.inkMuted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 13.5, weight: bold ? .heavy : .bold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
    }
}

// MARK: - Full Token Usage & Trend Dashboard View

struct TokenUsageView: View {
    @Bindable var viewModel: AppViewModel
    @State private var hoveredTrendId: String?
    @State private var hoveredHeatmapId: String?
    @State private var convSearch: String = ""
    @State private var sortByRecent: Bool = false

    private var cardAlpha: Double {
        max(0.25, min(1.0, viewModel.settings.cardOpacity))
    }

    private var snap: TokenUsageDashboardSnapshot {
        viewModel.tokenUsage
    }

    private var filteredConversations: [TokenUsageConversationRow] {
        let q = convSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = snap.conversations
        if !q.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(q)
                    || $0.workspaceName.lowercased().contains(q)
                    || $0.primaryModel.lowercased().contains(q)
            }
        }
        if sortByRecent {
            list.sort { $0.lastActiveAt > $1.lastActiveAt }
        }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerAndFiltersBar
                kpiCardsRow
                trendChartCard
                heatmapCard
                modelAndWorkspaceSplit
                conversationsTableCard
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 18)
        }
        .onAppear {
            if snap.totals.turnCount == 0 && !viewModel.isLoadingTokenUsage {
                Task { await viewModel.refreshTokenUsage(forceRescan: false) }
            }
        }
    }

    // MARK: - Header & Filter Controls

    private var headerAndFiltersBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.sky.opacity(0.18))
                    .frame(width: 40, height: 40)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(StudioTheme.sky.opacity(0.38), lineWidth: 1)
                    )
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(StudioTheme.sky)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 8) {
                    Text("本地 Token 用量与趋势")
                        .font(.system(size: 18.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    if snap.scanDurationMs > 0 {
                        Text("扫描耗时 \(snap.scanDurationMs)ms · 桌面 \(snap.desktopConversationCount) / CLI \(snap.cliConversationCount)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                }
                Text("只读统计本机 ~/.gemini/antigravity 与 ~/.gemini/antigravity-cli 的真实会话消耗，零网络开销。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }

            Spacer(minLength: 8)

            // Range pills
            HStack(spacing: 2) {
                ForEach(TokenUsageRangePreset.allCases) { preset in
                    let active = viewModel.tokenUsageRange == preset
                    Button {
                        viewModel.setTokenUsageRange(preset)
                    } label: {
                        Text(preset.displayName)
                            .font(.system(size: 11.5, weight: active ? .bold : .medium))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(active ? AnyShapeStyle(StudioTheme.solarGradient) : AnyShapeStyle(Color.clear), in: Capsule())
                            .foregroundStyle(active ? .black.opacity(0.9) : StudioTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(StudioTheme.surfaceWell, in: Capsule())
            .overlay(Capsule().stroke(StudioTheme.hairlineStrong))

            // Source filter
            Menu {
                ForEach(TokenUsageSourceFilter.allCases) { src in
                    Button {
                        viewModel.setTokenUsageSource(src)
                    } label: {
                        HStack {
                            Text(src.displayName)
                            if viewModel.tokenUsageSource == src { Image(systemName: "checkmark") }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 11))
                    Text(viewModel.tokenUsageSource.displayName)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioTheme.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(StudioTheme.surfaceWell, in: Capsule())
                .overlay(Capsule().stroke(StudioTheme.hairlineStrong))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            StudioSecondaryButton(
                title: viewModel.isLoadingTokenUsage ? "扫描中..." : "刷新",
                systemImage: "arrow.clockwise",
                isDisabled: viewModel.isLoadingTokenUsage,
                compact: true
            ) {
                Task { await viewModel.refreshTokenUsage(forceRescan: true) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    // MARK: - KPI Cards

    private var kpiCardsRow: some View {
        let t = snap.totals
        return HStack(spacing: 10) {
            kpiCard(
                title: "合计 Token",
                value: TokenUsageFormatter.formatCompactChinese(t.totalTokens),
                sub: "\(snap.conversationCount) 个会话 · \(snap.activeDays) 活跃天",
                accent: StudioTheme.solar
            )
            kpiCard(
                title: "输入 (Input)",
                value: TokenUsageFormatter.formatCompactChinese(t.inputTokens),
                sub: "非缓存新输入",
                accent: StudioTheme.inkPrimary
            )
            kpiCard(
                title: "思考 (Thinking)",
                value: TokenUsageFormatter.formatCompactChinese(t.thinkingTokens),
                sub: "深度推理消耗",
                accent: StudioTheme.amber
            )
            kpiCard(
                title: "输出 (Output)",
                value: TokenUsageFormatter.formatCompactChinese(t.outputTokens),
                sub: "可见回复与代码",
                accent: StudioTheme.mint
            )
            kpiCard(
                title: "缓存读取 (Cache)",
                value: TokenUsageFormatter.formatCompactChinese(t.cacheReadTokens),
                sub: "缓存命中率 \(t.cacheHitRatePercent)%",
                accent: StudioTheme.sky
            )
            kpiCard(
                title: "总调用轮次",
                value: TokenUsageFormatter.formatInteger(UInt64(t.turnCount)),
                sub: snap.activeDays > 0
                    ? "日均 \(TokenUsageFormatter.formatCompactChinese(t.totalTokens / UInt64(max(1, snap.activeDays))))"
                    : "暂无记录",
                accent: Color.purple.opacity(0.9)
            )
        }
    }

    private func kpiCard(title: String, value: String, sub: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StudioTheme.inkSecondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 20, weight: .heavy, design: .monospaced))
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(sub)
                .font(.system(size: 10.5))
                .foregroundStyle(StudioTheme.inkMuted)
                .lineLimit(1)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(StudioTheme.hairline))
    }

    // MARK: - Token Trend Stacked Bar Chart

    private var trendChartCard: some View {
        let points = snap.trend
        let maxTotal = max(UInt64(1), points.map(\.totals.totalTokens).max() ?? 1)
        let hoveredPoint = points.first(where: { $0.id == hoveredTrendId })

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Token 用量趋势")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    if let hp = hoveredPoint {
                        Text("\(hp.tooltipTitle)  ·  合计 \(TokenUsageFormatter.formatCompactChinese(hp.totals.totalTokens))（输入 \(TokenUsageFormatter.formatCompactChinese(hp.totals.inputTokens)) / 思考 \(TokenUsageFormatter.formatCompactChinese(hp.totals.thinkingTokens)) / 输出 \(TokenUsageFormatter.formatCompactChinese(hp.totals.outputTokens)) / 缓存 \(TokenUsageFormatter.formatCompactChinese(hp.totals.cacheReadTokens)) · \(hp.totals.turnCount) 轮）")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(StudioTheme.solar)
                            .lineLimit(1)
                    } else {
                        Text("悬停任意柱子查看该时段精确拆解")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                }

                Spacer()

                // Legend
                HStack(spacing: 10) {
                    legendDot("缓存", color: StudioTheme.sky)
                    legendDot("输入", color: StudioTheme.solar)
                    legendDot("思考", color: StudioTheme.amber)
                    legendDot("输出", color: StudioTheme.mint)
                }

                // Granularity switch
                HStack(spacing: 2) {
                    ForEach(TokenUsageGranularity.allCases) { g in
                        let active = viewModel.tokenUsageGranularity == g
                        Button {
                            viewModel.setTokenUsageGranularity(g)
                        } label: {
                            Text(g.displayName)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(active ? StudioTheme.surfaceElevated : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                .foregroundStyle(active ? StudioTheme.inkPrimary : StudioTheme.inkMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairline))
            }

            if points.isEmpty {
                Text("当前筛选范围内暂无本地 Token 使用记录")
                    .font(.subheadline)
                    .foregroundStyle(StudioTheme.inkMuted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 150)
            } else {
                let labelStride = max(1, points.count / 10)
                GeometryReader { geo in
                    let chartHeight = max(80, geo.size.height - 24)
                    HStack(alignment: .bottom, spacing: points.count > 24 ? 3 : 6) {
                        ForEach(Array(points.enumerated()), id: \.element.id) { idx, pt in
                            let isHov = hoveredTrendId == pt.id
                            let totalH = pt.totals.totalTokens > 0
                                ? max(4.0, chartHeight * Double(pt.totals.totalTokens) / Double(maxTotal))
                                : 2.0
                            let tSum = max(1.0, Double(pt.totals.totalTokens))
                            let outH = totalH * Double(pt.totals.outputTokens) / tSum
                            let thinkH = totalH * Double(pt.totals.thinkingTokens) / tSum
                            let inH = totalH * Double(pt.totals.inputTokens) / tSum
                            let cacheH = max(0, totalH - outH - thinkH - inH)

                            VStack(spacing: 4) {
                                Spacer(minLength: 0)
                                VStack(spacing: 0) {
                                    if pt.totals.totalTokens == 0 {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(Color.white.opacity(0.06))
                                            .frame(height: 2)
                                    } else {
                                        if outH > 0.5 {
                                            Rectangle().fill(StudioTheme.mint).frame(height: outH)
                                        }
                                        if thinkH > 0.5 {
                                            Rectangle().fill(StudioTheme.amber).frame(height: thinkH)
                                        }
                                        if inH > 0.5 {
                                            Rectangle().fill(StudioTheme.solar).frame(height: inH)
                                        }
                                        if cacheH > 0.5 {
                                            Rectangle().fill(StudioTheme.sky.opacity(0.85)).frame(height: cacheH)
                                        }
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                                .opacity(hoveredTrendId == nil || isHov ? 1.0 : 0.45)

                                Text((idx % labelStride == 0 || idx == points.count - 1) ? pt.label : "")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(isHov ? StudioTheme.inkPrimary : StudioTheme.inkMuted)
                                    .lineLimit(1)
                                    .frame(height: 14)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onHover { hovering in
                                hoveredTrendId = hovering ? pt.id : (hoveredTrendId == pt.id ? nil : hoveredTrendId)
                            }
                        }
                    }
                }
                .frame(height: 176)
            }
        }
        .padding(16)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    private func legendDot(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(StudioTheme.inkSecondary)
        }
    }

    // MARK: - Daily Activity Heatmap (16 Weeks)

    private var heatmapCard: some View {
        let days = snap.heatmap
        let weeks: [[TokenUsageHeatmapDay]] = stride(from: 0, to: days.count, by: 7).map { start in
            Array(days[start..<min(start + 7, days.count)])
        }
        let hoveredDay = days.first(where: { $0.id == hoveredHeatmapId })

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("近 16 周每日活跃热力图")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    if let hd = hoveredDay {
                        Text("\(hd.dateLabel)  ·  消耗 \(TokenUsageFormatter.formatCompactChinese(hd.totalTokens))（\(hd.turnCount) 轮对话）")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(StudioTheme.mint)
                    } else {
                        Text("按天汇总桌面端与 CLI 总 Token 消耗强度")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                }
                Spacer()
                HStack(spacing: 4) {
                    Text("少").font(.system(size: 10)).foregroundStyle(StudioTheme.inkMuted)
                    ForEach(0..<5, id: \.self) { lvl in
                        RoundedRectangle(cornerRadius: 2.5)
                            .fill(heatmapColor(for: lvl))
                            .frame(width: 11, height: 11)
                    }
                    Text("多").font(.system(size: 10)).foregroundStyle(StudioTheme.inkMuted)
                }
            }

            HStack(alignment: .top, spacing: 4) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: 4) {
                        ForEach(week) { day in
                            let isHov = hoveredHeatmapId == day.id
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(heatmapColor(for: day.level))
                                .frame(maxWidth: .infinity)
                                .frame(height: 14)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .stroke(isHov ? Color.white.opacity(0.85) : Color.white.opacity(0.05), lineWidth: isHov ? 1.2 : 0.5)
                                )
                                .onHover { hovering in
                                    hoveredHeatmapId = hovering ? day.id : (hoveredHeatmapId == day.id ? nil : hoveredHeatmapId)
                                }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    private func heatmapColor(for level: Int) -> Color {
        switch level {
        case 1: return StudioTheme.mint.opacity(0.24)
        case 2: return StudioTheme.mint.opacity(0.48)
        case 3: return StudioTheme.mint.opacity(0.75)
        case 4: return StudioTheme.mint
        default: return Color.white.opacity(0.06)
        }
    }

    // MARK: - Model & Workspace Breakdown (2-Column)

    private var modelAndWorkspaceSplit: some View {
        HStack(alignment: .top, spacing: 14) {
            // Left: By Model
            VStack(alignment: .leading, spacing: 10) {
                Text("模型分布排行")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)

                if snap.byModel.isEmpty {
                    Text("暂无模型数据")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkMuted)
                        .padding(.vertical, 14)
                } else {
                    ForEach(snap.byModel.prefix(8)) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(row.modelName)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(StudioTheme.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(TokenUsageFormatter.formatCompactChinese(row.totals.totalTokens)) · \(String(format: "%.1f%%", row.sharePercent))")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(StudioTheme.solar)
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.08))
                                    Capsule()
                                        .fill(StudioTheme.solarGradient)
                                        .frame(width: max(4, g.size.width * min(1.0, row.sharePercent / 100.0)))
                                }
                            }
                            .frame(height: 5)
                            HStack(spacing: 10) {
                                Text("\(row.totals.turnCount) 轮")
                                Text("缓存命中 \(row.totals.cacheHitRatePercent)%")
                                Text("输出 \(TokenUsageFormatter.formatCompactChinese(row.totals.outputTokens))")
                            }
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(StudioTheme.inkMuted)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))

            // Right: By Workspace
            VStack(alignment: .leading, spacing: 10) {
                Text("工作区 / 项目消耗排行")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)

                if snap.byWorkspace.isEmpty {
                    Text("暂无工作区数据")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkMuted)
                        .padding(.vertical, 14)
                } else {
                    ForEach(snap.byWorkspace.prefix(8)) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(row.workspaceName)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(StudioTheme.inkPrimary)
                                    .lineLimit(1)
                                    .help(row.workspacePath.isEmpty ? row.workspaceName : row.workspacePath)
                                Spacer()
                                Text("\(TokenUsageFormatter.formatCompactChinese(row.totals.totalTokens)) · \(String(format: "%.1f%%", row.sharePercent))")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(StudioTheme.sky)
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.white.opacity(0.08))
                                    Capsule()
                                        .fill(StudioTheme.sky)
                                        .frame(width: max(4, g.size.width * min(1.0, row.sharePercent / 100.0)))
                                }
                            }
                            .frame(height: 5)
                            HStack(spacing: 10) {
                                Text("\(row.conversationCount) 个会话")
                                Text("\(row.totals.turnCount) 轮")
                                Text("命中率 \(row.totals.cacheHitRatePercent)%")
                            }
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(StudioTheme.inkMuted)
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
        }
    }

    // MARK: - Conversation Breakdown List

    private var conversationsTableCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("会话消耗明细（Top \(filteredConversations.count)）")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(StudioTheme.inkMuted)
                    TextField("搜索标题、工作区或模型...", text: $convSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.hairline))
                .frame(width: 210)

                Button {
                    sortByRecent.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 10))
                        Text(sortByRecent ? "按最近活跃" : "按总 Token")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.hairline))
                    .foregroundStyle(StudioTheme.inkPrimary)
                }
                .buttonStyle(.plain)
            }

            if filteredConversations.isEmpty {
                Text("没有匹配的会话记录")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(filteredConversations) { row in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(row.source == .desktop ? "桌面" : "CLI")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            (row.source == .desktop ? StudioTheme.sky : StudioTheme.mint).opacity(0.18),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(row.source == .desktop ? StudioTheme.sky : StudioTheme.mint)

                                    Text(row.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(StudioTheme.inkPrimary)
                                        .lineLimit(1)
                                }
                                HStack(spacing: 8) {
                                    Text(row.workspaceName)
                                        .foregroundStyle(StudioTheme.inkSecondary)
                                    Text("·")
                                    Text(row.primaryModel)
                                        .foregroundStyle(StudioTheme.amber)
                                    Text("·")
                                    Text(ISO8601DateParser.formatUpdatedTime(Int64(row.lastActiveAt.timeIntervalSince1970)))
                                        .foregroundStyle(StudioTheme.inkMuted)
                                }
                                .font(.system(size: 10.5))
                                .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            HStack(spacing: 14) {
                                compactCol("输入", TokenUsageFormatter.formatCompactChinese(row.totals.inputTokens), StudioTheme.inkPrimary)
                                compactCol("思考", TokenUsageFormatter.formatCompactChinese(row.totals.thinkingTokens), StudioTheme.amber)
                                compactCol("输出", TokenUsageFormatter.formatCompactChinese(row.totals.outputTokens), StudioTheme.mint)
                                compactCol("缓存", "\(TokenUsageFormatter.formatCompactChinese(row.totals.cacheReadTokens)) (\(row.totals.cacheHitRatePercent)%)", StudioTheme.sky, width: 96)
                                compactCol("合计", TokenUsageFormatter.formatCompactChinese(row.totals.totalTokens), StudioTheme.solar, width: 72, bold: true)
                                compactCol("轮次", "\(row.totals.turnCount)", StudioTheme.inkSecondary, width: 42)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(StudioTheme.surfaceWell.opacity(0.72), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(StudioTheme.hairline))
                    }
                }
            }
        }
        .padding(16)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    private func compactCol(_ label: String, _ value: String, _ color: Color, width: CGFloat = 62, bold: Bool = false) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(StudioTheme.inkMuted)
            Text(value)
                .font(.system(size: 11, weight: bold ? .bold : .medium, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .frame(width: width, alignment: .trailing)
    }
}
