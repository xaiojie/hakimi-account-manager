use crate::models::{
    AccountProxyConfig, AntigravityAccount, AppSettings, MihomoEngineStatus, MihomoNode,
    MihomoProxySource, ProxyExitInfo, ResolvedProxy, SubscriptionTrafficUsage,
};
use crate::oauth;
use crate::proxy_router::{self, RouteUpstream};
use crate::store;
use once_cell::sync::Lazy;
use std::collections::{HashMap, HashSet};
use std::fs;
use std::io::Read;
use std::net::TcpListener as StdTcpListener;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::Mutex;

pub const PINNED_MIHOMO_VERSION: &str = "1.19.33";

struct RunningTunnel {
    config_hash: u64,
    source_hash: u64,
    includes_groups: bool,
    child: Child,
    mixed_port: u16,
    controller_port: u16,
    secret: String,
    runtime_dir: PathBuf,
}

impl Drop for RunningTunnel {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
        let _ = fs::remove_dir_all(&self.runtime_dir);
    }
}

static TUNNELS: Lazy<Mutex<HashMap<String, RunningTunnel>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

static TUNNEL_SPAWN_LOCKS: Lazy<Mutex<HashMap<String, std::sync::Arc<tokio::sync::Mutex<()>>>>> =
    Lazy::new(|| Mutex::new(HashMap::new()));

fn tunnel_spawn_lock(key: &str) -> std::sync::Arc<tokio::sync::Mutex<()>> {
    let mut map = TUNNEL_SPAWN_LOCKS
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    map.entry(key.to_string())
        .or_insert_with(|| std::sync::Arc::new(tokio::sync::Mutex::new(())))
        .clone()
}

/// Removes orphaned `%TEMP%/hakimi-mihomo-*` runtime directories left behind by previous crashes.
pub fn cleanup_stale_temp_dirs() {
    let active_dirs: HashSet<PathBuf> = TUNNELS
        .lock()
        .map(|m| m.values().map(|t| t.runtime_dir.clone()).collect())
        .unwrap_or_default();
    if let Ok(entries) = fs::read_dir(std::env::temp_dir()) {
        for entry in entries.flatten() {
            let path = entry.path();
            if !path.is_dir() || active_dirs.contains(&path) {
                continue;
            }
            if let Some(name) = path.file_name().and_then(|n| n.to_str()) {
                if name.starts_with("hakimi-mihomo-") {
                    let _ = fs::remove_dir_all(&path);
                }
            }
        }
    }
}

pub fn managed_mihomo_dir() -> PathBuf {
    store::storage_dir().join("mihomo")
}

pub fn managed_mihomo_binary() -> PathBuf {
    #[cfg(target_os = "windows")]
    {
        managed_mihomo_dir().join("mihomo.exe")
    }
    #[cfg(not(target_os = "windows"))]
    {
        managed_mihomo_dir().join("mihomo")
    }
}

pub fn detect_engine_status(custom_path: &str) -> MihomoEngineStatus {
    let mut candidates: Vec<(PathBuf, &'static str)> = Vec::new();
    let trimmed = custom_path.trim();
    if !trimmed.is_empty() {
        candidates.push((PathBuf::from(trimmed), "自定义路径"));
    }
    candidates.push((managed_mihomo_binary(), "哈基米内置独立内核"));

    // Reuse Cockpit Tools already-installed mihomo engine if present
    if let Some(home) = dirs::home_dir() {
        for folder in [".antigravity_cockpit", ".cockpit_tools"] {
            let cockpit_dir = home.join(folder).join("proxy-engine");
            if let Ok(entries) = fs::read_dir(cockpit_dir) {
                for e in entries.flatten() {
                    #[cfg(target_os = "windows")]
                    let bin = e.path().join("mihomo.exe");
                    #[cfg(not(target_os = "windows"))]
                    let bin = e.path().join("mihomo");
                    if bin.is_file() {
                        candidates.push((bin, "复用本机已安装内核"));
                    }
                }
            }
        }
    }

    for (path, desc) in candidates {
        if path.is_file() {
            let ver = probe_mihomo_version(&path);
            return MihomoEngineStatus {
                is_installed: true,
                binary_path: Some(path.to_string_lossy().to_string()),
                version: ver,
                source_description: desc.to_string(),
            };
        }
    }

    MihomoEngineStatus {
        is_installed: false,
        binary_path: None,
        version: None,
        source_description: "未检测到 Mihomo 内核".to_string(),
    }
}

fn probe_mihomo_version(bin: &Path) -> Option<String> {
    let mut cmd = Command::new(bin);
    cmd.arg("-v");
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x08000000);
    }
    let out = cmd.output().ok()?;
    let text = String::from_utf8_lossy(&out.stdout);
    text.split_whitespace()
        .find(|tok| tok.starts_with('v') && tok.chars().nth(1).map(|c| c.is_ascii_digit()).unwrap_or(false))
        .map(ToString::to_string)
}

