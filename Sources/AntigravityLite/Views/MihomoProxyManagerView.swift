import AntigravityCore
import AppKit
import SwiftUI

enum ProxyNodeSortOrder: String, CaseIterable, Identifiable {
    case defaultOrder = "默认"
    case nameAsc = "名称"
    case latencyAsc = "延迟"

    var id: String { rawValue }
}

struct MihomoProxyManagerView: View {
    @Bindable var viewModel: AppViewModel

    @State private var searchQuery: String = ""
    @State private var expandedSourceIds: Set<UUID> = []
    @State private var selectedGroupBySource: [UUID: String] = [:] // "" = 全部节点
    @State private var nodeSortBySource: [UUID: ProxyNodeSortOrder] = [:]
    @State private var showKernelDetails: Bool = true
    @State private var assignTarget: AssignNodeTarget?
    @State private var editingPortMapping: LocalProxyPortMapping?

    private var cardAlpha: Double {
        max(0.25, min(1.0, viewModel.settings.cardOpacity))
    }

    private var filteredSources: [MihomoProxySource] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return viewModel.settings.mihomoSources }
        return viewModel.settings.mihomoSources.filter { source in
            if source.name.lowercased().contains(q) { return true }
            return source.nodes.contains {
                !$0.isBuiltInControlNode &&
                ($0.name.lowercased().contains(q) || $0.protocolType.lowercased().contains(q))
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader
                if !viewModel.settings.proxyEnabled {
                    proxyDisabledBanner
                }
                kernelCard
                globalDefaultBanner
                localPortMappingsCard
                searchAndActionRow
                sourcesListSection
            }
            .padding(.top, 20)
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
        }
        .background(Color.clear)
        .sheet(item: $assignTarget) { target in
            AssignMihomoNodeSheet(viewModel: viewModel, target: target)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $editingPortMapping) { mapping in
            EditLocalPortMappingSheet(viewModel: viewModel, mapping: mapping)
                .preferredColorScheme(.dark)
        }
    }

    private var pageHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.solar.opacity(0.18))
                    .frame(width: 40, height: 40)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(StudioTheme.solar.opacity(0.36), lineWidth: 1)
                    )
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(StudioTheme.solar)
            }
            VStack(alignment: .leading, spacing: 2.5) {
                Text("代理中心")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Text("管理代理订阅与 Mihomo 内核、按分组浏览节点、真实出口验真与同组自动优选。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }
            Spacer()

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text(viewModel.settings.proxyEnabled ? "全局代理：开" : "全局代理：关")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(viewModel.settings.proxyEnabled ? StudioTheme.mint : StudioTheme.inkSecondary)
                    Toggle("", isOn: Binding(
                        get: { viewModel.settings.proxyEnabled },
                        set: { viewModel.setProxyEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    viewModel.settings.proxyEnabled ? StudioTheme.mint.opacity(0.12) : StudioTheme.surfaceWell,
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(
                        viewModel.settings.proxyEnabled ? StudioTheme.mint.opacity(0.35) : StudioTheme.hairlineStrong,
                        lineWidth: 1
                    )
                )
                .help("关闭后，启动 Antigravity / agy CLI 与刷新额度均不走代理")

                if let exitInfo = viewModel.globalExitInfo {
                    Text(exitInfo.compactBadge)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(
                            (exitInfo.isRestrictedRegion ? StudioTheme.coral : StudioTheme.mint).opacity(0.16),
                            in: Capsule()
                        )
                        .foregroundStyle(exitInfo.isRestrictedRegion ? StudioTheme.coral : StudioTheme.mint)
                        .help(exitInfo.detailTooltip)
                }

                StudioSecondaryButton(
                    title: viewModel.isCheckingGlobalExit ? "验真中..." : "出口 IP 验真",
                    systemImage: "globe.asia.australia",
                    isDisabled: viewModel.isCheckingGlobalExit,
                    compact: true
                ) {
                    Task { await viewModel.checkGlobalExitIP() }
                }

                if let active = viewModel.currentAccount {
                    StudioSecondaryButton(
                        title: viewModel.isFindingFailover ? "优选中..." : "优选同组最快",
                        systemImage: "bolt.horizontal.fill",
                        isDisabled: viewModel.isFindingFailover,
                        compact: true
                    ) {
                        Task { await viewModel.autoSelectFastestNodeInSameGroup(for: active) }
                    }
                    .help("对当前账号所在代理组/同地区候选节点自动测速，并切换至最快可用节点")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    private var proxyDisabledBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "network.slash")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StudioTheme.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text("全局代理已关闭")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Text("当前启动 Antigravity 桌面端 / agy CLI 及配额刷新均不会注入代理（使用本机系统网络或直连）；下方独立固定端口映射不受影响。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }
            Spacer()
            StudioSecondaryButton(title: "重新开启代理", compact: true) {
                viewModel.setProxyEnabled(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(StudioTheme.amber.opacity(0.38), lineWidth: 1)
        )
    }

    // MARK: - Mihomo Kernel Card

    private var kernelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(StudioTheme.solar.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: "cpu")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(StudioTheme.solar)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Mihomo 代理内核")
                        .font(.headline)
                        .foregroundStyle(StudioTheme.inkPrimary)
                    Text("自动复用本机已安装内核，也支持 GitHub 一键下载或本地导入，不修改系统代理。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                }

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: viewModel.mihomoStatus.isInstalled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    Text(viewModel.mihomoStatus.isInstalled ? "已安装" : "未安装")
                        .font(.caption.weight(.bold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    (viewModel.mihomoStatus.isInstalled ? StudioTheme.mint : StudioTheme.amber).opacity(0.16),
                    in: Capsule()
                )
                .foregroundStyle(viewModel.mihomoStatus.isInstalled ? StudioTheme.mint : StudioTheme.amber)
            }

            if showKernelDetails {
                Divider().overlay(StudioTheme.hairline)
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("Mihomo \(MihomoEngineManager.pinnedVersion)")
                                .font(.subheadline.weight(.bold))
                            if let ver = viewModel.mihomoStatus.version {
                                Text("当前版本 \(ver)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StudioTheme.mint)
                            }
                            Text("· \(viewModel.mihomoStatus.sourceDescription)")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                        }
                        Text(viewModel.mihomoStatus.binaryPath ?? viewModel.mihomoStatus.recommendedAssetName)
                            .font(.caption2.monospaced())
                            .foregroundStyle(StudioTheme.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    HStack(spacing: 8) {
                        StudioSecondaryButton(title: "本地导入", systemImage: "square.and.arrow.down", isDisabled: viewModel.isDownloadingMihomo, compact: true) {
                            browseAndImportLocalKernel()
                        }

                        StudioPrimaryButton(
                            title: viewModel.isDownloadingMihomo
                                ? "\(Int(viewModel.mihomoDownloadProgress * 100))%"
                                : (viewModel.mihomoStatus.isInstalled ? "重新下载" : "下载安装"),
                            systemImage: "arrow.down.circle",
                            isLoading: viewModel.isDownloadingMihomo,
                            compact: true
                        ) {
                            Task { await viewModel.downloadMihomoKernel() }
                        }

                        StudioIconButton(systemName: "arrow.clockwise", tooltip: "重新检测 Mihomo 内核", size: 28) {
                            viewModel.refreshMihomoStatus()
                        }

                        StudioSecondaryButton(title: "收起", compact: true) {
                            showKernelDetails = false
                        }
                    }
                }

                if viewModel.isDownloadingMihomo {
                    ProgressView(value: viewModel.mihomoDownloadProgress)
                        .tint(StudioTheme.solar)
                }
            } else {
                HStack {
                    Text("Mihomo \(viewModel.mihomoStatus.version ?? MihomoEngineManager.pinnedVersion) · \(viewModel.mihomoStatus.sourceDescription)")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    Spacer()
                    Button("展开详情") { showKernelDetails = true }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.solar)
                }
            }
        }
        .padding(16)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(StudioTheme.hairline))
    }

    // MARK: - Global Default Proxy Banner

    private var globalDefaultBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .foregroundStyle(StudioTheme.mint)
            Text("全局默认出口：")
                .font(.subheadline.weight(.medium))
            if let sourceId = viewModel.settings.globalMihomoSourceId,
               let nodeName = viewModel.settings.globalMihomoNodeName,
               let src = viewModel.settings.mihomoSources.first(where: { $0.id == sourceId }) {
                Text("\(src.name) · \(nodeName)")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(StudioTheme.mint)
                Spacer()
                StudioSecondaryButton(title: "清除全局", compact: true) {
                    viewModel.setGlobalMihomoNode(sourceId: nil, nodeName: nil)
                }
            } else if let url = ProxyResolver.normalizeProxyURL(viewModel.settings.globalProxyURL) {
                Text(ProxyResolver.redactedDisplay(url))
                    .font(.subheadline.monospaced())
                    .foregroundStyle(StudioTheme.mint)
                Spacer()
            } else {
                Text("跟随系统网络（可在下方订阅展开按分组选节点，或点「分配」绑定给指定账号）")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(StudioTheme.hairline))
    }

    // MARK: - Local Fixed-Port Proxy Mappings (BitBrowser / Third-Party SOCKS5 & HTTP)

    private var localPortMappingsCard: some View {
        let mappings = viewModel.settings.localPortMappings
        let activeCount = mappings.filter { $0.enabled && viewModel.portMappingStats(for: $0)?.isListening == true }.count

        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(StudioTheme.sky.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: "arrow.left.arrow.right.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(StudioTheme.sky)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text("本地端口映射（比特浏览器 / Socks5 & HTTP）")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StudioTheme.inkPrimary)
                        if !mappings.isEmpty {
                            Text("\(activeCount)/\(mappings.count) 运行中")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    (activeCount > 0 ? StudioTheme.mint : StudioTheme.inkMuted).opacity(0.16),
                                    in: Capsule()
                                )
                                .foregroundStyle(activeCount > 0 ? StudioTheme.mint : StudioTheme.inkSecondary)
                        }
                    }
                    Text("将 VLESS / Hysteria2 节点映射为固定本地端口（同端口同时支持 Socks5 与 HTTP），直接粘入比特浏览器「代理主机」框。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                }

                Spacer()

                if !mappings.isEmpty {
                    StudioSecondaryButton(
                        title: "批量复制全部",
                        systemImage: "doc.on.doc",
                        isDisabled: mappings.allSatisfy { !$0.enabled },
                        compact: true
                    ) {
                        viewModel.copyAllEnabledPortMappingsForBitBrowser()
                    }
                    .help("按行复制所有已启用映射的 socks5://127.0.0.1:端口，适合批量导入比特浏览器")
                }
            }

            if mappings.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.sky)
                    Text("在下方订阅展开任意节点，点击「映射端口」即可自动分配固定本地端口（从 18001 递增）并复制 Socks5 地址。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkMuted)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.surfaceWell.opacity(max(0.55, cardAlpha)), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Divider().overlay(StudioTheme.hairline)

                VStack(spacing: 7) {
                    ForEach(mappings) { mapping in
                        portMappingRow(mapping)
                    }
                }
            }
        }
        .padding(14)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(activeCount > 0 ? StudioTheme.sky.opacity(0.35) : StudioTheme.hairline)
        )
    }

    private func portMappingRow(_ mapping: LocalProxyPortMapping) -> some View {
        let stats = viewModel.portMappingStats(for: mapping)
        let isListening = mapping.enabled && (stats?.isListening == true)
        let isBusy = viewModel.busyPortMappingIds.contains(mapping.id)
        let errMsg = viewModel.portMappingErrorById[mapping.id]
        let sourceName = viewModel.settings.mihomoSources.first(where: { $0.id == mapping.sourceId })?.name ?? "未知订阅"
        let exitInfo = viewModel.exitInfoByMappingId[mapping.id]
        let isCheckingExit = viewModel.checkingExitMappingIds.contains(mapping.id)

        return HStack(spacing: 10) {
            // Fixed Local Address Pill
            Button {
                viewModel.copyBitBrowserProxy(for: mapping, scheme: "socks5")
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isBusy ? StudioTheme.amber : (errMsg != nil ? StudioTheme.coral : (isListening ? StudioTheme.mint : StudioTheme.inkMuted)))
                        .frame(width: 6.5, height: 6.5)
                    Text("127.0.0.1:\(String(mapping.port))")
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    if let total = stats?.totalConnections, total > 0 {
                        Text("· \(total)")
                            .font(.system(size: 10, design: .monospaced))
                            .opacity(0.8)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    (isListening ? StudioTheme.mint : (errMsg != nil ? StudioTheme.coral : StudioTheme.inkMuted)).opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .foregroundStyle(isListening ? StudioTheme.mint : (errMsg != nil ? StudioTheme.coral : StudioTheme.inkSecondary))
            }
            .buttonStyle(.plain)
            .help("点击复制 \(mapping.socks5URL)\n同时支持 HTTP: \(mapping.httpURL)")

            // Target Node Info
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(mapping.nodeName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if !mapping.label.isEmpty {
                        Text(mapping.label)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(StudioTheme.solar.opacity(0.18), in: Capsule())
                            .foregroundStyle(StudioTheme.amber)
                    }
                }

                HStack(spacing: 6) {
                    Text(sourceName)
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.inkMuted)
                    if let errMsg {
                        Text("· \(errMsg)")
                            .font(.caption2)
                            .foregroundStyle(StudioTheme.coral)
                            .lineLimit(1)
                    } else if let exitInfo {
                        Text("· \(exitInfo.compactBadge)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(exitInfo.isRestrictedRegion ? StudioTheme.coral : StudioTheme.sky)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 8)

            // Exit IP Check
            StudioSecondaryButton(
                title: isCheckingExit ? "验真中" : "出口验真",
                systemImage: "globe.asia.australia",
                isDisabled: isCheckingExit || isBusy,
                compact: true
            ) {
                Task { await viewModel.checkExitIP(for: mapping) }
            }

            // Copy Socks5 (BitBrowser 1-click paste)
            StudioPrimaryButton(title: "复制 Socks5", systemImage: "doc.on.doc", compact: true) {
                viewModel.copyBitBrowserProxy(for: mapping, scheme: "socks5")
            }
            .help("复制 \(mapping.socks5URL) 直接粘贴到比特浏览器「代理主机」框")

            StudioSecondaryButton(title: "HTTP", compact: true) {
                viewModel.copyBitBrowserProxy(for: mapping, scheme: "http")
            }
            .help("复制 \(mapping.httpURL)")

            StudioIconButton(systemName: "pencil", tooltip: "修改端口号与备注", size: 26) {
                editingPortMapping = mapping
            }

            Toggle("", isOn: Binding(
                get: { mapping.enabled },
                set: { newValue in
                    Task { await viewModel.togglePortMapping(mapping, enabled: newValue) }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(isBusy)

            StudioIconButton(systemName: "trash", tooltip: "移除映射", hoverTint: StudioTheme.coral, size: 26) {
                viewModel.deletePortMapping(mapping)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(StudioTheme.cardElevated(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(errMsg != nil ? StudioTheme.coral.opacity(0.42) : StudioTheme.hairline)
        )
    }

    // MARK: - Search & Action Row (Translucent Adaptive Styling)

    private var searchAndActionRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudioTheme.inkSecondary)
                TextField("搜索订阅、分组或节点名称...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudioTheme.inkPrimary)
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7.5)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(StudioTheme.hairlineStrong.opacity(0.9), lineWidth: 1))
            .frame(maxWidth: 360)

            Spacer()

            if viewModel.hasCockpitProxyImportAvailable {
                StudioSecondaryButton(
                    title: viewModel.isImportingProxySource ? "导入中..." : "从 Cockpit 导入订阅",
                    systemImage: "square.and.arrow.down",
                    isDisabled: viewModel.isImportingProxySource || !viewModel.mihomoStatus.isInstalled,
                    compact: true
                ) {
                    Task { await viewModel.importCockpitProxySources() }
                }
            }

            StudioPrimaryButton(
                title: "添加代理",
                systemImage: "plus",
                isDisabled: !viewModel.mihomoStatus.isInstalled,
                compact: true
            ) {
                viewModel.showAddMihomoProxySheet = true
            }
        }
    }

    // MARK: - Subscription Sources List

    @ViewBuilder
    private var sourcesListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(filteredSources.count) 项代理")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Spacer()
                Text("展开按策略分组浏览与排序，支持按组测速、分配到账号或设为全局默认")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(StudioTheme.hairline))

            if filteredSources.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "tray")
                        .font(.system(size: 32))
                        .foregroundStyle(StudioTheme.inkMuted)
                    Text("尚未添加任何 Mihomo 订阅或代理节点")
                        .font(.headline)
                    Text("点击「从 Cockpit 导入订阅」可直接导入你现有的订阅，或点击「+ 添加代理」粘贴订阅链接 / 节点链接。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(StudioTheme.hairline))
            } else {
                ForEach(filteredSources) { source in
                    subscriptionCard(source)
                }
            }
        }
    }

    private func subscriptionCard(_ source: MihomoProxySource) -> some View {
        let isExpanded = expandedSourceIds.contains(source.id)
        let isRefreshing = viewModel.refreshingSourceIds.contains(source.id)
        let leafNodes = source.leafNodes
        let groups = source.groupNodes
        let activeGroupName = selectedGroupBySource[source.id] ?? ""
        let activeGroup = groups.first(where: { $0.name == activeGroupName })
        let sortOrder = nodeSortBySource[source.id] ?? .defaultOrder
        let visibleItems = resolvedVisibleItems(
            in: source,
            activeGroup: activeGroup,
            query: searchQuery,
            sortOrder: sortOrder
        )

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(StudioTheme.solar.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: source.kind == .subscription ? "arrow.down.to.line.compact" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StudioTheme.solar)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(source.name)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    HStack(spacing: 6) {
                        Text("\(source.kind.displayLabel) · \(leafNodes.count) 节点\(groups.isEmpty ? "" : " / \(groups.count) 分组")")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                        if let err = source.lastError, !err.isEmpty {
                            Text("· \(err)")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.amber)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(source.formattedAppUsageText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(StudioTheme.inkPrimary)
                    if let expireText = source.usage?.formattedExpireText {
                        Text(expireText)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(StudioTheme.inkMuted)
                    }
                }
                .help(
                    "仅统计本助手与 Antigravity / agy CLI 通过此订阅消耗的流量（不含比特浏览器映射与外部代理软件）"
                    + (source.usage?.formattedUsageText.map { "\n\($0)" } ?? "")
                )

                StudioPrimaryButton(title: "分配", systemImage: "arrow.right", isDisabled: source.nodes.isEmpty, compact: true) {
                    let initialNode = activeGroup?.name ?? leafNodes.first?.name ?? source.nodes.first?.name ?? ""
                    assignTarget = AssignNodeTarget(
                        source: source,
                        preselectedGroupName: activeGroup?.name ?? "",
                        preselectedNodeName: initialNode
                    )
                }

                if source.subscriptionURL != nil {
                    StudioIconButton(systemName: "arrow.clockwise", tooltip: "更新订阅", isLoading: isRefreshing, size: 28) {
                        Task { await viewModel.refreshMihomoSource(source) }
                    }
                }

                StudioIconButton(systemName: isExpanded ? "chevron.up" : "chevron.down", tooltip: isExpanded ? "收起节点" : "展开节点", size: 28) {
                    if isExpanded { expandedSourceIds.remove(source.id) } else { expandedSourceIds.insert(source.id) }
                }

                Menu {
                    Button("一键测速全部节点") {
                        expandedSourceIds.insert(source.id)
                        Task { await viewModel.testAllNodes(in: source) }
                    }
                    if source.subscriptionURL != nil {
                        Button("更新订阅") {
                            Task { await viewModel.refreshMihomoSource(source) }
                        }
                    }
                    Button("清零本工具流量统计") {
                        viewModel.resetAppTrackedTraffic(for: source)
                    }
                    Divider()
                    Button("删除此代理源", role: .destructive) {
                        viewModel.deleteMihomoSource(source)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .frame(width: 26, height: 26)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 26)
            }
            .padding(14)
            .contentShape(Rectangle())
            .onTapGesture {
                if isExpanded { expandedSourceIds.remove(source.id) } else { expandedSourceIds.insert(source.id) }
            }

            if isExpanded {
                Divider().overlay(StudioTheme.hairline)
                VStack(alignment: .leading, spacing: 10) {
                    // 1. Horizontal Group Switcher Chips (Cockpit-style Group -> Member hierarchy)
                    if !groups.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                groupChip(
                                    title: "全部节点",
                                    subtitle: "\(leafNodes.count)",
                                    isSelected: activeGroup == nil
                                ) {
                                    selectedGroupBySource[source.id] = ""
                                }

                                ForEach(groups) { grp in
                                    groupChip(
                                        title: grp.name,
                                        subtitle: grp.groupStrategyLabel,
                                        isSelected: activeGroup?.name == grp.name
                                    ) {
                                        selectedGroupBySource[source.id] = grp.name
                                    }
                                }
                            }
                            .padding(.vertical, 1)
                        }
                    }

                    // 2. Active Group Banner & Sort Toolbar
                    HStack(spacing: 8) {
                        if let activeGroup {
                            HStack(spacing: 6) {
                                Text(activeGroup.name)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StudioTheme.inkPrimary)
                                Text(activeGroup.groupStrategyLabel)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(StudioTheme.iris.opacity(0.18), in: Capsule())
                                    .foregroundStyle(StudioTheme.iris)
                                Text("\(visibleItems.count) 成员")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(StudioTheme.inkMuted)
                            }
                        } else {
                            Text("全部叶子节点（\(visibleItems.count)）")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(StudioTheme.inkSecondary)
                        }

                        Spacer()

                        // Sort Tabs (默认 / 名称 / 延迟)
                        HStack(spacing: 2) {
                            ForEach(ProxyNodeSortOrder.allCases) { opt in
                                let selected = sortOrder == opt
                                Button {
                                    nodeSortBySource[source.id] = opt
                                } label: {
                                    Text(opt.rawValue)
                                        .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3.5)
                                        .background(
                                            selected ? StudioTheme.solar.opacity(0.22) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        )
                                        .foregroundStyle(selected ? StudioTheme.amber : StudioTheme.inkSecondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .background(StudioTheme.surface.opacity(max(0.45, cardAlpha)), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(StudioTheme.hairline))

                        if let activeGroup {
                            StudioSecondaryButton(title: "设为全局分组", compact: true) {
                                viewModel.setGlobalMihomoNode(sourceId: source.id, nodeName: activeGroup.name)
                            }
                            StudioSecondaryButton(
                                title: "测速本组",
                                systemImage: "gauge.with.dots.needle.67percent",
                                isDisabled: !viewModel.mihomoStatus.isInstalled,
                                compact: true
                            ) {
                                let testable = collectLeafNodeNames(for: activeGroup, in: source)
                                Task { await viewModel.testNodes(testable, in: source, groupLabel: activeGroup.name) }
                            }
                        } else {
                            StudioSecondaryButton(
                                title: "测速全部",
                                systemImage: "gauge.with.dots.needle.67percent",
                                isDisabled: !viewModel.mihomoStatus.isInstalled,
                                compact: true
                            ) {
                                Task { await viewModel.testAllNodes(in: source) }
                            }
                        }
                    }

                    // 3. Filtered & Sorted Member Rows
                    if visibleItems.isEmpty {
                        Text("当前分组或搜索条件下暂无匹配节点")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkMuted)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 16)
                    } else {
                        LazyVStack(spacing: 6) {
                            ForEach(visibleItems) { node in
                                nodeRow(source: source, node: node, activeGroupName: activeGroup?.name ?? "")
                            }
                        }
                    }
                }
                .padding(14)
                .background(StudioTheme.cardSurface(opacity: max(0.34, cardAlpha * 0.85)))
            }
        }
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(StudioTheme.hairline))
    }

    private func groupChip(title: String, subtitle: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 11.5, weight: isSelected ? .bold : .medium))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        isSelected ? Color.black.opacity(0.20) : Color.white.opacity(0.08),
                        in: Capsule()
                    )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                isSelected ? AnyShapeStyle(StudioTheme.solarGradient) : AnyShapeStyle(StudioTheme.surface.opacity(max(0.45, cardAlpha))),
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(isSelected ? Color.clear : StudioTheme.hairlineStrong, lineWidth: 1)
            )
            .foregroundStyle(isSelected ? .black.opacity(0.9) : StudioTheme.inkPrimary)
        }
        .buttonStyle(.plain)
    }

    private func resolvedVisibleItems(
        in source: MihomoProxySource,
        activeGroup: MihomoNode?,
        query: String,
        sortOrder: ProxyNodeSortOrder
    ) -> [MihomoNode] {
        let byName = Dictionary(uniqueKeysWithValues: source.nodes.map { ($0.name, $0) })
        let base: [MihomoNode]
        if let activeGroup {
            let memberNames = activeGroup.members.isEmpty
                ? (MihomoRuntimeService.extractGroupMembers(from: source.rawConfigText, isJSON: source.configIsJSON)[activeGroup.name] ?? [])
                : activeGroup.members
            base = memberNames.compactMap { byName[$0] }.filter { !$0.isBuiltInControlNode }
        } else {
            base = source.leafNodes
        }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var filtered = base.filter { node in
            q.isEmpty
                || node.name.lowercased().contains(q)
                || node.protocolType.lowercased().contains(q)
                || source.name.lowercased().contains(q)
        }

        switch sortOrder {
        case .defaultOrder:
            break
        case .nameAsc:
            filtered.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .latencyAsc:
            filtered.sort { lhs, rhs in
                let l = (lhs.delayMs ?? Int.max) > 0 ? (lhs.delayMs ?? Int.max) : Int.max - 1
                let r = (rhs.delayMs ?? Int.max) > 0 ? (rhs.delayMs ?? Int.max) : Int.max - 1
                if l != r { return l < r }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
        return filtered
    }

    private func collectLeafNodeNames(for group: MihomoNode, in source: MihomoProxySource) -> [String] {
        let byName = Dictionary(uniqueKeysWithValues: source.nodes.map { ($0.name, $0) })
        var visited = Set<String>()
        var result: [String] = []
        var seenLeaves = Set<String>()

        func walk(_ node: MihomoNode) {
            guard !visited.contains(node.name) else { return }
            visited.insert(node.name)
            if !node.isGroup {
                if !node.isBuiltInControlNode && !seenLeaves.contains(node.name) {
                    seenLeaves.insert(node.name)
                    result.append(node.name)
                }
                return
            }
            let members = node.members.isEmpty
                ? (MihomoRuntimeService.extractGroupMembers(from: source.rawConfigText, isJSON: source.configIsJSON)[node.name] ?? [])
                : node.members
            for m in members {
                if let child = byName[m] {
                    walk(child)
                }
            }
        }
        walk(group)
        return result
    }

    private func nodeRow(source: MihomoProxySource, node: MihomoNode, activeGroupName: String) -> some View {
        let key = viewModel.nodeTestKey(sourceId: source.id, nodeName: node.name)
        let isTesting = viewModel.testingNodeKeys.contains(key)
        let isGlobal = viewModel.settings.globalMihomoSourceId == source.id && viewModel.settings.globalMihomoNodeName == node.name
        let boundCount = viewModel.accounts.filter {
            $0.proxyConfig.mode == .mihomoNode
                && $0.proxyConfig.mihomoSourceId == source.id
                && $0.proxyConfig.mihomoNodeName == node.name
        }.count

        return HStack(spacing: 10) {
            Text(node.isGroup ? node.groupStrategyLabel : node.protocolType.uppercased())
                .font(.system(size: 9.5, weight: .bold, design: node.isGroup ? .default : .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background((node.isGroup ? StudioTheme.iris : StudioTheme.solar).opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(node.isGroup ? StudioTheme.iris : StudioTheme.amber)
                .frame(minWidth: 62)

            Text(node.name)
                .font(.subheadline)
                .foregroundStyle(StudioTheme.inkPrimary)
                .lineLimit(1)
                .truncationMode(.middle)

            if isGlobal {
                Text("全局默认")
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(StudioTheme.mint.opacity(0.18), in: Capsule())
                    .foregroundStyle(StudioTheme.mint)
            }

            if boundCount > 0 {
                Text("\(boundCount) 账号")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(StudioTheme.solar.opacity(0.16), in: Capsule())
                    .foregroundStyle(StudioTheme.amber)
            }

            Spacer()

            if node.isGroup {
                StudioSecondaryButton(title: "查看成员", systemImage: "chevron.right", compact: true) {
                    selectedGroupBySource[source.id] = node.name
                }
            } else {
                if let delay = node.delayMs {
                    if delay > 0 {
                        Text("\(delay) ms")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(delay < 300 ? StudioTheme.mint : (delay < 800 ? StudioTheme.amber : StudioTheme.coral))
                            .frame(width: 58, alignment: .trailing)
                    } else {
                        Text("超时")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.coral)
                            .frame(width: 58, alignment: .trailing)
                    }
                }

                StudioSecondaryButton(title: isTesting ? "测速中" : "测速", isDisabled: isTesting, compact: true) {
                    Task { await viewModel.testMihomoNodeDelay(source: source, nodeName: node.name) }
                }
            }

            let existingMapping = viewModel.existingPortMapping(sourceId: source.id, nodeName: node.name)
            if let existingMapping {
                Button {
                    viewModel.copyBitBrowserProxy(for: existingMapping, scheme: "socks5")
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(existingMapping.enabled ? StudioTheme.mint : StudioTheme.inkMuted)
                            .frame(width: 5, height: 5)
                        Text(":\(String(existingMapping.port))")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4.5)
                    .background(StudioTheme.sky.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(StudioTheme.sky.opacity(0.4)))
                    .foregroundStyle(StudioTheme.sky)
                }
                .buttonStyle(.plain)
                .help("已映射到本地端口 \(String(existingMapping.port))，点击复制 \(existingMapping.socks5URL)")
            } else {
                StudioSecondaryButton(
                    title: "映射端口",
                    systemImage: "arrow.left.arrow.right",
                    isDisabled: !viewModel.mihomoStatus.isInstalled,
                    compact: true
                ) {
                    Task { await viewModel.addOrStartPortMapping(source: source, nodeName: node.name) }
                }
                .help("分配固定本地 Socks5/HTTP 端口并复制地址给比特浏览器")
            }

            StudioSecondaryButton(title: "设为全局", compact: true) {
                viewModel.setGlobalMihomoNode(sourceId: source.id, nodeName: node.name)
            }

            StudioPrimaryButton(title: "分配", compact: true) {
                assignTarget = AssignNodeTarget(
                    source: source,
                    preselectedGroupName: node.isGroup ? node.name : activeGroupName,
                    preselectedNodeName: node.name
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(StudioTheme.cardElevated(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairline))
    }

    private func browseAndImportLocalKernel() {
        let panel = NSOpenPanel()
        panel.title = "选择 Mihomo 官方压缩包 (.gz) 或 mihomo 可执行文件"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.importLocalMihomoKernel(from: url)
        }
    }
}

// MARK: - Add Proxy Sheet (Unified StudioTheme)

struct AddMihomoProxySheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    enum ImportTab: String, CaseIterable {
        case paste = "粘贴导入"
        case manual = "手动填写"
    }

    @State private var tab: ImportTab = .paste
    @State private var customName: String = ""
    @State private var pasteText: String = ""

    @State private var manualProtocol: String = "socks5"
    @State private var manualHost: String = ""
    @State private var manualPort: String = "7890"
    @State private var manualUsername: String = ""
    @State private var manualPassword: String = ""
    @State private var manualTLS: Bool = false

    @State private var isSubmitting: Bool = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "plus",
                title: "添加 Mihomo 代理",
                subtitle: "支持订阅链接、Clash YAML、多协议节点链接与手动节点"
            ) { dismiss() }

            VStack(alignment: .leading, spacing: 6) {
                Text("自定义名称（可选）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)
                StudioTextInput(placeholder: "自动命名，导入后可修改", text: $customName)
            }

            StudioSegmentBar(
                items: [
                    (.paste, "粘贴导入", "doc.on.clipboard"),
                    (.manual, "手动填写", "slider.horizontal.3")
                ],
                selection: $tab
            )
            .frame(width: 260)

            if tab == .paste {
                VStack(alignment: .leading, spacing: 6) {
                    Text("粘贴订阅地址、Clash/Mihomo YAML 或节点链接（vless / vmess / trojan / ss / hy2 / socks5 / http）")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    TextEditor(text: $pasteText)
                        .font(.system(size: 12.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .frame(height: 150)
                        .padding(8)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairlineStrong))
                    Text("订阅地址会自动以 Clash Meta / Verge UA 拉取节点及流量到期头，并由本地 Mihomo 内核原生解析。")
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.inkMuted)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("协议")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            Picker("", selection: $manualProtocol) {
                                Text("SOCKS5").tag("socks5")
                                Text("HTTP").tag("http")
                            }
                            .labelsHidden()
                            .frame(width: 110)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("服务器地址")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioTextInput(placeholder: "127.0.0.1 或域名", text: $manualHost, monospaced: true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("端口")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioTextInput(placeholder: "7890", text: $manualPort, monospaced: true)
                                .frame(width: 90)
                        }
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("用户名（可选）")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioTextInput(placeholder: "可选", text: $manualUsername)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("密码（可选）")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioTextInput(placeholder: "可选", text: $manualPassword, isSecure: true)
                        }
                    }

                    if manualProtocol == "http" {
                        Toggle("启用 TLS (HTTPS 代理)", isOn: $manualTLS)
                            .font(.caption)
                            .tint(StudioTheme.solar)
                    }
                }
            }

            if let errorText {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StudioTheme.coral)
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.coral)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.coral.opacity(0.35)))
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                StudioPrimaryButton(
                    title: isSubmitting ? "解析导入中..." : "导入",
                    systemImage: "square.and.arrow.down",
                    isLoading: isSubmitting
                ) {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 550)
        .background(StudioTheme.surface)
    }

    private func submit() {
        errorText = nil
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            do {
                if tab == .paste {
                    try await viewModel.addPastedOrSubscriptionProxy(
                        input: pasteText,
                        customName: customName
                    )
                } else {
                    guard let port = Int(manualPort.trimmingCharacters(in: .whitespaces)) else {
                        errorText = "端口必须是 1-65535 的整数"
                        return
                    }
                    try await viewModel.addManualMihomoNode(
                        name: customName,
                        protocolType: manualProtocol,
                        host: manualHost,
                        port: port,
                        username: manualUsername,
                        password: manualPassword,
                        useTLS: manualTLS
                    )
                }
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }
}

