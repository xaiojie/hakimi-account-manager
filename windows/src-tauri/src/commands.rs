use crate::credentials;
use crate::launcher;
use crate::mihomo;
use crate::models::{
    AccountProxyConfig, AntigravityAccount, AppReleaseInfo, AppSettings, InstalledPlugin,
    MihomoEngineStatus, MihomoProxySource, PersistedState, ProxyExitInfo, ProxyFailoverSuggestion,
    ProxyRouteStats, RecommendedAccountCandidate, ResolvedProxy, TwoFactorEntry,
};
use crate::oauth::{self, OAuthSessionInfo};
use crate::plugins;
use crate::proxy_router;
use crate::quota;
use crate::store;
use crate::totp::{self, TwoFactorCode};
use crate::updater;
use serde::Serialize;
use std::sync::Mutex;
use tauri::State;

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
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SwitchOutcome {
    pub state: PersistedState,
    pub routes: Vec<ProxyRouteStats>,
    pub proxy_port: Option<u16>,
    pub failover_suggestion: Option<ProxyFailoverSuggestion>,
}

fn build_bootstrap(state: &PersistedState) -> BootstrapPayload {
    let mihomo_status = mihomo::detect_engine_status(&state.settings.custom_mihomo_binary_path);
    let recommended_best = quota::recommend_best_account(
        &state.accounts,
        state.current_account_id.as_deref(),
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
    }
}

#[tauri::command]
pub async fn get_bootstrap(app_state: State<'_, AppState>) -> Result<BootstrapPayload, String> {
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    let mut changed = false;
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
    Ok(build_bootstrap(&guard))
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
    let prev_autostart = {
        let g = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
        g.settings.launch_at_login
    };
    if settings.launch_at_login != prev_autostart {
        let _ = store::set_launch_at_login(settings.launch_at_login)?;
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
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    if let Some(slot) = guard.accounts.iter_mut().find(|a| a.id == account.id) {
        *slot = account;
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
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
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    for acc in &mut guard.accounts {
        if set.contains(&acc.id) {
            acc.proxy_config = proxy_config.clone();
        }
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

// MARK: - OAuth Commands

#[tauri::command]
pub async fn start_oauth(expected_email: Option<String>) -> Result<OAuthSessionInfo, String> {
    let session = oauth::start_oauth_session(expected_email).await?;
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
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let res = oauth::complete_manual_oauth(&callback_input, &proxy).await?;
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
        let renewed = oauth::refresh_access_token(&account.token, &proxy).await?;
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
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    if let Some(slot) = guard
        .settings
        .mihomo_sources
        .iter_mut()
        .find(|s| s.id == source_id)
    {
        *slot = refreshed;
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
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
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    guard.settings.global_mihomo_source_id = source_id;
    guard.settings.global_mihomo_node_name = node_name;
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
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
    Ok((build_bootstrap(&guard), winner, delay))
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
    let mut guard = app_state.0.lock().map_err(|_| "状态锁异常".to_string())?;
    if let Some(slot) = guard.two_factor_items.iter_mut().find(|e| e.id == entry.id) {
        *slot = entry;
    } else {
        guard.two_factor_items.push(entry);
    }
    store::save_state(&guard)?;
    Ok(build_bootstrap(&guard))
}

// MARK: - Plugin Commands

#[tauri::command]
pub fn toggle_plugin(plugin_id: String, enabled: bool) -> Result<Vec<InstalledPlugin>, String> {
    plugins::toggle_plugin_enabled(&plugin_id, enabled)?;
    Ok(plugins::scan_installed_plugins())
}

#[tauri::command]
pub async fn install_plugin(
    app_state: State<'_, AppState>,
    repo_url: String,
) -> Result<(Vec<InstalledPlugin>, String), String> {
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    let name = plugins::install_plugin_from_github(&repo_url, &proxy).await?;
    Ok((plugins::scan_installed_plugins(), name))
}

#[tauri::command]
pub fn uninstall_plugin(plugin_id: String) -> Result<Vec<InstalledPlugin>, String> {
    plugins::uninstall_plugin(&plugin_id)?;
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
) -> Result<Option<AppReleaseInfo>, String> {
    let proxy = resolve_current_or_global_proxy(&app_state).await;
    updater::check_for_updates(&proxy).await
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
