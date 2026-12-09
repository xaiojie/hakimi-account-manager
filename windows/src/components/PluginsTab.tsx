import React, { useEffect, useRef, useState } from "react";
import {
  ArrowDownCircle,
  CheckCircle2,
  ExternalLink,
  Folder,
  FolderOpen,
  Globe,
  Plus,
  Puzzle,
  RefreshCw,
  ShieldCheck,
  Sparkles,
  Terminal,
  Trash2,
  Wrench,
  Zap,
} from "lucide-react";
import { api } from "../api";
import type { InstalledPlugin } from "../types";
import {
  avatarColorFor,
  StudioSegmentBar,
  StudioSheetHeader,
  StudioSwitch,
} from "./StudioUI";

interface Props {
  plugins: InstalledPlugin[];
  nodeVersion?: string | null;
  busyPlugin: string | null;
  pluginLogs: string[];
  pluginLogTitle: string;
  showLogConsole: boolean;
  showInstallModal: boolean;
  onSetShowLogConsole: (show: boolean) => void;
  onSetShowInstallModal: (show: boolean) => void;
  onRefreshPlugins: () => void;
  onToggle: (id: string, enabled: boolean) => void;
  onInstallGitHub: (repoUrl: string, label?: string) => Promise<void>;
  onInstallLocal: (folderPath: string) => Promise<void>;
  onUninstall: (plugin: InstalledPlugin, purgeData: boolean) => Promise<void>;
  onOpenFolder: () => void;
  onOpenPath: (path: string) => void;
  onOpenUrl: (url: string) => void;
}

const CURATED = [
  {
    id: "agy-powertools",
    displayName: "Agy Powertools",
    author: "WhiteBr1ck",
    subtitle: "原生 UI 增强 · 会话分支 · 用量遥测",
    repoUrl: "https://github.com/WhiteBr1ck/agy-powertools",
    desc: "为 Antigravity 2.0 提供中文汉化、Codex 紧凑阶段布局、会话从任意轮次分支、上下文窗口/缓存命中率监控与本地用量统计面板。",
    tags: ["效率增强", "会话分支", "用量统计"],
    tint: "#ff6f30",
    tintBg: "rgba(255, 111, 48, 0.16)",
  },
  {
    id: "obsidian-prism",
    displayName: "Obsidian Prism (黑曜棱镜)",
    author: "RMvdesi",
    subtitle: "光学 UI 动效 · 512K 遥测瓶 · 思考翻译",
    repoUrl: "https://github.com/RMvdesi/obsidian-prism",
    desc: "为 Antigravity 打造四层弹簧动效体系、日间晶体/暗黑主题、512K 上下文遥测瓶、思考过程双语翻译与推理强度滑块。",
    tags: ["视觉主题", "弹簧动效", "思考翻译"],
    tint: "#9e7dfa",
    tintBg: "rgba(158, 125, 250, 0.16)",
  },
];

