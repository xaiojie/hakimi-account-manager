use crate::models::ResolvedProxy;
use base64::Engine as _;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

pub fn detect_desktop_path() -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        let mut candidates: Vec<PathBuf> = Vec::new();
        if let Ok(local_app_data) = std::env::var("LOCALAPPDATA") {
            let base = PathBuf::from(local_app_data);
            candidates.push(base.join("Programs").join("antigravity").join("Antigravity.exe"));
            candidates.push(base.join("Programs").join("Antigravity").join("Antigravity.exe"));
            candidates.push(base.join("Antigravity").join("Antigravity.exe"));
        }
        candidates.push(PathBuf::from(r"C:\Program Files\Antigravity\Antigravity.exe"));
        candidates.push(PathBuf::from(r"C:\Program Files (x86)\Antigravity\Antigravity.exe"));
        for p in candidates {
            if p.is_file() {
                return Some(p.to_string_lossy().to_string());
            }
        }
        None
    }
    #[cfg(not(target_os = "windows"))]
    {
        let p = Path::new("/Applications/Antigravity.app/Contents/MacOS/Antigravity");
        if p.exists() {
            Some(p.to_string_lossy().to_string())
        } else {
            None
        }
    }
}

pub fn detect_cli_path() -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        let mut candidates: Vec<PathBuf> = Vec::new();
        if let Ok(local_app_data) = std::env::var("LOCALAPPDATA") {
            let base = PathBuf::from(&local_app_data);
            candidates.push(base.join("agy").join("bin").join("agy.exe"));
            candidates.push(base.join("agy").join("bin").join("agy.cmd"));
            candidates.push(
                base.join("Programs")
                    .join("antigravity")
                    .join("resources")
                    .join("bin")
                    .join("agy.exe"),
            );
            candidates.push(
                base.join("Antigravity")
                    .join("resources")
                    .join("bin")
                    .join("agy.exe"),
            );
        }
        if let Some(home) = dirs::home_dir() {
            candidates.push(home.join(".gemini").join("bin").join("agy.exe"));
            candidates.push(home.join(".local").join("bin").join("agy.exe"));
            candidates.push(home.join(".local").join("bin").join("agy.cmd"));
        }
        if let Ok(path_env) = std::env::var("PATH") {
            for dir in std::env::split_paths(&path_env) {
                candidates.push(dir.join("agy.exe"));
                candidates.push(dir.join("agy.cmd"));
            }
        }
        for p in candidates {
            if p.is_file() {
                return Some(p.to_string_lossy().to_string());
            }
        }
        None
    }
    #[cfg(not(target_os = "windows"))]
    {
        if let Some(home) = dirs::home_dir() {
            let p = home.join(".local/bin/agy");
            if p.is_file() {
                return Some(p.to_string_lossy().to_string());
            }
        }
        None
    }
}

pub fn is_antigravity_desktop_running() -> bool {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let out = Command::new("tasklist")
            .args(["/FI", "IMAGENAME eq Antigravity.exe", "/NH"])
            .creation_flags(CREATE_NO_WINDOW)
            .output();
        if let Ok(o) = out {
            let text = String::from_utf8_lossy(&o.stdout).to_lowercase();
            return text.contains("antigravity.exe");
        }
        false
    }
    #[cfg(not(target_os = "windows"))]
    {
        false
    }
}

#[cfg(target_os = "windows")]
fn is_antigravity_ls_running() -> bool {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x08000000;
    let out = Command::new("tasklist")
        .args(["/FI", "IMAGENAME eq language_server.exe", "/NH"])
        .creation_flags(CREATE_NO_WINDOW)
        .output();
    if let Ok(o) = out {
        let text = String::from_utf8_lossy(&o.stdout).to_lowercase();
        return text.contains("language_server.exe");
    }
    false
}

