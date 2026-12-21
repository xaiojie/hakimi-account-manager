use crate::credentials;
use crate::launcher::{self, ClientVersionStatus};
use crate::mihomo;
use crate::models::{
    AccountProxyConfig, AntigravityAccount, AppReleaseInfo, AppSettings, InstalledPlugin,
    LocalProxyPortMapping, MihomoEngineStatus, MihomoProxySource, PersistedState, ProxyExitInfo,
    ProxyFailoverSuggestion, ProxyRouteStats, RecommendedAccountCandidate, ResolvedProxy,
    TwoFactorEntry,
};
use crate::oauth::{self, OAuthSessionInfo};
use crate::plugins;
use crate::proxy_router;
use crate::quota;
use crate::store;
use crate::token_usage::{self, TokenUsageDashboardSnapshot};
use crate::totp::{self, TwoFactorCode};
use crate::updater;
use serde::Serialize;
use std::sync::Mutex;
use tauri::{AppHandle, Emitter, State};

pub struct AppState(pub Mutex<PersistedState>);

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BootstrapPayload {
    pub state: PersistedState,
    pub system_active_email: Option<String>,
    pub mihomo_status: MihomoEngineStatus,
    pub installed_plugins: Vec<InstalledPlugin>,
    pub node_version: Option<String>,
    pub app_version: String,
    pub routes: Vec<ProxyRouteStats>,
    pub recommended_best: Option<RecommendedAccountCandidate>,
    pub antigravity_running: bool,
    pub client_versions: ClientVersionStatus,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SwitchOutcome {
    pub state: PersistedState,
    pub routes: Vec<ProxyRouteStats>,
    pub proxy_port: Option<u16>,
    pub failover_suggestion: Option<ProxyFailoverSuggestion>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TelemetrySnapshot {
    pub routes: Vec<ProxyRouteStats>,
    pub app_tracked_bytes_by_source: std::collections::HashMap<String, u64>,
    pub antigravity_running: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportAccountsResult {
    pub bootstrap: BootstrapPayload,
    pub added: usize,
    pub updated: usize,
    pub two_factor_added: usize,
    pub errors: Vec<String>,
    pub cancelled: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExportAccountsResult {
    pub count: usize,
    pub file_name: String,
    pub cancelled: bool,
}

/// Flushes accumulated app/Antigravity/agy traffic deltas from `proxy_router` into `state`.
/// Returns `true` if any source counter increased.
pub fn flush_app_traffic_deltas_into_state(state: &mut PersistedState) -> bool {
    let deltas = proxy_router::drain_app_traffic_deltas();
    if deltas.is_empty() {
        return false;
    }
    let mut changed = false;
    for (source_id, bytes) in deltas {
        if bytes == 0 {
            continue;
        }
        if let Some(src) = state
            .settings
            .mihomo_sources
            .iter_mut()
            .find(|s| s.id == source_id)
        {
            src.app_tracked_bytes = src.app_tracked_bytes.saturating_add(bytes);
            changed = true;
        }
    }
    changed
}

fn collect_active_mihomo_tunnel_keys(
    accounts: &[AntigravityAccount],
    settings: &AppSettings,
    listening_keys: &std::collections::HashSet<String>,
) -> std::collections::HashSet<String> {
    let mut keep = std::collections::HashSet::new();
    let add_global = |keep: &mut std::collections::HashSet<String>| {
        if let (Some(sid), Some(node)) = (
            settings.global_mihomo_source_id.as_deref(),
            settings.global_mihomo_node_name.as_deref(),
        ) {
            if !sid.is_empty() && !node.is_empty() {
                keep.insert(format!("{sid}::{node}"));
            }
        }
    };

    for acc in accounts {
        let key = format!("account:{}", acc.id);
        if !listening_keys.contains(&key) {
            continue;
        }
        match acc.proxy_config.mode.as_str() {
            "mihomoNode" => {
                if let (Some(sid), Some(node)) = (
                    acc.proxy_config.mihomo_source_id.as_deref(),
                    acc.proxy_config.mihomo_node_name.as_deref(),
                ) {
                    if !sid.is_empty() && !node.is_empty() {
                        keep.insert(format!("{sid}::{node}"));
                    }
                }
            }
            "direct" | "custom" => {}
            _ => add_global(&mut keep),
        }
    }
    if listening_keys.contains("global") {
        add_global(&mut keep);
    }
    for mapping in settings.local_port_mappings.iter().filter(|m| m.enabled) {
        if !mapping.source_id.is_empty() && !mapping.node_name.is_empty() {
            keep.insert(format!("{}::{}", mapping.source_id, mapping.node_name));
        }
    }
    keep
}

/// Hot-rebinds any already-listening account/global/portmap routes so running Antigravity
/// windows and BitBrowser sessions seamlessly switch to updated proxy nodes without restart,
/// and prunes any previously spawned Mihomo tunnels that are no longer referenced.
async fn hot_rebind_active_routes(
    accounts: Vec<AntigravityAccount>,
    settings: AppSettings,
    binary_path: Option<String>,
) {
    let listening_keys: std::collections::HashSet<String> = proxy_router::list_all_stats()
        .into_iter()
        .filter(|r| r.is_listening)
        .map(|r| r.route_key)
        .collect();

    for acc in &accounts {
        let key = format!("account:{}", acc.id);
        if listening_keys.contains(&key) {
            let _ = mihomo::resolve_live_proxy(Some(acc), &settings, binary_path.as_deref()).await;
        }
    }
    if listening_keys.contains("global") {
        let _ = mihomo::resolve_live_proxy(None, &settings, binary_path.as_deref()).await;
    }
    if let Some(ref bin) = binary_path {
        for mapping in settings.local_port_mappings.iter().filter(|m| m.enabled) {
            if let Some(src) = settings
                .mihomo_sources
                .iter()
                .find(|s| s.id == mapping.source_id)
            {
                let _ = mihomo::ensure_fixed_port_proxy_url(
                    src,
                    &mapping.node_name,
                    bin,
                    &mapping.route_key(),
                    mapping.port,
                )
                .await;
            }
        }
    }

    let keep_keys = collect_active_mihomo_tunnel_keys(&accounts, &settings, &listening_keys);
    mihomo::prune_unused_tunnels(&keep_keys);
}

/// Starts all enabled fixed-port local proxy mappings on app startup.
pub async fn start_enabled_port_mappings_on_boot(settings: AppSettings) {
    let enabled: Vec<LocalProxyPortMapping> = settings
        .local_port_mappings
        .iter()
        .filter(|m| m.enabled)
        .cloned()
        .collect();
    if enabled.is_empty() {
        return;
    }
    let status = mihomo::detect_engine_status(&settings.custom_mihomo_binary_path);
    let Some(bin) = status.binary_path else {
        return;
    };
    for mapping in enabled {
        if let Some(src) = settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == mapping.source_id)
        {
            let _ = mihomo::ensure_fixed_port_proxy_url(
                src,
                &mapping.node_name,
                &bin,
                &mapping.route_key(),
                mapping.port,
            )
            .await;
        }
    }
}

#[tauri::command]
pub async fn poll_telemetry(app_state: State<'_, AppState>) -> Result<TelemetrySnapshot, String> {
    let tracked_map = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        if flush_app_traffic_deltas_into_state(&mut guard) {
            let _ = store::save_state(&guard);
        }
        guard
            .settings
            .mihomo_sources
            .iter()
            .map(|s| (s.id.clone(), s.app_tracked_bytes))
            .collect()
    };
    let antigravity_running = tokio::task::spawn_blocking(launcher::is_antigravity_desktop_running)
        .await
        .unwrap_or(false);
    Ok(TelemetrySnapshot {
        routes: proxy_router::list_all_stats(),
        app_tracked_bytes_by_source: tracked_map,
        antigravity_running,
    })
}

fn build_bootstrap(state: &PersistedState) -> BootstrapPayload {
    let mihomo_status = mihomo::detect_engine_status(&state.settings.custom_mihomo_binary_path);
    let recommended_best = quota::recommend_best_account(
        &state.accounts,
        state.current_account_id.as_deref(),
    );
    let client_versions = launcher::detect_client_versions(
        &state.settings.desktop_launch_path,
        &state.settings.cli_launch_path,
    );
    BootstrapPayload {
        state: state.clone(),
        system_active_email: credentials::detect_current_active_email(),
        mihomo_status,
        installed_plugins: plugins::scan_installed_plugins(),
        node_version: plugins::detect_node_version(),
        app_version: updater::current_app_version(),
        routes: proxy_router::list_all_stats(),
        recommended_best,
        antigravity_running: launcher::is_antigravity_desktop_running(),
        client_versions,
    }
}

#[tauri::command]
pub async fn get_bootstrap(app_state: State<'_, AppState>) -> Result<BootstrapPayload, String> {
    let state_snapshot = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let mut changed = flush_app_traffic_deltas_into_state(&mut guard);
        if guard.settings.desktop_launch_path.trim().is_empty() {
            if let Some(p) = launcher::detect_desktop_path() {
                guard.settings.desktop_launch_path = p;
                changed = true;
            }
        }
        if guard.settings.cli_launch_path.trim().is_empty() {
            if let Some(p) = launcher::detect_cli_path() {
                guard.settings.cli_launch_path = p;
                changed = true;
            }
        }
        if changed {
            let _ = store::save_state(&guard);
        }
        guard.clone()
    };
    tokio::task::spawn_blocking(move || build_bootstrap(&state_snapshot))
        .await
        .map_err(|e| format!("初始化状态加载异常: {e}"))
}

#[tauri::command]
pub async fn detect_client_paths() -> Result<(Option<String>, Option<String>), String> {
    Ok((launcher::detect_desktop_path(), launcher::detect_cli_path()))
}

#[tauri::command]
pub async fn save_settings(
    app_state: State<'_, AppState>,
    settings: AppSettings,
) -> Result<BootstrapPayload, String> {
    let (prev_autostart, prev_proxy_enabled) = {
        let g = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        (g.settings.launch_at_login, g.settings.proxy_enabled)
    };
    if settings.launch_at_login != prev_autostart {
        let _ = store::set_launch_at_login(settings.launch_at_login)?;
    }
    if prev_proxy_enabled && !settings.proxy_enabled {
        proxy_router::shutdown_all();
    }

    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    guard.settings = settings;
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn update_account(
    app_state: State<'_, AppState>,
    account: AntigravityAccount,
) -> Result<BootstrapPayload, String> {
    let (bootstrap, accounts_snap, settings_snap, bin) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        if let Some(slot) = guard.accounts.iter_mut().find(|a| a.id == account.id) {
            *slot = account;
        }
        store::save_state(&guard)?;
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path).binary_path;
        (
            build_bootstrap(&guard),
            guard.accounts.clone(),
            guard.settings.clone(),
            bin,
        )
    };
    hot_rebind_active_routes(accounts_snap, settings_snap, bin).await;
    Ok(bootstrap)
}

