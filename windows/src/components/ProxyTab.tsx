import React, { useMemo, useState } from "react";
import {
  CheckCircle2,
  Cpu,
  Download,
  Globe,
  Plus,
  Radio,
  RefreshCw,
  Trash2,
  Zap,
} from "lucide-react";
import type {
  AntigravityAccount,
  AppSettings,
  MihomoEngineStatus,
  MihomoProxySource,
  ProxyExitInfo,
} from "../types";

interface Props {
  settings: AppSettings;
  accounts: AntigravityAccount[];
  currentAccount?: AntigravityAccount;
  mihomoStatus: MihomoEngineStatus;
  globalExitInfo?: ProxyExitInfo | null;
  isDownloadingKernel: boolean;
  isCheckingGlobalExit: boolean;
  isAutoSelecting: boolean;
  onDownloadKernel: () => void;
  onAddSubscription: (input: string, customName: string) => Promise<void>;
  onRefreshSource: (sourceId: string) => void;
  onDeleteSource: (sourceId: string) => void;
  onTestNode: (sourceId: string, nodeName: string) => Promise<void>;
  onSetGlobalNode: (sourceId: string, nodeName: string) => void;
  onAssignNodeToAccount: (accountId: string, sourceId: string, nodeName: string) => void;
  onCheckGlobalExit: () => void;
  onAutoSelectFastest: (accountId: string) => void;
}

