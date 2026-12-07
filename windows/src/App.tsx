import React, { useCallback, useEffect, useMemo, useState } from "react";
import {
  ArrowDownCircle,
  Contrast,
  Package,
  Plus,
  Radio,
  RefreshCw,
  Settings,
  ShieldCheck,
  Users,
} from "lucide-react";
import { api } from "./api";
import { AccountsTab } from "./components/AccountsTab";
import {
  BatchProxyModal,
  EditAccountModal,
  OAuthModal,
  SettingsModal,
  SwitchLaunchModal,
  UpdateModal,
} from "./components/Modals";
import { PluginsTab } from "./components/PluginsTab";
import { ProxyTab } from "./components/ProxyTab";
import { TwoFactorTab } from "./components/TwoFactorTab";
import type {
  AccountProxyConfig,
  AntigravityAccount,
  AppReleaseInfo,
  AppSettings,
  BootstrapPayload,
  OAuthSessionInfo,
  ProxyExitInfo,
  ProxyFailoverSuggestion,
  TwoFactorCode,
  TwoFactorEntry,
} from "./types";

type TabId = "accounts" | "proxy" | "twoFactor" | "plugins";

export default function App() {
  const [boot, setBoot] = useState<BootstrapPayload | null>(null);
  const [tab, setTab] = useState<TabId>("accounts");
  const [searchText, setSearchText] = useState("");
  const [sortBy, setSortBy] = useState<"default" | "email" | "quota" | "recent">("default");
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [refreshingIds, setRefreshingIds] = useState<Set<string>>(new Set());
  const [isRefreshingAll, setIsRefreshingAll] = useState(false);
  const [isSwitching, setIsSwitching] = useState(false);
  const [totpCodes, setTotpCodes] = useState<Record<string, TwoFactorCode>>({});
  const [exitInfoByAccountId, setExitInfoByAccountId] = useState<Record<string, ProxyExitInfo>>({});
  const [checkingExitIds, setCheckingExitIds] = useState<Set<string>>(new Set());
  const [globalExitInfo, setGlobalExitInfo] = useState<ProxyExitInfo | null>(null);
  const [isCheckingGlobalExit, setIsCheckingGlobalExit] = useState(false);
  const [isDownloadingKernel, setIsDownloadingKernel] = useState(false);
  const [isAutoSelecting, setIsAutoSelecting] = useState(false);
  const [failoverSuggestion, setFailoverSuggestion] = useState<ProxyFailoverSuggestion | null>(null);
  const [busyPlugin, setBusyPlugin] = useState<string | null>(null);

  // Modals & Popovers
  const [showAppearance, setShowAppearance] = useState(false);
  const [showSettings, setShowSettings] = useState(false);
  const [showBatchProxy, setShowBatchProxy] = useState(false);
  const [switchAccount, setSwitchAccount] = useState<AntigravityAccount | null>(null);
  const [editAccount, setEditAccount] = useState<AntigravityAccount | null>(null);
  const [oauthState, setOauthState] = useState<{
    open: boolean;
    targetAccount?: AntigravityAccount | null;
    session: OAuthSessionInfo | null;
    busy: boolean;
    error: string | null;
  }>({ open: false, session: null, busy: false, error: null });

  const [availableUpdate, setAvailableUpdate] = useState<AppReleaseInfo | null>(null);
  const [showUpdateModal, setShowUpdateModal] = useState(false);
  const [checkingUpdate, setCheckingUpdate] = useState(false);
  const [installingUpdate, setInstallingUpdate] = useState(false);

  const [toast, setToast] = useState<{ text: string; isError: boolean } | null>(null);

  const notify = useCallback((text: string, isError = false) => {
    setToast({ text, isError });
    window.setTimeout(() => {
      setToast((prev) => (prev?.text === text ? null : prev));
    }, isError ? 4500 : 2800);
  }, []);

  const reloadBootstrap = useCallback(async () => {
    try {
      const data = await api.getBootstrap();
      setBoot(data);
    } catch (e) {
      notify(String(e), true);
    }
  }, [notify]);

  useEffect(() => {
    reloadBootstrap();
    // Silent update check 4s after startup
    const t = window.setTimeout(async () => {
      try {
        const rel = await api.checkForUpdates();
        if (rel) {
          setAvailableUpdate(rel);
          setShowUpdateModal(true);
        }
      } catch {
        // silent
      }
    }, 4000);
    return () => window.clearTimeout(t);
  }, [reloadBootstrap]);

  // 1-second live TOTP ticker
  useEffect(() => {
    const tick = async () => {
      try {
        const list = await api.generateAllTotpCodes();
        const map: Record<string, TwoFactorCode> = {};
        for (const item of list) map[item.entryId] = item;
        setTotpCodes(map);
      } catch {
        // ignore
      }
    };
    tick();
    const id = window.setInterval(tick, 1000);
    return () => window.clearInterval(id);
  }, [boot?.state.twoFactorItems.length]);

  // Background silent auto-refresh timer (default 15 minutes)
  const autoRefreshMinutes = boot?.state.settings.autoRefreshMinutes ?? 15;
  useEffect(() => {
    if (!boot || autoRefreshMinutes <= 0 || boot.state.accounts.length === 0) return;
    const ms = autoRefreshMinutes * 60 * 1000;
    const timer = window.setInterval(async () => {
      for (const acc of boot.state.accounts) {
        try {
          const updated = await api.refreshAccountQuota(acc.id);
          setBoot(updated);
        } catch {
          // silent background refresh
        }
      }
    }, ms);
    return () => window.clearInterval(timer);
  }, [autoRefreshMinutes, boot?.state.accounts.length]);

  const currentAccount = useMemo(() => {
    if (!boot) return undefined;
    const byId = boot.state.accounts.find((a) => a.id === boot.state.currentAccountId);
    if (byId) return byId;
    if (boot.systemActiveEmail) {
      return boot.state.accounts.find(
        (a) => a.email.toLowerCase() === boot.systemActiveEmail?.toLowerCase()
      );
    }
    return undefined;
  }, [boot]);

  const filteredAccounts = useMemo(() => {
    if (!boot) return [];
    const q = searchText.trim().toLowerCase();
    let list = boot.state.accounts.filter((a) => {
      if (!q) return true;
      return (
        a.email.toLowerCase().includes(q) ||
        (a.notes ?? "").toLowerCase().includes(q) ||
        a.tags.some((t) => t.toLowerCase().includes(q))
      );
    });
    if (sortBy === "email") {
      list = [...list].sort((a, b) => a.email.localeCompare(b.email));
    } else if (sortBy === "quota") {
      const lowest = (a: AntigravityAccount) => {
        const vals = (a.quota?.groups ?? []).flatMap((g) => g.buckets.map((b) => b.percentage));
        return vals.length ? Math.min(...vals) : -1;
      };
      list = [...list].sort((a, b) => lowest(b) - lowest(a));
    } else if (sortBy === "recent") {
      list = [...list].sort((a, b) => (b.lastSwitchedAt ?? 0) - (a.lastSwitchedAt ?? 0));
    } else {
      list = [...list].sort((a, b) => {
        const aCur = currentAccount?.id === a.id ? 1 : 0;
        const bCur = currentAccount?.id === b.id ? 1 : 0;
        if (aCur !== bCur) return bCur - aCur;
        return a.createdAt - b.createdAt;
      });
    }
    return list;
  }, [boot, searchText, sortBy, currentAccount]);

  const beginOAuth = async (target?: AntigravityAccount | null) => {
    setOauthState({ open: true, targetAccount: target ?? null, session: null, busy: true, error: null });
    try {
      const session = await api.startOAuth(target?.email ?? null);
      setOauthState((prev) => ({ ...prev, session, busy: false }));
      const next = await api.waitOAuth(target?.id ?? null);
      setBoot(next);
      setOauthState({ open: false, session: null, busy: false, error: null });
      notify(target ? `已重新授权 ${target.email}` : "已通过 Google OAuth 添加新账号");
    } catch (e) {
      setOauthState((prev) => ({ ...prev, busy: false, error: String(e) }));
    }
  };

  const performSwitch = async (
    account: AntigravityAccount,
    client: "desktop" | "cli",
    launchAfter: boolean
  ) => {
    setIsSwitching(true);
    try {
      const outcome = await api.switchAndLaunch(account.id, client, launchAfter);
      setBoot((prev) => (prev ? { ...prev, state: outcome.state, routes: outcome.routes } : prev));
      if (outcome.failoverSuggestion) {
        setFailoverSuggestion(outcome.failoverSuggestion);
        notify(`节点 ${outcome.failoverSuggestion.failedNodeName} 异常，已自动测出最快备选节点`, true);
      } else {
        setSwitchAccount(null);
        const portHint = outcome.proxyPort ? ` · 代理 127.0.0.1:${outcome.proxyPort}` : "";
        notify(`已切换并启动：${account.email}${portHint}`);
      }
    } catch (e) {
      notify(String(e), true);
    } finally {
      setIsSwitching(false);
    }
  };

  const refreshOne = async (id: string) => {
    setRefreshingIds((s) => new Set(s).add(id));
    try {
      const next = await api.refreshAccountQuota(id);
      setBoot(next);
    } catch (e) {
      notify(String(e), true);
    } finally {
      setRefreshingIds((s) => {
        const n = new Set(s);
        n.delete(id);
        return n;
      });
    }
  };

  const refreshAll = async (onlySelected = false) => {
    if (!boot || isRefreshingAll) return;
    const targets = onlySelected
      ? boot.state.accounts.filter((a) => selectedIds.has(a.id))
      : boot.state.accounts;
    if (targets.length === 0) return;
    setIsRefreshingAll(true);
    try {
      for (const acc of targets) {
        await refreshOne(acc.id);
      }
      notify(`已完成 ${targets.length} 个账号的配额刷新`);
    } finally {
      setIsRefreshingAll(false);
    }
  };

  const saveOpacity = async (patch: Partial<AppSettings>) => {
    if (!boot) return;
    const nextSettings = { ...boot.state.settings, ...patch };
    setBoot({ ...boot, state: { ...boot.state, settings: nextSettings } });
    try {
      const updated = await api.saveSettings(nextSettings);
      setBoot(updated);
    } catch {
      // ignore
    }
  };

  if (!boot) {
    return (
      <div className="app-shell" style={{ alignItems: "center", justifyContent: "center" }}>
        <div style={{ color: "var(--ink-secondary)" }}>正在加载哈基米账号管理助手...</div>
      </div>
    );
  }

  const { settings } = boot.state;
  const activeRoute =
    boot.routes.find((r) => currentAccount && r.routeKey === `account:${currentAccount.id}`) ||
    boot.routes[0];

  const wallpaperUrl =
    settings.backgroundImagePath === "none" ? null : "/default-wallpaper.jpg";

  return (
    <div
      className="app-shell"
      style={
        {
          "--card-alpha": String(Math.max(0.28, Math.min(0.95, settings.cardOpacity))),
          "--bg-alpha": String(Math.max(0.05, Math.min(1, settings.backgroundOpacity))),
        } as React.CSSProperties
      }
    >
      {wallpaperUrl && (
        <div
          className="wallpaper-layer"
          style={{
            backgroundImage: `url(${wallpaperUrl})`,
            opacity: settings.backgroundOpacity,
          }}
        />
      )}
      <div className="wallpaper-vignette" />

      <div className="shell-foreground">
        {/* Top Bar */}
        <header className="topbar">
          <div className="brand-group">
            <div className="brand-badge">⚡</div>
            <div>
              <div className="brand-title">哈基米账号管理助手</div>
              <div className="brand-sub">
                {activeRoute && activeRoute.isListening
                  ? `● 代理 :${activeRoute.port}`
                  : `v${boot.appVersion} · Windows`}
              </div>
            </div>
          </div>

          <nav className="nav-pills">
            <button
              className={`nav-pill ${tab === "accounts" ? "active" : ""}`}
              onClick={() => setTab("accounts")}
            >
              <Users size={13} /> 账号工作台
              <span className="pill-count">{boot.state.accounts.length}</span>
            </button>
            <button
              className={`nav-pill ${tab === "proxy" ? "active" : ""}`}
              onClick={() => setTab("proxy")}
            >
              <Radio size={13} /> 代理
              <span className="pill-count">{settings.mihomoSources.length}</span>
            </button>
            <button
              className={`nav-pill ${tab === "twoFactor" ? "active" : ""}`}
              onClick={() => setTab("twoFactor")}
            >
              <ShieldCheck size={13} /> 2FA 验证
              <span className="pill-count">{boot.state.twoFactorItems.length}</span>
            </button>
            <button
              className={`nav-pill ${tab === "plugins" ? "active" : ""}`}
              onClick={() => setTab("plugins")}
            >
              <Package size={13} /> 插件管理
              <span className="pill-count">{boot.installedPlugins.length}</span>
            </button>
          </nav>

          <div className="topbar-actions">
            {availableUpdate && (
              <button
                className="btn btn-mint mono"
                style={{ padding: "5px 9px", fontSize: 11 }}
                onClick={() => setShowUpdateModal(true)}
              >
                <ArrowDownCircle size={13} /> {availableUpdate.tagName}
              </button>
            )}
            <button
              className="btn-icon"
              title="刷新全部配额"
              disabled={isRefreshingAll}
              onClick={() => refreshAll(false)}
            >
              <RefreshCw size={13} className={isRefreshingAll ? "spin" : ""} />
            </button>
            <button className="btn btn-primary" onClick={() => beginOAuth(null)}>
              <Plus size={13} /> 添加账号
            </button>
            <button
              className="btn-icon"
              title="调节壁纸与卡片透明度"
              onClick={() => setShowAppearance((v) => !v)}
            >
              <Contrast size={14} />
            </button>
            <button className="btn-icon" title="应用设置" onClick={() => setShowSettings(true)}>
              <Settings size={14} />
            </button>

            {showAppearance && (
              <div className="popover">
                <div style={{ fontWeight: 700, fontSize: 12.5 }}>外观与透明度</div>
                <div>
                  <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11.5 }}>
                    <span>壁纸不透明度</span>
                    <span className="mono" style={{ color: "var(--amber)" }}>
                      {Math.round(settings.backgroundOpacity * 100)}%
                    </span>
                  </div>
                  <input
                    type="range"
                    min={0.05}
                    max={1}
                    step={0.02}
                    style={{ width: "100%" }}
                    value={settings.backgroundOpacity}
                    onChange={(e) => saveOpacity({ backgroundOpacity: Number(e.target.value) })}
                  />
                </div>
                <div>
                  <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11.5 }}>
                    <span>卡片不透明度</span>
                    <span className="mono" style={{ color: "var(--mint)" }}>
                      {Math.round(settings.cardOpacity * 100)}%
                    </span>
                  </div>
                  <input
                    type="range"
                    min={0.28}
                    max={0.95}
                    step={0.02}
                    style={{ width: "100%" }}
                    value={settings.cardOpacity}
                    onChange={(e) => saveOpacity({ cardOpacity: Number(e.target.value) })}
                  />
                </div>
                <div style={{ display: "flex", gap: 6 }}>
                  <button
                    className="btn btn-secondary"
                    style={{ flex: 1, fontSize: 11 }}
                    onClick={() => saveOpacity({ backgroundImagePath: "" })}
                  >
                    默认壁纸
                  </button>
                  <button
                    className="btn btn-secondary"
                    style={{ flex: 1, fontSize: 11 }}
                    onClick={() => saveOpacity({ backgroundImagePath: "none" })}
                  >
                    纯黑背景
                  </button>
                </div>
              </div>
            )}
          </div>
        </header>

        {/* Main Scroll Area */}
        <main className="content-scroll" onClick={() => showAppearance && setShowAppearance(false)}>
          {tab === "accounts" && (
            <AccountsTab
              accounts={filteredAccounts}
              currentAccount={currentAccount}
              settings={settings}
              routes={boot.routes}
              twoFactorItems={boot.state.twoFactorItems}
              totpCodes={totpCodes}
              exitInfoByAccountId={exitInfoByAccountId}
              checkingExitIds={checkingExitIds}
              refreshingIds={refreshingIds}
              selectedIds={selectedIds}
              searchText={searchText}
              onSearchTextChange={setSearchText}
              sortBy={sortBy}
              onSortByChange={setSortBy}
              recommendedBest={boot.recommendedBest}
              failoverSuggestion={failoverSuggestion}
              isSwitching={isSwitching}
              onToggleSelect={(id) =>
                setSelectedIds((prev) => {
                  const n = new Set(prev);
                  if (n.has(id)) n.delete(id);
                  else n.add(id);
                  return n;
                })
              }
              onToggleSelectAll={() =>
                setSelectedIds((prev) =>
                  prev.size === filteredAccounts.length
                    ? new Set()
                    : new Set(filteredAccounts.map((a) => a.id))
                )
              }
              onClearSelection={() => setSelectedIds(new Set())}
              onOpenBatchProxy={() => setShowBatchProxy(true)}
              onRefreshAccount={refreshOne}
              onRefreshSelected={() => refreshAll(true)}
              onOpenSwitch={(acc) => setSwitchAccount(acc)}
              onQuickLaunch={(acc, client) => performSwitch(acc, client, true)}
              onSmartSwitchBest={() => {
                const best = boot.recommendedBest;
                if (!best) return;
                const acc = boot.state.accounts.find((a) => a.id === best.accountId);
                if (acc) {
                  performSwitch(acc, settings.defaultClient === "cli" ? "cli" : "desktop", true);
                }
              }}
              onEditAccount={(acc) => setEditAccount(acc)}
              onReauthAccount={(acc) => beginOAuth(acc)}
              onDeleteAccount={async (acc) => {
                const next = await api.deleteAccount(acc.id);
                setBoot(next);
                notify(`已删除账号：${acc.email}`);
              }}
              onCopy2FA={(entry: TwoFactorEntry) => {
                const code = totpCodes[entry.id]?.code;
                if (code) {
                  navigator.clipboard.writeText(code);
                  notify(`已复制 2FA 验证码：${code}`);
                }
              }}
              onCheckExitIp={async (acc) => {
                setCheckingExitIds((s) => new Set(s).add(acc.id));
                try {
                  const info = await api.checkExitIp(acc.id);
                  setExitInfoByAccountId((prev) => ({ ...prev, [acc.id]: info }));
                  notify(
                    info.isRestrictedRegion
                      ? `⚠️ 出口地区 ${info.flagEmoji} ${info.countryName} (${info.ip}) 可能受限`
                      : `出口验真通过：${info.compactBadge}`,
                    info.isRestrictedRegion
                  );
                } catch (e) {
                  notify(String(e), true);
                } finally {
                  setCheckingExitIds((s) => {
                    const n = new Set(s);
                    n.delete(acc.id);
                    return n;
                  });
                }
              }}
              onCopyProxyEnv={(port) => {
                const cmd = `$env:HTTP_PROXY="http://127.0.0.1:${port}"; $env:HTTPS_PROXY="http://127.0.0.1:${port}"; $env:ALL_PROXY="socks5h://127.0.0.1:${port}"`;
                navigator.clipboard.writeText(cmd);
                notify(`已复制 PowerShell 代理命令（127.0.0.1:${port}）`);
              }}
              onSetAutoRefresh={(mins) => {
                saveOpacity({ autoRefreshMinutes: mins });
                notify(mins > 0 ? `已开启每 ${mins} 分钟后台静默刷新额度` : "已关闭自动刷新额度");
              }}
              onApplyFailover={async (s) => {
                const target = boot.state.accounts.find((a) => a.id === s.accountId);
                if (!target) return;
                const updatedAcc: AntigravityAccount = {
                  ...target,
                  proxyConfig: {
                    mode: "mihomoNode",
                    mihomoSourceId: s.sourceId,
                    mihomoNodeName: s.suggestedNodeName,
                  },
                };
                const next = await api.updateAccount(updatedAcc);
                setBoot(next);
                setFailoverSuggestion(null);
                performSwitch(updatedAcc, settings.defaultClient === "cli" ? "cli" : "desktop", true);
              }}
              onDismissFailover={() => setFailoverSuggestion(null)}
              onAddAccount={() => beginOAuth(null)}
            />
          )}

          {tab === "proxy" && (
            <ProxyTab
              settings={settings}
              accounts={boot.state.accounts}
              currentAccount={currentAccount}
              mihomoStatus={boot.mihomoStatus}
              globalExitInfo={globalExitInfo}
              isDownloadingKernel={isDownloadingKernel}
              isCheckingGlobalExit={isCheckingGlobalExit}
              isAutoSelecting={isAutoSelecting}
              onDownloadKernel={async () => {
                setIsDownloadingKernel(true);
                try {
                  const status = await api.downloadMihomoKernel();
                  setBoot((prev) => (prev ? { ...prev, mihomoStatus: status } : prev));
                  notify("Mihomo Windows 内核下载安装成功");
                } catch (e) {
                  notify(String(e), true);
                } finally {
                  setIsDownloadingKernel(false);
                }
              }}
              onAddSubscription={async (input, customName) => {
                try {
                  const next = await api.addMihomoSubscription(input, customName);
                  setBoot(next);
                  notify("已导入代理订阅并解析节点");
                } catch (e) {
                  notify(String(e), true);
                  throw e;
                }
              }}
              onRefreshSource={async (sourceId) => {
                try {
                  const next = await api.refreshMihomoSource(sourceId);
                  setBoot(next);
                  notify("订阅节点已更新");
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onDeleteSource={async (sourceId) => {
                const next = await api.deleteMihomoSource(sourceId);
                setBoot(next);
                notify("已删除代理订阅");
              }}
              onTestNode={async (sourceId, nodeName) => {
                try {
                  const ms = await api.testMihomoNodeDelay(sourceId, nodeName);
                  await reloadBootstrap();
                  notify(ms > 0 ? `${nodeName} 延迟：${ms} ms` : `${nodeName} 测速超时`, ms <= 0);
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onSetGlobalNode={async (sourceId, nodeName) => {
                const next = await api.setGlobalMihomoNode(sourceId, nodeName);
                setBoot(next);
                notify(`已将 ${nodeName} 设为全局默认节点`);
              }}
              onAssignNodeToAccount={async (accountId, sourceId, nodeName) => {
                const acc = boot.state.accounts.find((a) => a.id === accountId);
                if (!acc) return;
                const next = await api.updateAccount({
                  ...acc,
                  proxyConfig: {
                    mode: "mihomoNode",
                    mihomoSourceId: sourceId,
                    mihomoNodeName: nodeName,
                  },
                });
                setBoot(next);
                notify(`已将 ${nodeName} 绑定至 ${acc.email}`);
              }}
              onCheckGlobalExit={async () => {
                setIsCheckingGlobalExit(true);
                try {
                  const info = await api.checkExitIp(null);
                  setGlobalExitInfo(info);
                  notify(`当前出口：${info.compactBadge}`, info.isRestrictedRegion);
                } catch (e) {
                  notify(String(e), true);
                } finally {
                  setIsCheckingGlobalExit(false);
                }
              }}
              onAutoSelectFastest={async (accountId) => {
                setIsAutoSelecting(true);
                try {
                  const [next, node, ms] = await api.autoSelectFastestNode(accountId);
                  setBoot(next);
                  notify(`已切换至同组最快节点：${node}（${ms}ms）`);
                } catch (e) {
                  notify(String(e), true);
                } finally {
                  setIsAutoSelecting(false);
                }
              }}
            />
          )}

          {tab === "twoFactor" && (
            <TwoFactorTab
              items={boot.state.twoFactorItems}
              codes={totpCodes}
              accounts={boot.state.accounts}
              onImport={async (raw, issuer, label, linkedId) => {
                try {
                  const [next, added] = await api.importTwoFactor(raw, issuer, label, linkedId || null);
                  setBoot(next);
                  notify(`已成功导入 ${added} 条 2FA 密钥`);
                } catch (e) {
                  notify(String(e), true);
                  throw e;
                }
              }}
              onDelete={async (id) => {
                const next = await api.deleteTwoFactor(id);
                setBoot(next);
                notify("已删除 2FA 密钥");
              }}
              onCopyCode={(entry) => {
                const code = totpCodes[entry.id]?.code;
                if (code) {
                  navigator.clipboard.writeText(code);
                  notify(`已复制验证码：${code}`);
                }
              }}
            />
          )}

          {tab === "plugins" && (
            <PluginsTab
              plugins={boot.installedPlugins}
              nodeVersion={boot.nodeVersion}
              busyPlugin={busyPlugin}
              onToggle={async (id, enabled) => {
                try {
                  const list = await api.togglePlugin(id, enabled);
                  setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
                  notify(enabled ? "已启用插件，重启 Antigravity 生效" : "已禁用插件");
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onInstall={async (repoUrl) => {
                setBusyPlugin(repoUrl);
                try {
                  const [list, name] = await api.installPlugin(repoUrl);
                  setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
                  notify(`插件「${name}」安装成功，重启 Antigravity 生效`);
                } catch (e) {
                  notify(String(e), true);
                } finally {
                  setBusyPlugin(null);
                }
              }}
              onUninstall={async (id) => {
                try {
                  const list = await api.uninstallPlugin(id);
                  setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
                  notify("已卸载插件");
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onOpenFolder={() => api.openPluginsFolder()}
            />
          )}
        </main>
      </div>

      {/* Modals */}
      {oauthState.open && (
        <OAuthModal
          session={oauthState.session}
          targetEmail={oauthState.targetAccount?.email}
          busy={oauthState.busy}
          error={oauthState.error}
          onOpenBrowser={(u) => api.openUrl(u)}
          onCompleteManual={async (raw) => {
            setOauthState((p) => ({ ...p, busy: true, error: null }));
            try {
              const next = await api.completeManualOAuth(raw, oauthState.targetAccount?.id ?? null);
              setBoot(next);
              setOauthState({ open: false, session: null, busy: false, error: null });
              notify("已完成 Google OAuth 授权");
            } catch (e) {
              setOauthState((p) => ({ ...p, busy: false, error: String(e) }));
            }
          }}
          onClose={() => {
            api.cancelOAuth();
            setOauthState({ open: false, session: null, busy: false, error: null });
          }}
        />
      )}

      {switchAccount && (
        <SwitchLaunchModal
          account={switchAccount}
          defaultClient={settings.defaultClient}
          busy={isSwitching}
          onConfirm={(client, launch) => performSwitch(switchAccount, client, launch)}
          onClose={() => setSwitchAccount(null)}
        />
      )}

      {editAccount && (
        <EditAccountModal
          account={editAccount}
          settings={settings}
          onSave={async (updated) => {
            const next = await api.updateAccount(updated);
            setBoot(next);
            setEditAccount(null);
            notify("已保存账号配置");
          }}
          onClose={() => setEditAccount(null)}
        />
      )}

      {showBatchProxy && (
        <BatchProxyModal
          count={selectedIds.size}
          settings={settings}
          onApply={async (cfg: AccountProxyConfig) => {
            const next = await api.applyBatchProxy(Array.from(selectedIds), cfg);
            setBoot(next);
            setSelectedIds(new Set());
            setShowBatchProxy(false);
            notify("已批量更新所选账号代理配置");
          }}
          onClose={() => setShowBatchProxy(false)}
        />
      )}

      {showSettings && (
        <SettingsModal
          settings={settings}
          appVersion={boot.appVersion}
          checkingUpdate={checkingUpdate}
          onDetectPaths={() => api.detectClientPaths()}
          onCheckUpdate={async () => {
            setCheckingUpdate(true);
            try {
              const rel = await api.checkForUpdates();
              if (rel) {
                setAvailableUpdate(rel);
                setShowSettings(false);
                setShowUpdateModal(true);
              } else {
                notify(`当前已是最新版本 v${boot.appVersion}`);
              }
            } catch (e) {
              notify(String(e), true);
            } finally {
              setCheckingUpdate(false);
            }
          }}
          onSave={async (updated) => {
            try {
              const next = await api.saveSettings(updated);
              setBoot(next);
              setShowSettings(false);
              notify("应用设置已保存");
            } catch (e) {
              notify(String(e), true);
            }
          }}
          onClose={() => setShowSettings(false)}
        />
      )}

      {showUpdateModal && availableUpdate && (
        <UpdateModal
          currentVersion={boot.appVersion}
          release={availableUpdate}
          installing={installingUpdate}
          onInstall={async () => {
            setInstallingUpdate(true);
            try {
              await api.downloadAndInstallUpdate(availableUpdate);
              notify("已下载校验完成，正在启动 Windows 安装程序...");
            } catch (e) {
              notify(String(e), true);
            } finally {
              setInstallingUpdate(false);
            }
          }}
          onOpenGitHub={() => api.openUrl(availableUpdate.htmlUrl)}
          onClose={() => setShowUpdateModal(false)}
        />
      )}

      {toast && <div className={`toast ${toast.isError ? "error" : ""}`}>{toast.text}</div>}
    </div>
  );
}
