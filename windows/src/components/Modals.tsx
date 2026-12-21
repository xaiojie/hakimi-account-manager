import React, { useMemo, useState } from "react";
import {
  AlertTriangle,
  Check,
  CheckCircle2,
  Copy,
  Download,
  ExternalLink,
  Folder,
  KeyRound,
  Monitor,
  Play,
  Radio,
  RefreshCw,
  Settings,
  SlidersHorizontal,
  Terminal,
  Zap,
} from "lucide-react";
import { api } from "../api";
import type {
  AccountProxyConfig,
  AntigravityAccount,
  AppReleaseInfo,
  AppSettings,
  ClientVersionStatus,
  OAuthSessionInfo,
} from "../types";
import {
  AccountAvatar,
  proxyDisplayBadge,
  StudioDropdown,
  StudioSegmentBar,
  StudioSheetHeader,
  StudioSwitch,
  TierBadge,
} from "./StudioUI";

/* 1. OAuth Modal */
export const OAuthModal: React.FC<{
  session: OAuthSessionInfo | null;
  targetEmail?: string | null;
  busy: boolean;
  error?: string | null;
  onOpenBrowser: (url: string) => void;
  onCompleteManual: (raw: string) => Promise<void>;
  onClose: () => void;
}> = ({ session, targetEmail, busy, error, onOpenBrowser, onCompleteManual, onClose }) => {
  const [manual, setManual] = useState("");
  const [copiedUrl, setCopiedUrl] = useState(false);

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 540 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<KeyRound size={14} />}
          title={targetEmail ? `重新授权：${targetEmail}` : "Google 官方统一授权添加账号"}
          subtitle="经由官方 agy CLI 统一授权通道，复制浏览器授权码提交即可"
          onClose={onClose}
        />

        <p style={{ color: "var(--ink-secondary)", fontSize: 12.5, lineHeight: 1.65 }}>
          已通过官方 agy CLI 生成统一授权链接并在浏览器中打开。请完成 Google 登录并同意授权，随后将页面显示的授权码（或完整回调 URL）粘贴到下方提交。
        </p>

        {session && (
          <div style={{ display: "flex", gap: 8 }}>
            <button className="btn btn-secondary" onClick={() => onOpenBrowser(session.authUrl)}>
              <ExternalLink size={12.5} /> 重新打开授权页面
            </button>
            <button
              className="btn btn-secondary"
              onClick={() => {
                navigator.clipboard.writeText(session.authUrl);
                setCopiedUrl(true);
                window.setTimeout(() => setCopiedUrl(false), 1800);
              }}
            >
              {copiedUrl ? <Check size={12.5} color="#2dd4a7" /> : <Copy size={12.5} />}
              {copiedUrl ? "已复制链接" : "复制授权链接"}
            </button>
          </div>
        )}

        <div className="surface-well" style={{ padding: 12, display: "flex", flexDirection: "column", gap: 7 }}>
          <div style={{ fontSize: 11.5, color: "var(--ink-primary)", fontWeight: 600 }}>
            粘贴浏览器显示的授权码（或完整回调 URL）
          </div>
          <div style={{ display: "flex", gap: 8 }}>
            <input
              className="input mono"
              placeholder="粘贴 4/0A... 授权码或 https://antigravity.google/oauth-callback?code=..."
              value={manual}
              onChange={(e) => setManual(e.target.value)}
            />
            <button
              className="btn btn-primary"
              disabled={!manual.trim() || busy}
              onClick={() => onCompleteManual(manual)}
            >
              {busy ? "提交中..." : "提交授权码"}
            </button>
          </div>
        </div>

        {error && (
          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 8,
              color: "var(--coral)",
              fontSize: 12,
              background: "rgba(245, 80, 91, 0.12)",
              border: "1px solid rgba(245, 80, 91, 0.35)",
              padding: "9px 11px",
              borderRadius: 8,
            }}
          >
            <AlertTriangle size={14} style={{ flexShrink: 0 }} />
            <span style={{ userSelect: "text" }}>{error}</span>
          </div>
        )}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end" }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
        </div>
      </div>
    </div>
  );
};

