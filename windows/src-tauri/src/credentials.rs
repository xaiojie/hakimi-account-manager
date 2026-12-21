use crate::models::AntigravityAccount;
use base64::Engine as _;
use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};

pub fn gemini_dir() -> PathBuf {
    dirs::home_dir()
        .unwrap_or_else(|| PathBuf::from("."))
        .join(".gemini")
}

pub fn desktop_token_file() -> PathBuf {
    gemini_dir().join("jetski-standalone-oauth-token")
}

pub fn desktop_unified_token_file() -> PathBuf {
    gemini_dir().join("jetski-standalone-oauth-token-unified")
}

pub fn desktop_unified_session_file() -> PathBuf {
    gemini_dir().join("antigravity-unified-session")
}

pub fn cli_dir() -> PathBuf {
    gemini_dir().join("antigravity-cli")
}

pub fn cli_token_file() -> PathBuf {
    cli_dir().join("antigravity-oauth-token")
}

pub fn cli_unified_token_file() -> PathBuf {
    cli_dir().join("antigravity-oauth-token-unified")
}

pub fn cli_unified_session_file() -> PathBuf {
    cli_dir().join("antigravity-oauth-token-unified-session")
}

#[derive(Serialize)]
struct EncodableToken<'a> {
    access_token: &'a str,
    token_type: &'a str,
    refresh_token: &'a str,
    expiry: String,
}

#[derive(Serialize)]
struct EncodablePayload<'a> {
    token: EncodableToken<'a>,
    auth_method: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    id_token: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    id_token_email: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    unified: Option<bool>,
}

/// Builds byte-compatible Antigravity credential JSON.
/// `include_email_hint` MUST remain `false` for real Windows Credential Manager & Desktop/CLI files.
pub fn build_credential_payload_json(
    account: &AntigravityAccount,
    include_email_hint: bool,
) -> Result<String, String> {
    let access = account.token.access_token.trim();
    let refresh = account.token.refresh_token.trim();
    if access.is_empty() || refresh.is_empty() {
        return Err("账号缺少有效的 access_token 或 refresh_token，请先重新授权".to_string());
    }

    let dt = chrono::DateTime::from_timestamp(account.token.expiry_timestamp, 0)
        .unwrap_or_else(chrono::Utc::now);
    let expiry = dt.format("%Y-%m-%dT%H:%M:%S.000000Z").to_string();

    let is_unified = account.token.is_unified_oauth();
    let payload = EncodablePayload {
        token: EncodableToken {
            access_token: access,
            token_type: "Bearer",
            refresh_token: refresh,
            expiry,
        },
        auth_method: "consumer",
        id_token: account
            .token
            .id_token
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty()),
        id_token_email: if include_email_hint || is_unified {
            Some(account.email.as_str())
        } else {
            None
        },
        unified: if is_unified { Some(true) } else { None },
    };

    serde_json::to_string(&payload).map_err(|e| format!("序列化凭据 JSON 失败: {e}"))
}

pub fn write_isolated_cli_profile(
    profile_dir: &Path,
    account: &AntigravityAccount,
) -> Result<PathBuf, String> {
    fs::create_dir_all(profile_dir).map_err(|e| format!("创建临时凭据目录失败: {e}"))?;
    let payload_json = build_credential_payload_json(account, true)?;
    let is_unified = account.token.is_unified_oauth();
    let legacy_path = profile_dir.join("antigravity-oauth-token");
    let unified_path = profile_dir.join("antigravity-oauth-token-unified");
    let marker_path = profile_dir.join("antigravity-oauth-token-unified-session");

    if is_unified {
        atomic_write(&unified_path, payload_json.as_bytes())?;
        atomic_write(&marker_path, b"")?;
        let _ = fs::remove_file(&legacy_path);
        Ok(unified_path)
    } else {
        atomic_write(&legacy_path, payload_json.as_bytes())?;
        let _ = fs::remove_file(&unified_path);
        let _ = fs::remove_file(&marker_path);
        Ok(legacy_path)
    }
}

pub fn write_credentials(account: &AntigravityAccount, target: &str) -> Result<(), String> {
    let payload_json = build_credential_payload_json(account, false)?;
    let is_unified = account.token.is_unified_oauth();

    if is_unified {
        write_system_credential(&payload_json, "gemini:antigravity-unified", "antigravity-unified")?;
        atomic_write(&desktop_unified_token_file(), payload_json.as_bytes())?;
        atomic_write(&desktop_unified_session_file(), b"")?;
        if target == "cli" || cli_dir().exists() {
            atomic_write(&cli_unified_token_file(), payload_json.as_bytes())?;
            atomic_write(&cli_unified_session_file(), b"")?;
        }
    } else {
        write_system_credential(&payload_json, "gemini:antigravity", "antigravity")?;
        atomic_write(&desktop_token_file(), payload_json.as_bytes())?;
        let _ = fs::remove_file(desktop_unified_session_file());
        if target == "cli" || cli_dir().exists() {
            atomic_write(&cli_token_file(), payload_json.as_bytes())?;
            let _ = fs::remove_file(cli_unified_session_file());
        }
    }

    Ok(())
}

