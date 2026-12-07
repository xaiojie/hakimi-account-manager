import { invoke } from "@tauri-apps/api/core";
import type {
  AccountProxyConfig,
  AntigravityAccount,
  AppReleaseInfo,
  AppSettings,
  BootstrapPayload,
  InstalledPlugin,
  MihomoEngineStatus,
  OAuthSessionInfo,
  ProxyExitInfo,
  SwitchOutcome,
  TwoFactorCode,
  TwoFactorEntry,
} from "./types";

export const api = {
  getBootstrap: () => invoke<BootstrapPayload>("get_bootstrap"),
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

  downloadMihomoKernel: () => invoke<MihomoEngineStatus>("download_mihomo_kernel"),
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

  generateAllTotpCodes: () => invoke<TwoFactorCode[]>("generate_all_totp_codes"),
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

  togglePlugin: (pluginId: string, enabled: boolean) =>
    invoke<InstalledPlugin[]>("toggle_plugin", { pluginId, enabled }),
  installPlugin: (repoUrl: string) =>
    invoke<[InstalledPlugin[], string]>("install_plugin", { repoUrl }),
  uninstallPlugin: (pluginId: string) =>
    invoke<InstalledPlugin[]>("uninstall_plugin", { pluginId }),
  openPluginsFolder: () => invoke<void>("open_plugins_folder"),

  checkForUpdates: () => invoke<AppReleaseInfo | null>("check_for_updates"),
  downloadAndInstallUpdate: (release: AppReleaseInfo) =>
    invoke<void>("download_and_install_update", { release }),
  openUrl: (url: string) => invoke<void>("open_url", { url }),
};