export const ProxyTab: React.FC<Props> = (props) => {
  const { settings, mihomoStatus, globalExitInfo, currentAccount } = props;
  const [showAdd, setShowAdd] = useState(false);
  const [subInput, setSubInput] = useState("");
  const [subName, setSubName] = useState("");
  const [adding, setAdding] = useState(false);
  const [selectedSourceId, setSelectedSourceId] = useState<string>(
    settings.mihomoSources[0]?.id ?? ""
  );
  const [selectedGroup, setSelectedGroup] = useState<string>("");
  const [nodeSearch, setNodeSearch] = useState("");
  const [testingKey, setTestingKey] = useState<string | null>(null);
  const [assignAccountId, setAssignAccountId] = useState<string>(currentAccount?.id ?? "");

  const activeSource: MihomoProxySource | undefined =
    settings.mihomoSources.find((s) => s.id === selectedSourceId) ?? settings.mihomoSources[0];

  const groups = useMemo(
    () => (activeSource ? activeSource.nodes.filter((n) => n.isGroup) : []),
    [activeSource]
  );

  const visibleNodes = useMemo(() => {
    if (!activeSource) return [];
    const leafMap = new Map(
      activeSource.nodes.filter((n) => !n.isGroup).map((n) => [n.name, n])
    );
    let list = activeSource.nodes.filter((n) => !n.isGroup);
    if (selectedGroup) {
      const grp = groups.find((g) => g.name === selectedGroup);
      if (grp && grp.members.length > 0) {
        list = grp.members
          .map((m) => leafMap.get(m))
          .filter((x): x is NonNullable<typeof x> => Boolean(x));
      }
    }
    const q = nodeSearch.trim().toLowerCase();
    if (q) {
      list = list.filter(
        (n) => n.name.toLowerCase().includes(q) || n.protocolType.toLowerCase().includes(q)
      );
    }
    return list;
  }, [activeSource, groups, selectedGroup, nodeSearch]);

  const handleAdd = async () => {
    if (!subInput.trim()) return;
    setAdding(true);
    try {
      await props.onAddSubscription(subInput, subName);
      setSubInput("");
      setSubName("");
      setShowAdd(false);
    } finally {
      setAdding(false);
    }
  };

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 14 }}>
      {/* Header */}
      <div
        className="card-surface"
        style={{
          padding: "12px 16px",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
          <div className="brand-badge" style={{ width: 38, height: 38 }}>
            <Radio size={18} />
          </div>
          <div>
            <div style={{ fontSize: 17, fontWeight: 800 }}>代理中心</div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              内置独立 Mihomo Windows 内核 · 不修改系统代理 · 按分组浏览测速与出口 IP 验真
            </div>
          </div>
        </div>

        <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
          {globalExitInfo && (
            <span
              className={`badge mono ${
                globalExitInfo.isRestrictedRegion ? "badge-coral" : "badge-mint"
              }`}
              style={{ padding: "5px 10px", fontSize: 11 }}
            >
              {globalExitInfo.compactBadge}
            </span>
          )}
          <button
            className="btn btn-secondary"
            disabled={props.isCheckingGlobalExit}
            onClick={props.onCheckGlobalExit}
          >
            <Globe size={13} />
            {props.isCheckingGlobalExit ? "验真中..." : "出口 IP 验真"}
          </button>
          {currentAccount && (
            <button
              className="btn btn-secondary"
              disabled={props.isAutoSelecting}
              onClick={() => props.onAutoSelectFastest(currentAccount.id)}
            >
              <Zap size={13} />
              {props.isAutoSelecting ? "优选中..." : "优选同组最快"}
            </button>
          )}
          <button className="btn btn-primary" onClick={() => setShowAdd((v) => !v)}>
            <Plus size={13} /> 添加订阅 / YAML
          </button>
        </div>
      </div>

      {/* Mihomo Engine Card */}
      <div
        className="card-surface"
        style={{
          padding: "12px 16px",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          gap: 12,
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
          <Cpu size={18} color="#ff6f30" />
          <div>
            <div style={{ fontWeight: 700, fontSize: 13 }}>
              Mihomo Windows 内核{" "}
              {mihomoStatus.isInstalled ? (
                <span className="badge badge-mint" style={{ marginLeft: 6 }}>
                  <CheckCircle2 size={10} /> 已安装 {mihomoStatus.version ?? ""}
                </span>
              ) : (
                <span className="badge badge-pro" style={{ marginLeft: 6 }}>
                  未安装
                </span>
              )}
            </div>
            <div className="mono" style={{ fontSize: 11, color: "var(--ink-muted)", marginTop: 2 }}>
              {mihomoStatus.binaryPath || mihomoStatus.sourceDescription}
            </div>
          </div>
        </div>
        <button
          className="btn btn-secondary"
          disabled={props.isDownloadingKernel}
          onClick={props.onDownloadKernel}
        >
          <Download size={13} />
          {props.isDownloadingKernel
            ? "下载中..."
            : mihomoStatus.isInstalled
            ? "重新下载内核"
            : "一键下载 Mihomo 内核"}
        </button>
      </div>

      {/* Add Subscription Panel */}
      {showAdd && (
        <div className="card-elevated" style={{ padding: 14, display: "flex", flexDirection: "column", gap: 10 }}>
          <div style={{ fontWeight: 700 }}>导入 Clash / Mihomo 订阅链接或 YAML 文本</div>
          <input
            className="input"
            placeholder="自定义名称（选填，例如：苏菲家宽）"
            value={subName}
            onChange={(e) => setSubName(e.target.value)}
          />
          <textarea
            className="textarea mono"
            rows={4}
            placeholder="粘贴 https://... 订阅链接，或直接粘贴 Clash/Mihomo YAML 配置内容..."
            value={subInput}
            onChange={(e) => setSubInput(e.target.value)}
          />
          <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
            <button className="btn btn-secondary" onClick={() => setShowAdd(false)}>
              取消
            </button>
            <button className="btn btn-primary" disabled={adding} onClick={handleAdd}>
              {adding ? "解析中..." : "导入并解析节点"}
            </button>
          </div>
        </div>
      )}

      {/* Sources & Grouped Nodes */}
      {settings.mihomoSources.length === 0 ? (
        <div className="card-surface" style={{ padding: 40, textAlign: "center", color: "var(--ink-secondary)" }}>
          尚未添加任何代理订阅，点击右上角「+ 添加订阅 / YAML」导入你的机场订阅。
        </div>
      ) : (
        <div className="card-surface" style={{ padding: 14, display: "flex", flexDirection: "column", gap: 12 }}>
          <div style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
            {settings.mihomoSources.map((src) => (
              <button
                key={src.id}
                className={`btn ${activeSource?.id === src.id ? "btn-primary" : "btn-secondary"}`}
                onClick={() => {
                  setSelectedSourceId(src.id);
                  setSelectedGroup("");
                }}
              >
                {src.name} ({src.nodes.filter((n) => !n.isGroup).length})
              </button>
            ))}
            <div style={{ flex: 1 }} />
            {activeSource?.subscriptionUrl && (
              <button
                className="btn btn-secondary"
                onClick={() => props.onRefreshSource(activeSource.id)}
              >
                <RefreshCw size={12} /> 更新订阅
              </button>
            )}
            {activeSource && (
              <button
                className="btn btn-danger"
                onClick={() => props.onDeleteSource(activeSource.id)}
              >
                <Trash2 size={12} /> 删除
              </button>
            )}
          </div>

          {activeSource && (
            <>
              {/* Proxy Group Chips */}
              {groups.length > 0 && (
                <div style={{ display: "flex", gap: 6, flexWrap: "wrap" }}>
                  <button
                    className={`btn ${selectedGroup === "" ? "btn-mint" : "btn-secondary"}`}
                    style={{ padding: "4px 10px", fontSize: 11.5 }}
                    onClick={() => setSelectedGroup("")}
                  >
                    全部节点 ({activeSource.nodes.filter((n) => !n.isGroup).length})
                  </button>
                  {groups.map((g) => (
                    <button
                      key={g.name}
                      className={`btn ${selectedGroup === g.name ? "btn-mint" : "btn-secondary"}`}
                      style={{ padding: "4px 10px", fontSize: 11.5 }}
                      onClick={() => setSelectedGroup(g.name)}
                    >
                      {g.name} ({g.members.length})
                    </button>
                  ))}
                </div>
              )}

              {/* Search & Assign Target Account */}
              <div style={{ display: "flex", gap: 10, alignItems: "center" }}>
                <input
                  className="input"
                  style={{ maxWidth: 260 }}
                  placeholder="过滤节点名或协议..."
                  value={nodeSearch}
                  onChange={(e) => setNodeSearch(e.target.value)}
                />
                <div style={{ flex: 1 }} />
                {props.accounts.length > 0 && (
                  <select
                    className="select"
                    style={{ width: 230, padding: "6px 8px" }}
                    value={assignAccountId}
                    onChange={(e) => setAssignAccountId(e.target.value)}
                  >
                    <option value="">选择快速绑定目标账号...</option>
                    {props.accounts.map((a) => (
                      <option key={a.id} value={a.id}>
                        {a.notes ? `${a.notes} (${a.email})` : a.email}
                      </option>
                    ))}
                  </select>
                )}
              </div>

              {/* Node Cards Grid */}
              <div className="grid-3">
                {visibleNodes.map((node) => {
                  const isGlobal =
                    settings.globalMihomoSourceId === activeSource.id &&
                    settings.globalMihomoNodeName === node.name;
                  const tKey = `${activeSource.id}::${node.name}`;
                  const isTesting = testingKey === tKey;
                  const delay = node.delayMs;
                  return (
                    <div
                      key={node.name}
                      className="card-elevated"
                      style={{
                        padding: "10px 12px",
                        borderColor: isGlobal ? "rgba(45, 212, 167, 0.6)" : undefined,
                        display: "flex",
                        flexDirection: "column",
                        gap: 8,
                      }}
                    >
                      <div style={{ display: "flex", justifyContent: "space-between", gap: 6 }}>
                        <span
                          style={{
                            fontWeight: 700,
                            fontSize: 12,
                            overflow: "hidden",
                            textOverflow: "ellipsis",
                            whiteSpace: "nowrap",
                          }}
                          title={node.name}
                        >
                          {node.name}
                        </span>
                        <span className="badge badge-sky mono" style={{ flexShrink: 0 }}>
                          {node.protocolType.toUpperCase()}
                        </span>
                      </div>

                      <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 6 }}>
                        <span
                          className="mono"
                          style={{
                            fontSize: 11,
                            color:
                              delay == null
                                ? "var(--ink-muted)"
                                : delay > 0
                                ? delay < 250
                                  ? "var(--mint)"
                                  : "var(--amber)"
                                : "var(--coral)",
                          }}
                        >
                          {delay == null ? "未测速" : delay > 0 ? `${delay} ms` : "超时"}
                        </span>

                        <div style={{ display: "flex", gap: 5 }}>
                          <button
                            className="btn btn-secondary"
                            style={{ padding: "3px 8px", fontSize: 11 }}
                            disabled={isTesting}
                            onClick={async () => {
                              setTestingKey(tKey);
                              try {
                                await props.onTestNode(activeSource.id, node.name);
                              } finally {
                                setTestingKey(null);
                              }
                            }}
                          >
                            {isTesting ? "..." : "测速"}
                          </button>
                          <button
                            className={`btn ${isGlobal ? "btn-mint" : "btn-secondary"}`}
                            style={{ padding: "3px 8px", fontSize: 11 }}
                            onClick={() => props.onSetGlobalNode(activeSource.id, node.name)}
                          >
                            {isGlobal ? "全局中" : "设全局"}
                          </button>
                          {assignAccountId && (
                            <button
                              className="btn btn-primary"
                              style={{ padding: "3px 8px", fontSize: 11 }}
                              onClick={() =>
                                props.onAssignNodeToAccount(
                                  assignAccountId,
                                  activeSource.id,
                                  node.name
                                )
                              }
                            >
                              绑定
                            </button>
                          )}
                        </div>
                      </div>
                    </div>
                  );
                })}
              </div>
            </>
          )}
        </div>
      )}
    </div>
  );
};