#[tauri::command]
pub async fn delete_account(
    app_state: State<'_, AppState>,
    account_id: String,
) -> Result<BootstrapPayload, String> {
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    guard.accounts.retain(|a| a.id != account_id);
    if guard.current_account_id.as_deref() == Some(account_id.as_str()) {
        guard.current_account_id = None;
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn apply_batch_proxy(
    app_state: State<'_, AppState>,
    account_ids: Vec<String>,
    proxy_config: AccountProxyConfig,
) -> Result<BootstrapPayload, String> {
    let set: std::collections::HashSet<String> = account_ids.into_iter().collect();
    let (bootstrap, accounts_snap, settings_snap, bin) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        for acc in &mut guard.accounts {
            if set.contains(&acc.id) {
                acc.proxy_config = proxy_config.clone();
            }
        }
        store::save_state(&guard)?;
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path).binary_path;
        (
            build_bootstrap(&guard),
            guard.accounts.clone(),
            guard.settings.clone(),
            bin,
        )
    };
    hot_rebind_active_routes(accounts_snap, settings_snap, bin).await;
    Ok(bootstrap)
}

// MARK: - OAuth Commands

#[tauri::command]
pub async fn start_oauth(
    app_state: State<'_, AppState>,
    expected_email: Option<String>,
) -> Result<OAuthSessionInfo, String> {
    let cli_path = {
        let g = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        g.settings.cli_launch_path.clone()
    };
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let session = oauth::start_unified_cli_oauth(&cli_path, expected_email, &proxy).await?;
    let _ = store::open_external_url(&session.auth_url);
    Ok(session)
}

#[tauri::command]
pub async fn wait_oauth(
    app_state: State<'_, AppState>,
    reauthorize_account_id: Option<String>,
) -> Result<BootstrapPayload, String> {
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let res = oauth::wait_for_oauth_completion(&proxy).await?;
    upsert_oauth_account(&app_state, res, reauthorize_account_id)
}

#[tauri::command]
pub async fn complete_manual_oauth(
    app_state: State<'_, AppState>,
    callback_input: String,
    reauthorize_account_id: Option<String>,
) -> Result<BootstrapPayload, String> {
    let res = oauth::complete_unified_cli_oauth(&callback_input).await?;
    upsert_oauth_account(&app_state, res, reauthorize_account_id)
}

#[tauri::command]
pub fn cancel_oauth() {
    oauth::cancel_active_session();
}

