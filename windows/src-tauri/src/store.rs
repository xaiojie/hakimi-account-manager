use crate::models::{
    AccountProxyConfig, AccountTransferBundle, AntigravityAccount, PersistedState, TokenInfo,
    TwoFactorEntry,
};
use std::collections::HashSet;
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
        use std::ffi::OsStr;
        use std::os::windows::ffi::OsStrExt;
        use std::ptr;

        #[link(name = "shell32")]
        extern "system" {
            fn ShellExecuteW(
                hwnd: *const std::ffi::c_void,
                lp_operation: *const u16,
                lp_file: *const u16,
                lp_parameters: *const u16,
                lp_directory: *const u16,
                n_show_cmd: i32,
            ) -> isize;
        }

        const SW_SHOWNORMAL: i32 = 1;
        let op: Vec<u16> = OsStr::new("open")
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let file: Vec<u16> = OsStr::new(target)
            .encode_wide()
            .chain(std::iter::once(0))
            .collect();
        let res = unsafe {
            ShellExecuteW(
                ptr::null(),
                op.as_ptr(),
                file.as_ptr(),
                ptr::null(),
                ptr::null(),
                SW_SHOWNORMAL,
            )
        };
        if res <= 32 {
            return Err(format!("打开外部链接或文件失败 (ShellExecuteW={res})"));
        }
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

pub fn read_image_as_data_url(path: &str) -> Result<String, String> {
    use base64::Engine as _;
    let trimmed = path.trim();
    if trimmed.is_empty() {
        return Err("图片路径为空".to_string());
    }
    let meta = fs::metadata(trimmed).map_err(|e| format!("无法读取图片文件: {e}"))?;
    if meta.len() > 25 * 1024 * 1024 {
        return Err("图片文件超过 25MB 限制".to_string());
    }
    let bytes = fs::read(trimmed).map_err(|e| format!("读取图片内容失败: {e}"))?;
    let lower = trimmed.to_lowercase();
    let mime = if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".webp") {
        "image/webp"
    } else if lower.ends_with(".gif") {
        "image/gif"
    } else if lower.ends_with(".bmp") {
        "image/bmp"
    } else {
        "image/jpeg"
    };
    let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
    Ok(format!("data:{mime};base64,{b64}"))
}

