use crate::models::TwoFactorEntry;
use base64::Engine as _;
use data_encoding::BASE32_NOPAD;
use hmac::{Hmac, Mac};
use serde::Serialize;
use sha1::Sha1;
use sha2::{Sha256, Sha512};
use url::Url;

type HmacSha1 = Hmac<Sha1>;
type HmacSha256 = Hmac<Sha256>;
type HmacSha512 = Hmac<Sha512>;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TwoFactorCode {
    pub entry_id: String,
    pub code: String,
    pub formatted: String,
    pub remaining_seconds: u64,
    pub period: u64,
}

pub fn normalize_base32(input: &str) -> String {
    input
        .chars()
        .filter(|c| c.is_ascii_alphanumeric())
        .collect::<String>()
        .to_uppercase()
        .trim_end_matches('=')
        .to_string()
}

pub fn decode_base32_secret(secret: &str) -> Result<Vec<u8>, String> {
    let norm = normalize_base32(secret);
    if norm.is_empty() {
        return Err("2FA 密钥为空".to_string());
    }
    BASE32_NOPAD
        .decode(norm.as_bytes())
        .map_err(|_| "无效的 Base32 2FA 密钥".to_string())
}

pub fn generate_totp(entry: &TwoFactorEntry, now_secs: u64) -> Option<TwoFactorCode> {
    let key = decode_base32_secret(&entry.secret).ok()?;
    let period = if entry.period > 0 { entry.period } else { 30 };
    let digits = if entry.digits == 8 { 8 } else { 6 };
    let counter = now_secs / period;
    let remaining = period - (now_secs % period);
    let msg = counter.to_be_bytes();

    let digest: Vec<u8> = match entry.algorithm.to_uppercase().as_str() {
        "SHA256" => {
            let mut mac = HmacSha256::new_from_slice(&key).ok()?;
            mac.update(&msg);
            mac.finalize().into_bytes().to_vec()
        }
        "SHA512" => {
            let mut mac = HmacSha512::new_from_slice(&key).ok()?;
            mac.update(&msg);
            mac.finalize().into_bytes().to_vec()
        }
        _ => {
            let mut mac = HmacSha1::new_from_slice(&key).ok()?;
            mac.update(&msg);
            mac.finalize().into_bytes().to_vec()
        }
    };

    let offset = (*digest.last()? & 0x0f) as usize;
    if offset + 4 > digest.len() {
        return None;
    }
    let bin: u32 = ((digest[offset] as u32 & 0x7f) << 24)
        | ((digest[offset + 1] as u32) << 16)
        | ((digest[offset + 2] as u32) << 8)
        | (digest[offset + 3] as u32);
    let modulo = if digits == 8 { 100_000_000 } else { 1_000_000 };
    let otp = bin % modulo;
    let code = if digits == 8 {
        format!("{otp:08}")
    } else {
        format!("{otp:06}")
    };
    let formatted = if digits == 8 {
        format!("{} {}", &code[..4], &code[4..])
    } else {
        format!("{} {}", &code[..3], &code[3..])
    };

    Some(TwoFactorCode {
        entry_id: entry.id.clone(),
        code,
        formatted,
        remaining_seconds: remaining,
        period,
    })
}

pub fn preview_totp(secret: &str, digits: u32, period: u64, algorithm: &str) -> Option<TwoFactorCode> {
    let norm = normalize_base32(secret);
    if norm.is_empty() {
        return None;
    }
    let temp = TwoFactorEntry {
        id: "preview".to_string(),
        issuer: "Preview".to_string(),
        label: "preview".to_string(),
        secret: norm,
        digits,
        period,
        algorithm: algorithm.to_string(),
        linked_account_id: None,
        notes: None,
        created_at: 0,
    };
    let now = chrono::Utc::now().timestamp().max(0) as u64;
    generate_totp(&temp, now)
}

pub fn export_otpauth_uri(entry: &TwoFactorEntry) -> String {
    let issuer_clean = entry.issuer.trim();
    let label_clean = entry.label.trim();
    let label_part = if issuer_clean.is_empty() {
        label_clean.to_string()
    } else {
        format!("{issuer_clean}:{label_clean}")
    };
    let encoded_label: String = url::form_urlencoded::byte_serialize(label_part.as_bytes())
        .collect::<String>()
        .replace('+', "%20");
    let mut uri = format!(
        "otpauth://totp/{}?secret={}",
        encoded_label,
        normalize_base32(&entry.secret)
    );
    if !issuer_clean.is_empty() {
        let enc_iss: String = url::form_urlencoded::byte_serialize(issuer_clean.as_bytes())
            .collect::<String>()
            .replace('+', "%20");
        uri.push_str(&format!("&issuer={enc_iss}"));
    }
    let algo = entry.algorithm.to_uppercase();
    if !algo.is_empty() && algo != "SHA1" {
        uri.push_str(&format!("&algorithm={algo}"));
    }
    if entry.digits != 6 {
        uri.push_str(&format!("&digits={}", entry.digits));
    }
    if entry.period != 30 {
        uri.push_str(&format!("&period={}", entry.period));
    }
    uri
}

