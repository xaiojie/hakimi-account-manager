import React from "react";
import {
  CheckSquare,
  Clock,
  Copy,
  Globe,
  KeyRound,
  Play,
  RefreshCw,
  Search,
  ShieldCheck,
  SlidersHorizontal,
  Sparkles,
  Square,
  Terminal,
  Trash2,
  AlertTriangle,
  Zap,
  X,
} from "lucide-react";
import type {
  AntigravityAccount,
  AppSettings,
  ProxyExitInfo,
  ProxyFailoverSuggestion,
  ProxyRouteStats,
  RecommendedAccountCandidate,
  TwoFactorCode,
  TwoFactorEntry,
} from "../types";

interface Props {
  accounts: AntigravityAccount[];
  currentAccount?: AntigravityAccount;
  settings: AppSettings;
  routes: ProxyRouteStats[];
  twoFactorItems: TwoFactorEntry[];
  totpCodes: Record<string, TwoFactorCode>;
  exitInfoByAccountId: Record<string, ProxyExitInfo>;
  checkingExitIds: Set<string>;
  refreshingIds: Set<string>;
  selectedIds: Set<string>;
  searchText: string;
  onSearchTextChange: (v: string) => void;
  sortBy: "default" | "email" | "quota" | "recent";
  onSortByChange: (v: "default" | "email" | "quota" | "recent") => void;
  recommendedBest?: RecommendedAccountCandidate | null;
  failoverSuggestion?: ProxyFailoverSuggestion | null;
  isSwitching: boolean;
  onToggleSelect: (id: string) => void;
  onToggleSelectAll: () => void;
  onClearSelection: () => void;
  onOpenBatchProxy: () => void;
  onRefreshAccount: (id: string) => void;
  onRefreshSelected: () => void;
  onOpenSwitch: (acc: AntigravityAccount) => void;
  onQuickLaunch: (acc: AntigravityAccount, client: "desktop" | "cli") => void;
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
}

function quotaColor(pct: number): string {
  if (pct >= 50) return "#2dd4a7";
  if (pct >= 20) return "#faa825";
  return "#f5505b";
}

function QuotaRing({ pct, size = 30 }: { pct: number; size?: number }) {
  const stroke = size >= 40 ? 4 : 3;
  const r = (size - stroke) / 2;
  const c = 2 * Math.PI * r;
  const offset = c * (1 - Math.max(0, Math.min(100, pct)) / 100);
  const color = quotaColor(pct);
  return (
    <div style={{ position: "relative", width: size, height: size, flexShrink: 0 }}>
      <svg width={size} height={size} style={{ transform: "rotate(-90deg)" }}>
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke="rgba(255,255,255,0.12)"
          strokeWidth={stroke}
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={color}
          strokeWidth={stroke}
          strokeDasharray={c}
          strokeDashoffset={offset}
          strokeLinecap="round"
        />
      </svg>
      <span
        className="mono"
        style={{
          position: "absolute",
          inset: 0,
          display: "grid",
          placeItems: "center",
          fontSize: size >= 40 ? 11 : 9.5,
          fontWeight: 800,
          color: "#fbfbfd",
        }}
      >
        {pct}
      </span>
    </div>
  );
}

function formatCountdown(resetTime?: string | null): string {
  if (!resetTime) return "--";
  const ts = Date.parse(resetTime);
  if (Number.isNaN(ts)) return "--";
  const sec = Math.floor((ts - Date.now()) / 1000);
  if (sec <= 0) return "已重置";
  const d = Math.floor(sec / 86400);
  const h = Math.floor((sec % 86400) / 3600);
  const m = Math.floor((sec % 3600) / 60);
  if (d > 0) return `${d}d ${h}h`;
  if (h > 0) return `${h}h ${m}m`;
  return `${Math.max(1, m)}m`;
}

