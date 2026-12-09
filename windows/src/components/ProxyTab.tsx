import React, { useMemo, useState } from "react";
import {
  AlertTriangle,
  ArrowDownToLine,
  ArrowLeftRight,
  ArrowRight,
  Check,
  CheckCircle2,
  CheckSquare,
  ChevronDown,
  ChevronRight,
  ChevronUp,
  Copy,
  Cpu,
  Download,
  Gauge,
  Globe,
  Info,
  MoreHorizontal,
  Pencil,
  Plus,
  Radio,
  RefreshCw,
  Search,
  Square,
  Trash2,
  X,
  Zap,
} from "lucide-react";
import type {
  AntigravityAccount,
  AppSettings,
  LocalProxyPortMapping,
  MihomoEngineStatus,
  MihomoNode,
  MihomoProxySource,
  ProxyExitInfo,
  ProxyRouteStats,
} from "../types";
import {
  ConfirmModal,
  formatExpireDate,
  formatSourceAppUsageGB,
  formatSubscriptionTotalUsageGB,
  groupStrategyLabel,
  StudioSheetHeader,
  StudioSwitch,
} from "./StudioUI";

type NodeSortOrder = "default" | "name" | "latency";

interface Props {
  settings: AppSettings;
  accounts: AntigravityAccount[];
  currentAccount?: AntigravityAccount;
  mihomoStatus: MihomoEngineStatus;
  routes: ProxyRouteStats[];
  globalExitInfo?: ProxyExitInfo | null;
  exitInfoByMappingId: Record<string, ProxyExitInfo>;
  checkingExitMappingIds: Set<string>;
  busyPortMappingIds: Set<string>;
  portMappingErrorById: Record<string, string>;
  isDownloadingKernel: boolean;
  isCheckingGlobalExit: boolean;
  isAutoSelecting: boolean;
  showAddModal: boolean;
  onSetShowAddModal: (open: boolean) => void;
  onDownloadKernel: () => void;
  onImportLocalKernel: () => void;
  onRefreshKernelStatus: () => void;
  onAddSubscription: (input: string, customName: string) => Promise<void>;
  onRefreshSource: (sourceId: string) => Promise<void>;
  onDeleteSource: (sourceId: string) => void;
  onResetSourceAppTraffic: (sourceId: string) => Promise<void>;
  onTestNode: (sourceId: string, nodeName: string) => Promise<void>;
  onTestNodesBatch: (sourceId: string, nodeNames: string[], label: string) => Promise<void>;
  onSetGlobalNode: (sourceId: string | null, nodeName: string | null) => void;
  onAssignNodeToAccounts: (
    accountIds: string[],
    sourceId: string,
    nodeName: string,
    alsoSetGlobal: boolean
  ) => Promise<void>;
  onCheckGlobalExit: () => void;
  onAutoSelectFastest: (accountId: string) => void;
  onAddOrStartPortMapping: (sourceId: string, nodeName: string) => Promise<void>;
  onTogglePortMapping: (mapping: LocalProxyPortMapping, enabled: boolean) => Promise<void>;
  onUpdatePortMapping: (mapping: LocalProxyPortMapping, newPort: number, newLabel: string) => Promise<void>;
  onDeletePortMapping: (mapping: LocalProxyPortMapping) => Promise<void>;
  onCheckPortMappingExit: (mapping: LocalProxyPortMapping) => Promise<void>;
  onCopyBitBrowserProxy: (mapping: LocalProxyPortMapping, scheme: "socks5" | "http") => void;
  onCopyAllEnabledPortMappings: () => void;
}

