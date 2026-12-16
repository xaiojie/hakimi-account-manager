use crate::credentials;
use crate::launcher;
use crate::models::{InstalledPlugin, ResolvedProxy};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

pub fn plugins_root_dir() -> PathBuf {
    credentials::gemini_dir().join("config").join("plugins")
}

pub fn plugins_config_file() -> PathBuf {
    credentials::gemini_dir().join("config").join("config.json")
}

fn known_repo_url(plugin_id: &str) -> Option<String> {
    match plugin_id.to_lowercase().as_str() {
        "agy-powertools" => Some("https://github.com/WhiteBr1ck/agy-powertools".to_string()),
        "obsidian-prism" => Some("https://github.com/RMvdesi/obsidian-prism".to_string()),
        _ => None,
    }
}

fn extract_repo_url(manifest: &serde_json::Value, pkg: &serde_json::Value, id: &str) -> Option<String> {
    for doc in [manifest, pkg] {
        if let Some(repo) = doc.get("repository") {
            let raw = if let Some(s) = repo.as_str() {
                Some(s.to_string())
            } else {
                repo.get("url").and_then(|v| v.as_str()).map(ToString::to_string)
            };
            if let Some(r) = raw {
                let cleaned = r
                    .trim()
                    .trim_start_matches("git+")
                    .trim_end_matches(".git")
                    .to_string();
                if cleaned.starts_with("http://") || cleaned.starts_with("https://") {
                    return Some(cleaned);
                }
            }
        }
        if let Some(home) = doc.get("homepage").and_then(|v| v.as_str()) {
            if home.starts_with("http://") || home.starts_with("https://") {
                return Some(home.to_string());
            }
        }
    }
    known_repo_url(id)
}

pub fn scan_installed_plugins() -> Vec<InstalledPlugin> {
    let root = plugins_root_dir();
    let Ok(entries) = fs::read_dir(&root) else {
        return Vec::new();
    };

    let config_val: serde_json::Value = fs::read_to_string(plugins_config_file())
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_else(|| serde_json::json!({}));

    let plugins_obj = config_val.get("plugins").and_then(|v| v.as_object());
    let sidecars_obj = config_val.get("sidecars").and_then(|v| v.as_object());

    // Legacy fallback if an older Windows build wrote plugins.disabled array
    let legacy_disabled: std::collections::HashSet<String> = plugins_obj
        .and_then(|p| p.get("disabled"))
        .and_then(|d| d.as_array())
        .map(|arr| {
            arr.iter()
                .filter_map(|v| v.as_str().map(ToString::to_string))
                .collect()
        })
        .unwrap_or_default();

    let mut list = Vec::new();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let dir_name = entry.file_name().to_string_lossy().to_string();
        if dir_name.starts_with('.') {
            continue;
        }

        let plugin_json: Option<serde_json::Value> = fs::read_to_string(path.join("plugin.json"))
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok());
        let package_json: Option<serde_json::Value> = fs::read_to_string(path.join("package.json"))
            .ok()
            .and_then(|s| serde_json::from_str(&s).ok());

        if plugin_json.is_none() && package_json.is_none() {
            continue;
        }

        let p_doc = plugin_json.unwrap_or_else(|| serde_json::json!({}));
        let pkg_doc = package_json.unwrap_or_else(|| serde_json::json!({}));

        let id = p_doc
            .get("name")
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .unwrap_or(&dir_name)
            .to_string();

        let display_name = p_doc
            .get("displayName")
            .or_else(|| p_doc.get("title"))
            .or_else(|| pkg_doc.get("displayName"))
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string)
            .unwrap_or_else(|| match id.as_str() {
                "agy-powertools" => "Agy Powertools".to_string(),
                "obsidian-prism" => "Obsidian Prism".to_string(),
                _ => id.clone(),
            });

        let version = p_doc
            .get("version")
            .or_else(|| pkg_doc.get("version"))
            .and_then(|v| v.as_str())
            .map(|s| s.trim().trim_start_matches('v').to_string())
            .filter(|s| !s.is_empty());

        let description = p_doc
            .get("description")
            .or_else(|| pkg_doc.get("description"))
            .and_then(|v| v.as_str())
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string);

        let repository_url = extract_repo_url(&p_doc, &pkg_doc, &id);

        // Antigravity 2.0 native schema: config.plugins[id].enabled (default true)
        let enabled_from_reg = plugins_obj
            .and_then(|p| p.get(&id).or_else(|| p.get(&dir_name)))
            .and_then(|entry| entry.get("enabled"))
            .and_then(|v| v.as_bool());
        let enabled = enabled_from_reg
            .unwrap_or_else(|| !legacy_disabled.contains(&id) && !legacy_disabled.contains(&dir_name));

        let mut sidecar_keys: Vec<String> = sidecars_obj
            .map(|m| {
                m.keys()
                    .filter(|k| k.starts_with(&format!("{id}/")) || k.starts_with(&format!("{dir_name}/")))
                    .cloned()
                    .collect()
            })
            .unwrap_or_default();
        sidecar_keys.sort();

        let dir_sidecar_count = fs::read_dir(path.join("sidecars"))
            .map(|rd| rd.flatten().filter(|e| e.path().is_dir()).count())
            .unwrap_or(0);
        let sidecar_count = sidecar_keys.len().max(dir_sidecar_count);

        let has_uninstaller = path.join("tools").join("install-plugin.cjs").is_file()
            || path.join("uninstall.mjs").is_file()
            || path.join("uninstall.js").is_file()
            || path.join("remove.js").is_file()
            || path.join("uninstall.ps1").is_file()
            || path.join("scripts").join("uninstall.mjs").is_file();

        list.push(InstalledPlugin {
            id: id.clone(),
            name: dir_name,
            display_name,
            version,
            description,
            directory_path: path.to_string_lossy().to_string(),
            enabled,
            repository_url,
            sidecar_count,
            sidecar_keys,
            has_uninstaller,
        });
    }

    list.sort_by(|a, b| a.display_name.to_lowercase().cmp(&b.display_name.to_lowercase()));
    list
}