#[cfg(target_os = "windows")]
pub fn pick_file_dialog(
    title: &str,
    filter_label: &str,
    extensions: &[String],
) -> Result<Option<String>, String> {
    use std::ffi::OsStr;
    use std::os::windows::ffi::{OsStrExt, OsStringExt};
    use std::ptr;

    #[repr(C)]
    struct OpenFileNameW {
        l_struct_size: u32,
        hwnd_owner: *const std::ffi::c_void,
        h_instance: *const std::ffi::c_void,
        lpstr_filter: *const u16,
        lpstr_custom_filter: *mut u16,
        n_max_cust_filter: u32,
        n_filter_index: u32,
        lpstr_file: *mut u16,
        n_max_file: u32,
        lpstr_file_title: *mut u16,
        n_max_file_title: u32,
        lpstr_initial_dir: *const u16,
        lpstr_title: *const u16,
        flags: u32,
        n_file_offset: u16,
        n_file_extension: u16,
        lpstr_def_ext: *const u16,
        l_cust_data: isize,
        lpfn_hook: *const std::ffi::c_void,
        lp_template_name: *const u16,
        pv_reserved: *const std::ffi::c_void,
        dw_reserved: u32,
        flags_ex: u32,
    }

    #[link(name = "comdlg32")]
    extern "system" {
        fn GetOpenFileNameW(ofn: *mut OpenFileNameW) -> i32;
    }

    const OFN_PATHMUSTEXIST: u32 = 0x0000_0800;
    const OFN_FILEMUSTEXIST: u32 = 0x0000_1000;
    const OFN_NOCHANGEDIR: u32 = 0x0000_0008;

    let pattern = if extensions.is_empty() {
        "*.*".to_string()
    } else {
        extensions
            .iter()
            .map(|e| format!("*.{}", e.trim_start_matches('.')))
            .collect::<Vec<_>>()
            .join(";")
    };
    let mut filter_wide: Vec<u16> = Vec::new();
    filter_wide.extend(OsStr::new(&format!("{filter_label} ({pattern})")).encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new(&pattern).encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new("所有文件 (*.*)").encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new("*.*").encode_wide());
    filter_wide.push(0);
    filter_wide.push(0);

    let title_wide: Vec<u16> = OsStr::new(title)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let mut file_buf = vec![0u16; 32768];

    let mut ofn = OpenFileNameW {
        l_struct_size: std::mem::size_of::<OpenFileNameW>() as u32,
        hwnd_owner: ptr::null(),
        h_instance: ptr::null(),
        lpstr_filter: filter_wide.as_ptr(),
        lpstr_custom_filter: ptr::null_mut(),
        n_max_cust_filter: 0,
        n_filter_index: 1,
        lpstr_file: file_buf.as_mut_ptr(),
        n_max_file: file_buf.len() as u32,
        lpstr_file_title: ptr::null_mut(),
        n_max_file_title: 0,
        lpstr_initial_dir: ptr::null(),
        lpstr_title: title_wide.as_ptr(),
        flags: OFN_PATHMUSTEXIST | OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR,
        n_file_offset: 0,
        n_file_extension: 0,
        lpstr_def_ext: ptr::null(),
        l_cust_data: 0,
        lpfn_hook: ptr::null(),
        lp_template_name: ptr::null(),
        pv_reserved: ptr::null(),
        dw_reserved: 0,
        flags_ex: 0,
    };

    let ok = unsafe { GetOpenFileNameW(&mut ofn) };
    if ok == 0 {
        return Ok(None);
    }
    let len = file_buf.iter().position(|&c| c == 0).unwrap_or(0);
    let selected = std::ffi::OsString::from_wide(&file_buf[..len])
        .to_string_lossy()
        .to_string();
    Ok(if selected.is_empty() {
        None
    } else {
        Some(selected)
    })
}

#[cfg(not(target_os = "windows"))]
pub fn pick_file_dialog(
    _title: &str,
    _filter_label: &str,
    _extensions: &[String],
) -> Result<Option<String>, String> {
    Ok(None)
}

#[cfg(target_os = "windows")]
pub fn pick_folder_dialog(title: &str) -> Result<Option<String>, String> {
    use std::os::windows::process::CommandExt;
    use std::process::Command;
    const CREATE_NO_WINDOW: u32 = 0x08000000;
    let escaped = title.replace('\'', "''");
    let script = format!(
        "Add-Type -AssemblyName System.Windows.Forms; \
         $f = New-Object System.Windows.Forms.FolderBrowserDialog; \
         $f.Description = '{escaped}'; \
         $f.UseDescriptionForTitle = $true; \
         if ($f.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {{ \
           [Console]::OutputEncoding = [System.Text.Encoding]::UTF8; \
           Write-Output $f.SelectedPath \
         }}"
    );
    let out = Command::new("powershell")
        .args(["-NoProfile", "-WindowStyle", "Hidden", "-STA", "-Command", &script])
        .creation_flags(CREATE_NO_WINDOW)
        .output()
        .map_err(|e| format!("打开文件夹选择器失败: {e}"))?;
    let path = String::from_utf8_lossy(&out.stdout).trim().to_string();
    Ok(if path.is_empty() { None } else { Some(path) })
}

#[cfg(not(target_os = "windows"))]
pub fn pick_folder_dialog(_title: &str) -> Result<Option<String>, String> {
    Ok(None)
}

