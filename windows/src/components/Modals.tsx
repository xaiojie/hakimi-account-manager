import React, { useState } from "react";
import { Download, ExternalLink, KeyRound, Play, RefreshCw, Settings, Terminal, X } from "lucide-react";
import type {
  AccountProxyConfig,
  AntigravityAccount,
  AppReleaseInfo,
  AppSettings,
  OAuthSessionInfo,
} from "../types";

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
  return (
    <div className="modal-backdrop">
      <div className="modal-panel">
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div style={{ display: "flex", alignItems: "center", gap: 8, fontWeight: 800, fontSize: 15 }}>
            <KeyRound size={17} color="#ff6f30" />
            {targetEmail ? `重新授权：${targetEmail}` : "通过 Google OAuth 添加账号"}
          </div>
          <button className="btn-icon" onClick={onClose}>
            <X size={14} />
          </button>
        </div>

        <p style={{ color: "var(--ink-secondary)", fontSize: 12.5, lineHeight: 1.6 }}>
          已启动本地回环回调服务并自动打开系统浏览器，请完成 Google 登录并授权；若浏览器未能自动回调，可将地址栏完整 URL 粘贴到下方手动完成。
        </p>

        {session && (
          <div style={{ display: "flex", gap: 8 }}>
            <button className="btn btn-primary" onClick={() => onOpenBrowser(session.authUrl)}>
              <ExternalLink size={12} /> 重新打开授权页面
            </button>
            <button
              className="btn btn-secondary"
              onClick={() => navigator.clipboard.writeText(session.authUrl)}
            >
              复制授权链接
            </button>
          </div>
        )}

        <div>
          <div style={{ fontSize: 11.5, color: "var(--ink-muted)", marginBottom: 5 }}>
            手动粘贴回调链接（选填）
          </div>
          <div style={{ display: "flex", gap: 8 }}>
            <input
              className="input mono"
              placeholder="http://localhost:xxxxx/oauth-callback?code=..."
              value={manual}
              onChange={(e) => setManual(e.target.value)}
            />
            <button
              className="btn btn-mint"
              disabled={!manual.trim() || busy}
              onClick={() => onCompleteManual(manual)}
            >
              提交
            </button>
          </div>
        </div>

        {error && (
          <div style={{ color: "var(--coral)", fontSize: 12, background: "rgba(245,80,91,0.12)", padding: "8px 10px", borderRadius: 8 }}>
            {error}
          </div>
        )}

        <div style={{ display: "flex", justifyContent: "flex-end" }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
        </div>
      </div>
    </div>
  );
};

export const SwitchLaunchModal: React.FC<{
  account: AntigravityAccount;
  defaultClient: string;
  busy: boolean;
  onConfirm: (client: "desktop" | "cli", launch: boolean) => void;
  onClose: () => void;
}> = ({ account, defaultClient, busy, onConfirm, onClose }) => {
  const [client, setClient] = useState<"desktop" | "cli">(
    defaultClient === "cli" ? "cli" : "desktop"
  );
  const [launchAfter, setLaunchAfter] = useState(true);

  return (
    <div className="modal-backdrop">
      <div className="modal-panel" style={{ width: 460 }}>
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div style={{ fontWeight: 800, fontSize: 15 }}>切换并启动账号</div>
          <button className="btn-icon" onClick={onClose}>
            <X size={14} />
          </button>
        </div>

        <div className="card-elevated" style={{ padding: 12 }}>
          <div style={{ fontWeight: 700 }}>{account.email}</div>
          {account.notes && (
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2 }}>
              备注：{account.notes}
            </div>
          )}
        </div>

        <div className="grid-2">
          <button
            className={`btn ${client === "desktop" ? "btn-primary" : "btn-secondary"}`}
            style={{ padding: "10px 12px" }}
            onClick={() => setClient("desktop")}
          >
            <Play size={13} /> Antigravity Desktop
          </button>
          <button
            className={`btn ${client === "cli" ? "btn-primary" : "btn-secondary"}`}
            style={{ padding: "10px 12px" }}
            onClick={() => setClient("cli")}
          >
            <Terminal size={13} /> agy CLI 终端
          </button>
        </div>

        <label style={{ display: "flex", alignItems: "center", gap: 8, fontSize: 12.5, cursor: "pointer" }}>
          <input
            type="checkbox"
            checked={launchAfter}
            onChange={(e) => setLaunchAfter(e.target.checked)}
          />
          写入 Windows 凭据后自动重启 / 拉起并注入账号专属代理
        </label>

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button
            className="btn btn-primary"
            disabled={busy}
            onClick={() => onConfirm(client, launchAfter)}
          >
            {busy ? "切换中..." : launchAfter ? "立即切换并启动" : "仅写入凭据"}
          </button>
        </div>
      </div>
    </div>
  );
};