pub async fn download_official_kernel(proxy: &ResolvedProxy) -> Result<MihomoEngineStatus, String> {
    let arch = if cfg!(target_arch = "aarch64") {
        "arm64"
    } else {
        "amd64"
    };

    #[cfg(target_os = "windows")]
    let asset = format!("mihomo-windows-{arch}-v{PINNED_MIHOMO_VERSION}.zip");
    #[cfg(target_os = "macos")]
    let asset = format!("mihomo-darwin-{arch}-v{PINNED_MIHOMO_VERSION}.gz");
    #[cfg(all(not(target_os = "windows"), not(target_os = "macos")))]
    let asset = format!("mihomo-linux-{arch}-v{PINNED_MIHOMO_VERSION}.gz");

    let url = format!(
        "https://github.com/MetaCubeX/mihomo/releases/download/v{PINNED_MIHOMO_VERSION}/{asset}"
    );
    let client = oauth::build_http_client(proxy, 120)?;
    let resp = client
        .get(&url)
        .send()
        .await
        .map_err(|e| format!("下载 Mihomo 内核失败: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("下载 Mihomo 内核失败 (HTTP {})", resp.status()));
    }
    let bytes = resp
        .bytes()
        .await
        .map_err(|e| format!("读取内核下载数据失败: {e}"))?;

    let dir = managed_mihomo_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("创建内核目录失败: {e}"))?;
    let dest = managed_mihomo_binary();

    if asset.ends_with(".zip") {
        let reader = std::io::Cursor::new(bytes);
        let mut archive =
            zip::ZipArchive::new(reader).map_err(|e| format!("解压 Mihomo zip 失败: {e}"))?;
        let mut extracted = false;
        for i in 0..archive.len() {
            let mut file = archive
                .by_index(i)
                .map_err(|e| format!("读取 zip 条目失败: {e}"))?;
            if file.name().to_lowercase().ends_with(".exe") {
                let mut buf = Vec::new();
                file.read_to_end(&mut buf)
                    .map_err(|e| format!("解压 mihomo.exe 失败: {e}"))?;
                fs::write(&dest, &buf).map_err(|e| format!("写入 mihomo.exe 失败: {e}"))?;
                extracted = true;
                break;
            }
        }
        if !extracted {
            return Err("压缩包中未找到 mihomo.exe".to_string());
        }
    } else {
        let mut decoder = flate2::read::GzDecoder::new(&bytes[..]);
        let mut out = Vec::new();
        decoder
            .read_to_end(&mut out)
            .map_err(|e| format!("解压 Mihomo gz 失败: {e}"))?;
        fs::write(&dest, &out).map_err(|e| format!("写入 Mihomo 内核失败: {e}"))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let _ = fs::set_permissions(&dest, fs::Permissions::from_mode(0o755));
        }
    }

    Ok(detect_engine_status(""))
}

pub fn import_local_kernel(source_path: &str) -> Result<MihomoEngineStatus, String> {
    let src = Path::new(source_path.trim());
    if !src.is_file() {
        return Err("所选 Mihomo 内核文件不存在".to_string());
    }
    let dir = managed_mihomo_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("创建内核目录失败: {e}"))?;
    let dest = managed_mihomo_binary();

    let lower = src.to_string_lossy().to_lowercase();
    if lower.ends_with(".zip") {
        let bytes = fs::read(src).map_err(|e| format!("读取压缩包失败: {e}"))?;
        let reader = std::io::Cursor::new(bytes);
        let mut archive =
            zip::ZipArchive::new(reader).map_err(|e| format!("解析 Mihomo zip 失败: {e}"))?;
        let mut extracted = false;
        for i in 0..archive.len() {
            let mut file = archive
                .by_index(i)
                .map_err(|e| format!("读取 zip 条目失败: {e}"))?;
            if file.name().to_lowercase().ends_with(".exe") {
                let mut buf = Vec::new();
                file.read_to_end(&mut buf)
                    .map_err(|e| format!("解压 mihomo.exe 失败: {e}"))?;
                fs::write(&dest, &buf).map_err(|e| format!("写入 mihomo.exe 失败: {e}"))?;
                extracted = true;
                break;
            }
        }
        if !extracted {
            return Err("所选 zip 压缩包中未找到 mihomo.exe".to_string());
        }
    } else if lower.ends_with(".gz") {
        let bytes = fs::read(src).map_err(|e| format!("读取压缩包失败: {e}"))?;
        let mut decoder = flate2::read::GzDecoder::new(&bytes[..]);
        let mut out = Vec::new();
        decoder
            .read_to_end(&mut out)
            .map_err(|e| format!("解压 gz 失败: {e}"))?;
        fs::write(&dest, &out).map_err(|e| format!("写入 Mihomo 内核失败: {e}"))?;
    } else {
        fs::copy(src, &dest).map_err(|e| format!("复制 Mihomo 可执行文件失败: {e}"))?;
    }

    Ok(detect_engine_status(""))
}

