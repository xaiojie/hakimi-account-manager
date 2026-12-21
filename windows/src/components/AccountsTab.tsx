import React, { useState } from "react";
import {
  AlertTriangle,
  ArrowUpDown,
  CheckSquare,
  Clock,
  Copy,
  Download,
  Globe,
  KeyRound,
  LayoutGrid,
  LayoutList,
  Play,
  Radio,
  RefreshCw,
  Search,
  ShieldCheck,
  SlidersHorizontal,
  Sparkles,
  Square,
  Terminal,
  Trash2,
  Upload,
  UserPlus,
  X,
  Zap,
} from "lucide-react";
import type {
  AntigravityAccount,
  AppSettings,
  ProxyExitInfo,
  ProxyFailoverSuggestion,
  ProxyRouteStats,
  RecommendedAccountCandidate,
  TokenUsageDashboardSnapshot,
  TokenUsageRangePreset,
  TwoFactorCode,
  TwoFactorEntry,
} from "../types";
import { LocalTokenSummaryBar } from "./TokenUsageTab";
import {
  AccountAvatar,
  ConfirmModal,
  extractQuotaRings,
  formatUpdatedTime,
  proxyDisplayBadge,
  QuotaRing,
  shortProxyLabel,
  StudioDropdown,
  TierBadge,
} from "./StudioUI";

export type AccountQuickFilter = "all" | "active" | "issues";
export type AccountSortBy = "default" | "quota" | "email" | "recent";
export type AccountLayoutMode = "list" | "grid";

interface Props {
  totalAccountCount: number;
  accounts: AntigravityAccount[];
  currentAccount?: AntigravityAccount;
  settings: AppSettings;
  routes: ProxyRouteStats[];
  twoFactorItems: TwoFactorEntry[];
  totpCodes: Record<string, TwoFactorCode>;
  exitInfoByAccountId: Record<string, ProxyExitInfo>;
  checkingExitIds: Set<string>;
  refreshingIds: Set<string>;
  isRefreshingAll: boolean;
  selectedIds: Set<string>;
  searchText: string;
  onSearchTextChange: (v: string) => void;
  quickFilter: AccountQuickFilter;
  onQuickFilterChange: (v: AccountQuickFilter) => void;
  sortBy: AccountSortBy;
  onSortByChange: (v: AccountSortBy) => void;
  layoutMode: AccountLayoutMode;
  onLayoutModeChange: (v: AccountLayoutMode) => void;
  recommendedBest?: RecommendedAccountCandidate | null;
  failoverSuggestion?: ProxyFailoverSuggestion | null;
  isSwitching: boolean;
  antigravityRunning: boolean;
  tokenUsage: TokenUsageDashboardSnapshot;
  tokenUsageRange: TokenUsageRangePreset;
  isLoadingTokenUsage: boolean;
  onChangeTokenUsageRange: (r: TokenUsageRangePreset) => void;
  onRefreshTokenUsage: () => void;
  onOpenTokenUsageDetails: () => void;
  onToggleSelect: (id: string) => void;
  onToggleSelectAll: () => void;
  onClearSelection: () => void;
  onOpenBatchProxy: () => void;
  onRefreshAccount: (id: string) => void;
  onRefreshSelected: () => void;
  onOpenSwitch: (acc: AntigravityAccount) => void;
  onQuickLaunch: (acc: AntigravityAccount, client: "desktop" | "cli") => void;
  onIsolatedCli: (acc: AntigravityAccount) => void;
  onSmartSwitchBest: () => void;
  onEditAccount: (acc: AntigravityAccount) => void;
  onReauthAccount: (acc: AntigravityAccount) => void;
  onDeleteAccount: (acc: AntigravityAccount) => void;
  onCopy2FA: (entry: TwoFactorEntry) => void;
  onCheckExitIp: (acc: AntigravityAccount) => void;
  onCopyProxyEnv: (port: number) => void;
  onSetAutoRefresh: (mins: number) => void;
  onApplyFailover: (s: ProxyFailoverSuggestion) => void;
  onDismissFailover: () => void;
  onAddAccount: () => void;
  onImportAccounts: () => void;
  onExportAccounts: (onlySelected: boolean) => void;
}