/* 2. Switch & Launch Modal (1:1 macOS SwitchLaunchSheet) */
export const SwitchLaunchModal: React.FC<{
  account: AntigravityAccount;
  settings: AppSettings;
  busy: boolean;
  error?: string | null;
  onSavePaths: (patch: Partial<AppSettings>) => Promise<void>;
  onDetectPaths: () => Promise<[string | null, string | null]>;
  onConfirm: (client: "desktop" | "cli", launch: boolean) => void;
  onConfirmIsolatedCli: (cliPath: string | null, workDir: string | null, terminal: string) => void;
  onClose: () => void;
}> = ({
  account,
  settings,
  busy,
  error,
  onSavePaths,
  onDetectPaths,
  onConfirm,
  onConfirmIsolatedCli,
  onClose,
}) => {
  const [client, setClient] = useState<"desktop" | "cli">(
    settings.defaultClient === "cli" ? "cli" : "desktop"
  );
  const [desktopPath, setDesktopPath] = useState(settings.desktopLaunchPath);
  const [cliPath, setCliPath] = useState(settings.cliLaunchPath);
  const [cliWorkDir, setCliWorkDir] = useState(settings.cliWorkingDirectory);
  const [terminal, setTerminal] = useState(settings.defaultTerminal || "wt");
  const [isolatedCli, setIsolatedCli] = useState(false);
  const [statusNote, setStatusNote] = useState<string | null>(null);

  const currentPath = client === "desktop" ? desktopPath : cliPath;
  const setCurrentPath = (v: string) => {
    if (client === "desktop") setDesktopPath(v);
    else setCliPath(v);
  };
  const isPathConfigured = currentPath.trim().length > 0;
  const tier = account.quota?.subscriptionTier || account.subscriptionTier;

  const persistPaths = async (silent = false) => {
    await onSavePaths({
      desktopLaunchPath: desktopPath.trim(),
      cliLaunchPath: cliPath.trim(),
      cliWorkingDirectory: cliWorkDir.trim(),
      defaultClient: client,
      defaultTerminal: terminal,
    });
    if (!silent) setStatusNote("路径配置已保存");
  };

  const browseExe = async () => {
    try {
      const picked = await api.pickFile(
        client === "desktop" ? "选择 Antigravity.exe" : "选择 agy.exe / agy.cmd",
        "可执行文件",
        ["exe", "cmd", "bat"]
      );
      if (picked) {
        setCurrentPath(picked);
        setStatusNote("已选择可执行文件");
      }
    } catch (e) {
      setStatusNote(String(e));
    }
  };

  const autoDetect = async () => {
    const [d, c] = await onDetectPaths();
    if (client === "desktop") {
      if (d) {
        setDesktopPath(d);
        setStatusNote("已自动检测到 Antigravity.exe");
      } else {
        setStatusNote("未自动找到 Antigravity.exe，请点击「选择」手动指定");
      }
    } else {
      if (c) {
        setCliPath(c);
        setStatusNote("已自动检测到 agy CLI");
      } else {
        setStatusNote("未在 PATH 或默认目录找到 agy，请手动指定");
      }
    }
  };

  const copyCliCommand = async () => {
    try {
      const cmd = isolatedCli
        ? await api.buildIsolatedCliCommand(
            account.id,
            cliPath.trim() || null,
            cliWorkDir.trim() || null
          )
        : await api.buildCliCommand(
            account.id,
            cliPath.trim() || null,
            cliWorkDir.trim() || null
          );
      await navigator.clipboard.writeText(cmd);
      setStatusNote(
        isolatedCli
          ? "已复制独立多开 PowerShell CLI 启动命令"
          : "已复制带代理的 PowerShell CLI 启动命令"
      );
    } catch (e) {
      setStatusNote(String(e));
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 610 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<Zap size={14} fill="currentColor" />}
          title="切换与启动客户端"
          subtitle="支持 Antigravity 桌面端与 CLI (agy)"
          onClose={onClose}
        />

        {/* Target Account Banner */}
        <div
          className="surface-well"
          style={{
            padding: "10px 12px",
            display: "flex",
            alignItems: "center",
            gap: 10,
          }}
        >
          <AccountAvatar
            email={account.email}
            notes={account.notes}
            avatarUrl={account.avatarUrl}
            size={28}
            cornerRadius={8}
          />
          <span
            style={{
              fontSize: 13,
              fontWeight: 600,
              overflow: "hidden",
              textOverflow: "ellipsis",
              whiteSpace: "nowrap",
            }}
          >
            {account.email}
          </span>
          <TierBadge tier={tier} />
          <div style={{ flex: 1 }} />
          <span
            style={{
              display: "inline-flex",
              alignItems: "center",
              gap: 4,
              fontSize: 11.5,
              color: "var(--mint)",
              flexShrink: 0,
            }}
          >
            <Radio size={11.5} />
            {proxyDisplayBadge(account, settings)}
          </span>
        </div>

        {/* 2-Tab Client Switcher */}
        <StudioSegmentBar
          value={client}
          onChange={setClient}
          items={[
            { value: "desktop", label: "Antigravity 桌面端", icon: <Monitor size={12.5} /> },
            { value: "cli", label: "Antigravity CLI (agy)", icon: <Terminal size={12.5} /> },
          ]}
        />

        {/* Launch Path Section */}
        <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
          <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
            {client === "desktop" ? "Antigravity 桌面端路径" : "agy CLI 可执行路径"}
          </span>

          <div style={{ display: "flex", gap: 7 }}>
            <input
              className="input mono"
              placeholder={
                client === "desktop"
                  ? "C:\\Users\\...\\AppData\\Local\\Programs\\Antigravity\\Antigravity.exe"
                  : "C:\\Users\\...\\.local\\bin\\agy.exe"
              }
              value={currentPath}
              onChange={(e) => setCurrentPath(e.target.value)}
            />
            <button className="btn btn-secondary compact" onClick={browseExe}>
              <Folder size={11.5} /> 选择
            </button>
            <button className="btn btn-secondary compact" onClick={autoDetect}>
              自动检测
            </button>
            <button className="btn btn-secondary compact" onClick={() => persistPaths(false)}>
              保存
            </button>
          </div>

          <div style={{ display: "flex", alignItems: "center", gap: 10, fontSize: 11.5 }}>
            {isPathConfigured ? (
              <span style={{ display: "inline-flex", alignItems: "center", gap: 4, color: "var(--mint)" }}>
                <CheckCircle2 size={12.5} /> 路径已配置
              </span>
            ) : (
              <span style={{ display: "inline-flex", alignItems: "center", gap: 4, color: "var(--amber)" }}>
                <AlertTriangle size={12.5} /> 未检测到路径（可点击自动检测或手动选择）
              </span>
            )}
            {currentPath && (
              <button
                type="button"
                style={{
                  background: "transparent",
                  border: "none",
                  color: "var(--solar)",
                  fontSize: 11.5,
                  cursor: "pointer",
                }}
                onClick={() => setCurrentPath("")}
              >
                清除
              </button>
            )}
            {statusNote && <span style={{ color: "var(--ink-secondary)" }}>· {statusNote}</span>}
          </div>
        </div>

        {/* Extra CLI Options */}
        {client === "cli" && (
          <div className="surface-well" style={{ padding: 11, display: "flex", flexDirection: "column", gap: 10 }}>
            <div style={{ display: "flex", gap: 12 }}>
              <div style={{ width: 185, display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>启动终端</span>
                <StudioDropdown
                  value={terminal}
                  variant="well"
                  align="left"
                  fullWidth
                  options={[
                    { value: "wt", label: "Windows Terminal (推荐)" },
                    { value: "powershell", label: "PowerShell" },
                    { value: "cmd", label: "命令提示符 (CMD)" },
                  ]}
                  onChange={setTerminal}
                />
              </div>

              <div style={{ flex: 1, display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>工作目录（留空默认用户目录）</span>
                <div style={{ display: "flex", gap: 6 }}>
                  <input
                    className="input mono"
                    placeholder="~"
                    value={cliWorkDir}
                    onChange={(e) => setCliWorkDir(e.target.value)}
                  />
                  <button
                    className="btn btn-secondary compact"
                    onClick={async () => {
                      const dir = await api.pickFolder("选择 CLI 工作目录");
                      if (dir) setCliWorkDir(dir);
                    }}
                  >
                    目录
                  </button>
                </div>
              </div>
            </div>

            <div
              style={{
                display: "flex",
                alignItems: "center",
                justifyContent: "space-between",
                gap: 10,
                padding: "9px 10px",
                borderRadius: 8,
                background: isolatedCli ? "rgba(56, 189, 248, 0.10)" : "rgba(255, 255, 255, 0.03)",
                border: `1px solid ${
                  isolatedCli ? "rgba(56, 189, 248, 0.38)" : "var(--hairline)"
                }`,
              }}
            >
              <div style={{ display: "flex", flexDirection: "column", gap: 2 }}>
                <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                  <span
                    style={{
                      fontSize: 12,
                      fontWeight: 700,
                      color: isolatedCli ? "var(--sky)" : "var(--ink-primary)",
                    }}
                  >
                    独立账号多开模式
                  </span>
                  {isolatedCli && (
                    <span className="badge badge-sky" style={{ fontSize: 9.5, padding: "1px 6px" }}>
                      并行隔离
                    </span>
                  )}
                </div>
                <span style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                  为该账号生成独立 HOME / GEMINI_HOME 凭证目录，不覆盖桌面端和默认 agy 登录
                </span>
              </div>
              <StudioSwitch checked={isolatedCli} onChange={setIsolatedCli} />
            </div>

            <div>
              <button className="btn btn-secondary compact" onClick={copyCliCommand}>
                <Copy size={11.5} />{" "}
                {isolatedCli ? "复制独立多开 CLI 启动命令" : "复制带代理的 CLI 启动命令"}
              </button>
            </div>
          </div>
        )}

        {error && (
          <div
            style={{
              display: "flex",
              alignItems: "center",
              gap: 8,
              padding: "9px 11px",
              borderRadius: 8,
              background: "rgba(245, 80, 91, 0.12)",
              border: "1px solid rgba(245, 80, 91, 0.35)",
              color: "var(--coral)",
              fontSize: 12,
            }}
          >
            <AlertTriangle size={14} style={{ flexShrink: 0 }} />
            <span style={{ userSelect: "text" }}>{error}</span>
          </div>
        )}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          {!(client === "cli" && isolatedCli) && (
            <button
              className="btn btn-secondary"
              disabled={busy}
              onClick={async () => {
                await persistPaths(true);
                onConfirm(client, false);
              }}
            >
              仅切号
            </button>
          )}
          <button
            className="btn btn-primary"
            disabled={busy || (!isPathConfigured && client === "desktop")}
            onClick={async () => {
              await persistPaths(true);
              if (client === "cli" && isolatedCli) {
                onConfirmIsolatedCli(cliPath.trim() || null, cliWorkDir.trim() || null, terminal);
              } else {
                onConfirm(client, true);
              }
            }}
          >
            {client === "cli" && isolatedCli ? (
              <Terminal size={12} />
            ) : (
              <Play size={11} fill="currentColor" />
            )}
            {busy
              ? client === "cli" && isolatedCli
                ? "正在启动独立 CLI..."
                : "正在切号并启动..."
              : client === "cli" && isolatedCli
              ? "独立多开 agy CLI"
              : "切换并启动"}
          </button>
        </div>
      </div>
    </div>
  );
};

/* 3. Edit Account Modal (1:1 macOS AccountEditSheet) */
export const EditAccountModal: React.FC<{
  account: AntigravityAccount;
  settings: AppSettings;
  onSave: (updated: AntigravityAccount) => void;
  onClose: () => void;
}> = ({ account, settings, onSave, onClose }) => {
  const [notes, setNotes] = useState(account.notes ?? "");
  const [tags, setTags] = useState(account.tags.join(", "));
  const [mode, setMode] = useState<"followGlobal" | "mihomoNode" | "custom" | "direct">(
    (["followGlobal", "mihomoNode", "custom", "direct"].includes(account.proxyConfig.mode)
      ? account.proxyConfig.mode
      : "followGlobal") as "followGlobal" | "mihomoNode" | "custom" | "direct"
  );
  const [sourceId, setSourceId] = useState(
    account.proxyConfig.mihomoSourceId ?? settings.mihomoSources[0]?.id ?? ""
  );
  const [nodeName, setNodeName] = useState(
    account.proxyConfig.mihomoNodeName ??
      settings.mihomoSources.find((s) => s.id === (account.proxyConfig.mihomoSourceId ?? settings.mihomoSources[0]?.id))
        ?.nodes[0]?.name ??
      ""
  );
  const [nodeSearch, setNodeSearch] = useState("");
  const [customUrl, setCustomUrl] = useState(account.proxyConfig.customUrl ?? "");
  const [error, setError] = useState<string | null>(null);

  const selectedSource = settings.mihomoSources.find((s) => s.id === sourceId);
  const filteredNodes = useMemo(() => {
    if (!selectedSource) return [];
    const q = nodeSearch.trim().toLowerCase();
    return q
      ? selectedSource.nodes.filter((n) => n.name.toLowerCase().includes(q))
      : selectedSource.nodes;
  }, [selectedSource, nodeSearch]);

  const handleSave = () => {
    setError(null);
    if (mode === "mihomoNode" && (!sourceId || !nodeName)) {
      setError("请选择订阅源和出口节点");
      return;
    }
    if (mode === "custom" && !customUrl.trim()) {
      setError("请输入自定义代理地址，例如 http://127.0.0.1:7897");
      return;
    }
    const proxyConfig: AccountProxyConfig = {
      mode,
      customUrl: mode === "custom" ? customUrl.trim() : null,
      mihomoSourceId: mode === "mihomoNode" ? sourceId || null : null,
      mihomoNodeName: mode === "mihomoNode" ? nodeName || null : null,
      presetId: null,
    };
    onSave({
      ...account,
      notes: notes.trim() || null,
      tags: tags
        .split(/[,，]/)
        .map((t) => t.trim())
        .filter(Boolean),
      proxyConfig,
    });
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 510 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<SlidersHorizontal size={14} />}
          title="编辑账号与代理"
          subtitle={account.email}
          onClose={onClose}
        />

        <div className="grid-2" style={{ gap: 10 }}>
          <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
            <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>备注</span>
            <input
              className="input"
              placeholder="例如：主力开发号 / 美西大号"
              value={notes}
              onChange={(e) => setNotes(e.target.value)}
            />
          </div>
          <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
            <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>标签（逗号分隔）</span>
            <input
              className="input"
              placeholder="例如：主力, Pro, 美西"
              value={tags}
              onChange={(e) => setTags(e.target.value)}
            />
          </div>
        </div>

        <div className="hairline-divider" />

        <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
          <span style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
            账号专属出口代理
          </span>

          <StudioSegmentBar
            value={mode}
            onChange={setMode}
            items={[
              { value: "followGlobal", label: "跟随全局" },
              { value: "mihomoNode", label: "Mihomo 节点" },
              { value: "custom", label: "自定义代理" },
              { value: "direct", label: "强制直连" },
            ]}
          />

          {mode === "mihomoNode" && (
            settings.mihomoSources.length === 0 ? (
              <div className="surface-well" style={{ padding: 12, fontSize: 12, color: "var(--amber)" }}>
                暂无代理订阅源，请先在顶部「代理」页中添加订阅。
              </div>
            ) : (
              <div className="surface-well" style={{ padding: 11, display: "flex", flexDirection: "column", gap: 8 }}>
                <StudioDropdown
                  value={sourceId}
                  variant="well"
                  align="left"
                  fullWidth
                  options={settings.mihomoSources.map((s) => ({
                    value: s.id,
                    label: `${s.name} (${s.nodes.filter((n) => !n.isGroup).length} 节点)`,
                  }))}
                  onChange={(id) => {
                    setSourceId(id);
                    const src = settings.mihomoSources.find((s) => s.id === id);
                    setNodeName(src?.nodes[0]?.name ?? "");
                  }}
                />
                <input
                  className="input"
                  placeholder="过滤节点或策略组名称..."
                  value={nodeSearch}
                  onChange={(e) => setNodeSearch(e.target.value)}
                />
                <div style={{ maxHeight: 150, overflowY: "auto", display: "flex", flexDirection: "column", gap: 2 }}>
                  {filteredNodes.map((n) => (
                    <button
                      key={n.name}
                      type="button"
                      className={`studio-dropdown-option ${nodeName === n.name ? "active" : ""}`}
                      onClick={() => setNodeName(n.name)}
                    >
                      <span style={{ overflow: "hidden", textOverflow: "ellipsis" }}>
                        [{n.isGroup ? "分组" : n.protocolType.toUpperCase()}] {n.name}
                        {n.delayMs && n.delayMs > 0 ? ` (${n.delayMs} ms)` : ""}
                      </span>
                      {nodeName === n.name && <Check size={12} style={{ flexShrink: 0 }} />}
                    </button>
                  ))}
                </div>
              </div>
            )
          )}

          {mode === "custom" && (
            <input
              className="input mono"
              placeholder="http://127.0.0.1:7897 或 socks5://127.0.0.1:7897"
              value={customUrl}
              onChange={(e) => setCustomUrl(e.target.value)}
            />
          )}
        </div>

        {error && <div style={{ fontSize: 12, color: "var(--coral)" }}>{error}</div>}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" onClick={handleSave}>
            <Check size={12.5} /> 保存修改
          </button>
        </div>
      </div>
    </div>
  );
};

/* 4. Batch Proxy Modal (1:1 macOS BatchProxySheet) */
export const BatchProxyModal: React.FC<{
  count: number;
  settings: AppSettings;
  onApply: (cfg: AccountProxyConfig) => void;
  onClose: () => void;
}> = ({ count, settings, onApply, onClose }) => {
  const [mode, setMode] = useState<"mihomoNode" | "followGlobal" | "custom" | "direct">(
    settings.mihomoSources.length > 0 ? "mihomoNode" : "followGlobal"
  );
  const [sourceId, setSourceId] = useState(settings.mihomoSources[0]?.id ?? "");
  const [nodeName, setNodeName] = useState(settings.mihomoSources[0]?.nodes[0]?.name ?? "");
  const [nodeSearch, setNodeSearch] = useState("");
  const [customUrl, setCustomUrl] = useState("");
  const [error, setError] = useState<string | null>(null);

  const selectedSource = settings.mihomoSources.find((s) => s.id === sourceId);
  const filteredNodes = useMemo(() => {
    if (!selectedSource) return [];
    const q = nodeSearch.trim().toLowerCase();
    return q
      ? selectedSource.nodes.filter((n) => n.name.toLowerCase().includes(q))
      : selectedSource.nodes;
  }, [selectedSource, nodeSearch]);

  const apply = () => {
    setError(null);
    if (mode === "mihomoNode" && (!sourceId || !nodeName)) {
      setError("请先选择订阅源与出口节点");
      return;
    }
    if (mode === "custom" && !customUrl.trim()) {
      setError("请输入统一代理地址，例如 http://127.0.0.1:7897");
      return;
    }
    onApply({
      mode,
      mihomoSourceId: mode === "mihomoNode" ? sourceId : null,
      mihomoNodeName: mode === "mihomoNode" ? nodeName : null,
      customUrl: mode === "custom" ? customUrl.trim() : null,
    });
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 510 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<Radio size={14} />}
          title="批量分配统一代理"
          subtitle="将所选账号统一指向同一个 Mihomo 订阅节点或直连出口"
          badgeText={`已选 ${count} 账号`}
          onClose={onClose}
        />

        <StudioSegmentBar
          value={mode}
          onChange={setMode}
          items={[
            { value: "followGlobal", label: "跟随全局" },
            { value: "mihomoNode", label: "Mihomo 节点" },
            { value: "custom", label: "自定义代理" },
            { value: "direct", label: "强制直连" },
          ]}
        />

        {mode === "followGlobal" && (
          <div className="surface-well" style={{ padding: 12, fontSize: 12, color: "var(--ink-secondary)" }}>
            所有选中账号将跟随「代理」中设置的全局默认出口。
          </div>
        )}

        {mode === "direct" && (
          <div className="surface-well" style={{ padding: 12, fontSize: 12, color: "var(--ink-secondary)" }}>
            所有选中账号在刷新配额、桌面端和 CLI 启动时均强制直连（注入 --no-proxy-server 与 NO_PROXY=*）。
          </div>
        )}

        {mode === "mihomoNode" && (
          settings.mihomoSources.length === 0 ? (
            <div className="surface-well" style={{ padding: 12, fontSize: 12, color: "var(--amber)" }}>
              尚未添加任何 Mihomo 订阅源，请先前往「代理」页添加。
            </div>
          ) : (
            <div className="surface-well" style={{ padding: 12, display: "flex", flexDirection: "column", gap: 8 }}>
              <StudioDropdown
                value={sourceId}
                variant="well"
                align="left"
                fullWidth
                options={settings.mihomoSources.map((s) => ({
                  value: s.id,
                  label: `${s.name} (${s.nodes.filter((n) => !n.isGroup).length} 节点)`,
                }))}
                onChange={(id) => {
                  setSourceId(id);
                  const src = settings.mihomoSources.find((s) => s.id === id);
                  setNodeName(src?.nodes[0]?.name ?? "");
                }}
              />
              <input
                className="input"
                placeholder="过滤节点或策略组名称..."
                value={nodeSearch}
                onChange={(e) => setNodeSearch(e.target.value)}
              />
              <div style={{ maxHeight: 155, overflowY: "auto", display: "flex", flexDirection: "column", gap: 2 }}>
                {filteredNodes.map((n) => (
                  <button
                    key={n.name}
                    type="button"
                    className={`studio-dropdown-option ${nodeName === n.name ? "active" : ""}`}
                    onClick={() => setNodeName(n.name)}
                  >
                    <span style={{ overflow: "hidden", textOverflow: "ellipsis" }}>
                      [{n.isGroup ? "分组" : n.protocolType.toUpperCase()}] {n.name}
                      {n.delayMs && n.delayMs > 0 ? ` (${n.delayMs} ms)` : ""}
                    </span>
                    {nodeName === n.name && <Check size={12} style={{ flexShrink: 0 }} />}
                  </button>
                ))}
              </div>
            </div>
          )
        )}

        {mode === "custom" && (
          <input
            className="input mono"
            placeholder="例如 http://127.0.0.1:7897 或 socks5://127.0.0.1:7897"
            value={customUrl}
            onChange={(e) => setCustomUrl(e.target.value)}
          />
        )}

        {error && <div style={{ fontSize: 12, color: "var(--coral)" }}>{error}</div>}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" onClick={apply}>
            <Check size={12.5} /> 应用到所选账号
          </button>
        </div>
      </div>
    </div>
  );
};

/* 5. Settings Modal (1:1 macOS SettingsSheet) */
export const SettingsModal: React.FC<{
  settings: AppSettings;
  appVersion: string;
  clientVersions: ClientVersionStatus;
  checkingClientVersions: boolean;
  onRefreshClientVersions: () => void;
  onLaunchCliUpdate: () => void;
  availableUpdate?: AppReleaseInfo | null;
  checkingUpdate: boolean;
  onLivePreviewAppearance: (patch: Partial<AppSettings>) => void;
  onDetectPaths: () => Promise<[string | null, string | null]>;
  onCheckUpdate: () => void;
  onOpenUpdateModal: () => void;
  onOpenReleases: () => void;
  onSave: (s: AppSettings) => void;
  onClose: () => void;
}> = ({
  settings,
  appVersion,
  clientVersions,
  checkingClientVersions,
  onRefreshClientVersions,
  onLaunchCliUpdate,
  availableUpdate,
  checkingUpdate,
  onLivePreviewAppearance,
  onDetectPaths,
  onCheckUpdate,
  onOpenUpdateModal,
  onOpenReleases,
  onSave,
  onClose,
}) => {
  const [draft, setDraft] = useState<AppSettings>({ ...settings });
  const [initialAppearance] = useState({
    backgroundImagePath: settings.backgroundImagePath,
    backgroundOpacity: settings.backgroundOpacity,
    cardOpacity: settings.cardOpacity,
  });

  const cancelAndClose = () => {
    onLivePreviewAppearance(initialAppearance);
    onClose();
  };

  const updateAppearance = (patch: Partial<AppSettings>) => {
    setDraft((prev) => ({ ...prev, ...patch }));
    onLivePreviewAppearance(patch);
  };

  const chooseWallpaper = async () => {
    try {
      const picked = await api.pickFile("选择背景壁纸图片", "图片文件", [
        "jpg",
        "jpeg",
        "png",
        "webp",
        "bmp",
      ]);
      if (picked) {
        updateAppearance({ backgroundImagePath: picked });
      }
    } catch {
      // ignore
    }
  };

  return (
    <div className="modal-backdrop" onClick={cancelAndClose}>
      <div
        className="modal-panel"
        style={{ width: 590, maxHeight: "90vh" }}
        onClick={(e) => e.stopPropagation()}
      >
        <StudioSheetHeader
          icon={<Settings size={14} />}
          title="应用设置"
          subtitle="客户端路径、外观壁纸、网络与后台常驻"
          onClose={cancelAndClose}
        />

        <div style={{ display: "flex", flexDirection: "column", gap: 13 }}>
          {/* Section 1: Launch Paths & Client Versions */}
          <div className="settings-card">
            <div style={{ fontSize: 11.5, fontWeight: 700, color: "var(--amber)" }}>
              客户端启动路径与版本状态（仅 Antigravity 与 CLI，不含 IDE）
            </div>

            <div style={{ display: "flex", alignItems: "center", gap: 8, flexWrap: "wrap" }}>
              <span
                className={`badge mono ${clientVersions.desktopInstalled ? "badge-mint" : "badge-coral"}`}
                style={{ padding: "3px 9px", fontSize: 11 }}
              >
                桌面版{" "}
                {clientVersions.desktopVersion
                  ? `v${clientVersions.desktopVersion}`
                  : clientVersions.desktopInstalled
                  ? "已安装"
                  : "未安装"}
              </span>
              <span
                className={`badge mono ${
                  !clientVersions.cliNeedsUpgrade
                    ? "badge-mint"
                    : clientVersions.cliInstalled
                    ? "badge-amber"
                    : "badge-coral"
                }`}
                style={{ padding: "3px 9px", fontSize: 11 }}
              >
                agy CLI{" "}
                {clientVersions.cliVersion
                  ? `v${clientVersions.cliVersion}`
                  : clientVersions.cliInstalled
                  ? "已安装"
                  : "未安装"}
              </span>
              <div style={{ flex: 1 }} />
              <button
                className="btn btn-secondary compact"
                disabled={checkingClientVersions}
                onClick={onRefreshClientVersions}
              >
                <RefreshCw size={11.5} className={checkingClientVersions ? "spin" : ""} />
                {checkingClientVersions ? "检测中..." : "检测版本"}
              </button>
            </div>

            {clientVersions.cliNeedsUpgrade && (
              <div
                style={{
                  display: "flex",
                  alignItems: "center",
                  gap: 10,
                  padding: "9px 11px",
                  borderRadius: 8,
                  background: "rgba(250, 168, 37, 0.12)",
                  border: "1px solid rgba(250, 168, 37, 0.38)",
                }}
              >
                <AlertTriangle size={14} color="#faa825" style={{ flexShrink: 0 }} />
                <div style={{ flex: 1 }}>
                  <div style={{ fontSize: 12, fontWeight: 700, color: "var(--amber)" }}>
                    {clientVersions.cliInstalled
                      ? "agy CLI 版本过低，可能无法使用最新统一授权"
                      : "尚未检测到 agy CLI"}
                  </div>
                  <div style={{ fontSize: 11, color: "var(--ink-secondary)", marginTop: 1 }}>
                    推荐使用 agy ≥ v1.5.28 以支持官方统一 OAuth 与多账号独立多开。
                  </div>
                </div>
                <button className="btn btn-primary compact" onClick={onLaunchCliUpdate}>
                  {clientVersions.cliInstalled ? "一键升级 agy" : "一键安装 agy"}
                </button>
              </div>
            )}

            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>Antigravity 路径</span>
              <div style={{ display: "flex", gap: 7 }}>
                <input
                  className="input mono"
                  placeholder="Antigravity.exe 路径"
                  value={draft.desktopLaunchPath}
                  onChange={(e) => setDraft({ ...draft, desktopLaunchPath: e.target.value })}
                />
                <button
                  className="btn btn-secondary compact"
                  onClick={async () => {
                    const p = await api.pickFile("选择 Antigravity.exe", "可执行文件", ["exe"]);
                    if (p) setDraft((prev) => ({ ...prev, desktopLaunchPath: p }));
                  }}
                >
                  选择
                </button>
                <button
                  className="btn btn-secondary compact"
                  onClick={async () => {
                    const [d] = await onDetectPaths();
                    if (d) setDraft((prev) => ({ ...prev, desktopLaunchPath: d }));
                  }}
                >
                  检测
                </button>
              </div>
            </div>

            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>agy CLI 路径</span>
              <div style={{ display: "flex", gap: 7 }}>
                <input
                  className="input mono"
                  placeholder="agy.exe 路径"
                  value={draft.cliLaunchPath}
                  onChange={(e) => setDraft({ ...draft, cliLaunchPath: e.target.value })}
                />
                <button
                  className="btn btn-secondary compact"
                  onClick={async () => {
                    const p = await api.pickFile("选择 agy CLI", "可执行文件", ["exe", "cmd", "bat"]);
                    if (p) setDraft((prev) => ({ ...prev, cliLaunchPath: p }));
                  }}
                >
                  选择
                </button>
                <button
                  className="btn btn-secondary compact"
                  onClick={async () => {
                    const [, c] = await onDetectPaths();
                    if (c) setDraft((prev) => ({ ...prev, cliLaunchPath: c }));
                  }}
                >
                  检测
                </button>
              </div>
            </div>

            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>CLI 默认目录</span>
              <div style={{ display: "flex", gap: 7 }}>
                <input
                  className="input mono"
                  placeholder="留空默认用户主目录"
                  value={draft.cliWorkingDirectory}
                  onChange={(e) => setDraft({ ...draft, cliWorkingDirectory: e.target.value })}
                />
                <button
                  className="btn btn-secondary compact"
                  onClick={async () => {
                    const dir = await api.pickFolder("选择 CLI 默认工作目录");
                    if (dir) setDraft((prev) => ({ ...prev, cliWorkingDirectory: dir }));
                  }}
                >
                  目录
                </button>
              </div>
            </div>

            <div className="grid-2" style={{ gap: 10 }}>
              <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>默认切号客户端</span>
                <StudioDropdown
                  value={draft.defaultClient}
                  variant="well"
                  align="left"
                  fullWidth
                  options={[
                    { value: "desktop", label: "Antigravity 桌面端" },
                    { value: "cli", label: "Antigravity CLI (agy)" },
                  ]}
                  onChange={(v) => setDraft({ ...draft, defaultClient: v })}
                />
              </div>
              <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>CLI 默认启动终端</span>
                <StudioDropdown
                  value={draft.defaultTerminal}
                  variant="well"
                  align="left"
                  fullWidth
                  options={[
                    { value: "wt", label: "Windows Terminal (推荐)" },
                    { value: "powershell", label: "PowerShell" },
                    { value: "cmd", label: "命令提示符 (CMD)" },
                  ]}
                  onChange={(v) => setDraft({ ...draft, defaultTerminal: v })}
                />
              </div>
            </div>
          </div>

          {/* Section 2: Appearance & Wallpaper */}
          <div className="settings-card">
            <div style={{ fontSize: 11.5, fontWeight: 700, color: "var(--amber)" }}>
              外观壁纸与透明度（静态零模糊渲染，丝滑不卡顿）
            </div>

            <div style={{ display: "flex", gap: 7 }}>
              <input
                className="input mono"
                placeholder={
                  draft.backgroundImagePath === "none"
                    ? "纯色暗黑背景（无壁纸）"
                    : "留空使用内置默认壁纸"
                }
                value={draft.backgroundImagePath === "none" ? "" : draft.backgroundImagePath}
                onChange={(e) => updateAppearance({ backgroundImagePath: e.target.value })}
              />
              <button className="btn btn-secondary compact" onClick={chooseWallpaper}>
                选择图片
              </button>
              {draft.backgroundImagePath !== "" && (
                <button
                  className="btn btn-secondary compact"
                  onClick={() => updateAppearance({ backgroundImagePath: "" })}
                >
                  默认壁纸
                </button>
              )}
              {draft.backgroundImagePath !== "none" && (
                <button
                  className="btn btn-secondary compact"
                  onClick={() => updateAppearance({ backgroundImagePath: "none" })}
                >
                  纯黑
                </button>
              )}
            </div>

            {draft.backgroundImagePath !== "none" && (
              <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
                <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11.5 }}>
                  <span style={{ color: "var(--ink-secondary)" }}>背景壁纸不透明度</span>
                  <span className="mono" style={{ color: "var(--amber)", fontWeight: 600 }}>
                    {Math.round(draft.backgroundOpacity * 100)}%
                  </span>
                </div>
                <input
                  type="range"
                  className="studio-slider"
                  min={0.05}
                  max={1}
                  step={0.01}
                  value={draft.backgroundOpacity}
                  onChange={(e) => updateAppearance({ backgroundOpacity: Number(e.target.value) })}
                />
              </div>
            )}

            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11.5 }}>
                <span style={{ color: "var(--ink-secondary)" }}>卡片与顶栏不透明度</span>
                <span className="mono" style={{ color: "var(--mint)", fontWeight: 600 }}>
                  {Math.round(draft.cardOpacity * 100)}%
                </span>
              </div>
              <input
                type="range"
                className="studio-slider mint"
                min={0.25}
                max={1}
                step={0.01}
                value={draft.cardOpacity}
                onChange={(e) => updateAppearance({ cardOpacity: Number(e.target.value) })}
              />
            </div>

            <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
              也可随时点击主窗口右上角「外观滑块」图标实时微调或切换「通透 / 均衡 / 深邃」预设。
            </div>
          </div>

          {/* Section 3: Persistence & Alerts */}
          <div className="settings-card">
            <div style={{ fontSize: 11.5, fontWeight: 700, color: "var(--amber)" }}>
              常驻后台、防误退与配额通知
            </div>

            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
              <div>
                <div style={{ fontSize: 12, fontWeight: 600 }}>开机自动启动</div>
                <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                  写入 Windows 当前用户启动项（HKCU Run）
                </div>
              </div>
              <StudioSwitch
                checked={draft.launchAtLogin}
                onChange={(v) => setDraft({ ...draft, launchAtLogin: v })}
              />
            </div>

            <div className="hairline-divider" />

            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
              <div>
                <div style={{ fontSize: 12, fontWeight: 600 }}>启动时静默收起到系统托盘</div>
                <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                  开机自启后后台自动就绪，不弹主窗口打扰
                </div>
              </div>
              <StudioSwitch
                checked={draft.silentStartInMenuBar}
                onChange={(v) => setDraft({ ...draft, silentStartInMenuBar: v })}
              />
            </div>

            <div className="hairline-divider" />

            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
              <div>
                <div style={{ fontSize: 12, fontWeight: 600 }}>代理活跃时关闭收起到托盘（防误退断网）</div>
                <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                  Antigravity 正在使用本地代理时，关闭窗口自动隐藏到托盘托管隧道
                </div>
              </div>
              <StudioSwitch
                checked={draft.confirmQuitWhenProxyActive}
                onChange={(v) => setDraft({ ...draft, confirmQuitWhenProxyActive: v })}
              />
            </div>

            <div className="hairline-divider" />

            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 10 }}>
              <div style={{ flex: 1 }}>
                <div style={{ fontSize: 12, fontWeight: 600 }}>低配额预警与重置满血提醒</div>
                <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                  配额低于设定阈值时高亮推荐满血备选账号
                </div>
              </div>
              {draft.lowQuotaNotificationEnabled && (
                <StudioDropdown
                  value={String(draft.lowQuotaThresholdPercent)}
                  variant="well"
                  options={[
                    { value: "5", label: "≤ 5%" },
                    { value: "10", label: "≤ 10%" },
                    { value: "20", label: "≤ 20%" },
                  ]}
                  onChange={(v) => setDraft({ ...draft, lowQuotaThresholdPercent: Number(v) })}
                />
              )}
              <StudioSwitch
                checked={draft.lowQuotaNotificationEnabled}
                onChange={(v) => setDraft({ ...draft, lowQuotaNotificationEnabled: v })}
              />
            </div>
          </div>

          {/* Section 4: Network & Auto Refresh */}
          <div className="settings-card">
            <div style={{ fontSize: 11.5, fontWeight: 700, color: "var(--amber)" }}>
              网络与自动刷新
            </div>

            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 10 }}>
              <div>
                <div style={{ fontSize: 12, fontWeight: 600 }}>启用全局代理</div>
                <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                  关闭后，启动 Antigravity / agy CLI 与刷新额度均不走代理
                </div>
              </div>
              <StudioSwitch
                checked={draft.proxyEnabled}
                onChange={(v) => setDraft({ ...draft, proxyEnabled: v })}
              />
            </div>

            <div className="hairline-divider" />

            <div style={{ display: "flex", flexDirection: "column", gap: 4 }}>
              <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>备用全局代理 URL</span>
              <input
                className="input mono"
                placeholder="未选 Mihomo 全局节点时生效，如 http://127.0.0.1:7897"
                value={draft.globalProxyUrl}
                onChange={(e) => setDraft({ ...draft, globalProxyUrl: e.target.value })}
              />
            </div>

            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
              <div>
                <div style={{ fontSize: 12, fontWeight: 600 }}>后台静默自动刷新额度</div>
                <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                  推荐每 15 分钟自动刷新，兼顾及时预警与避免频繁请求
                </div>
              </div>
              <StudioDropdown
                value={String(draft.autoRefreshMinutes)}
                variant="well"
                minWidth={150}
                options={[
                  { value: "0", label: "关闭" },
                  { value: "5", label: "每 5 分钟" },
                  { value: "10", label: "每 10 分钟" },
                  { value: "15", label: "每 15 分钟（推荐）" },
                  { value: "30", label: "每 30 分钟" },
                  { value: "60", label: "每 60 分钟" },
                ]}
                onChange={(v) => setDraft({ ...draft, autoRefreshMinutes: Number(v) })}
              />
            </div>
          </div>

          {/* Section 5: Software Version & Update */}
          <div className="settings-card">
            <div style={{ fontSize: 11.5, fontWeight: 700, color: "var(--amber)" }}>
              软件版本与在线更新
            </div>
            <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
              <div>
                <div style={{ display: "flex", alignItems: "center", gap: 7 }}>
                  <span style={{ fontWeight: 700, fontSize: 13 }}>哈基米账号管理助手</span>
                  <span className="badge badge-muted mono">v{appVersion}</span>
                </div>
                <div
                  style={{
                    fontSize: 11.5,
                    color: availableUpdate ? "var(--mint)" : "var(--ink-secondary)",
                    marginTop: 3,
                  }}
                >
                  {availableUpdate
                    ? `发现新版本 ${availableUpdate.tagName}，支持应用内校验并一键安装`
                    : "自动经由本地代理检测 GitHub Releases Windows 新版本"}
                </div>
              </div>

              <div style={{ display: "flex", alignItems: "center", gap: 7, flexShrink: 0 }}>
                <button
                  className="btn-icon"
                  title="打开 GitHub Releases 页面"
                  onClick={onOpenReleases}
                >
                  <ExternalLink size={13} />
                </button>
                {availableUpdate ? (
                  <button
                    className="btn btn-primary compact"
                    onClick={() => {
                      onClose();
                      onOpenUpdateModal();
                    }}
                  >
                    <Download size={12} /> 升级 v{availableUpdate.version}
                  </button>
                ) : (
                  <button
                    className="btn btn-secondary compact"
                    disabled={checkingUpdate}
                    onClick={onCheckUpdate}
                  >
                    <RefreshCw size={12} className={checkingUpdate ? "spin" : ""} />
                    {checkingUpdate ? "检查中..." : "检查更新"}
                  </button>
                )}
              </div>
            </div>
          </div>
        </div>

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={cancelAndClose}>
            取消
          </button>
          <button className="btn btn-primary" onClick={() => onSave(draft)}>
            <Check size={12.5} /> 保存设置
          </button>
        </div>
      </div>
    </div>
  );
};

