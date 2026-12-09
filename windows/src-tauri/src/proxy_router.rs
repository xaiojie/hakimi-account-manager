use crate::models::ProxyRouteStats;
use base64::Engine as _;
use once_cell::sync::Lazy;
use std::collections::HashMap;
use std::net::{Ipv4Addr, Ipv6Addr};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::Notify;

#[derive(Debug, Clone)]
pub enum UpstreamKind {
    /// Local Mihomo `mixed-port` listener (supports both HTTP CONNECT and SOCKS5 natively).
    MihomoMixed { host: String, port: u16 },
    /// Upstream HTTP/HTTPS proxy (with optional Basic auth).
    HttpProxy {
        host: String,
        port: u16,
        username: Option<String>,
        password: Option<String>,
    },
    /// Upstream SOCKS5/SOCKS5h proxy (with optional username/password auth).
    Socks5Proxy {
        host: String,
        port: u16,
        username: Option<String>,
        password: Option<String>,
    },
}

#[derive(Debug, Clone)]
pub struct RouteUpstream {
    pub kind: UpstreamKind,
    pub label: String,
    /// Mihomo subscription source id (when routed through a Mihomo subscription).
    pub source_id: Option<String>,
}

impl RouteUpstream {
    pub fn mihomo_mixed(port: u16, label: String, source_id: Option<String>) -> Self {
        Self {
            kind: UpstreamKind::MihomoMixed {
                host: "127.0.0.1".to_string(),
                port,
            },
            label,
            source_id,
        }
    }

    pub fn from_proxy_url(raw_url: &str, label: String) -> Option<Self> {
        let parsed = url::Url::parse(raw_url.trim()).ok()?;
        let scheme = parsed.scheme().to_lowercase();
        let host = parsed.host_str()?.to_string();
        let default_port = if scheme.starts_with("socks") {
            1080
        } else if scheme == "https" {
            443
        } else {
            8080
        };
        let port = parsed.port().unwrap_or(default_port);
        let username = if parsed.username().is_empty() {
            None
        } else {
            Some(
                url::form_urlencoded::parse(parsed.username().as_bytes())
                    .map(|(k, _)| k.into_owned())
                    .next()
                    .unwrap_or_else(|| parsed.username().to_string()),
            )
        };
        let password = parsed.password().map(|p| {
            url::form_urlencoded::parse(p.as_bytes())
                .map(|(k, _)| k.into_owned())
                .next()
                .unwrap_or_else(|| p.to_string())
        });

        let kind = match scheme.as_str() {
            "socks5" | "socks5h" => UpstreamKind::Socks5Proxy {
                host,
                port,
                username,
                password,
            },
            "http" | "https" => UpstreamKind::HttpProxy {
                host,
                port,
                username,
                password,
            },
            _ => return None,
        };
        Some(Self {
            kind,
            label,
            source_id: None,
        })
    }
}

struct ActiveRoute {
    route_key: String,
    port: u16,
    upstream: Mutex<RouteUpstream>,
    counts_toward_app_traffic: AtomicBool,
    stopped: AtomicBool,
    stop_notify: Notify,
    total_connections: AtomicU64,
    active_connections: AtomicU64,
    bytes_transferred: AtomicU64,
}

static ROUTES: Lazy<Mutex<HashMap<String, Arc<ActiveRoute>>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

static PENDING_APP_TRAFFIC: Lazy<Mutex<HashMap<String, u64>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

fn deterministic_port(route_key: &str) -> u16 {
    let mut hash: u64 = 14695981039346656037;
    for b in route_key.as_bytes() {
        hash ^= *b as u64;
        hash = hash.wrapping_mul(1099511628211);
    }
    44200 + (hash % 4800) as u16
}