pub fn toggle_plugin_enabled(plugin_id: &str, enabled: bool) -> Result<(), String> {
    let cfg_path = plugins_config_file();
    if let Some(parent) = cfg_path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("创建插件配置目录失败: {e}"))?;
    }
    let mut root: serde_json::Value = fs::read_to_string(&cfg_path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_else(|| serde_json::json!({}));

    if !root.is_object() {
        root = serde_json::json!({});
    }
    let obj = root.as_object_mut().unwrap();
    let plugins_val = obj
        .entry("plugins")
        .or_insert_with(|| serde_json::json!({}));
    if !plugins_val.is_object() {
        *plugins_val = serde_json::json!({});
    }
    let plugins_map = plugins_val.as_object_mut().unwrap();

    // Clean any legacy disabled entry if present
    if let Some(disabled_arr) = plugins_map.get_mut("disabled").and_then(|v| v.as_array_mut()) {
        disabled_arr.retain(|x| x.as_str() != Some(plugin_id));
    }

    let entry_val = plugins_map
        .entry(plugin_id.to_string())
        .or_insert_with(|| serde_json::json!({}));
    if !entry_val.is_object() {
        *entry_val = serde_json::json!({});
    }
    entry_val
        .as_object_mut()
        .unwrap()
        .insert("enabled".to_string(), serde_json::Value::Bool(enabled));

    let text = serde_json::to_string_pretty(&root).map_err(|e| e.to_string())?;
    fs::write(&cfg_path, text.as_bytes()).map_err(|e| format!("写入 config.json 失败: {e}"))?;
    Ok(())
}

pub fn normalize_github_repo(repo_input: &str) -> Result<String, String> {
    let trimmed = repo_input.trim().trim_end_matches('/');
    if trimmed.is_empty() {
        return Err("请输入 GitHub 仓库地址（如 WhiteBr1ck/agy-powertools）".to_string());
    }
    if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        Ok(trimmed.trim_end_matches(".git").to_string())
    } else if !trimmed.contains(' ') && trimmed.split('/').count() == 2 {
        Ok(format!("https://github.com/{}", trimmed.trim_end_matches(".git")))
    } else {
        Err("请输入有效的 GitHub 仓库地址或 owner/repo 简写".to_string())
    }
}

