import React, { useCallback, useEffect, useMemo, useState } from "react";
import { listen } from "@tauri-apps/api/event";
import { getCurrentWindow } from "@tauri-apps/api/window";
import {
  AlertTriangle,
  ArrowDownCircle,
  BarChart3,
  CheckCircle2,
  Contrast,
  Copy as RestoreIcon,
  Minus,
  Plus,
  Puzzle,
  Radio,
  RefreshCw,
  Settings,
  ShieldCheck,
  Sparkles,
  Square as MaximizeIcon,
  Users,
  X,
  Zap,
} from "lucide-react";
import { api } from "./api";
import {
  AccountsTab,
  type AccountLayoutMode,
  type AccountQuickFilter,
  type AccountSortBy,
} from "./components/AccountsTab";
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
import { computeAdaptiveCardVars } from "./components/StudioUI";
import {
  EMPTY_TOKEN_USAGE_SNAPSHOT,
  formatCompactChinese,
  TokenUsageTab,
} from "./components/TokenUsageTab";
import { TwoFactorTab } from "./components/TwoFactorTab";
import type {
  AccountProxyConfig,
  AntigravityAccount,
  AppReleaseInfo,
  AppSettings,
  BootstrapPayload,
  InstalledPlugin,
  LocalProxyPortMapping,
  OAuthSessionInfo,
  ProxyExitInfo,
  ProxyFailoverSuggestion,
  TokenUsageDashboardSnapshot,
  TokenUsageGranularity,
  TokenUsageRangePreset,
  TokenUsageSourceFilter,
  TwoFactorCode,
  TwoFactorEntry,
} from "./types";

type TabId = "accounts" | "usage" | "proxy" | "twoFactor" | "plugins";

const safeCurrentWindow = () => {
  try {
    return getCurrentWindow();
  } catch {
    return null;
  }
};

