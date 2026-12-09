use crate::models::{ResolvedProxy, TokenInfo};
use once_cell::sync::Lazy;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::Mutex;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;
use tokio::sync::oneshot;
use url::Url;

pub const CLIENT_ID: &str =
    "1071006060591-tmhssin2h21lcre235vtolojh4g403ep.apps.googleusercontent.com";
pub const CLIENT_SECRET: &str = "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";
pub const AUTH_ENDPOINT: &str = "https://accounts.google.com/o/oauth2/v2/auth";
pub const TOKEN_ENDPOINT: &str = "https://oauth2.googleapis.com/token";
pub const USERINFO_ENDPOINT: &str = "https://www.googleapis.com/oauth2/v2/userinfo";
pub const USER_AGENT: &str = "vscode/1.X.X (Antigravity/4.3.0)";
pub const SCOPES: &str = "openid https://www.googleapis.com/auth/cloud-platform https://www.googleapis.com/auth/userinfo.email https://www.googleapis.com/auth/userinfo.profile https://www.googleapis.com/auth/cclog https://www.googleapis.com/auth/experimentsandconfigs https://www.googleapis.com/auth/aicode";

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OAuthSessionInfo {
    pub auth_url: String,
    pub redirect_uri: String,
    pub state: String,
    pub expected_email: Option<String>,
}

#[derive(Debug, Clone)]
pub struct OAuthResult {
    pub email: String,
    pub name: Option<String>,
    pub picture: Option<String>,
    pub token: TokenInfo,
}

struct PendingOAuth {
    session: OAuthSessionInfo,
    callback_rx: Option<oneshot::Receiver<Result<(String, Option<String>), String>>>,
    cancel_tx: Option<oneshot::Sender<()>>,
}

static PENDING_OAUTH: Lazy<Mutex<Option<PendingOAuth>>> = Lazy::new(|| Mutex::new(None));

pub fn build_http_client(proxy: &ResolvedProxy, timeout_secs: u64) -> Result<reqwest::Client, String> {
    let mut builder = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(timeout_secs))
        .user_agent(USER_AGENT);

    match proxy {
        ResolvedProxy::Direct => {
            builder = builder.no_proxy();
        }
        ResolvedProxy::FollowSystem => {
            if let Some(sys_proxy) = detect_windows_system_proxy() {
                if let Ok(p) = reqwest::Proxy::all(&sys_proxy) {
                    builder = builder.proxy(p);
                }
            }
        }
        ResolvedProxy::ProxyUrl(raw) => {
            let normalized = if raw.to_lowercase().starts_with("socks5://") {
                format!("socks5h://{}", &raw["socks5://".len()..])
            } else {
                raw.clone()
            };
            let p = reqwest::Proxy::all(&normalized)
                .map_err(|e| format!("无效代理地址 {normalized}: {e}"))?;
            builder = builder.proxy(p);
        }
    }

    builder
        .build()
        .map_err(|e| format!("初始化 HTTP 客户端失败: {e}"))
}

/// Reads Windows WinINET System Proxy (`HKCU\...\Internet Settings`) when `ProxyEnable == 1`
/// so OAuth token exchange & downloads work out of the box with Clash/v2rayN system proxy.
fn detect_windows_system_proxy() -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        use std::process::Command;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        const KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings";

        let en_out = Command::new("reg")
            .args(["query", KEY, "/v", "ProxyEnable"])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .ok()?;
        let en_str = String::from_utf8_lossy(&en_out.stdout);
        if !en_str.contains("0x1") {
            return None;
        }

        let srv_out = Command::new("reg")
            .args(["query", KEY, "/v", "ProxyServer"])
            .creation_flags(CREATE_NO_WINDOW)
            .output()
            .ok()?;
        let srv_str = String::from_utf8_lossy(&srv_out.stdout);
        let raw_line = srv_str
            .lines()
            .find(|l| l.contains("ProxyServer") && l.contains("REG_SZ"))?;
        let raw_val = raw_line.split("REG_SZ").nth(1)?.trim();
        parse_windows_proxy_server(raw_val)
    }
    #[cfg(not(target_os = "windows"))]
    {
        None
    }
}

pub fn parse_windows_proxy_server(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return None;
    }
    // Format can be "127.0.0.1:7897" or "http=127.0.0.1:7897;https=127.0.0.1:7897;socks=127.0.0.1:7897"
    if !trimmed.contains('=') {
        if trimmed.contains("://") {
            return Some(trimmed.to_string());
        }
        return Some(format!("http://{trimmed}"));
    }
    let mut http_candidate: Option<String> = None;
    let mut socks_candidate: Option<String> = None;
    for part in trimmed.split(';') {
        if let Some((k, v)) = part.trim().split_once('=') {
            let val = v.trim();
            if val.is_empty() {
                continue;
            }
            match k.trim().to_lowercase().as_str() {
                "https" | "http" => {
                    if http_candidate.is_none() {
                        http_candidate = Some(if val.contains("://") {
                            val.to_string()
                        } else {
                            format!("http://{val}")
                        });
                    }
                }
                "socks" | "socks5" => {
                    socks_candidate = Some(if val.contains("://") {
                        val.to_string()
                    } else {
                        format!("socks5h://{val}")
                    });
                }
                _ => {}
            }
        }
    }
    http_candidate.or(socks_candidate)
}