pub async fn install_plugin_from_github<F>(
    repo_input: &str,
    proxy: &ResolvedProxy,
    on_log: F,
) -> Result<String, String>
where
    F: Fn(String) + Send + Sync + 'static,
{
    let repo_url = normalize_github_repo(repo_input)?;
    let slug = repo_url
        .rsplit('/')
        .next()
        .unwrap_or("plugin")
        .trim_end_matches(".git")
        .to_string();
    let proxy_clone = proxy.clone();

    tokio::task::spawn_blocking(move || -> Result<String, String> {
        let temp_base = std::env::temp_dir().join(format!("hakimi-plugin-{}", uuid::Uuid::new_v4()));
        fs::create_dir_all(&temp_base).map_err(|e| format!("创建临时目录失败: {e}"))?;
        let clone_dir = temp_base.join(&slug);

        on_log(format!("==> 正在克隆仓库：{repo_url}"));
        if let ResolvedProxy::ProxyUrl(ref p) = proxy_clone {
            on_log(format!("==> 使用当前代理隧道加速：{p}"));
        }

        let mut git = Command::new("git");
        git.args(["clone", "--depth", "1", &repo_url, &clone_dir.to_string_lossy()]);
        apply_proxy_env(&mut git, &proxy_clone);
        let out = git
            .output()
            .map_err(|e| format!("执行 git clone 失败（请确认本机已安装 Git）: {e}"))?;
        emit_cmd_output(&out.stdout, &out.stderr, &on_log);
        if !out.status.success() {
            let _ = fs::remove_dir_all(&temp_base);
            let err = String::from_utf8_lossy(&out.stderr);
            return Err(format!("拉取插件仓库失败: {}", err.trim()));
        }

        let res = install_from_directory_sync(&clone_dir, &slug, &proxy_clone, &on_log);
        let _ = fs::remove_dir_all(&temp_base);
        res
    })
    .await
    .map_err(|e| format!("插件安装任务异常: {e}"))?
}

pub async fn install_plugin_from_local<F>(
    local_dir: &str,
    proxy: &ResolvedProxy,
    on_log: F,
) -> Result<String, String>
where
    F: Fn(String) + Send + Sync + 'static,
{
    let src_path = PathBuf::from(local_dir.trim());
    let proxy_clone = proxy.clone();
    tokio::task::spawn_blocking(move || -> Result<String, String> {
        if !src_path.is_dir() {
            return Err("所选本地插件目录不存在".to_string());
        }
        let fallback_slug = src_path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or("local-plugin")
            .to_string();
        install_from_directory_sync(&src_path, &fallback_slug, &proxy_clone, &on_log)
    })
    .await
    .map_err(|e| format!("本地插件安装任务异常: {e}"))?
}

