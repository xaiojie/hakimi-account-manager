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
pub mod totp;
pub mod updater;

use commands::AppState;
use std::sync::Mutex;
use tauri::menu::{Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{Manager, WindowEvent};

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let initial_state = store::load_state();
    let silent_start = initial_state.settings.silent_start_in_menu_bar;

    tauri::Builder::default()
        .manage(AppState(Mutex::new(initial_state)))
        .setup(move |app| {
            let show_i = MenuItem::with_id(app, "show", "打开主窗口", true, None::<&str>)?;
            let quit_i = MenuItem::with_id(app, "quit", "退出助手（关闭本地代理）", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&show_i, &quit_i])?;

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

            if silent_start {
                if let Some(w) = app.get_webview_window("main") {
                    let _ = w.hide();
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
            commands::add_mihomo_subscription,
            commands::refresh_mihomo_source,
            commands::delete_mihomo_source,
            commands::test_mihomo_node_delay,
            commands::set_global_mihomo_node,
            commands::check_exit_ip,
            commands::auto_select_fastest_node,
            commands::generate_all_totp_codes,
            commands::import_two_factor,
            commands::delete_two_factor,
            commands::save_two_factor,
            commands::toggle_plugin,
            commands::install_plugin,
            commands::uninstall_plugin,
            commands::open_plugins_folder,
            commands::check_for_updates,
            commands::download_and_install_update,
            commands::open_url,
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
}