#[cfg(target_os = "windows")]
pub fn pick_save_file_dialog(
    title: &str,
    default_name: &str,
    filter_label: &str,
    extensions: &[String],
) -> Result<Option<String>, String> {
    use std::ffi::OsStr;
    use std::os::windows::ffi::{OsStrExt, OsStringExt};
    use std::ptr;

    #[repr(C)]
    struct OpenFileNameW {
        l_struct_size: u32,
        hwnd_owner: *const std::ffi::c_void,
        h_instance: *const std::ffi::c_void,
        lpstr_filter: *const u16,
        lpstr_custom_filter: *mut u16,
        n_max_cust_filter: u32,
        n_filter_index: u32,
        lpstr_file: *mut u16,
        n_max_file: u32,
        lpstr_file_title: *mut u16,
        n_max_file_title: u32,
        lpstr_initial_dir: *const u16,
        lpstr_title: *const u16,
        flags: u32,
        n_file_offset: u16,
        n_file_extension: u16,
        lpstr_def_ext: *const u16,
        l_cust_data: isize,
        lpfn_hook: *const std::ffi::c_void,
        lp_template_name: *const u16,
        pv_reserved: *const std::ffi::c_void,
        dw_reserved: u32,
        flags_ex: u32,
    }

    #[link(name = "comdlg32")]
    extern "system" {
        fn GetSaveFileNameW(ofn: *mut OpenFileNameW) -> i32;
    }

    const OFN_OVERWRITEPROMPT: u32 = 0x0000_0002;
    const OFN_PATHMUSTEXIST: u32 = 0x0000_0800;
    const OFN_NOCHANGEDIR: u32 = 0x0000_0008;

    let pattern = if extensions.is_empty() {
        "*.*".to_string()
    } else {
        extensions
            .iter()
            .map(|e| format!("*.{}", e.trim_start_matches('.')))
            .collect::<Vec<_>>()
            .join(";")
    };
    let mut filter_wide: Vec<u16> = Vec::new();
    filter_wide.extend(OsStr::new(&format!("{filter_label} ({pattern})")).encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new(&pattern).encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new("所有文件 (*.*)").encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new("*.*").encode_wide());
    filter_wide.push(0);
    filter_wide.push(0);

    let title_wide: Vec<u16> = OsStr::new(title)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let def_ext_wide: Vec<u16> = OsStr::new(
        extensions
            .first()
            .map(|s| s.trim_start_matches('.'))
            .unwrap_or("json"),
    )
    .encode_wide()
    .chain(std::iter::once(0))
    .collect();

    let mut file_buf = vec![0u16; 32768];
    let init_name: Vec<u16> = OsStr::new(default_name).encode_wide().collect();
    let copy_len = init_name.len().min(file_buf.len() - 1);
    file_buf[..copy_len].copy_from_slice(&init_name[..copy_len]);

    let mut ofn = OpenFileNameW {
        l_struct_size: std::mem::size_of::<OpenFileNameW>() as u32,
        hwnd_owner: ptr::null(),
        h_instance: ptr::null(),
        lpstr_filter: filter_wide.as_ptr(),
        lpstr_custom_filter: ptr::null_mut(),
        n_max_cust_filter: 0,
        n_filter_index: 1,
        lpstr_file: file_buf.as_mut_ptr(),
        n_max_file: file_buf.len() as u32,
        lpstr_file_title: ptr::null_mut(),
        n_max_file_title: 0,
        lpstr_initial_dir: ptr::null(),
        lpstr_title: title_wide.as_ptr(),
        flags: OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR,
        n_file_offset: 0,
        n_file_extension: 0,
        lpstr_def_ext: def_ext_wide.as_ptr(),
        l_cust_data: 0,
        lpfn_hook: ptr::null(),
        lp_template_name: ptr::null(),
        pv_reserved: ptr::null(),
        dw_reserved: 0,
        flags_ex: 0,
    };

    let ok = unsafe { GetSaveFileNameW(&mut ofn) };
    if ok == 0 {
        return Ok(None);
    }
    let len = file_buf.iter().position(|&c| c == 0).unwrap_or(0);
    let selected = std::ffi::OsString::from_wide(&file_buf[..len])
        .to_string_lossy()
        .to_string();
    Ok(if selected.is_empty() {
        None
    } else {
        Some(selected)
    })
}