export const EditAccountModal: React.FC<{
  account: AntigravityAccount;
  settings: AppSettings;
  onSave: (updated: AntigravityAccount) => void;
  onClose: () => void;
}> = ({ account, settings, onSave, onClose }) => {
  const [notes, setNotes] = useState(account.notes ?? "");
  const [tags, setTags] = useState(account.tags.join(", "));
  const [mode, setMode] = useState(account.proxyConfig.mode || "followGlobal");
  const [sourceId, setSourceId] = useState(
    account.proxyConfig.mihomoSourceId ?? settings.mihomoSources[0]?.id ?? ""
  );
  const [nodeName, setNodeName] = useState(account.proxyConfig.mihomoNodeName ?? "");
  const [customUrl, setCustomUrl] = useState(account.proxyConfig.customUrl ?? "");

  const selectedSource = settings.mihomoSources.find((s) => s.id === sourceId);
  const leafNodes = selectedSource ? selectedSource.nodes.filter((n) => !n.isGroup) : [];

  const handleSave = () => {
    const proxyConfig: AccountProxyConfig = {
      mode,
      customUrl: mode === "custom" ? customUrl.trim() : null,
      mihomoSourceId: mode === "mihomoNode" ? sourceId || null : null,
      mihomoNodeName: mode === "mihomoNode" ? nodeName || leafNodes[0]?.name || null : null,
      presetId: null,
    };
    onSave({
      ...account,
      notes: notes.trim() || null,
      tags: tags
        .split(",")
        .map((t) => t.trim())
        .filter(Boolean),
      proxyConfig,
    });
  };

  return (
    <div className="modal-backdrop">
      <div className="modal-panel">
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div style={{ fontWeight: 800, fontSize: 15 }}>编辑账号与专属代理</div>
          <button className="btn-icon" onClick={onClose}>
            <X size={14} />
          </button>
        </div>

        <div style={{ fontSize: 12, color: "var(--ink-secondary)" }}>{account.email}</div>

        <div className="grid-2">
          <div>
            <div style={{ fontSize: 11.5, color: "var(--ink-muted)", marginBottom: 4 }}>备注名</div>
            <input className="input" value={notes} onChange={(e) => setNotes(e.target.value)} placeholder="如：大号 / 美西主力" />
          </div>
          <div>
            <div style={{ fontSize: 11.5, color: "var(--ink-muted)", marginBottom: 4 }}>标签（逗号分隔）</div>
            <input className="input" value={tags} onChange={(e) => setTags(e.target.value)} placeholder="PRO, 主力" />
          </div>
        </div>

        <div>
          <div style={{ fontSize: 11.5, color: "var(--ink-muted)", marginBottom: 4 }}>出口代理模式</div>
          <select className="select" value={mode} onChange={(e) => setMode(e.target.value)}>
            <option value="followGlobal">跟随全局默认代理</option>
            <option value="mihomoNode">绑定指定 Mihomo 节点</option>
            <option value="custom">自定义代理 URL</option>
            <option value="direct">强制直连</option>
          </select>
        </div>

        {mode === "mihomoNode" && (
          <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            <select
              className="select"
              value={sourceId}
              onChange={(e) => {
                setSourceId(e.target.value);
                const src = settings.mihomoSources.find((s) => s.id === e.target.value);
                setNodeName(src?.nodes.find((n) => !n.isGroup)?.name ?? "");
              }}
            >
              {settings.mihomoSources.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name} ({s.nodes.filter((n) => !n.isGroup).length} 节点)
                </option>
              ))}
            </select>
            <select className="select" value={nodeName} onChange={(e) => setNodeName(e.target.value)}>
              {leafNodes.map((n) => (
                <option key={n.name} value={n.name}>
                  [{n.protocolType.toUpperCase()}] {n.name}
                  {n.delayMs && n.delayMs > 0 ? ` (${n.delayMs}ms)` : ""}
                </option>
              ))}
            </select>
          </div>
        )}

        {mode === "custom" && (
          <input
            className="input mono"
            placeholder="http://127.0.0.1:7897 或 socks5://127.0.0.1:7897"
            value={customUrl}
            onChange={(e) => setCustomUrl(e.target.value)}
          />
        )}

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" onClick={handleSave}>
            保存
          </button>
        </div>
      </div>
    </div>
  );
};

