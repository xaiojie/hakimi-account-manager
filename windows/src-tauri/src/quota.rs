use crate::credentials;
use crate::launcher;
use crate::models::{
    AntigravityAccount, QuotaBucket, QuotaGroup, QuotaSnapshot, RecommendedAccountCandidate,
    ResolvedProxy, TokenInfo,
};
use crate::oauth;
use std::fs;
use std::path::Path;
use std::process::Command;

pub struct QuotaFetchOutcome {
    pub quota: QuotaSnapshot,
    pub renewed_token: Option<TokenInfo>,
}

const QUOTA_STRIPPED_ENV_KEYS: &[&str] = &[
    "GEMINI_API_KEY",
    "GOOGLE_API_KEY",
    "GOOGLE_APPLICATION_CREDENTIALS",
    "AGY_ADC_AUTH",
    "GOOGLE_GEMINI_BASE_URL",
    "CLOUD_CODE_URL",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "ALL_PROXY",
    "NO_PROXY",
    "http_proxy",
    "https_proxy",
    "all_proxy",
    "no_proxy",
];

fn run_isolated_agy(
    effective_cli: &str,
    args: &[&str],
    temp_root: &Path,
    proxy: &ResolvedProxy,
) -> Result<(bool, String, String), String> {
    let mut cmd = Command::new(effective_cli);
    cmd.args(args)
        .current_dir(temp_root)
        .stdin(std::process::Stdio::null())
        .env("HOME", temp_root)
        .env("USERPROFILE", temp_root);

    for k in QUOTA_STRIPPED_ENV_KEYS {
        cmd.env_remove(k);
    }
    for (k, v) in launcher::proxy_env_pairs(proxy) {
        if v.is_empty() {
            cmd.env_remove(k);
        } else {
            cmd.env(k, v);
        }
    }

    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        const CREATE_NO_WINDOW: u32 = 0x08000000;
        cmd.creation_flags(CREATE_NO_WINDOW);
    }

    let out = cmd
        .output()
        .map_err(|e| format!("执行 agy 命令失败: {e}"))?;
    Ok((
        out.status.success(),
        String::from_utf8_lossy(&out.stdout).to_string(),
        String::from_utf8_lossy(&out.stderr).to_string(),
    ))
}

/// Fetches account quota via isolated `agy usage --json` & best-effort `/credits` profile.
pub async fn fetch_quota(
    account: &AntigravityAccount,
    cli_path: &str,
    proxy: &ResolvedProxy,
) -> Result<QuotaFetchOutcome, String> {
    let mut working = account.clone();
    let mut renewed: Option<TokenInfo> = None;

    if working.token.is_expired_or_expiring_soon() && !working.token.is_unified_oauth() {
        let fresh = oauth::refresh_access_token(&working.token, proxy).await?;
        working.token = fresh.clone();
        renewed = Some(fresh);
    }

    let effective_cli = if !cli_path.trim().is_empty() {
        cli_path.trim().to_string()
    } else {
        launcher::detect_cli_path()
            .ok_or_else(|| "未检测到 agy CLI，请在设置中配置 agy.exe 路径后刷新配额".to_string())?
    };

    let working_clone = working.clone();
    let proxy_clone = proxy.clone();
    let existing_tier = working.effective_tier();

    let (usage_stdout, credits_opt, cli_renewed) =
        tokio::task::spawn_blocking(move || -> Result<(String, Option<i32>, Option<TokenInfo>), String> {
            let temp_root =
                std::env::temp_dir().join(format!("hakimi-quota-{}", uuid::Uuid::new_v4()));
            let profile_dir = temp_root.join(".gemini").join("antigravity-cli");
            let token_path = credentials::write_isolated_cli_profile(&profile_dir, &working_clone)?;

            let usage_res = run_isolated_agy(&effective_cli, &["usage", "--json"], &temp_root, &proxy_clone);
            let credits_res = run_isolated_agy(
                &effective_cli,
                &["-p", "/credits", "--output-format", "json", "--print-timeout", "10s"],
                &temp_root,
                &proxy_clone,
            );
            let renewed_from_file = fs::read_to_string(&token_path)
                .ok()
                .and_then(|raw| {
                    let is_uni = token_path
                        .file_name()
                        .and_then(|s| s.to_str())
                        .is_some_and(|n| n == "antigravity-oauth-token-unified");
                    oauth::parse_cli_token_file(&raw, is_uni).ok().map(|(t, _)| t)
                })
                .filter(|t| !t.access_token.is_empty() && *t != working_clone.token);
            let _ = fs::remove_dir_all(&temp_root);

            let (ok, stdout, stderr) = usage_res?;
            if !ok && stdout.trim().is_empty() {
                return Err(format!(
                    "agy usage 返回异常: {}",
                    stderr.trim().chars().take(240).collect::<String>()
                ));
            }
            let credits = credits_res
                .ok()
                .and_then(|(c_ok, c_out, _)| if c_ok { parse_agy_credits_json(&c_out) } else { None });
            Ok((stdout, credits, renewed_from_file))
        })
        .await
        .map_err(|e| format!("配额任务异常: {e}"))??;

    let mut snapshot = parse_agy_usage_json(&usage_stdout)?;
    if snapshot.credits_remaining.is_none() {
        snapshot.credits_remaining = credits_opt;
    }
    if snapshot.subscription_tier.is_none() {
        snapshot.subscription_tier = existing_tier;
    }
    Ok(QuotaFetchOutcome {
        quota: snapshot,
        renewed_token: cli_renewed.or(renewed),
    })
}