export default function App() {
  const [boot, setBoot] = useState<BootstrapPayload | null>(null);
  const [bootError, setBootError] = useState<string | null>(null);
  const [tab, setTab] = useState<TabId>("accounts");
  const [searchText, setSearchText] = useState("");
  const [quickFilter, setQuickFilter] = useState<AccountQuickFilter>("all");
  const [sortBy, setSortBy] = useState<AccountSortBy>("default");
  const [layoutMode, setLayoutMode] = useState<AccountLayoutMode>("list");
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());
  const [refreshingIds, setRefreshingIds] = useState<Set<string>>(new Set());
  const [isRefreshingAll, setIsRefreshingAll] = useState(false);
  const [isSwitching, setIsSwitching] = useState(false);
  const [switchError, setSwitchError] = useState<string | null>(null);
  const [totpCodes, setTotpCodes] = useState<Record<string, TwoFactorCode>>({});
  const [exitInfoByAccountId, setExitInfoByAccountId] = useState<Record<string, ProxyExitInfo>>({});
  const [checkingExitIds, setCheckingExitIds] = useState<Set<string>>(new Set());
  const [globalExitInfo, setGlobalExitInfo] = useState<ProxyExitInfo | null>(null);
  const [isCheckingGlobalExit, setIsCheckingGlobalExit] = useState(false);
  const [isDownloadingKernel, setIsDownloadingKernel] = useState(false);
  const [isAutoSelecting, setIsAutoSelecting] = useState(false);
  const [failoverSuggestion, setFailoverSuggestion] = useState<ProxyFailoverSuggestion | null>(null);
  const [busyPortMappingIds, setBusyPortMappingIds] = useState<Set<string>>(new Set());
  const [exitInfoByMappingId, setExitInfoByMappingId] = useState<Record<string, ProxyExitInfo>>({});
  const [checkingExitMappingIds, setCheckingExitMappingIds] = useState<Set<string>>(new Set());
  const [portMappingErrorById, setPortMappingErrorById] = useState<Record<string, string>>({});

  // Plugin state & live log console
  const [busyPlugin, setBusyPlugin] = useState<string | null>(null);
  const [pluginLogs, setPluginLogs] = useState<string[]>([]);
  const [pluginLogTitle, setPluginLogTitle] = useState("");
  const [showPluginLogConsole, setShowPluginLogConsole] = useState(false);

  // Window maximized state
  const [isMaximized, setIsMaximized] = useState(false);

  // Custom local wallpaper data URL cache
  const [customWallpaperUrl, setCustomWallpaperUrl] = useState<string | null>(null);

  // Modals & Popovers
  const [showAppearance, setShowAppearance] = useState(false);
  const [showSettings, setShowSettings] = useState(false);
  const [showBatchProxy, setShowBatchProxy] = useState(false);
  const [showAddProxyModal, setShowAddProxyModal] = useState(false);
  const [showAdd2FAModal, setShowAdd2FAModal] = useState(false);
  const [showInstallPluginModal, setShowInstallPluginModal] = useState(false);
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

  // Local Token Usage & Client Version State
  const [tokenUsage, setTokenUsage] = useState<TokenUsageDashboardSnapshot>(
    EMPTY_TOKEN_USAGE_SNAPSHOT
  );
  const [tokenUsageRange, setTokenUsageRange] = useState<TokenUsageRangePreset>("30d");
  const [tokenUsageSource, setTokenUsageSource] = useState<TokenUsageSourceFilter>("all");
  const [tokenUsageGranularity, setTokenUsageGranularity] =
    useState<TokenUsageGranularity>("day");
  const [isLoadingTokenUsage, setIsLoadingTokenUsage] = useState(false);
  const [isCheckingClientVersions, setIsCheckingClientVersions] = useState(false);

  const [toast, setToast] = useState<{ text: string; isError: boolean } | null>(null);

  const notify = useCallback((text: string, isError = false) => {
    setToast({ text, isError });
    window.setTimeout(() => {
      setToast((prev) => (prev?.text === text ? null : prev));
    }, isError ? 4500 : 2800);
  }, []);

  const reloadBootstrap = useCallback(async () => {
    try {
      setBootError(null);
      const data = await api.getBootstrap();
      setBoot(data);
    } catch (e) {
      const msg = String(e);
      setBootError(msg);
      notify(msg, true);
    }
  }, [notify]);

  const loadTokenUsage = useCallback(
    async (
      range: TokenUsageRangePreset,
      source: TokenUsageSourceFilter,
      granularity: TokenUsageGranularity,
      forceRescan = false
    ) => {
      setIsLoadingTokenUsage(true);
      try {
        const snap = await api.getTokenUsageDashboard(range, source, granularity, forceRescan);
        setTokenUsage(snap);
      } catch {
        // read-only local scan error ignored silently on boot
      } finally {
        setIsLoadingTokenUsage(false);
      }
    },
    []
  );

  useEffect(() => {
    loadTokenUsage(tokenUsageRange, tokenUsageSource, tokenUsageGranularity, false);
  }, [tokenUsageRange, tokenUsageSource, tokenUsageGranularity, loadTokenUsage]);

  const refreshClientVersions = useCallback(async () => {
    setIsCheckingClientVersions(true);
    try {
      const versions = await api.detectClientVersions();
      setBoot((prev) => (prev ? { ...prev, clientVersions: versions } : prev));
    } catch (e) {
      notify(String(e), true);
    } finally {
      setIsCheckingClientVersions(false);
    }
  }, [notify]);

  const handleLaunchIsolatedCli = useCallback(
    async (
      account: AntigravityAccount,
      cliPath?: string | null,
      workingDir?: string | null,
      terminal?: string | null
    ) => {
      setIsSwitching(true);
      setSwitchError(null);
      try {
        await api.launchIsolatedCli(
          account.id,
          cliPath ?? null,
          workingDir ?? null,
          terminal ?? null
        );
        setSwitchAccount(null);
        notify(`已独立多开 agy CLI：${account.email}（隔离凭证，不覆盖桌面端与默认登录）`);
      } catch (e) {
        setSwitchError(String(e));
        notify(String(e), true);
      } finally {
        setIsSwitching(false);
      }
    },
    [notify]
  );

  const handleLaunchCliUpdate = useCallback(async () => {
    try {
      await api.launchCliUpdate();
      notify("已在终端中启动 agy CLI 升级 / 安装流程");
    } catch (e) {
      notify(String(e), true);
    }
  }, [notify]);

  useEffect(() => {
    reloadBootstrap();
    const win = safeCurrentWindow();
    win?.isMaximized().then(setIsMaximized).catch(() => {});

    const unlistenResize = win
      ? win.onResized(() => {
          win.isMaximized().then(setIsMaximized).catch(() => {});
        })
      : Promise.resolve(() => {});

    const unlistenPluginLog = listen<string>("plugin-log", (event) => {
      setPluginLogs((prev) => [...prev.slice(-240), event.payload]);
    }).catch(() => () => {});

    // Silent update check 4s after startup
    const t = window.setTimeout(async () => {
      try {
        const rel = await api.checkForUpdates(false);
        if (rel) {
          setAvailableUpdate(rel);
          setShowUpdateModal(true);
        }
      } catch {
        // silent
      }
    }, 4000);

    return () => {
      window.clearTimeout(t);
      unlistenResize.then((f) => f()).catch(() => {});
      unlistenPluginLog.then((f) => f()).catch(() => {});
    };
  }, [reloadBootstrap]);

  // Resolve custom wallpaper path when changed
  const bgPath = boot?.state.settings.backgroundImagePath ?? "";
  useEffect(() => {
    const trimmed = bgPath.trim();
    if (!trimmed || trimmed === "none") {
      setCustomWallpaperUrl(null);
      return;
    }
    let alive = true;
    api
      .readImageDataUrl(trimmed)
      .then((dataUrl) => {
        if (alive) setCustomWallpaperUrl(dataUrl);
      })
      .catch(() => {
        if (alive) setCustomWallpaperUrl(null);
      });
    return () => {
      alive = false;
    };
  }, [bgPath]);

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

  // 3-second live telemetry & app-only traffic sync (routes, connection counts, appTrackedBytes)
  useEffect(() => {
    if (!boot) return;
    let alive = true;
    const poll = async () => {
      try {
        const snap = await api.pollTelemetry();
        if (!alive) return;
        setBoot((prev) => {
          if (!prev) return prev;
          const updatedSources = prev.state.settings.mihomoSources.map((s) => {
            const nextBytes = snap.appTrackedBytesBySource[s.id];
            return typeof nextBytes === "number" && nextBytes !== s.appTrackedBytes
              ? { ...s, appTrackedBytes: nextBytes }
              : s;
          });
          return {
            ...prev,
            routes: snap.routes,
            antigravityRunning: snap.antigravityRunning,
            state: {
              ...prev.state,
              settings: {
                ...prev.state.settings,
                mihomoSources: updatedSources,
              },
            },
          };
        });
      } catch {
        // ignore transient poll errors
      }
    };
    const timer = window.setInterval(poll, 3000);
    return () => {
      alive = false;
      window.clearInterval(timer);
    };
  }, [Boolean(boot)]);

  // Background silent auto-refresh timer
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
      if (quickFilter === "active" && currentAccount?.id !== a.id) return false;
      if (quickFilter === "issues" && !a.disabled && !a.quotaError) return false;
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
  }, [boot, searchText, quickFilter, sortBy, currentAccount]);

  const beginOAuth = async (target?: AntigravityAccount | null) => {
    setOauthState({ open: true, targetAccount: target ?? null, session: null, busy: true, error: null });
    try {
      const session = await api.startOAuth(target?.email ?? null);
      setOauthState((prev) => ({ ...prev, session, busy: false }));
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
    setSwitchError(null);
    try {
      const outcome = await api.switchAndLaunch(account.id, client, launchAfter);
      setBoot((prev) => (prev ? { ...prev, state: outcome.state, routes: outcome.routes } : prev));
      if (outcome.failoverSuggestion) {
        setFailoverSuggestion(outcome.failoverSuggestion);
        notify(`节点 ${outcome.failoverSuggestion.failedNodeName} 异常，已自动测出最快备选节点`, true);
      } else {
        setSwitchAccount(null);
        const portHint = outcome.proxyPort ? ` · 代理 127.0.0.1:${outcome.proxyPort}` : "";
        notify(
          launchAfter
            ? `已切换并启动：${account.email}${portHint}`
            : `已切换账号凭据：${account.email}`
        );
      }
    } catch (e) {
      setSwitchError(String(e));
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

  const patchSettings = async (patch: Partial<AppSettings>, persist = true) => {
    if (!boot) return;
    const nextSettings = { ...boot.state.settings, ...patch };
    setBoot({ ...boot, state: { ...boot.state, settings: nextSettings } });
    if (!persist) return;
    try {
      const updated = await api.saveSettings(nextSettings);
      setBoot(updated);
    } catch {
      // ignore
    }
  };

  const handleInstallPluginGitHub = async (repoUrl: string, label?: string) => {
    setBusyPlugin(label ?? repoUrl);
    setPluginLogs([]);
    setPluginLogTitle(`正在安装 / 更新插件：${label ?? repoUrl}`);
    setShowPluginLogConsole(true);
    try {
      const [list, name] = await api.installPlugin(repoUrl);
      setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
      notify(`插件「${name}」安装成功，重启 Antigravity 生效`);
    } catch (e) {
      setPluginLogs((prev) => [...prev, `ERROR: ${String(e)}`]);
      notify(String(e), true);
    } finally {
      setBusyPlugin(null);
    }
  };

  const handleInstallPluginLocal = async (folderPath: string) => {
    setBusyPlugin(folderPath);
    setPluginLogs([]);
    setPluginLogTitle(`正在从本地目录安装插件`);
    setShowPluginLogConsole(true);
    try {
      const [list, name] = await api.installPluginLocal(folderPath);
      setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
      notify(`本地插件「${name}」安装成功，重启 Antigravity 生效`);
    } catch (e) {
      setPluginLogs((prev) => [...prev, `ERROR: ${String(e)}`]);
      notify(String(e), true);
    } finally {
      setBusyPlugin(null);
    }
  };

  const handleUninstallPlugin = async (plugin: InstalledPlugin, purgeData: boolean) => {
    setBusyPlugin(plugin.id);
    setPluginLogs([]);
    setPluginLogTitle(`正在卸载插件：${plugin.displayName}`);
    setShowPluginLogConsole(true);
    try {
      const list = await api.uninstallPlugin(plugin.id, purgeData);
      setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
      notify(`已卸载插件「${plugin.displayName}」`);
    } catch (e) {
      setPluginLogs((prev) => [...prev, `ERROR: ${String(e)}`]);
      notify(String(e), true);
    } finally {
      setBusyPlugin(null);
    }
  };

  if (!boot) {
    return (
      <div
        className="app-shell"
        style={{ alignItems: "center", justifyContent: "center", gap: 12, padding: 24 }}
        data-tauri-drag-region
      >
        <div className="brand-badge" style={{ width: 42, height: 42 }}>
          <Zap size={20} fill="currentColor" strokeWidth={2.5} />
        </div>
        <div style={{ color: "var(--ink-primary)", fontWeight: 700, fontSize: 15 }}>
          {bootError ? "初始化加载失败" : "正在加载哈基米账号管理助手..."}
        </div>
        {bootError && (
          <>
            <div style={{ color: "var(--coral)", fontSize: 12, maxWidth: 460, textAlign: "center" }}>
              {bootError}
            </div>
            <button className="btn btn-primary capsule" onClick={reloadBootstrap}>
              重试加载
            </button>
          </>
        )}
      </div>
    );
  }

  const { settings } = boot.state;
  const activeRoute =
    boot.routes.find((r) => currentAccount && r.routeKey === `account:${currentAccount.id}`) ||
    boot.routes[0];

  const wallpaperSrc =
    settings.backgroundImagePath === "none"
      ? null
      : settings.backgroundImagePath.trim() === ""
      ? "/default-wallpaper.jpg"
      : customWallpaperUrl ?? "/default-wallpaper.jpg";

  const hasWallpaper = wallpaperSrc !== null;
  const adaptiveVars = computeAdaptiveCardVars(settings.cardOpacity, hasWallpaper);
  const isBoundLive = Boolean(activeRoute?.isListening && boot.antigravityRunning);

  return (
    <div
      className="app-shell"
      style={
        {
          ...adaptiveVars,
          "--bg-alpha": String(Math.max(0.05, Math.min(1, settings.backgroundOpacity))),
        } as React.CSSProperties
      }
    >
      {/* Subtle Dual Ambient Glow (macOS MainView.swift parity) */}
      <div className="bg-glow-layer" />

      {/* Built-in or Custom Local Wallpaper (Zero blur, zero dark vignette washout) */}
      {wallpaperSrc && (
        <div
          className="wallpaper-layer"
          style={{
            backgroundImage: `url("${wallpaperSrc}")`,
            opacity: Math.max(0.05, Math.min(1, settings.backgroundOpacity)),
          }}
        />
      )}

      <div className="shell-foreground">
        {/* Seamless Frameless Top Floating Command Bar (1:1 macOS) */}
        <header className="topbar" data-tauri-drag-region>
          {/* Left: Brand Emblem & Optional Active Tunnel Pill */}
          <div className="brand-group" data-tauri-drag-region>
            <div className="brand-badge" data-tauri-drag-region>
              <Zap size={13} fill="currentColor" strokeWidth={2.5} />
            </div>
            <div data-tauri-drag-region>
              <div className="brand-title" data-tauri-drag-region>
                哈基米账号管理助手
              </div>
              {!settings.proxyEnabled ? (
                <div
                  className="brand-sub"
                  style={{ color: "var(--ink-muted)" }}
                  data-tauri-drag-region
                >
                  <span
                    style={{
                      width: 5,
                      height: 5,
                      borderRadius: "50%",
                      background: "currentColor",
                      display: "inline-block",
                    }}
                  />
                  代理已关 · 直连
                </div>
              ) : (
                activeRoute &&
                activeRoute.isListening && (
                  <div
                    className="brand-sub"
                    style={{ color: isBoundLive ? "var(--mint)" : "var(--amber)" }}
                    data-tauri-drag-region
                  >
                    <span
                      style={{
                        width: 5,
                        height: 5,
                        borderRadius: "50%",
                      background: isBoundLive ? "var(--mint)" : "var(--amber)",
                      display: "inline-block",
                    }}
                  />
                  代理 :{activeRoute.port}
                </div>
              ))}
            </div>
          </div>

          {/* Center: Floating Glass-Bordered Segmented Switcher */}
          <nav className="nav-pills">
            <button
              className={`nav-pill ${tab === "accounts" ? "active" : ""}`}
              onClick={() => setTab("accounts")}
            >
              <Users size={12.5} /> 账号工作台
              <span className="pill-count">{boot.state.accounts.length}</span>
            </button>
            <button
              className={`nav-pill ${tab === "usage" ? "active" : ""}`}
              onClick={() => setTab("usage")}
            >
              <BarChart3 size={12.5} /> 用量
              <span className="pill-count">
                {tokenUsage.totals.totalTokens > 0
                  ? formatCompactChinese(tokenUsage.totals.totalTokens)
                  : "本地"}
              </span>
            </button>
            <button
              className={`nav-pill ${tab === "proxy" ? "active" : ""}`}
              onClick={() => setTab("proxy")}
            >
              <Radio size={12.5} /> 代理
              <span className="pill-count">
                {boot.mihomoStatus.isInstalled ? settings.mihomoSources.length : "未装"}
              </span>
            </button>
            <button
              className={`nav-pill ${tab === "twoFactor" ? "active" : ""}`}
              onClick={() => setTab("twoFactor")}
            >
              <ShieldCheck size={12.5} /> 2FA 验证
              <span className="pill-count">{boot.state.twoFactorItems.length}</span>
            </button>
            <button
              className={`nav-pill ${tab === "plugins" ? "active" : ""}`}
              onClick={() => setTab("plugins")}
            >
              <Puzzle size={12.5} /> 插件管理
              <span className="pill-count">{boot.installedPlugins.length}</span>
            </button>
          </nav>

          {/* Right: Contextual Actions per Tab + Appearance Popover + Settings + Window Controls */}
          <div className="topbar-right">
            {tab === "accounts" && (
              <>
                <button
                  className="btn-icon sz-30"
                  title="刷新全部账号配额"
                  disabled={isRefreshingAll}
                  onClick={() => refreshAll(false)}
                >
                  <RefreshCw size={13} className={isRefreshingAll ? "spin" : ""} />
                </button>
                <button className="btn btn-primary capsule" onClick={() => beginOAuth(null)}>
                  <Plus size={12.5} strokeWidth={2.8} /> 添加账号
                </button>
              </>
            )}

            {tab === "usage" && (
              <button
                className="btn-icon sz-30"
                title="重新扫描本地 Antigravity 与 agy CLI 用量日志"
                disabled={isLoadingTokenUsage}
                onClick={() =>
                  loadTokenUsage(tokenUsageRange, tokenUsageSource, tokenUsageGranularity, true)
                }
              >
                <RefreshCw size={13} className={isLoadingTokenUsage ? "spin" : ""} />
              </button>
            )}

            {tab === "proxy" && (
              <button
                className="btn btn-primary capsule"
                disabled={!boot.mihomoStatus.isInstalled}
                onClick={() => setShowAddProxyModal(true)}
                title={!boot.mihomoStatus.isInstalled ? "请先安装 Mihomo 内核" : "添加代理订阅"}
              >
                <Plus size={12.5} strokeWidth={2.8} /> 添加订阅
              </button>
            )}

            {tab === "twoFactor" && (
              <button
                className="btn btn-primary capsule"
                onClick={() => setShowAdd2FAModal(true)}
              >
                <Plus size={12.5} strokeWidth={2.8} /> 添加 2FA
              </button>
            )}

            {tab === "plugins" && (
              <>
                <button
                  className="btn-icon sz-30"
                  title="重新扫描 ~/.gemini/config/plugins"
                  onClick={async () => {
                    const list = await api.refreshPlugins();
                    setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
                    notify("已重新扫描插件目录");
                  }}
                >
                  <RefreshCw size={13} />
                </button>
                <button
                  className="btn btn-primary capsule"
                  disabled={busyPlugin !== null}
                  onClick={() => setShowInstallPluginModal(true)}
                >
                  <Plus size={12.5} strokeWidth={2.8} /> 安装插件
                </button>
              </>
            )}

            {availableUpdate && (
              <button
                className="btn btn-mint capsule mono"
                style={{ padding: "5px 9px", fontSize: 11 }}
                title={`发现新版本 ${availableUpdate.tagName}，点击查看更新`}
                onClick={() => setShowUpdateModal(true)}
              >
                <ArrowDownCircle size={12.5} /> v{availableUpdate.version}
              </button>
            )}

            {/* Desktop & agy CLI Version Status Pill */}
            {(() => {
              const cv = boot.clientVersions;
              const desktopText = cv.desktopVersion
                ? `桌面版 v${cv.desktopVersion}`
                : cv.desktopInstalled
                ? "桌面版已装"
                : "桌面版未装";
              const warn = !cv.desktopInstalled || cv.cliNeedsUpgrade;
              const tooltip =
                `Antigravity 桌面版：${cv.desktopVersion ? `v${cv.desktopVersion}` : cv.desktopInstalled ? "已安装" : "未检测到"}\n` +
                `agy CLI：${cv.cliVersion ? `v${cv.cliVersion}` : cv.cliInstalled ? "已安装" : "未检测到"}` +
                (cv.cliNeedsUpgrade
                  ? "\n⚠ 统一授权要求 agy ≥ v1.5.28，点击打开设置一键升级"
                  : "\n点击打开设置管理客户端路径与版本");
              return (
                <button
                  className="btn capsule mono"
                  style={{
                    padding: "5px 9px",
                    fontSize: 10.5,
                    background: warn
                      ? "rgba(250, 168, 37, 0.14)"
                      : "rgba(56, 189, 248, 0.14)",
                    border: `1px solid ${
                      warn ? "rgba(250, 168, 37, 0.42)" : "rgba(56, 189, 248, 0.42)"
                    }`,
                    color: warn ? "var(--amber)" : "var(--sky)",
                  }}
                  title={tooltip}
                  onClick={() => setShowSettings(true)}
                >
                  <span
                    style={{
                      width: 6,
                      height: 6,
                      borderRadius: "50%",
                      background: warn ? "var(--amber)" : "var(--mint)",
                      display: "inline-block",
                    }}
                  />
                  {desktopText}
                </button>
              );
            })()}

            <button
              className={`btn capsule ${settings.proxyEnabled ? "btn-mint" : "btn-secondary"}`}
              style={{ padding: "5px 10px", fontSize: 11 }}
              title={
                settings.proxyEnabled
                  ? "全局代理已开启：点击关闭（启动 Antigravity / agy CLI 将不走代理）"
                  : "全局代理已关闭：启动不走代理，点击开启"
              }
              onClick={async () => {
                const nextEnabled = !settings.proxyEnabled;
                await patchSettings({ proxyEnabled: nextEnabled }, true);
                notify(
                  nextEnabled
                    ? "已开启全局代理"
                    : "已关闭全局代理：后续启动 Antigravity / agy CLI 将不走代理"
                );
              }}
            >
              {settings.proxyEnabled ? "● 代理开" : "○ 代理关"}
            </button>

            <button
              className="btn-icon sz-30"
              title="快捷调节壁纸与卡片透明度"
              onClick={() => setShowAppearance((v) => !v)}
            >
              <Contrast size={13.5} />
            </button>

            <button
              className="btn-icon sz-30"
              title="应用设置（启动路径、壁纸与代理）"
              onClick={() => setShowSettings(true)}
            >
              <Settings size={13.5} />
            </button>

            {/* Quick Appearance Popover (1:1 macOS MainView.swift) */}
            {showAppearance && (
              <div className="popover" onClick={(e) => e.stopPropagation()}>
                <div style={{ display: "flex", alignItems: "center", gap: 6 }}>
                  <Sparkles size={14} color="#ff6f30" />
                  <span style={{ fontWeight: 700, fontSize: 13 }}>外观与透明度</span>
                  <div style={{ flex: 1 }} />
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
                    onClick={() => {
                      setShowAppearance(false);
                      setShowSettings(true);
                    }}
                  >
                    换壁纸
                  </button>
                </div>

                {hasWallpaper ? (
                  <div style={{ display: "flex", flexDirection: "column", gap: 5 }}>
                    <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11.5 }}>
                      <span style={{ color: "var(--ink-secondary)" }}>背景壁纸不透明度</span>
                      <span className="mono" style={{ color: "var(--amber)", fontWeight: 600 }}>
                        {Math.round(settings.backgroundOpacity * 100)}%
                      </span>
                    </div>
                    <input
                      type="range"
                      className="studio-slider"
                      min={0.05}
                      max={1}
                      step={0.01}
                      value={settings.backgroundOpacity}
                      onChange={(e) =>
                        patchSettings({ backgroundOpacity: Number(e.target.value) }, false)
                      }
                      onMouseUp={(e) =>
                        patchSettings({
                          backgroundOpacity: Number((e.target as HTMLInputElement).value),
                        })
                      }
                    />
                  </div>
                ) : (
                  <div style={{ fontSize: 11.5, color: "var(--ink-muted)", lineHeight: 1.5 }}>
                    当前已关闭壁纸（纯色暗黑模式），可在「设置」中恢复默认壁纸或选择自定义图片。
                  </div>
                )}

                <div style={{ display: "flex", flexDirection: "column", gap: 5 }}>
                  <div style={{ display: "flex", justifyContent: "space-between", fontSize: 11.5 }}>
                    <span style={{ color: "var(--ink-secondary)" }}>卡片与顶栏不透明度</span>
                    <span className="mono" style={{ color: "var(--mint)", fontWeight: 600 }}>
                      {Math.round(settings.cardOpacity * 100)}%
                    </span>
                  </div>
                  <input
                    type="range"
                    className="studio-slider mint"
                    min={0.25}
                    max={1}
                    step={0.01}
                    value={settings.cardOpacity}
                    onChange={(e) => patchSettings({ cardOpacity: Number(e.target.value) }, false)}
                    onMouseUp={(e) =>
                      patchSettings({
                        cardOpacity: Number((e.target as HTMLInputElement).value),
                      })
                    }
                  />
                </div>

                {/* 3 Presets: 通透 / 均衡 / 深邃 */}
                <div style={{ display: "flex", gap: 6 }}>
                  {(
                    [
                      ["通透", 0.78, 0.56],
                      ["均衡", 0.55, 0.78],
                      ["深邃", 0.32, 0.94],
                    ] as [string, number, number][]
                  ).map(([label, bg, card]) => (
                    <button
                      key={label}
                      className="btn btn-secondary compact"
                      style={{ flex: 1, fontSize: 11 }}
                      onClick={() => patchSettings({ backgroundOpacity: bg, cardOpacity: card })}
                    >
                      {label}
                    </button>
                  ))}
                </div>
              </div>
            )}

            {/* Windows Frameless Caption Controls */}
            <div className="win-divider" />
            <div className="win-controls">
              <button
                className="win-btn"
                title="最小化"
                onClick={() => safeCurrentWindow()?.minimize()}
              >
                <Minus size={13} />
              </button>
              <button
                className="win-btn"
                title={isMaximized ? "还原窗口" : "最大化"}
                onClick={() => safeCurrentWindow()?.toggleMaximize()}
              >
                {isMaximized ? <RestoreIcon size={11.5} /> : <MaximizeIcon size={11.5} />}
              </button>
              <button
                className="win-btn close"
                title="关闭窗口"
                onClick={() => safeCurrentWindow()?.close()}
              >
                <X size={14} />
              </button>
            </div>
          </div>
        </header>

        {/* Main Scroll Area */}
        <main
          className="content-scroll"
          onClick={() => showAppearance && setShowAppearance(false)}
        >
          {tab === "accounts" && (
            <AccountsTab
              totalAccountCount={boot.state.accounts.length}
              accounts={filteredAccounts}
              currentAccount={currentAccount}
              settings={settings}
              routes={boot.routes}
              twoFactorItems={boot.state.twoFactorItems}
              totpCodes={totpCodes}
              exitInfoByAccountId={exitInfoByAccountId}
              checkingExitIds={checkingExitIds}
              refreshingIds={refreshingIds}
              isRefreshingAll={isRefreshingAll}
              selectedIds={selectedIds}
              searchText={searchText}
              onSearchTextChange={setSearchText}
              quickFilter={quickFilter}
              onQuickFilterChange={setQuickFilter}
              sortBy={sortBy}
              onSortByChange={setSortBy}
              layoutMode={layoutMode}
              onLayoutModeChange={setLayoutMode}
              recommendedBest={boot.recommendedBest}
              failoverSuggestion={failoverSuggestion}
              isSwitching={isSwitching}
              antigravityRunning={boot.antigravityRunning}
              tokenUsage={tokenUsage}
              tokenUsageRange={tokenUsageRange}
              isLoadingTokenUsage={isLoadingTokenUsage}
              onChangeTokenUsageRange={(r) => setTokenUsageRange(r)}
              onRefreshTokenUsage={() =>
                loadTokenUsage(tokenUsageRange, tokenUsageSource, tokenUsageGranularity, true)
              }
              onOpenTokenUsageDetails={() => setTab("usage")}
              onToggleSelect={(id) =>
                setSelectedIds((prev) => {
                  const n = new Set(prev);
                  if (n.has(id)) n.delete(id);
                  else n.add(id);
                  return n;
                })
              }
              onToggleSelectAll={() =>
                setSelectedIds((prev) => {
                  const visibleIds = filteredAccounts.map((a) => a.id);
                  const allIn =
                    visibleIds.length > 0 && visibleIds.every((id) => prev.has(id));
                  const next = new Set(prev);
                  if (allIn) visibleIds.forEach((id) => next.delete(id));
                  else visibleIds.forEach((id) => next.add(id));
                  return next;
                })
              }
              onClearSelection={() => setSelectedIds(new Set())}
              onOpenBatchProxy={() => setShowBatchProxy(true)}
              onRefreshAccount={refreshOne}
              onRefreshSelected={() => refreshAll(true)}
              onOpenSwitch={(acc) => {
                setSwitchError(null);
                setSwitchAccount(acc);
              }}
              onQuickLaunch={(acc, client) => performSwitch(acc, client, true)}
              onIsolatedCli={(acc) => handleLaunchIsolatedCli(acc)}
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
                      ? `出口地区 ${info.flagEmoji} ${info.countryName} (${info.ip}) 可能受限`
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
                const cmd = `$env:http_proxy="socks5h://127.0.0.1:${port}"; $env:https_proxy="http://127.0.0.1:${port}"; $env:all_proxy="socks5h://127.0.0.1:${port}"; $env:no_proxy="127.0.0.1,127.0.0.0/8,localhost,::1,::1/128"`;
                navigator.clipboard.writeText(cmd);
                notify(`已复制 PowerShell 代理命令（127.0.0.1:${port}）`);
              }}
              onSetAutoRefresh={(mins) => {
                patchSettings({ autoRefreshMinutes: mins });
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
              onImportAccounts={async () => {
                try {
                  const res = await api.importAccountsFromFiles();
                  if (res.cancelled) return;
                  setBoot(res.bootstrap);
                  if (res.added > 0 || res.updated > 0 || res.twoFactorAdded > 0) {
                    const tfaHint = res.twoFactorAdded > 0 ? `，2FA +${res.twoFactorAdded}` : "";
                    notify(`导入完成：新增 ${res.added} 个，更新 ${res.updated} 个账号${tfaHint}`);
                  } else if (res.errors.length > 0) {
                    notify(`导入失败：${res.errors[0]}`, true);
                  } else {
                    notify("所选文件中没有新的账号或 2FA 数据");
                  }
                } catch (e) {
                  notify(`导入账号失败：${String(e)}`, true);
                }
              }}
              onExportAccounts={async (onlySelected) => {
                try {
                  const ids = onlySelected ? Array.from(selectedIds) : [];
                  const res = await api.exportAccountsToFile(ids);
                  if (res.cancelled) return;
                  const modeText = onlySelected && ids.length > 0 ? "批量导出" : "导出";
                  notify(`已${modeText} ${res.count} 个账号至 ${res.fileName}`);
                } catch (e) {
                  notify(`导出账号失败：${String(e)}`, true);
                }
              }}
            />
          )}

          {tab === "usage" && (
            <TokenUsageTab
              snapshot={tokenUsage}
              range={tokenUsageRange}
              sourceFilter={tokenUsageSource}
              granularity={tokenUsageGranularity}
              loading={isLoadingTokenUsage}
              onChangeRange={(r) => setTokenUsageRange(r)}
              onChangeSource={(s) => setTokenUsageSource(s)}
              onChangeGranularity={(g) => setTokenUsageGranularity(g)}
              onRefresh={() =>
                loadTokenUsage(tokenUsageRange, tokenUsageSource, tokenUsageGranularity, true)
              }
            />
          )}

          {tab === "proxy" && (
            <ProxyTab
              settings={settings}
              accounts={boot.state.accounts}
              currentAccount={currentAccount}
              mihomoStatus={boot.mihomoStatus}
              routes={boot.routes}
              globalExitInfo={globalExitInfo}
              exitInfoByMappingId={exitInfoByMappingId}
              checkingExitMappingIds={checkingExitMappingIds}
              busyPortMappingIds={busyPortMappingIds}
              portMappingErrorById={portMappingErrorById}
              isDownloadingKernel={isDownloadingKernel}
              isCheckingGlobalExit={isCheckingGlobalExit}
              isAutoSelecting={isAutoSelecting}
              showAddModal={showAddProxyModal}
              onSetShowAddModal={setShowAddProxyModal}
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
              onImportLocalKernel={async () => {
                try {
                  const picked = await api.pickFile(
                    "选择 Mihomo 官方压缩包 (.zip / .gz) 或 mihomo.exe",
                    "Mihomo 内核文件",
                    ["exe", "zip", "gz"]
                  );
                  if (!picked) return;
                  const status = await api.importLocalMihomoKernel(picked);
                  setBoot((prev) => (prev ? { ...prev, mihomoStatus: status } : prev));
                  notify("本地 Mihomo 内核导入成功");
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onRefreshKernelStatus={async () => {
                try {
                  const status = await api.refreshMihomoStatus();
                  setBoot((prev) => (prev ? { ...prev, mihomoStatus: status } : prev));
                  notify(status.isInstalled ? `已检测到 Mihomo ${status.version ?? ""}` : "未检测到 Mihomo 内核");
                } catch (e) {
                  notify(String(e), true);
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
              onResetSourceAppTraffic={async (sourceId) => {
                try {
                  const next = await api.resetSourceAppTraffic(sourceId);
                  setBoot(next);
                  notify("已清零该订阅的本工具流量统计");
                } catch (e) {
                  notify(String(e), true);
                }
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
              onTestNodesBatch={async (sourceId, nodeNames, label) => {
                if (nodeNames.length === 0) return;
                notify(`开始测速「${label}」（共 ${nodeNames.length} 个节点）...`);
                try {
                  const next = await api.testMihomoNodesBatch(sourceId, nodeNames);
                  setBoot(next);
                  notify(`已完成「${label}」全部节点测速`);
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onSetGlobalNode={async (sourceId, nodeName) => {
                const next = await api.setGlobalMihomoNode(sourceId, nodeName);
                setBoot(next);
                notify(
                  nodeName ? `已将 ${nodeName} 设为全局默认出口` : "已清除全局默认出口（跟随系统网络）"
                );
              }}
              onAssignNodeToAccounts={async (accountIds, sourceId, nodeName, alsoSetGlobal) => {
                let nextBoot = boot;
                if (accountIds.length > 0) {
                  nextBoot = await api.applyBatchProxy(accountIds, {
                    mode: "mihomoNode",
                    mihomoSourceId: sourceId,
                    mihomoNodeName: nodeName,
                  });
                }
                if (alsoSetGlobal) {
                  nextBoot = await api.setGlobalMihomoNode(sourceId, nodeName);
                }
                setBoot(nextBoot);
                notify(
                  accountIds.length > 0
                    ? `已将「${nodeName}」分配给 ${accountIds.length} 个账号${alsoSetGlobal ? "并设为全局默认" : ""}`
                    : `已将「${nodeName}」设为全局默认出口`
                );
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
              onAddOrStartPortMapping={async (sourceId, nodeName) => {
                try {
                  const [next, mapping] = await api.addOrStartPortMapping(sourceId, nodeName);
                  setBoot(next);
                  setPortMappingErrorById((prev) => {
                    const cp = { ...prev };
                    delete cp[mapping.id];
                    return cp;
                  });
                  const socksUrl = `socks5://127.0.0.1:${mapping.port}`;
                  navigator.clipboard.writeText(socksUrl);
                  notify(`已映射 ${nodeName} → 127.0.0.1:${mapping.port}，并复制 Socks5 地址`);
                } catch (e) {
                  notify(`启动端口映射失败：${String(e)}`, true);
                }
              }}
              onTogglePortMapping={async (mapping: LocalProxyPortMapping, enabled: boolean) => {
                setBusyPortMappingIds((s) => new Set(s).add(mapping.id));
                try {
                  const next = await api.togglePortMapping(mapping.id, enabled);
                  setBoot(next);
                  setPortMappingErrorById((prev) => {
                    const cp = { ...prev };
                    delete cp[mapping.id];
                    return cp;
                  });
                  notify(
                    enabled
                      ? `已启动本地代理端口 127.0.0.1:${mapping.port}`
                      : `已停用本地代理端口 127.0.0.1:${mapping.port}`
                  );
                } catch (e) {
                  setPortMappingErrorById((prev) => ({ ...prev, [mapping.id]: String(e) }));
                  notify(String(e), true);
                } finally {
                  setBusyPortMappingIds((s) => {
                    const n = new Set(s);
                    n.delete(mapping.id);
                    return n;
                  });
                }
              }}
              onUpdatePortMapping={async (mapping, newPort, newLabel) => {
                setBusyPortMappingIds((s) => new Set(s).add(mapping.id));
                try {
                  const next = await api.updatePortMapping(mapping.id, newPort, newLabel);
                  setBoot(next);
                  setPortMappingErrorById((prev) => {
                    const cp = { ...prev };
                    delete cp[mapping.id];
                    return cp;
                  });
                  notify(`已更新端口映射为 127.0.0.1:${newPort}`);
                } catch (e) {
                  setPortMappingErrorById((prev) => ({ ...prev, [mapping.id]: String(e) }));
                  notify(String(e), true);
                  throw e;
                } finally {
                  setBusyPortMappingIds((s) => {
                    const n = new Set(s);
                    n.delete(mapping.id);
                    return n;
                  });
                }
              }}
              onDeletePortMapping={async (mapping) => {
                try {
                  const next = await api.deletePortMapping(mapping.id);
                  setBoot(next);
                  setExitInfoByMappingId((prev) => {
                    const cp = { ...prev };
                    delete cp[mapping.id];
                    return cp;
                  });
                  setPortMappingErrorById((prev) => {
                    const cp = { ...prev };
                    delete cp[mapping.id];
                    return cp;
                  });
                  notify(`已移除端口映射 127.0.0.1:${mapping.port}`);
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onCheckPortMappingExit={async (mapping) => {
                setCheckingExitMappingIds((s) => new Set(s).add(mapping.id));
                try {
                  const info = await api.checkPortMappingExitIp(mapping.id);
                  setExitInfoByMappingId((prev) => ({ ...prev, [mapping.id]: info }));
                  notify(
                    info.isRestrictedRegion
                      ? `端口 :${mapping.port} 出口 ${info.flagEmoji} ${info.countryName}（${info.ip}）可能受限`
                      : `端口 :${mapping.port} 出口验真：${info.compactBadge}`,
                    info.isRestrictedRegion
                  );
                } catch (e) {
                  notify(`端口 :${mapping.port} ${String(e)}`, true);
                } finally {
                  setCheckingExitMappingIds((s) => {
                    const n = new Set(s);
                    n.delete(mapping.id);
                    return n;
                  });
                }
              }}
              onCopyBitBrowserProxy={(mapping, scheme) => {
                const value =
                  scheme === "http"
                    ? `http://127.0.0.1:${mapping.port}`
                    : `socks5://127.0.0.1:${mapping.port}`;
                navigator.clipboard.writeText(value);
                notify(`已复制 ${value}（可直接粘贴至比特浏览器「代理主机」框）`);
              }}
              onCopyAllEnabledPortMappings={() => {
                const active = (settings.localPortMappings ?? []).filter((m) => m.enabled);
                if (active.length === 0) {
                  notify("暂无已启用的本地端口映射", true);
                  return;
                }
                const text = active.map((m) => `socks5://127.0.0.1:${m.port}`).join("\n");
                navigator.clipboard.writeText(text);
                notify(`已批量复制 ${active.length} 条 Socks5 代理地址`);
              }}
            />
          )}

          {tab === "twoFactor" && (
            <TwoFactorTab
              items={boot.state.twoFactorItems}
              codes={totpCodes}
              accounts={boot.state.accounts}
              showAddModal={showAdd2FAModal}
              onSetShowAddModal={setShowAdd2FAModal}
              onImport={async (raw, issuer, label, linkedId) => {
                try {
                  const [next, added] = await api.importTwoFactor(
                    raw,
                    issuer,
                    label,
                    linkedId || null
                  );
                  setBoot(next);
                  notify(`已成功导入 ${added} 条 2FA 密钥`);
                } catch (e) {
                  notify(String(e), true);
                  throw e;
                }
              }}
              onSaveEntry={async (entry) => {
                const next = await api.saveTwoFactor(entry);
                setBoot(next);
                notify("已保存 2FA 验证器");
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
              onNotify={notify}
            />
          )}

          {tab === "plugins" && (
            <PluginsTab
              plugins={boot.installedPlugins}
              nodeVersion={boot.nodeVersion}
              busyPlugin={busyPlugin}
              pluginLogs={pluginLogs}
              pluginLogTitle={pluginLogTitle}
              showLogConsole={showPluginLogConsole}
              showInstallModal={showInstallPluginModal}
              onSetShowLogConsole={setShowPluginLogConsole}
              onSetShowInstallModal={setShowInstallPluginModal}
              onRefreshPlugins={async () => {
                const list = await api.refreshPlugins();
                setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
                notify("已刷新已安装插件列表");
              }}
              onToggle={async (id, enabled) => {
                try {
                  const list = await api.togglePlugin(id, enabled);
                  setBoot((prev) => (prev ? { ...prev, installedPlugins: list } : prev));
                  notify(enabled ? "已启用插件，重启 Antigravity 生效" : "已禁用插件");
                } catch (e) {
                  notify(String(e), true);
                }
              }}
              onInstallGitHub={handleInstallPluginGitHub}
              onInstallLocal={handleInstallPluginLocal}
              onUninstall={handleUninstallPlugin}
              onOpenFolder={() => api.openPluginsFolder()}
              onOpenPath={(p) => api.openPath(p)}
              onOpenUrl={(u) => api.openUrl(u)}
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
          settings={settings}
          busy={isSwitching}
          error={switchError}
          onSavePaths={(patch) => patchSettings(patch, true)}
          onDetectPaths={() => api.detectClientPaths()}
          onConfirm={(client, launch) => performSwitch(switchAccount, client, launch)}
          onConfirmIsolatedCli={(cliPath, workDir, terminal) =>
            handleLaunchIsolatedCli(switchAccount, cliPath, workDir, terminal)
          }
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
          clientVersions={boot.clientVersions}
          checkingClientVersions={isCheckingClientVersions}
          onRefreshClientVersions={refreshClientVersions}
          onLaunchCliUpdate={handleLaunchCliUpdate}
          availableUpdate={availableUpdate}
          checkingUpdate={checkingUpdate}
          onLivePreviewAppearance={(patch) => patchSettings(patch, false)}
          onDetectPaths={() => api.detectClientPaths()}
          onCheckUpdate={async () => {
            setCheckingUpdate(true);
            try {
              const rel = await api.checkForUpdates(true);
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
          onOpenUpdateModal={() => setShowUpdateModal(true)}
          onOpenReleases={() =>
            api.openUrl("https://github.com/xaiojie/hakimi-account-manager/releases")
          }
          onSave={async (nextSettings) => {
            try {
              const updated = await api.saveSettings(nextSettings);
              setBoot(updated);
              setShowSettings(false);
              notify("设置已保存");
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
              notify("安装包已下载并校验完成，正在启动安装向导...");
              setShowUpdateModal(false);
            } catch (e) {
              notify(String(e), true);
            } finally {
              setInstallingUpdate(false);
            }
          }}
          onSkipVersion={async () => {
            const next = await api.skipUpdateVersion(availableUpdate.version);
            setBoot(next);
            setAvailableUpdate(null);
            setShowUpdateModal(false);
            notify(`已跳过版本 ${availableUpdate.tagName}`);
          }}
          onOpenGitHub={() => api.openUrl(availableUpdate.htmlUrl)}
          onClose={() => setShowUpdateModal(false)}
        />
      )}

      {/* Toast Banner (1:1 macOS Capsule Toast) */}
      {toast && (
        <div className={`toast ${toast.isError ? "error" : ""}`}>
          {toast.isError ? (
            <AlertTriangle size={14} color="#f5505b" style={{ flexShrink: 0 }} />
          ) : (
            <CheckCircle2 size={14} color="#2dd4a7" style={{ flexShrink: 0 }} />
          )}
          <span>{toast.text}</span>
        </div>
      )}
    </div>
  );
}
