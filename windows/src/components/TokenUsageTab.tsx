import React, { useMemo, useState } from "react";
import {
  Activity,
  BarChart3,
  Calendar,
  Cpu,
  FolderKanban,
  Layers,
  MessageSquare,
  Monitor,
  RefreshCw,
  Search,
  Terminal,
  TrendingUp,
} from "lucide-react";
import type {
  TokenUsageConversationRow,
  TokenUsageDashboardSnapshot,
  TokenUsageGranularity,
  TokenUsageHeatmapDay,
  TokenUsageRangePreset,
  TokenUsageSourceFilter,
  TokenUsageTrendPoint,
} from "../types";
import { StudioDropdown } from "./StudioUI";

export function formatCompactChinese(value: number): string {
  if (!Number.isFinite(value) || value <= 0) return "0";
  if (value >= 100_000_000) {
    return `${(value / 100_000_000).toFixed(2)} 亿`;
  }
  if (value >= 10_000) {
    return `${(value / 10_000).toFixed(1)} 万`;
  }
  return Math.round(value).toLocaleString();
}

export const EMPTY_TOKEN_USAGE_SNAPSHOT: TokenUsageDashboardSnapshot = {
  range: "30d",
  sourceFilter: "all",
  granularity: "day",
  totals: {
    inputTokens: 0,
    thinkingTokens: 0,
    outputTokens: 0,
    cacheReadTokens: 0,
    cacheWriteTokens: 0,
    totalTokens: 0,
    turnCount: 0,
    cacheHitRatePercent: 0,
  },
  conversationCount: 0,
  desktopConversationCount: 0,
  cliConversationCount: 0,
  activeDays: 0,
  trend: [],
  heatmap: [],
  byModel: [],
  byWorkspace: [],
  conversations: [],
  scannedAtTs: 0,
  scanDurationMs: 0,
};

const RANGE_OPTIONS: { value: TokenUsageRangePreset; label: string }[] = [
  { value: "today", label: "今日" },
  { value: "7d", label: "近 7 天" },
  { value: "30d", label: "近 30 天" },
  { value: "month", label: "本月" },
  { value: "all", label: "全部" },
];