fn record_traffic(route: &ActiveRoute, bytes: u64) {
    if bytes == 0 {
        return;
    }
    route.bytes_transferred.fetch_add(bytes, Ordering::Relaxed);
    if !route.counts_toward_app_traffic.load(Ordering::Relaxed) {
        return;
    }
    let source_id = route
        .upstream
        .lock()
        .ok()
        .and_then(|u| u.source_id.clone());
    if let Some(sid) = source_id {
        if let Ok(mut map) = PENDING_APP_TRAFFIC.lock() {
            *map.entry(sid).or_insert(0) += bytes;
        }
    }
}

/// Drains incremental app/Antigravity/agy traffic bytes accumulated per subscription source
/// since the previous call. Fixed-port third-party mappings are excluded.
pub fn drain_app_traffic_deltas() -> HashMap<String, u64> {
    match PENDING_APP_TRAFFIC.lock() {
        Ok(mut map) => std::mem::take(&mut *map),
        Err(_) => HashMap::new(),
    }
}

/// Ensures a stable `127.0.0.1:<port>` loopback TCP router is listening for `route_key`
/// (app / Antigravity / agy CLI route — counts toward subscription app traffic).
pub async fn ensure_route(route_key: &str, upstream: RouteUpstream) -> Result<u16, String> {
    if let Some(existing) = ROUTES.lock().ok().and_then(|m| m.get(route_key).cloned()) {
        if !existing.stopped.load(Ordering::Relaxed) {
            if let Ok(mut up) = existing.upstream.lock() {
                *up = upstream;
            }
            existing
                .counts_toward_app_traffic
                .store(true, Ordering::Relaxed);
            return Ok(existing.port);
        }
    }

    let preferred = deterministic_port(route_key);
    let listener = match TcpListener::bind(("127.0.0.1", preferred)).await {
        Ok(l) => l,
        Err(_) => TcpListener::bind(("127.0.0.1", 0))
            .await
            .map_err(|e| format!("无法绑定本地代理回环端口: {e}"))?,
    };
    let port = listener
        .local_addr()
        .map_err(|e| format!("读取本地监听端口失败: {e}"))?
        .port();

    spawn_route(route_key, port, listener, upstream, true)
}

/// Ensures a fixed local port listener (`127.0.0.1:<fixed_port>`) is running for BitBrowser
/// or other third-party apps. Traffic through fixed-port mappings is EXCLUDED from app usage.
pub async fn ensure_fixed_port_entry(
    route_key: &str,
    fixed_port: u16,
    upstream: RouteUpstream,
) -> Result<u16, String> {
    if fixed_port < 1024 {
        return Err("端口号需在 1024–65535 之间".to_string());
    }

    // Reuse if already listening on exact fixed_port; stop stale entry if port changed
    let stale: Option<Arc<ActiveRoute>> = {
        let mut map = ROUTES.lock().map_err(|_| "路由锁异常".to_string())?;
        if let Some(existing) = map.get(route_key) {
            if !existing.stopped.load(Ordering::Relaxed) && existing.port == fixed_port {
                if let Ok(mut up) = existing.upstream.lock() {
                    *up = upstream;
                }
                existing
                    .counts_toward_app_traffic
                    .store(false, Ordering::Relaxed);
                return Ok(fixed_port);
            }
            map.remove(route_key)
        } else {
            None
        }
    };

    if let Some(old) = stale {
        old.stopped.store(true, Ordering::Relaxed);
        old.stop_notify.notify_waiters();
        // Give tokio task a brief moment to drop the old TcpListener
        tokio::time::sleep(std::time::Duration::from_millis(40)).await;
    }

    // Check conflict against other active routes
    {
        let map = ROUTES.lock().map_err(|_| "路由锁异常".to_string())?;
        if map
            .values()
            .any(|r| !r.stopped.load(Ordering::Relaxed) && r.route_key != route_key && r.port == fixed_port)
        {
            return Err(format!(
                "本地端口 {fixed_port} 已被另一条映射占用，请换一个端口"
            ));
        }
    }

    let listener = TcpListener::bind(("127.0.0.1", fixed_port))
        .await
        .map_err(|_| format!("本地端口 {fixed_port} 已被其他程序占用，请更换端口"))?;

    spawn_route(route_key, fixed_port, listener, upstream, false)
}