function extractRings(account: AntigravityAccount) {
  const groups = account.quota?.groups ?? [];
  const items: { id: string; label: string; pct: number; countdown: string }[] = [];
  for (const g of groups) {
    const shortG = g.name.toLowerCase().includes("claude")
      ? "Cld"
      : g.name.toLowerCase().includes("gemini")
      ? "Gem"
      : g.name.slice(0, 3);
    for (const b of g.buckets) {
      const w = b.window.toLowerCase().includes("5h")
        ? "5h"
        : b.window.toLowerCase().includes("week") || b.window.toLowerCase().includes("7d")
        ? "W"
        : b.window;
      items.push({
        id: `${g.name}-${b.id}`,
        label: `${shortG}-${w}`,
        pct: b.percentage,
        countdown: formatCountdown(b.resetTime),
      });
    }
  }
  return items.slice(0, 4);
}

function proxyLabel(account: AntigravityAccount, settings: AppSettings): string {
  switch (account.proxyConfig.mode) {
    case "direct":
      return "强制直连";
    case "custom":
      return account.proxyConfig.customUrl || "自定义代理";
    case "mihomoNode": {
      const src = settings.mihomoSources.find((s) => s.id === account.proxyConfig.mihomoSourceId);
      const node = account.proxyConfig.mihomoNodeName || "节点";
      return src ? `${src.name} · ${node}` : node;
    }
    default: {
      if (settings.globalMihomoNodeName) {
        const src = settings.mihomoSources.find((s) => s.id === settings.globalMihomoSourceId);
        return src
          ? `全局 · ${src.name} · ${settings.globalMihomoNodeName}`
          : `全局 · ${settings.globalMihomoNodeName}`;
      }
      if (settings.globalProxyUrl) return `全局 · ${settings.globalProxyUrl}`;
      return "跟随系统网络";
    }
  }
}