pub async fn renew_unified_token(
    account: &AntigravityAccount,
    cli_path: &str,
    proxy: &ResolvedProxy,
) -> Result<TokenInfo, String> {
    let outcome = fetch_quota(account, cli_path, proxy).await?;
    if let Some(t) = outcome.renewed_token {
        return Ok(t);
    }
    let mut fallback = account.token.clone();
    let now = chrono::Utc::now().timestamp();
    if fallback.expiry_timestamp <= now {
        fallback.expiry_timestamp = now + 1800;
    }
    Ok(fallback)
}

pub fn parse_agy_credits_json(raw: &str) -> Option<i32> {
    let trimmed = raw.trim();
    let start = trimmed.find('{')?;
    let val: serde_json::Value = serde_json::from_str(&trimmed[start..]).ok()?;
    if val.get("status").and_then(|v| v.as_str()) != Some("SUCCESS") {
        return None;
    }
    val.get("command")
        .and_then(|c| c.get("data"))
        .and_then(|d| {
            d.get("remaining_credits")
                .or_else(|| d.get("remainingCredits"))
                .or_else(|| d.get("credits"))
        })
        .and_then(|v| v.as_i64())
        .map(|c| c as i32)
}

pub fn parse_agy_usage_json(raw: &str) -> Result<QuotaSnapshot, String> {
    let trimmed = raw.trim();
    let json_slice = if let Some(start) = trimmed.find('{') {
        &trimmed[start..]
    } else {
        return Err("agy usage 未返回有效 JSON".to_string());
    };

    let val: serde_json::Value =
        serde_json::from_str(json_slice).map_err(|e| format!("解析配额 JSON 失败: {e}"))?;

    // Check explicit error status from agy envelope
    if let Some(status) = val.get("status").and_then(|v| v.as_str()) {
        if status != "SUCCESS" {
            let err_msg = val
                .get("error")
                .and_then(|v| v.as_str())
                .unwrap_or("agy usage 返回非 SUCCESS 状态");
            return Err(err_msg.to_string());
        }
    }

    // Real agy CLI envelope: { "status": "SUCCESS", "command": { "name": "/usage", "data": { "groups": [...] } } }
    let data_root = val
        .get("command")
        .and_then(|c| c.get("data"))
        .unwrap_or(&val);

    let mut groups: Vec<QuotaGroup> = Vec::new();

    if let Some(arr) = data_root
        .get("groups")
        .or_else(|| data_root.get("quotaGroups"))
        .or_else(|| data_root.get("models"))
        .or_else(|| val.get("groups"))
        .and_then(|v| v.as_array())
    {
        for g in arr {
            let name = g
                .get("name")
                .or_else(|| g.get("label"))
                .or_else(|| g.get("group"))
                .and_then(|v| v.as_str())
                .unwrap_or("Model")
                .to_string();
            let description = g
                .get("description")
                .and_then(|v| v.as_str())
                .map(ToString::to_string);
            let mut buckets = Vec::new();
            if let Some(b_arr) = g.get("buckets").and_then(|v| v.as_array()) {
                for (idx, b) in b_arr.iter().enumerate() {
                    if b.get("disabled").and_then(|v| v.as_bool()) == Some(true) {
                        continue;
                    }
                    let frac = b
                        .get("remaining_fraction")
                        .or_else(|| b.get("remainingFraction"))
                        .and_then(|v| v.as_f64())
                        .unwrap_or_else(|| {
                            b.get("percentage")
                                .and_then(|v| v.as_f64())
                                .map(|p| p / 100.0)
                                .unwrap_or(1.0)
                        })
                        .clamp(0.0, 1.0);
                    let pct = b
                        .get("percentage")
                        .and_then(|v| v.as_i64())
                        .map(|p| p.clamp(0, 100) as i32)
                        .unwrap_or_else(|| (frac * 100.0).round() as i32);
                    let window = b
                        .get("window")
                        .or_else(|| b.get("period"))
                        .and_then(|v| v.as_str())
                        .unwrap_or(if idx == 0 { "weekly" } else { "5h" })
                        .to_string();
                    let reset_time = b
                        .get("reset_time")
                        .or_else(|| b.get("resetTime"))
                        .and_then(|v| v.as_str())
                        .map(ToString::to_string);
                    let display_name = b
                        .get("name")
                        .or_else(|| b.get("displayName"))
                        .and_then(|v| v.as_str())
                        .filter(|s| !s.trim().is_empty())
                        .map(ToString::to_string)
                        .unwrap_or_else(|| format!("{name} {window}"));
                    buckets.push(QuotaBucket {
                        id: b
                            .get("id")
                            .and_then(|v| v.as_str())
                            .map(ToString::to_string)
                            .unwrap_or_else(|| format!("{name}-{window}-{idx}")),
                        display_name,
                        window,
                        percentage: pct,
                        remaining_fraction: frac,
                        reset_time,
                        is_exhausted: frac <= 0.0001 || pct <= 0,
                    });
                }
            }
            if !buckets.is_empty() {
                groups.push(QuotaGroup {
                    name,
                    description,
                    buckets,
                });
            }
        }
    }

    let credits = data_root
        .get("creditsRemaining")
        .or_else(|| data_root.get("credits_remaining"))
        .or_else(|| data_root.get("remaining_credits"))
        .or_else(|| val.get("creditsRemaining"))
        .or_else(|| val.get("credits"))
        .and_then(|v| v.as_i64())
        .map(|c| c as i32);

    let tier = data_root
        .get("subscriptionTier")
        .or_else(|| data_root.get("subscription_tier"))
        .or_else(|| data_root.get("tier"))
        .or_else(|| val.get("subscriptionTier"))
        .and_then(|v| v.as_str())
        .map(ToString::to_string);

    let forbidden = val
        .get("isForbidden")
        .or_else(|| val.get("is_forbidden"))
        .and_then(|v| v.as_bool())
        .unwrap_or(false);

    Ok(QuotaSnapshot {
        groups,
        credits_remaining: credits,
        subscription_tier: tier,
        last_updated: chrono::Utc::now().timestamp(),
        is_forbidden: forbidden,
    })
}