fn install_from_directory_sync<F>(
    source_dir: &Path,
    fallback_slug: &str,
    proxy: &ResolvedProxy,
    on_log: &F,
) -> Result<String, String>
where
    F: Fn(String),
{
    let plugin_json_path = source_dir.join("plugin.json");
    let inferred_id = fs::read_to_string(&plugin_json_path)
        .ok()
        .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
        .and_then(|v| v.get("name").and_then(|n| n.as_str()).map(ToString::to_string))
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| fallback_slug.to_string());

    // Strategy 1: tools/install-plugin.cjs --install (Obsidian Prism & standard Node plugins)
    let cjs_installer = source_dir.join("tools").join("install-plugin.cjs");
    if cjs_installer.is_file() {
        on_log("==> 检测到 tools/install-plugin.cjs，正在执行官方 Node 安装脚本...".to_string());
        let mut node = Command::new("node");
        node.arg(&cjs_installer).arg("--install").current_dir(source_dir);
        apply_proxy_env(&mut node, proxy);
        let out = node
            .output()
            .map_err(|e| format!("执行 node install-plugin.cjs 失败（请确认已安装 Node.js）: {e}"))?;
        emit_cmd_output(&out.stdout, &out.stderr, on_log);
        if !out.status.success() {
            return Err("官方 install-plugin.cjs 安装脚本执行失败，请查看日志".to_string());
        }
        let _ = toggle_plugin_enabled(&inferred_id, true);
        on_log(format!("==> 插件「{inferred_id}」安装完成！"));
        return Ok(inferred_id);
    }

    // Strategy 2: install.ps1 (PowerShell Windows installer, e.g., agy-powertools)
    let ps_installer = source_dir.join("install.ps1");
    if ps_installer.is_file() {
        on_log("==> 检测到 install.ps1，正在执行 Windows PowerShell 安装脚本...".to_string());
        let mut ps = Command::new("powershell");
        ps.args([
            "-NoProfile",
            "-WindowStyle",
            "Hidden",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            &ps_installer.to_string_lossy(),
        ])
        .current_dir(source_dir);
        apply_proxy_env(&mut ps, proxy);
        let out = ps
            .output()
            .map_err(|e| format!("执行 install.ps1 失败: {e}"))?;
        emit_cmd_output(&out.stdout, &out.stderr, on_log);
        if out.status.success() {
            let _ = toggle_plugin_enabled(&inferred_id, true);
            on_log(format!("==> 插件「{inferred_id}」安装完成！"));
            return Ok(inferred_id);
        }
        on_log("ERROR: install.ps1 返回非零退出码，尝试回退到标准安装流程...".to_string());
    }

    // Strategy 3: install.mjs / scripts/install.mjs
    for script in ["install.mjs", "scripts/install.mjs"] {
        let candidate = source_dir.join(script);
        if candidate.is_file() {
            on_log(format!("==> 检测到 {script}，正在执行 Node 安装脚本..."));
            let mut node = Command::new("node");
            node.arg(&candidate).current_dir(source_dir);
            apply_proxy_env(&mut node, proxy);
            let out = node
                .output()
                .map_err(|e| format!("执行 {script} 失败: {e}"))?;
            emit_cmd_output(&out.stdout, &out.stderr, on_log);
            if out.status.success() {
                let _ = toggle_plugin_enabled(&inferred_id, true);
                on_log(format!("==> 插件「{inferred_id}」安装完成！"));
                return Ok(inferred_id);
            }
        }
    }

    // Strategy 4: Standard plugin.json / package.json folder copy into ~/.gemini/config/plugins/<id>
    if !plugin_json_path.is_file() && !source_dir.join("package.json").is_file() {
        return Err("目录中未找到 install.ps1、tools/install-plugin.cjs、plugin.json 或 package.json".to_string());
    }

    let dest = plugins_root_dir().join(&inferred_id);
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("创建插件目录失败: {e}"))?;
    }
    if dest.exists() {
        on_log(format!("==> 清理旧版本目录：{}", dest.display()));
        let _ = fs::remove_dir_all(&dest);
    }
    on_log(format!("==> 复制插件文件到 {}", dest.display()));
    copy_dir_recursive(source_dir, &dest)?;
    let _ = toggle_plugin_enabled(&inferred_id, true);
    on_log(format!("==> 插件「{inferred_id}」安装并注册成功！"));
    Ok(inferred_id)
}

fn copy_dir_recursive(src: &Path, dst: &Path) -> Result<(), String> {
    fs::create_dir_all(dst).map_err(|e| format!("创建目录失败: {e}"))?;
    for entry in fs::read_dir(src).map_err(|e| format!("读取目录失败: {e}"))?.flatten() {
        let name = entry.file_name();
        if name == ".git" {
            continue;
        }
        let from = entry.path();
        let to = dst.join(name);
        if from.is_dir() {
            copy_dir_recursive(&from, &to)?;
        } else {
            fs::copy(&from, &to).map_err(|e| format!("复制文件失败: {e}"))?;
        }
    }
    Ok(())
}

