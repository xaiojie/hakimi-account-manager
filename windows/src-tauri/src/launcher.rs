use crate::models::ResolvedProxy;
use std::path::{Path, PathBuf};
use std::process::Command;

pub fn detect_desktop_path() -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        let mut candidates: Vec<PathBuf> = Vec::new();
        if let Ok(local_app_data) = std::env::var("LOCALAPPDATA") {
            let base = PathBuf::from(local_app_data);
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
        if let Some(home) = dirs::home_dir() {
            candidates.push(home.join(".local").join("bin").join("agy.exe"));
            candidates.push(home.join(".local").join("bin").join("agy.cmd"));
        }
        if let Ok(local_app_data) = std::env::var("LOCALAPPDATA") {
            let base = PathBuf::from(local_app_data);
            candidates.push(
                base.join("Programs")
                    .join("Antigravity")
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

/// Closes running Antigravity Desktop (`Antigravity.exe`) cleanly — strictly excluding `Antigravity IDE.exe`.
pub fn close_running_antigravity_desktop() {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        let _ = Command::new("taskkill")
            .args(["/IM", "Antigravity.exe", "/T", "/F"])
            .creation_flags(CREATE_NO_WINDOW)
            .output();
        std::thread::sleep(std::time::Duration::from_millis(600));
    }
}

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
            let http_url = if let Some(rest) = url.strip_prefix("socks5h://") {
                format!("http://{rest}")
            } else if let Some(rest) = url.strip_prefix("socks5://") {
                format!("http://{rest}")
            } else {
                url.clone()
            };
            let socks_url = if let Some(rest) = url.strip_prefix("http://") {
                format!("socks5h://{rest}")
            } else {
                url.clone()
            };
            vec![
                ("HTTP_PROXY", http_url.clone()),
                ("HTTPS_PROXY", http_url.clone()),
                ("http_proxy", http_url.clone()),
                ("https_proxy", http_url),
                ("ALL_PROXY", socks_url.clone()),
                ("all_proxy", socks_url),
                ("NO_PROXY", "localhost,127.0.0.1,::1".to_string()),
                ("no_proxy", "localhost,127.0.0.1,::1".to_string()),
            ]
        }
    }
}

pub fn launch_desktop(launch_path: &str, proxy: &ResolvedProxy) -> Result<(), String> {
    let effective = if launch_path.trim().is_empty() {
        detect_desktop_path()
            .ok_or_else(|| "未检测到 Antigravity.exe，请在设置中指定安装路径".to_string())?
    } else {
        launch_path.trim().to_string()
    };

    if !Path::new(&effective).exists() {
        return Err(format!("未找到 Antigravity 可执行文件: {effective}"));
    }

    let mut cmd = Command::new(&effective);
    cmd.arg("--remote-debugging-address=127.0.0.1")
        .arg("--remote-debugging-port=0");

    match proxy {
        ResolvedProxy::Direct => {
            cmd.arg("--no-proxy-server");
        }
        ResolvedProxy::ProxyUrl(url) => {
            let electron_proxy = if let Some(rest) = url.strip_prefix("socks5h://") {
                format!("socks5://{rest}")
            } else {
                url.clone()
            };
            cmd.arg(format!("--proxy-server={electron_proxy}"));
            cmd.arg("--proxy-bypass-list=<-loopback>");
        }
        ResolvedProxy::FollowSystem => {}
    }

    for (k, v) in proxy_env_pairs(proxy) {
        if v.is_empty() {
            cmd.env_remove(k);
        } else {
            cmd.env(k, v);
        }
    }

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const DETACHED_PROCESS: u32 = 0x00000008;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x00000200;
        cmd.creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP);
    }

    cmd.spawn()
        .map_err(|e| format!("启动 Antigravity 失败: {e}"))?;
    Ok(())
}

pub fn launch_cli_in_terminal(
    cli_path: &str,
    working_dir: &str,
    terminal: &str,
    proxy: &ResolvedProxy,
) -> Result<(), String> {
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

    #[cfg(target_os = "windows")]
    {
        let mut env_prefix = String::new();
        for (k, v) in proxy_env_pairs(proxy) {
            if !v.is_empty() {
                env_prefix.push_str(&format!("$env:{k}='{v}'; "));
            }
        }
        let ps_cmd = format!(
            "{env_prefix}Set-Location '{}'; & '{}'",
            work_dir.replace('\'', "''"),
            effective_cli.replace('\'', "''")
        );

        let spawned = match terminal {
            "cmd" => Command::new("cmd")
                .args(["/C", "start", "cmd", "/K", &format!("cd /d \"{work_dir}\" && \"{effective_cli}\"")])
                .spawn(),
            "powershell" => Command::new("powershell")
                .args(["-NoExit", "-Command", &ps_cmd])
                .spawn(),
            _ => Command::new("wt")
                .args(["-d", &work_dir, "powershell", "-NoExit", "-Command", &ps_cmd])
                .spawn()
                .or_else(|_| {
                    Command::new("powershell")
                        .args(["-NoExit", "-Command", &ps_cmd])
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