pub fn build_auth_url(redirect_uri: &str, state: &str, login_hint: Option<&str>) -> String {
    let mut url = Url::parse(AUTH_ENDPOINT).expect("valid auth endpoint");
    {
        let mut pairs = url.query_pairs_mut();
        pairs.append_pair("client_id", CLIENT_ID);
        pairs.append_pair("redirect_uri", redirect_uri);
        pairs.append_pair("response_type", "code");
        pairs.append_pair("scope", SCOPES);
        pairs.append_pair("access_type", "offline");
        pairs.append_pair("prompt", "consent");
        pairs.append_pair("include_granted_scopes", "true");
        pairs.append_pair("state", state);
        if let Some(hint) = login_hint.map(str::trim).filter(|s| !s.is_empty()) {
            pairs.append_pair("login_hint", hint);
        }
    }
    url.to_string()
}

pub fn cancel_active_session() {
    if let Ok(mut guard) = PENDING_OAUTH.lock() {
        if let Some(mut pending) = guard.take() {
            if let Some(tx) = pending.cancel_tx.take() {
                let _ = tx.send(());
            }
        }
    }
}

pub async fn start_oauth_session(expected_email: Option<String>) -> Result<OAuthSessionInfo, String> {
    cancel_active_session();

    let listener_v4 = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| format!("启动本地 OAuth 回调服务失败: {e}"))?;
    let port = listener_v4
        .local_addr()
        .map_err(|e| format!("读取本地监听端口失败: {e}"))?
        .port();
    // Best-effort IPv6 loopback listener on the same port so Windows browsers resolving `localhost` to `[::1]` never see ERR_CONNECTION_REFUSED
    let listener_v6 = TcpListener::bind(("::1", port)).await.ok();

    let state = uuid::Uuid::new_v4().simple().to_string();
    let redirect_uri = format!("http://localhost:{port}/oauth-callback");
    let auth_url = build_auth_url(&redirect_uri, &state, expected_email.as_deref());
    let session = OAuthSessionInfo {
        auth_url,
        redirect_uri,
        state,
        expected_email,
    };

    let (cb_tx, cb_rx) = oneshot::channel();
    let (cancel_tx, mut cancel_rx) = oneshot::channel();

    tokio::spawn(async move {
        let mut cb_tx = Some(cb_tx);
        loop {
            let accept_v6 = async {
                match &listener_v6 {
                    Some(l) => l.accept().await,
                    None => std::future::pending().await,
                }
            };
            let stream = tokio::select! {
                _ = &mut cancel_rx => {
                    if let Some(tx) = cb_tx.take() {
                        let _ = tx.send(Err("已取消 OAuth 授权".to_string()));
                    }
                    break;
                }
                res = listener_v4.accept() => {
                    match res {
                        Ok((s, _)) => s,
                        Err(_) => break,
                    }
                }
                res = accept_v6 => {
                    match res {
                        Ok((s, _)) => s,
                        Err(_) => continue,
                    }
                }
            };
            let mut stream = stream;
            let mut buf = vec![0u8; 8192];
            let n = match stream.read(&mut buf).await {
                Ok(n) if n > 0 => n,
                _ => continue,
            };
            let req_str = String::from_utf8_lossy(&buf[..n]);
            let first_line = req_str.lines().next().unwrap_or("");
            let path_query = first_line.split_whitespace().nth(1).unwrap_or("");
            if !path_query.starts_with("/oauth-callback") {
                let _ = write_http(&mut stream, "404 Not Found", "<h3>Not Found</h3>").await;
                continue;
            }
            let full = format!("http://localhost{path_query}");
            let parsed = match Url::parse(&full) {
                Ok(u) => u,
                Err(_) => {
                    let _ = write_http(&mut stream, "400 Bad Request", "<h3>无效请求</h3>").await;
                    continue;
                }
            };
            let params: HashMap<String, String> = parsed.query_pairs().into_owned().collect();
            if let Some(err) = params.get("error") {
                let body = html_page("授权失败", &format!("Google 返回错误：{err}，请关闭此页并返回哈基米账号管理助手。"));
                let _ = write_http(&mut stream, "400 Bad Request", &body).await;
                if let Some(tx) = cb_tx.take() {
                    let _ = tx.send(Err(format!("Google 返回授权错误: {err}")));
                }
                break;
            }
            if let Some(code) = params.get("code").filter(|c| !c.is_empty()) {
                let body = html_page("授权成功", "已完成 Google OAuth 授权，你可以关闭此标签页并返回哈基米账号管理助手。");
                let _ = write_http(&mut stream, "200 OK", &body).await;
                let st = params.get("state").cloned();
                if let Some(tx) = cb_tx.take() {
                    let _ = tx.send(Ok((code.clone(), st)));
                }
                break;
            }
            let _ = write_http(&mut stream, "400 Bad Request", &html_page("缺少授权码", "回调链接中未包含 code 参数。")).await;
        }
    });

    if let Ok(mut guard) = PENDING_OAUTH.lock() {
        *guard = Some(PendingOAuth {
            session: session.clone(),
            callback_rx: Some(cb_rx),
            cancel_tx: Some(cancel_tx),
        });
    }

    Ok(session)
}