pub fn recommend_best_account(
    accounts: &[AntigravityAccount],
    excluding_id: Option<&str>,
) -> Option<RecommendedAccountCandidate> {
    let mut best: Option<(RecommendedAccountCandidate, f64)> = None;

    for acc in accounts {
        if excluding_id == Some(acc.id.as_str()) || acc.disabled {
            continue;
        }
        let Some(quota) = acc.quota.as_ref() else {
            continue;
        };
        if quota.is_forbidden {
            continue;
        }
        let buckets: Vec<&QuotaBucket> = quota.groups.iter().flat_map(|g| g.buckets.iter()).collect();
        if buckets.is_empty() {
            continue;
        }

        let min_pct = buckets.iter().map(|b| b.percentage).min().unwrap_or(0);
        let avg_pct = (buckets.iter().map(|b| b.percentage).sum::<i32>() as f64
            / buckets.len() as f64)
            .round() as i32;
        if min_pct == 0 && avg_pct < 20 {
            continue;
        }

        let claude_pct = group_min(quota, "claude").unwrap_or(min_pct);
        let gemini_pct = group_min(quota, "gemini").unwrap_or(min_pct);

        let mut score = (min_pct as f64) * 2.4
            + (avg_pct as f64) * 1.2
            + (claude_pct as f64) * 0.8
            + (gemini_pct as f64) * 0.6;
        if let Some(tier) = acc.effective_tier() {
            let upper = tier.to_uppercase();
            if upper.contains("ULTRA") {
                score += 12.0;
            } else if upper.contains("PRO") {
                score += 6.0;
            }
        }
        if acc.proxy_config.mode == "mihomoNode" {
            score += 2.0;
        }

        let label = acc
            .notes
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| {
                acc.email
                    .split('@')
                    .next()
                    .unwrap_or(&acc.email)
                    .to_string()
            });

        let reason = if min_pct >= 95 {
            format!("全模型满血（Claude {claude_pct}% · Gemini {gemini_pct}%）")
        } else {
            format!("当前余量最高（Claude {claude_pct}% · Gemini {gemini_pct}%）")
        };

        let candidate = RecommendedAccountCandidate {
            account_id: acc.id.clone(),
            email: acc.email.clone(),
            label,
            min_percentage: min_pct,
            claude_percentage: claude_pct,
            gemini_percentage: gemini_pct,
            reason,
        };

        if best.as_ref().map(|(_, s)| score > *s).unwrap_or(true) {
            best = Some((candidate, score));
        }
    }

    best.map(|(c, _)| c)
}

fn group_min(snapshot: &QuotaSnapshot, keyword: &str) -> Option<i32> {
    snapshot
        .groups
        .iter()
        .filter(|g| g.name.to_lowercase().contains(keyword))
        .flat_map(|g| g.buckets.iter())
        .map(|b| b.percentage)
        .min()
}