/// Fetches a Clash/Mihomo YAML/JSON subscription URL and parses proxies, groups, and traffic headers.
pub async fn fetch_subscription(
    url_str: &str,
    custom_name: Option<String>,
    existing_id: Option<String>,
    proxy: &ResolvedProxy,
) -> Result<MihomoProxySource, String> {
    let trimmed = url_str.trim();
    if trimmed.is_empty() {
        return Err("请输入有效的订阅链接".to_string());
    }
    let client = oauth::build_http_client(proxy, 25)?;
    let resp = client
        .get(trimmed)
        .header("User-Agent", "clash-verge/v2.0.0 mihomo/1.19")
        .send()
        .await
        .map_err(|e| format!("拉取订阅失败: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("订阅接口返回 HTTP {}", resp.status()));
    }

    let usage = resp
        .headers()
        .get("subscription-userinfo")
        .and_then(|h| h.to_str().ok())
        .and_then(parse_subscription_userinfo);

    let name_from_header = resp
        .headers()
        .get("content-disposition")
        .and_then(|h| h.to_str().ok())
        .and_then(extract_filename_from_disposition);

    let raw_text = resp
        .text()
        .await
        .map_err(|e| format!("读取订阅正文失败: {e}"))?;

    let (nodes, is_json) = parse_mihomo_nodes(&raw_text)?;
    if nodes.is_empty() {
        return Err("订阅内容中未解析到可用节点，请确认是否为 Clash/Mihomo YAML 配置".to_string());
    }

    let final_name = custom_name
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .or(name_from_header)
        .or_else(|| {
            url::Url::parse(trimmed)
                .ok()
                .and_then(|u| u.host_str().map(ToString::to_string))
        })
        .unwrap_or_else(|| "Mihomo 订阅".to_string());

    Ok(MihomoProxySource {
        id: existing_id.unwrap_or_else(|| uuid::Uuid::new_v4().to_string()),
        name: final_name,
        kind: "subscription".to_string(),
        subscription_url: Some(trimmed.to_string()),
        raw_config_text: raw_text,
        config_is_json: is_json,
        nodes,
        usage,
        app_tracked_bytes: 0,
        updated_at: chrono::Utc::now().timestamp(),
        last_error: None,
    })
}

pub fn parse_manual_yaml_source(
    raw_yaml: &str,
    custom_name: Option<String>,
) -> Result<MihomoProxySource, String> {
    let (nodes, is_json) = parse_mihomo_nodes(raw_yaml)?;
    if nodes.is_empty() {
        return Err("配置中未找到有效的 proxies 节点列表".to_string());
    }
    Ok(MihomoProxySource {
        id: uuid::Uuid::new_v4().to_string(),
        name: custom_name
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| "自定义配置".to_string()),
        kind: "manualConfig".to_string(),
        subscription_url: None,
        raw_config_text: raw_yaml.to_string(),
        config_is_json: is_json,
        nodes,
        usage: None,
        app_tracked_bytes: 0,
        updated_at: chrono::Utc::now().timestamp(),
        last_error: None,
    })
}

pub fn parse_mihomo_nodes(raw: &str) -> Result<(Vec<MihomoNode>, bool), String> {
    let trimmed = raw.trim();
    let is_json = trimmed.starts_with('{');
    let root: serde_yaml::Value = if is_json {
        let j: serde_json::Value =
            serde_json::from_str(trimmed).map_err(|e| format!("JSON 解析失败: {e}"))?;
        serde_yaml::to_value(j).map_err(|e| format!("转换配置失败: {e}"))?
    } else {
        serde_yaml::from_str(trimmed).map_err(|e| format!("YAML 解析失败: {e}"))?
    };

    let mut nodes: Vec<MihomoNode> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();

    if let Some(groups) = root.get("proxy-groups").and_then(|v| v.as_sequence()) {
        for g in groups {
            let Some(name) = g.get("name").and_then(|v| v.as_str()) else {
                continue;
            };
            let proto = g
                .get("type")
                .and_then(|v| v.as_str())
                .unwrap_or("select")
                .to_string();
            let members: Vec<String> = g
                .get("proxies")
                .and_then(|v| v.as_sequence())
                .map(|seq| {
                    seq.iter()
                        .filter_map(|m| m.as_str().map(ToString::to_string))
                        .filter(|m| {
                            !matches!(
                                m.to_uppercase().as_str(),
                                "DIRECT" | "REJECT" | "REJECT-DROP" | "PASS" | "PASS-RULE"
                            )
                        })
                        .collect()
                })
                .unwrap_or_default();

            let node = MihomoNode {
                name: name.to_string(),
                protocol_type: proto,
                is_group: true,
                members,
                delay_ms: None,
                last_tested_at: None,
            };
            if !node.is_built_in_control_node() && seen.insert(node.name.clone()) {
                nodes.push(node);
            }
        }
    }

    if let Some(proxies) = root.get("proxies").and_then(|v| v.as_sequence()) {
        for p in proxies {
            let Some(name) = p.get("name").and_then(|v| v.as_str()) else {
                continue;
            };
            let proto = p
                .get("type")
                .and_then(|v| v.as_str())
                .unwrap_or("proxy")
                .to_string();
            let node = MihomoNode {
                name: name.to_string(),
                protocol_type: proto,
                is_group: false,
                members: Vec::new(),
                delay_ms: None,
                last_tested_at: None,
            };
            if !node.is_built_in_control_node() && seen.insert(node.name.clone()) {
                nodes.push(node);
            }
        }
    }

    Ok((nodes, is_json))
}

fn parse_subscription_userinfo(header: &str) -> Option<SubscriptionTrafficUsage> {
    let mut upload = 0u64;
    let mut download = 0u64;
    let mut total = 0u64;
    let mut expire: Option<i64> = None;
    for part in header.split(';') {
        let mut kv = part.trim().splitn(2, '=');
        let k = kv.next()?.trim().to_lowercase();
        let v = kv.next()?.trim();
        match k.as_str() {
            "upload" => upload = v.parse().unwrap_or(0),
            "download" => download = v.parse().unwrap_or(0),
            "total" => total = v.parse().unwrap_or(0),
            "expire" => expire = v.parse().ok(),
            _ => {}
        }
    }
    Some(SubscriptionTrafficUsage {
        upload_bytes: upload,
        download_bytes: download,
        total_bytes: total,
        expire_timestamp: expire,
    })
}