pub fn parse_import_input(
    raw: &str,
    default_issuer: &str,
    default_label: &str,
) -> Result<Vec<TwoFactorEntry>, String> {
    let mut results = Vec::new();
    for line in raw.lines().map(str::trim).filter(|l| !l.is_empty()) {
        let lower = line.to_lowercase();
        if lower.starts_with("otpauth-migration://") {
            results.extend(parse_google_migration_uri(line)?);
        } else if lower.starts_with("otpauth://") {
            results.push(parse_otpauth_uri(line)?);
        } else {
            let norm = normalize_base32(line);
            decode_base32_secret(&norm)?;
            results.push(TwoFactorEntry {
                id: uuid::Uuid::new_v4().to_string(),
                issuer: if default_issuer.trim().is_empty() {
                    "Google".to_string()
                } else {
                    default_issuer.trim().to_string()
                },
                label: if default_label.trim().is_empty() {
                    "未命名账号".to_string()
                } else {
                    default_label.trim().to_string()
                },
                secret: norm,
                digits: 6,
                period: 30,
                algorithm: "SHA1".to_string(),
                linked_account_id: None,
                notes: None,
                created_at: chrono::Utc::now().timestamp(),
            });
        }
    }
    if results.is_empty() {
        return Err("请输入 otpauth://、otpauth-migration:// 或 Base32 密钥".to_string());
    }
    Ok(results)
}

fn parse_otpauth_uri(uri: &str) -> Result<TwoFactorEntry, String> {
    let parsed = Url::parse(uri).map_err(|_| "无效的 otpauth:// 链接".to_string())?;
    let raw_label = parsed.path().trim_start_matches('/');
    let decoded_label = url::form_urlencoded::parse(raw_label.as_bytes())
        .map(|(k, _)| k.into_owned())
        .next()
        .unwrap_or_else(|| raw_label.to_string());

    let (path_issuer, label) = if let Some((iss, lbl)) = decoded_label.split_once(':') {
        (iss.trim().to_string(), lbl.trim().to_string())
    } else {
        (String::new(), decoded_label.trim().to_string())
    };

    let params: std::collections::HashMap<String, String> =
        parsed.query_pairs().into_owned().collect();
    let secret = normalize_base32(
        params
            .get("secret")
            .ok_or_else(|| "otpauth:// 链接缺少 secret 参数".to_string())?,
    );
    decode_base32_secret(&secret)?;

    let issuer = params
        .get("issuer")
        .cloned()
        .filter(|s| !s.is_empty())
        .or_else(|| (!path_issuer.is_empty()).then_some(path_issuer))
        .unwrap_or_else(|| "Google".to_string());

    let digits = params
        .get("digits")
        .and_then(|d| d.parse::<u32>().ok())
        .filter(|&d| d == 6 || d == 8)
        .unwrap_or(6);
    let period = params
        .get("period")
        .and_then(|p| p.parse::<u64>().ok())
        .filter(|&p| p > 0)
        .unwrap_or(30);
    let algorithm = params
        .get("algorithm")
        .map(|a| a.to_uppercase())
        .filter(|a| matches!(a.as_str(), "SHA1" | "SHA256" | "SHA512"))
        .unwrap_or_else(|| "SHA1".to_string());

    Ok(TwoFactorEntry {
        id: uuid::Uuid::new_v4().to_string(),
        issuer,
        label: if label.is_empty() {
            "Google 账号".to_string()
        } else {
            label
        },
        secret,
        digits,
        period,
        algorithm,
        linked_account_id: None,
        notes: None,
        created_at: chrono::Utc::now().timestamp(),
    })
}

