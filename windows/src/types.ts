export interface TokenInfo {
  accessToken: string;
  refreshToken: string;
  expiresIn: number;
  expiryTimestamp: number;
  tokenType: string;
  idToken?: string | null;
  grantedScopes?: string | null;
  projectId?: string | null;
  oauthClientKey?: string | null;
}

export interface QuotaBucket {
  id: string;
  displayName: string;
  window: string;
  percentage: number;
  remainingFraction: number;
  resetTime?: string | null;
  isExhausted: boolean;
}

export interface QuotaGroup {
  name: string;
  description?: string | null;
  buckets: QuotaBucket[];
}

export interface QuotaSnapshot {
  groups: QuotaGroup[];
  creditsRemaining?: number | null;
  subscriptionTier?: string | null;
  lastUpdated: number;
  isForbidden: boolean;
}

export interface SubscriptionTrafficUsage {
  uploadBytes: number;
  downloadBytes: number;
  totalBytes: number;
  expireTimestamp?: number | null;
}

export interface MihomoNode {
  name: string;
  protocolType: string;
  isGroup: boolean;
  members: string[];
  delayMs?: number | null;
  lastTestedAt?: number | null;
}

export interface MihomoProxySource {
  id: string;
  name: string;
  kind: string;
  subscriptionUrl?: string | null;
  rawConfigText: string;
  configIsJson: boolean;
  nodes: MihomoNode[];
  usage?: SubscriptionTrafficUsage | null;
  appTrackedBytes: number;
  updatedAt: number;
  lastError?: string | null;
}

export interface LocalProxyPortMapping {
  id: string;
  sourceId: string;
  nodeName: string;
  port: number;
  enabled: boolean;
  label: string;
}

export interface AccountProxyConfig {
  mode: "followGlobal" | "direct" | "mihomoNode" | "custom" | string;
  customUrl?: string | null;
  presetId?: string | null;
  mihomoSourceId?: string | null;
  mihomoNodeName?: string | null;
}

export interface AntigravityAccount {
  id: string;
  email: string;
  name?: string | null;
  avatarUrl?: string | null;
  notes?: string | null;
  tags: string[];
  token: TokenInfo;
  quota?: QuotaSnapshot | null;
  quotaError?: string | null;
  subscriptionTier?: string | null;
  disabled: boolean;
  disabledReason?: string | null;
  proxyConfig: AccountProxyConfig;
  createdAt: number;
  lastUsedAt: number;
  lastSwitchedAt?: number | null;
}

export interface TwoFactorEntry {
  id: string;
  issuer: string;
  label: string;
  secret: string;
  digits: number;
  period: number;
  algorithm: string;
  linkedAccountId?: string | null;
  notes?: string | null;
  createdAt: number;
}

export interface TwoFactorCode {
  entryId: string;
  code: string;
  formatted: string;
  remainingSeconds: number;
  period: number;
}

export interface AppSettings {
  desktopLaunchPath: string;
  cliLaunchPath: string;
  cliWorkingDirectory: string;
  defaultClient: string;
  defaultTerminal: string;
  globalProxyUrl: string;
  globalMihomoSourceId?: string | null;
  globalMihomoNodeName?: string | null;
  mihomoSources: MihomoProxySource[];
  customMihomoBinaryPath: string;
  autoRefreshMinutes: number;
  backgroundImagePath: string;
  backgroundOpacity: number;
  cardOpacity: number;
  skippedUpdateVersion: string;
  launchAtLogin: boolean;
  silentStartInMenuBar: boolean;
  confirmQuitWhenProxyActive: boolean;
  lowQuotaNotificationEnabled: boolean;
  lowQuotaThresholdPercent: number;
  localPortMappings: LocalProxyPortMapping[];
  proxyEnabled: boolean;
}

export interface PersistedState {
  version: number;
  currentAccountId?: string | null;
  accounts: AntigravityAccount[];
  settings: AppSettings;
  twoFactorItems: TwoFactorEntry[];
}

export interface MihomoEngineStatus {
  isInstalled: boolean;
  binaryPath?: string | null;
  version?: string | null;
  sourceDescription: string;
}

export interface ProxyRouteStats {
  routeKey: string;
  port: number;
  isListening: boolean;
  upstreamLabel: string;
  totalConnections: number;
  activeConnections: number;
  bytesTransferred: number;
}

export interface TelemetrySnapshot {
  routes: ProxyRouteStats[];
  appTrackedBytesBySource: Record<string, number>;
  antigravityRunning: boolean;
}

export interface ExportAccountsResult {
  count: number;
  fileName: string;
  cancelled: boolean;
}

export interface ImportAccountsResult {
  bootstrap: BootstrapPayload;
  added: number;
  updated: number;
  twoFactorAdded: number;
  errors: string[];
  cancelled: boolean;
}

export interface ProxyExitInfo {
  ip: string;
  countryCode: string;
  countryName: string;
  flagEmoji: string;
  city?: string | null;
  isp?: string | null;
  latencyMs: number;
  isRestrictedRegion: boolean;
  compactBadge: string;
}

export interface RecommendedAccountCandidate {
  accountId: string;
  email: string;
  label: string;
  minPercentage: number;
  claudePercentage: number;
  geminiPercentage: number;
  reason: string;
}

export interface ProxyFailoverSuggestion {
  accountId: string;
  accountEmail: string;
  sourceId: string;
  sourceName: string;
  failedNodeName: string;
  suggestedNodeName: string;
  suggestedDelayMs?: number | null;
  reason: string;
}

export interface InstalledPlugin {
  id: string;
  name: string;
  displayName: string;
  version?: string | null;
  description?: string | null;
  directoryPath: string;
  enabled: boolean;
  repositoryUrl?: string | null;
  sidecarCount: number;
  sidecarKeys: string[];
  hasUninstaller: boolean;
}

export interface AppReleaseInfo {
  tagName: string;
  version: string;
  title: string;
  notes: string;
  htmlUrl: string;
  installerUrl?: string | null;
  installerName?: string | null;
  installerSize: number;
  sha256Url?: string | null;
}

export interface OAuthSessionInfo {
  authUrl: string;
  redirectUri: string;
  state: string;
  expectedEmail?: string | null;
}

export interface BootstrapPayload {
  state: PersistedState;
  systemActiveEmail?: string | null;
  mihomoStatus: MihomoEngineStatus;
  installedPlugins: InstalledPlugin[];
  nodeVersion?: string | null;
  appVersion: string;
  routes: ProxyRouteStats[];
  recommendedBest?: RecommendedAccountCandidate | null;
  antigravityRunning: boolean;
}

export interface SwitchOutcome {
  state: PersistedState;
  routes: ProxyRouteStats[];
  proxyPort?: number | null;
  failoverSuggestion?: ProxyFailoverSuggestion | null;
}
