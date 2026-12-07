import AntigravityCore
import AppKit
import SwiftUI

struct MihomoProxyManagerView: View {
    @Bindable var viewModel: AppViewModel

    @State private var searchQuery: String = ""
    @State private var expandedSourceIds: Set<UUID> = []
    @State private var showKernelDetails: Bool = true
    @State private var assignTarget: AssignNodeTarget?

    private var filteredSources: [MihomoProxySource] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return viewModel.settings.mihomoSources }
        return viewModel.settings.mihomoSources.filter { source in
            if source.name.lowercased().contains(q) { return true }
            return source.nodes.contains { $0.name.lowercased().contains(q) || $0.protocolType.lowercased().contains(q) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                pageHeader
                kernelCard
                globalDefaultBanner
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
    }

    private var pageHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.solar.opacity(0.16))
                    .frame(width: 40, height: 40)
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(StudioTheme.solar)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Mihomo 代理中心")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Text("管理 Mihomo 订阅内核、节点真实测速、全局默认出口与账号绑定。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }
            Spacer()
        }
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
        .background(StudioTheme.surface.opacity(viewModel.settings.cardOpacity), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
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
                Text("跟随系统网络（可在下方订阅节点中点「设为全局」，或点「分配 →」绑定给指定账号）")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.surface.opacity(viewModel.settings.cardOpacity), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioTheme.hairline))
    }

    // MARK: - Search & Action Row

    private var searchAndActionRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(StudioTheme.inkMuted)
                TextField("搜索订阅或节点名称...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(StudioTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))
            .frame(maxWidth: 380)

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
                    .foregroundStyle(StudioTheme.inkSecondary)
                Spacer()
                Text("展开选择节点，支持 Mihomo 真实延迟测速、分配到全部/指定账号或设为全局默认")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkMuted)
            }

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
                .background(StudioTheme.surface.opacity(viewModel.settings.cardOpacity), in: RoundedRectangle(cornerRadius: 12))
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
        let leafCount = source.leafNodes.count
        let groupCount = source.nodes.count - leafCount
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visibleNodes = source.nodes.filter {
            q.isEmpty || $0.name.lowercased().contains(q) || $0.protocolType.lowercased().contains(q) || source.name.lowercased().contains(q)
        }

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
                        Text("\(source.kind.displayLabel) · \(leafCount) 节点\(groupCount > 0 ? " / \(groupCount) 分组" : "")")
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

                if let usage = source.usage {
                    VStack(alignment: .trailing, spacing: 2) {
                        if let usedText = usage.formattedUsageText {
                            Text(usedText)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(StudioTheme.inkPrimary)
                        }
                        if let expireText = usage.formattedExpireText {
                            Text(expireText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(StudioTheme.inkMuted)
                        }
                    }
                }

                StudioPrimaryButton(title: "分配", systemImage: "arrow.right", isDisabled: source.nodes.isEmpty, compact: true) {
                    if let first = source.nodes.first {
                        assignTarget = AssignNodeTarget(source: source, preselectedNodeName: first.name)
                    }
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
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("节点与分组（\(visibleNodes.count)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StudioTheme.inkSecondary)
                        Spacer()
                        StudioSecondaryButton(
                            title: "一键测速全部",
                            systemImage: "bolt.horizontal.fill",
                            isDisabled: !viewModel.mihomoStatus.isInstalled,
                            compact: true
                        ) {
                            Task { await viewModel.testAllNodes(in: source) }
                        }
                    }

                    LazyVStack(spacing: 6) {
                        ForEach(visibleNodes) { node in
                            nodeRow(source: source, node: node)
                        }
                    }
                }
                .padding(14)
                .background(StudioTheme.surfaceWell.opacity(max(0.28, viewModel.settings.cardOpacity * 0.78)))
            }
        }
        .background(StudioTheme.surface.opacity(viewModel.settings.cardOpacity), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(StudioTheme.hairline))
    }

    private func nodeRow(source: MihomoProxySource, node: MihomoNode) -> some View {
        let key = viewModel.nodeTestKey(sourceId: source.id, nodeName: node.name)
        let isTesting = viewModel.testingNodeKeys.contains(key)
        let isGlobal = viewModel.settings.globalMihomoSourceId == source.id && viewModel.settings.globalMihomoNodeName == node.name
        let boundCount = viewModel.accounts.filter {
            $0.proxyConfig.mode == .mihomoNode
                && $0.proxyConfig.mihomoSourceId == source.id
                && $0.proxyConfig.mihomoNodeName == node.name
        }.count

        return HStack(spacing: 10) {
            Text(node.isGroup ? "分组" : node.protocolType.uppercased())
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background((node.isGroup ? StudioTheme.iris : StudioTheme.solar).opacity(0.16), in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(node.isGroup ? StudioTheme.iris : StudioTheme.amber)
                .frame(minWidth: 56)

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

            StudioSecondaryButton(title: "设为全局", compact: true) {
                viewModel.setGlobalMihomoNode(sourceId: source.id, nodeName: node.name)
            }

            StudioPrimaryButton(title: "分配", compact: true) {
                assignTarget = AssignNodeTarget(source: source, preselectedNodeName: node.name)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(StudioTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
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

// MARK: - Assign Mihomo Node to Accounts Sheet (Unified StudioTheme)

struct AssignNodeTarget: Identifiable {
    let id = UUID()
    let source: MihomoProxySource
    let preselectedNodeName: String
}

struct AssignMihomoNodeSheet: View {
    @Bindable var viewModel: AppViewModel
    let target: AssignNodeTarget
    @Environment(\.dismiss) private var dismiss

    @State private var selectedNodeName: String
    @State private var nodeSearch: String = ""
    @State private var selectedAccountIds: Set<String>
    @State private var alsoSetGlobal: Bool = false

    init(viewModel: AppViewModel, target: AssignNodeTarget) {
        self.viewModel = viewModel
        self.target = target
        _selectedNodeName = State(initialValue: target.preselectedNodeName)
        _selectedAccountIds = State(initialValue: Set(viewModel.accounts.map(\.id)))
    }

    private var filteredNodes: [MihomoNode] {
        let q = nodeSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return target.source.nodes }
        return target.source.nodes.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSheetHeader(
                icon: "arrow.triangle.branch",
                title: "分配 Mihomo 代理节点",
                subtitle: "将指定出口节点批量绑定给 Antigravity 账号",
                badgeText: target.source.name
            ) { dismiss() }

            VStack(alignment: .leading, spacing: 8) {
                Text("1. 选择出口节点")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)
                StudioTextInput(placeholder: "过滤节点或策略组名称...", text: $nodeSearch)
                Picker("", selection: $selectedNodeName) {
                    ForEach(filteredNodes) { node in
                        let delayLabel = node.delayMs.map { $0 > 0 ? " (\($0) ms)" : " (超时)" } ?? ""
                        let tag = node.isGroup ? "分组" : node.protocolType.uppercased()
                        Text("[\(tag)] \(node.name)\(delayLabel)")
                            .tag(node.name)
                    }
                }
                .labelsHidden()
            }
            .padding(12)
            .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("2. 绑定到 Antigravity 账号（已选 \(selectedAccountIds.count)/\(viewModel.accounts.count)）")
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
                                        Text(acc.email)
                                            .font(.subheadline)
                                            .foregroundStyle(StudioTheme.inkPrimary)
                                        Spacer()
                                        Text(ProxyResolver.displayBadge(for: acc, settings: viewModel.settings))
                                            .font(.caption2)
                                            .foregroundStyle(StudioTheme.inkMuted)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 7))
                                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(checked ? StudioTheme.solar.opacity(0.4) : StudioTheme.hairline))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 185)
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
                            sourceId: target.source.id,
                            nodeName: selectedNodeName,
                            toAccountIds: selectedAccountIds
                        )
                    }
                    if alsoSetGlobal {
                        viewModel.setGlobalMihomoNode(sourceId: target.source.id, nodeName: selectedNodeName)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 530)
        .background(StudioTheme.surface)
    }
}
