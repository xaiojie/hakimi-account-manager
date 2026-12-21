pub mod commands;
pub mod credentials;
pub mod launcher;
pub mod mihomo;
pub mod models;
pub mod oauth;
pub mod plugins;
pub mod proxy_router;
pub mod quota;
pub mod store;
pub mod token_usage;
pub mod totp;
pub mod updater;

use commands::AppState;
use std::sync::Mutex;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{Manager, WindowEvent};

#[cfg(target_os = "windows")]
fn ensure_single_instance_or_focus_existing() -> bool {
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use std::ptr;

    #[link(name = "kernel32")]
    extern "system" {
        fn CreateMutexW(
            lp_mutex_attributes: *const std::ffi::c_void,
            b_initial_owner: i32,
            lp_name: *const u16,
        ) -> *mut std::ffi::c_void;
        fn OpenEventW(
            dw_desired_access: u32,
            b_inherit_handle: i32,
            lp_name: *const u16,
        ) -> *mut std::ffi::c_void;
        fn SetEvent(h_event: *mut std::ffi::c_void) -> i32;
        fn CloseHandle(h_object: *mut std::ffi::c_void) -> i32;
        fn GetLastError() -> u32;
    }

    #[link(name = "user32")]
    extern "system" {
        fn FindWindowW(lp_class_name: *const u16, lp_window_name: *const u16) -> *mut std::ffi::c_void;
        fn ShowWindow(hwnd: *mut std::ffi::c_void, n_cmd_show: i32) -> i32;
        fn SetForegroundWindow(hwnd: *mut std::ffi::c_void) -> i32;
    }

    const ERROR_ALREADY_EXISTS: u32 = 183;
    const EVENT_MODIFY_STATE: u32 = 0x0002;
    const SW_SHOW: i32 = 5;
    const SW_RESTORE: i32 = 9;

    // Separate mutex name when WEBVIEW2_USER_DATA_FOLDER is overridden for dev runs
    let is_custom_profile = std::env::var("WEBVIEW2_USER_DATA_FOLDER")
        .map(|v| !v.trim().is_empty())
        .unwrap_or(false);
    let (mutex_name, event_name) = if is_custom_profile {
        (
            "Local\\HakimiAccountManagerDevInstance",
            "Local\\HakimiAccountManagerDevShowEvent",
        )
    } else {
        (
            "Local\\HakimiAccountManagerSingleInstance",
            "Local\\HakimiAccountManagerShowEvent",
        )
    };

    let wide_mutex: Vec<u16> = OsStr::new(mutex_name)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let handle = unsafe { CreateMutexW(ptr::null(), 1, wide_mutex.as_ptr()) };
    if !handle.is_null() && unsafe { GetLastError() } == ERROR_ALREADY_EXISTS {
        // 1. Signal running instance's wakeup event so it unhides from system tray cleanly
        let wide_evt: Vec<u16> = OsStr::new(event_name)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let evt = unsafe { OpenEventW(EVENT_MODIFY_STATE, 0, wide_evt.as_ptr()) };
        if !evt.is_null() {
            unsafe {
                SetEvent(evt);
                CloseHandle(evt);
            }
        }
        // 2. Also directly restore & foreground via FindWindowW as backup
        let wide_title: Vec<u16> = OsStr::new("哈基米账号管理助手")
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let hwnd = unsafe { FindWindowW(ptr::null(), wide_title.as_ptr()) };
        if !hwnd.is_null() {
            unsafe {
                ShowWindow(hwnd, SW_SHOW);
                ShowWindow(hwnd, SW_RESTORE);
                SetForegroundWindow(hwnd);
            }
        }
        return false;
    }
    // Intentionally leak mutex handle for process lifetime so OS releases it on exit
    true
}

