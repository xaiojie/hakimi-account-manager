import AntigravityCore
import SwiftUI

struct AccountCardView: View {
    @Bindable var viewModel: AppViewModel
    let account: AntigravityAccount
    let compact: Bool

    @State private var confirmDelete = false

    private var isSelected: Bool {
        viewModel.selectedAccountIds.contains(account.id)
    }

    private var isCurrent: Bool {
        viewModel.isCurrent(account)
    }

    private var isRefreshing: Bool {
        viewModel.refreshingAccountIds.contains(account.id)
    }

    private var proxyBadge: String {
        ProxyResolver.displayBadge(for: account, settings: viewModel.settings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            topRow
            if let notes = account.notes, !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(notes)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 1 : 2)
            }
            if let error = account.quotaError, !error.isEmpty {
                errorRow(error)
            }
            quotaSection
            Divider().opacity(0.6)
            footerActions
        }
        .padding(compact ? 12 : 14)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isCurrent ? Color.blue.opacity(0.75) : (isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08)),
                    lineWidth: isCurrent ? 1.5 : 1
                )
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
        .confirmationDialog("确定删除该账号？", isPresented: $confirmDelete) {
            Button("删除 \(account.email)", role: .destructive) {
                viewModel.deleteAccount(account)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅从 Antigravity Lite 本地列表中移除，不会影响你的 Cockpit Tools 数据或 Google 账号本身。")
        }
    }

    private var topRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                viewModel.toggleSelect(account.id)
            } label: {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(account.email)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if let tier = account.effectiveTier {
                        Text(tier)
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tierColor(tier).opacity(0.18), in: Capsule())
                            .foregroundStyle(tierColor(tier))
                    }

                    if isCurrent {
                        Text("当前")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.18), in: Capsule())
                            .foregroundStyle(.green)
                    }

                    if account.disabled {
                        Text("已失效")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.red.opacity(0.18), in: Capsule())
                            .foregroundStyle(.red)
                    }
                }

                HStack(spacing: 8) {
                    Label(proxyBadge, systemImage: "network")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let credits = account.quota?.creditsRemaining {
                        Label("\(credits) 积分", systemImage: "sparkles")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    ForEach(account.tags.prefix(3), id: \.self) { tag in
                        Text("#\(tag)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 4)
        }
    }

    private func errorRow(_ error: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text(error)
                .font(.caption2)
                .foregroundStyle(.orange)
                .lineLimit(2)
            Spacer()
            if error.lowercased().contains("invalid_grant") || error.contains("授权") {
                Button("重新授权") {
                    viewModel.beginOAuth(reauthorizeAccount: account)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var quotaSection: some View {
        if let quota = account.quota, !quota.groups.isEmpty {
            if compact {
                HStack(spacing: 14) {
                    ForEach(quota.groups) { group in
                        HStack(spacing: 8) {
                            Text(group.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(group.buckets) { bucket in
                                HStack(spacing: 4) {
                                    Text(bucket.windowBadge)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text("\(bucket.percentage)%")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(quotaColor(bucket.percentage))
                                }
                            }
                        }
                    }
                    Spacer()
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(quota.groups) { group in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(group.buckets) { bucket in
                                quotaBarRow(bucket)
                            }
                        }
                    }
                }
            }
        } else {
            HStack {
                Text("暂无配额快照，点击刷新即可通过 agy 查询")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .padding(.vertical, 4)
        }
    }

    private func quotaBarRow(_ bucket: QuotaBucket) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(bucket.displayName)
                    .font(.caption)
                    .foregroundStyle(.primary)
                Spacer()
                if let resetDate = bucket.resetDate {
                    Text(ISO8601DateParser.formatCountdown(to: resetDate))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text("\(bucket.percentage)%")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(quotaColor(bucket.percentage))
                    .frame(width: 36, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(quotaColor(bucket.percentage))
                        .frame(width: max(0, geo.size.width * CGFloat(bucket.percentage) / 100.0))
                }
            }
            .frame(height: 5)
        }
    }

    private var footerActions: some View {
        HStack(spacing: 6) {
            Button {
                viewModel.switchSheetAccount = account
            } label: {
                Label("切换 / 启动", systemImage: "play.circle.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                Task { await viewModel.refreshQuota(for: account) }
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
            .help("刷新配额")

            Button {
                viewModel.beginOAuth(reauthorizeAccount: account)
            } label: {
                Image(systemName: "key.radiowaves.forward")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("原地重新授权（自动带 login_hint 匹配对应 Chrome 资料）")

            Button {
                viewModel.editSheetAccount = account
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("编辑备注、标签与代理")

            Spacer()

            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("删除账号")
        }
    }

    private func quotaColor(_ pct: Int) -> Color {
        if pct >= 50 { return .green }
        if pct >= 20 { return .orange }
        return .red
    }

    private func tierColor(_ tier: String) -> Color {
        switch tier.uppercased() {
        case "ULTRA": return .purple
        case "PRO": return .blue
        default: return .gray
        }
    }
}
