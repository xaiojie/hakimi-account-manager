import AntigravityCore
import AppKit
import SwiftUI

struct UpdateSheet: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: "arrow.down.circle.fill",
                title: "发现新版本",
                subtitle: "支持经由本地代理自动下载、SHA-256 校验并无感原地替换重启",
                badgeText: viewModel.availableUpdate?.tagName
            ) {
                if !viewModel.isInstallingUpdate {
                    dismiss()
                }
            }

            if let release = viewModel.availableUpdate {
                // Version comparison strip
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("当前版本")
                            .font(.caption2)
                            .foregroundStyle(StudioTheme.inkMuted)
                        Text("v\(viewModel.currentAppVersion)")
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioTheme.inkSecondary)
                    }

                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(StudioTheme.mint)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("最新版本")
                            .font(.caption2)
                            .foregroundStyle(StudioTheme.inkMuted)
                        Text("v\(release.version)")
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioTheme.mint)
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("安装包大小")
                            .font(.caption2)
                            .foregroundStyle(StudioTheme.inkMuted)
                        Text(release.formattedSize)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioTheme.inkPrimary)
                    }
                }
                .padding(12)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(StudioTheme.hairlineStrong))

                // Release Notes
                VStack(alignment: .leading, spacing: 6) {
                    Text("更新内容")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.inkSecondary)

                    ScrollView {
                        formattedReleaseNotes(release.notes)
                            .font(.system(size: 12.5))
                            .foregroundStyle(StudioTheme.inkPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(12)
                    }
                    .frame(height: 200)
                    .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(StudioTheme.hairline))
                }

                // Live download & verify progress
                if viewModel.isInstallingUpdate {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(viewModel.updateStatusText.isEmpty ? "正在更新..." : viewModel.updateStatusText)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(StudioTheme.amber)
                            Spacer()
                            Text("\(Int(round(viewModel.updateProgress * 100)))%")
                                .font(.caption.monospacedDigit().weight(.bold))
                                .foregroundStyle(StudioTheme.amber)
                        }
                        ProgressView(value: viewModel.updateProgress)
                            .tint(StudioTheme.solar)
                    }
                    .padding(10)
                    .background(StudioTheme.solar.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.solar.opacity(0.28)))
                }

                if let err = viewModel.updateError, !err.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(StudioTheme.coral)
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(StudioTheme.coral)
                            .textSelection(.enabled)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StudioTheme.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.coral.opacity(0.35)))
                }

                Text("说明：更新过程仅替换应用本体，账号、2FA 密钥、Mihomo 订阅与壁纸设置均 100% 保留，不会关闭正在运行的 Antigravity。")
                    .font(.caption2)
                    .foregroundStyle(StudioTheme.inkMuted)

                Divider().overlay(StudioTheme.hairline)

                HStack(spacing: 8) {
                    if let url = URL(string: release.htmlURL) {
                        StudioSecondaryButton(title: "GitHub 详情", systemImage: "arrow.up.right.square", isDisabled: viewModel.isInstallingUpdate, compact: true) {
                            NSWorkspace.shared.open(url)
                        }
                    }

                    Button("跳过此版本") {
                        viewModel.skipAvailableUpdateVersion()
                    }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(StudioTheme.inkMuted)
                    .disabled(viewModel.isInstallingUpdate)

                    Spacer()

                    StudioSecondaryButton(title: "稍后提醒", isDisabled: viewModel.isInstallingUpdate) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    StudioPrimaryButton(
                        title: viewModel.isInstallingUpdate ? "正在更新..." : "立即更新并重启",
                        systemImage: "arrow.down.circle.fill",
                        isLoading: viewModel.isInstallingUpdate
                    ) {
                        Task { await viewModel.downloadAndInstallUpdate() }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            } else {
                Text("当前已是最新版本 v\(viewModel.currentAppVersion)。")
                    .font(.subheadline)
                    .foregroundStyle(StudioTheme.inkSecondary)
                HStack {
                    Spacer()
                    StudioPrimaryButton(title: "关闭") { dismiss() }
                }
            }
        }
        .padding(22)
        .frame(width: 540)
        .background(StudioTheme.surface)
    }

    @ViewBuilder
    private func formattedReleaseNotes(_ raw: String) -> some View {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Text("此版本包含功能优化与问题修复。")
        } else if let attributed = try? AttributedString(
            markdown: trimmed,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            Text(attributed)
                .lineSpacing(4)
        } else {
            Text(trimmed)
                .lineSpacing(4)
        }
    }
}
