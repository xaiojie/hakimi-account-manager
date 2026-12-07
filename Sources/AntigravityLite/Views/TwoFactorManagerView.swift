import AntigravityCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct TwoFactorManagerView: View {
    @Bindable var viewModel: AppViewModel

    @State private var searchQuery: String = ""
    @State private var copiedEntryId: UUID?
    @State private var deletingEntry: TwoFactorEntry?

    private let columns = [
        GridItem(.flexible(minimum: 380), spacing: 14),
        GridItem(.flexible(minimum: 380), spacing: 14)
    ]

    private var cardAlpha: Double {
        max(0.25, min(1.0, viewModel.settings.cardOpacity))
    }

    private var filteredEntries: [TwoFactorEntry] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return viewModel.twoFactorItems }
        return viewModel.twoFactorItems.filter { entry in
            if entry.issuer.lowercased().contains(q) { return true }
            if entry.label.lowercased().contains(q) { return true }
            if let notes = entry.notes?.lowercased(), notes.contains(q) { return true }
            if let acc = linkedAccount(for: entry), acc.email.lowercased().contains(q) { return true }
            return false
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            let now = context.date
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    pageHeader
                    toolbarRow

                    if viewModel.twoFactorItems.isEmpty {
                        emptyStateCard
                    } else if filteredEntries.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 26))
                                .foregroundStyle(StudioTheme.inkMuted)
                            Text("没有匹配的 2FA 验证码条目")
                                .font(.subheadline)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioSecondaryButton(title: "清空搜索", compact: true) {
                                searchQuery = ""
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 44)
                        .background(StudioTheme.surface.opacity(cardAlpha), in: RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).stroke(StudioTheme.hairline))
                    } else {
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(filteredEntries) { entry in
                                twoFactorCard(entry: entry, now: now)
                            }
                        }
                    }
                }
                .padding(.top, 20)
                .padding(.horizontal, 22)
                .padding(.bottom, 24)
            }
        }
        .background(Color.clear)
        .confirmationDialog(
            "确定删除该 2FA 验证码？",
            isPresented: Binding(
                get: { deletingEntry != nil },
                set: { if !$0 { deletingEntry = nil } }
            ),
            presenting: deletingEntry
        ) { entry in
            Button("删除 \(entry.displayTitle)", role: .destructive) {
                viewModel.deleteTwoFactorEntry(entry)
                deletingEntry = nil
            }
            Button("取消", role: .cancel) { deletingEntry = nil }
        } message: { _ in
            Text("删除前建议先复制导出 otpauth:// 链接备份，以免丢失两步验证密钥。")
        }
    }

    // MARK: - Header & Toolbar

    private var pageHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.mint.opacity(0.18))
                    .frame(width: 40, height: 40)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(StudioTheme.mint.opacity(0.36), lineWidth: 1)
                    )
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(StudioTheme.mint)
            }
            VStack(alignment: .leading, spacing: 2.5) {
                Text("2FA 两步验证中心")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(StudioTheme.inkPrimary)
                Text("本地 RFC 6238 TOTP 实时动态码，支持扫码图片导入、Google Authenticator 迁移与账号绑定快捷复制。")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(StudioTheme.hairline))
    }

    private var toolbarRow: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudioTheme.inkSecondary)
                TextField("搜索服务名、邮箱或备注...", text: $searchQuery)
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
            .frame(maxWidth: 340)

            Spacer()

            StudioSecondaryButton(title: "识别二维码图片", systemImage: "qrcode.viewfinder", compact: true) {
                importFromQRCodeImage()
            }

            StudioPrimaryButton(title: "添加 / 导入 2FA", systemImage: "plus", compact: true) {
                viewModel.showAddTwoFactorSheet = true
            }
        }
    }

    // MARK: - TOTP Card

    private func twoFactorCard(entry: TwoFactorEntry, now: Date) -> some View {
        let totp = TwoFactorService.generateCode(for: entry, at: now)
        let linked = linkedAccount(for: entry)
        let remaining = totp?.remainingSeconds ?? 0
        let progress = totp?.progress ?? 0
        let timerColor: Color = remaining <= 5 ? StudioTheme.coral : (remaining <= 10 ? StudioTheme.amber : StudioTheme.mint)
        let justCopied = copiedEntryId == entry.id

        return VStack(alignment: .leading, spacing: 12) {
            // Identity Row
            HStack(spacing: 10) {
                if let linked {
                    AccountAvatarView(
                        email: linked.email,
                        notes: linked.notes,
                        image: viewModel.avatarImage(for: linked),
                        size: 36,
                        cornerRadius: 10,
                        ringColor: StudioTheme.mint.opacity(0.75),
                        ringWidth: 1.4
                    )
                } else {
                    AccountAvatarView(
                        email: entry.issuer.isEmpty ? entry.label : entry.issuer,
                        notes: entry.issuer,
                        image: nil,
                        size: 36,
                        cornerRadius: 10
                    )
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(entry.issuer.isEmpty ? "2FA" : entry.issuer)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(StudioTheme.inkPrimary)
                            .lineLimit(1)

                        if linked != nil {
                            Text("已绑账号")
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(StudioTheme.mint.opacity(0.18), in: Capsule())
                                .foregroundStyle(StudioTheme.mint)
                        }

                        if entry.algorithm != .sha1 || entry.digits != 6 || entry.period != 30 {
                            Text("\(entry.algorithm.rawValue)·\(entry.digits)位")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.white.opacity(0.08), in: Capsule())
                                .foregroundStyle(StudioTheme.inkMuted)
                        }
                    }

                    Text(entry.label)
                        .font(.system(size: 12))
                        .foregroundStyle(StudioTheme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                // Countdown Ring
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.10), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(timerColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(remaining)")
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(timerColor)
                }
                .frame(width: 34, height: 34)
            }

            // Clickable Code Box
            Button {
                triggerCopy(entry)
            } label: {
                HStack {
                    Text(totp?.formatted ?? "密钥无效")
                        .font(.system(size: 27, weight: .bold, design: .monospaced))
                        .tracking(2.5)
                        .foregroundStyle(totp == nil ? StudioTheme.coral : StudioTheme.inkPrimary)

                    Spacer()

                    HStack(spacing: 4) {
                        Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(justCopied ? "已复制" : "点击复制")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5.5)
                    .background(
                        justCopied ? StudioTheme.mint.opacity(0.22) : StudioTheme.solar.opacity(0.16),
                        in: Capsule()
                    )
                    .foregroundStyle(justCopied ? StudioTheme.mint : StudioTheme.amber)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(StudioTheme.cardElevated(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(justCopied ? StudioTheme.mint.opacity(0.55) : StudioTheme.hairlineStrong, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

            // Footer Actions
            HStack(spacing: 8) {
                if let notes = entry.notes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkMuted)
                        .lineLimit(1)
                } else if let linked {
                    Text("绑定：\(linked.email)")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("周期 \(entry.period)s")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkMuted)
                }

                Spacer()

                StudioIconButton(systemName: "link", tooltip: "复制 otpauth:// 备份链接", size: 26) {
                    let uri = TwoFactorService.exportOtpAuthURI(for: entry)
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(uri, forType: .string)
                    viewModel.showToast("已复制 otpauth:// 备份链接")
                }

                StudioIconButton(systemName: "slider.horizontal.3", tooltip: "编辑与绑定账号", size: 26) {
                    viewModel.editingTwoFactorEntry = entry
                }

                StudioIconButton(systemName: "trash", tooltip: "删除 2FA", hoverTint: StudioTheme.coral, size: 26) {
                    deletingEntry = entry
                }
            }
        }
        .padding(14)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(justCopied ? StudioTheme.mint.opacity(0.55) : StudioTheme.hairline, lineWidth: 1)
        )
    }

    private var emptyStateCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(StudioTheme.mint.opacity(0.14))
                    .frame(width: 62, height: 62)
                Image(systemName: "lock.shield")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(StudioTheme.mint)
            }
            Text("还没有添加 2FA 两步验证器")
                .font(.headline)
            Text("支持直接粘贴 Base32 密钥、otpauth:// 链接、Google Authenticator 迁移链接，或一键识别二维码截图导入。")
                .font(.caption)
                .foregroundStyle(StudioTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            HStack(spacing: 10) {
                StudioPrimaryButton(title: "添加 / 粘贴导入", systemImage: "plus") {
                    viewModel.showAddTwoFactorSheet = true
                }
                StudioSecondaryButton(title: "选择二维码图片识别", systemImage: "qrcode.viewfinder") {
                    importFromQRCodeImage()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 20)
        .background(StudioTheme.cardSurface(opacity: cardAlpha), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(StudioTheme.hairline))
    }

    // MARK: - Helpers

    private func linkedAccount(for entry: TwoFactorEntry) -> AntigravityAccount? {
        if let id = entry.linkedAccountId,
           let acc = viewModel.accounts.first(where: { $0.id == id }) {
            return acc
        }
        return viewModel.accounts.first(where: { $0.email.caseInsensitiveCompare(entry.label) == .orderedSame })
    }

    private func triggerCopy(_ entry: TwoFactorEntry) {
        viewModel.copyTwoFactorCode(for: entry)
        copiedEntryId = entry.id
        Task {
            try? await Task.sleep(for: .seconds(1.8))
            if copiedEntryId == entry.id {
                copiedEntryId = nil
            }
        }
    }

    private func importFromQRCodeImage() {
        let panel = NSOpenPanel()
        panel.title = "选择包含 2FA 二维码的图片（支持普通 TOTP 与 Google Authenticator 导出码）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard let image = NSImage(contentsOf: url),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            viewModel.showToast("无法读取所选图片文件", isError: true)
            return
        }

        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
            let payloads = (request.results ?? []).compactMap(\.payloadStringValue)
            guard !payloads.isEmpty else {
                viewModel.showToast("未在图片中识别到二维码，请确认二维码清晰完整", isError: true)
                return
            }
            var parsedAll: [TwoFactorEntry] = []
            for payload in payloads {
                if let entries = try? TwoFactorService.parseImportInput(payload) {
                    parsedAll.append(contentsOf: entries)
                }
            }
            guard !parsedAll.isEmpty else {
                viewModel.showToast("识别到的二维码不是有效的 2FA / TOTP 内容", isError: true)
                return
            }
            viewModel.addTwoFactorEntries(parsedAll)
        } catch {
            viewModel.showToast("识别二维码失败：\(error.localizedDescription)", isError: true)
        }
    }
}