fn upsert_oauth_account(
    app_state: &State<'_, AppState>,
    result: oauth::OAuthResult,
    reauthorize_id: Option<String>,
) -> Result<BootstrapPayload, String> {
    let now = chrono::Utc::now().timestamp();
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;

    let existing_idx = reauthorize_id
        .as_deref()
        .and_then(|id| guard.accounts.iter().position(|a| a.id == id))
        .or_else(|| {
            guard
                .accounts
                .iter()
                .position(|a| a.email.eq_ignore_ascii_case(&result.email))
        });

    if let Some(idx) = existing_idx {
        let acc = &mut guard.accounts[idx];
        acc.token = result.token;
        if let Some(name) = result.name {
            acc.name = Some(name);
        }
        if let Some(pic) = result.picture {
            acc.avatar_url = Some(pic);
        }
        acc.disabled = false;
        acc.disabled_reason = None;
        acc.quota_error = None;
        acc.last_used_at = now;
    } else {
        let acc = AntigravityAccount {
            id: uuid::Uuid::new_v4().to_string(),
            email: result.email,
            name: result.name,
            avatar_url: result.picture,
            notes: None,
            tags: Vec::new(),
            token: result.token,
            quota: None,
            quota_error: None,
            subscription_tier: None,
            disabled: false,
            disabled_reason: None,
            proxy_config: AccountProxyConfig::default(),
            created_at: now,
            last_used_at: now,
            last_switched_at: None,
        };
        guard.accounts.push(acc);
    }

    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

// MARK: - Switch & Launch Commands

#[tauri::command]
pub async fn switch_and_launch(
    app_state: State<'_, AppState>,
    account_id: String,
    client: String,
    launch_after_switch: bool,
) -> Result<SwitchOutcome, String> {
    let (mut account, settings, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let acc = guard
            .accounts
            .iter()
            .find(|a| a.id == account_id)
            .cloned()
            .ok_or_else(|| "未找到目标账号".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (acc, guard.settings.clone(), status.binary_path)
    };

    let proxy = match mihomo::resolve_live_proxy(Some(&account), &settings, binary_path.as_deref()).await {
        Ok(p) => p,
        Err(err) => {
            // Try proposing a same-group failover suggestion before returning error
            let suggestion = try_find_failover(&account, &settings, binary_path.as_deref(), &err).await;
            if let Some(s) = suggestion {
                let state = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?.clone();
                return Ok(SwitchOutcome {
                    state,
                    routes: proxy_router::list_all_stats(),
                    proxy_port: None,
                    failover_suggestion: Some(s),
                });
            }
            return Err(format!("启动代理隧道失败：{err}"));
        }
    };

    if account.token.is_expired_or_expiring_soon() {
        let renewed = if account.token.is_unified_oauth() {
            quota::renew_unified_token(&account, &settings.cli_launch_path, &proxy).await?
        } else {
            oauth::refresh_access_token(&account.token, &proxy).await?
        };
        account.token = renewed.clone();
        if let Ok(mut guard) = app_state.0.lock() {
            if let Some(slot) = guard.accounts.iter_mut().find(|a| a.id == account.id) {
                slot.token = renewed;
                slot.disabled = false;
                slot.disabled_reason = None;
            }
        }
    }

    let desktop_path = settings.desktop_launch_path.clone();
    let cli_path = settings.cli_launch_path.clone();
    let cli_work_dir = settings.cli_working_directory.clone();
    let terminal = settings.default_terminal.clone();
    let client_clone = client.clone();
    let acc_clone = account.clone();
    let proxy_clone = proxy.clone();

    tokio::task::spawn_blocking(move || -> Result<(), String> {
        if client_clone == "desktop" && launch_after_switch {
            launcher::close_running_antigravity_desktop();
        }
        credentials::write_credentials(&acc_clone, &client_clone)?;
        if launch_after_switch {
            if client_clone == "cli" {
                launcher::launch_cli_in_terminal(&cli_path, &cli_work_dir, &terminal, &proxy_clone)?;
            } else {
                launcher::launch_desktop(&desktop_path, &proxy_clone)?;
            }
        }
        Ok(())
    })
    .await
    .map_err(|e| format!("切号线程异常: {e}"))??;

    let now = chrono::Utc::now().timestamp();
    let updated_state = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        guard.current_account_id = Some(account.id.clone());
        guard.settings.default_client = client;
        if let Some(slot) = guard.accounts.iter_mut().find(|a| a.id == account.id) {
            slot.last_used_at = now;
            slot.last_switched_at = Some(now);
        }
        store::save_state(&guard)?;
        guard.clone()
    };

    let proxy_port = match proxy {
        ResolvedProxy::ProxyUrl(u) => url::Url::parse(&u).ok().and_then(|p| p.port()),
        _ => None,
    };

    Ok(SwitchOutcome {
        state: updated_state,
        routes: proxy_router::list_all_stats(),
        proxy_port,
        failover_suggestion: None,
    })
}

// MARK: - Quota Refresh Commands

#[tauri::command]
pub async fn refresh_account_quota(
    app_state: State<'_, AppState>,
    account_id: String,
) -> Result<BootstrapPayload, String> {
    let (account, settings, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let acc = guard
            .accounts
            .iter()
            .find(|a| a.id == account_id)
            .cloned()
            .ok_or_else(|| "未找到目标账号".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (acc, guard.settings.clone(), status.binary_path)
    };

    let proxy = mihomo::resolve_live_proxy(Some(&account), &settings, binary_path.as_deref())
        .await
        .unwrap_or(ResolvedProxy::FollowSystem);

    match quota::fetch_quota(&account, &settings.cli_launch_path, &proxy).await {
        Ok(outcome) => {
            let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
            if let Some(slot) = guard.accounts.iter_mut().find(|a| a.id == account_id) {
                slot.quota = Some(outcome.quota);
                slot.quota_error = None;
                slot.disabled = false;
                slot.disabled_reason = None;
                if let Some(tok) = outcome.renewed_token {
                    slot.token = tok;
                }
            }
            store::save_state(&guard)?;
            Ok(build_bootstrap(&guard))
        }
        Err(err) => {
            let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
            if let Some(slot) = guard.accounts.iter_mut().find(|a| a.id == account_id) {
                slot.quota_error = Some(err.clone());
                if err.contains("invalid_grant") {
                    slot.disabled = true;
                    slot.disabled_reason = Some("invalid_grant".to_string());
                }
            }
            store::save_state(&guard)?;
            Err(err)
        }
    }
}

// MARK: - Mihomo Proxy, Exit IP & Failover Commands

#[tauri::command]
pub async fn download_mihomo_kernel(
    app_state: State<'_, AppState>,
) -> Result<MihomoEngineStatus, String> {
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    mihomo::download_official_kernel(&proxy).await
}

#[tauri::command]
pub fn import_local_mihomo_kernel(path: String) -> Result<MihomoEngineStatus, String> {
    mihomo::import_local_kernel(&path)
}

#[tauri::command]
pub fn refresh_mihomo_status(
    app_state: State<'_, AppState>,
) -> Result<MihomoEngineStatus, String> {
    let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    Ok(mihomo::detect_engine_status(
        &guard.settings.custom_mihomo_binary_path,
    ))
}

#[tauri::command]
pub async fn test_mihomo_nodes_batch(
    app_state: State<'_, AppState>,
    source_id: String,
    node_names: Vec<String>,
) -> Result<BootstrapPayload, String> {
    let (source, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let src = guard
            .settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == source_id)
            .cloned()
            .ok_or_else(|| "未找到订阅源".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (
            src,
            status
                .binary_path
                .ok_or_else(|| "请先下载 Mihomo 内核".to_string())?,
        )
    };

    let mut results: Vec<(String, i32)> = Vec::new();
    for name in node_names {
        let delay = match mihomo::test_node_delay(&source, &name, &binary_path).await {
            Ok(ms) => ms,
            Err(_) => -1,
        };
        results.push((name, delay));
    }

    let now = chrono::Utc::now().timestamp();
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    if let Some(src) = guard
        .settings
        .mihomo_sources
        .iter_mut()
        .find(|s| s.id == source_id)
    {
        for (name, delay) in results {
            if let Some(n) = src.nodes.iter_mut().find(|n| n.name == name) {
                n.delay_ms = Some(delay);
                n.last_tested_at = Some(now);
            }
        }
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn add_mihomo_subscription(
    app_state: State<'_, AppState>,
    input: String,
    custom_name: Option<String>,
) -> Result<BootstrapPayload, String> {
    let trimmed = input.trim();
    let source: MihomoProxySource = if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        let proxy = resolve_current_or_global_proxy(&app_state).await;
        mihomo::fetch_subscription(trimmed, custom_name, None, &proxy).await?
    } else {
        mihomo::parse_manual_yaml_source(trimmed, custom_name)?
    };

    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    guard.settings.mihomo_sources.push(source);
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn refresh_mihomo_source(
    app_state: State<'_, AppState>,
    source_id: String,
) -> Result<BootstrapPayload, String> {
    let existing = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        guard
            .settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == source_id)
            .cloned()
            .ok_or_else(|| "未找到对应订阅源".to_string())?
    };
    let url = existing
        .subscription_url
        .as_deref()
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "该配置不是远程订阅链接".to_string())?;

    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let refreshed =
        mihomo::fetch_subscription(url, Some(existing.name.clone()), Some(existing.id.clone()), &proxy)
            .await?;

    mihomo::stop_source(&source_id);
    let (bootstrap, accounts_snap, settings_snap, bin) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        flush_app_traffic_deltas_into_state(&mut guard);
        if let Some(slot) = guard
            .settings
            .mihomo_sources
            .iter_mut()
            .find(|s| s.id == source_id)
        {
            let prev_tracked = slot.app_tracked_bytes;
            let mut merged = refreshed;
            merged.app_tracked_bytes = prev_tracked;
            *slot = merged;
        }
        store::save_state(&guard)?;
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path).binary_path;
        (
            build_bootstrap(&guard),
            guard.accounts.clone(),
            guard.settings.clone(),
            bin,
        )
    };
    hot_rebind_active_routes(accounts_snap, settings_snap, bin).await;
    Ok(bootstrap)
}