/// Closes running Antigravity Desktop (`Antigravity.exe`) + its embedded `language_server.exe` hub
/// cleanly — strictly excluding `Antigravity IDE.exe` — and waits for processes & lockfile to exit.
pub fn close_running_antigravity_desktop() {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;

        let was_running = is_antigravity_desktop_running() || is_antigravity_ls_running();
        if !was_running {
            return;
        }

        // 1. Ask Antigravity.exe to close gracefully first so Electron flushes state cleanly
        let _ = Command::new("taskkill")
            .args(["/IM", "Antigravity.exe"])
            .creation_flags(CREATE_NO_WINDOW)
            .output();

        for _ in 0..14 {
            if !is_antigravity_desktop_running() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(150));
        }

        // 2. Force-terminate any remaining Antigravity.exe tree
        if is_antigravity_desktop_running() {
            let _ = Command::new("taskkill")
                .args(["/IM", "Antigravity.exe", "/T", "/F"])
                .creation_flags(CREATE_NO_WINDOW)
                .output();
        }

        // 3. Stop Antigravity Desktop's embedded language_server.exe & agy --hub (excluding IDE)
        let cleanup_ps = r#"
            Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                $p = ($_.ExecutablePath + ' ' + $_.CommandLine).ToLower()
                ($_.Name -ieq 'language_server.exe' -and $p -like '*antigravity*' -and $p -notlike '*antigravity ide*' -and $p -notlike '*antigravity-ide*') -or
                ($_.Name -ieq 'agy.exe' -and $p -like '*--hub*' -and $p -notlike '*antigravity-ide*')
            } | ForEach-Object {
                Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
            }
        "#;
        let _ = Command::new("powershell")
            .args(["-NoProfile", "-WindowStyle", "Hidden", "-Command", cleanup_ps])
            .stdin(Stdio::null())
            .creation_flags(CREATE_NO_WINDOW)
            .output();

        // 4. Wait until Antigravity.exe is completely gone so Electron lockfile is released
        for _ in 0..25 {
            if !is_antigravity_desktop_running() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(150));
        }

        // Brief settle for %APPDATA%\Antigravity\lockfile cleanup
        std::thread::sleep(std::time::Duration::from_millis(450));
    }
}

const FULL_LOOPBACK_NO_PROXY: &str = "127.0.0.1,127.0.0.0/8,localhost,::1,::1/128";

fn local_loopback_port(raw_url: &str) -> Option<u16> {
    let parsed = url::Url::parse(raw_url).ok()?;
    let host = parsed.host_str()?;
    if (host == "127.0.0.1" || host.eq_ignore_ascii_case("localhost"))
        && parsed.username().is_empty()
        && parsed.password().is_none()
    {
        parsed.port()
    } else {
        None
    }
}

fn redacted_proxy_display(raw_url: &str) -> String {
    if let Ok(mut parsed) = url::Url::parse(raw_url) {
        let _ = parsed.set_username("");
        let _ = parsed.set_password(None);
        return parsed.to_string().trim_end_matches('/').to_string();
    }
    raw_url.to_string()
}

/// Environment variables specifically for Antigravity Desktop (1:1 parity with macOS ProxyResolver
/// & Cockpit Tools): for local mixed-port listeners (`127.0.0.1:<port>`), injects
/// `https_proxy=http://127.0.0.1:<port>` (HTTP CONNECT for Go/gRPC TLS) and
/// `http_proxy` / `all_proxy=socks5h://127.0.0.1:<port>`, plus full CIDR `no_proxy`.
pub fn desktop_proxy_env_pairs(proxy: &ResolvedProxy) -> Vec<(&'static str, String)> {
    match proxy {
        ResolvedProxy::Direct => vec![
            ("http_proxy", String::new()),
            ("https_proxy", String::new()),
            ("all_proxy", String::new()),
            ("no_proxy", "*".to_string()),
        ],
        ResolvedProxy::FollowSystem => Vec::new(),
        ResolvedProxy::ProxyUrl(url) => {
            if let Some(port) = local_loopback_port(url) {
                let socks = format!("socks5h://127.0.0.1:{port}");
                let http = format!("http://127.0.0.1:{port}");
                return vec![
                    ("http_proxy", socks.clone()),
                    ("https_proxy", http),
                    ("all_proxy", socks),
                    ("no_proxy", FULL_LOOPBACK_NO_PROXY.to_string()),
                ];
            }
            let cli_url = if let Some(rest) = url.strip_prefix("socks5://") {
                format!("socks5h://{rest}")
            } else {
                url.clone()
            };
            vec![
                ("http_proxy", cli_url.clone()),
                ("https_proxy", cli_url.clone()),
                ("all_proxy", cli_url),
                ("no_proxy", FULL_LOOPBACK_NO_PROXY.to_string()),
            ]
        }
    }
}