/// Minimal pure-Rust protobuf decoder for Google Authenticator `otpauth-migration://offline?data=...`
fn parse_google_migration_uri(uri: &str) -> Result<Vec<TwoFactorEntry>, String> {
    let parsed = Url::parse(uri).map_err(|_| "无效的 otpauth-migration:// 链接".to_string())?;
    let data_b64 = parsed
        .query_pairs()
        .find(|(k, _)| k == "data")
        .map(|(_, v)| v.into_owned())
        .ok_or_else(|| "迁移链接缺少 data 参数".to_string())?;
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(data_b64.replace(' ', "+"))
        .map_err(|_| "迁移链接 Base64 解码失败".to_string())?;

    let mut entries = Vec::new();
    let mut i = 0usize;
    while i < bytes.len() {
        let (tag, next) = read_varint(&bytes, i).ok_or("Protobuf 解析失败")?;
        i = next;
        let field = tag >> 3;
        let wire = tag & 0x07;
        match (field, wire) {
            (1, 2) => {
                let (len, start) = read_varint(&bytes, i).ok_or("Protobuf 长度解析失败")?;
                let end = start + len as usize;
                if end > bytes.len() {
                    break;
                }
                if let Some(entry) = decode_otp_param(&bytes[start..end]) {
                    entries.push(entry);
                }
                i = end;
            }
            (_, 0) => {
                let (_, next) = read_varint(&bytes, i).ok_or("Protobuf varint 解析失败")?;
                i = next;
            }
            (_, 2) => {
                let (len, start) = read_varint(&bytes, i).ok_or("Protobuf skip 失败")?;
                i = start + len as usize;
            }
            _ => break,
        }
    }
    if entries.is_empty() {
        return Err("迁移数据中未找到有效的 TOTP 条目".to_string());
    }
    Ok(entries)
}

fn decode_otp_param(buf: &[u8]) -> Option<TwoFactorEntry> {
    let mut secret_bytes: Vec<u8> = Vec::new();
    let mut name = String::new();
    let mut issuer = String::new();
    let mut algo = "SHA1".to_string();
    let mut digits = 6u32;

    let mut i = 0usize;
    while i < buf.len() {
        let (tag, next) = read_varint(buf, i)?;
        i = next;
        let field = tag >> 3;
        let wire = tag & 0x07;
        match (field, wire) {
            (1, 2) => {
                let (len, start) = read_varint(buf, i)?;
                let end = start + len as usize;
                secret_bytes = buf.get(start..end)?.to_vec();
                i = end;
            }
            (2, 2) => {
                let (len, start) = read_varint(buf, i)?;
                let end = start + len as usize;
                name = String::from_utf8_lossy(buf.get(start..end)?).to_string();
                i = end;
            }
            (3, 2) => {
                let (len, start) = read_varint(buf, i)?;
                let end = start + len as usize;
                issuer = String::from_utf8_lossy(buf.get(start..end)?).to_string();
                i = end;
            }
            (4, 0) => {
                let (v, next) = read_varint(buf, i)?;
                algo = match v {
                    2 => "SHA256".to_string(),
                    3 => "SHA512".to_string(),
                    _ => "SHA1".to_string(),
                };
                i = next;
            }
            (5, 0) => {
                let (v, next) = read_varint(buf, i)?;
                digits = if v == 2 { 8 } else { 6 };
                i = next;
            }
            (_, 0) => {
                let (_, next) = read_varint(buf, i)?;
                i = next;
            }
            (_, 2) => {
                let (len, start) = read_varint(buf, i)?;
                i = start + len as usize;
            }
            _ => break,
        }
    }
    if secret_bytes.is_empty() {
        return None;
    }
    let secret = BASE32_NOPAD.encode(&secret_bytes);
    let label = name
        .split_once(':')
        .map(|(_, r)| r.trim().to_string())
        .unwrap_or_else(|| name.trim().to_string());

    Some(TwoFactorEntry {
        id: uuid::Uuid::new_v4().to_string(),
        issuer: if issuer.is_empty() {
            "Google".to_string()
        } else {
            issuer
        },
        label: if label.is_empty() {
            "导入账号".to_string()
        } else {
            label
        },
        secret,
        digits,
        period: 30,
        algorithm: algo,
        linked_account_id: None,
        notes: None,
        created_at: chrono::Utc::now().timestamp(),
    })
}

fn read_varint(buf: &[u8], mut idx: usize) -> Option<(u64, usize)> {
    let mut val = 0u64;
    let mut shift = 0u32;
    while idx < buf.len() {
        let b = buf[idx];
        idx += 1;
        val |= ((b & 0x7f) as u64) << shift;
        if b & 0x80 == 0 {
            return Some((val, idx));
        }
        shift += 7;
        if shift >= 64 {
            return None;
        }
    }
    None
}