pub async fn wait_for_oauth_completion(proxy: &ResolvedProxy) -> Result<OAuthResult, String> {
    let (session, rx) = {
        let mut guard = PENDING_OAUTH
            .lock()
            .map_err(|_| "OAuth 状态锁异常".to_string())?;
        let pending = guard
            .as_mut()
            .ok_or_else(|| "当前没有进行中的 OAuth 授权会话".to_string())?;
        let rx = pending
            .callback_rx
            .take()
            .ok_or_else(|| "OAuth 回调已在等待中".to_string())?;
        (pending.session.clone(), rx)
    };

    let (code, returned_state) = tokio::time::timeout(std::time::Duration::from_secs(300), rx)
        .await
        .map_err(|_| "OAuth 授权等待超时，请重试或手动粘贴回调地址".to_string())?
        .map_err(|_| "OAuth 授权已取消".to_string())??;

    if let Some(st) = returned_state {
        if st != session.state {
            return Err("OAuth state 校验不匹配，请重新发起授权".to_string());
        }
    }

    let result = exchange_code_and_fetch_profile(
        &code,
        &session.redirect_uri,
        session.expected_email.as_deref(),
        proxy,
    )
    .await;
    cancel_active_session();
    result
}

pub async fn complete_manual_oauth(
    raw_input: &str,
    proxy: &ResolvedProxy,
) -> Result<OAuthResult, String> {
    let session = {
        let guard = PENDING_OAUTH
            .lock()
            .map_err(|_| "OAuth 状态锁异常".to_string())?;
        guard
            .as_ref()
            .map(|p| p.session.clone())
            .ok_or_else(|| "请先点击「添加账号」生成本次 OAuth 会话".to_string())?
    };

    let trimmed = raw_input.trim();
    if trimmed.is_empty() {
        return Err("请粘贴完整的回调链接或授权码".to_string());
    }

    let (code, st) = if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        let parsed = Url::parse(trimmed).map_err(|_| "回调链接格式无效".to_string())?;
        let map: HashMap<String, String> = parsed.query_pairs().into_owned().collect();
        if let Some(err) = map.get("error") {
            return Err(format!("回调包含错误: {err}"));
        }
        let c = map
            .get("code")
            .cloned()
            .filter(|s| !s.is_empty())
            .ok_or_else(|| "回调链接中缺少 code 参数".to_string())?;
        (c, map.get("state").cloned())
    } else {
        (trimmed.to_string(), None)
    };

    if let Some(returned) = st {
        if returned != session.state {
            return Err("OAuth state 不匹配，请粘贴本次授权产生的回调地址".to_string());
        }
    }

    let result = exchange_code_and_fetch_profile(
        &code,
        &session.redirect_uri,
        session.expected_email.as_deref(),
        proxy,
    )
    .await;
    cancel_active_session();
    result
}