export const AccountsTab: React.FC<Props> = (props) => {
  const {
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
  } = props;

  const find2FA = (acc: AntigravityAccount) =>
    twoFactorItems.find((e) => e.linkedAccountId === acc.id) ||
    twoFactorItems.find((e) => e.label.toLowerCase() === acc.email.toLowerCase());

  const findRoute = (acc: AntigravityAccount) =>
    routes.find((r) => r.routeKey === `account:${acc.id}`) ||
    routes.find((r) => r.routeKey === "global");

  if (accounts.length === 0) {
    return (
      <div
        className="card-surface"
        style={{
          padding: "56px 24px",
          textAlign: "center",
          display: "flex",
          flexDirection: "column",
          alignItems: "center",
          gap: 12,
        }}
      >
        <div className="brand-badge" style={{ width: 48, height: 48, fontSize: 22 }}>
          ⚡
        </div>
        <h2 style={{ fontSize: 18 }}>还没有添加 Antigravity 账号</h2>
        <p style={{ color: "var(--ink-secondary)", maxWidth: 460, lineHeight: 1.6 }}>
          点击下方按钮通过 Google OAuth 添加账号，支持为每个账号绑定独立 Mihomo 节点、查看 4 环配额并一键启动 Antigravity Desktop 或 agy CLI。
        </p>
        <button className="btn btn-primary" onClick={props.onAddAccount}>
          + 通过 Google OAuth 添加账号
        </button>
      </div>
    );
  }

  return (
    <div>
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
            marginBottom: 12,
          }}
        >
          <AlertTriangle size={18} color="#faa825" />
          <div style={{ flex: 1 }}>
            <div style={{ fontWeight: 700, fontSize: 12.5 }}>
              检测到节点异常：{failoverSuggestion.failedNodeName}
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              已从同组自动测出最快可用节点：{failoverSuggestion.suggestedNodeName}
              {failoverSuggestion.suggestedDelayMs
                ? `（${failoverSuggestion.suggestedDelayMs}ms）`
                : ""}
              · {failoverSuggestion.reason}
            </div>
          </div>
          <button
            className="btn btn-primary"
            onClick={() => props.onApplyFailover(failoverSuggestion)}
          >
            <Zap size={13} /> 一键切换并重启
          </button>
          <button className="btn-icon" onClick={props.onDismissFailover} title="忽略">
            <X size={13} />
          </button>
        </div>
      )}

      {currentAccount && (() => {
        const rings = extractRings(currentAccount);
        const route = findRoute(currentAccount);
        const tfa = find2FA(currentAccount);
        const exitInfo = exitInfoByAccountId[currentAccount.id];
        const checkingExit = checkingExitIds.has(currentAccount.id);
        const tier = currentAccount.quota?.subscriptionTier || currentAccount.subscriptionTier;
        return (
          <div className="spotlight-card">
            <div style={{ display: "flex", alignItems: "center", gap: 12, minWidth: 0, flex: 1 }}>
              {currentAccount.avatarUrl ? (
                <img
                  src={currentAccount.avatarUrl}
                  alt=""
                  className="avatar"
                  style={{ width: 46, height: 46, border: "2px solid var(--mint)" }}
                />
              ) : (
                <div
                  className="avatar"
                  style={{ width: 46, height: 46, fontSize: 17, border: "2px solid var(--mint)" }}
                >
                  {(currentAccount.notes || currentAccount.email).slice(0, 1).toUpperCase()}
                </div>
              )}

              <div style={{ minWidth: 0 }}>
                <div style={{ display: "flex", alignItems: "center", gap: 6, marginBottom: 3 }}>
                  <span className="badge badge-mint">● ACTIVE</span>
                  {tier && <span className="badge badge-pro mono">{tier}</span>}
                  {currentAccount.notes && (
                    <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
                      · {currentAccount.notes}
                    </span>
                  )}
                </div>
                <div
                  style={{
                    fontSize: 15,
                    fontWeight: 800,
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap",
                    marginBottom: 5,
                  }}
                >
                  {currentAccount.email}
                </div>
                <div style={{ display: "flex", flexWrap: "wrap", alignItems: "center", gap: 7 }}>
                  <span style={{ fontSize: 11, color: "var(--mint)" }}>
                    ◉ {proxyLabel(currentAccount, settings)}
                  </span>
                  {route && route.isListening && (
                    <button
                      className="badge badge-mint mono"
                      style={{ border: "none", cursor: "pointer" }}
                      onClick={() => props.onCopyProxyEnv(route.port)}
                      title="点击复制终端代理环境变量"
                    >
                      127.0.0.1:{route.port} · {route.totalConnections} 连接 <Copy size={10} />
                    </button>
                  )}
                  <button
                    className={`badge ${exitInfo?.isRestrictedRegion ? "badge-coral" : "badge-sky"}`}
                    style={{ border: "none", cursor: "pointer" }}
                    disabled={checkingExit}
                    onClick={() => props.onCheckExitIp(currentAccount)}
                    title="检测当前隧道真实出口 IP 与地区"
                  >
                    <Globe size={10} />
                    {checkingExit
                      ? "验真中..."
                      : exitInfo
                      ? exitInfo.compactBadge
                      : "出口验真"}
                  </button>
                  {tfa && (
                    <button
                      className="badge badge-mint"
                      style={{ border: "none", cursor: "pointer" }}
                      onClick={() => props.onCopy2FA(tfa)}
                    >
                      <ShieldCheck size={10} /> 复制 2FA
                    </button>
                  )}
                </div>
              </div>
            </div>

            {rings.length > 0 && (
              <div style={{ display: "flex", alignItems: "center", gap: 14, flexShrink: 0 }}>
                {rings.map((r) => (
                  <div
                    key={r.id}
                    style={{
                      display: "flex",
                      flexDirection: "column",
                      alignItems: "center",
                      gap: 3,
                    }}
                  >
                    <QuotaRing pct={r.pct} size={42} />
                    <span className="quota-label">{r.label}</span>
                    <span className="quota-countdown">{r.countdown}</span>
                  </div>
                ))}
              </div>
            )}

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
                style={{ width: 158 }}
              >
                <Play size={12} fill="currentColor" /> 启动 Antigravity
              </button>
              <div style={{ display: "flex", gap: 6 }}>
                {recommendedBest && (
                  <button
                    className="btn btn-mint"
                    disabled={props.isSwitching}
                    onClick={props.onSmartSwitchBest}
                    title={`推荐切换至：${recommendedBest.label}（最低 ${recommendedBest.minPercentage}%）· ${recommendedBest.reason}`}
                  >
                    <Sparkles size={12} /> 切满血号
                  </button>
                )}
                <button
                  className="btn btn-secondary"
                  disabled={props.isSwitching}
                  onClick={() => props.onQuickLaunch(currentAccount, "cli")}
                >
                  <Terminal size={12} /> agy CLI
                </button>
              </div>
            </div>
          </div>
        );
      })()}

      {/* Filter & Batch Bar */}
      <div
        style={{
          display: "flex",
          alignItems: "center",
          gap: 10,
          marginBottom: 12,
          flexWrap: "wrap",
        }}
      >
        <button className="btn btn-secondary" onClick={props.onToggleSelectAll}>
          {selectedIds.size > 0 && selectedIds.size === accounts.length ? (
            <CheckSquare size={13} color="#ff6f30" />
          ) : (
            <Square size={13} />
          )}
          全选
        </button>

        <div style={{ position: "relative", width: 240 }}>
          <Search
            size={13}
            style={{
              position: "absolute",
              left: 10,
              top: "50%",
              transform: "translateY(-50%)",
              color: "var(--ink-muted)",
            }}
          />
          <input
            className="input"
            style={{ paddingLeft: 30 }}
            placeholder="搜索邮箱、备注或标签..."
            value={props.searchText}
            onChange={(e) => props.onSearchTextChange(e.target.value)}
          />
        </div>

        {selectedIds.size > 0 && (
          <>
            <button className="btn btn-primary" onClick={props.onOpenBatchProxy}>
              批量分配代理 ({selectedIds.size})
            </button>
            <button className="btn btn-secondary" onClick={props.onRefreshSelected}>
              批量刷新
            </button>
            <button
              className="btn btn-secondary"
              style={{ opacity: 0.8 }}
              onClick={props.onClearSelection}
            >
              取消
            </button>
          </>
        )}

        <div style={{ flex: 1 }} />

        <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
          <Clock size={13} color={settings.autoRefreshMinutes > 0 ? "#2dd4a7" : "#b8bcc6"} />
          <select
            className="select mono"
            style={{ width: 132, padding: "5px 8px", fontSize: 11.5 }}
            value={settings.autoRefreshMinutes}
            onChange={(e) => props.onSetAutoRefresh(Number(e.target.value))}
            title="后台静默自动刷新配额间隔"
          >
            <option value={0}>自动刷新: 关</option>
            <option value={5}>自动 5 分钟</option>
            <option value={10}>自动 10 分钟</option>
            <option value={15}>自动 15m (推荐)</option>
            <option value={30}>自动 30 分钟</option>
            <option value={60}>自动 60 分钟</option>
          </select>
        </div>

        <select
          className="select"
          style={{ width: 130, padding: "5px 8px", fontSize: 12 }}
          value={props.sortBy}
          onChange={(e) => props.onSortByChange(e.target.value as any)}
        >
          <option value="default">默认排序</option>
          <option value="quota">剩余配额高→低</option>
          <option value="email">邮箱 A-Z</option>
          <option value="recent">最近切换</option>
        </select>
      </div>

      {/* Strictly Aligned Account List */}
      <div>
        {accounts.map((acc) => {
          const isCurrent = currentAccount?.id === acc.id;
          const isSelected = selectedIds.has(acc.id);
          const isRefreshing = refreshingIds.has(acc.id);
          const rings = extractRings(acc);
          const tfa = find2FA(acc);
          const tier = acc.quota?.subscriptionTier || acc.subscriptionTier;

          return (
            <div key={acc.id} className={`account-row ${isCurrent ? "active" : ""}`}>
              <button
                className="btn-icon"
                style={{ background: "transparent", border: "none", width: 22 }}
                onClick={() => props.onToggleSelect(acc.id)}
              >
                {isSelected ? (
                  <CheckSquare size={15} color="#ff6f30" />
                ) : (
                  <Square size={15} color="#8b8f9c" />
                )}
              </button>

              {acc.avatarUrl ? (
                <img
                  src={acc.avatarUrl}
                  alt=""
                  className="avatar"
                  style={{ width: 34, height: 34, borderRadius: 10 }}
                />
              ) : (
                <div
                  className="avatar"
                  style={{ width: 34, height: 34, borderRadius: 10, fontSize: 14 }}
                >
                  {(acc.notes || acc.email).slice(0, 1).toUpperCase()}
                </div>
              )}

              <div className="account-identity">
                <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                  <span
                    style={{
                      fontWeight: 700,
                      fontSize: 13,
                      overflow: "hidden",
                      textOverflow: "ellipsis",
                      whiteSpace: "nowrap",
                    }}
                  >
                    {acc.email}
                  </span>
                  {isCurrent && <span className="badge badge-mint">当前</span>}
                  {tier && <span className="badge badge-pro mono">{tier}</span>}
                  {acc.disabled && <span className="badge badge-coral">失效</span>}
                </div>
                <div
                  style={{
                    fontSize: 11,
                    color: "var(--ink-secondary)",
                    marginTop: 2,
                    display: "flex",
                    alignItems: "center",
                    gap: 6,
                    overflow: "hidden",
                  }}
                >
                  {acc.notes && <span>{acc.notes} ·</span>}
                  <span
                    style={{
                      color: acc.proxyConfig.mode === "mihomoNode" ? "var(--mint)" : "var(--ink-muted)",
                      overflow: "hidden",
                      textOverflow: "ellipsis",
                      whiteSpace: "nowrap",
                    }}
                  >
                    ● {proxyLabel(acc, settings)}
                  </span>
                  {acc.quotaError && (
                    <span style={{ color: "var(--amber)", whiteSpace: "nowrap" }}>
                      · 刷新异常
                    </span>
                  )}
                </div>
              </div>

              {/* Fixed-width 4-column quota strip */}
              <div className="quota-strip">
                {rings.length > 0 ? (
                  rings.map((r) => (
                    <div key={r.id} className="quota-cell">
                      <QuotaRing pct={r.pct} size={30} />
                      <div className="quota-cell-text">
                        <span className="quota-label">{r.label}</span>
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
                    暂无配额快照
                  </div>
                )}
              </div>

              {/* Strictly aligned action buttons */}
              <div className="row-actions">
                <button
                  className={`btn ${isCurrent ? "btn-secondary" : "btn-primary"}`}
                  style={{ width: 64, padding: "5px 0", borderRadius: 999 }}
                  onClick={() => props.onOpenSwitch(acc)}
                >
                  <Play size={10} fill="currentColor" />
                  {isCurrent ? "启动" : "切号"}
                </button>

                <div className="slot-2fa">
                  {tfa && (
                    <button
                      className="btn-icon mint"
                      title="一键复制 2FA 验证码"
                      onClick={() => props.onCopy2FA(tfa)}
                    >
                      <ShieldCheck size={14} />
                    </button>
                  )}
                </div>

                <button
                  className="btn-icon"
                  title="刷新配额"
                  disabled={isRefreshing}
                  onClick={() => props.onRefreshAccount(acc.id)}
                >
                  <RefreshCw size={13} className={isRefreshing ? "spin" : ""} />
                </button>
                <button
                  className="btn-icon"
                  title="原地重新授权"
                  onClick={() => props.onReauthAccount(acc)}
                >
                  <KeyRound size={13} />
                </button>
                <button
                  className="btn-icon"
                  title="编辑备注与代理节点"
                  onClick={() => props.onEditAccount(acc)}
                >
                  <SlidersHorizontal size={13} />
                </button>
                <button
                  className="btn-icon danger"
                  title="删除账号"
                  onClick={() => props.onDeleteAccount(acc)}
                >
                  <Trash2 size={13} />
                </button>
              </div>
            </div>
          );
        })}
      </div>
    </div>
  );
};