fn extract_filename_from_disposition(header: &str) -> Option<String> {
    for part in header.split(';') {
        let trimmed = part.trim();
        if let Some(rest) = trimmed.strip_prefix("filename*=UTF-8''") {
            if let Ok(decoded) = url::form_urlencoded::parse(rest.as_bytes())
                .map(|(k, _)| k.into_owned())
                .next()
                .ok_or(())
            {
                return Some(decoded);
            }
        }
        if let Some(rest) = trimmed.strip_prefix("filename=") {
            return Some(rest.trim_matches('"').to_string());
        }
    }
    None
}

fn allocate_free_port() -> Result<u16, String> {
    let l = StdTcpListener::bind("127.0.0.1:0").map_err(|e| format!("分配端口失败: {e}"))?;
    Ok(l.local_addr().map_err(|e| e.to_string())?.port())
}

fn fnv1a_hash(text: &str) -> u64 {
    let mut h: u64 = 14695981039346656037;
    for b in text.as_bytes() {
        h ^= *b as u64;
        h = h.wrapping_mul(1099511628211);
    }
    h
}

pub fn build_normalized_mihomo_config(
    source: &MihomoProxySource,
    target_node: &str,
    mixed_port: u16,
    controller_port: u16,
    secret: &str,
) -> Result<String, String> {
    build_mihomo_config_inner(source, target_node, mixed_port, controller_port, secret, false)
}

/// Builds a single shared probe configuration for a subscription source that keeps all
/// `proxies` and `proxy-groups`, allowing delay testing of every node through ONE mihomo process.
pub fn build_probe_mihomo_config(
    source: &MihomoProxySource,
    mixed_port: u16,
    controller_port: u16,
    secret: &str,
) -> Result<String, String> {
    let anchor = source
        .leaf_nodes()
        .into_iter()
        .next()
        .or_else(|| source.nodes.first())
        .map(|n| n.name.as_str())
        .ok_or_else(|| format!("订阅「{}」中没有可用节点", source.name))?;
    build_mihomo_config_inner(source, anchor, mixed_port, controller_port, secret, true)
}

fn build_mihomo_config_inner(
    source: &MihomoProxySource,
    target_node: &str,
    mixed_port: u16,
    controller_port: u16,
    secret: &str,
    keep_all_groups: bool,
) -> Result<String, String> {
    let mut root: serde_yaml::Mapping = if source.config_is_json
        || source.raw_config_text.trim_start().starts_with('{')
    {
        let j: serde_json::Value = serde_json::from_str(source.raw_config_text.trim())
            .map_err(|e| format!("解析订阅 JSON 失败: {e}"))?;
        let y = serde_yaml::to_value(j).map_err(|e| format!("转换订阅配置失败: {e}"))?;
        y.as_mapping()
            .cloned()
            .ok_or_else(|| "订阅 JSON 根节点不是对象".to_string())?
    } else {
        serde_yaml::from_str(&source.raw_config_text)
            .map_err(|e| format!("解析订阅 YAML 失败: {e}"))?
    };

    // Strip conflicting listener / DNS / sniffer / control / CFW keys (1:1 parity with macOS MihomoRuntimeService)
    for key in [
        "port",
        "socks-port",
        "redir-port",
        "tproxy-port",
        "mixed-port",
        "tun",
        "listeners",
        "tunnels",
        "external-controller",
        "external-controller-tls",
        "external-controller-unix",
        "external-controller-pipe",
        "external-ui",
        "external-ui-url",
        "external-ui-name",
        "secret",
        "authentication",
        "skip-auth-prefixes",
        "rules",
        "rule-providers",
        "sub-rules",
        "mode",
        "allow-lan",
        "bind-address",
        "log-level",
        "ipv6",
        "tcp-concurrent",
        "find-process-mode",
        "geo-auto-update",
        "geodata-mode",
        "geox-url",
        "profile",
        "sniffer",
        "dns",
        "iptables",
        "ebpf",
        "script",
        "experimental",
        "cfw-conn-break-strategy",
        "cfw-latency-timeout",
        "cfw-latency-url",
        "unified-delay",
    ] {
        root.remove(serde_yaml::Value::String(key.to_string()));
    }

    root.insert("mixed-port".into(), serde_yaml::Value::from(mixed_port));
    root.insert("allow-lan".into(), serde_yaml::Value::from(false));
    root.insert("bind-address".into(), serde_yaml::Value::from("127.0.0.1"));
    root.insert("mode".into(), serde_yaml::Value::from("rule"));
    root.insert("log-level".into(), serde_yaml::Value::from("warning"));
    root.insert("ipv6".into(), serde_yaml::Value::from(true));
    root.insert("tcp-concurrent".into(), serde_yaml::Value::from(true));
    root.insert("find-process-mode".into(), serde_yaml::Value::from("off"));
    root.insert("geo-auto-update".into(), serde_yaml::Value::from(false));
    root.insert(
        "external-controller".into(),
        serde_yaml::Value::from(format!("127.0.0.1:{controller_port}")),
    );
    root.insert("secret".into(), serde_yaml::Value::from(secret));

    let profile_yaml: serde_yaml::Value =
        serde_yaml::from_str("store-selected: false\nstore-fake-ip: false\n").unwrap();
    root.insert("profile".into(), profile_yaml);
    let disabled_yaml: serde_yaml::Value = serde_yaml::from_str("enable: false\n").unwrap();
    root.insert("tun".into(), disabled_yaml.clone());
    root.insert("sniffer".into(), disabled_yaml);

    // Self-contained IP-based DoH DNS (zero GeoSite downloads, zero CN-blocked 1.1.1.1 timeouts, 1:1 with macOS)
    let dns_yaml: serde_yaml::Value = serde_yaml::from_str(
        r#"
enable: true
ipv6: true
enhanced-mode: redir-host
use-hosts: true
use-system-hosts: true
default-nameserver:
  - 223.5.5.5
  - 119.29.29.29
nameserver:
  - "https://223.5.5.5/dns-query"
  - "https://1.12.12.12/dns-query"
  - 223.5.5.5
  - 119.29.29.29
proxy-server-nameserver:
  - "https://223.5.5.5/dns-query"
  - "https://1.12.12.12/dns-query"
  - 223.5.5.5
  - 119.29.29.29
"#,
    )
    .unwrap();
    root.insert("dns".into(), dns_yaml);

    let target_is_group = source
        .nodes
        .iter()
        .find(|n| n.name == target_node)
        .map(|n| n.is_group)
        .unwrap_or(false);
    let has_providers = root
        .get(&serde_yaml::Value::String("proxy-providers".to_string()))
        .and_then(|v| v.as_mapping())
        .map(|m| !m.is_empty())
        .unwrap_or(false);

    // Strip noisy background url-test / fallback groups when routing directly to a leaf node,
    // unless building a shared probe config that needs all groups queryable via controller API.
    let mut groups_seq = if keep_all_groups || target_is_group || has_providers {
        root.get(&serde_yaml::Value::String("proxy-groups".to_string()))
            .and_then(|v| v.as_sequence())
            .cloned()
            .unwrap_or_default()
    } else {
        Vec::new()
    };
    groups_seq.retain(|g| g.get("name").and_then(|v| v.as_str()) != Some("AGY_EXIT"));

    let mut exit_group = serde_yaml::Mapping::new();
    exit_group.insert("name".into(), serde_yaml::Value::from("AGY_EXIT"));
    exit_group.insert("type".into(), serde_yaml::Value::from("select"));
    exit_group.insert(
        "proxies".into(),
        serde_yaml::Value::Sequence(vec![serde_yaml::Value::from(target_node)]),
    );
    groups_seq.push(serde_yaml::Value::Mapping(exit_group));
    root.insert(
        "proxy-groups".into(),
        serde_yaml::Value::Sequence(groups_seq),
    );

    root.insert(
        "rules".into(),
        serde_yaml::Value::Sequence(vec![
            serde_yaml::Value::from("DOMAIN,localhost,DIRECT"),
            serde_yaml::Value::from("IP-CIDR,127.0.0.0/8,DIRECT,no-resolve"),
            serde_yaml::Value::from("IP-CIDR6,::1/128,DIRECT,no-resolve"),
            serde_yaml::Value::from("MATCH,AGY_EXIT"),
        ]),
    );

    serde_yaml::to_string(&serde_yaml::Value::Mapping(root))
        .map_err(|e| format!("生成 Mihomo 运行配置失败: {e}"))
}