/* 1. Accounts Page Top Bar: Local Token Summary Strip (1:1 macOS & Cockpit Tools layout) */
export const LocalTokenSummaryBar: React.FC<{
  snapshot: TokenUsageDashboardSnapshot;
  range: TokenUsageRangePreset;
  loading: boolean;
  onChangeRange: (r: TokenUsageRangePreset) => void;
  onRefresh: () => void;
  onOpenDetails: () => void;
}> = ({ snapshot, range, loading, onChangeRange, onRefresh, onOpenDetails }) => {
  const { totals } = snapshot;

  const metrics: { label: string; value: string; color: string; bold?: boolean }[] = [
    { label: "输入", value: formatCompactChinese(totals.inputTokens), color: "var(--ink-primary)" },
    { label: "思考", value: formatCompactChinese(totals.thinkingTokens), color: "var(--amber)" },
    { label: "输出", value: formatCompactChinese(totals.outputTokens), color: "var(--mint)" },
    { label: "缓存", value: formatCompactChinese(totals.cacheReadTokens), color: "var(--sky)" },
    {
      label: "缓存命中率",
      value: `${totals.cacheHitRatePercent}%`,
      color: totals.cacheHitRatePercent >= 70 ? "var(--mint)" : "var(--ink-primary)",
    },
    {
      label: "合计",
      value: formatCompactChinese(totals.totalTokens),
      color: "var(--solar)",
      bold: true,
    },
    { label: "轮次", value: totals.turnCount.toLocaleString(), color: "var(--ink-primary)" },
  ];

  return (
    <div
      className="card-surface"
      style={{
        padding: "9px 14px",
        display: "flex",
        alignItems: "center",
        gap: 14,
        flexWrap: "wrap",
      }}
    >
      <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
        <BarChart3 size={14} color="var(--sky)" />
        <span style={{ fontSize: 12.5, fontWeight: 700, color: "var(--ink-primary)" }}>
          本地 Token
        </span>
        <StudioDropdown
          value={range}
          options={RANGE_OPTIONS}
          onChange={onChangeRange}
          variant="card"
        />
      </div>

      <div style={{ width: 1, height: 26, background: "var(--hairline)" }} />

      <div style={{ display: "flex", alignItems: "center", gap: 18, flexWrap: "wrap", flex: 1 }}>
        {metrics.map((m) => (
          <div key={m.label} style={{ display: "flex", flexDirection: "column", gap: 1 }}>
            <span style={{ fontSize: 10, color: "var(--ink-muted)" }}>{m.label}</span>
            <span
              className="mono"
              style={{
                fontSize: 13.5,
                fontWeight: m.bold ? 800 : 700,
                color: m.color,
              }}
            >
              {m.value}
            </span>
          </div>
        ))}
      </div>

      <div style={{ display: "flex", alignItems: "center", gap: 7 }}>
        <button
          className="btn-icon"
          title="重新扫描本地 Antigravity / agy CLI 会话日志"
          disabled={loading}
          onClick={onRefresh}
        >
          <RefreshCw size={12.5} className={loading ? "spin" : ""} />
        </button>
        <button
          className="btn compact"
          style={{
            background: "rgba(56, 189, 248, 0.16)",
            border: "1px solid rgba(56, 189, 248, 0.38)",
            color: "var(--sky)",
            padding: "5px 10px",
          }}
          onClick={onOpenDetails}
          title="查看 Token 用量趋势图、每日活跃热力图与模型/会话明细"
        >
          <TrendingUp size={12} /> 详情
        </button>
      </div>
    </div>
  );
};

