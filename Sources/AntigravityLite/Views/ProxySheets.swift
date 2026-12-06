import AntigravityCore
import SwiftUI

// MARK: - Batch Uniform Proxy Assignment Sheet (Unified StudioTheme)

struct BatchProxySheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var mode: AccountProxyMode = .mihomoNode
    @State private var selectedSourceId: UUID?
    @State private var selectedNodeName: String = ""
    @State private var nodeSearch: String = ""
    @State private var customURL: String = ""
    @State private var validationError: String?

    private var selectedSource: MihomoProxySource? {
        viewModel.settings.mihomoSources.first { $0.id == selectedSourceId }
    }

    private var filteredNodes: [MihomoNode] {
        guard let source = selectedSource else { return [] }
        let q = nodeSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return source.nodes }
        return source.nodes.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "dot.radiowaves.left.and.right",
                title: "批量分配统一代理",
                subtitle: "将所选账号统一指向同一个 Mihomo 订阅节点或直连出口",
                badgeText: "已选 \(viewModel.selectedAccountIds.count) 账号"
            ) { dismiss() }

            StudioSegmentBar(
                items: AccountProxyMode.selectableModes.map { ($0, $0.displayName, nil) },
                selection: $mode
            )

            Group {
                switch mode {
                case .followGlobal:
                    Text("所有选中账号将跟随「Mihomo 代理」中设置的全局默认出口。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))

                case .direct:
                    Text("所有选中账号在刷新配额、桌面端和 CLI 启动时均强制直连（注入 --no-proxy-server 与 NO_PROXY=*）。")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))

                case .mihomoNode:
                    if viewModel.settings.mihomoSources.isEmpty {
                        HStack {
                            Text("尚未添加任何 Mihomo 订阅源")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            Spacer()
                            StudioPrimaryButton(title: "前往 Mihomo 代理", compact: true) {
                                dismiss()
                                viewModel.activeSection = .proxy
                            }
                        }
                        .padding(12)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("订阅源")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StudioTheme.inkSecondary)
                                Picker("", selection: $selectedSourceId) {
                                    ForEach(viewModel.settings.mihomoSources) { src in
                                        Text("\(src.name) (\(src.leafNodes.count) 节点)").tag(Optional(src.id))
                                    }
                                }
                                .labelsHidden()
                                .onChange(of: selectedSourceId) { _, _ in
                                    selectedNodeName = selectedSource?.nodes.first?.name ?? ""
                                }
                            }

                            StudioTextInput(placeholder: "过滤节点或策略组名称...", text: $nodeSearch)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("统一出口节点")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(StudioTheme.inkSecondary)
                                Picker("", selection: $selectedNodeName) {
                                    ForEach(filteredNodes) { node in
                                        let delayStr = node.delayMs.map { $0 > 0 ? " (\($0) ms)" : " (超时)" } ?? ""
                                        let tag = node.isGroup ? "分组" : node.protocolType.uppercased()
                                        Text("[\(tag)] \(node.name)\(delayStr)")
                                            .tag(node.name)
                                    }
                                }
                                .labelsHidden()
                            }
                        }
                        .padding(12)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.hairline))
                    }

                case .custom, .preset:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("统一代理地址（支持 http://、https://、socks5://）")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                        StudioTextInput(
                            placeholder: "例如 http://127.0.0.1:7890 或 socks5://127.0.0.1:7891",
                            text: $customURL,
                            monospaced: true
                        )
                    }
                }
            }

            if let error = validationError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.coral)
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(title: "应用到所选账号", systemImage: "checkmark") {
                    applyBatch()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 510)
        .background(StudioTheme.surface)
        .onAppear {
            if let first = viewModel.settings.mihomoSources.first {
                mode = .mihomoNode
                selectedSourceId = first.id
                selectedNodeName = first.nodes.first?.name ?? ""
            } else {
                mode = .followGlobal
            }
        }
    }

    private func applyBatch() {
        validationError = nil
        switch mode {
        case .followGlobal:
            viewModel.applyBatchProxy(.followGlobal)
            dismiss()
        case .direct:
            viewModel.applyBatchProxy(.direct)
            dismiss()
        case .mihomoNode:
            guard let sourceId = selectedSourceId, !selectedNodeName.isEmpty else {
                validationError = "请先选择订阅源与出口节点"
                return
            }
            viewModel.applyBatchProxy(.mihomo(sourceId: sourceId, nodeName: selectedNodeName))
            dismiss()
        case .custom, .preset:
            guard let normalized = ProxyResolver.normalizeProxyURL(customURL) else {
                validationError = "代理地址格式无效，请输入如 http://127.0.0.1:7890 或 socks5://127.0.0.1:7891"
                return
            }
            viewModel.applyBatchProxy(AccountProxyConfig(mode: .custom, customURL: normalized))
            dismiss()
        }
    }
}

// MARK: - Single Account Edit Sheet (Unified StudioTheme)