async fn verify_socks5_ready(port: u16) -> bool {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let Ok(Ok(mut stream)) = tokio::time::timeout(
        std::time::Duration::from_millis(500),
        tokio::net::TcpStream::connect(("127.0.0.1", port)),
    )
    .await
    else {
        return false;
    };
    if stream.write_all(&[0x05, 0x01, 0x00]).await.is_err() {
        return false;
    }
    let mut reply = [0u8; 2];
    matches!(
        tokio::time::timeout(
            std::time::Duration::from_millis(500),
            stream.read_exact(&mut reply),
        )
        .await,
        Ok(Ok(_)) if reply[0] == 0x05 && reply[1] == 0x00
    )
}

pub async fn ensure_tunnel_for_node(
    source: &MihomoProxySource,
    node_name: &str,
    binary_path: &str,
) -> Result<u16, String> {
    if !source.nodes.iter().any(|n| n.name == node_name) {
        return Err(format!("订阅「{}」中未找到节点「{}」", source.name, node_name));
    }

    let key = format!("{}::{}", source.id, node_name);
    let source_hash = fnv1a_hash(&source.raw_config_text);
    let desired_hash = fnv1a_hash(&format!("{}\n{}", source.raw_config_text, node_name));
    let target_is_group = source
        .nodes
        .iter()
        .find(|n| n.name == node_name)
        .map(|n| n.is_group)
        .unwrap_or(false);

    let spawn_lock = tunnel_spawn_lock(&key);
    let _guard = spawn_lock.lock().await;

    if let Ok(mut map) = TUNNELS.lock() {
        if let Some(existing) = map.get_mut(&key) {
            if existing.config_hash == desired_hash && matches!(existing.child.try_wait(), Ok(None)) {
                return Ok(existing.mixed_port);
            }
            // Drop impl kills child, waits, and cleans runtime_dir automatically
            map.remove(&key);
        }
    }

    let mixed_port = allocate_free_port()?;
    let controller_port = allocate_free_port()?;
    let secret = uuid::Uuid::new_v4().simple().to_string();
    let cfg = build_normalized_mihomo_config(source, node_name, mixed_port, controller_port, &secret)?;

    let tunnel = spawn_mihomo_tunnel(
        binary_path,
        &cfg,
        desired_hash,
        source_hash,
        target_is_group,
        mixed_port,
        controller_port,
        secret,
    )
    .await?;

    if let Ok(mut map) = TUNNELS.lock() {
        // Any displaced tunnel is automatically killed & cleaned by Drop
        map.insert(key, tunnel);
    }

    Ok(mixed_port)
}