#[cfg(target_os = "windows")]
fn write_system_credential(
    payload_json: &str,
    target_name_str: &str,
    user_name_str: &str,
) -> Result<(), String> {
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;
    use std::ptr;

    #[repr(C)]
    struct FileTime {
        dw_low_date_time: u32,
        dw_high_date_time: u32,
    }

    #[repr(C)]
    struct CredentialW {
        flags: u32,
        cred_type: u32,
        target_name: *const u16,
        comment: *const u16,
        last_written: FileTime,
        credential_blob_size: u32,
        credential_blob: *const u8,
        persist: u32,
        attribute_count: u32,
        attributes: *const std::ffi::c_void,
        target_alias: *const u16,
        user_name: *const u16,
    }

    #[link(name = "advapi32")]
    extern "system" {
        fn CredWriteW(credential: *const CredentialW, flags: u32) -> i32;
    }

    const CRED_TYPE_GENERIC: u32 = 1;
    const CRED_PERSIST_LOCAL_MACHINE: u32 = 2;

    let target_wide: Vec<u16> = OsStr::new(target_name_str)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    let user_wide: Vec<u16> = OsStr::new(user_name_str)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();

    let secret = payload_json.as_bytes();
    if secret.len() > 2560 {
        return Err(format!(
            "凭据内容超过 Windows 凭据管理器上限 ({} > 2560 字节)",
            secret.len()
        ));
    }

    let credential = CredentialW {
        flags: 0,
        cred_type: CRED_TYPE_GENERIC,
        target_name: target_wide.as_ptr(),
        comment: ptr::null(),
        last_written: FileTime {
            dw_low_date_time: 0,
            dw_high_date_time: 0,
        },
        credential_blob_size: secret.len() as u32,
        credential_blob: secret.as_ptr(),
        persist: CRED_PERSIST_LOCAL_MACHINE,
        attribute_count: 0,
        attributes: ptr::null(),
        target_alias: ptr::null(),
        user_name: user_wide.as_ptr(),
    };

    unsafe {
        if CredWriteW(&credential, 0) == 0 {
            let err = std::io::Error::last_os_error();
            return Err(format!("写入 Windows 凭据管理器失败: {err}"));
        }
    }
    Ok(())
}

#[cfg(not(target_os = "windows"))]
fn write_system_credential(
    _payload_json: &str,
    _target_name_str: &str,
    _user_name_str: &str,
) -> Result<(), String> {
    Ok(())
}

fn atomic_write(dest: &Path, bytes: &[u8]) -> Result<(), String> {
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("创建凭据目录失败: {e}"))?;
    }
    let tmp = dest.with_extension(format!("tmp.{}", uuid::Uuid::new_v4()));
    fs::write(&tmp, bytes).map_err(|e| format!("写入临时凭据文件失败: {e}"))?;
    if dest.exists() {
        let _ = fs::remove_file(dest);
    }
    fs::rename(&tmp, dest).map_err(|e| format!("保存凭据文件失败: {e}"))?;
    Ok(())
}

pub fn detect_current_active_email() -> Option<String> {
    let unified = desktop_unified_session_file().exists() || cli_unified_session_file().exists();
    let candidates = if unified {
        [
            desktop_unified_token_file(),
            cli_unified_token_file(),
            desktop_token_file(),
            cli_token_file(),
        ]
    } else {
        [
            desktop_token_file(),
            cli_token_file(),
            desktop_unified_token_file(),
            cli_unified_token_file(),
        ]
    };
    for path in candidates {
        if let Ok(content) = fs::read_to_string(path) {
            if let Some(email) = extract_email_from_credential_json(&content) {
                return Some(email);
            }
        }
    }
    None
}

pub fn extract_email_from_credential_json(raw: &str) -> Option<String> {
    let trimmed = raw.trim();
    let json_text = if let Some(b64) = trimmed.strip_prefix("go-keyring-base64:") {
        let bytes = base64::engine::general_purpose::STANDARD.decode(b64).ok()?;
        String::from_utf8(bytes).ok()?
    } else {
        trimmed.to_string()
    };

    let val: serde_json::Value = serde_json::from_str(&json_text).ok()?;
    if let Some(email) = val.get("id_token_email").and_then(|v| v.as_str()) {
        if !email.is_empty() {
            return Some(email.to_string());
        }
    }
    if let Some(jwt) = val.get("id_token").and_then(|v| v.as_str()) {
        return decode_email_from_jwt(jwt);
    }
    None
}

pub fn decode_email_from_jwt(jwt: &str) -> Option<String> {
    let payload_b64 = jwt.split('.').nth(1)?;
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD
        .decode(payload_b64)
        .or_else(|_| base64::engine::general_purpose::URL_SAFE.decode(payload_b64))
        .ok()?;
    let val: serde_json::Value = serde_json::from_slice(&bytes).ok()?;
    val.get("email")
        .and_then(|v| v.as_str())
        .map(ToString::to_string)
}