#[tauri::command]
pub async fn delete_mihomo_source(
    app_state: State<'_, AppState>,
    source_id: String,
) -> Result<BootstrapPayload, String> {
    mihomo::stop_source(&source_id);
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    guard.settings.mihomo_sources.retain(|s| s.id != source_id);
    if guard.settings.global_mihomo_source_id.as_deref() == Some(source_id.as_str()) {
        guard.settings.global_mihomo_source_id = None;
        guard.settings.global_mihomo_node_name = None;
    }
    for acc in &mut guard.accounts {
        if acc.proxy_config.mihomo_source_id.as_deref() == Some(source_id.as_str()) {
            acc.proxy_config = AccountProxyConfig::default();
        }
    }
    for mapping in guard
        .settings
        .local_port_mappings
        .iter()
        .filter(|m| m.source_id == source_id)
    {
        proxy_router::stop_route(&mapping.route_key());
    }
    guard
        .settings
        .local_port_mappings
        .retain(|m| m.source_id != source_id);
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn test_mihomo_node_delay(
    app_state: State<'_, AppState>,
    source_id: String,
    node_name: String,
) -> Result<i32, String> {
    let (source, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let src = guard
            .settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == source_id)
            .cloned()
            .ok_or_else(|| "未找到订阅源".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (src, status.binary_path.ok_or_else(|| "请先下载 Mihomo 内核".to_string())?)
    };

    let delay = match mihomo::test_node_delay(&source, &node_name, &binary_path).await {
        Ok(ms) => ms,
        Err(_) => -1,
    };

    if let Ok(mut guard) = app_state.0.lock() {
        if let Some(src) = guard
            .settings
            .mihomo_sources
            .iter_mut()
            .find(|s| s.id == source_id)
        {
            if let Some(n) = src.nodes.iter_mut().find(|n| n.name == node_name) {
                n.delay_ms = Some(delay);
                n.last_tested_at = Some(chrono::Utc::now().timestamp());
            }
        }
        let _ = store::save_state(&guard);
    }

    Ok(delay)
}

#[tauri::command]
pub async fn set_global_mihomo_node(
    app_state: State<'_, AppState>,
    source_id: Option<String>,
    node_name: Option<String>,
) -> Result<BootstrapPayload, String> {
    let (bootstrap, accounts_snap, settings_snap, bin) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        guard.settings.global_mihomo_source_id = source_id;
        guard.settings.global_mihomo_node_name = node_name;
        store::save_state(&guard)?;
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path).binary_path;
        (
            build_bootstrap(&guard),
            guard.accounts.clone(),
            guard.settings.clone(),
            bin,
        )
    };
    hot_rebind_active_routes(accounts_snap, settings_snap, bin).await;
    Ok(bootstrap)
}

#[tauri::command]
pub async fn check_exit_ip(
    app_state: State<'_, AppState>,
    account_id: Option<String>,
) -> Result<ProxyExitInfo, String> {
    let (account, settings, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let target = account_id
            .as_deref()
            .or(guard.current_account_id.as_deref())
            .and_then(|id| guard.accounts.iter().find(|a| a.id == id).cloned());
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (target, guard.settings.clone(), status.binary_path)
    };
    let proxy = mihomo::resolve_live_proxy(account.as_ref(), &settings, binary_path.as_deref()).await?;
    mihomo::check_exit_ip(&proxy).await
}

#[tauri::command]
pub async fn auto_select_fastest_node(
    app_state: State<'_, AppState>,
    account_id: String,
) -> Result<(BootstrapPayload, String, i32), String> {
    let (account, settings, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let acc = guard
            .accounts
            .iter()
            .find(|a| a.id == account_id)
            .cloned()
            .ok_or_else(|| "未找到目标账号".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (
            acc,
            guard.settings.clone(),
            status.binary_path.ok_or_else(|| "请先安装 Mihomo 内核".to_string())?,
        )
    };

    let (source_id, failed_node, is_global) = if account.proxy_config.mode == "mihomoNode" {
        (
            account
                .proxy_config
                .mihomo_source_id
                .clone()
                .ok_or("账号未绑定订阅源")?,
            account
                .proxy_config
                .mihomo_node_name
                .clone()
                .unwrap_or_default(),
            false,
        )
    } else {
        (
            settings
                .global_mihomo_source_id
                .clone()
                .ok_or("未设置全局代理订阅源")?,
            settings
                .global_mihomo_node_name
                .clone()
                .unwrap_or_default(),
            true,
        )
    };

    let source = settings
        .mihomo_sources
        .iter()
        .find(|s| s.id == source_id)
        .cloned()
        .ok_or("未找到订阅源")?;

    let candidates = mihomo::candidate_replacement_nodes(&source, &failed_node, 6);
    if candidates.is_empty() {
        return Err("没有其他候选节点".to_string());
    }

    let mut best: Option<(String, i32)> = None;
    for cand in candidates {
        if let Ok(ms) = mihomo::test_node_delay(&source, &cand.name, &binary_path).await {
            if ms > 0 && best.as_ref().map(|(_, d)| ms < *d).unwrap_or(true) {
                best = Some((cand.name, ms));
            }
        }
    }
    let (winner, delay) = best.ok_or("同组候选节点全部测速超时".to_string())?;

    let (bootstrap, accounts_snap, settings_snap, bin) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        if is_global {
            guard.settings.global_mihomo_source_id = Some(source_id);
            guard.settings.global_mihomo_node_name = Some(winner.clone());
        } else if let Some(slot) = guard.accounts.iter_mut().find(|a| a.id == account_id) {
            slot.proxy_config = AccountProxyConfig {
                mode: "mihomoNode".to_string(),
                custom_url: None,
                preset_id: None,
                mihomo_source_id: Some(source_id),
                mihomo_node_name: Some(winner.clone()),
            };
        }
        store::save_state(&guard)?;
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path).binary_path;
        (
            build_bootstrap(&guard),
            guard.accounts.clone(),
            guard.settings.clone(),
            bin,
        )
    };
    hot_rebind_active_routes(accounts_snap, settings_snap, bin).await;
    Ok((bootstrap, winner, delay))
}