async fn ensure_probe_tunnel_for_source(
    source: &MihomoProxySource,
    binary_path: &str,
) -> Result<(u16, String), String> {
    let key = format!("probe::{}", source.id);
    let source_hash = fnv1a_hash(&source.raw_config_text);
    let desired_hash = fnv1a_hash(&format!("probe\n{}", source.raw_config_text));

    let spawn_lock = tunnel_spawn_lock(&key);
    let _guard = spawn_lock.lock().await;

    if let Ok(mut map) = TUNNELS.lock() {
        if let Some(existing) = map.get_mut(&key) {
            if existing.config_hash == desired_hash && matches!(existing.child.try_wait(), Ok(None)) {
                return Ok((existing.controller_port, existing.secret.clone()));
            }
            map.remove(&key);
        }
    }

    let mixed_port = allocate_free_port()?;
    let controller_port = allocate_free_port()?;
    let secret = uuid::Uuid::new_v4().simple().to_string();
    let cfg = build_probe_mihomo_config(source, mixed_port, controller_port, &secret)?;

    let tunnel = spawn_mihomo_tunnel(
        binary_path,
        &cfg,
        desired_hash,
        source_hash,
        true,
        mixed_port,
        controller_port,
        secret.clone(),
    )
    .await?;

    if let Ok(mut map) = TUNNELS.lock() {
        map.insert(key, tunnel);
    }

    Ok((controller_port, secret))
}

#[allow(clippy::too_many_arguments)]
async fn spawn_mihomo_tunnel(
    binary_path: &str,
    cfg: &str,
    config_hash: u64,
    source_hash: u64,
    includes_groups: bool,
    mixed_port: u16,
    controller_port: u16,
    secret: String,
) -> Result<RunningTunnel, String> {
    let runtime_dir = std::env::temp_dir().join(format!("hakimi-mihomo-{}", uuid::Uuid::new_v4()));
    fs::create_dir_all(&runtime_dir).map_err(|e| format!("创建 Mihomo 运行目录失败: {e}"))?;
    let cfg_path = runtime_dir.join("config.yaml");
    fs::write(&cfg_path, cfg.as_bytes()).map_err(|e| format!("写入 Mihomo 配置失败: {e}"))?;

    let mut cmd = Command::new(binary_path);
    cmd.args([
        "-d",
        &runtime_dir.to_string_lossy(),
        "-f",
        &cfg_path.to_string_lossy(),
    ])
    .stdin(Stdio::null())
    .stdout(Stdio::null())
    .stderr(Stdio::null());

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x08000000);
    }

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("启动 Mihomo 内核失败: {e}"))?;

    // Wait for mixed_port real SOCKS5 greeting readiness (up to 6 seconds)
    let mut ready = false;
    for _ in 0..40 {
        if let Ok(Some(status)) = child.try_wait() {
            let _ = fs::remove_dir_all(&runtime_dir);
            return Err(format!("Mihomo 进程提前退出 ({status})，请检查订阅配置"));
        }
        if verify_socks5_ready(mixed_port).await {
            ready = true;
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(150)).await;
    }

    if !ready {
        let _ = child.kill();
        let _ = child.wait();
        let _ = fs::remove_dir_all(&runtime_dir);
        return Err("等待 Mihomo 本地代理端口就绪超时".to_string());
    }

    Ok(RunningTunnel {
        config_hash,
        source_hash,
        includes_groups,
        child,
        mixed_port,
        controller_port,
        secret,
        runtime_dir,
    })
}

pub async fn test_node_delay(
    source: &MihomoProxySource,
    node_name: &str,
    binary_path: &str,
) -> Result<i32, String> {
    if !source.nodes.iter().any(|n| n.name == node_name) {
        return Err(format!("订阅「{}」中未找到节点「{}」", source.name, node_name));
    }

    let source_hash = fnv1a_hash(&source.raw_config_text);
    let need_group = source
        .nodes
        .iter()
        .find(|n| n.name == node_name)
        .map(|n| n.is_group)
        .unwrap_or(false);
    let source_prefix = format!("{}::", source.id);
    let probe_key = format!("probe::{}", source.id);

    // Reuse an already-running tunnel for this subscription (either shared probe or active node tunnel)
    // instead of spawning a dedicated mihomo.exe for every single tested node.
    let existing_ctrl = TUNNELS.lock().ok().and_then(|mut map| {
        for (k, t) in map.iter_mut() {
            if (k.as_str() == probe_key || k.starts_with(&source_prefix))
                && t.source_hash == source_hash
                && (!need_group || t.includes_groups)
                && matches!(t.child.try_wait(), Ok(None))
            {
                return Some((t.controller_port, t.secret.clone()));
            }
        }
        None
    });

    let (ctrl_port, secret) = match existing_ctrl {
        Some(pair) => pair,
        None => ensure_probe_tunnel_for_source(source, binary_path).await?,
    };

    let encoded_name = url::form_urlencoded::byte_serialize(node_name.as_bytes()).collect::<String>();
    let url = format!(
        "http://127.0.0.1:{ctrl_port}/proxies/{encoded_name}/delay?timeout=5000&url=https://www.gstatic.com/generate_204"
    );
    let client = oauth::build_http_client(&ResolvedProxy::Direct, 8)?;
    let resp = client
        .get(&url)
        .bearer_auth(&secret)
        .send()
        .await
        .map_err(|e| format!("节点测速请求失败: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("节点超时或不可用 (HTTP {})", resp.status()));
    }
    let val: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| format!("解析测速结果失败: {e}"))?;
    let delay = val
        .get("delay")
        .and_then(|v| v.as_i64())
        .ok_or_else(|| "节点测速超时".to_string())?;
    Ok(delay as i32)
}

