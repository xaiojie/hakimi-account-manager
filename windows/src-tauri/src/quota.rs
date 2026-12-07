use crate::credentials;
use crate::launcher;
use crate::models::{
    AntigravityAccount, QuotaBucket, QuotaGroup, QuotaSnapshot, RecommendedAccountCandidate,
    ResolvedProxy, TokenInfo,
};
use crate::oauth;
use std::fs;
use std::process::Command;

pub struct QuotaFetchOutcome {
    pub quota: QuotaSnapshot,
    pub renewed_token: Option<TokenInfo>,
}

/// Fetches account quota via isolated `agy usage --json` profile (or falls back to refreshing token only if `agy` is missing).
pub async fn fetch_quota(
    account: &AntigravityAccount,
    cli_path: &str,
    proxy: &ResolvedProxy,
) -> Result<QuotaFetchOutcome, String> {
    let mut working = account.clone();
    let mut renewed: Option<TokenInfo> = None;

    if working.token.is_expired_or_expiring_soon() {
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

    let payload_json = credentials::build_credential_payload_json(&working, true)?;
    let proxy_clone = proxy.clone();

    let output = tokio::task::spawn_blocking(move || -> Result<String, String> {
        let temp_root = std::env::temp_dir().join(format!("hakimi-quota-{}", uuid::Uuid::new_v4()));
        let profile_dir = temp_root.join(".gemini").join("antigravity-cli");
        fs::create_dir_all(&profile_dir).map_err(|e| format!("创建临时配额目录失败: {e}"))?;
        let token_path = profile_dir.join("antigravity-oauth-token");
        fs::write(&token_path, payload_json.as_bytes())
            .map_err(|e| format!("写入临时凭据失败: {e}"))?;

        let mut cmd = Command::new(&effective_cli);
        cmd.args(["usage", "--json"])
            .env("HOME", &temp_root)
            .env("USERPROFILE", &temp_root);

        for (k, v) in launcher::proxy_env_pairs(&proxy_clone) {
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

        let res = cmd.output();
        let _ = fs::remove_dir_all(&temp_root);

        let out = res.map_err(|e| format!("执行 agy usage 失败: {e}"))?;
        let stdout = String::from_utf8_lossy(&out.stdout).to_string();
        let stderr = String::from_utf8_lossy(&out.stderr).to_string();
        if !out.status.success() && stdout.trim().is_empty() {
            return Err(format!(
                "agy usage 返回异常: {}",
                stderr.trim().chars().take(240).collect::<String>()
            ));
        }
        Ok(stdout)
    })
    .await
    .map_err(|e| format!("配额任务异常: {e}"))??;

    let snapshot = parse_agy_usage_json(&output)?;
    Ok(QuotaFetchOutcome {
        quota: snapshot,
        renewed_token: renewed,
    })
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

    let mut groups: Vec<QuotaGroup> = Vec::new();

    if let Some(arr) = val
        .get("groups")
        .or_else(|| val.get("quotaGroups"))
        .or_else(|| val.get("models"))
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
            let mut buckets = Vec::new();
            if let Some(b_arr) = g.get("buckets").and_then(|v| v.as_array()) {
                for (idx, b) in b_arr.iter().enumerate() {
                    let frac = b
                        .get("remainingFraction")
                        .or_else(|| b.get("remaining_fraction"))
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
                        .get("resetTime")
                        .or_else(|| b.get("reset_time"))
                        .and_then(|v| v.as_str())
                        .map(ToString::to_string);
                    buckets.push(QuotaBucket {
                        id: b
                            .get("id")
                            .and_then(|v| v.as_str())
                            .map(ToString::to_string)
                            .unwrap_or_else(|| format!("{name}-{window}-{idx}")),
                        display_name: b
                            .get("displayName")
                            .and_then(|v| v.as_str())
                            .unwrap_or(&name)
                            .to_string(),
                        window,
                        percentage: pct,
                        remaining_fraction: frac,
                        reset_time,
                        is_exhausted: pct <= 0,
                    });
                }
            }
            if !buckets.is_empty() {
                groups.push(QuotaGroup {
                    name,
                    description: None,
                    buckets,
                });
            }
        }
    }

    let credits = val
        .get("creditsRemaining")
        .or_else(|| val.get("credits_remaining"))
        .or_else(|| val.get("credits"))
        .and_then(|v| v.as_i64())
        .map(|c| c as i32);

    let tier = val
        .get("subscriptionTier")
        .or_else(|| val.get("subscription_tier"))
        .or_else(|| val.get("tier"))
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