#[cfg(not(target_os = "windows"))]
pub fn pick_save_file_dialog(
    _title: &str,
    _default_name: &str,
    _filter_label: &str,
    _extensions: &[String],
) -> Result<Option<String>, String> {
    Ok(None)
}

#[cfg(target_os = "windows")]
pub fn pick_files_multi_dialog(
    title: &str,
    filter_label: &str,
    extensions: &[String],
) -> Result<Vec<String>, String> {
    use std::ffi::OsStr;
    use std::os::windows::ffi::{OsStrExt, OsStringExt};
    use std::ptr;

    #[repr(C)]
    struct OpenFileNameW {
        l_struct_size: u32,
        hwnd_owner: *const std::ffi::c_void,
        h_instance: *const std::ffi::c_void,
        lpstr_filter: *const u16,
        lpstr_custom_filter: *mut u16,
        n_max_cust_filter: u32,
        n_filter_index: u32,
        lpstr_file: *mut u16,
        n_max_file: u32,
        lpstr_file_title: *mut u16,
        n_max_file_title: u32,
        lpstr_initial_dir: *const u16,
        lpstr_title: *const u16,
        flags: u32,
        n_file_offset: u16,
        n_file_extension: u16,
        lpstr_def_ext: *const u16,
        l_cust_data: isize,
        lpfn_hook: *const std::ffi::c_void,
        lp_template_name: *const u16,
        pv_reserved: *const std::ffi::c_void,
        dw_reserved: u32,
        flags_ex: u32,
    }

    #[link(name = "comdlg32")]
    extern "system" {
        fn GetOpenFileNameW(ofn: *mut OpenFileNameW) -> i32;
    }

    const OFN_ALLOWMULTISELECT: u32 = 0x0000_0200;
    const OFN_PATHMUSTEXIST: u32 = 0x0000_0800;
    const OFN_FILEMUSTEXIST: u32 = 0x0000_1000;
    const OFN_EXPLORER: u32 = 0x0008_0000;
    const OFN_NOCHANGEDIR: u32 = 0x0000_0008;

    let pattern = if extensions.is_empty() {
        "*.*".to_string()
    } else {
        extensions
            .iter()
            .map(|e| format!("*.{}", e.trim_start_matches('.')))
            .collect::<Vec<_>>()
            .join(";")
    };
    let mut filter_wide: Vec<u16> = Vec::new();
    filter_wide.extend(OsStr::new(&format!("{filter_label} ({pattern})")).encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new(&pattern).encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new("所有文件 (*.*)").encode_wide());
    filter_wide.push(0);
    filter_wide.extend(OsStr::new("*.*").encode_wide());
    filter_wide.push(0);
    filter_wide.push(0);

    let title_wide: Vec<u16> = OsStr::new(title)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let mut file_buf = vec![0u16; 65536];

    let mut ofn = OpenFileNameW {
        l_struct_size: std::mem::size_of::<OpenFileNameW>() as u32,
        hwnd_owner: ptr::null(),
        h_instance: ptr::null(),
        lpstr_filter: filter_wide.as_ptr(),
        lpstr_custom_filter: ptr::null_mut(),
        n_max_cust_filter: 0,
        n_filter_index: 1,
        lpstr_file: file_buf.as_mut_ptr(),
        n_max_file: file_buf.len() as u32,
        lpstr_file_title: ptr::null_mut(),
        n_max_file_title: 0,
        lpstr_initial_dir: ptr::null(),
        lpstr_title: title_wide.as_ptr(),
        flags: OFN_ALLOWMULTISELECT | OFN_EXPLORER | OFN_PATHMUSTEXIST | OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR,
        n_file_offset: 0,
        n_file_extension: 0,
        lpstr_def_ext: ptr::null(),
        l_cust_data: 0,
        lpfn_hook: ptr::null(),
        lp_template_name: ptr::null(),
        pv_reserved: ptr::null(),
        dw_reserved: 0,
        flags_ex: 0,
    };

    let ok = unsafe { GetOpenFileNameW(&mut ofn) };
    if ok == 0 {
        return Ok(Vec::new());
    }

    // Parse null-delimited entries terminated by double-null:
    // Single file: [full_path, empty]
    // Multi files: [directory, file1, file2, ..., empty]
    let mut parts: Vec<String> = Vec::new();
    let mut start = 0usize;
    while start < file_buf.len() {
        let Some(rel) = file_buf[start..].iter().position(|&c| c == 0) else {
            break;
        };
        if rel == 0 {
            break;
        }
        let s = std::ffi::OsString::from_wide(&file_buf[start..start + rel])
            .to_string_lossy()
            .to_string();
        parts.push(s);
        start += rel + 1;
    }

    if parts.is_empty() {
        Ok(Vec::new())
    } else if parts.len() == 1 {
        Ok(parts)
    } else {
        let dir = PathBuf::from(&parts[0]);
        Ok(parts[1..]
            .iter()
            .map(|name| dir.join(name).to_string_lossy().to_string())
            .collect())
    }
}

