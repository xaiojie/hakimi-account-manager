use crate::models::PersistedState;
use std::fs;
use std::path::PathBuf;

pub fn storage_dir() -> PathBuf {
    let base = dirs::config_dir()
        .or_else(dirs::data_dir)
        .or_else(dirs::home_dir)
        .unwrap_or_else(|| PathBuf::from("."));
    base.join("AntigravityLite")
}

pub fn state_file_path() -> PathBuf {
    storage_dir().join("state.json")
}

pub fn backup_file_path() -> PathBuf {
    storage_dir().join("state.json.bak")
}

pub fn load_state() -> PersistedState {
    let path = state_file_path();
    if let Ok(content) = fs::read_to_string(&path) {
        if let Ok(parsed) = serde_json::from_str::<PersistedState>(&content) {
            return parsed;
        }
    }
    // Auto-fallback to rolling backup if primary state.json was damaged
    let bak = backup_file_path();
    if let Ok(content) = fs::read_to_string(&bak) {
        if let Ok(parsed) = serde_json::from_str::<PersistedState>(&content) {
            return parsed;
        }
    }
    PersistedState::default()
}

pub fn save_state(state: &PersistedState) -> Result<(), String> {
    let dir = storage_dir();
    fs::create_dir_all(&dir).map_err(|e| format!("创建数据目录失败: {e}"))?;

    let path = state_file_path();
    let bak = backup_file_path();
    if path.exists() {
        let _ = fs::copy(&path, &bak);
    }

    let json = serde_json::to_string_pretty(state).map_err(|e| format!("序列化数据失败: {e}"))?;
    let tmp = dir.join(format!("state.json.tmp.{}", uuid::Uuid::new_v4()));
    fs::write(&tmp, json.as_bytes()).map_err(|e| format!("写入临时文件失败: {e}"))?;
    if path.exists() {
        let _ = fs::remove_file(&path);
    }
    fs::rename(&tmp, &path).map_err(|e| format!("替换状态文件失败: {e}"))?;
    Ok(())
}

/// Manages Windows Launch-at-Login via `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`.
pub fn set_launch_at_login(enabled: bool) -> Result<bool, String> {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        use std::process::Command;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        const RUN_KEY: &str = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
        const VALUE_NAME: &str = "HakimiAccountManager";

        let exe = std::env::current_exe().map_err(|e| format!("获取当前程序路径失败: {e}"))?;
        let exe_str = format!("\"{}\"", exe.to_string_lossy());

        let status = if enabled {
            Command::new("reg")
                .args(["add", RUN_KEY, "/v", VALUE_NAME, "/t", "REG_SZ", "/d", &exe_str, "/f"])
                .creation_flags(CREATE_NO_WINDOW)
                .status()
                .map_err(|e| format!("调用 reg.exe 失败: {e}"))?
        } else {
            Command::new("reg")
                .args(["delete", RUN_KEY, "/v", VALUE_NAME, "/f"])
                .creation_flags(CREATE_NO_WINDOW)
                .status()
                .map_err(|e| format!("调用 reg.exe 失败: {e}"))?
        };
        if !status.success() && enabled {
            return Err("写入 Windows 开机自启注册表失败".to_string());
        }
        Ok(enabled)
    }
    #[cfg(not(target_os = "windows"))]
    {
        Ok(enabled)
    }
}

pub fn open_external_url(target: &str) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        use std::process::Command;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        Command::new("cmd")
            .args(["/C", "start", "", target])
            .creation_flags(CREATE_NO_WINDOW)
            .spawn()
            .map_err(|e| format!("打开外部链接失败: {e}"))?;
        Ok(())
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("/usr/bin/open")
            .arg(target)
            .spawn()
            .map_err(|e| format!("打开外部链接失败: {e}"))?;
        Ok(())
    }
    #[cfg(all(not(target_os = "windows"), not(target_os = "macos")))]
    {
        std::process::Command::new("xdg-open")
            .arg(target)
            .spawn()
            .map_err(|e| format!("打开外部链接失败: {e}"))?;
        Ok(())
    }
}
