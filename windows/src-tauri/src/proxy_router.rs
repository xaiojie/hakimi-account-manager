use crate::models::ProxyRouteStats;
use once_cell::sync::Lazy;
use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use tokio::net::{TcpListener, TcpStream};

#[derive(Debug, Clone)]
pub struct RouteUpstream {
    pub host: String,
    pub port: u16,
    pub label: String,
}

struct ActiveRoute {
    route_key: String,
    port: u16,
    upstream: Mutex<RouteUpstream>,
    stopped: AtomicBool,
    total_connections: AtomicU64,
    active_connections: AtomicU64,
}

static ROUTES: Lazy<Mutex<HashMap<String, Arc<ActiveRoute>>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

fn deterministic_port(route_key: &str) -> u16 {
    let mut hash: u64 = 14695981039346656037;
    for b in route_key.as_bytes() {
        hash ^= *b as u64;
        hash = hash.wrapping_mul(1099511628211);
    }
    44200 + (hash % 4800) as u16
}

/// Ensures a stable `127.0.0.1:<port>` loopback TCP router is listening for `route_key`
/// and transparently relays both HTTP CONNECT and SOCKS5 traffic to the active upstream port.
pub async fn ensure_route(route_key: &str, upstream: RouteUpstream) -> Result<u16, String> {
    if let Some(existing) = ROUTES.lock().ok().and_then(|m| m.get(route_key).cloned()) {
        if !existing.stopped.load(Ordering::Relaxed) {
            if let Ok(mut up) = existing.upstream.lock() {
                *up = upstream;
            }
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

    let route = Arc::new(ActiveRoute {
        route_key: route_key.to_string(),
        port,
        upstream: Mutex::new(upstream),
        stopped: AtomicBool::new(false),
        total_connections: AtomicU64::new(0),
        active_connections: AtomicU64::new(0),
    });

    if let Ok(mut map) = ROUTES.lock() {
        map.insert(route_key.to_string(), route.clone());
    }

    let route_loop = route.clone();
    tokio::spawn(async move {
        loop {
            if route_loop.stopped.load(Ordering::Relaxed) {
                break;
            }
            let Ok((mut inbound, _)) = listener.accept().await else {
                break;
            };
            if route_loop.stopped.load(Ordering::Relaxed) {
                break;
            }
            let r = route_loop.clone();
            tokio::spawn(async move {
                let target = match r.upstream.lock() {
                    Ok(u) => (u.host.clone(), u.port),
                    Err(_) => return,
                };
                r.total_connections.fetch_add(1, Ordering::Relaxed);
                r.active_connections.fetch_add(1, Ordering::Relaxed);
                if let Ok(mut outbound) = TcpStream::connect((target.0.as_str(), target.1)).await {
                    let _ = tokio::io::copy_bidirectional(&mut inbound, &mut outbound).await;
                }
                r.active_connections.fetch_sub(1, Ordering::Relaxed);
            });
        }
    });

    Ok(port)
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
        }
    }
}