#[cfg(not(target_os = "windows"))]
pub fn pick_files_multi_dialog(
    _title: &str,
    _filter_label: &str,
    _extensions: &[String],
) -> Result<Vec<String>, String> {
    Ok(Vec::new())
}

// MARK: - Portable Account + 2FA Import / Export Bundle (100% compatible with macOS v1.3.2)

pub fn encode_transfer_bundle(
    accounts: &[AntigravityAccount],
    two_factor_items: &[TwoFactorEntry],
) -> Result<Vec<u8>, String> {
    let account_ids: HashSet<&str> = accounts.iter().map(|a| a.id.as_str()).collect();
    let email_set: HashSet<String> = accounts.iter().map(|a| a.email.to_lowercase()).collect();
    let matched_2fa: Vec<TwoFactorEntry> = two_factor_items
        .iter()
        .filter(|entry| {
            if let Some(ref linked) = entry.linked_account_id {
                if account_ids.contains(linked.as_str()) {
                    return true;
                }
            }
            email_set.contains(&entry.label.to_lowercase())
        })
        .cloned()
        .collect();

    let bundle = AccountTransferBundle {
        format: "hakimi-accounts-v1".to_string(),
        exported_at: chrono::Utc::now().timestamp(),
        accounts: accounts.to_vec(),
        two_factor_items: matched_2fa,
    };

    serde_json::to_vec_pretty(&bundle).map_err(|e| format!("序列化导出账号数据失败: {e}"))
}