/* 6. Update Modal (1:1 macOS UpdateSheet with Skip Version) */
export const UpdateModal: React.FC<{
  currentVersion: string;
  release: AppReleaseInfo;
  installing: boolean;
  onInstall: () => void;
  onSkipVersion: () => void;
  onOpenGitHub: () => void;
  onClose: () => void;
}> = ({
  currentVersion,
  release,
  installing,
  onInstall,
  onSkipVersion,
  onOpenGitHub,
  onClose,
}) => {
  const sizeMB =
    release.installerSize > 0 ? `${(release.installerSize / (1024 * 1024)).toFixed(1)} MB` : "--";

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 540 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<Download size={14} />}
          title="发现新版本"
          subtitle={release.title || "哈基米账号管理助手 Windows 更新"}
          badgeText={release.tagName}
          onClose={onClose}
        />

        <div
          className="surface-well"
          style={{ padding: 12, display: "flex", justifyContent: "space-between", alignItems: "center" }}
        >
          <div>
            <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>版本升级</div>
            <div className="mono" style={{ fontSize: 15, fontWeight: 700, marginTop: 2 }}>
              v{currentVersion} → <span style={{ color: "var(--mint)" }}>{release.tagName}</span>
            </div>
          </div>
          <div style={{ textAlign: "right" }}>
            <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>安装包大小</div>
            <div className="mono" style={{ fontSize: 14, fontWeight: 700, marginTop: 2 }}>
              {sizeMB}
            </div>
          </div>
        </div>

        <div
          className="surface-well"
          style={{
            padding: 12,
            maxHeight: 220,
            overflowY: "auto",
            whiteSpace: "pre-wrap",
            fontSize: 12.5,
            lineHeight: 1.65,
            color: "var(--ink-secondary)",
            userSelect: "text",
          }}
        >
          {release.notes || "此版本包含功能优化与问题修复。"}
        </div>

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", gap: 8 }}>
          <div style={{ display: "flex", gap: 8 }}>
            <button className="btn btn-secondary compact" onClick={onOpenGitHub}>
              <ExternalLink size={12} /> GitHub 详情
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
              onClick={onSkipVersion}
            >
              跳过此版本
            </button>
          </div>

          <div style={{ display: "flex", gap: 8 }}>
            <button className="btn btn-secondary" onClick={onClose}>
              稍后提醒
            </button>
            <button className="btn btn-primary" disabled={installing} onClick={onInstall}>
              <Download size={12.5} />
              {installing ? "下载校验中..." : "立即更新"}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
};
