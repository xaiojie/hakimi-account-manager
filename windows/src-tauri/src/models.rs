use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct TokenInfo {
    pub access_token: String,
    pub refresh_token: String,
    #[serde(default = "default_expires_in")]
    pub expires_in: i64,
    #[serde(default)]
    pub expiry_timestamp: i64,
    #[serde(default = "default_token_type")]
    pub token_type: String,
    #[serde(default)]
    pub id_token: Option<String>,
    #[serde(default)]
    pub granted_scopes: Option<String>,
    #[serde(default)]
    pub project_id: Option<String>,
    #[serde(default)]
    pub oauth_client_key: Option<String>,
}

pub const UNIFIED_OAUTH_CLIENT_KEY: &str = "antigravity_unified";
pub const FLEXIBLE_API_SCOPE: &str = "https://www.googleapis.com/auth/flexible-api";
pub const UNIFIED_CLOUD_CLIENT_ID: &str =
    "884354919052-36trc1jjb3tguiac32ov6cod268c5blh.apps.googleusercontent.com";

fn default_expires_in() -> i64 {
    3600
}
fn default_token_type() -> String {
    "Bearer".to_string()
}

impl TokenInfo {
    pub fn is_expired_or_expiring_soon(&self) -> bool {
        let now = chrono::Utc::now().timestamp();
        self.expiry_timestamp <= now + 180
    }