pub fn stop_source(source_id: &str) {
    let prefix = format!("{source_id}::");
    let probe_key = format!("probe::{source_id}");
    if let Ok(mut map) = TUNNELS.lock() {
        map.retain(|k, _| !k.starts_with(&prefix) && k != &probe_key);
    }
}

/// Stops any running Mihomo tunnel whose `{source_id}::{node_name}` key is no longer referenced
/// by active proxy routes or fixed-port mappings (also reaps idle shared probe tunnels).
pub fn prune_unused_tunnels(active_node_keys: &HashSet<String>) {
    if let Ok(mut map) = TUNNELS.lock() {
        map.retain(|k, _| active_node_keys.contains(k));
    }
}

pub fn shutdown_all_tunnels() {
    if let Ok(mut map) = TUNNELS.lock() {
        map.clear();
    }
}

/// Resolves the live loopback proxy URL for an account (starting Mihomo tunnel + stable `LocalProxyRouter` port if needed).
pub async fn resolve_live_proxy(
    account: Option<&AntigravityAccount>,
    settings: &AppSettings,
    binary_path: Option<&str>,
) -> Result<ResolvedProxy, String> {
    if !settings.proxy_enabled {
        return Ok(ResolvedProxy::FollowSystem);
    }
    let (route_key, cfg): (String, AccountProxyConfig) = match account {
        Some(acc) => (format!("account:{}", acc.id), acc.proxy_config.clone()),
        None => ("global".to_string(), AccountProxyConfig::default()),
    };

    match cfg.mode.as_str() {
        "direct" => Ok(ResolvedProxy::Direct),
        "custom" => {
            if let Some(u) = cfg.custom_url.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
                let normalized = normalize_proxy_url(u);
                if let Some(upstream) =
                    RouteUpstream::from_proxy_url(&normalized, redacted_proxy_label(&normalized))
                {
                    if let Ok(stable_port) = proxy_router::ensure_route(&route_key, upstream).await {
                        return Ok(ResolvedProxy::ProxyUrl(format!(
                            "http://127.0.0.1:{stable_port}"
                        )));
                    }
                }
                Ok(ResolvedProxy::ProxyUrl(normalized))
            } else {
                Ok(ResolvedProxy::FollowSystem)
            }
        }
        "mihomoNode" => {
            let sid = cfg
                .mihomo_source_id
                .as_deref()
                .ok_or_else(|| "账号未选择代理订阅源".to_string())?;
            let node = cfg
                .mihomo_node_name
                .as_deref()
                .ok_or_else(|| "账号未选择代理节点".to_string())?;
            resolve_mihomo_route(&route_key, sid, node, settings, binary_path).await
        }
        _ => {
            // followGlobal
            if let (Some(sid), Some(node)) = (
                settings.global_mihomo_source_id.as_deref(),
                settings.global_mihomo_node_name.as_deref(),
            ) {
                if !sid.is_empty() && !node.is_empty() {
                    return resolve_mihomo_route(&route_key, sid, node, settings, binary_path).await;
                }
            }
            if !settings.global_proxy_url.trim().is_empty() {
                let normalized = normalize_proxy_url(settings.global_proxy_url.trim());
                if let Some(upstream) =
                    RouteUpstream::from_proxy_url(&normalized, redacted_proxy_label(&normalized))
                {
                    if let Ok(stable_port) = proxy_router::ensure_route(&route_key, upstream).await {
                        return Ok(ResolvedProxy::ProxyUrl(format!(
                            "http://127.0.0.1:{stable_port}"
                        )));
                    }
                }
                return Ok(ResolvedProxy::ProxyUrl(normalized));
            }
            Ok(ResolvedProxy::FollowSystem)
        }
    }
}

fn normalize_proxy_url(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.contains("://") {
        trimmed.to_string()
    } else {
        format!("http://{trimmed}")
    }
}

fn redacted_proxy_label(raw: &str) -> String {
    if let Ok(mut parsed) = url::Url::parse(raw) {
        let _ = parsed.set_username("");
        let _ = parsed.set_password(None);
        return parsed.to_string().trim_end_matches('/').to_string();
    }
    raw.to_string()
}

async fn resolve_mihomo_route(
    route_key: &str,
    source_id: &str,
    node_name: &str,
    settings: &AppSettings,
    binary_path: Option<&str>,
) -> Result<ResolvedProxy, String> {
    let bin = binary_path
        .filter(|s| !s.trim().is_empty())
        .ok_or_else(|| "未安装 Mihomo 代理内核，请先在「代理」页一键下载内核".to_string())?;
    let source = settings
        .mihomo_sources
        .iter()
        .find(|s| s.id == source_id)
        .ok_or_else(|| "未找到绑定的代理订阅源".to_string())?;

    let mixed_port = ensure_tunnel_for_node(source, node_name, bin).await?;
    let stable_port = proxy_router::ensure_route(
        route_key,
        RouteUpstream::mihomo_mixed(
            mixed_port,
            format!("{} · {}", source.name, node_name),
            Some(source.id.clone()),
        ),
    )
    .await?;

    Ok(ResolvedProxy::ProxyUrl(format!(
        "http://127.0.0.1:{stable_port}"
    )))
}