async fn exchange_code_and_fetch_profile(
    code: &str,
    redirect_uri: &str,
    expected_email: Option<&str>,
    proxy: &ResolvedProxy,
) -> Result<OAuthResult, String> {
    let client = build_http_client(proxy, 25)?;
    let resp = client
        .post(TOKEN_ENDPOINT)
        .form(&[
            ("client_id", CLIENT_ID),
            ("client_secret", CLIENT_SECRET),
            ("code", code),
            ("redirect_uri", redirect_uri),
            ("grant_type", "authorization_code"),
        ])
        .send()
        .await
        .map_err(|e| format!("请求 Google Token 接口失败: {e}"))?;

    if !resp.status().is_success() {
        let body = resp.text().await.unwrap_or_default();
        return Err(format!("换取令牌失败: {body}"));
    }

    #[derive(Deserialize)]
    struct TokenResp {
        access_token: String,
        refresh_token: Option<String>,
        expires_in: Option<i64>,
        token_type: Option<String>,
        id_token: Option<String>,
        scope: Option<String>,
    }

    let data: TokenResp = resp
        .json()
        .await
        .map_err(|e| format!("解析 Token 响应失败: {e}"))?;
    let refresh_token = data
        .refresh_token
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "Google 未返回 refresh_token，请重试并在授权页面勾选同意".to_string())?;

    let expires_in = data.expires_in.unwrap_or(3600);
    let now = chrono::Utc::now().timestamp();
    let token = TokenInfo {
        access_token: data.access_token.clone(),
        refresh_token,
        expires_in,
        expiry_timestamp: now + expires_in,
        token_type: data.token_type.unwrap_or_else(|| "Bearer".to_string()),
        id_token: data.id_token,
        granted_scopes: data.scope,
        project_id: None,
    };

    let profile_resp = client
        .get(USERINFO_ENDPOINT)
        .bearer_auth(&token.access_token)
        .send()
        .await
        .map_err(|e| format!("获取 Google 用户资料失败: {e}"))?;

    if !profile_resp.status().is_success() {
        let body = profile_resp.text().await.unwrap_or_default();
        return Err(format!("获取 Google 账号信息失败: {body}"));
    }

    #[derive(Deserialize)]
    struct UserInfo {
        email: String,
        name: Option<String>,
        picture: Option<String>,
    }

    let info: UserInfo = profile_resp
        .json()
        .await
        .map_err(|e| format!("解析用户资料失败: {e}"))?;

    if let Some(expected) = expected_email.map(str::trim).filter(|s| !s.is_empty()) {
        if !info.email.eq_ignore_ascii_case(expected) {
            return Err(format!(
                "账号不匹配：当前重新授权目标为 {}，但登录了 {}，已拒绝覆盖",
                expected, info.email
            ));
        }
    }

    Ok(OAuthResult {
        email: info.email,
        name: info.name,
        picture: info.picture,
        token,
    })
}

pub async fn refresh_access_token(
    token: &TokenInfo,
    proxy: &ResolvedProxy,
) -> Result<TokenInfo, String> {
    let client = build_http_client(proxy, 20)?;
    let resp = client
        .post(TOKEN_ENDPOINT)
        .form(&[
            ("client_id", CLIENT_ID),
            ("client_secret", CLIENT_SECRET),
            ("refresh_token", token.refresh_token.as_str()),
            ("grant_type", "refresh_token"),
        ])
        .send()
        .await
        .map_err(|e| format!("刷新 Access Token 失败: {e}"))?;

    if !resp.status().is_success() {
        let body = resp.text().await.unwrap_or_default();
        if body.contains("invalid_grant") {
            return Err("invalid_grant: 授权已失效，请重新授权".to_string());
        }
        return Err(format!("刷新令牌返回错误: {body}"));
    }

    #[derive(Deserialize)]
    struct RefreshResp {
        access_token: String,
        expires_in: Option<i64>,
        token_type: Option<String>,
        id_token: Option<String>,
        scope: Option<String>,
    }

    let data: RefreshResp = resp
        .json()
        .await
        .map_err(|e| format!("解析刷新令牌响应失败: {e}"))?;
    let expires_in = data.expires_in.unwrap_or(3600);
    let mut updated = token.clone();
    updated.access_token = data.access_token;
    updated.expires_in = expires_in;
    updated.expiry_timestamp = chrono::Utc::now().timestamp() + expires_in;
    if let Some(tt) = data.token_type {
        updated.token_type = tt;
    }
    if let Some(id_tok) = data.id_token {
        updated.id_token = Some(id_tok);
    }
    if let Some(sc) = data.scope {
        updated.granted_scopes = Some(sc);
    }
    Ok(updated)
}

async fn write_http(
    stream: &mut tokio::net::TcpStream,
    status: &str,
    html: &str,
) -> std::io::Result<()> {
    let resp = format!(
        "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{html}",
        html.len()
    );
    stream.write_all(resp.as_bytes()).await?;
    stream.flush().await
}

fn html_page(title: &str, body: &str) -> String {
    format!(
        r#"<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><title>{title}</title>
<style>body{{margin:0;height:100vh;display:flex;align-items:center;justify-content:center;background:#0d0d0f;color:#fbfbfd;font-family:-apple-system,Segoe UI,sans-serif;}}
.card{{background:#161619;border:1px solid rgba(255,255,255,.12);border-radius:16px;padding:30px 36px;max-width:440px;text-align:center;box-shadow:0 20px 50px rgba(0,0,0,.5);}}
h2{{margin:0 0 12px;color:#ff6f30;}}p{{margin:0;color:#d7dae2;line-height:1.6;}}</style></head>
<body><div class="card"><h2>{title}</h2><p>{body}</p></div></body></html>"#
    )
}
