import AntigravityCore
import AppKit
import SwiftUI

struct OAuthSheet: View {
    @Bindable var viewModel: AppViewModel
    @State private var manualInput: String = ""
    @State private var copiedLink: Bool = false

    private var isReauth: Bool {
        viewModel.oauthTargetAccount != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(
                icon: isReauth ? "key.radiowaves.forward.fill" : "person.badge.plus",
                title: isReauth ? "原地重新授权" : "Google 官方统一授权添加账号",
                subtitle: viewModel.oauthTargetAccount?.email ?? "经由官方 agy CLI 统一授权通道"
            ) {
                viewModel.cancelOAuth()
            }

            if let target = viewModel.oauthTargetAccount {
                HStack(spacing: 10) {
                    Image(systemName: "envelope.badge.shield.half.filled")
                        .foregroundStyle(StudioTheme.mint)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("目标账号：\(target.email)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(StudioTheme.inkPrimary)
                        Text("请在浏览器中登录此邮箱并同意授权，随后复制页面显示的授权码粘贴到下方提交；系统会严格核对返回邮箱，防止误覆盖其他账号。")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.mint.opacity(0.28)))
            } else {
                Text("已通过官方 agy 统一授权生成 Google 登录链接并在浏览器中打开。完成登录后，将浏览器页面显示的授权码（或完整回调链接）粘贴到下方即可完成添加。")
                    .font(.subheadline)
                    .foregroundStyle(StudioTheme.inkSecondary)
            }

            if let error = viewModel.oauthError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StudioTheme.coral)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(StudioTheme.coral)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.coral.opacity(0.35)))
            }

            if let session = viewModel.oauthSession {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .foregroundStyle(StudioTheme.mint)
                    Text("官方统一授权会话已就绪，等待粘贴浏览器授权码")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudioTheme.inkSecondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairline))

                HStack(spacing: 10) {
                    StudioSecondaryButton(title: "在浏览器打开", systemImage: "safari") {
                        NSWorkspace.shared.open(session.authURL)
                    }
                    StudioSecondaryButton(title: copiedLink ? "已复制授权链接" : "复制授权链接", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.authURL.absoluteString, forType: .string)
                        copiedLink = true
                    }
                    StudioSecondaryButton(title: "重新生成链接", systemImage: "arrow.clockwise") {
                        copiedLink = false
                        manualInput = ""
                        viewModel.beginOAuth(reauthorizeAccount: viewModel.oauthTargetAccount)
                    }
                }

                Divider().overlay(StudioTheme.hairline)

                VStack(alignment: .leading, spacing: 6) {
                    Text("粘贴浏览器显示的授权码（或完整回调 URL）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StudioTheme.inkPrimary)
                    HStack(spacing: 8) {
                        StudioTextInput(
                            placeholder: "粘贴 4/0A... 授权码或 https://antigravity.google/oauth-callback?code=...",
                            text: $manualInput,
                            monospaced: true
                        )
                        StudioPrimaryButton(
                            title: viewModel.oauthBusy ? "提交中..." : "提交授权码",
                            isLoading: viewModel.oauthBusy,
                            isDisabled: manualInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.oauthBusy
                        ) {
                            viewModel.submitManualOAuthCallback(manualInput)
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
            } else if viewModel.oauthBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在通过官方 agy CLI 生成统一授权链接...")
                        .font(.subheadline)
                        .foregroundStyle(StudioTheme.inkSecondary)
                }
                .padding(.vertical, 8)
            } else {
                HStack(spacing: 10) {
                    StudioPrimaryButton(title: "重新生成授权链接", systemImage: "arrow.clockwise") {
                        copiedLink = false
                        manualInput = ""
                        viewModel.beginOAuth(reauthorizeAccount: viewModel.oauthTargetAccount)
                    }
                }
            }

            HStack {
                Spacer()
                StudioSecondaryButton(title: "取消") {
                    viewModel.cancelOAuth()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(StudioTheme.surface)
    }
}