/// Decodes a Hakimi export bundle (`hakimi-accounts-v1`), a full `state.json`, a plain
/// `[AntigravityAccount]` JSON array, or generic Cockpit/JSON account objects.
pub fn decode_transfer_bundle(data: &[u8]) -> Result<AccountTransferBundle, String> {
    // 1. Standard Hakimi transfer bundle or full state.json
    if let Ok(bundle) = serde_json::from_slice::<AccountTransferBundle>(data) {
        if !bundle.accounts.is_empty() || !bundle.two_factor_items.is_empty() {
            return Ok(bundle);
        }
    }

    // 2. Plain array of AntigravityAccount
    if let Ok(list) = serde_json::from_slice::<Vec<AntigravityAccount>>(data) {
        if !list.is_empty() {
            return Ok(AccountTransferBundle {
                format: "hakimi-accounts-v1".to_string(),
                exported_at: chrono::Utc::now().timestamp(),
                accounts: list,
                two_factor_items: Vec::new(),
            });
        }
    }

    // 3. Fallback: generic JSON array or `{ accounts: [...] }` with snake_case / camelCase token fields
    let raw_val: serde_json::Value = serde_json::from_slice(data)
        .map_err(|_| "无法识别该导入文件格式，请选择哈基米导出的 JSON 账号文件或 state.json".to_string())?;
    let raw_list: &[serde_json::Value] = if let Some(arr) = raw_val.as_array() {
        arr.as_slice()
    } else if let Some(arr) = raw_val.get("accounts").and_then(|v| v.as_array()) {
        arr.as_slice()
    } else {
        &[]
    };

    let now = chrono::Utc::now().timestamp();
    let mut parsed: Vec<AntigravityAccount> = Vec::new();
    for item in raw_list {
        let Some(email) = item
            .get("email")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
        else {
            continue;
        };
        let token_obj = item.get("token");
        let refresh = token_obj
            .and_then(|t| t.get("refreshToken").or_else(|| t.get("refresh_token")))
            .or_else(|| item.get("refreshToken").or_else(|| item.get("refresh_token")))
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim()
            .to_string();
        let access = token_obj
            .and_then(|t| t.get("accessToken").or_else(|| t.get("access_token")))
            .or_else(|| item.get("accessToken").or_else(|| item.get("access_token")))
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .trim()
            .to_string();
        if refresh.is_empty() && access.is_empty() {
            continue;
        }
        let id_token = token_obj
            .and_then(|t| t.get("idToken").or_else(|| t.get("id_token")))
            .or_else(|| item.get("idToken").or_else(|| item.get("id_token")))
            .and_then(|v| v.as_str())
            .map(ToString::to_string);
        let expiry_timestamp = token_obj
            .and_then(|t| t.get("expiryTimestamp").or_else(|| t.get("expiry_timestamp")))
            .or_else(|| item.get("expiryTimestamp").or_else(|| item.get("expiry_timestamp")))
            .and_then(|v| v.as_i64())
            .unwrap_or(0);
        let name = item
            .get("name")
            .and_then(|v| v.as_str())
            .map(ToString::to_string);
        let notes = item
            .get("notes")
            .and_then(|v| v.as_str())
            .map(ToString::to_string);
        let tags: Vec<String> = item
            .get("tags")
            .and_then(|v| v.as_array())
            .map(|a| {
                a.iter()
                    .filter_map(|x| x.as_str().map(ToString::to_string))
                    .collect()
            })
            .unwrap_or_default();

        parsed.push(AntigravityAccount {
            id: item
                .get("id")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .map(ToString::to_string)
                .unwrap_or_else(|| uuid::Uuid::new_v4().to_string()),
            email: email.to_string(),
            name,
            avatar_url: item
                .get("avatarUrl")
                .or_else(|| item.get("avatar_url"))
                .and_then(|v| v.as_str())
                .map(ToString::to_string),
            notes,
            tags,
            token: TokenInfo {
                access_token: access,
                refresh_token: refresh,
                expires_in: 3600,
                expiry_timestamp,
                token_type: "Bearer".to_string(),
                id_token,
                granted_scopes: token_obj
                    .and_then(|t| t.get("grantedScopes").or_else(|| t.get("granted_scopes")))
                    .and_then(|v| v.as_str())
                    .map(ToString::to_string),
                project_id: None,
                oauth_client_key: token_obj
                    .and_then(|t| t.get("oauthClientKey").or_else(|| t.get("oauth_client_key")))
                    .and_then(|v| v.as_str())
                    .map(ToString::to_string),
            },
            quota: None,
            quota_error: None,
            subscription_tier: item
                .get("subscriptionTier")
                .or_else(|| item.get("subscription_tier"))
                .and_then(|v| v.as_str())
                .map(ToString::to_string),
            disabled: false,
            disabled_reason: None,
            proxy_config: AccountProxyConfig::default(),
            created_at: now,
            last_used_at: now,
            last_switched_at: None,
        });
    }

    if !parsed.is_empty() {
        return Ok(AccountTransferBundle {
            format: "hakimi-accounts-v1".to_string(),
            exported_at: now,
            accounts: parsed,
            two_factor_items: Vec::new(),
        });
    }

    Err("无法识别该导入文件格式，请选择哈基米导出的 JSON 账号文件或 state.json".to_string())
}
