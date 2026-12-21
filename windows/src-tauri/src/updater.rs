use crate::models::{AppReleaseInfo, ResolvedProxy};
use crate::oauth;
use sha2::{Digest, Sha256};
use std::cmp::Ordering;
use std::fs;

pub const GITHUB_REPO_SLUG: &str = "xaiojie/hakimi-account-manager";
pub const LATEST_MANIFEST_URL: &str =
    "https://github.com/xaiojie/hakimi-account-manager/releases/latest/download/release-manifest.json";
pub const LATEST_RELEASE_WEB_URL: &str =
    "https://github.com/xaiojie/hakimi-account-manager/releases/latest";
pub const LATEST_RELEASE_API: &str =
    "https://api.github.com/repos/xaiojie/hakimi-account-manager/releases/latest";

pub fn current_app_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

pub fn compare_versions(lhs: &str, rhs: &str) -> Ordering {
    let parse = |s: &str| -> Vec<u64> {
        s.trim()
            .trim_start_matches(['v', 'V'])
            .split('-')
            .next()
            .unwrap_or("")
            .split('.')
            .map(|p| p.parse::<u64>().unwrap_or(0))
            .collect()
    };
    let a = parse(lhs);
    let b = parse(rhs);
    let len = a.len().max(b.len());
    for i in 0..len {
        let x = *a.get(i).unwrap_or(&0);
        let y = *b.get(i).unwrap_or(&0);
        match x.cmp(&y) {
            Ordering::Equal => continue,
            other => return other,
        }
    }
    Ordering::Equal
}

pub async fn check_for_updates(proxy: &ResolvedProxy) -> Result<Option<AppReleaseInfo>, String> {
    let client = oauth::build_http_client(proxy, 15)?;
    let current = current_app_version();

    // 1. Primary: Rate-limit-free release-manifest.json served directly via GitHub Release CDN
    if let Ok(resp) = client
        .get(LATEST_MANIFEST_URL)
        .header("Accept", "application/json")
        .send()
        .await
    {
        if resp.status().is_success() {
            if let Ok(val) = resp.json::<serde_json::Value>().await {
                if let Ok(rel) = parse_release_json(&val) {
                    return Ok(filter_newer_release(rel, &current));
                }
            }
        }
    }

    // 2. Fallback A: Rate-limit-free GitHub web redirect (/releases/latest -> /releases/tag/<tag>) + SHA256SUMS.txt
    if let Ok(Some(rel)) = fetch_release_via_web_redirect(&client).await {
        return Ok(filter_newer_release(rel, &current));
    }

    // 3. Fallback B: GitHub REST API (legacy backup)
    let resp = client
        .get(LATEST_RELEASE_API)
        .header("Accept", "application/vnd.github+json")
        .send()
        .await
        .map_err(|e| format!("检查更新失败: {e}"))?;
    if !resp.status().is_success() {
        let code = resp.status().as_u16();
        if code == 403 || code == 429 {
            return Err(format!(
                "GitHub API 限流 (HTTP {code})，且备用通道暂不可用，请稍后重试"
            ));
        }
        return Err(format!("GitHub Releases 请求失败 (HTTP {})", resp.status()));
    }
    let val: serde_json::Value = resp
        .json()
        .await
        .map_err(|e| format!("解析 Release 信息失败: {e}"))?;

    let rel = parse_release_json(&val)?;
    Ok(filter_newer_release(rel, &current))
}

fn filter_newer_release(rel: AppReleaseInfo, current: &str) -> Option<AppReleaseInfo> {
    if compare_versions(&rel.version, current) == Ordering::Greater {
        Some(rel)
    } else {
        None
    }
}

pub fn parse_release_json(val: &serde_json::Value) -> Result<AppReleaseInfo, String> {
    let tag_name = val
        .get("tag_name")
        .and_then(|v| v.as_str())
        .ok_or_else(|| "Release 缺少 tag_name".to_string())?
        .to_string();
    let version = tag_name.trim_start_matches(['v', 'V']).to_string();

    let mut installer_url = None;
    let mut installer_name = None;
    let mut installer_size = 0u64;
    let mut sha256_url = None;

    if let Some(assets) = val.get("assets").and_then(|v| v.as_array()) {
        for a in assets {
            let name = a.get("name").and_then(|v| v.as_str()).unwrap_or("");
            let dl = a
                .get("browser_download_url")
                .and_then(|v| v.as_str())
                .map(ToString::to_string);
            let size = a.get("size").and_then(|v| v.as_u64()).unwrap_or(0);
            let lower = name.to_lowercase();
            if lower.contains("sha256") && lower.ends_with(".txt") {
                sha256_url = dl;
            } else if lower.ends_with("-setup.exe")
                || (lower.contains("windows") && lower.ends_with(".exe"))
            {
                installer_url = dl;
                installer_name = Some(name.to_string());
                installer_size = size;
            } else if installer_url.is_none() && lower.ends_with(".msi") {
                installer_url = dl;
                installer_name = Some(name.to_string());
                installer_size = size;
            }
        }
    }

    Ok(AppReleaseInfo {
        tag_name,
        version,
        title: val
            .get("name")
            .and_then(|v| v.as_str())
            .unwrap_or("发现新版本")
            .to_string(),
        notes: val
            .get("body")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string(),
        html_url: val
            .get("html_url")
            .and_then(|v| v.as_str())
            .unwrap_or("https://github.com/xaiojie/hakimi-account-manager/releases")
            .to_string(),
        installer_url,
        installer_name,
        installer_size,
        sha256_url,
    })
}