// MARK: - Two-Level Group -> Node Assign Sheet (Cockpit-Style Grouped Picker)

struct AssignNodeTarget: Identifiable {
    let id = UUID()
    let source: MihomoProxySource
    var preselectedGroupName: String = ""
    let preselectedNodeName: String
}

struct AssignMihomoNodeSheet: View {
    @Bindable var viewModel: AppViewModel
    let target: AssignNodeTarget
    @Environment(\.dismiss) private var dismiss

    @State private var selectedGroupName: String
    @State private var selectedNodeName: String
    @State private var groupSearch: String = ""
    @State private var nodeSearch: String = ""
    @State private var sortOrder: ProxyNodeSortOrder = .defaultOrder
    @State private var showGroupPickerPopover: Bool = false
    @State private var selectedAccountIds: Set<String>
    @State private var alsoSetGlobal: Bool = false

    init(viewModel: AppViewModel, target: AssignNodeTarget) {
        self.viewModel = viewModel
        self.target = target
        _selectedGroupName = State(initialValue: target.preselectedGroupName)
        _selectedNodeName = State(initialValue: target.preselectedNodeName)
        _selectedAccountIds = State(initialValue: Set(viewModel.accounts.map(\.id)))
    }

    private var liveSource: MihomoProxySource {
        viewModel.settings.mihomoSources.first(where: { $0.id == target.source.id }) ?? target.source
    }