    pub fn is_unified_oauth(&self) -> bool {
        if self
            .oauth_client_key
            .as_deref()
            .is_some_and(|k| k.trim().eq_ignore_ascii_case(UNIFIED_OAUTH_CLIENT_KEY))
        {
            return true;
        }
        if self.granted_scopes.as_deref().is_some_and(|raw| {
            raw.split_whitespace()
                .any(|s| s.eq_ignore_ascii_case(FLEXIBLE_API_SCOPE))
        }) {
            return true;
        }
        false
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct QuotaBucket {
    pub id: String,
    pub display_name: String,
    pub window: String,
    pub percentage: i32,
    pub remaining_fraction: f64,
    #[serde(default)]
    pub reset_time: Option<String>,
    #[serde(default)]
    pub is_exhausted: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct QuotaGroup {
    pub name: String,
    #[serde(default)]
    pub description: Option<String>,
    #[serde(default)]
    pub buckets: Vec<QuotaBucket>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct QuotaSnapshot {
    #[serde(default)]
    pub groups: Vec<QuotaGroup>,
    #[serde(default)]
    pub credits_remaining: Option<i32>,
    #[serde(default)]
    pub subscription_tier: Option<String>,
    #[serde(default)]
    pub last_updated: i64,
    #[serde(default)]
    pub is_forbidden: bool,
}

impl QuotaSnapshot {
    pub fn lowest_percentage(&self) -> Option<i32> {
        self.groups
            .iter()
            .flat_map(|g| g.buckets.iter())
            .map(|b| b.percentage)
            .min()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct SubscriptionTrafficUsage {
    #[serde(default)]
    pub upload_bytes: u64,
    #[serde(default)]
    pub download_bytes: u64,
    #[serde(default)]
    pub total_bytes: u64,
    #[serde(default)]
    pub expire_timestamp: Option<i64>,
}

impl SubscriptionTrafficUsage {
    pub fn used_bytes(&self) -> u64 {
        self.upload_bytes.saturating_add(self.download_bytes)
    }

    pub fn format_gb(bytes: u64) -> String {
        let gb = (bytes as f64) / (1024.0 * 1024.0 * 1024.0);
        format!("{gb:.2} GB")
    }

    pub fn formatted_usage_text(&self) -> Option<String> {
        let used = self.used_bytes();
        if self.total_bytes == 0 && used == 0 {
            return None;
        }
        let used_str = Self::format_gb(used);
        if self.total_bytes > 0 {
            Some(format!("机场总用 {used_str} / {}", Self::format_gb(self.total_bytes)))
        } else {
            Some(format!("机场总用 {used_str}"))
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MihomoNode {
    pub name: String,
    #[serde(default = "default_proto")]
    pub protocol_type: String,
    #[serde(default)]
    pub is_group: bool,
    #[serde(default)]
    pub members: Vec<String>,
    #[serde(default)]
    pub delay_ms: Option<i32>,
    #[serde(default)]
    pub last_tested_at: Option<i64>,
}

fn default_proto() -> String {
    "unknown".to_string()
}

impl MihomoNode {
    pub fn is_built_in_control_node(&self) -> bool {
        let upper = self.name.to_uppercase();
        if matches!(
            upper.as_str(),
            "DIRECT" | "REJECT" | "REJECT-DROP" | "PASS" | "PASS-RULE" | "COMPATIBLE" | "GLOBAL"
        ) {
            return true;
        }
        let norm = self
            .protocol_type
            .to_lowercase()
            .replace('-', "")
            .replace('_', "");
        matches!(
            norm.as_str(),
            "direct" | "reject" | "rejectdrop" | "pass" | "passrule" | "compatible" | "dns"
        )
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct MihomoProxySource {
    pub id: String,
    pub name: String,
    #[serde(default = "default_source_kind")]
    pub kind: String, // "subscription" | "manualConfig" | "manualNode"
    #[serde(default)]
    pub subscription_url: Option<String>,
    #[serde(default)]
    pub raw_config_text: String,
    #[serde(default)]
    pub config_is_json: bool,
    #[serde(default)]
    pub nodes: Vec<MihomoNode>,
    #[serde(default)]
    pub usage: Option<SubscriptionTrafficUsage>,
    #[serde(default)]
    pub app_tracked_bytes: u64,
    #[serde(default)]
    pub updated_at: i64,
    #[serde(default)]
    pub last_error: Option<String>,
}

fn default_source_kind() -> String {
    "subscription".to_string()
}

impl MihomoProxySource {
    pub fn formatted_app_usage_text(&self) -> String {
        let used_str = SubscriptionTrafficUsage::format_gb(self.app_tracked_bytes);
        if let Some(total) = self.usage.as_ref().map(|u| u.total_bytes).filter(|&t| t > 0) {
            format!("本工具/agy 已用 {used_str} / {}", SubscriptionTrafficUsage::format_gb(total))
        } else {
            format!("本工具/agy 已用 {used_str}")
        }
    }

    pub fn leaf_nodes(&self) -> Vec<&MihomoNode> {
        self.nodes
            .iter()
            .filter(|n| !n.is_group && !n.is_built_in_control_node())
            .collect()
    }

    pub fn group_nodes(&self) -> Vec<&MihomoNode> {
        self.nodes
            .iter()
            .filter(|n| n.is_group && !n.is_built_in_control_node())
            .collect()
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AccountProxyConfig {
    #[serde(default = "default_proxy_mode")]
    pub mode: String, // "followGlobal" | "direct" | "mihomoNode" | "custom"
    #[serde(default)]
    pub custom_url: Option<String>,
    #[serde(default)]
    pub preset_id: Option<String>,
    #[serde(default)]
    pub mihomo_source_id: Option<String>,
    #[serde(default)]
    pub mihomo_node_name: Option<String>,
}

fn default_proxy_mode() -> String {
    "followGlobal".to_string()
}

impl Default for AccountProxyConfig {
    fn default() -> Self {
        Self {
            mode: "followGlobal".to_string(),
            custom_url: None,
            preset_id: None,
            mihomo_source_id: None,
            mihomo_node_name: None,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AntigravityAccount {
    pub id: String,
    pub email: String,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub avatar_url: Option<String>,
    #[serde(default)]
    pub notes: Option<String>,
    #[serde(default)]
    pub tags: Vec<String>,
    pub token: TokenInfo,
    #[serde(default)]
    pub quota: Option<QuotaSnapshot>,
    #[serde(default)]
    pub quota_error: Option<String>,
    #[serde(default)]
    pub subscription_tier: Option<String>,
    #[serde(default)]
    pub disabled: bool,
    #[serde(default)]
    pub disabled_reason: Option<String>,
    #[serde(default)]
    pub proxy_config: AccountProxyConfig,
    #[serde(default)]
    pub created_at: i64,
    #[serde(default)]
    pub last_used_at: i64,
    #[serde(default)]
    pub last_switched_at: Option<i64>,
}

impl AntigravityAccount {
    pub fn effective_tier(&self) -> Option<String> {
        self.quota
            .as_ref()
            .and_then(|q| q.subscription_tier.clone())
            .or_else(|| self.subscription_tier.clone())
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct TwoFactorEntry {
    pub id: String,
    #[serde(default = "default_issuer")]
    pub issuer: String,
    pub label: String,
    pub secret: String,
    #[serde(default = "default_digits")]
    pub digits: u32,
    #[serde(default = "default_period")]
    pub period: u64,
    #[serde(default = "default_algo")]
    pub algorithm: String, // "SHA1" | "SHA256" | "SHA512"
    #[serde(default)]
    pub linked_account_id: Option<String>,
    #[serde(default)]
    pub notes: Option<String>,
    #[serde(default)]
    pub created_at: i64,
}

fn default_issuer() -> String {
    "Google".to_string()
}
fn default_digits() -> u32 {
    6
}
fn default_period() -> u64 {
    30
}
fn default_algo() -> String {
    "SHA1".to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LocalProxyPortMapping {
    pub id: String,
    pub source_id: String,
    pub node_name: String,
    pub port: u16,
    #[serde(default = "default_true")]
    pub enabled: bool,
    #[serde(default)]
    pub label: String,
}

impl LocalProxyPortMapping {
    pub fn route_key(&self) -> String {
        format!("portmap:{}", self.id)
    }

    pub fn socks5_url(&self) -> String {
        format!("socks5://127.0.0.1:{}", self.port)
    }

    pub fn http_url(&self) -> String {
        format!("http://127.0.0.1:{}", self.port)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AccountTransferBundle {
    #[serde(default = "default_bundle_format")]
    pub format: String,
    #[serde(default)]
    pub exported_at: i64,
    #[serde(default)]
    pub accounts: Vec<AntigravityAccount>,
    #[serde(default)]
    pub two_factor_items: Vec<TwoFactorEntry>,
}

fn default_bundle_format() -> String {
    "hakimi-accounts-v1".to_string()
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct AppSettings {
    #[serde(default)]
    pub desktop_launch_path: String,
    #[serde(default)]
    pub cli_launch_path: String,
    #[serde(default)]
    pub cli_working_directory: String,
    #[serde(default = "default_client")]
    pub default_client: String, // "desktop" | "cli"
    #[serde(default = "default_terminal")]
    pub default_terminal: String, // "wt" | "powershell" | "cmd"
    #[serde(default)]
    pub global_proxy_url: String,
    #[serde(default)]
    pub global_mihomo_source_id: Option<String>,
    #[serde(default)]
    pub global_mihomo_node_name: Option<String>,
    #[serde(default)]
    pub mihomo_sources: Vec<MihomoProxySource>,
    #[serde(default)]
    pub custom_mihomo_binary_path: String,
    #[serde(default = "default_auto_refresh")]
    pub auto_refresh_minutes: i32,
    #[serde(default)]
    pub background_image_path: String,
    #[serde(default = "default_bg_opacity")]
    pub background_opacity: f64,
    #[serde(default = "default_card_opacity")]
    pub card_opacity: f64,
    #[serde(default)]
    pub skipped_update_version: String,
    #[serde(default)]
    pub launch_at_login: bool,
    #[serde(default)]
    pub silent_start_in_menu_bar: bool,
    #[serde(default = "default_true")]
    pub confirm_quit_when_proxy_active: bool,
    #[serde(default = "default_true")]
    pub low_quota_notification_enabled: bool,
    #[serde(default = "default_threshold")]
    pub low_quota_threshold_percent: i32,
    #[serde(default)]
    pub local_port_mappings: Vec<LocalProxyPortMapping>,
    #[serde(default = "default_true")]
    pub proxy_enabled: bool,
}

fn default_client() -> String {
    "desktop".to_string()
}
fn default_terminal() -> String {
    "wt".to_string()
}
fn default_auto_refresh() -> i32 {
    15
}
fn default_bg_opacity() -> f64 {
    0.72
}
fn default_card_opacity() -> f64 {
    0.62
}
fn default_true() -> bool {
    true
}
fn default_threshold() -> i32 {
    10
}

impl Default for AppSettings {
    fn default() -> Self {
        Self {
            desktop_launch_path: String::new(),
            cli_launch_path: String::new(),
            cli_working_directory: String::new(),
            default_client: "desktop".to_string(),
            default_terminal: "wt".to_string(),
            global_proxy_url: String::new(),
            global_mihomo_source_id: None,
            global_mihomo_node_name: None,
            mihomo_sources: Vec::new(),
            custom_mihomo_binary_path: String::new(),
            auto_refresh_minutes: 15,
            background_image_path: String::new(),
            background_opacity: 0.72,
            card_opacity: 0.62,
            skipped_update_version: String::new(),
            launch_at_login: false,
            silent_start_in_menu_bar: false,
            confirm_quit_when_proxy_active: true,
            low_quota_notification_enabled: true,
            low_quota_threshold_percent: 10,
            local_port_mappings: Vec::new(),
            proxy_enabled: true,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct PersistedState {
    #[serde(default = "default_version")]
    pub version: i32,
    #[serde(default)]
    pub current_account_id: Option<String>,
    #[serde(default)]
    pub accounts: Vec<AntigravityAccount>,
    #[serde(default)]
    pub settings: AppSettings,
    #[serde(default)]
    pub two_factor_items: Vec<TwoFactorEntry>,
}

fn default_version() -> i32 {
    1
}

impl Default for PersistedState {
    fn default() -> Self {
        Self {
            version: 1,
            current_account_id: None,
            accounts: Vec::new(),
            settings: AppSettings::default(),
            two_factor_items: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MihomoEngineStatus {
    pub is_installed: bool,
    pub binary_path: Option<String>,
    pub version: Option<String>,
    pub source_description: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProxyRouteStats {
    pub route_key: String,
    pub port: u16,
    pub is_listening: bool,
    pub upstream_label: String,
    pub total_connections: u64,
    pub active_connections: u64,
    #[serde(default)]
    pub bytes_transferred: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProxyExitInfo {
    pub ip: String,
    pub country_code: String,
    pub country_name: String,
    pub flag_emoji: String,
    pub city: Option<String>,
    pub isp: Option<String>,
    pub latency_ms: i32,
    pub is_restricted_region: bool,
    pub compact_badge: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RecommendedAccountCandidate {
    pub account_id: String,
    pub email: String,
    pub label: String,
    pub min_percentage: i32,
    pub claude_percentage: i32,
    pub gemini_percentage: i32,
    pub reason: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ProxyFailoverSuggestion {
    pub account_id: String,
    pub account_email: String,
    pub source_id: String,
    pub source_name: String,
    pub failed_node_name: String,
    pub suggested_node_name: String,
    pub suggested_delay_ms: Option<i32>,
    pub reason: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct InstalledPlugin {
    pub id: String,
    pub name: String,
    pub display_name: String,
    pub version: Option<String>,
    pub description: Option<String>,
    pub directory_path: String,
    pub enabled: bool,
    pub repository_url: Option<String>,
    pub sidecar_count: usize,
    pub sidecar_keys: Vec<String>,
    pub has_uninstaller: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AppReleaseInfo {
    pub tag_name: String,
    pub version: String,
    pub title: String,
    pub notes: String,
    pub html_url: String,
    pub installer_url: Option<String>,
    pub installer_name: Option<String>,
    pub installer_size: u64,
    pub sha256_url: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub enum ResolvedProxy {
    Direct,
    FollowSystem,
    ProxyUrl(String),
}