export const PluginsTab: React.FC<Props> = ({
  plugins,
  nodeVersion,
  busyPlugin,
  pluginLogs,
  pluginLogTitle,
  showLogConsole,
  showInstallModal,
  onSetShowLogConsole,
  onSetShowInstallModal,
  onRefreshPlugins,
  onToggle,
  onInstallGitHub,
  onInstallLocal,
  onUninstall,
  onOpenFolder,
  onOpenPath,
  onOpenUrl,
}) => {
  const [uninstallTarget, setUninstallTarget] = useState<InstalledPlugin | null>(null);
  const logEndRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    logEndRef.current?.scrollIntoView({ behavior: "smooth" });
  }, [pluginLogs.length]);

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 16 }}>
      {/* 1. Page Header Card (1:1 macOS plugins.png - purple iris icon) */}
      <div
        className="card-surface"
        style={{
          padding: "12px 14px",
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
              background: "rgba(158, 125, 250, 0.18)",
              border: "1px solid rgba(158, 125, 250, 0.38)",
              display: "grid",
              placeItems: "center",
              color: "var(--iris)",
              flexShrink: 0,
            }}
          >
            <Puzzle size={18} />
          </div>
          <div>
            <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
              <span style={{ fontSize: 19, fontWeight: 700, color: "var(--ink-primary)" }}>
                Antigravity 插件管理
              </span>
              {nodeVersion ? (
                <span className="badge badge-mint mono" style={{ padding: "2.5px 7px", fontSize: 10 }}>
                  Node {nodeVersion}
                </span>
              ) : (
                <span className="badge badge-amber" style={{ padding: "2.5px 7px", fontSize: 10 }}>
                  未检测到 Node 22+
                </span>
              )}
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 2.5 }}>
              支持 Agy Powertools、Obsidian Prism 及任意 GitHub / 本地 Antigravity 插件的一键代理安装、更新、开关与干净卸载。
            </div>
          </div>
        </div>

        <div style={{ display: "flex", alignItems: "center", gap: 8, flexShrink: 0 }}>
          <button className="btn btn-secondary compact" onClick={onOpenFolder}>
            <FolderOpen size={12} /> 打开插件目录
          </button>
          <button className="btn btn-secondary compact" onClick={onRefreshPlugins}>
            <RefreshCw size={12} /> 刷新
          </button>
          <button
            className="btn btn-primary compact"
            disabled={busyPlugin !== null}
            onClick={() => onSetShowInstallModal(true)}
          >
            <Plus size={12} /> 安装自定义插件
          </button>
        </div>
      </div>

      {/* 2. Live Command Execution Log Console */}
      {(showLogConsole || busyPlugin !== null) && (
        <div
          className="card-surface"
          style={{
            padding: 14,
            borderRadius: 13,
            borderColor: busyPlugin !== null ? "rgba(255, 111, 48, 0.55)" : undefined,
            display: "flex",
            flexDirection: "column",
            gap: 8,
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
            {busyPlugin !== null ? (
              <RefreshCw size={13} className="spin" color="#ff6f30" />
            ) : (
              <Terminal size={13} color="#2dd4a7" />
            )}
            <span style={{ fontSize: 12.5, fontWeight: 700 }}>
              {pluginLogTitle || "插件执行日志"}
            </span>
            <div style={{ flex: 1 }} />
            {busyPlugin === null && (
              <button
                type="button"
                style={{
                  background: "transparent",
                  border: "none",
                  color: "var(--ink-secondary)",
                  fontSize: 11.5,
                  cursor: "pointer",
                }}
                onClick={() => onSetShowLogConsole(false)}
              >
                收起日志
              </button>
            )}
          </div>

          <div
            className="surface-well mono"
            style={{
              height: 132,
              overflowY: "auto",
              padding: 10,
              fontSize: 11,
              lineHeight: 1.55,
              userSelect: "text",
            }}
          >
            {pluginLogs.length === 0 ? (
              <div style={{ color: "var(--ink-muted)" }}>正在等待执行输出...</div>
            ) : (
              pluginLogs.map((line, i) => (
                <div
                  key={i}
                  style={{
                    color: line.startsWith("ERROR:")
                      ? "var(--coral)"
                      : line.startsWith("==>")
                      ? "var(--amber)"
                      : "var(--ink-secondary)",
                  }}
                >
                  {line}
                </div>
              ))
            )}
            <div ref={logEndRef} />
          </div>
        </div>
      )}

      {/* 3. Installed Plugins Section */}
      <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
        <div className="section-bar">
          <span style={{ fontSize: 11.5, fontWeight: 700, color: "var(--ink-primary)" }}>
            已安装插件（{plugins.length}）
          </span>
          <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
            安装、开关或卸载完成后，重启 Antigravity 生效（不会强杀当前会话）
          </span>
        </div>

        {plugins.length === 0 ? (
          <div
            className="card-surface"
            style={{
              padding: "32px 20px",
              borderRadius: 13,
              display: "flex",
              flexDirection: "column",
              alignItems: "center",
              gap: 8,
              textAlign: "center",
            }}
          >
            <Puzzle size={26} color="#b8bcc6" />
            <div style={{ fontSize: 13.5, fontWeight: 600 }}>
              ~/.gemini/config/plugins 下尚未检测到插件
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              可在下方精选社区插件一键安装 Agy Powertools / Obsidian Prism，或点击右上角安装任意 GitHub 仓库。
            </div>
          </div>
        ) : (
          plugins.map((p) => {
            const accent = avatarColorFor(p.id);
            const isPrism = p.id.toLowerCase().includes("prism");
            const isBusy = busyPlugin === p.id || busyPlugin === p.displayName || busyPlugin === p.repositoryUrl;

            return (
              <div
                key={p.id}
                className="card-surface"
                style={{
                  padding: 14,
                  borderRadius: 13,
                  borderColor: p.enabled ? "var(--hairline-strong)" : undefined,
                  display: "flex",
                  alignItems: "center",
                  gap: 14,
                }}
              >
                <div
                  style={{
                    width: 42,
                    height: 42,
                    borderRadius: 10,
                    background: accent.rgba,
                    border: `1.2px solid ${p.enabled ? accent.border : "var(--hairline)"}`,
                    display: "grid",
                    placeItems: "center",
                    color: accent.hex,
                    flexShrink: 0,
                  }}
                >
                  {isPrism ? <Sparkles size={18} /> : <Wrench size={17} />}
                </div>

                <div style={{ minWidth: 0, flex: 1, display: "flex", flexDirection: "column", gap: 4 }}>
                  <div style={{ display: "flex", alignItems: "center", gap: 7, flexWrap: "wrap" }}>
                    <span style={{ fontSize: 14.5, fontWeight: 700, color: "var(--ink-primary)" }}>
                      {p.displayName}
                    </span>
                    {p.version && (
                      <span className="badge badge-muted mono">v{p.version}</span>
                    )}
                    <span className={`badge ${p.enabled ? "badge-mint" : "badge-muted"}`}>
                      {p.enabled ? "已启用" : "已禁用"}
                    </span>
                    {p.sidecarCount > 0 && (
                      <span className="badge badge-pro mono">{p.sidecarCount} Sidecar</span>
                    )}
                  </div>

                  {p.description && (
                    <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", lineHeight: 1.4 }}>
                      {p.description}
                    </div>
                  )}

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
                    {p.directoryPath}
                  </div>
                </div>

                <div style={{ display: "flex", alignItems: "center", gap: 8, flexShrink: 0 }}>
                  <StudioSwitch
                    checked={p.enabled}
                    disabled={busyPlugin !== null}
                    title="在 ~/.gemini/config/config.json 中启用或禁用此插件"
                    onChange={(next) => onToggle(p.id, next)}
                  />

                  {p.repositoryUrl && (
                    <button
                      className="btn btn-secondary compact"
                      disabled={busyPlugin !== null}
                      onClick={() => onInstallGitHub(p.repositoryUrl!, p.displayName)}
                    >
                      <RefreshCw size={11.5} className={isBusy ? "spin" : ""} />
                      {isBusy ? "处理中..." : "更新"}
                    </button>
                  )}

                  <button
                    className="btn-icon"
                    title="在资源管理器中打开插件目录"
                    onClick={() => onOpenPath(p.directoryPath)}
                  >
                    <Folder size={13} />
                  </button>

                  {p.repositoryUrl && (
                    <button
                      className="btn-icon"
                      title="打开 GitHub 仓库主页"
                      onClick={() => onOpenUrl(p.repositoryUrl!)}
                    >
                      <ExternalLink size={13} />
                    </button>
                  )}

                  <button
                    className="btn-icon danger"
                    title="卸载插件（执行卸载脚本并清理注册表）"
                    disabled={busyPlugin !== null}
                    onClick={() => setUninstallTarget(p)}
                  >
                    <Trash2 size={13} />
                  </button>
                </div>
              </div>
            );
          })
        )}
      </div>

      {/* 4. Curated Community Plugins Section */}
      <div style={{ display: "flex", flexDirection: "column", gap: 10 }}>
        <div className="section-bar">
          <span style={{ fontSize: 11.5, fontWeight: 700, color: "var(--ink-primary)" }}>
            精选 Antigravity 社区插件
          </span>
          <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
            拉取 GitHub 时自动复用当前 Mihomo 代理加速
          </span>
        </div>

        <div className="grid-2">
          {CURATED.map((item) => {
            const installed = plugins.find(
              (p) => p.id.toLowerCase() === item.id || p.name.toLowerCase() === item.id
            );
            const isBusy =
              busyPlugin === item.displayName ||
              busyPlugin === item.id ||
              busyPlugin === item.repoUrl;

            return (
              <div
                key={item.id}
                className="card-surface"
                style={{
                  padding: 14,
                  borderRadius: 14,
                  display: "flex",
                  flexDirection: "column",
                  gap: 11,
                }}
              >
                <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
                  <div
                    style={{
                      width: 38,
                      height: 38,
                      borderRadius: 10,
                      background: item.tintBg,
                      display: "grid",
                      placeItems: "center",
                      color: item.tint,
                      flexShrink: 0,
                    }}
                  >
                    {item.id === "obsidian-prism" ? <Sparkles size={17} /> : <Zap size={17} />}
                  </div>

                  <div style={{ minWidth: 0, flex: 1 }}>
                    <div style={{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap" }}>
                      <span style={{ fontSize: 14, fontWeight: 700, color: "var(--ink-primary)" }}>
                        {item.displayName}
                      </span>
                      {installed && (
                        <span className="badge badge-mint mono">
                          已装 {installed.version ? `v${installed.version}` : ""}
                        </span>
                      )}
                    </div>
                    <div
                      style={{
                        fontSize: 11.5,
                        color: "var(--ink-secondary)",
                        marginTop: 2,
                        overflow: "hidden",
                        textOverflow: "ellipsis",
                        whiteSpace: "nowrap",
                      }}
                    >
                      {item.author} · {item.subtitle}
                    </div>
                  </div>
                </div>

                <div
                  style={{
                    fontSize: 11.5,
                    color: "var(--ink-secondary)",
                    lineHeight: 1.55,
                    flex: 1,
                  }}
                >
                  {item.desc}
                </div>

                <div style={{ display: "flex", alignItems: "center", gap: 6, flexWrap: "wrap" }}>
                  {item.tags.map((tag) => (
                    <span
                      key={tag}
                      style={{
                        fontSize: 10,
                        fontWeight: 500,
                        padding: "2.5px 7px",
                        borderRadius: 999,
                        background: item.tintBg,
                        color: item.tint,
                      }}
                    >
                      {tag}
                    </span>
                  ))}

                  <div style={{ flex: 1 }} />

                  <button
                    className="btn-icon"
                    title="查看 GitHub 仓库"
                    onClick={() => onOpenUrl(item.repoUrl)}
                  >
                    <ExternalLink size={13} />
                  </button>

                  {installed ? (
                    <button
                      className="btn btn-secondary compact"
                      disabled={busyPlugin !== null}
                      onClick={() => onInstallGitHub(item.repoUrl, item.displayName)}
                    >
                      <RefreshCw size={11.5} className={isBusy ? "spin" : ""} />
                      {isBusy ? "更新中..." : "更新 / 重装"}
                    </button>
                  ) : (
                    <button
                      className="btn btn-primary compact"
                      disabled={busyPlugin !== null}
                      onClick={() => onInstallGitHub(item.repoUrl, item.displayName)}
                    >
                      <ArrowDownCircle size={12} />
                      {isBusy ? "安装中..." : "一键安装"}
                    </button>
                  )}
                </div>
              </div>
            );
          })}
        </div>
      </div>

      {/* Install Custom Plugin Modal */}
      {showInstallModal && (
        <InstallPluginModal
          busy={busyPlugin !== null}
          onInstallGitHub={async (repo) => {
            onSetShowInstallModal(false);
            await onInstallGitHub(repo);
          }}
          onInstallLocal={async (dir) => {
            onSetShowInstallModal(false);
            await onInstallLocal(dir);
          }}
          onClose={() => onSetShowInstallModal(false)}
        />
      )}

      {/* Uninstall Confirmation Modal */}
      {uninstallTarget && (
        <UninstallPluginModal
          plugin={uninstallTarget}
          onConfirm={async (purge) => {
            const target = uninstallTarget;
            setUninstallTarget(null);
            await onUninstall(target, purge);
          }}
          onClose={() => setUninstallTarget(null)}
        />
      )}
    </div>
  );
};

/* Install Custom Plugin Modal (1:1 macOS InstallPluginSheet) */
const InstallPluginModal: React.FC<{
  busy: boolean;
  onInstallGitHub: (repo: string) => Promise<void>;
  onInstallLocal: (folder: string) => Promise<void>;
  onClose: () => void;
}> = ({ busy, onInstallGitHub, onInstallLocal, onClose }) => {
  const [tab, setTab] = useState<"github" | "local">("github");
  const [repoInput, setRepoInput] = useState("");
  const [localFolder, setLocalFolder] = useState("");
  const [error, setError] = useState<string | null>(null);

  const pickLocal = async () => {
    try {
      const dir = await api.pickFolder("选择本地 Antigravity 插件目录");
      if (dir) setLocalFolder(dir);
    } catch (e) {
      setError(String(e));
    }
  };

  const submit = async () => {
    setError(null);
    if (tab === "github") {
      if (!repoInput.trim()) {
        setError("请输入有效的 GitHub 仓库地址或 owner/repo");
        return;
      }
      await onInstallGitHub(repoInput.trim());
    } else {
      if (!localFolder.trim()) {
        setError("请选择本地插件目录");
        return;
      }
      await onInstallLocal(localFolder.trim());
    }
  };

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 550 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<Puzzle size={14} />}
          title="安装 Antigravity 插件"
          subtitle="自动识别 tools/install-plugin.cjs、install.ps1 或标准 plugin.json 插件包"
          onClose={onClose}
        />

        <StudioSegmentBar
          width={280}
          value={tab}
          onChange={setTab}
          items={[
            { value: "github", label: "GitHub 仓库", icon: <Globe size={12} /> },
            { value: "local", label: "本地文件夹", icon: <Folder size={12} /> },
          ]}
        />

        {tab === "github" ? (
          <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              输入 GitHub 仓库地址（支持完整 URL 或 owner/repo 简写）
            </span>
            <input
              className="input mono"
              placeholder="例如 https://github.com/WhiteBr1ck/agy-powertools 或 RMvdesi/obsidian-prism"
              value={repoInput}
              onChange={(e) => setRepoInput(e.target.value)}
            />
            <div style={{ display: "flex", alignItems: "center", gap: 6, fontSize: 11, color: "var(--ink-muted)" }}>
              <ShieldCheck size={13} color="#2dd4a7" />
              <span>拉取仓库与安装依赖时会自动使用当前账号的 Mihomo 代理隧道加速。</span>
            </div>
          </div>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            <span style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              选择本地插件目录（包含 tools/install-plugin.cjs、install.ps1 或 plugin.json）
            </span>
            <div style={{ display: "flex", gap: 8 }}>
              <input
                className="input mono"
                placeholder="C:\path\to\my-antigravity-plugin"
                value={localFolder}
                onChange={(e) => setLocalFolder(e.target.value)}
              />
              <button className="btn btn-secondary compact" onClick={pickLocal}>
                <Folder size={12} /> 选择目录
              </button>
            </div>
          </div>
        )}

        {error && <div style={{ fontSize: 12, color: "var(--coral)" }}>{error}</div>}

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-primary" disabled={busy} onClick={submit}>
            <ArrowDownCircle size={13} /> 开始安装
          </button>
        </div>
      </div>
    </div>
  );
};