// MARK: - v1.3.2 Fixed Local Port Mappings (BitBrowser / Third-Party SOCKS5 & HTTP) & v1.3.3 App Traffic Reset

fn next_available_mapping_port(existing: &[LocalProxyPortMapping]) -> u16 {
    let used: std::collections::HashSet<u16> = existing.iter().map(|m| m.port).collect();
    let mut candidate: u16 = 18001;
    while used.contains(&candidate) && candidate < 65000 {
        candidate += 1;
    }
    candidate
}

#[tauri::command]
pub async fn add_or_start_port_mapping(
    app_state: State<'_, AppState>,
    source_id: String,
    node_name: String,
    preferred_port: Option<u16>,
    label: Option<String>,
) -> Result<(BootstrapPayload, LocalProxyPortMapping), String> {
    let (source, binary_path, mapping) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        let bin = status
            .binary_path
            .ok_or_else(|| "请先在代理中心安装 Mihomo 内核".to_string())?;
        let src = guard
            .settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == source_id)
            .cloned()
            .ok_or_else(|| "所属订阅源已不存在".to_string())?;

        let mapping = if let Some(slot) = guard
            .settings
            .local_port_mappings
            .iter_mut()
            .find(|m| m.source_id == source_id && m.node_name == node_name)
        {
            slot.enabled = true;
            slot.clone()
        } else {
            let port = match preferred_port {
                Some(p) if p >= 1024 => {
                    if guard.settings.local_port_mappings.iter().any(|m| m.port == p) {
                        return Err(format!("端口 {p} 已被另一条映射占用"));
                    }
                    p
                }
                Some(_) => return Err("端口号需在 1024–65535 之间".to_string()),
                None => next_available_mapping_port(&guard.settings.local_port_mappings),
            };
            let new_m = LocalProxyPortMapping {
                id: uuid::Uuid::new_v4().to_string(),
                source_id: source_id.clone(),
                node_name: node_name.clone(),
                port,
                enabled: true,
                label: label.unwrap_or_default().trim().to_string(),
            };
            guard.settings.local_port_mappings.push(new_m.clone());
            new_m
        };
        store::save_state(&guard)?;
        (src, bin, mapping)
    };

    mihomo::ensure_fixed_port_proxy_url(
        &source,
        &mapping.node_name,
        &binary_path,
        &mapping.route_key(),
        mapping.port,
    )
    .await?;

    let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    Ok((build_bootstrap(&guard), mapping))
}

#[tauri::command]
pub async fn toggle_port_mapping(
    app_state: State<'_, AppState>,
    mapping_id: String,
    enabled: bool,
) -> Result<BootstrapPayload, String> {
    let (mapping, source_opt, binary_path) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let slot = guard
            .settings
            .local_port_mappings
            .iter_mut()
            .find(|m| m.id == mapping_id)
            .ok_or_else(|| "未找到该端口映射".to_string())?;
        slot.enabled = enabled;
        let cloned = slot.clone();
        store::save_state(&guard)?;
        let src = guard
            .settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == cloned.source_id)
            .cloned();
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path).binary_path;
        (cloned, src, bin)
    };

    if enabled {
        let bin = binary_path.ok_or_else(|| "请先安装 Mihomo 内核".to_string())?;
        let src = source_opt.ok_or_else(|| "所属订阅源已不存在".to_string())?;
        mihomo::ensure_fixed_port_proxy_url(
            &src,
            &mapping.node_name,
            &bin,
            &mapping.route_key(),
            mapping.port,
        )
        .await?;
    } else {
        proxy_router::stop_route(&mapping.route_key());
    }

    let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    if !enabled {
        let listening_keys: std::collections::HashSet<String> = proxy_router::list_all_stats()
            .into_iter()
            .filter(|r| r.is_listening)
            .map(|r| r.route_key)
            .collect();
        let keep_keys =
            collect_active_mihomo_tunnel_keys(&guard.accounts, &guard.settings, &listening_keys);
        mihomo::prune_unused_tunnels(&keep_keys);
    }
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn update_port_mapping(
    app_state: State<'_, AppState>,
    mapping_id: String,
    new_port: u16,
    new_label: String,
) -> Result<BootstrapPayload, String> {
    if new_port < 1024 {
        return Err("端口号需在 1024–65535 之间".to_string());
    }
    let (old_port, updated, source_opt, binary_path) = {
        let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        if guard
            .settings
            .local_port_mappings
            .iter()
            .any(|m| m.id != mapping_id && m.port == new_port)
        {
            return Err(format!("端口 {new_port} 已被另一条映射占用"));
        }
        let slot = guard
            .settings
            .local_port_mappings
            .iter_mut()
            .find(|m| m.id == mapping_id)
            .ok_or_else(|| "未找到该端口映射".to_string())?;
        let old_p = slot.port;
        slot.port = new_port;
        slot.label = new_label.trim().to_string();
        let cloned = slot.clone();
        store::save_state(&guard)?;
        let src = guard
            .settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == cloned.source_id)
            .cloned();
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path).binary_path;
        (old_p, cloned, src, bin)
    };

    if updated.enabled {
        if old_port != new_port {
            proxy_router::stop_route(&updated.route_key());
        }
        let bin = binary_path.ok_or_else(|| "请先安装 Mihomo 内核".to_string())?;
        let src = source_opt.ok_or_else(|| "所属订阅源已不存在".to_string())?;
        mihomo::ensure_fixed_port_proxy_url(
            &src,
            &updated.node_name,
            &bin,
            &updated.route_key(),
            updated.port,
        )
        .await?;
    }

    let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn delete_port_mapping(
    app_state: State<'_, AppState>,
    mapping_id: String,
) -> Result<BootstrapPayload, String> {
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    if let Some(m) = guard
        .settings
        .local_port_mappings
        .iter()
        .find(|m| m.id == mapping_id)
    {
        proxy_router::stop_route(&m.route_key());
    }
    guard
        .settings
        .local_port_mappings
        .retain(|m| m.id != mapping_id);
    store::save_state(&guard)?;
    let listening_keys: std::collections::HashSet<String> = proxy_router::list_all_stats()
        .into_iter()
        .filter(|r| r.is_listening)
        .map(|r| r.route_key)
        .collect();
    let keep_keys =
        collect_active_mihomo_tunnel_keys(&guard.accounts, &guard.settings, &listening_keys);
    mihomo::prune_unused_tunnels(&keep_keys);
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn check_port_mapping_exit_ip(
    app_state: State<'_, AppState>,
    mapping_id: String,
) -> Result<ProxyExitInfo, String> {
    let (mapping, source, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let m = guard
            .settings
            .local_port_mappings
            .iter()
            .find(|m| m.id == mapping_id)
            .cloned()
            .ok_or_else(|| "未找到该端口映射".to_string())?;
        let src = guard
            .settings
            .mihomo_sources
            .iter()
            .find(|s| s.id == m.source_id)
            .cloned()
            .ok_or_else(|| "所属订阅源已不存在".to_string())?;
        let bin = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path)
            .binary_path
            .ok_or_else(|| "请先安装 Mihomo 内核".to_string())?;
        (m, src, bin)
    };

    if proxy_router::get_route_stats(&mapping.route_key())
        .map(|s| !s.is_listening)
        .unwrap_or(true)
    {
        mihomo::ensure_fixed_port_proxy_url(
            &source,
            &mapping.node_name,
            &binary_path,
            &mapping.route_key(),
            mapping.port,
        )
        .await?;
    }

    mihomo::check_exit_ip(&ResolvedProxy::ProxyUrl(mapping.socks5_url())).await
}