struct AccountEditSheet: View {
    @Bindable var viewModel: AppViewModel
    let account: AntigravityAccount
    @Environment(\.dismiss) private var dismiss

    @State private var notes: String
    @State private var tagsText: String
    @State private var proxyMode: AccountProxyMode
    @State private var selectedSourceId: UUID?
    @State private var selectedNodeName: String
    @State private var nodeSearch: String = ""
    @State private var customProxyURL: String
    @State private var errorMessage: String?

    init(viewModel: AppViewModel, account: AntigravityAccount) {
        self.viewModel = viewModel
        self.account = account
        _notes = State(initialValue: account.notes ?? "")
        _tagsText = State(initialValue: account.tags.joined(separator: ", "))
        let initialMode: AccountProxyMode = account.proxyConfig.mode == .preset ? .followGlobal : account.proxyConfig.mode
        _proxyMode = State(initialValue: initialMode)
        let defaultSource = account.proxyConfig.mihomoSourceId ?? viewModel.settings.mihomoSources.first?.id
        _selectedSourceId = State(initialValue: defaultSource)
        let defaultNode = account.proxyConfig.mihomoNodeName
            ?? viewModel.settings.mihomoSources.first(where: { $0.id == defaultSource })?.nodes.first?.name
            ?? ""
        _selectedNodeName = State(initialValue: defaultNode)
        _customProxyURL = State(initialValue: account.proxyConfig.customURL ?? "")
    }

    private var selectedSource: MihomoProxySource? {
        viewModel.settings.mihomoSources.first { $0.id == selectedSourceId }
    }

    private var filteredNodes: [MihomoNode] {
        guard let source = selectedSource else { return [] }
        let q = nodeSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return source.nodes }
        return source.nodes.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "slider.horizontal.3",
                title: "编辑账号与代理",
                subtitle: account.email
            ) { dismiss() }

            VStack(alignment: .leading, spacing: 6) {
                Text("备注")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)
                StudioTextInput(placeholder: "例如：大号 · 爬爬 / 自1 · Jay 01", text: $notes)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("标签（用逗号分隔）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)
                StudioTextInput(placeholder: "例如：主力, Pro, 美西", text: $tagsText)
            }

            Divider().overlay(StudioTheme.hairline)

            VStack(alignment: .leading, spacing: 10) {
                Text("账号专属出口代理")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StudioTheme.inkSecondary)

                StudioSegmentBar(
                    items: AccountProxyMode.selectableModes.map { ($0, $0.displayName, nil) },
                    selection: $proxyMode
                )

                if proxyMode == .mihomoNode {
                    if viewModel.settings.mihomoSources.isEmpty {
                        Text("暂无 Mihomo 订阅源，请先在顶部「Mihomo 代理」中添加或导入订阅。")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.amber)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("订阅源", selection: $selectedSourceId) {
                                ForEach(viewModel.settings.mihomoSources) { src in
                                    Text("\(src.name) (\(src.leafNodes.count))").tag(Optional(src.id))
                                }
                            }
                            .onChange(of: selectedSourceId) { _, _ in
                                selectedNodeName = selectedSource?.nodes.first?.name ?? ""
                            }

                            StudioTextInput(placeholder: "过滤节点名称...", text: $nodeSearch)

                            Picker("出口节点", selection: $selectedNodeName) {
                                ForEach(filteredNodes) { node in
                                    let delayStr = node.delayMs.map { $0 > 0 ? " (\($0) ms)" : " (超时)" } ?? ""
                                    let tag = node.isGroup ? "分组" : node.protocolType.uppercased()
                                    Text("[\(tag)] \(node.name)\(delayStr)")
                                        .tag(node.name)
                                }
                            }
                        }
                        .padding(10)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairline))
                    }
                } else if proxyMode == .custom {
                    StudioTextInput(placeholder: "http://127.0.0.1:7890", text: $customProxyURL, monospaced: true)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.coral)
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(title: "保存修改", systemImage: "checkmark") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(StudioTheme.surface)
    }

    private func save() {
        var updated = account
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
        updated.tags = tagsText
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        switch proxyMode {
        case .followGlobal:
            updated.proxyConfig = .followGlobal
        case .direct:
            updated.proxyConfig = .direct
        case .mihomoNode:
            guard let sourceId = selectedSourceId, !selectedNodeName.isEmpty else {
                errorMessage = "请选择订阅源和出口节点"
                return
            }
            updated.proxyConfig = .mihomo(sourceId: sourceId, nodeName: selectedNodeName)
        case .custom, .preset:
            guard let normalized = ProxyResolver.normalizeProxyURL(customProxyURL) else {
                errorMessage = "自定义代理地址格式无效"
                return
            }
            updated.proxyConfig = AccountProxyConfig(mode: .custom, customURL: normalized)
        }

        viewModel.updateAccount(updated)
        dismiss()
    }
}