/* Uninstall Plugin Confirmation Modal (1:1 macOS UninstallPluginSheet) */
const UninstallPluginModal: React.FC<{
  plugin: InstalledPlugin;
  onConfirm: (purgeData: boolean) => Promise<void>;
  onClose: () => void;
}> = ({ plugin, onConfirm, onClose }) => {
  const [purgeData, setPurgeData] = useState(false);

  return (
    <div className="modal-backdrop" onClick={onClose}>
      <div className="modal-panel" style={{ width: 520 }} onClick={(e) => e.stopPropagation()}>
        <StudioSheetHeader
          icon={<Trash2 size={14} />}
          title={`卸载插件：${plugin.displayName}`}
          subtitle={`${plugin.version ? `v${plugin.version} · ` : ""}${plugin.id}`}
          onClose={onClose}
        />

        <div className="surface-well" style={{ padding: 12, display: "flex", flexDirection: "column", gap: 7 }}>
          <div style={{ fontSize: 11.5, fontWeight: 600, color: "var(--ink-secondary)" }}>
            将自动执行以下清理步骤：
          </div>
          {plugin.hasUninstaller && (
            <div style={{ display: "flex", alignItems: "center", gap: 7, fontSize: 12 }}>
              <CheckCircle2 size={13} color="#2dd4a7" />
              <span>运行插件内置官方卸载脚本（install-plugin.cjs / uninstall.mjs / remove.js）</span>
            </div>
          )}
          <div style={{ display: "flex", alignItems: "center", gap: 7, fontSize: 12 }}>
            <CheckCircle2 size={13} color="#2dd4a7" />
            <span className="mono" style={{ fontSize: 11.5 }}>
              删除 ~/.gemini/config/plugins/{plugin.name}
            </span>
          </div>
          <div style={{ display: "flex", alignItems: "center", gap: 7, fontSize: 12 }}>
            <CheckCircle2 size={13} color="#2dd4a7" />
            <span>
              从 ~/.gemini/config/config.json 移除该插件及 Sidecar 注册项（保留其他插件与账号设置）
            </span>
          </div>
        </div>

        <div style={{ display: "flex", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
          <span style={{ fontSize: 12, color: "var(--ink-primary)" }}>
            同时清理插件缓存与 AppData 支持目录
          </span>
          <StudioSwitch checked={purgeData} danger onChange={setPurgeData} />
        </div>

        <div style={{ fontSize: 11, color: "var(--ink-muted)" }}>
          提示：卸载过程不会强杀正在运行的 Antigravity，卸载完成后手动重启 Antigravity 即可恢复默认界面。
        </div>

        <div className="hairline-divider" />

        <div style={{ display: "flex", justifyContent: "flex-end", gap: 8 }}>
          <button className="btn btn-secondary" onClick={onClose}>
            取消
          </button>
          <button className="btn btn-danger-solid" onClick={() => onConfirm(purgeData)}>
            <Trash2 size={12} /> 确认卸载
          </button>
        </div>
      </div>
    </div>
  );
};
