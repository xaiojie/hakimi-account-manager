import AntigravityCore
import SwiftUI

// MARK: - Batch Uniform Proxy Assignment Sheet

struct BatchProxySheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var mode: AccountProxyMode = .preset
    @State private var selectedPresetId: UUID?
    @State private var customURL: String = ""
    @State private var validationError: String?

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

            Text("将所选中的全部账号统一指向同一个代理节点或出口配置。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Picker("代理策略", selection: $mode) {
                ForEach(AccountProxyMode.allCases, id: \.self) { m in
                    Text(m.displayName).tag(m)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch mode {
                case .followGlobal:
                    let global = ProxyResolver.normalizeProxyURL(viewModel.settings.globalProxyURL)
                    Text(global.map { "所有选中账号将跟随全局代理：\(ProxyResolver.redactedDisplay($0))" } ?? "当前未设置全局代理，账号将跟随系统网络。")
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

                case .preset:
                    if viewModel.settings.proxyPresets.isEmpty {
                        HStack {
                            Text("尚未添加任何代理节点")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("去添加节点") {
                                dismiss()
                                viewModel.showProxyPresetsSheet = true
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(10)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        Picker("选择统一节点", selection: $selectedPresetId) {
                            ForEach(viewModel.settings.proxyPresets) { preset in
                                Text("\(preset.name) (\(ProxyResolver.redactedDisplay(preset.url)))")
                                    .tag(Optional(preset.id))
                            }
                        }
                        .onAppear {
                            if selectedPresetId == nil {
                                selectedPresetId = viewModel.settings.proxyPresets.first?.id
                            }
                        }
                    }

                case .custom:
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
        .frame(width: 480)
        .onAppear {
            if viewModel.settings.proxyPresets.isEmpty {
                mode = .custom
            } else {
                selectedPresetId = viewModel.settings.proxyPresets.first?.id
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
        case .preset:
            guard let id = selectedPresetId else {
                validationError = "请先选择一个代理节点"
                return
            }
            viewModel.applyBatchProxy(AccountProxyConfig(mode: .preset, presetId: id))
            dismiss()
        case .custom:
            guard let normalized = ProxyResolver.normalizeProxyURL(customURL) else {
                validationError = "代理地址格式无效，请输入如 http://127.0.0.1:7890 或 socks5://127.0.0.1:7891"
                return
            }
            viewModel.applyBatchProxy(AccountProxyConfig(mode: .custom, customURL: normalized))
            dismiss()
        }
    }
}

// MARK: - Proxy Presets Manager Sheet

struct ProxyPresetsSheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var newName: String = ""
    @State private var newURL: String = ""
    @State private var globalProxyURL: String = ""
    @State private var latencies: [UUID: String] = [:]
    @State private var testingIds: Set<UUID> = []
    @State private var formError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "network")
                    .font(.title3)
                    .foregroundStyle(.blue)
                Text("代理节点管理")
                    .font(.headline)
                Spacer()
                Button("完成") {
                    saveGlobalProxy()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }

            // Global Proxy
            VStack(alignment: .leading, spacing: 6) {
                Text("全局默认代理（留空则跟随系统）")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 8) {
                    TextField("例如 http://127.0.0.1:7890 或 socks5://127.0.0.1:7891", text: $globalProxyURL)
                        .textFieldStyle(.roundedBorder)
                    Button("保存全局代理") {
                        saveGlobalProxy()
                    }
                    .buttonStyle(.bordered)
                }
            }

            Divider()

            // Add Preset
            VStack(alignment: .leading, spacing: 6) {
                Text("添加可复用代理节点（可用于单账号或批量统一分配）")
                    .font(.subheadline.weight(.medium))
                HStack(spacing: 8) {
                    TextField("节点名称（如 美西 Clash）", text: $newName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                    TextField("http://127.0.0.1:7890", text: $newURL)
                        .textFieldStyle(.roundedBorder)
                    Button("添加") {
                        addPreset()
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let formError {
                    Text(formError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            // Presets List
            if viewModel.settings.proxyPresets.isEmpty {
                Text("暂无预设代理节点。添加后可在账号卡片或「批量分配代理」中一键选用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
            } else {
                List {
                    ForEach(viewModel.settings.proxyPresets) { preset in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(preset.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(ProxyResolver.redactedDisplay(preset.url))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let latency = latencies[preset.id] {
                                Text(latency)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(latency.hasSuffix("ms") ? .green : .red)
                            }
                            Button {
                                testPreset(preset)
                            } label: {
                                if testingIds.contains(preset.id) {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Text("测速")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(testingIds.contains(preset.id))

                            Button(role: .destructive) {
                                removePreset(preset)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3)
                    }
                }
                .frame(minHeight: 170, maxHeight: 240)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear {
            globalProxyURL = viewModel.settings.globalProxyURL
        }
    }

    private func saveGlobalProxy() {
        let trimmed = globalProxyURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, ProxyResolver.normalizeProxyURL(trimmed) == nil {
            formError = "全局代理格式无效（示例：http://127.0.0.1:7890）"
            return
        }
        formError = nil
        var updated = viewModel.settings
        updated.globalProxyURL = trimmed.isEmpty ? "" : (ProxyResolver.normalizeProxyURL(trimmed) ?? trimmed)
        viewModel.updateSettings(updated)
        viewModel.showToast("已保存全局代理设置")
    }

    private func addPreset() {
        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            formError = "请输入节点名称"
            return
        }
        guard let normalized = ProxyResolver.normalizeProxyURL(newURL) else {
            formError = "请输入有效的代理地址（http://、https:// 或 socks5://）"
            return
        }
        formError = nil
        var updated = viewModel.settings
        updated.proxyPresets.append(ProxyPreset(name: trimmedName, url: normalized))
        viewModel.updateSettings(updated)
        newName = ""
        newURL = ""
    }

    private func removePreset(_ preset: ProxyPreset) {
        var updated = viewModel.settings
        updated.proxyPresets.removeAll { $0.id == preset.id }
        viewModel.updateSettings(updated)
    }

    private func testPreset(_ preset: ProxyPreset) {
        testingIds.insert(preset.id)
        Task {
            defer { testingIds.remove(preset.id) }
            do {
                let ms = try await ProxyResolver.testProxyLatency(rawURL: preset.url)
                latencies[preset.id] = "\(ms) ms"
            } catch {
                latencies[preset.id] = "不可达"
            }
        }
    }
}

// MARK: - Single Account Edit Sheet (Notes, Tags, Proxy)

struct AccountEditSheet: View {
    @Bindable var viewModel: AppViewModel
    let account: AntigravityAccount
    @Environment(\.dismiss) private var dismiss

    @State private var notes: String
    @State private var tagsText: String
    @State private var proxyMode: AccountProxyMode
    @State private var selectedPresetId: UUID?
    @State private var customProxyURL: String
    @State private var errorMessage: String?

    init(viewModel: AppViewModel, account: AntigravityAccount) {
        self.viewModel = viewModel
        self.account = account
        _notes = State(initialValue: account.notes ?? "")
        _tagsText = State(initialValue: account.tags.joined(separator: ", "))
        _proxyMode = State(initialValue: account.proxyConfig.mode)
        _selectedPresetId = State(initialValue: account.proxyConfig.presetId ?? viewModel.settings.proxyPresets.first?.id)
        _customProxyURL = State(initialValue: account.proxyConfig.customURL ?? "")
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
                    ForEach(AccountProxyMode.allCases, id: \.self) { m in
                        Text(m.displayName).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                if proxyMode == .preset {
                    if viewModel.settings.proxyPresets.isEmpty {
                        Text("暂无节点，请先在「代理管理」中添加。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Picker("节点", selection: $selectedPresetId) {
                            ForEach(viewModel.settings.proxyPresets) { preset in
                                Text("\(preset.name) (\(ProxyResolver.redactedDisplay(preset.url)))")
                                    .tag(Optional(preset.id))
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
        .frame(width: 460)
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
        case .preset:
            guard let id = selectedPresetId else {
                errorMessage = "请选择一个代理节点"
                return
            }
            updated.proxyConfig = AccountProxyConfig(mode: .preset, presetId: id)
        case .custom:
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
