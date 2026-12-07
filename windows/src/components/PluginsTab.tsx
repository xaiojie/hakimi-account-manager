import React, { useState } from "react";
import { Download, FolderOpen, Package, Plus, Trash2 } from "lucide-react";
import type { InstalledPlugin } from "../types";

interface Props {
  plugins: InstalledPlugin[];
  nodeVersion?: string | null;
  busyPlugin: string | null;
  onToggle: (id: string, enabled: boolean) => void;
  onInstall: (repoUrl: string) => Promise<void>;
  onUninstall: (id: string) => void;
  onOpenFolder: () => void;
}

const CURATED = [
  {
    id: "agy-powertools",
    name: "Agy Powertools",
    repo: "WhiteBr1ck/agy-powertools",
    desc: "为 Antigravity 2.0 提供中文汉化、紧凑阶段布局、任意轮次分支与用量遥测。",
  },
  {
    id: "obsidian-prism",
    name: "Obsidian Prism",
    repo: "RMvdesi/obsidian-prism",
    desc: "光学毛玻璃与流体动效主题套件，支持 512K 上下文遥测板与思考过程双语翻译。",
  },
];

export const PluginsTab: React.FC<Props> = ({
  plugins,
  nodeVersion,
  busyPlugin,
  onToggle,
  onInstall,
  onUninstall,
  onOpenFolder,
}) => {
  const [customRepo, setCustomRepo] = useState("");

  return (
    <div style={{ display: "flex", flexDirection: "column", gap: 14 }}>
      <div
        className="card-surface"
        style={{
          padding: "12px 16px",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 12 }}>
          <div className="brand-badge" style={{ width: 38, height: 38 }}>
            <Package size={18} />
          </div>
          <div>
            <div style={{ fontSize: 17, fontWeight: 800 }}>
              Antigravity 插件管理{" "}
              {nodeVersion && (
                <span className="badge badge-mint mono" style={{ marginLeft: 6 }}>
                  Node {nodeVersion}
                </span>
              )}
            </div>
            <div style={{ fontSize: 11.5, color: "var(--ink-secondary)" }}>
              管理 ~/.gemini/config/plugins 目录下的插件，安装时自动复用当前代理隧道加速
            </div>
          </div>
        </div>
        <button className="btn btn-secondary" onClick={onOpenFolder}>
          <FolderOpen size={13} /> 打开插件目录
        </button>
      </div>

      {/* Installed Plugins */}
      <div className="card-surface" style={{ padding: 14 }}>
        <div style={{ fontWeight: 700, marginBottom: 10 }}>已安装插件 ({plugins.length})</div>
        {plugins.length === 0 ? (
          <div style={{ color: "var(--ink-muted)", fontSize: 12, padding: "12px 0" }}>
            当前尚未安装 Antigravity 插件，可从下方精选社区插件一键安装。
          </div>
        ) : (
          <div style={{ display: "flex", flexDirection: "column", gap: 8 }}>
            {plugins.map((p) => (
              <div
                key={p.id}
                className="card-elevated"
                style={{
                  padding: "10px 14px",
                  display: "flex",
                  alignItems: "center",
                  justifyContent: "space-between",
                  gap: 12,
                }}
              >
                <div style={{ minWidth: 0 }}>
                  <div style={{ display: "flex", alignItems: "center", gap: 8 }}>
                    <span style={{ fontWeight: 700, fontSize: 13 }}>{p.displayName}</span>
                    {p.version && <span className="badge badge-sky mono">v{p.version}</span>}
                    <span className={`badge ${p.enabled ? "badge-mint" : "badge-coral"}`}>
                      {p.enabled ? "已启用" : "已禁用"}
                    </span>
                  </div>
                  {p.description && (
                    <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", marginTop: 3 }}>
                      {p.description}
                    </div>
                  )}
                  <div className="mono" style={{ fontSize: 10.5, color: "var(--ink-muted)", marginTop: 2 }}>
                    {p.directoryPath}
                  </div>
                </div>

                <div style={{ display: "flex", alignItems: "center", gap: 8, flexShrink: 0 }}>
                  <button
                    className={`btn ${p.enabled ? "btn-secondary" : "btn-mint"}`}
                    onClick={() => onToggle(p.id, !p.enabled)}
                  >
                    {p.enabled ? "禁用" : "启用"}
                  </button>
                  <button
                    className="btn-icon danger"
                    title="卸载插件"
                    onClick={() => onUninstall(p.id)}
                  >
                    <Trash2 size={13} />
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}
      </div>

      {/* Curated & Custom Installer */}
      <div className="card-surface" style={{ padding: 14, display: "flex", flexDirection: "column", gap: 10 }}>
        <div style={{ fontWeight: 700 }}>精选社区插件与自定义 GitHub 安装</div>
        <div className="grid-2">
          {CURATED.map((c) => {
            const installed = plugins.some(
              (p) => p.id.toLowerCase() === c.id || p.name.toLowerCase() === c.id
            );
            const busy = busyPlugin === c.repo;
            return (
              <div key={c.id} className="card-elevated" style={{ padding: 12, display: "flex", flexDirection: "column", gap: 8 }}>
                <div style={{ display: "flex", justifyContent: "space-between", alignItems: "center" }}>
                  <span style={{ fontWeight: 700 }}>{c.name}</span>
                  <span className="mono" style={{ fontSize: 11, color: "var(--ink-muted)" }}>
                    {c.repo}
                  </span>
                </div>
                <div style={{ fontSize: 11.5, color: "var(--ink-secondary)", flex: 1 }}>{c.desc}</div>
                <button
                  className={`btn ${installed ? "btn-secondary" : "btn-primary"}`}
                  disabled={busyPlugin !== null}
                  onClick={() => onInstall(c.repo)}
                >
                  <Download size={12} />
                  {busy ? "安装中..." : installed ? "更新 / 重装" : "一键安装"}
                </button>
              </div>
            );
          })}
        </div>

        <div style={{ display: "flex", gap: 8, marginTop: 4 }}>
          <input
            className="input mono"
            placeholder="输入任意 GitHub 插件仓库，例如 owner/repo 或 https://github.com/..."
            value={customRepo}
            onChange={(e) => setCustomRepo(e.target.value)}
          />
          <button
            className="btn btn-primary"
            disabled={!customRepo.trim() || busyPlugin !== null}
            onClick={async () => {
              await onInstall(customRepo.trim());
              setCustomRepo("");
            }}
          >
            <Plus size={13} /> 安装
          </button>
        </div>
      </div>
    </div>
  );
};