#[tauri::command]
pub fn reset_source_app_traffic(
    app_state: State<'_, AppState>,
    source_id: String,
) -> Result<BootstrapPayload, String> {
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    flush_app_traffic_deltas_into_state(&mut guard);
    if let Some(src) = guard
        .settings
        .mihomo_sources
        .iter_mut()
        .find(|s| s.id == source_id)
    {
        src.app_tracked_bytes = 0;
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

// MARK: - v1.3.2 Portable Account + 2FA Batch Import / Export

#[tauri::command]
pub async fn export_accounts_to_file(
    app_state: State<'_, AppState>,
    account_ids: Vec<String>,
) -> Result<ExportAccountsResult, String> {
    let (targets, two_factor_items, is_selected) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        if !account_ids.is_empty() {
            let set: std::collections::HashSet<String> = account_ids.into_iter().collect();
            let list: Vec<AntigravityAccount> = guard
                .accounts
                .iter()
                .filter(|a| set.contains(&a.id))
                .cloned()
                .collect();
            (list, guard.two_factor_items.clone(), true)
        } else {
            (guard.accounts.clone(), guard.two_factor_items.clone(), false)
        }
    };

    if targets.is_empty() {
        return Err("暂无可导出的账号".to_string());
    }

    let stamp = chrono::Local::now().format("%Y%m%d-%H%M").to_string();
    let count = targets.len();
    let default_name = if is_selected {
        format!("hakimi-accounts-selected-{count}-{stamp}.json")
    } else {
        format!("hakimi-accounts-all-{count}-{stamp}.json")
    };
    let title = if is_selected {
        format!("批量导出已勾选的 {count} 个账号")
    } else {
        format!("导出全部 {count} 个账号（含关联 2FA）")
    };

    let dest_opt = tokio::task::spawn_blocking(move || {
        store::pick_save_file_dialog(
            &title,
            &default_name,
            "JSON 账号文件",
            &["json".to_string()],
        )
    })
    .await
    .map_err(|e| format!("保存文件弹窗异常: {e}"))??;

    let Some(dest_path) = dest_opt else {
        return Ok(ExportAccountsResult {
            count: 0,
            file_name: String::new(),
            cancelled: true,
        });
    };

    let bytes = store::encode_transfer_bundle(&targets, &two_factor_items)?;
    std::fs::write(&dest_path, &bytes).map_err(|e| format!("写入导出文件失败: {e}"))?;

    let file_name = std::path::Path::new(&dest_path)
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or(dest_path);

    Ok(ExportAccountsResult {
        count,
        file_name,
        cancelled: false,
    })
}

#[tauri::command]
pub async fn import_accounts_from_files(
    app_state: State<'_, AppState>,
) -> Result<ImportAccountsResult, String> {
    let paths = tokio::task::spawn_blocking(|| {
        store::pick_files_multi_dialog(
            "导入账号 JSON 文件（支持多选批量导入）",
            "JSON 账号文件",
            &["json".to_string()],
        )
    })
    .await
    .map_err(|e| format!("打开文件弹窗异常: {e}"))??;

    if paths.is_empty() {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        return Ok(ImportAccountsResult {
            bootstrap: build_bootstrap(&guard),
            added: 0,
            updated: 0,
            two_factor_added: 0,
            errors: Vec::new(),
            cancelled: true,
        });
    }

    let mut total_added = 0usize;
    let mut total_updated = 0usize;
    let mut total_2fa_added = 0usize;
    let mut errors: Vec<String> = Vec::new();

    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;

    for path in paths {
        let file_name = std::path::Path::new(&path)
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_else(|| path.clone());
        let data = match std::fs::read(&path) {
            Ok(d) => d,
            Err(e) => {
                errors.push(format!("{file_name}: 读取失败 ({e})"));
                continue;
            }
        };
        let bundle = match store::decode_transfer_bundle(&data) {
            Ok(b) => b,
            Err(e) => {
                errors.push(format!("{file_name}: {e}"));
                continue;
            }
        };

        for incoming in bundle.accounts {
            if let Some(existing) = guard
                .accounts
                .iter_mut()
                .find(|a| a.email.eq_ignore_ascii_case(&incoming.email))
            {
                existing.token = incoming.token;
                if existing.notes.as_deref().map(|s| s.is_empty()).unwrap_or(true) {
                    existing.notes = incoming.notes;
                }
                if existing.tags.is_empty() {
                    existing.tags = incoming.tags;
                }
                if existing.name.is_none() {
                    existing.name = incoming.name;
                }
                if existing.avatar_url.is_none() {
                    existing.avatar_url = incoming.avatar_url;
                }
                if existing.quota.is_none() {
                    existing.quota = incoming.quota;
                }
                if existing.subscription_tier.is_none() {
                    existing.subscription_tier = incoming.subscription_tier;
                }
                existing.disabled = incoming.disabled;
                existing.disabled_reason = incoming.disabled_reason;
                total_updated += 1;
            } else {
                guard.accounts.push(incoming);
                total_added += 1;
            }
        }

        for mut tfa in bundle.two_factor_items {
            tfa.secret = totp::normalize_base32(&tfa.secret);
            if let Some(matched) = guard
                .accounts
                .iter()
                .find(|a| a.email.eq_ignore_ascii_case(&tfa.label))
            {
                tfa.linked_account_id = Some(matched.id.clone());
            }
            let exists = guard.two_factor_items.iter().any(|e| {
                e.secret == tfa.secret && e.label.eq_ignore_ascii_case(&tfa.label)
            });
            if !exists {
                guard.two_factor_items.push(tfa);
                total_2fa_added += 1;
            }
        }
    }

    if total_added > 0 || total_updated > 0 || total_2fa_added > 0 {
        store::save_state(&guard)?;
    }

    Ok(ImportAccountsResult {
        bootstrap: build_bootstrap(&guard),
        added: total_added,
        updated: total_updated,
        two_factor_added: total_2fa_added,
        errors,
        cancelled: false,
    })
}

async fn try_find_failover(
    account: &AntigravityAccount,
    settings: &AppSettings,
    binary_path: Option<&str>,
    reason: &str,
) -> Option<ProxyFailoverSuggestion> {
    let bin = binary_path?;
    let (sid, node_name) = if account.proxy_config.mode == "mihomoNode" {
        (
            account.proxy_config.mihomo_source_id.as_deref()?,
            account.proxy_config.mihomo_node_name.as_deref()?,
        )
    } else {
        (
            settings.global_mihomo_source_id.as_deref()?,
            settings.global_mihomo_node_name.as_deref()?,
        )
    };
    let source = settings.mihomo_sources.iter().find(|s| s.id == sid)?;
    let candidates = mihomo::candidate_replacement_nodes(source, node_name, 5);
    let mut best: Option<(String, i32)> = None;
    for cand in candidates {
        if let Ok(ms) = mihomo::test_node_delay(source, &cand.name, bin).await {
            if ms > 0 && best.as_ref().map(|(_, d)| ms < *d).unwrap_or(true) {
                best = Some((cand.name, ms));
            }
        }
    }
    let (winner, ms) = best?;
    Some(ProxyFailoverSuggestion {
        account_id: account.id.clone(),
        account_email: account.email.clone(),
        source_id: source.id.clone(),
        source_name: source.name.clone(),
        failed_node_name: node_name.to_string(),
        suggested_node_name: winner,
        suggested_delay_ms: Some(ms),
        reason: reason.to_string(),
    })
}

// MARK: - 2FA Commands

#[tauri::command]
pub fn generate_all_totp_codes(
    app_state: State<'_, AppState>,
) -> Result<Vec<TwoFactorCode>, String> {
    let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    let now = chrono::Utc::now().timestamp().max(0) as u64;
    Ok(guard
        .two_factor_items
        .iter()
        .filter_map(|e| totp::generate_totp(e, now))
        .collect())
}

#[tauri::command]
pub fn import_two_factor(
    app_state: State<'_, AppState>,
    raw_input: String,
    default_issuer: String,
    default_label: String,
    linked_account_id: Option<String>,
) -> Result<(BootstrapPayload, usize), String> {
    let mut parsed = totp::parse_import_input(&raw_input, &default_issuer, &default_label)?;
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    let mut added = 0usize;

    for entry in &mut parsed {
        if entry.linked_account_id.is_none() {
            if let Some(ref lid) = linked_account_id {
                if !lid.is_empty() {
                    entry.linked_account_id = Some(lid.clone());
                }
            } else if let Some(acc) = guard
                .accounts
                .iter()
                .find(|a| a.email.eq_ignore_ascii_case(&entry.label))
            {
                entry.linked_account_id = Some(acc.id.clone());
            }
        }
        if !guard.two_factor_items.iter().any(|existing| {
            existing.secret == entry.secret && existing.label.eq_ignore_ascii_case(&entry.label)
        }) {
            guard.two_factor_items.push(entry.clone());
            added += 1;
        }
    }

    store::save_state(&guard)?;
    Ok((build_bootstrap(&guard), added))
}

#[tauri::command]
pub fn delete_two_factor(
    app_state: State<'_, AppState>,
    entry_id: String,
) -> Result<BootstrapPayload, String> {
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    guard.two_factor_items.retain(|e| e.id != entry_id);
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub fn save_two_factor(
    app_state: State<'_, AppState>,
    entry: TwoFactorEntry,
) -> Result<BootstrapPayload, String> {
    let norm = totp::normalize_base32(&entry.secret);
    totp::decode_base32_secret(&norm)?;
    let mut normalized_entry = entry;
    normalized_entry.secret = norm;
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    if let Some(slot) = guard
        .two_factor_items
        .iter_mut()
        .find(|e| e.id == normalized_entry.id)
    {
        *slot = normalized_entry;
    } else {
        guard.two_factor_items.push(normalized_entry);
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub fn preview_totp(
    secret: String,
    digits: u32,
    period: u64,
    algorithm: String,
) -> Option<TwoFactorCode> {
    totp::preview_totp(&secret, digits, period, &algorithm)
}

#[tauri::command]
pub fn export_totp_uri(
    app_state: State<'_, AppState>,
    entry_id: String,
) -> Result<String, String> {
    let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    let entry = guard
        .two_factor_items
        .iter()
        .find(|e| e.id == entry_id)
        .ok_or_else(|| "未找到该 2FA 条目".to_string())?;
    Ok(totp::export_otpauth_uri(entry))
}

// MARK: - Plugin Commands

#[tauri::command]
pub fn refresh_plugins() -> Vec<InstalledPlugin> {
    plugins::scan_installed_plugins()
}

#[tauri::command]
pub fn toggle_plugin(plugin_id: String, enabled: bool) -> Result<Vec<InstalledPlugin>, String> {
    plugins::toggle_plugin_enabled(&plugin_id, enabled)?;
    Ok(plugins::scan_installed_plugins())
}

#[tauri::command]
pub async fn install_plugin(
    app: AppHandle,
    app_state: State<'_, AppState>,
    repo_url: String,
) -> Result<(Vec<InstalledPlugin>, String), String> {
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let app_clone = app.clone();
    let name = plugins::install_plugin_from_github(&repo_url, &proxy, move |line| {
        let _ = app_clone.emit("plugin-log", line);
    })
    .await?;
    Ok((plugins::scan_installed_plugins(), name))
}

#[tauri::command]
pub async fn install_plugin_local(
    app: AppHandle,
    app_state: State<'_, AppState>,
    local_dir: String,
) -> Result<(Vec<InstalledPlugin>, String), String> {
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let app_clone = app.clone();
    let name = plugins::install_plugin_from_local(&local_dir, &proxy, move |line| {
        let _ = app_clone.emit("plugin-log", line);
    })
    .await?;
    Ok((plugins::scan_installed_plugins(), name))
}

#[tauri::command]
pub fn uninstall_plugin(
    app: AppHandle,
    plugin_id: String,
    purge_data: Option<bool>,
) -> Result<Vec<InstalledPlugin>, String> {
    let app_clone = app.clone();
    plugins::uninstall_plugin(&plugin_id, purge_data.unwrap_or(false), move |line| {
        let _ = app_clone.emit("plugin-log", line);
    })?;
    Ok(plugins::scan_installed_plugins())
}

#[tauri::command]
pub fn open_plugins_folder() -> Result<(), String> {
    plugins::open_plugins_folder()
}

// MARK: - Update & Misc Commands

#[tauri::command]
pub async fn check_for_updates(
    app_state: State<'_, AppState>,
    force: Option<bool>,
) -> Result<Option<AppReleaseInfo>, String> {
    let skipped = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        guard.settings.skipped_update_version.clone()
    };
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let rel = updater::check_for_updates(&proxy).await?;
    if !force.unwrap_or(false) {
        if let Some(ref r) = rel {
            if !skipped.is_empty() && (skipped == r.version || skipped == r.tag_name) {
                return Ok(None);
            }
        }
    }
    Ok(rel)
}

#[tauri::command]
pub fn skip_update_version(
    app_state: State<'_, AppState>,
    version: String,
) -> Result<BootstrapPayload, String> {
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    guard.settings.skipped_update_version = version;
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

#[tauri::command]
pub async fn download_and_install_update(
    app_state: State<'_, AppState>,
    release: AppReleaseInfo,
) -> Result<(), String> {
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    updater::download_and_launch_installer(&release, &proxy).await
}

#[tauri::command]
pub fn open_url(url: String) -> Result<(), String> {
    store::open_external_url(&url)
}

#[tauri::command]
pub fn open_path(path: String) -> Result<(), String> {
    store::open_external_url(&path)
}

#[tauri::command]
pub async fn pick_file(
    title: String,
    filter_label: String,
    extensions: Vec<String>,
) -> Result<Option<String>, String> {
    tokio::task::spawn_blocking(move || store::pick_file_dialog(&title, &filter_label, &extensions))
        .await
        .map_err(|e| format!("文件选择弹窗异常: {e}"))?
}

#[tauri::command]
pub async fn pick_folder(title: String) -> Result<Option<String>, String> {
    tokio::task::spawn_blocking(move || store::pick_folder_dialog(&title))
        .await
        .map_err(|e| format!("文件夹选择弹窗异常: {e}"))?
}

#[tauri::command]
pub fn read_image_data_url(path: String) -> Result<String, String> {
    store::read_image_as_data_url(&path)
}

#[tauri::command]
pub async fn build_cli_command(
    app_state: State<'_, AppState>,
    account_id: String,
    cli_path: Option<String>,
    working_dir: Option<String>,
) -> Result<String, String> {
    let (account, settings, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let acc = guard
            .accounts
            .iter()
            .find(|a| a.id == account_id)
            .cloned()
            .ok_or_else(|| "未找到目标账号".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (acc, guard.settings.clone(), status.binary_path)
    };
    let proxy = mihomo::resolve_live_proxy(Some(&account), &settings, binary_path.as_deref())
        .await
        .unwrap_or(ResolvedProxy::FollowSystem);
    let eff_cli = cli_path.unwrap_or(settings.cli_launch_path);
    let eff_dir = working_dir.unwrap_or(settings.cli_working_directory);
    Ok(launcher::build_cli_launch_command(&eff_cli, &eff_dir, &proxy))
}

#[tauri::command]
pub async fn get_token_usage_dashboard(
    range: Option<String>,
    source_filter: Option<String>,
    granularity: Option<String>,
    force_rescan: Option<bool>,
) -> Result<TokenUsageDashboardSnapshot, String> {
    let r = range.unwrap_or_else(|| "30d".to_string());
    let s = source_filter.unwrap_or_else(|| "all".to_string());
    let g = granularity.unwrap_or_else(|| "day".to_string());
    let f = force_rescan.unwrap_or(false);
    tokio::task::spawn_blocking(move || token_usage::build_dashboard(&r, &s, &g, f))
        .await
        .map_err(|e| format!("扫描本地 Token 用量失败: {e}"))
}

#[tauri::command]
pub async fn detect_client_versions_cmd(
    app_state: State<'_, AppState>,
) -> Result<ClientVersionStatus, String> {
    let (desktop_path, cli_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        (
            guard.settings.desktop_launch_path.clone(),
            guard.settings.cli_launch_path.clone(),
        )
    };
    tokio::task::spawn_blocking(move || launcher::detect_client_versions(&desktop_path, &cli_path))
        .await
        .map_err(|e| format!("检测客户端版本失败: {e}"))
}

#[tauri::command]
pub async fn build_isolated_cli_command(
    app_state: State<'_, AppState>,
    account_id: String,
    cli_path: Option<String>,
    working_dir: Option<String>,
) -> Result<String, String> {
    let (account, settings, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let acc = guard
            .accounts
            .iter()
            .find(|a| a.id == account_id)
            .cloned()
            .ok_or_else(|| "未找到目标账号".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (acc, guard.settings.clone(), status.binary_path)
    };
    let proxy = mihomo::resolve_live_proxy(Some(&account), &settings, binary_path.as_deref())
        .await
        .unwrap_or(ResolvedProxy::FollowSystem);
    let eff_cli = cli_path.unwrap_or(settings.cli_launch_path);
    let eff_dir = working_dir.unwrap_or(settings.cli_working_directory);
    launcher::build_isolated_cli_launch_command(&account, &eff_cli, &eff_dir, &proxy)
}

#[tauri::command]
pub async fn launch_isolated_cli(
    app_state: State<'_, AppState>,
    account_id: String,
    cli_path: Option<String>,
    working_dir: Option<String>,
    terminal: Option<String>,
) -> Result<String, String> {
    let (account, settings, binary_path) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        let acc = guard
            .accounts
            .iter()
            .find(|a| a.id == account_id)
            .cloned()
            .ok_or_else(|| "未找到目标账号".to_string())?;
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (acc, guard.settings.clone(), status.binary_path)
    };
    let proxy = mihomo::resolve_live_proxy(Some(&account), &settings, binary_path.as_deref())
        .await
        .unwrap_or(ResolvedProxy::FollowSystem);
    let eff_cli = cli_path.unwrap_or(settings.cli_launch_path);
    let eff_dir = working_dir.unwrap_or(settings.cli_working_directory);
    let eff_term = terminal.unwrap_or(settings.default_terminal);
    launcher::launch_isolated_cli_in_terminal(&account, &eff_cli, &eff_dir, &eff_term, &proxy)?;
    Ok(account.email)
}

#[tauri::command]
pub async fn launch_cli_update(app_state: State<'_, AppState>) -> Result<(), String> {
    let (cli_path, terminal) = {
        let guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        (
            guard.settings.cli_launch_path.clone(),
            guard.settings.default_terminal.clone(),
        )
    };
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    launcher::launch_cli_update_in_terminal(&cli_path, &terminal, &proxy)
}

async fn resolve_current_or_global_proxy(app_state: &State<'_, AppState>) -> ResolvedProxy {
    let (acc, settings, bin) = {
        let Ok(guard) = app_state.0.lock() else {
            return ResolvedProxy::FollowSystem;
        };
        let cur = guard
            .current_account_id
            .as_deref()
            .and_then(|id| guard.accounts.iter().find(|a| a.id == id).cloned());
        let status = mihomo::detect_engine_status(&guard.settings.custom_mihomo_binary_path);
        (cur, guard.settings.clone(), status.binary_path)
    };
    mihomo::resolve_live_proxy(acc.as_ref(), &settings, bin.as_deref())
        .await
        .unwrap_or(ResolvedProxy::FollowSystem)
}