export const AccountsTab: React.FC<Props> = (props) => {
  const {
    totalAccountCount,
    accounts,
    currentAccount,
    settings,
    routes,
    twoFactorItems,
    exitInfoByAccountId,
    checkingExitIds,
    refreshingIds,
    selectedIds,
    recommendedBest,
    failoverSuggestion,
    layoutMode,
    antigravityRunning,
  } = props;

  const [deletingAccount, setDeletingAccount] = useState<AntigravityAccount | null>(null);

  const find2FA = (acc: AntigravityAccount) =>
    twoFactorItems.find((e) => e.linkedAccountId === acc.id) ||
    twoFactorItems.find((e) => e.label.toLowerCase() === acc.email.toLowerCase());

  const findRoute = (acc: AntigravityAccount) =>
    routes.find((r) => r.routeKey === `account:${acc.id}`) ||
    routes.find((r) => r.routeKey === "global");

  const hasCustomProxy = (acc: AntigravityAccount) =>
    acc.proxyConfig.mode !== "followGlobal" ||
    Boolean(settings.globalMihomoSourceId) ||
    Boolean(settings.globalProxyUrl.trim());

  const isCurrentLowQuota = (() => {
    if (!currentAccount?.quota) return false;
    const vals = currentAccount.quota.groups.flatMap((g) => g.buckets.map((b) => b.percentage));
    return vals.length > 0 && Math.min(...vals) <= 20;
  })();

  const allSelected =
    accounts.length > 0 && accounts.every((a) => selectedIds.has(a.id));

  // Empty workspace state (no accounts at all)
  if (totalAccountCount === 0) {
    return (
      <div
        style={{
          minHeight: "calc(100vh - 140px)",
          display: "flex",
          flexDirection: "column",
          alignItems: "center",
          justifyContent: "center",
          gap: 16,
          textAlign: "center",
        }}
      >
        <div
          style={{
            width: 70,
            height: 70,
            borderRadius: "50%",
            background: "rgba(255, 111, 48, 0.14)",
            display: "grid",
            placeItems: "center",
            color: "var(--solar)",
          }}
        >
          <Zap size={30} fill="currentColor" />
        </div>
        <h2 style={{ fontSize: 21, fontWeight: 700 }}>哈基米账号管理助手</h2>
        <p style={{ color: "var(--ink-secondary)", maxWidth: 460, lineHeight: 1.65, fontSize: 13.5 }}>
          轻量级 Antigravity 桌面端 &amp; CLI (<span className="mono">agy</span>) 账号驾驶舱，内置 Mihomo 分组代理内核与 2FA 两步验证。
        </p>
        <div style={{ display: "flex", gap: 12, marginTop: 4 }}>
          <button
            className="btn btn-primary capsule"
            style={{ padding: "9px 18px", fontSize: 13 }}
            onClick={props.onAddAccount}
          >
            <UserPlus size={14} /> Google OAuth 登录
          </button>
          <button
            className="btn btn-secondary capsule"
            style={{ padding: "9px 18px", fontSize: 13 }}
            onClick={props.onImportAccounts}
          >
            <Download size={14} /> 导入账号 JSON
          </button>
        </div>
      </div>
    );
  }

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 14 }}>
      {/* Proxy Node Failover Recovery Banner */}
      {failoverSuggestion && (
        <div
          style={{
            display: "flex",
            alignItems: "center",
            gap: 12,
            padding: "10px 14px",
            borderRadius: 11,
            background: "rgba(250, 168, 37, 0.14)",
            border: "1px solid rgba(250, 168, 37, 0.45)",
          }}
        >
          <AlertTriangle size={17} color="#faa825" style={{ flexShrink: 0 }} />
          <div style={{ flex: 1, minWidth: 0 }}>
            <div style={{ fontWeight: 700, fontSize: 12.5 }}>
              检测到节点异常：{failoverSuggestion.failedNodeName}
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2 }}>
              已从同组自动测出最快可用节点：{failoverSuggestion.suggestedNodeName}
              {failoverSuggestion.suggestedDelayMs
                ? `（${failoverSuggestion.suggestedDelayMs}ms）`
                : ""}
              {" · "}
              {failoverSuggestion.reason}
            </div>
          </div>
          <button
            className="btn btn-primary compact"
            onClick={() => props.onApplyFailover(failoverSuggestion)}
          >
            <Zap size={12} /> 一键切换并重启
          </button>
          <button className="btn-icon sz-26" onClick={props.onDismissFailover} title="忽略此提示">
            <X size={13} />
          </button>
        </div>
      )}

      {/* Local Token Summary Strip (1:1 macOS & Cockpit Tools) */}
      <LocalTokenSummaryBar
        snapshot={props.tokenUsage}
        range={props.tokenUsageRange}
        loading={props.isLoadingTokenUsage}
        onChangeRange={props.onChangeTokenUsageRange}
        onRefresh={props.onRefreshTokenUsage}
        onOpenDetails={props.onOpenTokenUsageDetails}
      />

      {/* Hero Active Account Spotlight Banner (1:1 macOS accounts.png) */}
      {currentAccount && (() => {
        const rings = extractQuotaRings(currentAccount);
        const route = findRoute(currentAccount);
        const tfa = find2FA(currentAccount);
        const exitInfo = exitInfoByAccountId[currentAccount.id];
        const checkingExit = checkingExitIds.has(currentAccount.id);
        const tier = currentAccount.quota?.subscriptionTier || currentAccount.subscriptionTier;
        const credits = currentAccount.quota?.creditsRemaining ?? 0;
        const isBoundLive = Boolean(route?.isListening && antigravityRunning);

        return (
          <div className="spotlight-wrap" style={{ marginBottom: 0 }}>
            <div className="spotlight-card">
              {/* Left Identity */}
              <div style={{ display: "flex", alignItems: "center", gap: 12, minWidth: 0, flex: 1 }}>
                <AccountAvatar
                  email={currentAccount.email}
                  notes={currentAccount.notes}
                  avatarUrl={currentAccount.avatarUrl}
                  size={46}
                  cornerRadius="circle"
                  ringColor="#2dd4a7"
                  ringWidth={2}
                />

                <div style={{ minWidth: 0, display: "flex", flexDirection: "column", gap: 4 }}>
                  <div style={{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap" }}>
                    <span
                      className="mono"
                      style={{
                        display: "inline-flex",
                        alignItems: "center",
                        gap: 4,
                        fontSize: 9.5,
                        fontWeight: 900,
                        color: "var(--mint)",
                      }}
                    >
                      <span
                        style={{
                          width: 6,
                          height: 6,
                          borderRadius: "50%",
                          background: "var(--mint)",
                          display: "inline-block",
                        }}
                      />
                      ACTIVE
                    </span>
                    <TierBadge tier={tier} />
                    {currentAccount.notes && (
                      <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
                        · {currentAccount.notes}
                      </span>
                    )}
                  </div>

                  <div
                    style={{
                      fontSize: 15,
                      fontWeight: 700,
                      color: "var(--ink-primary)",
                      overflow: "hidden",
                      textOverflow: "ellipsis",
                      whiteSpace: "nowrap",
                    }}
                  >
                    {currentAccount.email}
                  </div>

                  <div style={{ display: "flex", flexWrap: "wrap", alignItems: "center", gap: 8 }}>
                    <span
                      style={{
                        display: "inline-flex",
                        alignItems: "center",
                        gap: 4,
                        fontSize: 11,
                        color: "var(--mint)",
                      }}
                    >
                      <Radio size={11} />
                      {proxyDisplayBadge(currentAccount, settings)}
                    </span>

                    {route && route.isListening && (
                      <button
                        type="button"
                        className={`badge mono ${isBoundLive ? "badge-mint" : "badge-amber"}`}
                        style={{ border: "none", cursor: "pointer", padding: "2px 7px" }}
                        onClick={() => props.onCopyProxyEnv(route.port)}
                        title="点击复制 PowerShell 代理环境变量命令"
                      >
                        <span
                          style={{
                            width: 5,
                            height: 5,
                            borderRadius: "50%",
                            background: isBoundLive ? "var(--mint)" : "var(--amber)",
                          }}
                        />
                        127.0.0.1:{route.port}
                        {route.totalConnections > 0 ? ` · ${route.totalConnections} 连接` : ""}
                        <Copy size={9} style={{ opacity: 0.8 }} />
                      </button>
                    )}

                    <button
                      type="button"
                      className={`badge ${exitInfo?.isRestrictedRegion ? "badge-coral" : "badge-sky"}`}
                      style={{ border: "none", cursor: "pointer", padding: "2.5px 7.5px", fontSize: 10 }}
                      disabled={checkingExit}
                      onClick={() => props.onCheckExitIp(currentAccount)}
                      title="检测当前隧道真实出口 IP、国家/地区与延迟"
                    >
                      <Globe size={10} />
                      {checkingExit ? "验真中..." : exitInfo ? exitInfo.compactBadge : "出口验真"}
                    </button>

                    <span className="mono" style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                      积分 {credits.toLocaleString()}
                    </span>

                    {tfa && (
                      <button
                        type="button"
                        className="badge badge-mint"
                        style={{ border: "none", cursor: "pointer", padding: "2.5px 7.5px", fontSize: 10 }}
                        onClick={() => props.onCopy2FA(tfa)}
                        title="一键复制此账号当前 2FA 动态验证码"
                      >
                        <ShieldCheck size={10} /> 复制 2FA
                      </button>
                    )}
                  </div>
                </div>
              </div>

              {/* Center 4 Radial Quota Rings */}
              {rings.length > 0 && (
                <div style={{ display: "flex", alignItems: "center", gap: 14, flexShrink: 0 }}>
                  {rings.map((r) => (
                    <div
                      key={r.id}
                      style={{
                        display: "flex",
                        flexDirection: "column",
                        alignItems: "center",
                        gap: 4,
                      }}
                    >
                      <QuotaRing pct={r.pct} size={42} lineWidth={4} />
                      <span className="quota-label">{r.shortLabel}</span>
                      <span className="quota-countdown">{r.countdown}</span>
                    </div>
                  ))}
                </div>
              )}

              {/* Right Direct Launch Controls */}
              <div
                style={{
                  display: "flex",
                  flexDirection: "column",
                  alignItems: "flex-end",
                  gap: 7,
                  flexShrink: 0,
                }}
              >
                <button
                  className="btn btn-primary"
                  disabled={props.isSwitching}
                  onClick={() => props.onQuickLaunch(currentAccount, "desktop")}
                  style={{ minWidth: 142, padding: "7px 14px" }}
                >
                  <Play size={11} fill="currentColor" />
                  {props.isSwitching ? "启动中..." : "启动 Antigravity"}
                </button>
                <div style={{ display: "flex", gap: 6 }}>
                  {recommendedBest && (
                    <button
                      className={`btn compact ${isCurrentLowQuota ? "btn-mint" : "btn-secondary"}`}
                      style={
                        !isCurrentLowQuota
                          ? {
                              background: "rgba(255, 111, 48, 0.16)",
                              borderColor: "rgba(255, 111, 48, 0.42)",
                              color: "var(--amber)",
                            }
                          : undefined
                      }
                      disabled={props.isSwitching}
                      onClick={props.onSmartSwitchBest}
                      title={`推荐切换至：${recommendedBest.label}（最低 ${recommendedBest.minPercentage}%）· ${recommendedBest.reason}`}
                    >
                      <Sparkles size={11} /> 切满血号
                    </button>
                  )}
                  <button
                    className="btn btn-translucent compact"
                    style={{
                      background: "var(--card-elevated)",
                      borderColor: "var(--hairline-strong)",
                      padding: "5.5px 11px",
                    }}
                    disabled={props.isSwitching}
                    onClick={() => props.onQuickLaunch(currentAccount, "cli")}
                  >
                    <Terminal size={11} /> 打开 agy CLI
                  </button>
                </div>
              </div>
            </div>
          </div>
        );
      })()}

      {/* Filter, Search, Batch & Layout Strip (1:1 macOS) */}
      <div style={{ display: "flex", alignItems: "center", gap: 10, flexWrap: "wrap" }}>
        <button
          type="button"
          className="btn btn-translucent compact"
          style={{ padding: "5.5px 10px" }}
          onClick={props.onToggleSelectAll}
        >
          {allSelected ? (
            <CheckSquare size={14} color="#ff6f30" />
          ) : (
            <Square size={14} color="#d7dae2" />
          )}
          全选
        </button>

        <div className="search-box" style={{ width: 226 }}>
          <Search size={12.5} color="#d7dae2" style={{ flexShrink: 0 }} />
          <input
            placeholder="搜索邮箱、备注或标签..."
            value={props.searchText}
            onChange={(e) => props.onSearchTextChange(e.target.value)}
          />
          {props.searchText && (
            <button
              type="button"
              style={{
                background: "transparent",
                border: "none",
                color: "var(--ink-muted)",
                cursor: "pointer",
                display: "grid",
                placeItems: "center",
              }}
              onClick={() => props.onSearchTextChange("")}
            >
              <X size={12} />
            </button>
          )}
        </div>

        {/* v1.3.2 Import & Export / Batch Export right beside search box */}
        <div style={{ display: "inline-flex", alignItems: "center", gap: 6 }}>
          <button
            type="button"
            className="btn btn-translucent compact"
            style={{ padding: "5.5px 9px" }}
            onClick={props.onImportAccounts}
            title="从 JSON 文件导入或批量多选导入账号（自动合并并恢复关联 2FA）"
          >
            <Download size={11.5} />
            {selectedIds.size > 0 ? "批量导入" : "导入"}
          </button>
          <button
            type="button"
            className="btn btn-translucent compact"
            disabled={totalAccountCount === 0}
            style={
              selectedIds.size > 0
                ? {
                    padding: "5.5px 9px",
                    background: "rgba(45, 212, 167, 0.18)",
                    borderColor: "rgba(45, 212, 167, 0.45)",
                    color: "var(--mint)",
                    fontWeight: 700,
                  }
                : { padding: "5.5px 9px" }
            }
            onClick={() => props.onExportAccounts(selectedIds.size > 0)}
            title={
              selectedIds.size > 0
                ? `仅导出已勾选的 ${selectedIds.size} 个账号及关联 2FA`
                : "导出全部账号及关联 2FA 密钥为 JSON 文件"
            }
          >
            <Upload size={11.5} />
            {selectedIds.size > 0 ? `批量导出 (${selectedIds.size})` : "导出"}
          </button>
        </div>

        {/* Contextual Batch Actions */}
        {selectedIds.size > 0 && (
          <>
            <button className="btn btn-primary capsule compact" onClick={props.onOpenBatchProxy}>
              <Radio size={11.5} /> 批量代理 ({selectedIds.size})
            </button>
            <button
              className="btn btn-secondary capsule compact"
              disabled={props.isRefreshingAll}
              onClick={props.onRefreshSelected}
            >
              批量刷新
            </button>
            <button
              type="button"
              style={{
                background: "transparent",
                border: "none",
                color: "var(--ink-muted)",
                fontSize: 12,
                cursor: "pointer",
              }}
              onClick={props.onClearSelection}
            >
              取消
            </button>
          </>
        )}

        <div style={{ flex: 1 }} />

        {/* Quick Auto-Refresh Cadence Dropdown */}
        <StudioDropdown
          value={String(settings.autoRefreshMinutes)}
          variant={settings.autoRefreshMinutes > 0 ? "mint" : "card"}
          prefixIcon={<Clock size={11.5} />}
          title="后台静默自动刷新全部账号配额频率（推荐每 15 分钟）"
          renderValue={() => (
            <span className="mono" style={{ fontSize: 11.5 }}>
              {settings.autoRefreshMinutes > 0
                ? `自动 ${settings.autoRefreshMinutes}m`
                : "自动刷新: 关"}
            </span>
          )}
          options={[
            { value: "0", label: "关闭自动刷新" },
            { value: "5", label: "每 5 分钟" },
            { value: "10", label: "每 10 分钟" },
            { value: "15", label: "每 15 分钟（推荐）" },
            { value: "30", label: "每 30 分钟" },
            { value: "60", label: "每 60 分钟" },
          ]}
          onChange={(v) => props.onSetAutoRefresh(Number(v))}
        />

        {/* Quick Filter Dropdown */}
        <StudioDropdown
          value={props.quickFilter}
          options={[
            { value: "all", label: "全部" },
            { value: "active", label: "当前使用" },
            { value: "issues", label: "异常/失效" },
          ]}
          onChange={props.onQuickFilterChange}
        />

        {/* Sort Dropdown */}
        <StudioDropdown
          value={props.sortBy}
          prefixIcon={<ArrowUpDown size={11} />}
          options={[
            { value: "default", label: "默认排序" },
            { value: "quota", label: "剩余配额高→低" },
            { value: "email", label: "邮箱 A-Z" },
            { value: "recent", label: "最近切换" },
          ]}
          onChange={props.onSortByChange}
        />

        {/* Layout Toggle (Telemetry List vs 2-Column Ring Cards) */}
        <div className="layout-toggle">
          <button
            type="button"
            className={`layout-toggle-btn ${layoutMode === "list" ? "active" : ""}`}
            title="遥测列表视图（默认，一屏尽览）"
            onClick={() => props.onLayoutModeChange("list")}
          >
            <LayoutList size={13} />
          </button>
          <button
            type="button"
            className={`layout-toggle-btn ${layoutMode === "grid" ? "active" : ""}`}
            title="双列环形卡片视图"
            onClick={() => props.onLayoutModeChange("grid")}
          >
            <LayoutGrid size={13} />
          </button>
        </div>
      </div>

      {/* Empty Filter Result */}
      {accounts.length === 0 ? (
        <div
          className="card-surface"
          style={{
            padding: "46px 20px",
            display: "flex",
            flexDirection: "column",
            alignItems: "center",
            gap: 10,
          }}
        >
          <Search size={26} color="#b8bcc6" />
          <div style={{ fontSize: 13.5, color: "var(--ink-secondary)" }}>
            没有符合筛选条件的账号
          </div>
          <button
            className="btn btn-secondary compact"
            onClick={() => {
              props.onSearchTextChange("");
              props.onQuickFilterChange("all");
            }}
          >
            重置筛选
          </button>
        </div>
      ) : layoutMode === "list" ? (
        /* Mode 1: High-Density Editorial Telemetry Rows */
        <div>
          {accounts.map((acc) => {
            const isCurrent = currentAccount?.id === acc.id;
            const isSelected = selectedIds.has(acc.id);
            const isRefreshing = refreshingIds.has(acc.id);
            const rings = extractQuotaRings(acc);
            const tfa = find2FA(acc);
            const tier = acc.quota?.subscriptionTier || acc.subscriptionTier;
            const customProxy = hasCustomProxy(acc);
            const fullProxy = proxyDisplayBadge(acc, settings);

            return (
              <div
                key={acc.id}
                className={`account-row ${isCurrent ? "active" : ""} ${isSelected ? "selected" : ""}`}
              >
                <button
                  type="button"
                  style={{
                    background: "transparent",
                    border: "none",
                    cursor: "pointer",
                    display: "grid",
                    placeItems: "center",
                    padding: 2,
                  }}
                  onClick={() => props.onToggleSelect(acc.id)}
                >
                  {isSelected ? (
                    <CheckSquare size={15} color="#ff6f30" />
                  ) : (
                    <Square size={15} color="#b8bcc6" />
                  )}
                </button>

                <AccountAvatar
                  email={acc.email}
                  notes={acc.notes}
                  avatarUrl={acc.avatarUrl}
                  size={36}
                  cornerRadius={10}
                  ringColor={isCurrent ? "#2dd4a7" : undefined}
                  ringWidth={isCurrent ? 1.8 : 1.0}
                />

                <div className="account-identity">
                  <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                    <span
                      style={{
                        fontWeight: 600,
                        fontSize: 13.5,
                        color: "var(--ink-primary)",
                        overflow: "hidden",
                        textOverflow: "ellipsis",
                        whiteSpace: "nowrap",
                      }}
                    >
                      {acc.email}
                    </span>
                    {isCurrent && <span className="badge badge-mint-solid">当前</span>}
                    <TierBadge tier={tier} />
                    {acc.disabled && <span className="badge badge-coral">需重授权</span>}
                  </div>

                  <div
                    style={{
                      fontSize: 11.5,
                      color: "var(--ink-secondary)",
                      marginTop: 3,
                      display: "flex",
                      alignItems: "center",
                      gap: 8,
                      overflow: "hidden",
                    }}
                  >
                    {acc.notes && (
                      <span
                        style={{
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                          maxWidth: 130,
                          flexShrink: 0,
                        }}
                      >
                        {acc.notes}
                      </span>
                    )}

                    <button
                      type="button"
                      onClick={() => props.onEditAccount(acc)}
                      title={`当前代理：${fullProxy}（点击编辑）`}
                      style={{
                        display: "inline-flex",
                        alignItems: "center",
                        gap: 4,
                        background: "transparent",
                        border: "none",
                        padding: 0,
                        cursor: "pointer",
                        fontSize: 11,
                        color: customProxy ? "var(--mint)" : "var(--ink-muted)",
                        overflow: "hidden",
                        minWidth: 0,
                        fontFamily: "inherit",
                      }}
                    >
                      <span
                        style={{
                          width: 5,
                          height: 5,
                          borderRadius: "50%",
                          background: customProxy ? "var(--mint)" : "var(--ink-muted)",
                          flexShrink: 0,
                        }}
                      />
                      <span
                        style={{
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                        }}
                      >
                        {shortProxyLabel(acc, settings)}
                      </span>
                    </button>

                    {acc.quotaError && (
                      <span
                        style={{
                          color: "var(--amber)",
                          fontSize: 10.5,
                          whiteSpace: "nowrap",
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                        }}
                        title={acc.quotaError}
                      >
                        · {acc.quotaError}
                      </span>
                    )}
                  </div>
                </div>

                {/* Fixed-Width 4-Column Quota Strip */}
                <div className="quota-strip">
                  {rings.length > 0 ? (
                    rings.map((r) => (
                      <div key={r.id} className="quota-cell">
                        <QuotaRing pct={r.pct} size={30} lineWidth={3} />
                        <div className="quota-cell-text">
                          <span className="quota-label">{r.shortLabel}</span>
                          <span className="quota-countdown">{r.countdown}</span>
                        </div>
                      </div>
                    ))
                  ) : (
                    <div
                      style={{
                        gridColumn: "1 / -1",
                        textAlign: "center",
                        color: "var(--ink-muted)",
                        fontSize: 11.5,
                      }}
                    >
                      暂无配额
                    </div>
                  )}
                </div>

                {/* Strictly Aligned Action Buttons */}
                <div className="row-actions">
                  <button
                    className={`btn capsule ${isCurrent ? "btn-secondary" : "btn-primary"}`}
                    style={{ width: 62, padding: "5.5px 0", fontSize: 11.5 }}
                    title="选择 Antigravity 桌面端或 CLI 切号 / 启动"
                    onClick={() => props.onOpenSwitch(acc)}
                  >
                    <Play size={9.5} fill="currentColor" />
                    {isCurrent ? "启动" : "切号"}
                  </button>

                  <button
                    className="btn-icon"
                    style={{ color: "var(--sky)" }}
                    title="独立多开 agy CLI（隔离登录，不覆盖桌面端与默认 CLI）"
                    onClick={() => props.onIsolatedCli(acc)}
                  >
                    <Terminal size={12.5} />
                  </button>

                  <div className="slot-2fa">
                    {tfa && (
                      <button
                        className="btn-icon mint"
                        title="一键复制此账号当前 2FA 验证码"
                        onClick={() => props.onCopy2FA(tfa)}
                      >
                        <ShieldCheck size={13.5} />
                      </button>
                    )}
                  </div>

                  <button
                    className="btn-icon"
                    title="刷新配额"
                    disabled={isRefreshing}
                    onClick={() => props.onRefreshAccount(acc.id)}
                  >
                    <RefreshCw size={12.5} className={isRefreshing ? "spin" : ""} />
                  </button>
                  <button
                    className="btn-icon"
                    title="原地重新授权（官方 agy 统一授权）"
                    onClick={() => props.onReauthAccount(acc)}
                  >
                    <KeyRound size={12.5} />
                  </button>
                  <button
                    className="btn-icon"
                    title="编辑备注与代理节点"
                    onClick={() => props.onEditAccount(acc)}
                  >
                    <SlidersHorizontal size={12.5} />
                  </button>
                  <button
                    className="btn-icon danger"
                    title="删除账号"
                    onClick={() => setDeletingAccount(acc)}
                  >
                    <Trash2 size={12.5} />
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      ) : (
        /* Mode 2: Spacious 2-Column Studio Ring Cards */
        <div className="grid-2">
          {accounts.map((acc) => {
            const isCurrent = currentAccount?.id === acc.id;
            const isSelected = selectedIds.has(acc.id);
            const isRefreshing = refreshingIds.has(acc.id);
            const rings = extractQuotaRings(acc);
            const tfa = find2FA(acc);
            const tier = acc.quota?.subscriptionTier || acc.subscriptionTier;
            const customProxy = hasCustomProxy(acc);

            return (
              <div
                key={acc.id}
                className={`ring-card ${isCurrent ? "active" : ""} ${isSelected ? "selected" : ""}`}
              >
                <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
                  <button
                    type="button"
                    style={{
                      background: "transparent",
                      border: "none",
                      cursor: "pointer",
                      display: "grid",
                      placeItems: "center",
                    }}
                    onClick={() => props.onToggleSelect(acc.id)}
                  >
                    {isSelected ? (
                      <CheckSquare size={14.5} color="#ff6f30" />
                    ) : (
                      <Square size={14.5} color="#b8bcc6" />
                    )}
                  </button>

                  <AccountAvatar
                    email={acc.email}
                    notes={acc.notes}
                    avatarUrl={acc.avatarUrl}
                    size={36}
                    cornerRadius={10}
                    ringColor={isCurrent ? "#2dd4a7" : undefined}
                    ringWidth={isCurrent ? 1.8 : 1.0}
                  />

                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                      <span
                        style={{
                          fontWeight: 700,
                          fontSize: 13.5,
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                        }}
                      >
                        {acc.email}
                      </span>
                      {isCurrent && <span className="badge badge-mint-solid">当前</span>}
                      <TierBadge tier={tier} />
                    </div>
                    <div
                      style={{
                        display: "flex",
                        alignItems: "center",
                        gap: 8,
                        fontSize: 11.5,
                        color: "var(--ink-secondary)",
                        marginTop: 2,
                      }}
                    >
                      {acc.notes && <span>{acc.notes}</span>}
                      <span
                        style={{
                          color: customProxy ? "var(--mint)" : "var(--ink-muted)",
                          overflow: "hidden",
                          textOverflow: "ellipsis",
                          whiteSpace: "nowrap",
                        }}
                      >
                        {shortProxyLabel(acc, settings)}
                      </span>
                    </div>
                  </div>
                </div>

                {/* 4 Radial Rings Horizontal Strip */}
                {rings.length > 0 && (
                  <div className="ring-card-strip">
                    {rings.map((r) => (
                      <div
                        key={r.id}
                        style={{
                          display: "flex",
                          flexDirection: "column",
                          alignItems: "center",
                          gap: 5,
                        }}
                      >
                        <QuotaRing pct={r.pct} size={46} lineWidth={4.5} />
                        <span
                          style={{
                            fontSize: 10.5,
                            fontWeight: 600,
                            color: "var(--ink-secondary)",
                          }}
                        >
                          {r.fullLabel}
                        </span>
                        <span className="quota-countdown">{r.countdown}</span>
                      </div>
                    ))}
                  </div>
                )}

                <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8 }}>
                  <span className="mono" style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                    积分 {(acc.quota?.creditsRemaining ?? 0).toLocaleString()} · 更新{" "}
                    {formatUpdatedTime(acc.quota?.lastUpdated)}
                  </span>

                  <div className="row-actions">
                    <button
                      className="btn btn-primary capsule compact"
                      onClick={() => props.onOpenSwitch(acc)}
                    >
                      <Play size={9.5} fill="currentColor" /> 切换 / 启动
                    </button>
                    <button
                      className="btn-icon"
                      style={{ color: "var(--sky)" }}
                      title="独立多开 agy CLI（隔离登录，不覆盖桌面端与默认 CLI）"
                      onClick={() => props.onIsolatedCli(acc)}
                    >
                      <Terminal size={12.5} />
                    </button>
                    <div className="slot-2fa">
                      {tfa && (
                        <button
                          className="btn-icon mint"
                          title="一键复制 2FA 验证码"
                          onClick={() => props.onCopy2FA(tfa)}
                        >
                          <ShieldCheck size={13.5} />
                        </button>
                      )}
                    </div>
                    <button
                      className="btn-icon"
                      title="刷新配额"
                      disabled={isRefreshing}
                      onClick={() => props.onRefreshAccount(acc.id)}
                    >
                      <RefreshCw size={12.5} className={isRefreshing ? "spin" : ""} />
                    </button>
                    <button
                      className="btn-icon"
                      title="重新授权"
                      onClick={() => props.onReauthAccount(acc)}
                    >
                      <KeyRound size={12.5} />
                    </button>
                    <button
                      className="btn-icon"
                      title="编辑备注与代理"
                      onClick={() => props.onEditAccount(acc)}
                    >
                      <SlidersHorizontal size={12.5} />
                    </button>
                    <button
                      className="btn-icon danger"
                      title="删除"
                      onClick={() => setDeletingAccount(acc)}
                    >
                      <Trash2 size={12.5} />
                    </button>
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}

      {deletingAccount && (
        <ConfirmModal
          title="确定删除该账号？"
          message={`将从哈基米账号管理助手本地列表中移除 ${deletingAccount.email}，不会影响 Google 账号本身。`}
          confirmLabel={`删除 ${deletingAccount.email}`}
          onConfirm={() => props.onDeleteAccount(deletingAccount)}
          onClose={() => setDeletingAccount(null)}
        />
      )}
    </div>
  );
};