/// Chromium / Electron launch arguments for Antigravity Desktop (1:1 parity with macOS ProxyResolver
/// & Cockpit Tools): uses `--proxy-server=socks5://127.0.0.1:<port>` for local mixed listeners
/// and `--proxy-bypass-list=localhost;127.0.0.1;[::1]` (NEVER `<-loopback>`).
pub fn desktop_launch_args(proxy: &ResolvedProxy) -> Vec<String> {
    match proxy {
        ResolvedProxy::FollowSystem => Vec::new(),
        ResolvedProxy::Direct => vec!["--no-proxy-server".to_string()],
        ResolvedProxy::ProxyUrl(url) => {
            if let Some(port) = local_loopback_port(url) {
                return vec![
                    format!("--proxy-server=socks5://127.0.0.1:{port}"),
                    "--proxy-bypass-list=localhost;127.0.0.1;[::1]".to_string(),
                ];
            }
            let sanitized = redacted_proxy_display(url);
            let electron_proxy = if let Some(rest) = sanitized.strip_prefix("socks5h://") {
                format!("socks5://{rest}")
            } else {
                sanitized
            };
            vec![
                format!("--proxy-server={electron_proxy}"),
                "--proxy-bypass-list=localhost;127.0.0.1;[::1]".to_string(),
            ]
        }
    }
}

/// Environment variables for `agy` CLI & internal subprocesses.
pub fn proxy_env_pairs(proxy: &ResolvedProxy) -> Vec<(&'static str, String)> {
    match proxy {
        ResolvedProxy::Direct => vec![
            ("NO_PROXY", "*".to_string()),
            ("no_proxy", "*".to_string()),
            ("HTTP_PROXY", String::new()),
            ("HTTPS_PROXY", String::new()),
            ("ALL_PROXY", String::new()),
            ("http_proxy", String::new()),
            ("https_proxy", String::new()),
            ("all_proxy", String::new()),
        ],
        ResolvedProxy::FollowSystem => Vec::new(),
        ResolvedProxy::ProxyUrl(url) => {
            if let Some(port) = local_loopback_port(url) {
                let socks = format!("socks5h://127.0.0.1:{port}");
                let http = format!("http://127.0.0.1:{port}");
                return vec![
                    ("http_proxy", socks.clone()),
                    ("https_proxy", http),
                    ("all_proxy", socks),
                    ("no_proxy", FULL_LOOPBACK_NO_PROXY.to_string()),
                ];
            }
            let cli_url = if let Some(rest) = url.strip_prefix("socks5://") {
                format!("socks5h://{rest}")
            } else {
                url.clone()
            };
            vec![
                ("http_proxy", cli_url.clone()),
                ("https_proxy", cli_url.clone()),
                ("all_proxy", cli_url),
                ("no_proxy", FULL_LOOPBACK_NO_PROXY.to_string()),
            ]
        }
    }
}

const SANITIZED_INHERITED_ENV_KEYS: &[&str] = &[
    "JETSKI_OAUTH_TOKEN",
    "NODE_OPTIONS",
    "NODE_PATH",
    "NODE_ENV",
    "ELECTRON_RUN_AS_NODE",
    "ELECTRON_NO_ASAR",
    "ELECTRON_FORCE_WINDOW_MENU_BAR",
    "ELECTRON_NO_ATTACH_CONSOLE",
    "CHROME_CRASHPAD_PIPE_NAME",
    "GRPC_PROXY",
    "grpc_proxy",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "ALL_PROXY",
    "NO_PROXY",
    "http_proxy",
    "https_proxy",
    "all_proxy",
    "no_proxy",
];

pub fn launch_desktop(launch_path: &str, proxy: &ResolvedProxy) -> Result<(), String> {
    let effective = if launch_path.trim().is_empty() {
        detect_desktop_path()
            .ok_or_else(|| "未检测到 Antigravity.exe，请在设置中指定安装路径".to_string())?
    } else {
        launch_path.trim().to_string()
    };

    let exe_path = Path::new(&effective);
    if !exe_path.exists() {
        return Err(format!("未找到 Antigravity 可执行文件: {effective}"));
    }

    let mut cmd = Command::new(exe_path);
    if let Some(parent) = exe_path.parent() {
        cmd.current_dir(parent);
    }

    cmd.arg("--reuse-window")
        .arg("--remote-debugging-address=127.0.0.1")
        .arg("--remote-debugging-port=0");

    for arg in desktop_launch_args(proxy) {
        cmd.arg(arg);
    }

    // Strip any inherited Electron/Node/Proxy env vars from parent process first
    for key in SANITIZED_INHERITED_ENV_KEYS {
        cmd.env_remove(key);
    }

    for (k, v) in desktop_proxy_env_pairs(proxy) {
        if v.is_empty() {
            cmd.env_remove(k);
        } else {
            cmd.env(k, v);
        }
    }

    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x00000200;
        cmd.creation_flags(CREATE_NEW_PROCESS_GROUP);
    }

    cmd.spawn()
        .map_err(|e| format!("启动 Antigravity 失败: {e}"))?;
    Ok(())
}