/// Hot-updates upstream for an already-listening route (no-op if route is not currently listening).
pub fn update_upstream_if_listening(route_key: &str, upstream: RouteUpstream) -> bool {
    if let Ok(map) = ROUTES.lock() {
        if let Some(route) = map.get(route_key) {
            if !route.stopped.load(Ordering::Relaxed) {
                if let Ok(mut up) = route.upstream.lock() {
                    *up = upstream;
                    return true;
                }
            }
        }
    }
    false
}

pub fn stop_route(route_key: &str) {
    let removed = ROUTES.lock().ok().and_then(|mut m| m.remove(route_key));
    if let Some(r) = removed {
        r.stopped.store(true, Ordering::Relaxed);
        r.stop_notify.notify_waiters();
    }
}

fn spawn_route(
    route_key: &str,
    port: u16,
    listener: TcpListener,
    upstream: RouteUpstream,
    counts_toward_app_traffic: bool,
) -> Result<u16, String> {
    let route = Arc::new(ActiveRoute {
        route_key: route_key.to_string(),
        port,
        upstream: Mutex::new(upstream),
        counts_toward_app_traffic: AtomicBool::new(counts_toward_app_traffic),
        stopped: AtomicBool::new(false),
        stop_notify: Notify::new(),
        total_connections: AtomicU64::new(0),
        active_connections: AtomicU64::new(0),
        bytes_transferred: AtomicU64::new(0),
    });

    if let Ok(mut map) = ROUTES.lock() {
        if let Some(prev) = map.insert(route_key.to_string(), route.clone()) {
            prev.stopped.store(true, Ordering::Relaxed);
            prev.stop_notify.notify_waiters();
        }
    }

    let route_loop = route.clone();
    tokio::spawn(async move {
        loop {
            if route_loop.stopped.load(Ordering::Relaxed) {
                break;
            }
            tokio::select! {
                _ = route_loop.stop_notify.notified() => {
                    break;
                }
                accept_res = listener.accept() => {
                    let Ok((inbound, _)) = accept_res else {
                        break;
                    };
                    if route_loop.stopped.load(Ordering::Relaxed) {
                        break;
                    }
                    let _ = inbound.set_nodelay(true);
                    let r = route_loop.clone();
                    tokio::spawn(async move {
                        handle_client_connection(inbound, r).await;
                    });
                }
            }
        }
        drop(listener);
    });

    Ok(port)
}

async fn handle_client_connection(mut inbound: TcpStream, route: Arc<ActiveRoute>) {
    let upstream_kind = match route.upstream.lock() {
        Ok(u) => u.kind.clone(),
        Err(_) => return,
    };

    route.total_connections.fetch_add(1, Ordering::Relaxed);
    route.active_connections.fetch_add(1, Ordering::Relaxed);

    match upstream_kind {
        UpstreamKind::MihomoMixed { host, port } => {
            if let Ok(mut outbound) = TcpStream::connect((host.as_str(), port)).await {
                let _ = outbound.set_nodelay(true);
                relay_with_accounting(&mut inbound, &mut outbound, &route).await;
            }
        }
        UpstreamKind::HttpProxy { .. } | UpstreamKind::Socks5Proxy { .. } => {
            let _ = handle_protocol_aware_proxy(&mut inbound, &upstream_kind, &route).await;
        }
    }

    route.active_connections.fetch_sub(1, Ordering::Relaxed);
}