/// Starts (or reuses) a fixed-port local proxy (`127.0.0.1:<fixed_port>`, dual SOCKS5 + HTTP)
/// backed by `proxy_router` -> Mihomo tunnel for BitBrowser / third-party tools.
/// Traffic through fixed-port mappings is EXCLUDED from subscription app usage accounting.
pub async fn ensure_fixed_port_proxy_url(
    source: &MihomoProxySource,
    node_name: &str,
    binary_path: &str,
    route_key: &str,
    fixed_port: u16,
) -> Result<String, String> {
    let mixed_port = ensure_tunnel_for_node(source, node_name, binary_path).await?;
    let port = proxy_router::ensure_fixed_port_entry(
        route_key,
        fixed_port,
        RouteUpstream::mihomo_mixed(
            mixed_port,
            format!("{} · {}", source.name, node_name),
            Some(source.id.clone()),
        ),
    )
    .await?;
    Ok(format!("socks5://127.0.0.1:{port}"))
}

/// Checks real outbound exit IP, country/region, and latency directly through `proxy`.
pub async fn check_exit_ip(proxy: &ResolvedProxy) -> Result<ProxyExitInfo, String> {
    let client = oauth::build_http_client(proxy, 10)?;
    let endpoints = [
        "https://ipwho.is/",
        "https://api.ip.sb/geoip",
        "https://ipapi.co/json/",
    ];
    let mut last_err = "出口检测请求超时".to_string();

    for ep in endpoints {
        let start = std::time::Instant::now();
        match client.get(ep).send().await {
            Ok(resp) if resp.status().is_success() => {
                let elapsed = start.elapsed().as_millis().max(1) as i32;
                if let Ok(bytes) = resp.bytes().await {
                    if let Some(info) = parse_exit_json(&bytes, elapsed) {
                        return Ok(info);
                    }
                }
            }
            Ok(resp) => {
                last_err = format!("HTTP {}", resp.status());
            }
            Err(e) => {
                last_err = e.to_string();
            }
        }
    }
    Err(format!("出口 IP 检测失败：{last_err}"))
}

pub fn parse_exit_json(data: &[u8], latency_ms: i32) -> Option<ProxyExitInfo> {
    let val: serde_json::Value = serde_json::from_slice(data).ok()?;
    if val.get("success").and_then(|v| v.as_bool()) == Some(false) {
        return None;
    }
    let ip = val.get("ip").and_then(|v| v.as_str())?.trim().to_string();
    if ip.is_empty() {
        return None;
    }
    let code = val
        .get("country_code")
        .or_else(|| val.get("countryCode"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim()
        .to_uppercase();
    let raw_country = val
        .get("country")
        .or_else(|| val.get("country_name"))
        .and_then(|v| v.as_str())
        .unwrap_or(&code)
        .trim()
        .to_string();
    let cn_country = zh_country_name(&code, &raw_country);
    let city = val
        .get("city")
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);
    let isp = val
        .get("isp")
        .or_else(|| val.get("organization"))
        .or_else(|| val.get("org"))
        .or_else(|| val.get("connection").and_then(|c| c.get("isp")))
        .and_then(|v| v.as_str())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(ToString::to_string);

    let flag = flag_from_code(&code);
    let restricted = matches!(
        code.as_str(),
        "CN" | "HK" | "MO" | "RU" | "BY" | "KP" | "IR" | "SY" | "CU"
    );
    let compact_badge = format!("{flag} {cn_country} · {ip} · {latency_ms}ms");

    Some(ProxyExitInfo {
        ip,
        country_code: code,
        country_name: cn_country,
        flag_emoji: flag,
        city,
        isp,
        latency_ms,
        is_restricted_region: restricted,
        compact_badge,
    })
}

fn flag_from_code(code: &str) -> String {
    let bytes = code.as_bytes();
    if bytes.len() == 2 && bytes.iter().all(|b| b.is_ascii_uppercase()) {
        let mut s = String::new();
        for b in bytes {
            if let Some(ch) = char::from_u32(0x1F1E6 + (*b - b'A') as u32) {
                s.push(ch);
            }
        }
        return s;
    }
    "🌐".to_string()
}

fn zh_country_name(code: &str, fallback: &str) -> String {
    match code {
        "US" => "美国",
        "JP" => "日本",
        "SG" => "新加坡",
        "TW" => "台湾",
        "HK" => "香港",
        "MO" => "澳门",
        "CN" => "中国大陆",
        "GB" => "英国",
        "DE" => "德国",
        "KR" => "韩国",
        "CA" => "加拿大",
        "AU" => "澳大利亚",
        "NL" => "荷兰",
        "FR" => "法国",
        _ => fallback,
    }
    .to_string()
}

pub fn candidate_replacement_nodes(
    source: &MihomoProxySource,
    failed_node: &str,
    limit: usize,
) -> Vec<MihomoNode> {
    let leaf_map: HashMap<&str, &MihomoNode> = source
        .leaf_nodes()
        .into_iter()
        .map(|n| (n.name.as_str(), n))
        .collect();
    let mut ordered: Vec<MihomoNode> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    seen.insert(failed_node.to_string());

    for group in source.group_nodes() {
        if group.members.iter().any(|m| m == failed_node) {
            for member in &group.members {
                if !seen.contains(member) {
                    if let Some(leaf) = leaf_map.get(member.as_str()) {
                        ordered.push((*leaf).clone());
                        seen.insert(member.clone());
                    }
                }
            }
        }
    }

    for leaf in source.leaf_nodes() {
        if !seen.contains(&leaf.name) {
            ordered.push(leaf.clone());
            seen.insert(leaf.name.clone());
        }
    }

    ordered.into_iter().take(limit.max(1)).collect()
}