pub fn build_cli_launch_command(
    cli_path: &str,
    working_dir: &str,
    proxy: &ResolvedProxy,
) -> String {
    let effective_cli = if cli_path.trim().is_empty() {
        detect_cli_path().unwrap_or_else(|| "agy".to_string())
    } else {
        cli_path.trim().to_string()
    };
    let work_dir = if working_dir.trim().is_empty() {
        dirs::home_dir()
            .unwrap_or_else(|| PathBuf::from("."))
            .to_string_lossy()
            .to_string()
    } else {
        working_dir.trim().to_string()
    };

    let mut env_prefix = String::new();
    // Always clear stale proxy vars first when FollowSystem or Direct
    if matches!(proxy, ResolvedProxy::FollowSystem) {
        env_prefix.push_str(
            "Remove-Item Env:HTTP_PROXY,Env:HTTPS_PROXY,Env:ALL_PROXY,Env:http_proxy,Env:https_proxy,Env:all_proxy -ErrorAction SilentlyContinue; ",
        );
    }
    for (k, v) in proxy_env_pairs(proxy) {
        if v.is_empty() {
            env_prefix.push_str(&format!("Remove-Item Env:{k} -ErrorAction SilentlyContinue; "));
        } else {
            env_prefix.push_str(&format!("$env:{k}='{}'; ", v.replace('\'', "''")));
        }
    }
    format!(
        "{env_prefix}Set-Location '{}'; & '{}'",
        work_dir.replace('\'', "''"),
        effective_cli.replace('\'', "''")
    )
}

pub fn encode_powershell_command(script: &str) -> String {
    let utf16_bytes: Vec<u8> = script
        .encode_utf16()
        .flat_map(|unit| unit.to_le_bytes())
        .collect();
    base64::engine::general_purpose::STANDARD.encode(utf16_bytes)
}

pub fn launch_cli_in_terminal(
    cli_path: &str,
    working_dir: &str,
    terminal: &str,
    proxy: &ResolvedProxy,
) -> Result<(), String> {
    let effective_cli = if cli_path.trim().is_empty() {
        detect_cli_path()
            .ok_or_else(|| "未检测到 agy.exe，请在设置中指定 Antigravity CLI 路径".to_string())?
    } else {
        cli_path.trim().to_string()
    };
    let work_dir = if working_dir.trim().is_empty() {
        dirs::home_dir()
            .unwrap_or_else(|| PathBuf::from("."))
            .to_string_lossy()
            .to_string()
    } else {
        working_dir.trim().to_string()
    };

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NEW_CONSOLE: u32 = 0x00000010;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x00000200;

        let ps_cmd = build_cli_launch_command(&effective_cli, &work_dir, proxy);
        // Use -EncodedCommand (UTF-16LE Base64) so `wt.exe` NEVER misinterprets `;` as its own subcommand separator!
        let encoded_ps = encode_powershell_command(&ps_cmd);

        let mut cmd_env_prefix = String::new();
        for (k, v) in proxy_env_pairs(proxy) {
            if v.is_empty() {
                cmd_env_prefix.push_str(&format!("set \"{k}=\" && "));
            } else {
                cmd_env_prefix.push_str(&format!("set \"{k}={v}\" && "));
            }
        }
        let cmd_line = format!(
            "{cmd_env_prefix}cd /d \"{work_dir}\" && \"{effective_cli}\""
        );

        let spawned = match terminal {
            "cmd" => Command::new("cmd")
                .args(["/C", "start", "cmd", "/K", &cmd_line])
                .creation_flags(0x08000000)
                .spawn(),
            "powershell" => Command::new("powershell")
                .args(["-NoExit", "-EncodedCommand", &encoded_ps])
                .creation_flags(CREATE_NEW_CONSOLE | CREATE_NEW_PROCESS_GROUP)
                .spawn(),
            _ => Command::new("wt")
                .args([
                    "-d",
                    &work_dir,
                    "powershell",
                    "-NoExit",
                    "-EncodedCommand",
                    &encoded_ps,
                ])
                .spawn()
                .or_else(|_| {
                    Command::new("powershell")
                        .args(["-NoExit", "-EncodedCommand", &encoded_ps])
                        .creation_flags(CREATE_NEW_CONSOLE | CREATE_NEW_PROCESS_GROUP)
                        .spawn()
                }),
        };
        spawned.map_err(|e| format!("打开终端启动 agy CLI 失败: {e}"))?;
        Ok(())
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = (effective_cli, work_dir, terminal, proxy);
        Ok(())
    }
}
