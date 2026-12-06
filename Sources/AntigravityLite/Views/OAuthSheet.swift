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
                title: isReauth ? "原地重新授权" : "Google OAuth 登录添加账号",
                subtitle: viewModel.oauthTargetAccount?.email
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
                        Text("授权链接已自动附带 login_hint（自动配合 Finicky 匹配对应 Chrome 资料），并严格核对返回邮箱防止误覆盖。")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.inkSecondary)
                    }
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.mint.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(StudioTheme.mint.opacity(0.28)))
            } else {
                Text("系统已在浏览器中打开 Google 授权页。完成登录后会自动回调写入凭据。")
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
                    ProgressView().controlSize(.small)
                    Text("正在监听本地回调：\(session.redirectURI)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(StudioTheme.inkSecondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(StudioTheme.surfaceWell, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(StudioTheme.hairline))

                HStack(spacing: 10) {
                    StudioPrimaryButton(title: "重新在浏览器打开", systemImage: "safari") {
                        NSWorkspace.shared.open(session.authURL)
                    }
                    StudioSecondaryButton(title: copiedLink ? "已复制授权链接" : "复制授权链接", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.authURL.absoluteString, forType: .string)
                        copiedLink = true
                    }
                }

                Divider().overlay(StudioTheme.hairline)

                VStack(alignment: .leading, spacing: 6) {
                    Text("手动粘贴回调链接（若浏览器未自动跳回）")
                        .font(.caption)
                        .foregroundStyle(StudioTheme.inkSecondary)
                    HStack(spacing: 8) {
                        StudioTextInput(
                            placeholder: "粘贴 http://localhost:.../oauth-callback?code=... 或授权码",
                            text: $manualInput,
                            monospaced: true
                        )
                        StudioSecondaryButton(
                            title: "提交",
                            isDisabled: manualInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.oauthBusy
                        ) {
                            viewModel.submitManualOAuthCallback(manualInput)
                        }
                    }
                }
            } else if viewModel.oauthBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在准备本地 OAuth 回调服务...")
                        .font(.subheadline)
                        .foregroundStyle(StudioTheme.inkSecondary)
                }
                .padding(.vertical, 8)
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
        .frame(width: 540)
        .background(StudioTheme.surface)
    }
}