    private var groups: [MihomoNode] {
        liveSource.groupNodes
    }

    private var activeGroup: MihomoNode? {
        guard !selectedGroupName.isEmpty else { return nil }
        return groups.first(where: { $0.name == selectedGroupName })
    }

    private var selectedNodeObject: MihomoNode? {
        liveSource.nodes.first(where: { $0.name == selectedNodeName })
    }

    private var filteredGroups: [MihomoNode] {
        let q = groupSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return groups }
        return groups.filter {
            $0.name.lowercased().contains(q) || $0.groupStrategyLabel.lowercased().contains(q)
        }
    }

    private var memberNodes: [MihomoNode] {
        let byName = Dictionary(uniqueKeysWithValues: liveSource.nodes.map { ($0.name, $0) })
        let base: [MihomoNode]
        if let grp = activeGroup {
            let names = grp.members.isEmpty
                ? (MihomoRuntimeService.extractGroupMembers(from: liveSource.rawConfigText, isJSON: liveSource.configIsJSON)[grp.name] ?? [])
                : grp.members
            base = names.compactMap { byName[$0] }.filter { !$0.isBuiltInControlNode }
        } else {
            base = liveSource.leafNodes
        }

        let q = nodeSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var list = base.filter { node in
            q.isEmpty || node.name.lowercased().contains(q) || node.protocolType.lowercased().contains(q)
        }

        switch sortOrder {
        case .defaultOrder:
            break
        case .nameAsc:
            list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .latencyAsc:
            list.sort { lhs, rhs in
                let l = (lhs.delayMs ?? Int.max) > 0 ? (lhs.delayMs ?? Int.max) : Int.max - 1
                let r = (rhs.delayMs ?? Int.max) > 0 ? (rhs.delayMs ?? Int.max) : Int.max - 1
                if l != r { return l < r }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSheetHeader(
                icon: "arrow.triangle.branch",
                title: "分配代理",
                subtitle: "按策略分组选择成员节点并批量绑定账号",
                badgeText: liveSource.name
            ) { dismiss() }

            // Current Selection Banner
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(StudioTheme.solar.opacity(0.16))
                        .frame(width: 34, height: 34)
                    Image(systemName: selectedNodeObject?.isGroup == true ? "square.stack.3d.up" : "server.rack")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StudioTheme.solar)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前选择出口")
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.inkMuted)
                    HStack(spacing: 6) {
                        Text(selectedNodeName.isEmpty ? "请选择分组或成员节点" : selectedNodeName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StudioTheme.inkPrimary)
                            .lineLimit(1)
                        if let node = selectedNodeObject {
                            Text(node.isGroup ? node.groupStrategyLabel : node.protocolType.uppercased())
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background((node.isGroup ? StudioTheme.iris : StudioTheme.solar).opacity(0.18), in: Capsule())
                                .foregroundStyle(node.isGroup ? StudioTheme.iris : StudioTheme.amber)
                        }
                    }
                }
                Spacer()
                if let delay = selectedNodeObject?.delayMs {
                    Text(delay > 0 ? "\(delay) ms" : "超时")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(delay > 0 ? (delay < 300 ? StudioTheme.mint : StudioTheme.amber) : StudioTheme.coral)
                }
            }
            .padding(11)
            .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.hairlineStrong))

            // Level 1: Group Selector + Group Speed Test
            if !groups.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 分组")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.inkSecondary)

                    HStack(spacing: 8) {
                        Button {
                            showGroupPickerPopover.toggle()
                        } label: {
                            HStack(spacing: 8) {
                                Text(activeGroup?.name ?? "全部节点")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(StudioTheme.inkPrimary)
                                    .lineLimit(1)
                                if let activeGroup {
                                    Text(activeGroup.groupStrategyLabel)
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(StudioTheme.iris.opacity(0.18), in: Capsule())
                                        .foregroundStyle(StudioTheme.iris)
                                }
                                Spacer()
                                Image(systemName: showGroupPickerPopover ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(StudioTheme.inkSecondary)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8.5)
                            .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairlineStrong))
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $showGroupPickerPopover, arrowEdge: .bottom) {
                            groupPickerPopoverContent
                                .preferredColorScheme(.dark)
                        }

                        StudioIconButton(
                            systemName: "gauge.with.dots.needle.67percent",
                            tooltip: "测速当前分组全部节点",
                            size: 34
                        ) {
                            let names = memberNodes.filter { !$0.isGroup }.map(\.name)
                            Task {
                                await viewModel.testNodes(
                                    names,
                                    in: liveSource,
                                    groupLabel: activeGroup?.name ?? liveSource.name
                                )
                            }
                        }
                    }
                }
            }

            // Level 2: Searchable & Sortable Member Node List
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(groups.isEmpty ? "1. 选择出口节点" : "2. 节点（\(memberNodes.count)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.inkSecondary)
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(ProxyNodeSortOrder.allCases) { opt in
                            let selected = sortOrder == opt
                            Button {
                                sortOrder = opt
                            } label: {
                                Text(opt.rawValue)
                                    .font(.system(size: 10.5, weight: selected ? .bold : .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(selected ? StudioTheme.solar.opacity(0.22) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                                    .foregroundStyle(selected ? StudioTheme.amber : StudioTheme.inkSecondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(2)
                    .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(StudioTheme.hairline))
                }

                StudioTextInput(placeholder: "搜索分组或节点...", text: $nodeSearch)

                ScrollView {
                    VStack(spacing: 4) {
                        if let activeGroup {
                            let isGroupChosen = selectedNodeName == activeGroup.name
                            Button {
                                selectedNodeName = activeGroup.name
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isGroupChosen ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isGroupChosen ? StudioTheme.solar : StudioTheme.inkMuted)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("直接使用分组策略：\(activeGroup.name)")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(StudioTheme.inkPrimary)
                                        Text(activeGroup.groupStrategyLabel)
                                            .font(.caption2)
                                            .foregroundStyle(StudioTheme.iris)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    isGroupChosen ? StudioTheme.solar.opacity(0.12) : StudioTheme.surfaceElevated,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isGroupChosen ? StudioTheme.solar.opacity(0.55) : StudioTheme.hairline)
                                )
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(memberNodes) { node in
                            let chosen = selectedNodeName == node.name
                            let testKey = viewModel.nodeTestKey(sourceId: liveSource.id, nodeName: node.name)
                            let isTesting = viewModel.testingNodeKeys.contains(testKey)
                            HStack(spacing: 8) {
                                Button {
                                    selectedNodeName = node.name
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(chosen ? StudioTheme.solar : StudioTheme.inkMuted)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(node.name)
                                                .font(.system(size: 12.5, weight: chosen ? .bold : .medium))
                                                .foregroundStyle(StudioTheme.inkPrimary)
                                                .lineLimit(1)
                                            Text(node.isGroup ? node.groupStrategyLabel : node.protocolType.uppercased())
                                                .font(.system(size: 10, design: node.isGroup ? .default : .monospaced))
                                                .foregroundStyle(node.isGroup ? StudioTheme.iris : StudioTheme.inkMuted)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if !node.isGroup {
                                    if let delay = node.delayMs {
                                        Text(delay > 0 ? "\(delay) ms" : "超时")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(delay > 0 ? (delay < 300 ? StudioTheme.mint : StudioTheme.amber) : StudioTheme.coral)
                                            .frame(width: 48, alignment: .trailing)
                                    } else {
                                        Text("-")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(StudioTheme.inkMuted)
                                            .frame(width: 48, alignment: .trailing)
                                    }

                                    StudioIconButton(
                                        systemName: "gauge.with.dots.needle.67percent",
                                        tooltip: "测速此节点",
                                        isLoading: isTesting,
                                        size: 24
                                    ) {
                                        Task { await viewModel.testMihomoNodeDelay(source: liveSource, nodeName: node.name) }
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .background(
                                chosen ? StudioTheme.solar.opacity(0.12) : StudioTheme.surfaceElevated,
                                in: RoundedRectangle(cornerRadius: 8)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(chosen ? StudioTheme.solar.opacity(0.55) : StudioTheme.hairline)
                            )
                        }
                    }
                    .padding(2)
                }
                .frame(height: 175)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))
            }

            // Level 3: Target Accounts Multi-Select
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(groups.isEmpty ? "2" : "3"). 绑定到账号（已选 \(selectedAccountIds.count)/\(viewModel.accounts.count)）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.inkSecondary)
                    Spacer()
                    StudioSecondaryButton(
                        title: selectedAccountIds.count == viewModel.accounts.count ? "取消全选" : "全选所有账号",
                        compact: true
                    ) {
                        if selectedAccountIds.count == viewModel.accounts.count {
                            selectedAccountIds.removeAll()
                        } else {
                            selectedAccountIds = Set(viewModel.accounts.map(\.id))
                        }
                    }
                }

                if viewModel.accounts.isEmpty {
                    Text("当前还没有账号，可勾选下方「同时设为全局默认」。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                } else {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(viewModel.accounts) { acc in
                                let checked = selectedAccountIds.contains(acc.id)
                                Button {
                                    if checked { selectedAccountIds.remove(acc.id) } else { selectedAccountIds.insert(acc.id) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(checked ? StudioTheme.solar : StudioTheme.inkMuted)
                                        AccountAvatarView(
                                            email: acc.email,
                                            notes: acc.notes,
                                            image: viewModel.avatarImage(for: acc),
                                            size: 22,
                                            cornerRadius: 6
                                        )
                                        Text(acc.email)
                                            .font(.subheadline)
                                            .foregroundStyle(StudioTheme.inkPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(ProxyResolver.displayBadge(for: acc, settings: viewModel.settings))
                                            .font(.caption2)
                                            .foregroundStyle(StudioTheme.inkMuted)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6.5)
                                    .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(checked ? StudioTheme.solar.opacity(0.4) : StudioTheme.hairline))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 145)
                }

                Toggle("同时设为全局默认出口", isOn: $alsoSetGlobal)
                    .font(.caption)
                    .tint(StudioTheme.solar)
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(
                    title: "确认分配",
                    systemImage: "checkmark",
                    isDisabled: selectedNodeName.isEmpty || (selectedAccountIds.isEmpty && !alsoSetGlobal)
                ) {
                    if !selectedAccountIds.isEmpty {
                        viewModel.assignMihomoNode(
                            sourceId: liveSource.id,
                            nodeName: selectedNodeName,
                            toAccountIds: selectedAccountIds
                        )
                    }
                    if alsoSetGlobal {
                        viewModel.setGlobalMihomoNode(sourceId: liveSource.id, nodeName: selectedNodeName)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(StudioTheme.surface)
    }

    private var groupPickerPopoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            StudioTextInput(placeholder: "搜索分组...", text: $groupSearch)

            ScrollView {
                VStack(spacing: 4) {
                    Button {
                        selectedGroupName = ""
                        showGroupPickerPopover = false
                    } label: {
                        HStack {
                            Text("全部节点")
                                .font(.subheadline.weight(selectedGroupName.isEmpty ? .bold : .medium))
                                .foregroundStyle(StudioTheme.inkPrimary)
                            Spacer()
                            Text("\(liveSource.leafNodes.count) 节点")
                                .font(.caption2)
                                .foregroundStyle(StudioTheme.inkMuted)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            selectedGroupName.isEmpty ? StudioTheme.solar.opacity(0.16) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                    }
                    .buttonStyle(.plain)

                    Divider().overlay(StudioTheme.hairline)

                    ForEach(filteredGroups) { grp in
                        let selected = selectedGroupName == grp.name
                        Button {
                            selectedGroupName = grp.name
                            // If current node isn't in the newly picked group, default to the group itself
                            let members = Set(grp.members)
                            if !members.contains(selectedNodeName) && selectedNodeName != grp.name {
                                selectedNodeName = grp.name
                            }
                            showGroupPickerPopover = false
                        } label: {
                            HStack(spacing: 8) {
                                Text(grp.name)
                                    .font(.subheadline.weight(selected ? .bold : .medium))
                                    .foregroundStyle(StudioTheme.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text(grp.groupStrategyLabel)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(StudioTheme.iris.opacity(0.16), in: Capsule())
                                    .foregroundStyle(StudioTheme.iris)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                selected ? StudioTheme.solar.opacity(0.16) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(height: 260)
        }
        .padding(12)
        .frame(width: 340)
        .background(StudioTheme.surface)
    }
}

// MARK: - Edit Fixed Local Port Mapping Sheet

struct EditLocalPortMappingSheet: View {
    @Bindable var viewModel: AppViewModel
    let mapping: LocalProxyPortMapping
    @Environment(\.dismiss) private var dismiss

    @State private var portText: String = ""
    @State private var labelText: String = ""
    @State private var errorMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSheetHeader(
                icon: "arrow.left.arrow.right.circle.fill",
                title: "编辑本地端口映射",
                subtitle: mapping.nodeName
            ) { dismiss() }

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("本地固定端口（1024–65535）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.inkSecondary)
                    StudioTextInput(placeholder: "例如 18001", text: $portText, monospaced: true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("用途备注（选填，例如：比特窗口1 · 美国）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.inkSecondary)
                    StudioTextInput(placeholder: "选填备注...", text: $labelText)
                }
            }

            if let errorMsg {
                Text(errorMsg)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.coral)
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(title: "保存并应用", systemImage: "checkmark") {
                    guard let parsed = UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
                          parsed >= 1024 else {
                        errorMsg = "请输入 1024–65535 之间的有效端口号"
                        return
                    }
                    errorMsg = nil
                    Task {
                        await viewModel.updatePortMapping(mapping, newPort: parsed, newLabel: labelText)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(StudioTheme.surface)
        .onAppear {
            portText = String(mapping.port)
            labelText = mapping.label
        }
    }
}
