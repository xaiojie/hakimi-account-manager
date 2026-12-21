import { invoke } from "@tauri-apps/api/core";
import type {
  AccountProxyConfig,
  AntigravityAccount,
  AppReleaseInfo,
  AppSettings,
  BootstrapPayload,
  ClientVersionStatus,
  ExportAccountsResult,
  ImportAccountsResult,
  InstalledPlugin,
  LocalProxyPortMapping,
  MihomoEngineStatus,
  OAuthSessionInfo,
  ProxyExitInfo,
  SwitchOutcome,
  TelemetrySnapshot,
  TokenUsageDashboardSnapshot,
  TokenUsageGranularity,
  TokenUsageRangePreset,
  TokenUsageSourceFilter,
  TwoFactorCode,
  TwoFactorEntry,
} from "./types";

export const api = {
  getBootstrap: () => invoke<BootstrapPayload>("get_bootstrap"),
  pollTelemetry: () => invoke<TelemetrySnapshot>("poll_telemetry"),
  detectClientPaths: () => invoke<[string | null, string | null]>("detect_client_paths"),
  saveSettings: (settings: AppSettings) =>
    invoke<BootstrapPayload>("save_settings", { settings }),
  updateAccount: (account: AntigravityAccount) =>
    invoke<BootstrapPayload>("update_account", { account }),
  deleteAccount: (accountId: string) =>
    invoke<BootstrapPayload>("delete_account", { accountId }),
  applyBatchProxy: (accountIds: string[], proxyConfig: AccountProxyConfig) =>
    invoke<BootstrapPayload>("apply_batch_proxy", { accountIds, proxyConfig }),

  startOAuth: (expectedEmail?: string | null) =>
    invoke<OAuthSessionInfo>("start_oauth", { expectedEmail: expectedEmail ?? null }),
  waitOAuth: (reauthorizeAccountId?: string | null) =>
    invoke<BootstrapPayload>("wait_oauth", {
      reauthorizeAccountId: reauthorizeAccountId ?? null,
    }),
  completeManualOAuth: (callbackInput: string, reauthorizeAccountId?: string | null) =>
    invoke<BootstrapPayload>("complete_manual_oauth", {
      callbackInput,
      reauthorizeAccountId: reauthorizeAccountId ?? null,
    }),
  cancelOAuth: () => invoke<void>("cancel_oauth"),

  switchAndLaunch: (accountId: string, client: string, launchAfterSwitch: boolean) =>
    invoke<SwitchOutcome>("switch_and_launch", {
      accountId,
      client,
      launchAfterSwitch,
    }),
  refreshAccountQuota: (accountId: string) =>
    invoke<BootstrapPayload>("refresh_account_quota", { accountId }),
  buildCliCommand: (
    accountId: string,
    cliPath?: string | null,
    workingDir?: string | null
  ) =>
    invoke<string>("build_cli_command", {
      accountId,
      cliPath: cliPath ?? null,
      workingDir: workingDir ?? null,
    }),
  buildIsolatedCliCommand: (
    accountId: string,
    cliPath?: string | null,
    workingDir?: string | null
  ) =>
    invoke<string>("build_isolated_cli_command", {
      accountId,
      cliPath: cliPath ?? null,
      workingDir: workingDir ?? null,
    }),
  launchIsolatedCli: (
    accountId: string,
    cliPath?: string | null,
    workingDir?: string | null,
    terminal?: string | null
  ) =>
    invoke<string>("launch_isolated_cli", {
      accountId,
      cliPath: cliPath ?? null,
      workingDir: workingDir ?? null,
      terminal: terminal ?? null,
    }),
  getTokenUsageDashboard: (
    range: TokenUsageRangePreset,
    sourceFilter: TokenUsageSourceFilter,
    granularity: TokenUsageGranularity,
    forceRescan = false
  ) =>
    invoke<TokenUsageDashboardSnapshot>("get_token_usage_dashboard", {
      range,
      sourceFilter,
      granularity,
      forceRescan,
    }),
  detectClientVersions: () => invoke<ClientVersionStatus>("detect_client_versions_cmd"),
  launchCliUpdate: () => invoke<void>("launch_cli_update"),

  downloadMihomoKernel: () => invoke<MihomoEngineStatus>("download_mihomo_kernel"),
  importLocalMihomoKernel: (path: string) =>
    invoke<MihomoEngineStatus>("import_local_mihomo_kernel", { path }),
  refreshMihomoStatus: () => invoke<MihomoEngineStatus>("refresh_mihomo_status"),
  testMihomoNodesBatch: (sourceId: string, nodeNames: string[]) =>
    invoke<BootstrapPayload>("test_mihomo_nodes_batch", { sourceId, nodeNames }),
  addMihomoSubscription: (input: string, customName?: string | null) =>
    invoke<BootstrapPayload>("add_mihomo_subscription", {
      input,
      customName: customName ?? null,
    }),
  refreshMihomoSource: (sourceId: string) =>
    invoke<BootstrapPayload>("refresh_mihomo_source", { sourceId }),
  deleteMihomoSource: (sourceId: string) =>
    invoke<BootstrapPayload>("delete_mihomo_source", { sourceId }),
  testMihomoNodeDelay: (sourceId: string, nodeName: string) =>
    invoke<number>("test_mihomo_node_delay", { sourceId, nodeName }),
  setGlobalMihomoNode: (sourceId?: string | null, nodeName?: string | null) =>
    invoke<BootstrapPayload>("set_global_mihomo_node", {
      sourceId: sourceId ?? null,
      nodeName: nodeName ?? null,
    }),
  checkExitIp: (accountId?: string | null) =>
    invoke<ProxyExitInfo>("check_exit_ip", { accountId: accountId ?? null }),
  autoSelectFastestNode: (accountId: string) =>
    invoke<[BootstrapPayload, string, number]>("auto_select_fastest_node", {
      accountId,
    }),

  addOrStartPortMapping: (
    sourceId: string,
    nodeName: string,
    preferredPort?: number | null,
    label?: string | null
  ) =>
    invoke<[BootstrapPayload, LocalProxyPortMapping]>("add_or_start_port_mapping", {
      sourceId,
      nodeName,
      preferredPort: preferredPort ?? null,
      label: label ?? null,
    }),
  togglePortMapping: (mappingId: string, enabled: boolean) =>
    invoke<BootstrapPayload>("toggle_port_mapping", { mappingId, enabled }),
  updatePortMapping: (mappingId: string, newPort: number, newLabel: string) =>
    invoke<BootstrapPayload>("update_port_mapping", { mappingId, newPort, newLabel }),
  deletePortMapping: (mappingId: string) =>
    invoke<BootstrapPayload>("delete_port_mapping", { mappingId }),
  checkPortMappingExitIp: (mappingId: string) =>
    invoke<ProxyExitInfo>("check_port_mapping_exit_ip", { mappingId }),
  resetSourceAppTraffic: (sourceId: string) =>
    invoke<BootstrapPayload>("reset_source_app_traffic", { sourceId }),

  exportAccountsToFile: (accountIds: string[]) =>
    invoke<ExportAccountsResult>("export_accounts_to_file", { accountIds }),
  importAccountsFromFiles: () =>
    invoke<ImportAccountsResult>("import_accounts_from_files"),

  generateAllTotpCodes: () => invoke<TwoFactorCode[]>("generate_all_totp_codes"),
  previewTotp: (secret: string, digits: number, period: number, algorithm: string) =>
    invoke<TwoFactorCode | null>("preview_totp", { secret, digits, period, algorithm }),
  exportTotpUri: (entryId: string) => invoke<string>("export_totp_uri", { entryId }),
  importTwoFactor: (
    rawInput: string,
    defaultIssuer: string,
    defaultLabel: string,
    linkedAccountId?: string | null
  ) =>
    invoke<[BootstrapPayload, number]>("import_two_factor", {
      rawInput,
      defaultIssuer,
      defaultLabel,
      linkedAccountId: linkedAccountId ?? null,
    }),
  deleteTwoFactor: (entryId: string) =>
    invoke<BootstrapPayload>("delete_two_factor", { entryId }),
  saveTwoFactor: (entry: TwoFactorEntry) =>
    invoke<BootstrapPayload>("save_two_factor", { entry }),

  refreshPlugins: () => invoke<InstalledPlugin[]>("refresh_plugins"),
  togglePlugin: (pluginId: string, enabled: boolean) =>
    invoke<InstalledPlugin[]>("toggle_plugin", { pluginId, enabled }),
  installPlugin: (repoUrl: string) =>
    invoke<[InstalledPlugin[], string]>("install_plugin", { repoUrl }),
  installPluginLocal: (localDir: string) =>
    invoke<[InstalledPlugin[], string]>("install_plugin_local", { localDir }),
  uninstallPlugin: (pluginId: string, purgeData = false) =>
    invoke<InstalledPlugin[]>("uninstall_plugin", { pluginId, purgeData }),
  openPluginsFolder: () => invoke<void>("open_plugins_folder"),

  checkForUpdates: (force = false) =>
    invoke<AppReleaseInfo | null>("check_for_updates", { force }),
  skipUpdateVersion: (version: string) =>
    invoke<BootstrapPayload>("skip_update_version", { version }),
  downloadAndInstallUpdate: (release: AppReleaseInfo) =>
    invoke<void>("download_and_install_update", { release }),
  openUrl: (url: string) => invoke<void>("open_url", { url }),
  openPath: (path: string) => invoke<void>("open_path", { path }),
  pickFile: (title: string, filterLabel: string, extensions: string[]) =>
    invoke<string | null>("pick_file", { title, filterLabel, extensions }),
  pickFolder: (title: string) => invoke<string | null>("pick_folder", { title }),
  readImageDataUrl: (path: string) => invoke<string>("read_image_data_url", { path }),
};