export const ProxyTab: React.FC<Props> = (props) => {
  const { settings, accounts, mihomoStatus, globalExitInfo, currentAccount } = props;

  const [searchQuery, setSearchQuery] = useState("");
  const [showKernelDetails, setShowKernelDetails] = useState(true);
  const [expandedIds, setExpandedIds] = useState<Set<string>>(new Set());
  const [selectedGroupBySource, setSelectedGroupBySource] = useState<Record<string, string>>({});
  const [sortBySource, setSortBySource] = useState<Record<string, NodeSortOrder>>({});
  const [refreshingSourceId, setRefreshingSourceId] = useState<string | null>(null);
  const [testingNodeKey, setTestingNodeKey] = useState<string | null>(null);
  const [batchTestingSourceId, setBatchTestingSourceId] = useState<string | null>(null);
  const [openMenuSourceId, setOpenMenuSourceId] = useState<string | null>(null);

  const [assignTarget, setAssignTarget] = useState<{
    source: MihomoProxySource;
    groupName: string;
    nodeName: string;
  } | null>(null);
  const [deletingSource, setDeletingSource] = useState<MihomoProxySource | null>(null);
  const [editingPortMapping, setEditingPortMapping] = useState<LocalProxyPortMapping | null>(null);

  const mappings = settings.localPortMappings ?? [];
  const getMappingStats = (m: LocalProxyPortMapping) =>
    props.routes.find((r) => r.routeKey === `portmap:${m.id}`);
  const activeMappingCount = mappings.filter(
    (m) => m.enabled && getMappingStats(m)?.isListening
  ).length;
  const findExistingMapping = (sourceId: string, nodeName: string) =>
    mappings.find((m) => m.sourceId === sourceId && m.nodeName === nodeName);

  const filteredSources = useMemo(() => {
    const q = searchQuery.trim().toLowerCase();
    if (!q) return settings.mihomoSources;
    return settings.mihomoSources.filter((src) => {
      if (src.name.toLowerCase().includes(q)) return true;
      return src.nodes.some(
        (n) => n.name.toLowerCase().includes(q) || n.protocolType.toLowerCase().includes(q)
      );
    });
  }, [settings.mihomoSources, searchQuery]);

  const globalSource = settings.mihomoSources.find((s) => s.id === settings.globalMihomoSourceId);

  const toggleExpand = (id: string) => {
    setExpandedIds((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const getLeafNodes = (source: MihomoProxySource) => source.nodes.filter((n) => !n.isGroup);
  const getGroupNodes = (source: MihomoProxySource) => source.nodes.filter((n) => n.isGroup);

  const resolveVisibleItems = (
    source: MihomoProxySource,
    activeGroup: MihomoNode | undefined,
    sortOrder: NodeSortOrder
  ): MihomoNode[] => {
    const byName = new Map(source.nodes.map((n) => [n.name, n]));
    let base: MihomoNode[];
    if (activeGroup) {
      base = activeGroup.members
        .map((m) => byName.get(m))
        .filter((n): n is MihomoNode => Boolean(n));
    } else {
      base = getLeafNodes(source);
    }

    const q = searchQuery.trim().toLowerCase();
    let list = q
      ? base.filter(
          (n) =>
            n.name.toLowerCase().includes(q) ||
            n.protocolType.toLowerCase().includes(q) ||
            source.name.toLowerCase().includes(q)
        )
      : [...base];

    if (sortOrder === "name") {
      list.sort((a, b) => a.name.localeCompare(b.name));
    } else if (sortOrder === "latency") {
      list.sort((a, b) => {
        const la = a.delayMs && a.delayMs > 0 ? a.delayMs : Number.MAX_SAFE_INTEGER;
        const lb = b.delayMs && b.delayMs > 0 ? b.delayMs : Number.MAX_SAFE_INTEGER;
        if (la !== lb) return la - lb;
        return a.name.localeCompare(b.name);
      });
    }
    return list;
  };

  const collectTestableLeaves = (source: MihomoProxySource, group?: MihomoNode): string[] => {
    if (!group) return getLeafNodes(source).map((n) => n.name);
    const byName = new Map(source.nodes.map((n) => [n.name, n]));
    const visited = new Set<string>();
    const leaves: string[] = [];
    const seenLeaves = new Set<string>();
    const walk = (node: MihomoNode) => {
      if (visited.has(node.name)) return;
      visited.add(node.name);
      if (!node.isGroup) {
        if (!seenLeaves.has(node.name)) {
          seenLeaves.add(node.name);
          leaves.push(node.name);
        }
        return;
      }
      for (const m of node.members) {
        const child = byName.get(m);
        if (child) walk(child);
      }
    };
    walk(group);
    return leaves;
  };

  return (
    <div
      style={{ display: "flex", flexDirection: "column", gap: 16 }}
      onClick={() => openMenuSourceId && setOpenMenuSourceId(null)}
    >
      {/* 1. Page Header Card (1:1 macOS proxy-groups.png) */}
      <div
        className="card-surface"
        style={{
          padding: "11px 14px",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
          <div
            style={{
              width: 40,
              height: 40,
              borderRadius: 10,
              background: "rgba(255, 111, 48, 0.18)",
              border: "1px solid rgba(255, 111, 48, 0.36)",
              display: "grid",
              placeItems: "center",
              color: "var(--solar)",
              flexShrink: 0,
            }}
          >
            <Radio size={18} />
          </div>
          <div>
            <div style={{ fontSize: 19, fontWeight: 700, color: "var(--ink-primary)" }}>
              代理中心
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2 }}>
              管理代理订阅与 Mihomo 内核、按分组浏览节点、真实出口验真与账号出口绑定。
            </div>
          </div>
        </div>

        <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
          {globalExitInfo && (
            <span
              className={`badge mono ${
                globalExitInfo.isRestrictedRegion ? "badge-coral" : "badge-mint"
              }`}
              style={{ padding: "5px 10px", fontSize: 10.5 }}
            >
              {globalExitInfo.compactBadge}
            </span>
          )}
          <button
            className="btn btn-secondary compact"
            disabled={props.isCheckingGlobalExit}
            onClick={props.onCheckGlobalExit}
          >
            <Globe size={12} />
            {props.isCheckingGlobalExit ? "验真中..." : "出口 IP 验真"}
          </button>
          {currentAccount && (
            <button
              className="btn btn-secondary compact"
              disabled={props.isAutoSelecting}
              onClick={() => props.onAutoSelectFastest(currentAccount.id)}
              title="对当前账号所在代理组/同地区候选节点自动测速，并切换至最快可用节点"
            >
              <Zap size={12} />
              {props.isAutoSelecting ? "优选中..." : "优选同组最快"}
            </button>
          )}
        </div>
      </div>

      {/* 2. Collapsible Mihomo Kernel Card */}
      <div
        className="card-surface"
        style={{ padding: 16, display: "flex", flexDirection: "column", gap: 12, borderRadius: 13 }}
      >
        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
          <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
            <div
              style={{
                width: 36,
                height: 36,
                borderRadius: 10,
                background: "rgba(255, 111, 48, 0.14)",
                display: "grid",
                placeItems: "center",
                color: "var(--solar)",
                flexShrink: 0,
              }}
            >
              <Cpu size={17} />
            </div>
            <div>
              <div style={{ fontSize: 14, fontWeight: 700, color: "var(--ink-primary)" }}>
                Mihomo 代理内核
              </div>
              <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2 }}>
                自动复用本机已安装内核，也支持 GitHub 一键下载或本地导入，不修改系统代理。
              </div>
            </div>
          </div>

          <span
            className={`badge ${mihomoStatus.isInstalled ? "badge-mint" : "badge-amber"}`}
            style={{ padding: "5px 10px", fontSize: 11 }}
          >
            {mihomoStatus.isInstalled ? <CheckCircle2 size={12} /> : <AlertTriangle size={12} />}
            {mihomoStatus.isInstalled ? "已安装" : "未安装"}
          </span>
        </div>

        {showKernelDetails ? (
          <>
            <div className="hairline-divider" />
            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
              <div style={{ minWidth: 0, display: "flex", flexDirection: "column", gap: 4 }}>
                <div style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
                  <span style={{ fontSize: 13, fontWeight: 700 }}>Mihomo 1.19.33</span>
                  {mihomoStatus.version && (
                    <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--mint)" }}>
                      当前版本 {mihomoStatus.version}
                    </span>
                  )}
                  <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
                    · {mihomoStatus.sourceDescription}
                  </span>
                </div>
                <div
                  className="mono"
                  style={{
                    fontSize: 10.5,
                    color: "var(--ink-muted)",
                    overflow: "hidden",
                    textOverflow: "ellipsis",
                    whiteSpace: "nowrap",
                  }}
                >
                  {mihomoStatus.binaryPath || "mihomo-windows-amd64-v1.19.33.zip"}
                </div>
              </div>

              <div style={{ display: "flex", alignItems: "center", gap: 8, flexShrink: 0 }}>
                <button
                  className="btn btn-secondary compact"
                  disabled={props.isDownloadingKernel}
                  onClick={props.onImportLocalKernel}
                >
                  <ArrowDownToLine size={11.5} /> 本地导入
                </button>
                <button
                  className="btn btn-primary compact"
                  disabled={props.isDownloadingKernel}
                  onClick={props.onDownloadKernel}
                >
                  <Download size={11.5} />
                  {props.isDownloadingKernel
                    ? "下载中..."
                    : mihomoStatus.isInstalled
                    ? "重新下载"
                    : "下载安装"}
                </button>
                <button
                  className="btn-icon"
                  title="重新检测 Mihomo 内核"
                  onClick={props.onRefreshKernelStatus}
                >
                  <RefreshCw size={12.5} />
                </button>
                <button
                  className="btn btn-secondary compact"
                  onClick={() => setShowKernelDetails(false)}
                >
                  收起
                </button>
              </div>
            </div>
          </>
        ) : (
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
            <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              Mihomo {mihomoStatus.version ?? "1.19.33"} · {mihomoStatus.sourceDescription}
            </span>
            <button
              type="button"
              style={{
                background: "transparent",
                border: "none",
                color: "var(--solar)",
                fontSize: 11.5,
                fontWeight: 600,
                cursor: "pointer",
              }}
              onClick={() => setShowKernelDetails(true)}
            >
              展开详情
            </button>
          </div>
        )}
      </div>

      {/* 3. Global Default Proxy Banner */}
      <div
        className="card-surface"
        style={{
          padding: "10px 14px",
          borderRadius: 10,
          display: "flex",
          alignItems: "center",
          gap: 10,
        }}
      >
        <Globe size={15} color="#2dd4a7" style={{ flexShrink: 0 }} />
        <span style={{ fontSize: 13, fontWeight: 500, flexShrink: 0 }}>全局默认出口：</span>
        {globalSource && settings.globalMihomoNodeName ? (
          <>
            <span
              style={{
                fontSize: 13,
                fontWeight: 700,
                color: "var(--mint)",
                overflow: "hidden",
                textOverflow: "ellipsis",
                whiteSpace: "nowrap",
              }}
            >
              {globalSource.name} · {settings.globalMihomoNodeName}
            </span>
            <div style={{ flex: 1 }} />
            <button
              className="btn btn-secondary compact"
              onClick={() => props.onSetGlobalNode(null, null)}
            >
              清除全局
            </button>
          </>
        ) : settings.globalProxyUrl ? (
          <>
            <span className="mono" style={{ fontSize: 12.5, color: "var(--mint)" }}>
              {settings.globalProxyUrl}
            </span>
            <div style={{ flex: 1 }} />
          </>
        ) : (
          <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
            跟随系统网络（可在下方订阅展开按分组选节点，或点「分配」绑定给指定账号）
          </span>
        )}
      </div>

      {/* 3.5 Fixed Local Port Mappings Card (v1.3.2 BitBrowser / Third-Party SOCKS5 & HTTP) */}
      <div
        className="card-surface"
        style={{
          padding: 14,
          borderRadius: 13,
          display: "flex",
          flexDirection: "column",
          gap: 11,
          borderColor:
            activeMappingCount > 0 ? "rgba(56, 189, 248, 0.35)" : undefined,
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
          <div
            style={{
              width: 34,
              height: 34,
              borderRadius: 9,
              background: "rgba(56, 189, 248, 0.16)",
              display: "grid",
              placeItems: "center",
              color: "var(--sky)",
              flexShrink: 0,
            }}
          >
            <ArrowLeftRight size={16} />
          </div>

          <div style={{ minWidth: 0, flex: 1 }}>
            <div style={{ display: "flex", alignItems: "center", gap: 7, flexWrap: "wrap" }}>
              <span style={{ fontSize: 13.5, fontWeight: 700, color: "var(--ink-primary)" }}>
                本地端口映射（比特浏览器 / Socks5 &amp; HTTP）
              </span>
              {mappings.length > 0 && (
                <span
                  className={`badge mono ${activeMappingCount > 0 ? "badge-mint" : ""}`}
                  style={{
                    fontSize: 10,
                    padding: "2px 7px",
                    ...(activeMappingCount === 0
                      ? { background: "rgba(148, 163, 184, 0.16)", color: "var(--ink-secondary)" }
                      : {}),
                  }}
                >
                  {activeMappingCount}/{mappings.length} 运行中
                </span>
              )}
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2 }}>
              将 VLESS / Hysteria2 节点映射为固定本地端口（同端口同时支持 Socks5 与 HTTP），直接粘入比特浏览器「代理主机」框。
            </div>
          </div>

          {mappings.length > 0 && (
            <button
              className="btn btn-secondary compact"
              disabled={mappings.every((m) => !m.enabled)}
              onClick={props.onCopyAllEnabledPortMappings}
              title="按行复制所有已启用映射的 socks5://127.0.0.1:端口，适合批量导入比特浏览器"
            >
              <Copy size={11.5} /> 批量复制全部
            </button>
          )}
        </div>

        {mappings.length === 0 ? (
          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 8,
              padding: "8px 10px",
              borderRadius: 8,
              background: "var(--card-sub)",
              fontSize: 11.5,
              color: "var(--ink-muted)",
            }}
          >
            <Info size={13} color="#38bdf8" style={{ flexShrink: 0 }} />
            <span>
              在下方订阅展开任意节点，点击「映射端口」即可自动分配固定本地端口（从 18001 递增）并复制 Socks5 地址。
            </span>
          </div>
        ) : (
          <>
            <div className="hairline-divider" />
            <div style={{ display: "flex", flexDirection: "column", gap: 7 }}>
              {mappings.map((mapping) => {
                const stats = getMappingStats(mapping);
                const isListening = mapping.enabled && Boolean(stats?.isListening);
                const isBusy = props.busyPortMappingIds.has(mapping.id);
                const errMsg = props.portMappingErrorById[mapping.id];
                const srcName =
                  settings.mihomoSources.find((s) => s.id === mapping.sourceId)?.name ?? "未知订阅";
                const exitInfo = props.exitInfoByMappingId[mapping.id];
                const isCheckingExit = props.checkingExitMappingIds.has(mapping.id);
                const dotColor = isBusy
                  ? "var(--amber)"
                  : errMsg
                  ? "var(--coral)"
                  : isListening
                  ? "var(--mint)"
                  : "var(--ink-muted)";

                return (
                  <div
                    key={mapping.id}
                    style={{
                      display: "flex",
                      alignItems: "center",
                      gap: 10,
                      padding: "8px 10px",
                      borderRadius: 9,
                      background: "var(--card-elevated)",
                      border: `1px solid ${errMsg ? "rgba(255, 92, 114, 0.42)" : "var(--hairline)"}`,
                    }}
                  >
                    <button
                      type="button"
                      className="mono"
                      onClick={() => props.onCopyBitBrowserProxy(mapping, "socks5")}
                      title={`点击复制 socks5://127.0.0.1:${mapping.port}\n同时支持 HTTP: http://127.0.0.1:${mapping.port}`}
                      style={{
                        display: "inline-flex",
                        alignItems: "center",
                        gap: 5,
                        padding: "5px 9px",
                        borderRadius: 7,
                        border: "none",
                        cursor: "pointer",
                        fontSize: 11.5,
                        fontWeight: 700,
                        background: isListening
                          ? "rgba(45, 212, 167, 0.14)"
                          : errMsg
                          ? "rgba(255, 92, 114, 0.14)"
                          : "rgba(148, 163, 184, 0.14)",
                        color: isListening
                          ? "var(--mint)"
                          : errMsg
                          ? "var(--coral)"
                          : "var(--ink-secondary)",
                        flexShrink: 0,
                      }}
                    >
                      <span
                        style={{
                          width: 6.5,
                          height: 6.5,
                          borderRadius: "50%",
                          background: dotColor,
                          display: "inline-block",
                        }}
                      />
                      <span>127.0.0.1:{mapping.port}</span>
                      {stats && stats.totalConnections > 0 && (
                        <span style={{ fontSize: 10, opacity: 0.8 }}>
                          · {stats.totalConnections}
                        </span>
                      )}
                    </button>

                    <div style={{ minWidth: 0, flex: 1 }}>
                      <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                        <span
                          style={{
                            fontSize: 12.5,
                            fontWeight: 600,
                            color: "var(--ink-primary)",
                            overflow: "hidden",
                            textOverflow: "ellipsis",
                            whiteSpace: "nowrap",
                          }}
                          title={mapping.nodeName}
                        >
                          {mapping.nodeName}
                        </span>
                        {mapping.label && (
                          <span
                            style={{
                              fontSize: 10,
                              fontWeight: 600,
                              padding: "1.5px 6px",
                              borderRadius: 999,
                              background: "rgba(255, 111, 48, 0.18)",
                              color: "var(--amber)",
                              flexShrink: 0,
                            }}
                          >
                            {mapping.label}
                          </span>
                        )}
                      </div>
                      <div
                        style={{
                          display: "flex",
                          alignItems: "center",
                          gap: 6,
                          fontSize: 10.5,
                          color: "var(--ink-muted)",
                          marginTop: 2,
                        }}
                      >
                        <span>{srcName}</span>
                        {errMsg ? (
                          <span style={{ color: "var(--coral)", overflow: "hidden", textOverflow: "ellipsis", whiteSpace: "nowrap" }}>
                            · {errMsg}
                          </span>
                        ) : exitInfo ? (
                          <span
                            className="mono"
                            style={{
                              fontWeight: 600,
                              color: exitInfo.isRestrictedRegion ? "var(--coral)" : "var(--sky)",
                              overflow: "hidden",
                              textOverflow: "ellipsis",
                              whiteSpace: "nowrap",
                            }}
                          >
                            · {exitInfo.compactBadge}
                          </span>
                        ) : null}
                      </div>
                    </div>

                    <div style={{ display: "flex", alignItems: "center", gap: 6, flexShrink: 0 }}>
                      <button
                        className="btn btn-secondary compact"
                        disabled={isCheckingExit || isBusy}
                        onClick={() => props.onCheckPortMappingExit(mapping)}
                      >
                        <Globe size={11} />
                        {isCheckingExit ? "验真中" : "出口验真"}
                      </button>
                      <button
                        className="btn btn-primary compact"
                        onClick={() => props.onCopyBitBrowserProxy(mapping, "socks5")}
                        title={`复制 socks5://127.0.0.1:${mapping.port} 直接粘贴到比特浏览器「代理主机」框`}
                      >
                        <Copy size={11} /> 复制 Socks5
                      </button>
                      <button
                        className="btn btn-secondary compact"
                        onClick={() => props.onCopyBitBrowserProxy(mapping, "http")}
                        title={`复制 http://127.0.0.1:${mapping.port}`}
                      >
                        HTTP
                      </button>
                      <button
                        className="btn-icon sz-26"
                        title="修改端口号与备注"
                        onClick={() => setEditingPortMapping(mapping)}
                      >
                        <Pencil size={12} />
                      </button>
                      <StudioSwitch
                        checked={mapping.enabled}
                        disabled={isBusy}
                        onChange={(next) => props.onTogglePortMapping(mapping, next)}
                        title={mapping.enabled ? "停用本地端口映射" : "启用本地端口映射"}
                      />
                      <button
                        className="btn-icon sz-26 danger"
                        title="移除映射"
                        onClick={() => props.onDeletePortMapping(mapping)}
                      >
                        <Trash2 size={12} />
                      </button>
                    </div>
                  </div>
                );
              })}
            </div>
          </>
        )}
      </div>

      {/* 4. Search & Action Row */}
      <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
        <div className="search-box" style={{ maxWidth: 360, flex: 1 }}>
          <Search size={12.5} color="#d7dae2" style={{ flexShrink: 0 }} />
          <input
            placeholder="搜索订阅、分组或节点名称..."
            value={searchQuery}
            onChange={(e) => setSearchQuery(e.target.value)}
          />
          {searchQuery && (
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
              onClick={() => setSearchQuery("")}
            >
              <X size={12} />
            </button>
          )}
        </div>

        <div style={{ flex: 1 }} />

        <button
          className="btn btn-primary compact"
          disabled={!mihomoStatus.isInstalled}
          onClick={() => props.onSetShowAddModal(true)}
          title={!mihomoStatus.isInstalled ? "请先安装 Mihomo 内核" : "添加代理订阅或 YAML"}
        >
          <Plus size={12} /> 添加代理
        </button>
      </div>

      {/* 5. Sources List Section */}
      <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
        <div className="section-bar">
          <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-primary)" }}>
            {filteredSources.length} 项代理
          </span>
          <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
            展开按策略分组浏览与排序，支持按组测速、分配到账号或设为全局默认
          </span>
        </div>

        {filteredSources.length === 0 ? (
          <div
            className="card-surface"
            style={{
              padding: "42px 20px",
              display: "flex",
              flexDirection: "column",
              alignItems: "center",
              gap: 10,
              textAlign: "center",
            }}
          >
            <Radio size={28} color="#b8bcc6" />
            <div style={{ fontSize: 14, fontWeight: 700 }}>
              尚未添加任何 Mihomo 订阅或代理节点
            </div>
            <div style={{ fontSize: 12, color: "var(--ink-secondary)", maxWidth: 420 }}>
              点击「+ 添加代理」粘贴机场订阅链接或 Clash / Mihomo YAML 配置内容即可自动解析分组与节点。
            </div>
          </div>
        ) : (
          filteredSources.map((source) => {
            const isExpanded = expandedIds.has(source.id);
            const isRefreshing = refreshingSourceId === source.id;
            const isBatchTesting = batchTestingSourceId === source.id;
            const leaves = getLeafNodes(source);
            const groups = getGroupNodes(source);
            const activeGroupName = selectedGroupBySource[source.id] ?? "";
            const activeGroup = groups.find((g) => g.name === activeGroupName);
            const sortOrder = sortBySource[source.id] ?? "default";
            const visibleItems = resolveVisibleItems(source, activeGroup, sortOrder);
            const kindLabel =
              source.kind === "subscription"
                ? "订阅地址"
                : source.kind === "manualNode"
                ? "手动节点"
                : "手动配置";

            const usage = source.usage;
            const appUsageText = formatSourceAppUsageGB(source);
            const subTotalUsageText = formatSubscriptionTotalUsageGB(usage);
            const usageHelpText =
              "仅统计本助手与 Antigravity / agy CLI 通过此订阅消耗的流量（不含比特浏览器映射与外部代理软件）" +
              (subTotalUsageText ? `\n${subTotalUsageText}` : "");
            const expireText = usage ? formatExpireDate(usage.expireTimestamp) : null;

            return (
              <div
                key={source.id}
                className="card-surface"
                style={{ borderRadius: 13, overflow: "visible" }}
              >
                {/* Accordion Header */}
                <div
                  style={{
                    padding: 14,
                    display: "flex",
                    alignItems: "center",
                    gap: 12,
                    cursor: "pointer",
                  }}
                  onClick={() => toggleExpand(source.id)}
                >
                  <div
                    style={{
                      width: 36,
                      height: 36,
                      borderRadius: 9,
                      background: "rgba(255, 111, 48, 0.14)",
                      display: "grid",
                      placeItems: "center",
                      color: "var(--solar)",
                      flexShrink: 0,
                    }}
                  >
                    {source.kind === "subscription" ? (
                      <ArrowDownToLine size={16} />
                    ) : (
                      <Radio size={16} />
                    )}
                  </div>

                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div style={{ fontSize: 14.5, fontWeight: 700, color: "var(--ink-primary)" }}>
                      {source.name}
                    </div>
                    <div
                      style={{
                        display: "flex",
                        alignItems: "center",
                        gap: 6,
                        fontSize: 11.5,
                        color: "var(--ink-secondary)",
                        marginTop: 2.5,
                      }}
                    >
                      <span>
                        {kindLabel} · {leaves.length} 节点
                        {groups.length > 0 ? ` / ${groups.length} 分组` : ""}
                      </span>
                      {source.lastError && (
                        <span style={{ color: "var(--amber)" }}>· {source.lastError}</span>
                      )}
                    </div>
                  </div>

                  <div
                    style={{ textAlign: "right", flexShrink: 0, marginRight: 4 }}
                    title={usageHelpText}
                  >
                    <div className="mono" style={{ fontSize: 11.5, color: "var(--ink-primary)" }}>
                      {appUsageText}
                    </div>
                    {expireText && (
                      <div className="mono" style={{ fontSize: 10.5, color: "var(--ink-muted)", marginTop: 2 }}>
                        {expireText}
                      </div>
                    )}
                  </div>

                  <div
                    style={{ display: "flex", alignItems: "center", gap: 7, position: "relative" }}
                    onClick={(e) => e.stopPropagation()}
                  >
                    <button
                      className="btn btn-primary compact"
                      disabled={source.nodes.length === 0}
                      onClick={() => {
                        const initialNode =
                          activeGroup?.name ?? leaves[0]?.name ?? source.nodes[0]?.name ?? "";
                        setAssignTarget({
                          source,
                          groupName: activeGroup?.name ?? "",
                          nodeName: initialNode,
                        });
                      }}
                    >
                      <ArrowRight size={11.5} /> 分配
                    </button>

                    {source.subscriptionUrl && (
                      <button
                        className="btn-icon"
                        title="更新订阅"
                        disabled={isRefreshing}
                        onClick={async () => {
                          setRefreshingSourceId(source.id);
                          try {
                            await props.onRefreshSource(source.id);
                          } finally {
                            setRefreshingSourceId(null);
                          }
                        }}
                      >
                        <RefreshCw size={12.5} className={isRefreshing ? "spin" : ""} />
                      </button>
                    )}

                    <button
                      className="btn-icon"
                      title={isExpanded ? "收起节点" : "展开节点"}
                      onClick={() => toggleExpand(source.id)}
                    >
                      {isExpanded ? <ChevronUp size={13.5} /> : <ChevronDown size={13.5} />}
                    </button>

                    <div style={{ position: "relative" }}>
                      <button
                        className="btn-icon sz-26"
                        style={{ background: "transparent", border: "none" }}
                        title="更多操作"
                        onClick={() =>
                          setOpenMenuSourceId((cur) => (cur === source.id ? null : source.id))
                        }
                      >
                        <MoreHorizontal size={15} />
                      </button>

                      {openMenuSourceId === source.id && (
                        <div className="studio-dropdown-menu" style={{ minWidth: 148 }}>
                          <button
                            className="studio-dropdown-option"
                            disabled={!mihomoStatus.isInstalled || isBatchTesting}
                            onClick={async () => {
                              setOpenMenuSourceId(null);
                              setExpandedIds((s) => new Set(s).add(source.id));
                              setBatchTestingSourceId(source.id);
                              try {
                                await props.onTestNodesBatch(
                                  source.id,
                                  collectTestableLeaves(source),
                                  source.name
                                );
                              } finally {
                                setBatchTestingSourceId(null);
                              }
                            }}
                          >
                            一键测速全部节点
                          </button>
                          {source.subscriptionUrl && (
                            <button
                              className="studio-dropdown-option"
                              onClick={async () => {
                                setOpenMenuSourceId(null);
                                setRefreshingSourceId(source.id);
                                try {
                                  await props.onRefreshSource(source.id);
                                } finally {
                                  setRefreshingSourceId(null);
                                }
                              }}
                            >
                              更新订阅
                            </button>
                          )}
                          <button
                            className="studio-dropdown-option"
                            onClick={async () => {
                              setOpenMenuSourceId(null);
                              await props.onResetSourceAppTraffic(source.id);
                            }}
                          >
                            清零本工具流量统计
                          </button>
                          <div className="hairline-divider" style={{ margin: "3px 0" }} />
                          <button
                            className="studio-dropdown-option danger"
                            onClick={() => {
                              setOpenMenuSourceId(null);
                              setDeletingSource(source);
                            }}
                          >
                            删除此代理源
                          </button>
                        </div>
                      )}
                    </div>
                  </div>
                </div>

                {/* Expanded Group & Node Browser */}
                {isExpanded && (
                  <>
                    <div className="hairline-divider" />
                    <div
                      style={{
                        padding: 14,
                        background: "var(--card-sub)",
                        borderBottomLeftRadius: 12,
                        borderBottomRightRadius: 12,
                        display: "flex",
                        flexDirection: "column",
                        gap: 10,
                      }}
                    >
                      {/* Horizontal Group Chips */}
                      {groups.length > 0 && (
                        <div className="h-scroll">
                          <button
                            type="button"
                            className={`group-chip ${!activeGroup ? "active" : ""}`}
                            onClick={() =>
                              setSelectedGroupBySource((p) => ({ ...p, [source.id]: "" }))
                            }
                          >
                            <span>全部节点</span>
                            <span className="group-chip-sub mono">{leaves.length}</span>
                          </button>
                          {groups.map((grp) => (
                            <button
                              key={grp.name}
                              type="button"
                              className={`group-chip ${activeGroup?.name === grp.name ? "active" : ""}`}
                              onClick={() =>
                                setSelectedGroupBySource((p) => ({ ...p, [source.id]: grp.name }))
                              }
                            >
                              <span>{grp.name}</span>
                              <span className="group-chip-sub">{groupStrategyLabel(grp)}</span>
                            </button>
                          ))}
                        </div>
                      )}

                      {/* Active Group Toolbar + Sort Tabs + Batch Delay Test */}
                      <div style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
                        {activeGroup ? (
                          <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                            <span style={{ fontSize: 12, fontWeight: 700 }}>{activeGroup.name}</span>
                            <span className="badge badge-ultra">{groupStrategyLabel(activeGroup)}</span>
                            <span className="mono" style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                              {visibleItems.length} 成员
                            </span>
                          </div>
                        ) : (
                          <span style={{ fontSize: 12, fontWeight: 600, color: "var(--ink-secondary)" }}>
                            全部叶子节点（{visibleItems.length}）
                          </span>
                        )}

                        <div style={{ flex: 1 }} />

                        {/* Sort Tabs (默认 / 名称 / 延迟) */}
                        <div
                          style={{
                            display: "inline-flex",
                            gap: 2,
                            padding: 2,
                            borderRadius: 7,
                            background: "var(--card-surface)",
                            border: "1px solid var(--hairline)",
                          }}
                        >
                          {(
                            [
                              ["default", "默认"],
                              ["name", "名称"],
                              ["latency", "延迟"],
                            ] as [NodeSortOrder, string][]
                          ).map(([opt, label]) => {
                            const active = sortOrder === opt;
                            return (
                              <button
                                key={opt}
                                type="button"
                                onClick={() =>
                                  setSortBySource((p) => ({ ...p, [source.id]: opt }))
                                }
                                style={{
                                  padding: "3.5px 8px",
                                  borderRadius: 5,
                                  border: "none",
                                  background: active ? "rgba(255, 111, 48, 0.22)" : "transparent",
                                  color: active ? "var(--amber)" : "var(--ink-secondary)",
                                  fontSize: 10.5,
                                  fontWeight: active ? 700 : 500,
                                  cursor: "pointer",
                                  fontFamily: "inherit",
                                }}
                              >
                                {label}
                              </button>
                            );
                          })}
                        </div>

                        {activeGroup ? (
                          <>
                            <button
                              className="btn btn-secondary compact"
                              onClick={() => props.onSetGlobalNode(source.id, activeGroup.name)}
                            >
                              设为全局分组
                            </button>
                            <button
                              className="btn btn-secondary compact"
                              disabled={!mihomoStatus.isInstalled || isBatchTesting}
                              onClick={async () => {
                                setBatchTestingSourceId(source.id);
                                try {
                                  await props.onTestNodesBatch(
                                    source.id,
                                    collectTestableLeaves(source, activeGroup),
                                    activeGroup.name
                                  );
                                } finally {
                                  setBatchTestingSourceId(null);
                                }
                              }}
                            >
                              <Gauge size={11.5} />
                              {isBatchTesting ? "测速中..." : "测速本组"}
                            </button>
                          </>
                        ) : (
                          <button
                            className="btn btn-secondary compact"
                            disabled={!mihomoStatus.isInstalled || isBatchTesting}
                            onClick={async () => {
                              setBatchTestingSourceId(source.id);
                              try {
                                await props.onTestNodesBatch(
                                  source.id,
                                  collectTestableLeaves(source),
                                  source.name
                                );
                              } finally {
                                setBatchTestingSourceId(null);
                              }
                            }}
                          >
                            <Gauge size={11.5} />
                            {isBatchTesting ? "测速中..." : "测速全部"}
                          </button>
                        )}
                      </div>

                      {/* Node Rows */}
                      {visibleItems.length === 0 ? (
                        <div
                          style={{
                            textAlign: "center",
                            padding: "16px 0",
                            fontSize: 12,
                            color: "var(--ink-muted)",
                          }}
                        >
                          当前分组或搜索条件下暂无匹配节点
                        </div>
                      ) : (
                        <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
                          {visibleItems.map((node) => {
                            const key = `${source.id}::${node.name}`;
                            const isTesting = testingNodeKey === key;
                            const isGlobal =
                              settings.globalMihomoSourceId === source.id &&
                              settings.globalMihomoNodeName === node.name;
                            const boundCount = accounts.filter(
                              (a) =>
                                a.proxyConfig.mode === "mihomoNode" &&
                                a.proxyConfig.mihomoSourceId === source.id &&
                                a.proxyConfig.mihomoNodeName === node.name
                            ).length;

                            return (
                              <div key={node.name} className="proxy-node-row">
                                <span
                                  className={node.isGroup ? "" : "mono"}
                                  style={{
                                    fontSize: 9.5,
                                    fontWeight: 700,
                                    padding: "2.5px 6px",
                                    borderRadius: 5,
                                    background: node.isGroup
                                      ? "rgba(158, 125, 250, 0.16)"
                                      : "rgba(255, 111, 48, 0.16)",
                                    color: node.isGroup ? "var(--iris)" : "var(--amber)",
                                    minWidth: 62,
                                    textAlign: "center",
                                    flexShrink: 0,
                                  }}
                                >
                                  {node.isGroup
                                    ? groupStrategyLabel(node)
                                    : node.protocolType.toUpperCase()}
                                </span>

                                <span
                                  style={{
                                    fontSize: 12.5,
                                    color: "var(--ink-primary)",
                                    overflow: "hidden",
                                    textOverflow: "ellipsis",
                                    whiteSpace: "nowrap",
                                  }}
                                  title={node.name}
                                >
                                  {node.name}
                                </span>

                                {isGlobal && <span className="badge badge-mint">全局默认</span>}
                                {boundCount > 0 && (
                                  <span className="badge badge-pro">{boundCount} 账号</span>
                                )}

                                <div style={{ flex: 1 }} />

                                {node.isGroup ? (
                                  <button
                                    className="btn btn-secondary compact"
                                    onClick={() =>
                                      setSelectedGroupBySource((p) => ({
                                        ...p,
                                        [source.id]: node.name,
                                      }))
                                    }
                                  >
                                    查看成员 <ChevronRight size={11} />
                                  </button>
                                ) : (
                                  <>
                                    {node.delayMs != null && (
                                      <span
                                        className="mono"
                                        style={{
                                          fontSize: 11.5,
                                          fontWeight: 600,
                                          minWidth: 54,
                                          textAlign: "right",
                                          color:
                                            node.delayMs > 0
                                              ? node.delayMs < 300
                                                ? "var(--mint)"
                                                : node.delayMs < 800
                                                ? "var(--amber)"
                                                : "var(--coral)"
                                              : "var(--coral)",
                                        }}
                                      >
                                        {node.delayMs > 0 ? `${node.delayMs} ms` : "超时"}
                                      </span>
                                    )}
                                    <button
                                      className="btn btn-secondary compact"
                                      disabled={isTesting || !mihomoStatus.isInstalled}
                                      onClick={async () => {
                                        setTestingNodeKey(key);
                                        try {
                                          await props.onTestNode(source.id, node.name);
                                        } finally {
                                          setTestingNodeKey(null);
                                        }
                                      }}
                                    >
                                      {isTesting ? "测速中" : "测速"}
                                    </button>
                                  </>
                                )}

                                {(() => {
                                  const existingMap = findExistingMapping(source.id, node.name);
                                  if (existingMap) {
                                    return (
                                      <button
                                        type="button"
                                        className="mono"
                                        onClick={() => props.onCopyBitBrowserProxy(existingMap, "socks5")}
                                        title={`已映射到本地端口 ${existingMap.port}，点击复制 socks5://127.0.0.1:${existingMap.port}`}
                                        style={{
                                          display: "inline-flex",
                                          alignItems: "center",
                                          gap: 4,
                                          padding: "4.5px 8px",
                                          borderRadius: 6,
                                          background: "rgba(56, 189, 248, 0.16)",
                                          border: "1px solid rgba(56, 189, 248, 0.4)",
                                          color: "var(--sky)",
                                          fontSize: 10.5,
                                          fontWeight: 700,
                                          cursor: "pointer",
                                        }}
                                      >
                                        <span
                                          style={{
                                            width: 5,
                                            height: 5,
                                            borderRadius: "50%",
                                            background: existingMap.enabled
                                              ? "var(--mint)"
                                              : "var(--ink-muted)",
                                            display: "inline-block",
                                          }}
                                        />
                                        :{existingMap.port}
                                      </button>
                                    );
                                  }
                                  return (
                                    <button
                                      className="btn btn-secondary compact"
                                      disabled={!mihomoStatus.isInstalled}
                                      onClick={() =>
                                        props.onAddOrStartPortMapping(source.id, node.name)
                                      }
                                      title="分配固定本地 Socks5/HTTP 端口并复制地址给比特浏览器"
                                    >
                                      <ArrowLeftRight size={11} /> 映射端口
                                    </button>
                                  );
                                })()}

                                <button
                                  className="btn btn-secondary compact"
                                  onClick={() => props.onSetGlobalNode(source.id, node.name)}
                                >
                                  设为全局
                                </button>

                                <button
                                  className="btn btn-primary compact"
                                  onClick={() =>
                                    setAssignTarget({
                                      source,
                                      groupName: node.isGroup ? node.name : activeGroupName,
                                      nodeName: node.name,
                                    })
                                  }
                                >
                                  分配
                                </button>
                              </div>
                            );
                          })}
                        </div>
                      )}
                    </div>
                  </>
                )}
              </div>
            );
          })
        )}
      </div>

      {/* Add Subscription Modal */}
      {props.showAddModal && (
        <AddMihomoProxyModal
          onAdd={async (input, name) => {
            await props.onAddSubscription(input, name);
            props.onSetShowAddModal(false);
          }}
          onClose={() => props.onSetShowAddModal(false)}
        />
      )}

      {/* Edit Fixed Local Port Mapping Modal */}
      {editingPortMapping && (
        <EditLocalPortMappingModal
          mapping={editingPortMapping}
          onSave={async (newPort, newLabel) => {
            await props.onUpdatePortMapping(editingPortMapping, newPort, newLabel);
            setEditingPortMapping(null);
          }}
          onClose={() => setEditingPortMapping(null)}
        />
      )}

      {/* 2-Level Assign Proxy Node Modal */}
      {assignTarget && (
        <AssignMihomoNodeModal
          source={assignTarget.source}
          initialGroupName={assignTarget.groupName}
          initialNodeName={assignTarget.nodeName}
          accounts={accounts}
          onConfirm={async (ids, nodeName, alsoGlobal) => {
            await props.onAssignNodeToAccounts(ids, assignTarget.source.id, nodeName, alsoGlobal);
            setAssignTarget(null);
          }}
          onClose={() => setAssignTarget(null)}
        />
      )}

      {/* Confirm Delete Source */}
      {deletingSource && (
        <ConfirmModal
          title="确定删除此代理订阅？"
          message={`将移除「${deletingSource.name}」，已绑定该订阅节点的账号将自动回退为「跟随全局默认」。`}
          confirmLabel="确认删除"
          onConfirm={() => props.onDeleteSource(deletingSource.id)}
          onClose={() => setDeletingSource(null)}
        />
      )}
    </div>
  );
};