async fn fetch_release_via_web_redirect(
    client: &reqwest::Client,
) -> Result<Option<AppReleaseInfo>, String> {
    let resp = client
        .head(LATEST_RELEASE_WEB_URL)
        .send()
        .await
        .map_err(|e| format!("检查更新重定向失败: {e}"))?;
    let Some(tag_name) = parse_tag_from_release_url(resp.url().as_str()) else {
        return Ok(None);
    };
    let version = tag_name.trim_start_matches(['v', 'V']).to_string();
    let sha_url = format!(
        "https://github.com/{GITHUB_REPO_SLUG}/releases/download/{tag_name}/SHA256SUMS.txt"
    );
    let mut file_name = format!("HakimiAccountManager-{tag_name}-windows-x64-setup.exe");
    if let Ok(r) = client.get(&sha_url).send().await {
        if r.status().is_success() {
            if let Ok(text) = r.text().await {
                if let Some(matched) = pick_windows_installer_from_sha256sums(&text) {
                    file_name = matched;
                }
            }
        }
    }
    let dl_url = format!(
        "https://github.com/{GITHUB_REPO_SLUG}/releases/download/{tag_name}/{file_name}"
    );
    let mut size = 0u64;
    if let Ok(hr) = client.head(&dl_url).send().await {
        if let Some(cl) = hr.content_length() {
            size = cl;
        }
    }
    Ok(Some(AppReleaseInfo {
        tag_name: tag_name.clone(),
        version,
        title: format!("{tag_name} — 哈基米账号管理助手"),
        notes: format!(
            "已通过免限流直连通道检测到最新版本 {tag_name}，支持应用内一键下载并校验更新。"
        ),
        html_url: format!("https://github.com/{GITHUB_REPO_SLUG}/releases/tag/{tag_name}"),
        installer_url: Some(dl_url),
        installer_name: Some(file_name),
        installer_size: size,
        sha256_url: Some(sha_url),
    }))
}

pub fn parse_tag_from_release_url(url_str: &str) -> Option<String> {
    let marker = "/releases/tag/";
    let idx = url_str.find(marker)?;
    let rest = &url_str[idx + marker.len()..];
    let tag = rest
        .split(['?', '#', '/'])
        .next()
        .unwrap_or("")
        .trim();
    if tag.is_empty() || tag == "latest" {
        None
    } else {
        Some(tag.to_string())
    }
}

pub fn pick_windows_installer_from_sha256sums(content: &str) -> Option<String> {
    let mut candidates: Vec<String> = Vec::new();
    for line in content.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() >= 2 {
            let fname = parts[1].trim_start_matches('*');
            let lower = fname.to_lowercase();
            if lower.ends_with(".exe") || lower.ends_with(".msi") {
                candidates.push(fname.to_string());
            }
        }
    }
    candidates
        .iter()
        .find(|f| f.to_lowercase().ends_with("-setup.exe"))
        .or_else(|| candidates.iter().find(|f| f.to_lowercase().ends_with(".exe")))
        .or_else(|| candidates.first())
        .cloned()
}

pub async fn download_and_launch_installer(
    release: &AppReleaseInfo,
    proxy: &ResolvedProxy,
) -> Result<(), String> {
    let dl_url = release
        .installer_url
        .as_deref()
        .ok_or_else(|| "当前版本未提供 Windows 安装包，请前往 GitHub 页面查看".to_string())?;
    let file_name = release
        .installer_name
        .as_deref()
        .unwrap_or("HakimiAccountManager-Setup.exe");

    let client = oauth::build_http_client(proxy, 180)?;
    let resp = client
        .get(dl_url)
        .send()
        .await
        .map_err(|e| format!("下载安装包失败: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("下载安装包返回 HTTP {}", resp.status()));
    }
    let bytes = resp
        .bytes()
        .await
        .map_err(|e| format!("读取安装包失败: {e}"))?;

    // Optional SHA-256 verification when SHA256SUMS.txt includes the installer
    if let Some(sha_url) = release.sha256_url.as_deref() {
        if let Ok(r) = client.get(sha_url).send().await {
            if let Ok(sums) = r.text().await {
                if let Some(expected) = parse_sha256_for_file(&sums, file_name) {
                    let actual = hex::encode(Sha256::digest(&bytes));
                    if actual.to_lowercase() != expected.to_lowercase() {
                        return Err("安装包 SHA-256 校验失败，已中止更新".to_string());
                    }
                }
            }
        }
    }

    let dest = std::env::temp_dir().join(file_name);
    fs::write(&dest, &bytes).map_err(|e| format!("保存安装包失败: {e}"))?;

    crate::store::open_external_url(&dest.to_string_lossy())?;
    Ok(())
}

pub fn parse_sha256_for_file(content: &str, file_name: &str) -> Option<String> {
    for line in content.lines() {
        let parts: Vec<&str> = line.split_whitespace().collect();
        if parts.len() >= 2 && parts[1].trim_start_matches('*') == file_name {
            return Some(parts[0].to_lowercase());
        }
    }
    None
}