#[cfg(target_os = "windows")]
fn spawn_show_event_listener(app_handle: tauri::AppHandle) {
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use std::ptr;

    #[link(name = "kernel32")]
    extern "system" {
        fn CreateEventW(
            lp_event_attributes: *const std::ffi::c_void,
            b_manual_reset: i32,
            b_initial_state: i32,
            lp_name: *const u16,
        ) -> *mut std::ffi::c_void;
        fn WaitForSingleObject(h_handle: *mut std::ffi::c_void, dw_milliseconds: u32) -> u32;
    }

    const INFINITE: u32 = 0xFFFF_FFFF;
    const WAIT_OBJECT_0: u32 = 0;

    let is_custom_profile = std::env::var("WEBVIEW2_USER_DATA_FOLDER")
        .map(|v| !v.trim().is_empty())
        .unwrap_or(false);
    let event_name = if is_custom_profile {
        "Local\\HakimiAccountManagerDevShowEvent"
    } else {
        "Local\\HakimiAccountManagerShowEvent"
    };

    std::thread::spawn(move || {
        let wide_evt: Vec<u16> = OsStr::new(event_name)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let evt = unsafe { CreateEventW(ptr::null(), 0, 0, wide_evt.as_ptr()) };
        if evt.is_null() {
            return;
        }
        loop {
            let res = unsafe { WaitForSingleObject(evt, INFINITE) };
            if res != WAIT_OBJECT_0 {
                break;
            }
            if let Some(w) = app_handle.get_webview_window("main") {
                let _ = w.show();
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
        }
    });
}

#[cfg(not(target_os = "windows"))]
fn spawn_show_event_listener(_app_handle: tauri::AppHandle) {}

#[cfg(not(target_os = "windows"))]
fn ensure_single_instance_or_focus_existing() -> bool {
    true
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    if !ensure_single_instance_or_focus_existing() {
        return;
    }

    let initial_state = store::load_state();
    let silent_start = initial_state.settings.silent_start_in_menu_bar;

    tauri::Builder::default()
        .manage(AppState(Mutex::new(initial_state)))
        .setup(move |app| {
            let show_i = MenuItem::with_id(app, "show", "打开主窗口", true, None::<&str>)?;
            let launch_desktop_i = MenuItem::with_id(app, "launch_desktop", "快速启动 Antigravity", true, None::<&str>)?;
            let quit_i = MenuItem::with_id(app, "quit", "退出助手（关闭本地代理）", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&show_i, &launch_desktop_i, &quit_i])?;

            let mut tray_builder = TrayIconBuilder::new()
                .menu(&menu)
                .tooltip("哈基米账号管理助手")
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "show" => {
                        if let Some(w) = app.get_webview_window("main") {
                            let _ = w.show();
                            let _ = w.unminimize();
                            let _ = w.set_focus();
                        }
                    }
                    "launch_desktop" => {
                        let state = app.state::<AppState>();
                        let (path, current_id) = state
                            .0
                            .lock()
                            .map(|g| (g.settings.desktop_launch_path.clone(), g.current_account_id.clone()))
                            .unwrap_or_default();
                        let active_proxy = current_id
                            .as_deref()
                            .and_then(|id| proxy_router::get_route_stats(&format!("account:{id}")))
                            .or_else(|| proxy_router::get_route_stats("global"))
                            .filter(|r| r.is_listening)
                            .map(|r| models::ResolvedProxy::ProxyUrl(format!("http://127.0.0.1:{}", r.port)))
                            .unwrap_or(models::ResolvedProxy::FollowSystem);
                        let _ = launcher::launch_desktop(&path, &active_proxy);
                    }
                    "quit" => {
                        proxy_router::shutdown_all();
                        mihomo::shutdown_all_tunnels();
                        app.exit(0);
                    }
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } = event
                    {
                        if let Some(w) = tray.app_handle().get_webview_window("main") {
                            let _ = w.show();
                            let _ = w.unminimize();
                            let _ = w.set_focus();
                        }
                    }
                });

            if let Some(icon) = app.default_window_icon() {
                tray_builder = tray_builder.icon(icon.clone());
            }
            let _ = tray_builder.build(app)?;

            spawn_show_event_listener(app.handle().clone());

            // Sweep orphaned %TEMP%/hakimi-mihomo-* directories left by previous abnormal exits
            mihomo::cleanup_stale_temp_dirs();

            // Auto-start enabled fixed-port local proxy mappings & periodic app-traffic flush
            let boot_settings = app
                .state::<AppState>()
                .0
                .lock()
                .map(|g| g.settings.clone())
                .unwrap_or_default();
            let app_handle_for_bg = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                commands::start_enabled_port_mappings_on_boot(boot_settings).await;
                let mut interval = tokio::time::interval(std::time::Duration::from_secs(5));
                loop {
                    interval.tick().await;
                    let state = app_handle_for_bg.state::<AppState>();
                    let should_save = if let Ok(mut guard) = state.0.lock() {
                        if commands::flush_app_traffic_deltas_into_state(&mut guard) {
                            let _ = store::save_state(&guard);
                            true
                        } else {
                            false
                        }
                    } else {
                        false
                    };
                    let _ = should_save;
                }
            });

            if let Some(w) = app.get_webview_window("main") {
                if silent_start {
                    let _ = w.hide();
                } else {
                    let _ = w.show();
                    let _ = w.unminimize();
                    let _ = w.set_focus();
                }
            }
            Ok(())
        })
        .on_window_event(|window, event| {
            // Hide to Windows system tray on close so active local proxy stays alive for Antigravity
            if let WindowEvent::CloseRequested { api, .. } = event {
                let keep_tray = window
                    .app_handle()
                    .state::<AppState>()
                    .0
                    .lock()
                    .map(|g| g.settings.confirm_quit_when_proxy_active)
                    .unwrap_or(true);
                if keep_tray && (proxy_router::has_active_routes() || launcher::is_antigravity_desktop_running()) {
                    api.prevent_close();
                    let _ = window.hide();
                } else {
                    proxy_router::shutdown_all();
                    mihomo::shutdown_all_tunnels();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            commands::get_bootstrap,
            commands::poll_telemetry,
            commands::detect_client_paths,
            commands::save_settings,
            commands::update_account,
            commands::delete_account,
            commands::apply_batch_proxy,
            commands::start_oauth,
            commands::wait_oauth,
            commands::complete_manual_oauth,
            commands::cancel_oauth,
            commands::switch_and_launch,
            commands::refresh_account_quota,
            commands::download_mihomo_kernel,
            commands::import_local_mihomo_kernel,
            commands::refresh_mihomo_status,
            commands::test_mihomo_nodes_batch,
            commands::add_mihomo_subscription,
            commands::refresh_mihomo_source,
            commands::delete_mihomo_source,
            commands::test_mihomo_node_delay,
            commands::set_global_mihomo_node,
            commands::check_exit_ip,
            commands::auto_select_fastest_node,
            commands::add_or_start_port_mapping,
            commands::toggle_port_mapping,
            commands::update_port_mapping,
            commands::delete_port_mapping,
            commands::check_port_mapping_exit_ip,
            commands::reset_source_app_traffic,
            commands::export_accounts_to_file,
            commands::import_accounts_from_files,
            commands::generate_all_totp_codes,
            commands::import_two_factor,
            commands::delete_two_factor,
            commands::save_two_factor,
            commands::preview_totp,
            commands::export_totp_uri,
            commands::refresh_plugins,
            commands::toggle_plugin,
            commands::install_plugin,
            commands::install_plugin_local,
            commands::uninstall_plugin,
            commands::open_plugins_folder,
            commands::check_for_updates,
            commands::skip_update_version,
            commands::download_and_install_update,
            commands::open_url,
            commands::open_path,
            commands::pick_file,
            commands::pick_folder,
            commands::read_image_data_url,
            commands::build_cli_command,
            commands::get_token_usage_dashboard,
            commands::detect_client_versions_cmd,
            commands::build_isolated_cli_command,
            commands::launch_isolated_cli,
            commands::launch_cli_update,
        ])
        .run(tauri::generate_context!())
        .expect("error while running Hakimi Account Manager");
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::*;

    #[test]
    fn test_totp_rfc6238_and_otpauth_parsing() {
        // RFC 6238 SHA1 test vector: secret "12345678901234567890" -> Base32 "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", t=59 -> 287082 (6 digits)
        let entry = TwoFactorEntry {
            id: "1".into(),
            issuer: "Google".into(),
            label: "test@gmail.com".into(),
            secret: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ".into(),
            digits: 6,
            period: 30,
            algorithm: "SHA1".into(),
            linked_account_id: None,
            notes: None,
            created_at: 0,
        };
        let code = totp::generate_totp(&entry, 59).expect("totp generated");
        assert_eq!(code.code, "287082");

        let parsed = totp::parse_import_input(
            "otpauth://totp/Google:alice@gmail.com?secret=JBSWY3DPEHPK3PXP&issuer=Google",
            "Google",
            "",
        )
        .expect("parse otpauth");
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].label, "alice@gmail.com");
        assert_eq!(parsed[0].secret, "JBSWY3DPEHPK3PXP");
    }

    #[test]
    fn test_mihomo_yaml_group_and_pass_rule_filtering() {
        let yaml = r#"
proxies:
  - { name: "美国01", type: vless, server: 1.1.1.1, port: 443 }
  - { name: "美国02", type: vless, server: 1.1.1.2, port: 443 }
proxy-groups:
  - name: "美国节点"
    type: select
    proxies: ["美国01", "美国02", "DIRECT", "PASS-RULE"]
  - name: "PASS-RULE"
    type: pass
    proxies: ["DIRECT"]
"#;
        let (nodes, is_json) = mihomo::parse_mihomo_nodes(yaml).expect("parse yaml");
        assert!(!is_json);
        assert!(!nodes.iter().any(|n| n.name == "PASS-RULE"));
        let grp = nodes.iter().find(|n| n.name == "美国节点").expect("group");
        assert!(grp.is_group);
        assert_eq!(grp.members, vec!["美国01", "美国02"]);
    }

    #[test]
    fn test_exit_ip_parser_and_region_restriction() {
        let us = br#"{"success":true,"ip":"45.76.12.34","country":"United States","country_code":"US","city":"LA"}"#;
        let info = mihomo::parse_exit_json(us, 150).expect("us parsed");
        assert_eq!(info.flag_emoji, "🇺🇸");
        assert_eq!(info.country_name, "美国");
        assert!(!info.is_restricted_region);

        let hk = br#"{"ip":"103.10.20.30","country":"Hong Kong","country_code":"HK"}"#;
        let hk_info = mihomo::parse_exit_json(hk, 40).expect("hk parsed");
        assert!(hk_info.is_restricted_region);
    }

    #[test]
    fn test_quota_advisor_and_version_comparison() {
        assert_eq!(
            updater::compare_versions("1.3.0", "1.2.1"),
            std::cmp::Ordering::Greater
        );
        assert_eq!(
            updater::compare_versions("v1.2.1", "1.2.1"),
            std::cmp::Ordering::Equal
        );
        let tok = TokenInfo {
            access_token: "a".into(),
            refresh_token: "r".into(),
            expires_in: 3600,
            expiry_timestamp: 9999999999,
            token_type: "Bearer".into(),
            id_token: None,
            granted_scopes: None,
            project_id: None,
            oauth_client_key: None,
        };
        let q = |pct: i32| QuotaSnapshot {
            groups: vec![QuotaGroup {
                name: "Claude".into(),
                description: None,
                buckets: vec![QuotaBucket {
                    id: "c5".into(),
                    display_name: "Claude".into(),
                    window: "5h".into(),
                    percentage: pct,
                    remaining_fraction: pct as f64 / 100.0,
                    reset_time: None,
                    is_exhausted: pct == 0,
                }],
            }],
            credits_remaining: Some(0),
            subscription_tier: Some("PRO".into()),
            last_updated: 0,
            is_forbidden: false,
        };
        let a1 = AntigravityAccount {
            id: "1".into(),
            email: "a@gmail.com".into(),
            name: None,
            avatar_url: None,
            notes: None,
            tags: vec![],
            token: tok.clone(),
            quota: Some(q(10)),
            quota_error: None,
            subscription_tier: Some("PRO".into()),
            disabled: false,
            disabled_reason: None,
            proxy_config: AccountProxyConfig::default(),
            created_at: 1,
            last_used_at: 1,
            last_switched_at: None,
        };
        let a2 = AntigravityAccount {
            id: "2".into(),
            email: "b@gmail.com".into(),
            notes: Some("满血号".into()),
            quota: Some(q(100)),
            ..a1.clone()
        };
        let best = quota::recommend_best_account(&[a1, a2], Some("1")).expect("best");
        assert_eq!(best.account_id, "2");
        assert_eq!(best.min_percentage, 100);

        assert_eq!(
            oauth::parse_windows_proxy_server("127.0.0.1:7897").as_deref(),
            Some("http://127.0.0.1:7897")
        );
        assert_eq!(
            oauth::parse_windows_proxy_server("http=127.0.0.1:7897;https=127.0.0.1:7897;socks=127.0.0.1:7898")
                .as_deref(),
            Some("http://127.0.0.1:7897")
        );
    }

    #[test]
    fn test_totp_export_uri_and_cli_command_proxy_injection() {
        let entry = TwoFactorEntry {
            id: "e1".into(),
            issuer: "Google".into(),
            label: "dev@gmail.com".into(),
            secret: "JBSWY3DPEHPK3PXP".into(),
            digits: 6,
            period: 30,
            algorithm: "SHA1".into(),
            linked_account_id: None,
            notes: None,
            created_at: 0,
        };
        let uri = totp::export_otpauth_uri(&entry);
        assert!(uri.starts_with("otpauth://totp/"));
        assert!(uri.contains("secret=JBSWY3DPEHPK3PXP"));
        assert!(uri.contains("issuer=Google"));
        assert!(totp::preview_totp("JBSWY3DPEHPK3PXP", 6, 30, "SHA1").is_some());

        let cmd = launcher::build_cli_launch_command(
            "C:\\tools\\agy.exe",
            "C:\\work",
            &ResolvedProxy::ProxyUrl("http://127.0.0.1:46253".into()),
        );
        assert!(cmd.contains("http_proxy='socks5h://127.0.0.1:46253'"));
        assert!(cmd.contains("https_proxy='http://127.0.0.1:46253'"));
        assert!(cmd.contains("all_proxy='socks5h://127.0.0.1:46253'"));
        assert!(cmd.contains("no_proxy='127.0.0.1,127.0.0.0/8,localhost,::1,::1/128'"));
        assert!(cmd.contains("C:\\tools\\agy.exe"));
        let enc = launcher::encode_powershell_command(&cmd);
        assert!(!enc.contains(';'));
        assert!(!enc.is_empty());

        // Verify desktop launch args & env parity with macOS ProxyResolver + Cockpit Tools
        let args = launcher::desktop_launch_args(&ResolvedProxy::ProxyUrl("http://127.0.0.1:45026".into()));
        assert_eq!(
            args,
            vec![
                "--proxy-server=socks5://127.0.0.1:45026",
                "--proxy-bypass-list=localhost;127.0.0.1;[::1]",
            ]
        );
        let env_pairs = launcher::desktop_proxy_env_pairs(&ResolvedProxy::ProxyUrl("http://127.0.0.1:45026".into()));
        assert!(env_pairs.contains(&("http_proxy", "socks5h://127.0.0.1:45026".to_string())));
        assert!(env_pairs.contains(&("https_proxy", "http://127.0.0.1:45026".to_string())));
        assert!(env_pairs.contains(&("all_proxy", "socks5h://127.0.0.1:45026".to_string())));
        assert!(env_pairs.contains(&("no_proxy", "127.0.0.1,127.0.0.0/8,localhost,::1,::1/128".to_string())));

        // Real agy usage --json envelope format (command.data.groups)
        let usage_json = r#"{
            "status": "SUCCESS",
            "command": {
                "name": "/usage",
                "data": {
                    "groups": [
                        {
                            "name": "Gemini",
                            "buckets": [
                                {"id": "g-w", "window": "weekly", "remaining_fraction": 0.96, "reset_time": "2026-12-14T00:00:00Z"},
                                {"id": "g-5h", "window": "5h", "remaining_fraction": 1.0, "disabled": false},
                                {"id": "g-off", "window": "5h", "remaining_fraction": 0.5, "disabled": true}
                            ]
                        },
                        {
                            "name": "Claude",
                            "buckets": [
                                {"id": "c-w", "window": "weekly", "remaining_fraction": 0.88}
                            ]
                        }
                    ]
                }
            }
        }"#;
        let snap = quota::parse_agy_usage_json(usage_json).expect("parse agy usage envelope");
        assert_eq!(snap.groups.len(), 2);
        assert_eq!(snap.groups[0].buckets.len(), 2);
        assert_eq!(snap.groups[0].buckets[0].percentage, 96);
        assert_eq!(snap.groups[1].buckets[0].percentage, 88);

        let credits_json = r#"{"status":"SUCCESS","command":{"name":"/credits","data":{"remaining_credits":1250}}}"#;
        assert_eq!(quota::parse_agy_credits_json(credits_json), Some(1250));
    }

    #[test]
    fn test_v132_v133_gb_traffic_and_transfer_bundle_and_mihomo_config() {
        let usage = SubscriptionTrafficUsage {
            upload_bytes: 104_857_600,
            download_bytes: 209_715_200,
            total_bytes: 1_073_741_824,
            expire_timestamp: None,
        };
        assert_eq!(usage.used_bytes(), 314_572_800);
        assert_eq!(
            usage.formatted_usage_text().as_deref(),
            Some("机场总用 0.29 GB / 1.00 GB")
        );

        let src = MihomoProxySource {
            id: "src-1".into(),
            name: "测试订阅".into(),
            kind: "subscription".into(),
            subscription_url: None,
            raw_config_text: r#"
proxies:
  - { name: "JP-HY2", type: hysteria2, server: example.com, port: 443 }
proxy-groups:
  - name: "自动选择"
    type: url-test
    proxies: ["JP-HY2"]
"#
            .into(),
            config_is_json: false,
            nodes: vec![MihomoNode {
                name: "JP-HY2".into(),
                protocol_type: "hysteria2".into(),
                is_group: false,
                members: vec![],
                delay_ms: None,
                last_tested_at: None,
            }],
            usage: Some(SubscriptionTrafficUsage {
                upload_bytes: 0,
                download_bytes: 0,
                total_bytes: 200 * 1_073_741_824,
                expire_timestamp: None,
            }),
            app_tracked_bytes: 536_870_912, // 0.50 GB
            updated_at: 0,
            last_error: None,
        };
        assert_eq!(src.formatted_app_usage_text(), "本工具/agy 已用 0.50 GB / 200.00 GB");

        let cfg = mihomo::build_normalized_mihomo_config(&src, "JP-HY2", 12345, 12346, "sec")
            .expect("normalized config");
        assert!(cfg.contains("enhanced-mode: redir-host"));
        assert!(cfg.contains("proxy-server-nameserver:"));
        assert!(cfg.contains("ipv6: true"));
        assert!(cfg.contains("tcp-concurrent: true"));
        assert!(cfg.contains("IP-CIDR,127.0.0.0/8,DIRECT,no-resolve"));
        assert!(cfg.contains("MATCH,AGY_EXIT"));
        // Leaf node routing strips noisy background url-test group
        assert!(!cfg.contains("自动选择"));

        // Shared probe config retains all groups so every node can be delay-tested via ONE mihomo process
        let probe_cfg = mihomo::build_probe_mihomo_config(&src, 12347, 12348, "sec")
            .expect("probe config");
        assert!(probe_cfg.contains("自动选择"));
        assert!(probe_cfg.contains("JP-HY2"));
        assert!(probe_cfg.contains("MATCH,AGY_EXIT"));

        let acc = AntigravityAccount {
            id: "acc-1".into(),
            email: "alice@gmail.com".into(),
            name: Some("Alice".into()),
            avatar_url: None,
            notes: Some("VIP".into()),
            tags: vec!["pro".into()],
            token: TokenInfo {
                access_token: "at".into(),
                refresh_token: "rt".into(),
                expires_in: 3600,
                expiry_timestamp: 9999999,
                token_type: "Bearer".into(),
                id_token: None,
                granted_scopes: None,
                project_id: None,
                oauth_client_key: None,
            },
            quota: None,
            quota_error: None,
            subscription_tier: Some("PRO".into()),
            disabled: false,
            disabled_reason: None,
            proxy_config: AccountProxyConfig::default(),
            created_at: 1,
            last_used_at: 1,
            last_switched_at: None,
        };
        let tfa = TwoFactorEntry {
            id: "tfa-1".into(),
            issuer: "Google".into(),
            label: "alice@gmail.com".into(),
            secret: "JBSWY3DPEHPK3PXP".into(),
            digits: 6,
            period: 30,
            algorithm: "SHA1".into(),
            linked_account_id: Some("acc-1".into()),
            notes: None,
            created_at: 1,
        };
        let encoded = store::encode_transfer_bundle(&[acc], &[tfa]).expect("encode bundle");
        let decoded = store::decode_transfer_bundle(&encoded).expect("decode bundle");
        assert_eq!(decoded.accounts.len(), 1);
        assert_eq!(decoded.accounts[0].email, "alice@gmail.com");
        assert_eq!(decoded.two_factor_items.len(), 1);

        let generic = br#"[{"email":"bob@gmail.com","refresh_token":"r2","access_token":"a2"}]"#;
        let parsed_generic = store::decode_transfer_bundle(generic).expect("decode generic");
        assert_eq!(parsed_generic.accounts.len(), 1);
        assert_eq!(parsed_generic.accounts[0].email, "bob@gmail.com");
        assert_eq!(parsed_generic.accounts[0].token.refresh_token, "r2");
    }

    #[test]
    fn test_v140_token_usage_protobuf_semver_and_isolated_cli() {
        fn enc_varint(mut n: u64) -> Vec<u8> {
            let mut out = Vec::new();
            loop {
                let mut b = (n & 0x7f) as u8;
                n >>= 7;
                if n != 0 {
                    b |= 0x80;
                }
                out.push(b);
                if n == 0 {
                    break;
                }
            }
            out
        }
        fn f_varint(num: u64, val: u64) -> Vec<u8> {
            let mut v = enc_varint((num << 3) | 0);
            v.extend(enc_varint(val));
            v
        }
        fn f_bytes(num: u64, data: &[u8]) -> Vec<u8> {
            let mut v = enc_varint((num << 3) | 2);
            v.extend(enc_varint(data.len() as u64));
            v.extend(data);
            v
        }

        // Case A: explicit f10 responseOutput + f9 thinking + f3 combined (no double counting)
        let mut usage_a = Vec::new();
        usage_a.extend(f_varint(1, 300));
        usage_a.extend(f_varint(2, 1_000));
        usage_a.extend(f_varint(3, 500));
        usage_a.extend(f_varint(4, 120));
        usage_a.extend(f_varint(5, 9_000));
        usage_a.extend(f_varint(9, 200));
        usage_a.extend(f_varint(10, 300));
        let parsed_a = token_usage::parse_proto_usage(&usage_a).expect("parse usage A");
        assert_eq!(parsed_a.input_tokens, 1_000);
        assert_eq!(parsed_a.thinking_tokens, 200);
        assert_eq!(parsed_a.output_tokens, 300);
        assert_eq!(parsed_a.cache_read_tokens, 9_000);
        assert_eq!(parsed_a.cache_write_tokens, 120);
        assert_eq!(parsed_a.total_tokens(), 10_620);

        // Case B: missing f10 -> fallback output = f3 - f9
        let mut usage_b = Vec::new();
        usage_b.extend(f_varint(2, 500));
        usage_b.extend(f_varint(3, 450));
        usage_b.extend(f_varint(9, 150));
        let parsed_b = token_usage::parse_proto_usage(&usage_b).expect("parse usage B");
        assert_eq!(parsed_b.thinking_tokens, 150);
        assert_eq!(parsed_b.output_tokens, 300);

        // Case C: gen_metadata wrapping inner + step index
        let mut inner = Vec::new();
        inner.extend(f_varint(3, 300));
        inner.extend(f_bytes(4, &usage_a));
        inner.extend(f_bytes(19, b"gemini-2.5-pro"));
        let mut gen = Vec::new();
        gen.extend(f_bytes(1, &inner));
        gen.extend(f_varint(2, 7));
        let parsed_gen = token_usage::parse_proto_gen_metadata(&gen);
        assert_eq!(parsed_gen.response_model.as_deref(), Some("gemini-2.5-pro"));
        assert_eq!(parsed_gen.step_indices, vec![7]);
        assert_eq!(parsed_gen.usage.unwrap().total_tokens(), 10_620);

        // SemVer parsing & comparison
        assert_eq!(launcher::parse_semver("agy version v1.5.32 (build 1)"), Some("1.5.32".into()));
        assert_eq!(launcher::compare_version("1.5.27", "1.5.28"), std::cmp::Ordering::Less);
        assert_eq!(launcher::compare_version("1.5.32", "1.5.28"), std::cmp::Ordering::Greater);

        // Isolated CLI launch command writes isolated profile & sets GEMINI_HOME + force file storage
        let acc = AntigravityAccount {
            id: "iso-win-test".into(),
            email: "iso@gmail.com".into(),
            name: None,
            avatar_url: None,
            notes: None,
            tags: vec![],
            token: TokenInfo {
                access_token: "ya29.iso".into(),
                refresh_token: "1//iso".into(),
                expires_in: 3600,
                expiry_timestamp: 2_000_000_000,
                token_type: "Bearer".into(),
                id_token: None,
                granted_scopes: Some("https://www.googleapis.com/auth/flexible-api".into()),
                project_id: None,
                oauth_client_key: Some("agy-unified".into()),
            },
            quota: None,
            quota_error: None,
            subscription_tier: None,
            disabled: false,
            disabled_reason: None,
            proxy_config: AccountProxyConfig::default(),
            created_at: 1,
            last_used_at: 1,
            last_switched_at: None,
        };
        let cmd = launcher::build_isolated_cli_launch_command(
            &acc,
            "C:\\tools\\agy.exe",
            "C:\\work",
            &ResolvedProxy::ProxyUrl("http://127.0.0.1:48889".into()),
        )
        .expect("isolated cli cmd");
        assert!(cmd.contains("GEMINI_HOME="));
        assert!(cmd.contains("AGY_CLI_FORCE_FILE_TOKEN_STORAGE='1'"));
        assert!(cmd.contains("https_proxy='http://127.0.0.1:48889'"));
        let _ = std::fs::remove_dir_all(launcher::isolated_cli_profile_dir(&acc.id));

        // Rate-limit-free updater redirect & SHA256SUMS parsing
        assert_eq!(
            updater::parse_tag_from_release_url(
                "https://github.com/xaiojie/hakimi-account-manager/releases/tag/v1.4.1"
            )
            .as_deref(),
            Some("v1.4.1")
        );
        assert_eq!(
            updater::parse_tag_from_release_url(
                "https://github.com/xaiojie/hakimi-account-manager/releases/latest"
            ),
            None
        );
        let sums = "aaaa  HakimiAccountManager-v1.4.1-macos-arm64.zip\nbbbb  HakimiAccountManager-v1.4.1-windows-x64-setup.exe\n";
        assert_eq!(
            updater::pick_windows_installer_from_sha256sums(sums).as_deref(),
            Some("HakimiAccountManager-v1.4.1-windows-x64-setup.exe")
        );
    }
}
