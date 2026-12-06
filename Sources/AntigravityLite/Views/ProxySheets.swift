import AntigravityCore
import SwiftUI

// MARK: - Batch Uniform Proxy Assignment Sheet (Mihomo-Aware)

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
            HStack {
                Image(systemName: "network.badge.shield.half.filled")
                    .font(.title3)
                    .foregroundStyle(.blue)
                Text("批量分配统一代理")
                    .font(.headline)
                Spacer()
                Text("已选 \(viewModel.selectedAccountIds.count) 个账号")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }

            Text("将所选中的全部账号统一指向同一个 Mihomo 订阅节点、直连或自定义出口。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("代理策略", selection: $mode) {
                ForEach(AccountProxyMode.selectableModes, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch mode {
                case .followGlobal:
                    Text("所有选中账号将跟随「代理管理」中设置的全局默认出口。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

                case .direct:
                    Text("所有选中账号在刷新配额、桌面端和 CLI 启动时均强制直连（注入 --no-proxy-server 与 NO_PROXY=*）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

                case .mihomoNode:
                    if viewModel.settings.mihomoSources.isEmpty {
                        HStack {
                            Text("尚未添加任何 Mihomo 订阅源")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("前往代理管理") {
                                dismiss()
                                viewModel.activeSection = .proxy
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker("订阅源", selection: $selectedSourceId) {
                                ForEach(viewModel.settings.mihomoSources) { src in
                                    Text("\(src.name) (\(src.leafNodes.count) 节点)").tag(Optional(src.id))
                                }
                            }
                            .onChange(of: selectedSourceId) { _, _ in
                                selectedNodeName = selectedSource?.leafNodes.first?.name ?? ""
                            }

                            TextField("搜索节点名称...", text: $nodeSearch)
                                .textFieldStyle(.roundedBorder)

                            Picker("统一节点", selection: $selectedNodeName) {
                                ForEach(filteredNodes) { node in
                                    let delayStr = node.delayMs.map { $0 > 0 ? " (\($0) ms)" : " (超时)" } ?? ""
                                    Text("[\(node.protocolType.uppercased())] \(node.name)\(delayStr)")
                                        .tag(node.name)
                                }
                            }
                        }
                    }

                case .custom, .preset:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("统一代理地址（支持 http://、https://、socks5://）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("例如 http://127.0.0.1:7890 或 socks5://127.0.0.1:7891", text: $customURL)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            if let error = validationError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            Divider()

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("应用到所选账号") {
                    applyBatch()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500)
        .onAppear {
            if let first = viewModel.settings.mihomoSources.first {
                mode = .mihomoNode
                selectedSourceId = first.id
                selectedNodeName = first.leafNodes.first?.name ?? ""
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

// MARK: - Single Account Edit Sheet (Notes, Tags, Mihomo Node / Proxy)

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
            ?? viewModel.settings.mihomoSources.first(where: { $0.id == defaultSource })?.leafNodes.first?.name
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
            HStack {
                Text("编辑账号")
                    .font(.headline)
                Spacer()
                Text(account.email)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("备注")
                    .font(.subheadline.weight(.medium))
                TextField("例如：大号 · 爬爬 / 自1 · Jay 01", text: $notes)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("标签（用逗号分隔）")
                    .font(.subheadline.weight(.medium))
                TextField("例如：主力, Pro, 美西", text: $tagsText)
                    .textFieldStyle(.roundedBorder)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("账号专属代理")
                    .font(.subheadline.weight(.medium))
                Picker("模式", selection: $proxyMode) {
                    ForEach(AccountProxyMode.selectableModes, id: \.self) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                if proxyMode == .mihomoNode {
                    if viewModel.settings.mihomoSources.isEmpty {
                        Text("暂无 Mihomo 订阅源，请先在顶部「代理管理」中添加或导入订阅。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Picker("订阅源", selection: $selectedSourceId) {
                            ForEach(viewModel.settings.mihomoSources) { src in
                                Text("\(src.name) (\(src.leafNodes.count))").tag(Optional(src.id))
                            }
                        }
                        .onChange(of: selectedSourceId) { _, _ in
                            selectedNodeName = selectedSource?.leafNodes.first?.name ?? ""
                        }

                        TextField("搜索节点...", text: $nodeSearch)
                            .textFieldStyle(.roundedBorder)

                        Picker("出口节点", selection: $selectedNodeName) {
                            ForEach(filteredNodes) { node in
                                let delayStr = node.delayMs.map { $0 > 0 ? " (\($0) ms)" : " (超时)" } ?? ""
                                Text("[\(node.protocolType.uppercased())] \(node.name)\(delayStr)")
                                    .tag(node.name)
                            }
                        }
                    }
                } else if proxyMode == .custom {
                    TextField("http://127.0.0.1:7890", text: $customProxyURL)
                        .textFieldStyle(.roundedBorder)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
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
