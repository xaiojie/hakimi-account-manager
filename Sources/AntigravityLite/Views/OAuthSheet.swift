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
            HStack {
                Image(systemName: isReauth ? "key.radiowaves.forward.fill" : "person.badge.plus")
                    .font(.title3)
                    .foregroundStyle(.blue)
                Text(isReauth ? "原地重新授权" : "Google OAuth 登录添加账号")
                    .font(.headline)
                Spacer()
                Button {
                    viewModel.cancelOAuth()
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if let target = viewModel.oauthTargetAccount {
                HStack(spacing: 8) {
                    Image(systemName: "envelope.badge.shield.half.filled")
                        .foregroundStyle(.blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("目标账号：\(target.email)")
                            .font(.subheadline.weight(.semibold))
                        Text("授权链接已自动附带 login_hint，若已配置 Finicky 将自动路由到对应的 Chrome 个人资料；系统会严格核对登录邮箱，防止覆盖错误账号。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("系统已在浏览器中打开 Google 授权页。完成登录后会自动回调写入凭据。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if let error = viewModel.oauthError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            if let session = viewModel.oauthSession {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("正在监听本地回调：\(session.redirectURI)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }

                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.open(session.authURL)
                    } label: {
                        Label("重新在浏览器打开", systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.authURL.absoluteString, forType: .string)
                        copiedLink = true
                    } label: {
                        Label(copiedLink ? "已复制授权链接" : "复制授权链接", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                }

                Divider()

                VStack(alignment: .leading, spacing: 6) {
                    Text("手动粘贴回调链接（若浏览器无法自动跳回本地端口）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("粘贴 http://localhost:.../oauth-callback?code=... 或授权码", text: $manualInput)
                            .textFieldStyle(.roundedBorder)
                        Button("提交") {
                            viewModel.submitManualOAuthCallback(manualInput)
                        }
                        .buttonStyle(.bordered)
                        .disabled(manualInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.oauthBusy)
                    }
                }
            } else if viewModel.oauthBusy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在准备本地 OAuth 回调服务...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            }

            HStack {
                Spacer()
                Button("取消") {
                    viewModel.cancelOAuth()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 540)
    }
}