export const BatchProxyModal: React.FC<{
  count: number;
  settings: AppSettings;
  onApply: (cfg: AccountProxyConfig) => void;
  onClose: () => void;
}> = ({ count, settings, onApply, onClose }) => {
  const [mode, setMode] = useState("mihomoNode");
  const [sourceId, setSourceId] = useState(settings.mihomoSources[0]?.id ?? "");
  const [nodeName, setNodeName] = useState(
    settings.mihomoSources[0]?.nodes.find((n) => !n.isGroup)?.name ?? ""
  );
  const [customUrl, setCustomUrl] = useState("");

  const selectedSource = settings.mihomoSources.find((s) => s.id === sourceId);
  const leafNodes = selectedSource ? selectedSource.nodes.filter((n) => !n.isGroup) : [];

  return (
    <div className="modal-backdrop">
      <div className="modal-panel" style={{ width: 480 }}>
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div style={{ fontWeight: 800, fontSize: 15 }}>批量分配代理（已选 {count} 个账号）</div>
          <button className="btn-icon" onClick={onClose}>
            <X size={14} />
          </button>
        </div>

        <select className="select" value={mode} onChange={(e) => setMode(e.target.value)}>
          <option value="mihomoNode">绑定指定 Mihomo 节点</option>
          <option value="followGlobal">跟随全局默认代理</option>
          <option value="custom">自定义代理 URL</option>
          <option value="direct">强制直连</option>
        </select>

        {mode === "mihomoNode" && (
          <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            <select
              className="select"
              value={sourceId}
              onChange={(e) => {
                setSourceId(e.target.value);
                const src = settings.mihomoSources.find((s) => s.id === e.target.value);
                setNodeName(src?.nodes.find((n) => !n.isGroup)?.name ?? "");
              }}
            >
              {settings.mihomoSources.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
            <select className="select" value={nodeName} onChange={(e) => setNodeName(e.target.value)}>
              {leafNodes.map((n) => (
                <option key={n.name} value={n.name}>
                  {n.name}
                </option>
              ))}
            </select>
          </div>
        )}

        {mode === "custom" && (
          <input
            className="input mono"
            placeholder="http://127.0.0.1:7897"
            value={customUrl}
            onChange={(e) => setCustomUrl(e.target.value)}
          />
        )}

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button
            className="btn btn-primary"
            onClick={() =>
              onApply({
                mode,
                mihomoSourceId: mode === "mihomoNode" ? sourceId : null,
                mihomoNodeName: mode === "mihomoNode" ? nodeName : null,
                customUrl: mode === "custom" ? customUrl.trim() : null,
              })
            }
          >
            应用到 {count} 个账号
          </button>
        </div>
      </div>
    </div>
  );
};

export const SettingsModal: React.FC<{
  settings: AppSettings;
  appVersion: string;
  checkingUpdate: boolean;
  onDetectPaths: () => Promise<[string | null, string | null]>;
  onCheckUpdate: () => void;
  onSave: (s: AppSettings) => void;
  onClose: () => void;
}> = ({ settings, appVersion, checkingUpdate, onDetectPaths, onCheckUpdate, onSave, onClose }) => {
  const [draft, setDraft] = useState<AppSettings>({ ...settings });

  return (
    <div className="modal-backdrop">
      <div className="modal-panel" style={{ width: 580 }}>
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div style={{ display: "flex", alignItems: "center", gap: 8, fontWeight: 800, fontSize: 15 }}>
            <Settings size={16} color="#ff6f30" /> 应用设置 (Windows)
          </div>
          <button className="btn-icon" onClick={onClose}>
            <X size={14} />
          </button>
        </div>

        <div className="card-elevated" style={{ padding: 12, display: "flex", flexDirection: "column", gap: 9 }}>
          <div style={{ fontSize: 11.5, fontWeight: 700, color: "var(--amber)" }}>
            客户端路径（仅 Antigravity Desktop 与 agy CLI，不含 IDE）
          </div>
          <div style={{ display: "flex", gap: 8 }}>
            <input
              className="input mono"
              placeholder="Antigravity.exe 路径"
              value={draft.desktopLaunchPath}
              onChange={(e) => setDraft({ ...draft, desktopLaunchPath: e.target.value })}
            />
            <button
              className="btn btn-secondary"
              onClick={async () => {
                const [d, c] = await onDetectPaths();
                setDraft((prev) => ({
                  ...prev,
                  desktopLaunchPath: d ?? prev.desktopLaunchPath,
                  cliLaunchPath: c ?? prev.cliLaunchPath,
                }));
              }}
            >
              自动检测
            </button>
          </div>
          <input
            className="input mono"
            placeholder="agy.exe 路径"
            value={draft.cliLaunchPath}
            onChange={(e) => setDraft({ ...draft, cliLaunchPath: e.target.value })}
          />
          <div className="grid-2">
            <select
              className="select"
              value={draft.defaultTerminal}
              onChange={(e) => setDraft({ ...draft, defaultTerminal: e.target.value })}
            >
              <option value="wt">Windows Terminal (推荐)</option>
              <option value="powershell">PowerShell</option>
              <option value="cmd">命令提示符 (CMD)</option>
            </select>
            <input
              className="input mono"
              placeholder="备用全局代理（选填，如 http://127.0.0.1:7897）"
              value={draft.globalProxyUrl}
              onChange={(e) => setDraft({ ...draft, globalProxyUrl: e.target.value })}
            />
          </div>
        </div>

        <div className="card-elevated" style={{ padding: 12, display: "flex", flexDirection: "column", gap: 8 }}>
          <div style={{ fontSize: 11.5, fontWeight: 700, color: "var(--amber)" }}>
            后台常驻、开机自启与自动刷新
          </div>
          <label style={{ display: "flex", justifyContent: "space-between", alignItems: "center", fontSize: 12.5 }}>
            <span>Windows 开机自动启动</span>
            <input
              type="checkbox"
              checked={draft.launchAtLogin}
              onChange={(e) => setDraft({ ...draft, launchAtLogin: e.target.checked })}
            />
          </label>
          <label style={{ display: "flex", justifyContent: "space-between", alignItems: "center", fontSize: 12.5 }}>
            <span>启动时静默收起到系统托盘</span>
            <input
              type="checkbox"
              checked={draft.silentStartInMenuBar}
              onChange={(e) => setDraft({ ...draft, silentStartInMenuBar: e.target.checked })}
            />
          </label>
          <label style={{ display: "flex", justifyContent: "space-between", alignItems: "center", fontSize: 12.5 }}>
            <span>代理活跃时点击关闭自动收起到托盘（防断网）</span>
            <input
              type="checkbox"
              checked={draft.confirmQuitWhenProxyActive}
              onChange={(e) =>
                setDraft({ ...draft, confirmQuitWhenProxyActive: e.target.checked })
              }
            />
          </label>
          <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center", fontSize: 12.5 }}>
            <span>后台静默自动刷新额度</span>
            <select
              className="select"
              style={{ width: 160 }}
              value={draft.autoRefreshMinutes}
              onChange={(e) => setDraft({ ...draft, autoRefreshMinutes: Number(e.target.value) })}
            >
              <option value={0}>关闭</option>
              <option value={5}>每 5 分钟</option>
              <option value={10}>每 10 分钟</option>
              <option value={15}>每 15 分钟（推荐）</option>
              <option value={30}>每 30 分钟</option>
              <option value={60}>每 60 分钟</option>
            </select>
          </div>
        </div>

        <div className="card-elevated" style={{ padding: 12, display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div>
            <div style={{ fontWeight: 700 }}>
              哈基米账号管理助手 <span className="badge badge-sky mono">v{appVersion}</span>
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2 }}>
              支持经由本地代理检查 GitHub Releases Windows 新版本并一键安装
            </div>
          </div>
          <button className="btn btn-secondary" disabled={checkingUpdate} onClick={onCheckUpdate}>
            <RefreshCw size={12} className={checkingUpdate ? "spin" : ""} />
            {checkingUpdate ? "检查中..." : "检查更新"}
          </button>
        </div>

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" onClick={() => onSave(draft)}>
            保存设置
          </button>
        </div>
      </div>
    </div>
  );
};

export const UpdateModal: React.FC<{
  currentVersion: string;
  release: AppReleaseInfo;
  installing: boolean;
  onInstall: () => void;
  onOpenGitHub: () => void;
  onClose: () => void;
}> = ({ currentVersion, release, installing, onInstall, onOpenGitHub, onClose }) => {
  const sizeMB =
    release.installerSize > 0 ? `${(release.installerSize / (1024 * 1024)).toFixed(1)} MB` : "--";
  return (
    <div className="modal-backdrop">
      <div className="modal-panel">
        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <div style={{ fontWeight: 800, fontSize: 16 }}>
            发现新版本 <span className="badge badge-mint mono">{release.tagName}</span>
          </div>
          <button className="btn-icon" onClick={onClose}>
            <X size={14} />
          </button>
        </div>

        <div className="card-elevated" style={{ padding: 12, display: "flex", justifyContent: "space-between" }}>
          <div>
            <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>版本升级</div>
            <div className="mono" style={{ fontSize: 15, fontWeight: 800, marginTop: 2 }}>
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
          className="card-elevated"
          style={{
            padding: 12,
            maxHeight: 220,
            overflowY: "auto",
            whiteSpace: "pre-wrap",
            fontSize: 12.5,
            lineHeight: 1.6,
            color: "var(--ink-secondary)",
          }}
        >
          {release.notes || "此版本包含功能优化与问题修复。"}
        </div>

        <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
          <button className="btn btn-secondary" onClick={onOpenGitHub}>
            <ExternalLink size={12} /> GitHub 详情
          </button>
          <div style={{ display: "flex", gap: 8 }}>
            <button className="btn btn-secondary" onClick={onClose}>
              稍后提醒
            </button>
            <button className="btn btn-primary" disabled={installing} onClick={onInstall}>
              <Download size={13} />
              {installing ? "下载校验中..." : "下载并启动安装程序"}
            </button>
          </div>
        </div>
      </div>
    </div>
  );
};