pub fn uninstall_plugin<F>(plugin_id: &str, purge_data: bool, on_log: F) -> Result<(), String>
where
    F: Fn(String),
{
    let installed = scan_installed_plugins();
    let target = installed
        .iter()
        .find(|p| p.id == plugin_id || p.name == plugin_id);
    let dir = target
        .map(|p| PathBuf::from(&p.directory_path))
        .unwrap_or_else(|| plugins_root_dir().join(plugin_id));
    let dir_name = dir
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or(plugin_id)
        .to_string();

    on_log(format!("==> 开始卸载插件：{plugin_id}"));

    if dir.exists() {
        // Run official uninstaller if present
        let cjs = dir.join("tools").join("install-plugin.cjs");
        if cjs.is_file() {
            on_log("==> 执行官方 tools/install-plugin.cjs --uninstall...".to_string());
            let mut node = Command::new("node");
            node.arg(&cjs).arg("--uninstall").current_dir(&dir);
            apply_no_window(&mut node);
            if let Ok(out) = node.output() {
                emit_cmd_output(&out.stdout, &out.stderr, &on_log);
            }
        } else {
            for script in ["uninstall.mjs", "uninstall.js", "remove.js", "scripts/uninstall.mjs"] {
                let candidate = dir.join(script);
                if candidate.is_file() {
                    on_log(format!("==> 执行卸载脚本：{script}"));
                    let mut node = Command::new("node");
                    node.arg(&candidate).current_dir(&dir);
                    apply_no_window(&mut node);
                    if let Ok(out) = node.output() {
                        emit_cmd_output(&out.stdout, &out.stderr, &on_log);
                    }
                    break;
                }
            }
        }

        if dir.exists() {
            on_log(format!("==> 删除插件目录：{}", dir.display()));
            fs::remove_dir_all(&dir).map_err(|e| format!("删除插件目录失败: {e}"))?;
        }
    }

    // Remove plugin & sidecars entries from config.json
    let cfg_path = plugins_config_file();
    if let Ok(text) = fs::read_to_string(&cfg_path) {
        if let Ok(mut root) = serde_json::from_str::<serde_json::Value>(&text) {
            if let Some(plugins_map) = root.get_mut("plugins").and_then(|v| v.as_object_mut()) {
                plugins_map.remove(plugin_id);
                plugins_map.remove(&dir_name);
                if let Some(disabled_arr) = plugins_map.get_mut("disabled").and_then(|v| v.as_array_mut()) {
                    disabled_arr.retain(|x| x.as_str() != Some(plugin_id) && x.as_str() != Some(&dir_name));
                }
            }
            if let Some(sidecars_map) = root.get_mut("sidecars").and_then(|v| v.as_object_mut()) {
                let p1 = format!("{plugin_id}/");
                let p2 = format!("{dir_name}/");
                sidecars_map.retain(|k, _| !k.starts_with(&p1) && !k.starts_with(&p2));
            }
            if let Ok(pretty) = serde_json::to_string_pretty(&root) {
                let _ = fs::write(&cfg_path, pretty.as_bytes());
                on_log("==> 已清理 ~/.gemini/config/config.json 中的插件与 Sidecar 注册项".to_string());
            }
        }
    }

    if purge_data {
        if let Some(data_dir) = dirs::data_dir().or_else(dirs::config_dir) {
            let cache_dir = data_dir.join(plugin_id);
            if cache_dir.is_dir() {
                let _ = fs::remove_dir_all(&cache_dir);
                on_log(format!("==> 已清理插件缓存目录：{}", cache_dir.display()));
            }
        }
    }

    on_log(format!("==> 插件「{plugin_id}」卸载完成，重启 Antigravity 生效。"));
    Ok(())
}

fn emit_cmd_output<F>(stdout: &[u8], stderr: &[u8], on_log: &F)
where
    F: Fn(String),
{
    for line in String::from_utf8_lossy(stdout).lines() {
        let t = line.trim();
        if !t.is_empty() {
            on_log(t.to_string());
        }
    }
    for line in String::from_utf8_lossy(stderr).lines() {
        let t = line.trim();
        if !t.is_empty() {
            on_log(t.to_string());
        }
    }
}

fn apply_no_window(cmd: &mut Command) {
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x08000000);
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = cmd;
    }
}

fn apply_proxy_env(cmd: &mut Command, proxy: &ResolvedProxy) {
    for (k, v) in launcher::proxy_env_pairs(proxy) {
        if v.is_empty() {
            cmd.env_remove(k);
        } else {
            cmd.env(k, v);
        }
    }
    apply_no_window(cmd);
}

pub fn detect_node_version() -> Option<String> {
    let mut cmd = Command::new("node");
    cmd.arg("-v");
    apply_no_window(&mut cmd);
    let out = cmd.output().ok()?;
    if out.status.success() {
        let v = String::from_utf8_lossy(&out.stdout).trim().to_string();
        if !v.is_empty() {
            return Some(v);
        }
    }
    None
}

pub fn open_plugins_folder() -> Result<(), String> {
    let dir = plugins_root_dir();
    let _ = fs::create_dir_all(&dir);
    crate::store::open_external_url(&dir.to_string_lossy())
}
