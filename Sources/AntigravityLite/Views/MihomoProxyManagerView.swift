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
                Circle()
                    .fill(CockpitTheme.accentBlue.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: "network")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(CockpitTheme.accentBlue)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("代理管理")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(CockpitTheme.textPrimary)
                Text("基于 Mihomo 内核管理订阅源、节点测速、全局默认出口与账号绑定。")
                    .font(.caption)
                    .foregroundStyle(CockpitTheme.textSecondary)
            }
            Spacer()
        }
    }

    // MARK: - Mihomo Kernel Card (Mirrors Cockpit Tools)

    private var kernelCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.blue.opacity(0.16))
                        .frame(width: 38, height: 38)
                    Image(systemName: "cpu")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.blue)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("代理内核")
                        .font(.headline)
                    Text("Mihomo 用于运行订阅代理节点与本地端口转发。支持自动复用本机内核、在线下载或本地导入。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: viewModel.mihomoStatus.isInstalled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    Text(viewModel.mihomoStatus.isInstalled ? "已安装" : "未安装")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    (viewModel.mihomoStatus.isInstalled ? Color.green : Color.orange).opacity(0.16),
                    in: Capsule()
                )
                .foregroundStyle(viewModel.mihomoStatus.isInstalled ? .green : .orange)
            }

            if showKernelDetails {
                Divider()
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("Mihomo \(MihomoEngineManager.pinnedVersion)")
                                .font(.subheadline.weight(.semibold))
                            if let ver = viewModel.mihomoStatus.version {
                                Text("已安装: \(ver)")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                            Text("· \(viewModel.mihomoStatus.sourceDescription)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("从 GitHub 官方发布下载到应用目录，不发送账号 Token，不修改系统代理。本地导入支持 .gz 压缩包或 mihomo 可执行文件。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(viewModel.mihomoStatus.binaryPath ?? viewModel.mihomoStatus.recommendedAssetName)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer()

                    HStack(spacing: 8) {
                        Button {
                            browseAndImportLocalKernel()
                        } label: {
                            Label("本地导入", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                        .disabled(viewModel.isDownloadingMihomo)

                        Button {
                            Task { await viewModel.downloadMihomoKernel() }
                        } label: {
                            if viewModel.isDownloadingMihomo {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("\(Int(viewModel.mihomoDownloadProgress * 100))%")
                                }
                            } else {
                                Label(viewModel.mihomoStatus.isInstalled ? "重新下载" : "下载安装", systemImage: "arrow.down.circle")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(viewModel.isDownloadingMihomo)

                        Button {
                            viewModel.refreshMihomoStatus()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .help("重新检测 Mihomo 内核")

                        Button(showKernelDetails ? "收起详情" : "展开详情") {
                            showKernelDetails.toggle()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                if viewModel.isDownloadingMihomo {
                    ProgressView(value: viewModel.mihomoDownloadProgress)
                        .progressViewStyle(.linear)
                }
            } else {
                HStack {
                    Text("Mihomo \(viewModel.mihomoStatus.version ?? MihomoEngineManager.pinnedVersion) · \(viewModel.mihomoStatus.sourceDescription)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("展开详情") { showKernelDetails = true }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
            }
        }
        .padding(16)
        .background(CockpitTheme.surfacePanel.opacity(0.90), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(CockpitTheme.borderSubtle))
    }

    // MARK: - Global Default Proxy Banner

    private var globalDefaultBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "globe")
                .foregroundStyle(.blue)
            Text("全局默认出口：")
                .font(.subheadline.weight(.medium))
            if let sourceId = viewModel.settings.globalMihomoSourceId,
               let nodeName = viewModel.settings.globalMihomoNodeName,
               let src = viewModel.settings.mihomoSources.first(where: { $0.id == sourceId }) {
                Text("\(src.name) · \(nodeName)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.blue)
                Spacer()
                Button("清除全局") {
                    viewModel.setGlobalMihomoNode(sourceId: nil, nodeName: nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if let url = ProxyResolver.normalizeProxyURL(viewModel.settings.globalProxyURL) {
                Text(ProxyResolver.redactedDisplay(url))
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.blue)
                Spacer()
            } else {
                Text("跟随系统网络（可在下方订阅节点中点击「设为全局」，或直接点「分配 →」绑定给指定账号）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(CockpitTheme.surfacePanel.opacity(0.86), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(CockpitTheme.borderSubtle))
    }

    // MARK: - Search & Add Row

    private var searchAndActionRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索订阅或节点名称...", text: $searchQuery)
                    .textFieldStyle(.plain)
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(CockpitTheme.surfaceInput, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(CockpitTheme.borderSubtle))
            .frame(maxWidth: 380)

            Spacer()

            if viewModel.hasCockpitProxyImportAvailable {
                Button {
                    Task { await viewModel.importCockpitProxySources() }
                } label: {
                    if viewModel.isImportingProxySource {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("导入中...")
                        }
                    } else {
                        Label("从 Cockpit 导入订阅", systemImage: "square.and.arrow.down")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(viewModel.isImportingProxySource || !viewModel.mihomoStatus.isInstalled)
            }

            Button {
                viewModel.showAddMihomoProxySheet = true
            } label: {
                Label("添加代理", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!viewModel.mihomoStatus.isInstalled)
        }
    }

    // MARK: - Subscription Sources List

    @ViewBuilder
    private var sourcesListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(filteredSources.count) 项代理")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("展开选择节点，支持真实延迟测速、分配到全部/指定账号或设为全局默认")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            if filteredSources.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "tray")
                        .font(.system(size: 36))
                        .foregroundStyle(.secondary)
                    Text("尚未添加任何 Mihomo 订阅或代理节点")
                        .font(.headline)
                    Text("点击「从 Cockpit 导入订阅」可直接导入你现有的订阅，或点击「+ 添加代理」粘贴订阅链接 / 节点链接。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .background(CockpitTheme.surfaceCard.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(CockpitTheme.borderSubtle))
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
            // Summary Header Row (mirrors Screenshot 1 subscription card)
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.blue.opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: source.kind == .subscription ? "arrow.down.to.line.compact" : "network")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.blue)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(source.name)
                        .font(.system(size: 14.5, weight: .semibold))
                    HStack(spacing: 6) {
                        Text("\(source.kind.displayLabel) · \(leafCount) 节点\(groupCount > 0 ? " / \(groupCount) 分组" : "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let err = source.lastError, !err.isEmpty {
                            Text("· \(err)")
                                .font(.caption)
                                .foregroundStyle(.orange)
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
                                .foregroundStyle(.primary)
                        }
                        if let expireText = usage.formattedExpireText {
                            Text(expireText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Button {
                    if let first = source.leafNodes.first {
                        assignTarget = AssignNodeTarget(source: source, preselectedNodeName: first.name)
                    }
                } label: {
                    Label("分配", systemImage: "arrow.right")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(source.leafNodes.isEmpty)

                if source.subscriptionURL != nil {
                    Button {
                        Task { await viewModel.refreshMihomoSource(source) }
                    } label: {
                        if isRefreshing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isRefreshing)
                    .help("更新订阅")
                }

                Button {
                    if isExpanded {
                        expandedSourceIds.remove(source.id)
                    } else {
                        expandedSourceIds.insert(source.id)
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(isExpanded ? "收起节点" : "展开节点")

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
                        .frame(width: 22, height: 22)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 26)
            }
            .padding(14)
            .contentShape(Rectangle())
            .onTapGesture {
                if isExpanded {
                    expandedSourceIds.remove(source.id)
                } else {
                    expandedSourceIds.insert(source.id)
                }
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("节点列表（\(visibleNodes.count)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Task { await viewModel.testAllNodes(in: source) }
                        } label: {
                            Label("一键测速全部", systemImage: "bolt.horizontal.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!viewModel.mihomoStatus.isInstalled)
                    }

                    LazyVStack(spacing: 6) {
                        ForEach(visibleNodes) { node in
                            nodeRow(source: source, node: node)
                        }
                    }
                }
                .padding(14)
                .background(CockpitTheme.windowBackground.opacity(0.55))
            }
        }
        .background(CockpitTheme.surfaceCard.opacity(0.92), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(CockpitTheme.borderSubtle))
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
                .padding(.vertical, 2)
                .background((node.isGroup ? Color.indigo : Color.blue).opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(node.isGroup ? .indigo : .blue)
                .frame(minWidth: 56)

            Text(node.name)
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)

            if isGlobal {
                Text("全局默认")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.green.opacity(0.16), in: Capsule())
                    .foregroundStyle(.green)
            }

            if boundCount > 0 {
                Text("\(boundCount) 账号")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.purple.opacity(0.15), in: Capsule())
                    .foregroundStyle(.purple)
            }

            Spacer()

            if let delay = node.delayMs {
                if delay > 0 {
                    Text("\(delay) ms")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(delay < 300 ? .green : (delay < 800 ? .orange : .red))
                        .frame(width: 58, alignment: .trailing)
                } else {
                    Text("超时")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .frame(width: 58, alignment: .trailing)
                }
            }

            Button {
                Task { await viewModel.testMihomoNodeDelay(source: source, nodeName: node.name) }
            } label: {
                if isTesting {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("测速")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
            .disabled(isTesting)

            Button("设为全局") {
                viewModel.setGlobalMihomoNode(sourceId: source.id, nodeName: node.name)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button("分配") {
                assignTarget = AssignNodeTarget(source: source, preselectedNodeName: node.name)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(CockpitTheme.surfaceTile.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(CockpitTheme.borderSubtle))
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

// MARK: - Add Proxy Sheet (Mirrors Screenshot 2)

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

    // Manual fields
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
            HStack {
                Text("添加代理")
                    .font(.headline)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("自定义名称（可选）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("自动命名，导入后可修改", text: $customName)
                    .textFieldStyle(.roundedBorder)
            }

            Picker("", selection: $tab) {
                ForEach(ImportTab.allCases, id: \.self) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 220)

            if tab == .paste {
                VStack(alignment: .leading, spacing: 6) {
                    Text("粘贴订阅地址、Clash/Mihomo YAML 或节点链接（vless / vmess / trojan / ss / hy2 / socks5 / http）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $pasteText)
                        .font(.system(size: 12.5, design: .monospaced))
                        .frame(height: 150)
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))
                    Text("订阅地址会自动以 Clash Meta / Verge UA 拉取节点及流量到期头，并由本地 Mihomo 内核原生解析。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("协议")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Picker("", selection: $manualProtocol) {
                                Text("SOCKS5").tag("socks5")
                                Text("HTTP").tag("http")
                            }
                            .labelsHidden()
                            .frame(width: 120)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("服务器地址")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("127.0.0.1 或域名", text: $manualHost)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("端口")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("7890", text: $manualPort)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                        }
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("用户名（可选）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("可选", text: $manualUsername)
                                .textFieldStyle(.roundedBorder)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("密码（可选）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            SecureField("可选", text: $manualPassword)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    if manualProtocol == "http" {
                        Toggle("启用 TLS (HTTPS 代理)", isOn: $manualTLS)
                            .font(.caption)
                    }
                }
            }

            if let errorText {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button {
                    submit()
                } label: {
                    if isSubmitting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("解析导入中...")
                        }
                    } else {
                        Label("导入", systemImage: "square.and.arrow.down")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSubmitting)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 540)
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

// MARK: - Assign Mihomo Node to Accounts Sheet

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
            HStack {
                Text("分配 Mihomo 代理节点")
                    .font(.headline)
                Spacer()
                Text(target.source.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("1. 选择出口节点")
                    .font(.subheadline.weight(.medium))
                TextField("过滤节点名称...", text: $nodeSearch)
                    .textFieldStyle(.roundedBorder)
                Picker("出口节点", selection: $selectedNodeName) {
                    ForEach(filteredNodes) { node in
                        let delayLabel = node.delayMs.map { $0 > 0 ? " (\($0) ms)" : " (超时)" } ?? ""
                        Text("[\(node.protocolType.uppercased())] \(node.name)\(delayLabel)")
                            .tag(node.name)
                    }
                }
                .labelsHidden()
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("2. 选择要绑定的 Antigravity 账号（已选 \(selectedAccountIds.count)/\(viewModel.accounts.count)）")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Button(selectedAccountIds.count == viewModel.accounts.count ? "取消全选" : "全选所有账号") {
                        if selectedAccountIds.count == viewModel.accounts.count {
                            selectedAccountIds.removeAll()
                        } else {
                            selectedAccountIds = Set(viewModel.accounts.map(\.id))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                if viewModel.accounts.isEmpty {
                    Text("当前还没有账号，可勾选下方「同时设为全局默认」。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(viewModel.accounts) { acc in
                                let checked = selectedAccountIds.contains(acc.id)
                                Button {
                                    if checked {
                                        selectedAccountIds.remove(acc.id)
                                    } else {
                                        selectedAccountIds.insert(acc.id)
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                                            .foregroundStyle(checked ? Color.accentColor : .secondary)
                                        Text(acc.email)
                                            .font(.subheadline)
                                        Spacer()
                                        Text(ProxyResolver.displayBadge(for: acc, settings: viewModel.settings))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 180)
                }

                Toggle("同时设为全局默认代理", isOn: $alsoSetGlobal)
                    .font(.caption)
            }

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("确认分配") {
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
                .buttonStyle(.borderedProminent)
                .disabled(selectedNodeName.isEmpty || (selectedAccountIds.isEmpty && !alsoSetGlobal))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
    }
}