/// Bidirectional TCP relay with live chunk-level byte accounting and clean TCP half-close.
async fn relay_with_accounting(
    inbound: &mut TcpStream,
    outbound: &mut TcpStream,
    route: &Arc<ActiveRoute>,
) {
    let (mut in_r, mut in_w) = inbound.split();
    let (mut out_r, mut out_w) = outbound.split();

    let r1 = route.clone();
    let c2s = async {
        let mut buf = [0u8; 65536];
        loop {
            match in_r.read(&mut buf).await {
                Ok(0) => {
                    let _ = out_w.shutdown().await;
                    break;
                }
                Ok(n) => {
                    if out_w.write_all(&buf[..n]).await.is_err() {
                        break;
                    }
                    record_traffic(&r1, n as u64);
                }
                Err(_) => break,
            }
        }
    };

    let r2 = route.clone();
    let s2c = async {
        let mut buf = [0u8; 65536];
        loop {
            match out_r.read(&mut buf).await {
                Ok(0) => {
                    let _ = in_w.shutdown().await;
                    break;
                }
                Ok(n) => {
                    if in_w.write_all(&buf[..n]).await.is_err() {
                        break;
                    }
                    record_traffic(&r2, n as u64);
                }
                Err(_) => break,
            }
        }
    };

    let _ = tokio::join!(c2s, s2c);
}

/// Handles inbound SOCKS5 or HTTP CONNECT / plain HTTP when forwarding to a custom upstream proxy
/// (possibly with username/password authentication).
async fn handle_protocol_aware_proxy(
    inbound: &mut TcpStream,
    upstream: &UpstreamKind,
    route: &Arc<ActiveRoute>,
) -> Result<(), String> {
    let mut first = [0u8; 1];
    inbound
        .read_exact(&mut first)
        .await
        .map_err(|e| e.to_string())?;

    if first[0] == 0x05 {
        handle_inbound_socks5(inbound, upstream, route).await
    } else {
        handle_inbound_http(inbound, first[0], upstream, route).await
    }
}