/* Add Subscription / YAML Modal */
const AddMihomoProxyModal: React.FC<{
  onAdd: (input: string, customName: string) => Promise<void>;
  onClose: () => void;
}> = ({ onAdd, onClose }) => {
  const [name, setName] = useState("");
  const [input, setInput] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const submit = async () => {
    if (!input.trim()) {
      setError("请输入订阅链接或粘贴 Clash / Mihomo YAML 内容");
      return;
    }
    setBusy(true);
    setError(null);
    try {
      await onAdd(input, name);
    } catch (e) {
      setError(String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 540 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<Radio size={14} />}
          title="添加 Mihomo 代理订阅"
          subtitle="支持机场订阅链接（自动解析流量与策略分组）或直接粘贴 Clash / Mihomo YAML"
          onClose={onClose}
        />

        <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
          <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
            自定义名称（选填）
          </span>
          <input
            className="input"
            placeholder="例如：CloudNet Global / 美西家宽"
            value={name}
            onChange={(e) => setName(e.target.value)}
          />
        </div>

        <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
          <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
            订阅链接或 YAML 配置内容
          </span>
          <textarea
            className="textarea mono"
            rows={6}
            placeholder="粘贴 https://... 订阅链接，或直接粘贴 Clash / Mihomo YAML 文本..."
            value={input}
            onChange={(e) => setInput(e.target.value)}
          />
        </div>

        {error && (
          <div
            style={{
              padding: "8px 10px",
              borderRadius: 8,
              background: "rgba(245, 80, 91, 0.14)",
              color: "var(--coral)",
              fontSize: 12,
            }}
          >
            {error}
          </div>
        )}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" disabled={busy} onClick={submit}>
            <Check size={12.5} />
            {busy ? "解析中..." : "导入并解析节点"}
          </button>
        </div>
      </div>
    </div>
  );
};

/* 2-Level Group -> Node Assignment Modal (1:1 macOS AssignMihomoNodeSheet) */
const AssignMihomoNodeModal: React.FC<{
  source: MihomoProxySource;
  initialGroupName: string;
  initialNodeName: string;
  accounts: AntigravityAccount[];
  onConfirm: (accountIds: string[], nodeName: string, alsoSetGlobal: boolean) => Promise<void>;
  onClose: () => void;
}> = ({ source, initialGroupName, initialNodeName, accounts, onConfirm, onClose }) => {
  const groups = useMemo(() => source.nodes.filter((n) => n.isGroup), [source]);
  const leaves = useMemo(() => source.nodes.filter((n) => !n.isGroup), [source]);

  const [selectedGroup, setSelectedGroup] = useState(initialGroupName);
  const [selectedNode, setSelectedNode] = useState(initialNodeName || leaves[0]?.name || "");
  const [nodeSearch, setNodeSearch] = useState("");
  const [selectedAccountIds, setSelectedAccountIds] = useState<Set<string>>(() => {
    const pre = new Set<string>();
    for (const a of accounts) {
      if (
        a.proxyConfig.mode === "mihomoNode" &&
        a.proxyConfig.mihomoSourceId === source.id &&
        a.proxyConfig.mihomoNodeName === initialNodeName
      ) {
        pre.add(a.id);
      }
    }
    return pre;
  });
  const [alsoGlobal, setAlsoGlobal] = useState(false);
  const [busy, setBusy] = useState(false);

  const visibleNodes = useMemo(() => {
    const byName = new Map(source.nodes.map((n) => [n.name, n]));
    let base: MihomoNode[] = leaves;
    if (selectedGroup) {
      const grp = groups.find((g) => g.name === selectedGroup);
      if (grp) {
        base = grp.members
          .map((m) => byName.get(m))
          .filter((n): n is MihomoNode => Boolean(n));
      }
    }
    const q = nodeSearch.trim().toLowerCase();
    return q ? base.filter((n) => n.name.toLowerCase().includes(q)) : base;
  }, [source, groups, leaves, selectedGroup, nodeSearch]);

  const toggleAcc = (id: string) => {
    setSelectedAccountIds((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 580 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<ArrowRight size={14} />}
          title="分配代理出口"
          subtitle={`${source.name} · 支持按策略分组二级选节点并批量绑定账号`}
          badgeText={selectedAccountIds.size > 0 ? `已选 ${selectedAccountIds.size} 账号` : undefined}
          onClose={onClose}
        />

        {/* Step 1: Group Chips */}
        {groups.length > 0 && (
          <div style={{ display: "flex", flexDirection: "column", gap: 6 }}>
            <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
              1. 选择策略分组
            </span>
            <div className="h-scroll">
              <button
                type="button"
                className={`group-chip ${selectedGroup === "" ? "active" : ""}`}
                onClick={() => setSelectedGroup("")}
              >
                全部节点 <span className="group-chip-sub mono">{leaves.length}</span>
              </button>
              {groups.map((g) => (
                <button
                  key={g.name}
                  type="button"
                  className={`group-chip ${selectedGroup === g.name ? "active" : ""}`}
                  onClick={() => {
                    setSelectedGroup(g.name);
                    setSelectedNode(g.name);
                  }}
                >
                  {g.name} <span className="group-chip-sub">{groupStrategyLabel(g)}</span>
                </button>
              ))}
            </div>
          </div>
        )}

        {/* Step 2: Node Selection */}
        <div style={{ display: "flex", flexDirection: "column", gap: 7 }}>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
            <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
              2. 选择具体出口节点（当前：<span style={{ color: "var(--mint)" }}>{selectedNode || "未选"}</span>）
            </span>
          </div>
          <input
            className="input"
            placeholder="过滤节点名称..."
            value={nodeSearch}
            onChange={(e) => setNodeSearch(e.target.value)}
          />
          <div
            className="surface-well"
            style={{ maxHeight: 155, overflowY: "auto", padding: 6, display: "flex", flexDirection: "column", gap: 4 }}
          >
            {selectedGroup && (
              <button
                type="button"
                className={`studio-dropdown-option ${selectedNode === selectedGroup ? "active" : ""}`}
                onClick={() => setSelectedNode(selectedGroup)}
              >
                <span>[分组] 直接使用「{selectedGroup}」策略组</span>
                {selectedNode === selectedGroup && <Check size={12} />}
              </button>
            )}
            {visibleNodes.map((n) => (
              <button
                key={n.name}
                type="button"
                className={`studio-dropdown-option ${selectedNode === n.name ? "active" : ""}`}
                onClick={() => setSelectedNode(n.name)}
              >
                <span style={{ overflow: "hidden", textOverflow: "ellipsis" }}>
                  [{n.isGroup ? "分组" : n.protocolType.toUpperCase()}] {n.name}
                  {n.delayMs && n.delayMs > 0 ? ` (${n.delayMs}ms)` : ""}
                </span>
                {selectedNode === n.name && <Check size={12} style={{ flexShrink: 0 }} />}
              </button>
            ))}
          </div>
        </div>

        {/* Step 3: Target Accounts */}
        <div style={{ display: "flex", flexDirection: "column", gap: 7 }}>
          <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between" }}>
            <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
              3. 选择要绑定的账号
            </span>
            {accounts.length > 0 && (
              <button
                type="button"
                style={{
                  background: "transparent",
                  border: "none",
                  color: "var(--solar)",
                  fontSize: 11.5,
                  cursor: "pointer",
                }}
                onClick={() =>
                  setSelectedAccountIds(
                    selectedAccountIds.size === accounts.length
                      ? new Set()
                      : new Set(accounts.map((a) => a.id))
                  )
                }
              >
                {selectedAccountIds.size === accounts.length ? "取消全选" : "全选账号"}
              </button>
            )}
          </div>

          <div
            className="surface-well"
            style={{ maxHeight: 140, overflowY: "auto", padding: 6, display: "flex", flexDirection: "column", gap: 3 }}
          >
            {accounts.length === 0 ? (
              <div style={{ padding: 10, fontSize: 12, color: "var(--ink-muted)", textAlign: "center" }}>
                暂无工作台账号，可勾选下方「同时设为全局默认出口」
              </div>
            ) : (
              accounts.map((acc) => {
                const checked = selectedAccountIds.has(acc.id);
                return (
                  <button
                    key={acc.id}
                    type="button"
                    className={`studio-dropdown-option ${checked ? "active" : ""}`}
                    onClick={() => toggleAcc(acc.id)}
                  >
                    <span style={{ display: "inline-flex", alignItems: "center", gap: 8, minWidth: 0 }}>
                      {checked ? (
                        <CheckSquare size={14} color="#ff6f30" />
                      ) : (
                        <Square size={14} color="#b8bcc6" />
                      )}
                      <span style={{ overflow: "hidden", textOverflow: "ellipsis" }}>
                        {acc.email}
                        {acc.notes ? ` · ${acc.notes}` : ""}
                      </span>
                    </span>
                  </button>
                );
              })
            )}
          </div>

          <label
            style={{
              display: "inline-flex",
              alignItems: "center",
              gap: 8,
              fontSize: 12,
              color: "var(--ink-secondary)",
              cursor: "pointer",
            }}
            onClick={() => setAlsoGlobal((v) => !v)}
          >
            {alsoGlobal ? (
              <CheckSquare size={14} color="#2dd4a7" />
            ) : (
              <Square size={14} color="#b8bcc6" />
            )}
            <span>同时设为全局默认出口</span>
          </label>
        </div>

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button
            className="btn btn-primary"
            disabled={busy || !selectedNode || (selectedAccountIds.size === 0 && !alsoGlobal)}
            onClick={async () => {
              setBusy(true);
              try {
                await onConfirm(Array.from(selectedAccountIds), selectedNode, alsoGlobal);
              } finally {
                setBusy(false);
              }
            }}
          >
            <Check size={12.5} />
            {busy ? "应用中..." : "确认分配"}
          </button>
        </div>
      </div>
    </div>
  );
};

const EditLocalPortMappingModal: React.FC<{
  mapping: LocalProxyPortMapping;
  onSave: (newPort: number, newLabel: string) => Promise<void>;
  onClose: () => void;
}> = ({ mapping, onSave, onClose }) => {
  const [portText, setPortText] = useState(String(mapping.port));
  const [labelText, setLabelText] = useState(mapping.label);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const handleSubmit = async () => {
    const parsed = Number(portText.trim());
    if (!Number.isInteger(parsed) || parsed < 1024 || parsed > 65535) {
      setErrorMsg("请输入 1024–65535 之间的有效端口号");
      return;
    }
    setErrorMsg(null);
    setBusy(true);
    try {
      await onSave(parsed, labelText.trim());
    } catch (e) {
      setErrorMsg(String(e));
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 420 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<ArrowLeftRight size={14} />}
          title="编辑本地端口映射"
          subtitle={mapping.nodeName}
          onClose={onClose}
        />

        <div style={{ display: "flex", flexDirection: "column", gap: 12 }}>
          <div style={{ display: "flex", flexDirection: "column", gap: 5 }}>
            <label style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
              本地固定端口（1024–65535）
            </label>
            <input
              className="studio-input mono"
              placeholder="例如 18001"
              value={portText}
              onChange={(e) => setPortText(e.target.value)}
            />
          </div>

          <div style={{ display: "flex", flexDirection: "column", gap: 5 }}>
            <label style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
              用途备注（选填，例如：比特窗口1 · 美国）
            </label>
            <input
              className="studio-input"
              placeholder="选填备注..."
              value={labelText}
              onChange={(e) => setLabelText(e.target.value)}
            />
          </div>

          {errorMsg && (
            <div style={{ fontSize: 11.5, color: "var(--coral)" }}>{errorMsg}</div>
          )}
        </div>

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" disabled={busy} onClick={handleSubmit}>
            <Check size={12.5} />
            {busy ? "保存中..." : "保存并应用"}
          </button>
        </div>
      </div>
    </div>
  );
};