// MARK: - Add / Batch Import 2FA Sheet

struct AddTwoFactorSheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    enum Mode: String, CaseIterable {
        case manual = "手动填写密钥"
        case batchURI = "粘贴链接 / 迁移导入"
    }

    @State private var mode: Mode = .manual
    @State private var issuer: String = "Google"
    @State private var label: String = ""
    @State private var secret: String = ""
    @State private var linkedAccountId: String = ""
    @State private var notes: String = ""
    @State private var digits: Int = 6
    @State private var period: Int = 30
    @State private var algorithm: TwoFactorAlgorithm = .sha1
    @State private var batchInput: String = ""
    @State private var errorMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "lock.shield.fill",
                title: "添加 2FA 两步验证",
                subtitle: "支持手动 Base32 密钥、otpauth:// 链接与 Google Authenticator 批量迁移"
            ) { dismiss() }

            StudioSegmentBar(
                items: [
                    (.manual, Mode.manual.rawValue, "key.fill"),
                    (.batchURI, Mode.batchURI.rawValue, "doc.on.clipboard")
                ],
                selection: $mode
            )

            if mode == .manual {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("服务名称 (Issuer)")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioTextInput(placeholder: "如 Google / GitHub", text: $issuer)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("账号名称 / 邮箱")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioTextInput(placeholder: "如 user@gmail.com", text: $label)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Base32 密钥 (Secret Key)")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                        StudioTextInput(placeholder: "粘贴 16/32 位 Base32 密钥（支持空格和短横线）", text: $secret, monospaced: true)
                    }

                    // Live preview if secret is valid
                    if let preview = previewCode {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(StudioTheme.mint)
                            Text("密钥有效 · 当前验证码：")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            Text(preview.formatted)
                                .font(.system(size: 13, weight: .bold, design: .monospaced))
                                .foregroundStyle(StudioTheme.mint)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(StudioTheme.mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                    }

                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("绑定到本软件账号（可选）")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            Picker("", selection: $linkedAccountId) {
                                Text("不绑定").tag("")
                                ForEach(viewModel.accounts) { acc in
                                    Text(acc.email).tag(acc.id)
                                }
                            }
                            .labelsHidden()
                            .onChange(of: linkedAccountId) { _, newId in
                                if label.isEmpty, let acc = viewModel.accounts.first(where: { $0.id == newId }) {
                                    label = acc.email
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text("备注（可选）")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.inkSecondary)
                            StudioTextInput(placeholder: "如 主号 / 备用", text: $notes)
                        }
                    }

                    HStack(spacing: 12) {
                        Picker("位数", selection: $digits) {
                            Text("6 位").tag(6)
                            Text("8 位").tag(8)
                        }
                        .frame(width: 120)

                        Picker("算法", selection: $algorithm) {
                            ForEach(TwoFactorAlgorithm.allCases) { alg in
                                Text(alg.rawValue).tag(alg)
                            }
                        }
                        .frame(width: 140)

                        Picker("周期", selection: $period) {
                            Text("30 秒").tag(30)
                            Text("60 秒").tag(60)
                        }
                        .frame(width: 130)
                        Spacer()
                    }
                    .font(.caption)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("每行一条 otpauth://totp/... 或 Google Authenticator 导出的 otpauth-migration://offline?data=... 链接：")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    TextEditor(text: $batchInput)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(StudioTheme.inkPrimary)
                        .frame(height: 155)
                        .padding(8)
                        .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairlineStrong))
                    Text("若导入条目的邮箱与工作台已有账号一致，会自动关联以便在账号卡片一键复制验证码。")
                        .font(.caption2)
                        .foregroundStyle(StudioTheme.inkMuted)
                }
            }

            if let errorMsg {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StudioTheme.coral)
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.coral)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }

            Divider().overlay(StudioTheme.hairline)

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                StudioPrimaryButton(title: "保存添加", systemImage: "checkmark") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(StudioTheme.surface)
    }

    private var previewCode: TwoFactorCode? {
        let cleaned = TwoFactorService.normalizeBase32(secret)
        guard !cleaned.isEmpty else { return nil }
        let temp = TwoFactorEntry(
            issuer: issuer,
            label: label,
            secret: cleaned,
            digits: digits,
            period: period,
            algorithm: algorithm
        )
        return TwoFactorService.generateCode(for: temp)
    }

    private func submit() {
        errorMsg = nil
        if mode == .manual {
            let trimmedSecret = TwoFactorService.normalizeBase32(secret)
            guard TwoFactorService.decodeBase32(trimmedSecret) != nil else {
                errorMsg = "密钥格式无效：请输入合法的 Base32 字符（A-Z, 2-7）"
                return
            }
            let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanIssuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
            let entry = TwoFactorEntry(
                issuer: cleanIssuer.isEmpty ? "Google" : cleanIssuer,
                label: cleanLabel.isEmpty ? (cleanIssuer.isEmpty ? "2FA 账号" : cleanIssuer) : cleanLabel,
                secret: trimmedSecret,
                digits: digits,
                period: period,
                algorithm: algorithm,
                linkedAccountId: linkedAccountId.isEmpty ? nil : linkedAccountId,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            viewModel.addTwoFactorEntries([entry])
            dismiss()
        } else {
            do {
                let entries = try TwoFactorService.parseImportInput(batchInput)
                viewModel.addTwoFactorEntries(entries)
                dismiss()
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }
}

// MARK: - Edit 2FA Sheet

struct EditTwoFactorSheet: View {
    @Bindable var viewModel: AppViewModel
    let entry: TwoFactorEntry
    @Environment(\.dismiss) private var dismiss

    @State private var issuer: String = ""
    @State private var label: String = ""
    @State private var secret: String = ""
    @State private var linkedAccountId: String = ""
    @State private var notes: String = ""
    @State private var errorMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            StudioSheetHeader(
                icon: "slider.horizontal.3",
                title: "编辑 2FA 验证器",
                subtitle: entry.displayTitle
            ) { dismiss() }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("服务名称")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                        StudioTextInput(placeholder: "Google", text: $issuer)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("账号 / 邮箱")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                        StudioTextInput(placeholder: "user@gmail.com", text: $label)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Base32 密钥")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    StudioTextInput(placeholder: "Base32 Secret", text: $secret, monospaced: true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("绑定到本软件账号")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    Picker("", selection: $linkedAccountId) {
                        Text("不绑定").tag("")
                        ForEach(viewModel.accounts) { acc in
                            Text(acc.email).tag(acc.id)
                        }
                    }
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("备注")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    StudioTextInput(placeholder: "可选备注", text: $notes)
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
                StudioPrimaryButton(title: "保存修改", systemImage: "checkmark") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(StudioTheme.surface)
        .onAppear {
            issuer = entry.issuer
            label = entry.label
            secret = entry.secret
            linkedAccountId = entry.linkedAccountId ?? ""
            notes = entry.notes ?? ""
        }
    }

    private func save() {
        let cleaned = TwoFactorService.normalizeBase32(secret)
        guard TwoFactorService.decodeBase32(cleaned) != nil else {
            errorMsg = "无效的 Base32 密钥"
            return
        }
        var updated = entry
        updated.issuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.secret = cleaned
        updated.linkedAccountId = linkedAccountId.isEmpty ? nil : linkedAccountId
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
        viewModel.updateTwoFactorEntry(updated)
        dismiss()
    }
}