async fn handle_inbound_socks5(
    inbound: &mut TcpStream,
    upstream: &UpstreamKind,
    route: &Arc<ActiveRoute>,
) -> Result<(), String> {
    let mut nmethods = [0u8; 1];
    inbound
        .read_exact(&mut nmethods)
        .await
        .map_err(|e| e.to_string())?;
    let mut methods = vec![0u8; nmethods[0] as usize];
    if !methods.is_empty() {
        inbound
            .read_exact(&mut methods)
            .await
            .map_err(|e| e.to_string())?;
    }
    // Reply: no-auth required on localhost
    inbound
        .write_all(&[0x05, 0x00])
        .await
        .map_err(|e| e.to_string())?;

    let mut head = [0u8; 4];
    inbound
        .read_exact(&mut head)
        .await
        .map_err(|e| e.to_string())?;
    if head[0] != 0x05 || head[1] != 0x01 {
        let _ = inbound
            .write_all(&[0x05, 0x07, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
            .await;
        return Err("unsupported socks5 cmd".to_string());
    }

    let host = match head[3] {
        0x01 => {
            let mut b = [0u8; 4];
            inbound.read_exact(&mut b).await.map_err(|e| e.to_string())?;
            Ipv4Addr::from(b).to_string()
        }
        0x04 => {
            let mut b = [0u8; 16];
            inbound.read_exact(&mut b).await.map_err(|e| e.to_string())?;
            Ipv6Addr::from(b).to_string()
        }
        0x03 => {
            let mut len = [0u8; 1];
            inbound
                .read_exact(&mut len)
                .await
                .map_err(|e| e.to_string())?;
            let mut d = vec![0u8; len[0] as usize];
            inbound.read_exact(&mut d).await.map_err(|e| e.to_string())?;
            String::from_utf8_lossy(&d).to_string()
        }
        _ => {
            let _ = inbound
                .write_all(&[0x05, 0x08, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                .await;
            return Err("unsupported atyp".to_string());
        }
    };

    let mut port_b = [0u8; 2];
    inbound
        .read_exact(&mut port_b)
        .await
        .map_err(|e| e.to_string())?;
    let port = u16::from_be_bytes(port_b);

    let mut outbound = match dial_upstream(upstream, &host, port).await {
        Ok(s) => s,
        Err(e) => {
            let _ = inbound
                .write_all(&[0x05, 0x05, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
                .await;
            return Err(e);
        }
    };

    inbound
        .write_all(&[0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0])
        .await
        .map_err(|e| e.to_string())?;
    relay_with_accounting(inbound, &mut outbound, route).await;
    Ok(())
}

async fn handle_inbound_http(
    inbound: &mut TcpStream,
    first_byte: u8,
    upstream: &UpstreamKind,
    route: &Arc<ActiveRoute>,
) -> Result<(), String> {
    let mut buf = vec![first_byte];
    let mut tmp = [0u8; 4096];
    let header_end = loop {
        if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
            break pos;
        }
        if buf.len() > 65536 {
            return Err("http header too large".to_string());
        }
        let n = inbound.read(&mut tmp).await.map_err(|e| e.to_string())?;
        if n == 0 {
            return Err("eof before header end".to_string());
        }
        buf.extend_from_slice(&tmp[..n]);
    };

    let header_text = String::from_utf8_lossy(&buf[..header_end]).to_string();
    let leftover = &buf[header_end + 4..];
    let first_line = header_text.lines().next().unwrap_or("");
    let parts: Vec<&str> = first_line.split_whitespace().collect();
    if parts.len() < 2 {
        let _ = inbound
            .write_all(b"HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n")
            .await;
        return Err("bad request".to_string());
    }
    let method = parts[0].to_uppercase();
    let target_raw = parts[1];
    let http_ver = parts.get(2).copied().unwrap_or("HTTP/1.1");

    if method == "CONNECT" {
        let (host, port) = parse_authority(target_raw, 443)?;
        let mut outbound = match dial_upstream(upstream, &host, port).await {
            Ok(s) => s,
            Err(e) => {
                let _ = inbound
                    .write_all(b"HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n")
                    .await;
                return Err(e);
            }
        };
        let reply = format!("{http_ver} 200 Connection Established\r\n\r\n");
        inbound
            .write_all(reply.as_bytes())
            .await
            .map_err(|e| e.to_string())?;
        if !leftover.is_empty() {
            outbound
                .write_all(leftover)
                .await
                .map_err(|e| e.to_string())?;
            record_traffic(route, leftover.len() as u64);
        }
        relay_with_accounting(inbound, &mut outbound, route).await;
        Ok(())
    } else {
        let parsed = url::Url::parse(target_raw).map_err(|e| e.to_string())?;
        let host = parsed
            .host_str()
            .ok_or_else(|| "missing host".to_string())?
            .to_string();
        let port = parsed
            .port()
            .unwrap_or(if parsed.scheme() == "https" { 443 } else { 80 });
        let mut outbound = match dial_upstream(upstream, &host, port).await {
            Ok(s) => s,
            Err(e) => {
                let _ = inbound
                    .write_all(b"HTTP/1.1 502 Bad Gateway\r\nConnection: close\r\n\r\n")
                    .await;
                return Err(e);
            }
        };
        let path_q = match parsed.query() {
            Some(q) => format!("{}?{q}", parsed.path()),
            None => parsed.path().to_string(),
        };
        let mut lines: Vec<String> = Vec::new();
        lines.push(format!("{method} {path_q} {http_ver}"));
        for line in header_text.split("\r\n").skip(1) {
            let lower = line.to_lowercase();
            if lower.starts_with("proxy-connection:") || lower.starts_with("proxy-authorization:") {
                continue;
            }
            lines.push(line.to_string());
        }
        let mut forward = format!("{}\r\n\r\n", lines.join("\r\n")).into_bytes();
        forward.extend_from_slice(leftover);
        outbound
            .write_all(&forward)
            .await
            .map_err(|e| e.to_string())?;
        record_traffic(route, forward.len() as u64);
        relay_with_accounting(inbound, &mut outbound, route).await;
        Ok(())
    }
}

fn parse_authority(authority: &str, default_port: u16) -> Result<(String, u16), String> {
    let trimmed = authority.trim();
    if let Some(rest) = trimmed.strip_prefix('[') {
        if let Some(idx) = rest.find(']') {
            let host = rest[..idx].to_string();
            let after = &rest[idx + 1..];
            let port = after
                .strip_prefix(':')
                .and_then(|p| p.parse::<u16>().ok())
                .unwrap_or(default_port);
            return Ok((host, port));
        }
    }
    if let Some((h, p)) = trimmed.rsplit_once(':') {
        if let Ok(port) = p.parse::<u16>() {
            return Ok((h.to_string(), port));
        }
    }
    Ok((trimmed.to_string(), default_port))
}

async fn dial_upstream(
    upstream: &UpstreamKind,
    target_host: &str,
    target_port: u16,
) -> Result<TcpStream, String> {
    match upstream {
        UpstreamKind::MihomoMixed { host, port } => {
            let s = TcpStream::connect((host.as_str(), *port))
                .await
                .map_err(|e| e.to_string())?;
            let _ = s.set_nodelay(true);
            Ok(s)
        }
        UpstreamKind::Socks5Proxy {
            host,
            port,
            username,
            password,
        } => {
            let mut s = TcpStream::connect((host.as_str(), *port))
                .await
                .map_err(|e| e.to_string())?;
            let _ = s.set_nodelay(true);
            let has_auth = username.as_deref().map(|u| !u.is_empty()).unwrap_or(false)
                || password.as_deref().map(|p| !p.is_empty()).unwrap_or(false);
            let method = if has_auth { 0x02u8 } else { 0x00u8 };
            s.write_all(&[0x05, 0x01, method])
                .await
                .map_err(|e| e.to_string())?;
            let mut reply = [0u8; 2];
            s.read_exact(&mut reply).await.map_err(|e| e.to_string())?;
            if reply != [0x05, method] {
                return Err("upstream socks5 method rejected".to_string());
            }
            if has_auth {
                let u = username.as_deref().unwrap_or("").as_bytes();
                let p = password.as_deref().unwrap_or("").as_bytes();
                let mut auth = Vec::with_capacity(3 + u.len() + p.len());
                auth.push(0x01);
                auth.push(u.len() as u8);
                auth.extend_from_slice(u);
                auth.push(p.len() as u8);
                auth.extend_from_slice(p);
                s.write_all(&auth).await.map_err(|e| e.to_string())?;
                let mut a_rep = [0u8; 2];
                s.read_exact(&mut a_rep).await.map_err(|e| e.to_string())?;
                if a_rep != [0x01, 0x00] {
                    return Err("upstream socks5 auth failed".to_string());
                }
            }
            let mut req = vec![0x05, 0x01, 0x00];
            if let Ok(v4) = target_host.parse::<Ipv4Addr>() {
                req.push(0x01);
                req.extend_from_slice(&v4.octets());
            } else if let Ok(v6) = target_host.parse::<Ipv6Addr>() {
                req.push(0x04);
                req.extend_from_slice(&v6.octets());
            } else {
                let db = target_host.as_bytes();
                req.push(0x03);
                req.push(db.len() as u8);
                req.extend_from_slice(db);
            }
            req.extend_from_slice(&target_port.to_be_bytes());
            s.write_all(&req).await.map_err(|e| e.to_string())?;
            let mut head = [0u8; 4];
            s.read_exact(&mut head).await.map_err(|e| e.to_string())?;
            if head[0] != 0x05 || head[1] != 0x00 {
                return Err(format!("upstream socks5 connect failed ({})", head[1]));
            }
            let skip = match head[3] {
                0x01 => 4usize,
                0x04 => 16usize,
                0x03 => {
                    let mut lb = [0u8; 1];
                    s.read_exact(&mut lb).await.map_err(|e| e.to_string())?;
                    lb[0] as usize
                }
                _ => return Err("unknown socks5 atyp".to_string()),
            };
            let mut tail = vec![0u8; skip + 2];
            s.read_exact(&mut tail).await.map_err(|e| e.to_string())?;
            Ok(s)
        }
        UpstreamKind::HttpProxy {
            host,
            port,
            username,
            password,
        } => {
            let mut s = TcpStream::connect((host.as_str(), *port))
                .await
                .map_err(|e| e.to_string())?;
            let _ = s.set_nodelay(true);
            let authority = if target_host.contains(':') {
                format!("[{target_host}]:{target_port}")
            } else {
                format!("{target_host}:{target_port}")
            };
            let mut req = format!("CONNECT {authority} HTTP/1.1\r\nHost: {authority}\r\n");
            if username.is_some() || password.is_some() {
                let cred = format!(
                    "{}:{}",
                    username.as_deref().unwrap_or(""),
                    password.as_deref().unwrap_or("")
                );
                let b64 = base64::engine::general_purpose::STANDARD.encode(cred.as_bytes());
                req.push_str(&format!("Proxy-Authorization: Basic {b64}\r\n"));
            }
            req.push_str("\r\n");
            s.write_all(req.as_bytes())
                .await
                .map_err(|e| e.to_string())?;
            let mut resp = Vec::new();
            let mut b = [0u8; 1];
            while !resp.ends_with(b"\r\n\r\n") && resp.len() < 16384 {
                s.read_exact(&mut b).await.map_err(|e| e.to_string())?;
                resp.push(b[0]);
            }
            let status_line = String::from_utf8_lossy(&resp)
                .lines()
                .next()
                .unwrap_or("")
                .to_string();
            if !status_line.contains(" 200") {
                return Err(format!("upstream http connect failed: {status_line}"));
            }
            Ok(s)
        }
    }
}

pub fn get_route_stats(route_key: &str) -> Option<ProxyRouteStats> {
    let route = ROUTES.lock().ok()?.get(route_key)?.clone();
    let label = route
        .upstream
        .lock()
        .map(|u| u.label.clone())
        .unwrap_or_default();
    Some(ProxyRouteStats {
        route_key: route.route_key.clone(),
        port: route.port,
        is_listening: !route.stopped.load(Ordering::Relaxed),
        upstream_label: label,
        total_connections: route.total_connections.load(Ordering::Relaxed),
        active_connections: route.active_connections.load(Ordering::Relaxed),
        bytes_transferred: route.bytes_transferred.load(Ordering::Relaxed),
    })
}

pub fn list_all_stats() -> Vec<ProxyRouteStats> {
    let Ok(map) = ROUTES.lock() else {
        return Vec::new();
    };
    map.values()
        .map(|route| {
            let label = route
                .upstream
                .lock()
                .map(|u| u.label.clone())
                .unwrap_or_default();
            ProxyRouteStats {
                route_key: route.route_key.clone(),
                port: route.port,
                is_listening: !route.stopped.load(Ordering::Relaxed),
                upstream_label: label,
                total_connections: route.total_connections.load(Ordering::Relaxed),
                active_connections: route.active_connections.load(Ordering::Relaxed),
                bytes_transferred: route.bytes_transferred.load(Ordering::Relaxed),
            }
        })
        .collect()
}

pub fn has_active_routes() -> bool {
    ROUTES
        .lock()
        .map(|m| m.values().any(|r| !r.stopped.load(Ordering::Relaxed)))
        .unwrap_or(false)
}

pub fn shutdown_all() {
    if let Ok(mut map) = ROUTES.lock() {
        for (_, r) in map.drain() {
            r.stopped.store(true, Ordering::Relaxed);
            r.stop_notify.notify_waiters();
        }
    }
}