/* 2. Full Token Usage & Trend Dashboard Tab */
export const TokenUsageTab: React.FC<{
  snapshot: TokenUsageDashboardSnapshot;
  range: TokenUsageRangePreset;
  sourceFilter: TokenUsageSourceFilter;
  granularity: TokenUsageGranularity;
  loading: boolean;
  onChangeRange: (r: TokenUsageRangePreset) => void;
  onChangeSource: (s: TokenUsageSourceFilter) => void;
  onChangeGranularity: (g: TokenUsageGranularity) => void;
  onRefresh: () => void;
}> = ({
  snapshot,
  range,
  sourceFilter,
  granularity,
  loading,
  onChangeRange,
  onChangeSource,
  onChangeGranularity,
  onRefresh,
}) => {
  const [hoveredTrend, setHoveredTrend] = useState<TokenUsageTrendPoint | null>(null);
  const [hoveredHeat, setHoveredHeat] = useState<TokenUsageHeatmapDay | null>(null);
  const [convSearch, setConvSearch] = useState("");
  const [convSort, setConvSort] = useState<"tokens" | "recent" | "turns">("tokens");

  const { totals } = snapshot;

  const filteredConversations = useMemo(() => {
    const q = convSearch.trim().toLowerCase();
    const list = q
      ? snapshot.conversations.filter(
          (c) =>
            c.title.toLowerCase().includes(q) ||
            c.workspaceName.toLowerCase().includes(q) ||
            c.primaryModel.toLowerCase().includes(q)
        )
      : snapshot.conversations;
    return [...list].sort((a, b) => {
      if (convSort === "recent") return b.lastModifiedTs - a.lastModifiedTs;
      if (convSort === "turns") return b.turnCount - a.turnCount;
      return b.totalTokens - a.totalTokens;
    });
  }, [snapshot.conversations, convSearch, convSort]);

  const maxTrendTotal = useMemo(
    () => Math.max(1, ...snapshot.trend.map((p) => p.totalTokens)),
    [snapshot.trend]
  );

  const heatmapWeeks = useMemo(() => {
    const cols: TokenUsageHeatmapDay[][] = [];
    for (let i = 0; i < snapshot.heatmap.length; i += 7) {
      cols.push(snapshot.heatmap.slice(i, i + 7));
    }
    return cols;
  }, [snapshot.heatmap]);

  const formatDate = (ts: number) => {
    if (!ts) return "-";
    const d = new Date(ts * 1000);
    const pad = (n: number) => String(n).padStart(2, "0");
    return `${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  };

  const heatColor = (intensity: number) => {
    switch (intensity) {
      case 1:
        return "rgba(45, 212, 167, 0.25)";
      case 2:
        return "rgba(45, 212, 167, 0.48)";
      case 3:
        return "rgba(255, 111, 48, 0.65)";
      case 4:
        return "rgba(255, 111, 48, 0.95)";
      default:
        return "rgba(255, 255, 255, 0.06)";
    }
  };

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 14 }}>
      {/* Header & Filter Bar */}
      <div
        className="card-surface"
        style={{
          padding: "12px 16px",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
          flexWrap: "wrap",
        }}
      >
        <div>
          <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
            <TrendingUp size={15} color="var(--solar)" />
            <span style={{ fontSize: 15, fontWeight: 700 }}>本地 Token 用量与趋势分析</span>
            <span className="badge badge-sky mono" style={{ fontSize: 10 }}>
              只读扫描 · {snapshot.scanDurationMs}ms
            </span>
          </div>
          <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 3 }}>
            汇总本机 Antigravity 桌面端（{snapshot.desktopConversationCount} 会话）与 agy CLI（
            {snapshot.cliConversationCount} 会话）的真实 Token 消耗
          </div>
        </div>

        <div style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
          <div className="layout-toggle" style={{ padding: 2 }}>
            {RANGE_OPTIONS.map((opt) => (
              <button
                key={opt.value}
                type="button"
                className={`layout-toggle-btn ${range === opt.value ? "active" : ""}`}
                style={{ width: "auto", padding: "4px 9px", fontSize: 11.5, fontWeight: 600 }}
                onClick={() => onChangeRange(opt.value)}
              >
                {opt.label}
              </button>
            ))}
          </div>

          <div className="layout-toggle" style={{ padding: 2 }}>
            {(
              [
                ["all", "全部来源"],
                ["desktop", "桌面端"],
                ["cli", "agy CLI"],
              ] as [TokenUsageSourceFilter, string][]
            ).map(([val, label]) => (
              <button
                key={val}
                type="button"
                className={`layout-toggle-btn ${sourceFilter === val ? "active" : ""}`}
                style={{ width: "auto", padding: "4px 9px", fontSize: 11.5, fontWeight: 600 }}
                onClick={() => onChangeSource(val)}
              >
                {label}
              </button>
            ))}
          </div>

          <button
            className="btn btn-secondary compact"
            disabled={loading}
            onClick={onRefresh}
            title="强制重新扫描本地数据库与日志"
          >
            <RefreshCw size={12} className={loading ? "spin" : ""} /> 刷新统计
          </button>
        </div>
      </div>

      {/* 6 KPI Summary Cards */}
      <div
        style={{
          display: "grid",
          gridTemplateColumns: "repeat(6, minmax(0, 1fr))",
          gap: 10,
        }}
      >
        {[
          {
            label: "总消耗 Token",
            value: formatCompactChinese(totals.totalTokens),
            sub: `${snapshot.conversationCount} 会话 · ${snapshot.activeDays} 活跃天`,
            color: "var(--solar)",
          },
          {
            label: "输入 Token",
            value: formatCompactChinese(totals.inputTokens),
            sub: "Prompt 有效输入",
            color: "var(--ink-primary)",
          },
          {
            label: "思考 Token",
            value: formatCompactChinese(totals.thinkingTokens),
            sub: "推理链单独拆算",
            color: "var(--amber)",
          },
          {
            label: "输出 Token",
            value: formatCompactChinese(totals.outputTokens),
            sub: "最终回复（无重复计入）",
            color: "var(--mint)",
          },
          {
            label: "缓存命中",
            value: `${totals.cacheHitRatePercent}%`,
            sub: `读取 ${formatCompactChinese(totals.cacheReadTokens)}`,
            color: "var(--sky)",
          },
          {
            label: "交互轮次",
            value: totals.turnCount.toLocaleString(),
            sub: `写入缓存 ${formatCompactChinese(totals.cacheWriteTokens)}`,
            color: "var(--ink-primary)",
          },
        ].map((kpi) => (
          <div
            key={kpi.label}
            className="card-surface"
            style={{ padding: "12px 13px", display: "flex", flexDirection: "column", gap: 4 }}
          >
            <span style={{ fontSize: 11, color: "var(--ink-secondary)" }}>{kpi.label}</span>
            <span className="mono" style={{ fontSize: 19, fontWeight: 800, color: kpi.color }}>
              {kpi.value}
            </span>
            <span style={{ fontSize: 10.5, color: "var(--ink-muted)" }}>{kpi.sub}</span>
          </div>
        ))}
      </div>

      {/* Stacked Trend Chart + 16-Week Activity Heatmap */}
      <div style={{ display: "grid", gridTemplateColumns: "1.65fr 1fr", gap: 12 }}>
        {/* Trend Stacked Bar Chart */}
        <div
          className="card-surface"
          style={{ padding: 15, display: "flex", flexDirection: "column", gap: 12 }}
        >
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 8 }}>
            <div style={{ display: "flex", alignItems: "center", gap: 7 }}>
              <Activity size={14} color="var(--solar)" />
              <span style={{ fontSize: 13.5, fontWeight: 700 }}>Token 用量趋势</span>
            </div>

            <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
              <div style={{ display: "flex", alignItems: "center", gap: 8, fontSize: 10.5, color: "var(--ink-secondary)" }}>
                <span style={{ display: "inline-flex", alignItems: "center", gap: 4 }}>
                  <span style={{ width: 8, height: 8, borderRadius: 2, background: "#38bdf8" }} /> 缓存
                </span>
                <span style={{ display: "inline-flex", alignItems: "center", gap: 4 }}>
                  <span style={{ width: 8, height: 8, borderRadius: 2, background: "#ff6f30" }} /> 输入
                </span>
                <span style={{ display: "inline-flex", alignItems: "center", gap: 4 }}>
                  <span style={{ width: 8, height: 8, borderRadius: 2, background: "#faa825" }} /> 思考
                </span>
                <span style={{ display: "inline-flex", alignItems: "center", gap: 4 }}>
                  <span style={{ width: 8, height: 8, borderRadius: 2, background: "#2dd4a7" }} /> 输出
                </span>
              </div>

              <div className="layout-toggle" style={{ padding: 2 }}>
                {(
                  [
                    ["hour", "按小时"],
                    ["day", "按天"],
                    ["week", "按周"],
                  ] as [TokenUsageGranularity, string][]
                ).map(([g, label]) => (
                  <button
                    key={g}
                    type="button"
                    className={`layout-toggle-btn ${granularity === g ? "active" : ""}`}
                    style={{ width: "auto", padding: "3px 8px", fontSize: 11, fontWeight: 600 }}
                    onClick={() => onChangeGranularity(g)}
                  >
                    {label}
                  </button>
                ))}
              </div>
            </div>
          </div>

          {/* Hover Detail Bar */}
          <div
            className="surface-well"
            style={{
              padding: "6px 10px",
              fontSize: 11.5,
              display: "flex",
              alignItems: "center",
              justifyContent: "space-between",
              minHeight: 30,
            }}
          >
            {hoveredTrend ? (
              <>
                <span className="mono" style={{ fontWeight: 700, color: "var(--ink-primary)" }}>
                  {hoveredTrend.fullLabel}
                </span>
                <span className="mono" style={{ color: "var(--ink-secondary)", fontSize: 11 }}>
                  合计 <strong style={{ color: "var(--solar)" }}>{formatCompactChinese(hoveredTrend.totalTokens)}</strong>
                  {" · "}输入 {formatCompactChinese(hoveredTrend.inputTokens)}
                  {" · "}思考 {formatCompactChinese(hoveredTrend.thinkingTokens)}
                  {" · "}输出 {formatCompactChinese(hoveredTrend.outputTokens)}
                  {" · "}缓存 {formatCompactChinese(hoveredTrend.cacheReadTokens)}
                  {" · "}
                  {hoveredTrend.turnCount} 轮
                </span>
              </>
            ) : (
              <span style={{ color: "var(--ink-muted)", fontSize: 11 }}>
                悬停任意柱状条查看该时段详细 Token 拆解（峰值 {formatCompactChinese(maxTrendTotal)}）
              </span>
            )}
          </div>

          {/* Stacked Bar Canvas */}
          {snapshot.trend.length === 0 ? (
            <div
              style={{
                height: 175,
                display: "grid",
                placeItems: "center",
                color: "var(--ink-muted)",
                fontSize: 12.5,
              }}
            >
              该时间范围内暂无本地 Token 记录
            </div>
          ) : (
            <div
              style={{
                height: 185,
                display: "flex",
                alignItems: "flex-end",
                gap: snapshot.trend.length > 24 ? 3 : 6,
                paddingTop: 10,
                paddingBottom: 2,
              }}
            >
              {snapshot.trend.map((pt, idx) => {
                const pct = pt.totalTokens > 0 ? Math.max(4, (pt.totalTokens / maxTrendTotal) * 100) : 0;
                const denom = Math.max(1, pt.totalTokens);
                const hOut = (pt.outputTokens / denom) * 100;
                const hThink = (pt.thinkingTokens / denom) * 100;
                const hIn = (pt.inputTokens / denom) * 100;
                const hCache = Math.max(0, 100 - hOut - hThink - hIn);
                const showLabel =
                  snapshot.trend.length <= 12 ||
                  idx === 0 ||
                  idx === snapshot.trend.length - 1 ||
                  idx % Math.ceil(snapshot.trend.length / 8) === 0;
                const isHover = hoveredTrend?.id === pt.id;

                return (
                  <div
                    key={pt.id}
                    onMouseEnter={() => setHoveredTrend(pt)}
                    onMouseLeave={() => setHoveredTrend(null)}
                    style={{
                      flex: 1,
                      minWidth: 0,
                      height: "100%",
                      display: "flex",
                      flexDirection: "column",
                      justifyContent: "flex-end",
                      alignItems: "center",
                      gap: 5,
                      cursor: "pointer",
                    }}
                  >
                    <div
                      style={{
                        width: "100%",
                        maxWidth: 26,
                        height: `${pct}%`,
                        minHeight: pt.totalTokens > 0 ? 4 : 2,
                        borderRadius: "4px 4px 2px 2px",
                        overflow: "hidden",
                        display: "flex",
                        flexDirection: "column",
                        background: pt.totalTokens > 0 ? "transparent" : "rgba(255,255,255,0.06)",
                        outline: isHover ? "1.5px solid rgba(255,255,255,0.7)" : "none",
                        transition: "height 0.18s ease",
                      }}
                    >
                      {pt.totalTokens > 0 && (
                        <>
                          <div style={{ height: `${hOut}%`, background: "#2dd4a7" }} />
                          <div style={{ height: `${hThink}%`, background: "#faa825" }} />
                          <div style={{ height: `${hIn}%`, background: "#ff6f30" }} />
                          <div style={{ height: `${hCache}%`, background: "#38bdf8" }} />
                        </>
                      )}
                    </div>
                    <span
                      className="mono"
                      style={{
                        fontSize: 9.5,
                        color: isHover ? "var(--ink-primary)" : "var(--ink-muted)",
                        whiteSpace: "nowrap",
                        visibility: showLabel ? "visible" : "hidden",
                      }}
                    >
                      {pt.label}
                    </span>
                  </div>
                );
              })}
            </div>
          )}
        </div>

        {/* 16-Week Activity Heatmap */}
        <div
          className="card-surface"
          style={{ padding: 15, display: "flex", flexDirection: "column", gap: 12 }}
        >
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
            <div style={{ display: "flex", alignItems: "center", gap: 7 }}>
              <Calendar size={14} color="var(--mint)" />
              <span style={{ fontSize: 13.5, fontWeight: 700 }}>近 16 周活跃热力图</span>
            </div>
            <div style={{ display: "flex", alignItems: "center", gap: 4, fontSize: 10, color: "var(--ink-muted)" }}>
              <span>少</span>
              {[0, 1, 2, 3, 4].map((lv) => (
                <span
                  key={lv}
                  style={{
                    width: 10,
                    height: 10,
                    borderRadius: 2.5,
                    background: heatColor(lv),
                    display: "inline-block",
                  }}
                />
              ))}
              <span>多</span>
            </div>
          </div>

          <div
            className="surface-well"
            style={{
              padding: "6px 10px",
              fontSize: 11.5,
              minHeight: 30,
              display: "flex",
              alignItems: "center",
              justifyContent: "space-between",
            }}
          >
            {hoveredHeat ? (
              <>
                <span className="mono" style={{ fontWeight: 700 }}>{hoveredHeat.dateLabel}</span>
                <span className="mono" style={{ color: "var(--ink-secondary)", fontSize: 11 }}>
                  <strong style={{ color: "var(--solar)" }}>{formatCompactChinese(hoveredHeat.totalTokens)}</strong>
                  {" · "}
                  {hoveredHeat.turnCount} 轮
                </span>
              </>
            ) : (
              <span style={{ color: "var(--ink-muted)", fontSize: 11 }}>
                共 {snapshot.activeDays} 个活跃日，悬停任意色块查看当日总量
              </span>
            )}
          </div>

          <div
            style={{
              display: "grid",
              gridTemplateColumns: `repeat(${Math.max(1, heatmapWeeks.length)}, minmax(0, 1fr))`,
              gap: 4,
              paddingTop: 4,
              flex: 1,
              alignContent: "center",
            }}
          >
            {heatmapWeeks.map((week, wIdx) => (
              <div key={wIdx} style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                {week.map((day) => (
                  <div
                    key={day.id}
                    onMouseEnter={() => setHoveredHeat(day)}
                    onMouseLeave={() => setHoveredHeat(null)}
                    title={`${day.dateLabel}: ${formatCompactChinese(day.totalTokens)} (${day.turnCount} 轮)`}
                    style={{
                      aspectRatio: "1 / 1",
                      borderRadius: 3,
                      background: heatColor(day.intensity),
                      outline:
                        hoveredHeat?.id === day.id ? "1.5px solid rgba(255,255,255,0.85)" : "none",
                      cursor: "pointer",
                    }}
                  />
                ))}
              </div>
            ))}
          </div>
        </div>
      </div>

      {/* Model Distribution & Workspace Ranking */}
      <div className="grid-2" style={{ gap: 12 }}>
        <div className="card-surface" style={{ padding: 15, display: "flex", flexDirection: "column", gap: 10 }}>
          <div style={{ display: "flex", alignItems: "center", gap: 7 }}>
            <Cpu size={14} color="var(--sky)" />
            <span style={{ fontSize: 13.5, fontWeight: 700 }}>模型用量分布</span>
            <span className="mono" style={{ fontSize: 11, color: "var(--ink-muted)" }}>
              ({snapshot.byModel.length})
            </span>
          </div>

          {snapshot.byModel.length === 0 ? (
            <div style={{ padding: "24px 0", textAlign: "center", color: "var(--ink-muted)", fontSize: 12 }}>
              暂无模型统计数据
            </div>
          ) : (
            <div style={{ display: "flex", flexDirection: "column", gap: 9 }}>
              {snapshot.byModel.slice(0, 8).map((row) => (
                <div key={row.id} style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                  <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", fontSize: 12 }}>
                    <span style={{ fontWeight: 600, color: "var(--ink-primary)" }}>{row.modelName}</span>
                    <span className="mono" style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
                      <strong style={{ color: "var(--solar)" }}>{formatCompactChinese(row.totalTokens)}</strong>
                      {" · "}
                      {row.sharePercent.toFixed(1)}% · {row.turnCount} 轮
                    </span>
                  </div>
                  <div
                    style={{
                      height: 6,
                      borderRadius: 99,
                      background: "rgba(255,255,255,0.08)",
                      overflow: "hidden",
                    }}
                  >
                    <div
                      style={{
                        width: `${Math.max(2, Math.min(100, row.sharePercent))}%`,
                        height: "100%",
                        borderRadius: 99,
                        background: "linear-gradient(90deg, #ff6f30, #faa825)",
                      }}
                    />
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>

        <div className="card-surface" style={{ padding: 15, display: "flex", flexDirection: "column", gap: 10 }}>
          <div style={{ display: "flex", alignItems: "center", gap: 7 }}>
            <FolderKanban size={14} color="var(--mint)" />
            <span style={{ fontSize: 13.5, fontWeight: 700 }}>工作区 / 项目排行</span>
            <span className="mono" style={{ fontSize: 11, color: "var(--ink-muted)" }}>
              ({snapshot.byWorkspace.length})
            </span>
          </div>

          {snapshot.byWorkspace.length === 0 ? (
            <div style={{ padding: "24px 0", textAlign: "center", color: "var(--ink-muted)", fontSize: 12 }}>
              暂无工作区统计数据
            </div>
          ) : (
            <div style={{ display: "flex", flexDirection: "column", gap: 9 }}>
              {snapshot.byWorkspace.slice(0, 8).map((ws) => (
                <div key={ws.id} style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                  <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", fontSize: 12, gap: 8 }}>
                    <span
                      style={{
                        fontWeight: 600,
                        color: "var(--ink-primary)",
                        overflow: "hidden",
                        textOverflow: "ellipsis",
                        whiteSpace: "nowrap",
                      }}
                      title={ws.workspacePath || ws.workspaceName}
                    >
                      {ws.workspaceName}
                    </span>
                    <span className="mono" style={{ fontSize: 11.5, color: "var(--ink-secondary)", flexShrink: 0 }}>
                      <strong style={{ color: "var(--mint)" }}>{formatCompactChinese(ws.totalTokens)}</strong>
                      {" · "}
                      {ws.conversationCount} 会话
                    </span>
                  </div>
                  <div
                    style={{
                      height: 6,
                      borderRadius: 99,
                      background: "rgba(255,255,255,0.08)",
                      overflow: "hidden",
                    }}
                  >
                    <div
                      style={{
                        width: `${Math.max(2, Math.min(100, ws.sharePercent))}%`,
                        height: "100%",
                        borderRadius: 99,
                        background: "linear-gradient(90deg, #2dd4a7, #38bdf8)",
                      }}
                    />
                  </div>
                </div>
              ))}
            </div>
          )}
        </div>
      </div>

      {/* Conversation Breakdown Table */}
      <div className="card-surface" style={{ padding: 15, display: "flex", flexDirection: "column", gap: 10 }}>
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 10, flexWrap: "wrap" }}>
          <div style={{ display: "flex", alignItems: "center", gap: 7 }}>
            <MessageSquare size={14} color="var(--amber)" />
            <span style={{ fontSize: 13.5, fontWeight: 700 }}>会话消耗明细</span>
            <span className="mono" style={{ fontSize: 11, color: "var(--ink-muted)" }}>
              ({filteredConversations.length})
            </span>
          </div>

          <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
            <div className="search-box" style={{ width: 220 }}>
              <Search size={12} color="#b8bcc6" />
              <input
                placeholder="搜索会话标题、项目或模型..."
                value={convSearch}
                onChange={(e) => setConvSearch(e.target.value)}
              />
            </div>

            <StudioDropdown
              value={convSort}
              options={[
                { value: "tokens", label: "按总 Token 排序" },
                { value: "recent", label: "按最近活跃排序" },
                { value: "turns", label: "按轮次排序" },
              ]}
              onChange={(v) => setConvSort(v as "tokens" | "recent" | "turns")}
            />
          </div>
        </div>

        {filteredConversations.length === 0 ? (
          <div style={{ padding: "26px 0", textAlign: "center", color: "var(--ink-muted)", fontSize: 12 }}>
            没有匹配的本地会话记录
          </div>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
            {filteredConversations.map((row: TokenUsageConversationRow) => (
              <div
                key={row.id}
                className="surface-well"
                style={{
                  padding: "9px 12px",
                  display: "grid",
                  gridTemplateColumns: "minmax(220px, 1.8fr) auto auto",
                  alignItems: "center",
                  gap: 12,
                }}
              >
                <div style={{ minWidth: 0 }}>
                  <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                    <span
                      className={`badge ${row.source === "cli" ? "badge-mint" : "badge-sky"}`}
                      style={{ fontSize: 9.5, padding: "1.5px 6px" }}
                    >
                      {row.source === "cli" ? <Terminal size={9.5} /> : <Monitor size={9.5} />}
                      {row.source === "cli" ? "CLI" : "桌面"}
                    </span>
                    <span
                      style={{
                        fontSize: 12.5,
                        fontWeight: 600,
                        color: "var(--ink-primary)",
                        overflow: "hidden",
                        textOverflow: "ellipsis",
                        whiteSpace: "nowrap",
                      }}
                      title={row.title}
                    >
                      {row.title}
                    </span>
                  </div>
                  <div
                    style={{
                      display: "flex",
                      alignItems: "center",
                      gap: 8,
                      fontSize: 11,
                      color: "var(--ink-muted)",
                      marginTop: 3,
                    }}
                  >
                    <span>{row.workspaceName}</span>
                    <span>·</span>
                    <span style={{ color: "var(--ink-secondary)" }}>{row.primaryModel}</span>
                    <span>·</span>
                    <span className="mono">{formatDate(row.lastModifiedTs)}</span>
                  </div>
                </div>

                <div
                  className="mono"
                  style={{
                    display: "flex",
                    alignItems: "center",
                    gap: 12,
                    fontSize: 11,
                    color: "var(--ink-secondary)",
                  }}
                >
                  <span>入 {formatCompactChinese(row.inputTokens)}</span>
                  <span style={{ color: "var(--amber)" }}>思 {formatCompactChinese(row.thinkingTokens)}</span>
                  <span style={{ color: "var(--mint)" }}>出 {formatCompactChinese(row.outputTokens)}</span>
                  <span style={{ color: "var(--sky)" }}>缓 {formatCompactChinese(row.cacheReadTokens)}</span>
                </div>

                <div style={{ textAlign: "right", minWidth: 96 }}>
                  <div className="mono" style={{ fontSize: 13, fontWeight: 800, color: "var(--solar)" }}>
                    {formatCompactChinese(row.totalTokens)}
                  </div>
                  <div className="mono" style={{ fontSize: 10.5, color: "var(--ink-muted)" }}>
                    <Layers size={9.5} style={{ display: "inline", marginRight: 3 }} />
                    {row.turnCount} 轮
                  </div>
                </div>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
};
