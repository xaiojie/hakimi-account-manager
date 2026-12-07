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

pub fn scan_installed_plugins() -> Vec<InstalledPlugin> {
    let root = plugins_root_dir();
    let Ok(entries) = fs::read_dir(&root) else {
        return Vec::new();
    };

    let config_val: serde_json::Value = fs::read_to_string(plugins_config_file())
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_else(|| serde_json::json!({}));

    let disabled_set: std::collections::HashSet<String> = config_val
        .get("plugins")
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

        let manifest: serde_json::Value = ["plugin.json", "package.json"]
            .iter()
            .find_map(|fname| {
                fs::read_to_string(path.join(fname))
                    .ok()
                    .and_then(|s| serde_json::from_str(&s).ok())
            })
            .unwrap_or_else(|| serde_json::json!({}));

        let name = manifest
            .get("name")
            .and_then(|v| v.as_str())
            .unwrap_or(&dir_name)
            .to_string();
        let display_name = manifest
            .get("displayName")
            .or_else(|| manifest.get("title"))
            .and_then(|v| v.as_str())
            .unwrap_or(&name)
            .to_string();
        let version = manifest
            .get("version")
            .and_then(|v| v.as_str())
            .map(ToString::to_string);
        let description = manifest
            .get("description")
            .and_then(|v| v.as_str())
            .map(ToString::to_string);

        let sidecars_dir = path.join("sidecars");
        let sidecar_count = fs::read_dir(&sidecars_dir)
            .map(|rd| rd.flatten().filter(|e| e.path().is_dir()).count())
            .unwrap_or(0);

        let has_uninstaller = path.join("uninstall.mjs").is_file()
            || path.join("uninstall.js").is_file()
            || path.join("scripts").join("uninstall.mjs").is_file();

        list.push(InstalledPlugin {
            id: dir_name.clone(),
            name: name.clone(),
            display_name,
            version,
            description,
            directory_path: path.to_string_lossy().to_string(),
            enabled: !disabled_set.contains(&dir_name) && !disabled_set.contains(&name),
            sidecar_count,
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
    let plugins_obj = obj
        .entry("plugins")
        .or_insert_with(|| serde_json::json!({}));
    if !plugins_obj.is_object() {
        *plugins_obj = serde_json::json!({});
    }
    let disabled_val = plugins_obj
        .as_object_mut()
        .unwrap()
        .entry("disabled")
        .or_insert_with(|| serde_json::json!([]));

    let mut arr: Vec<String> = disabled_val
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|v| v.as_str().map(ToString::to_string))
                .collect()
        })
        .unwrap_or_default();

    if enabled {
        arr.retain(|x| x != plugin_id);
    } else if !arr.iter().any(|x| x == plugin_id) {
        arr.push(plugin_id.to_string());
    }

    *disabled_val = serde_json::Value::Array(arr.into_iter().map(serde_json::Value::String).collect());
    let text = serde_json::to_string_pretty(&root).map_err(|e| e.to_string())?;
    fs::write(&cfg_path, text.as_bytes()).map_err(|e| format!("写入 config.json 失败: {e}"))?;
    Ok(())
}

pub async fn install_plugin_from_github(
    repo_input: &str,
    proxy: &ResolvedProxy,
) -> Result<String, String> {
    let trimmed = repo_input.trim().trim_end_matches('/');
    let repo_url = if trimmed.starts_with("http://") || trimmed.starts_with("https://") {
        trimmed.to_string()
    } else if trimmed.contains('/') {
        format!("https://github.com/{trimmed}")
    } else {
        return Err("请输入 GitHub 仓库地址（如 WhiteBr1ck/agy-powertools）".to_string());
    };

    let slug = repo_url
        .rsplit('/')
        .next()
        .unwrap_or("plugin")
        .trim_end_matches(".git")
        .to_string();
    let proxy_clone = proxy.clone();

    tokio::task::spawn_blocking(move || -> Result<String, String> {
        let dest = plugins_root_dir().join(&slug);
        if let Some(parent) = dest.parent() {
            fs::create_dir_all(parent).map_err(|e| format!("创建插件目录失败: {e}"))?;
        }
        if dest.exists() {
            let _ = fs::remove_dir_all(&dest);
        }

        let mut git = Command::new("git");
        git.args(["clone", "--depth", "1", &repo_url, &dest.to_string_lossy()]);
        apply_proxy_env(&mut git, &proxy_clone);
        let out = git
            .output()
            .map_err(|e| format!("执行 git clone 失败（请确认本机已安装 Git）: {e}"))?;
        if !out.status.success() {
            let err = String::from_utf8_lossy(&out.stderr);
            return Err(format!("拉取插件仓库失败: {}", err.trim()));
        }

        // Run official installer if present
        for script in ["install.mjs", "scripts/install.mjs"] {
            let candidate = dest.join(script);
            if candidate.is_file() {
                let mut node = Command::new("node");
                node.arg(&candidate).current_dir(&dest);
                apply_proxy_env(&mut node, &proxy_clone);
                let _ = node.output();
                break;
            }
        }

        Ok(slug)
    })
    .await
    .map_err(|e| format!("插件安装任务异常: {e}"))?
}

pub fn uninstall_plugin(plugin_id: &str) -> Result<(), String> {
    let dir = plugins_root_dir().join(plugin_id);
    if dir.exists() {
        for script in ["uninstall.mjs", "uninstall.js", "scripts/uninstall.mjs"] {
            let candidate = dir.join(script);
            if candidate.is_file() {
                let mut node = Command::new("node");
                node.arg(&candidate).current_dir(&dir);
                #[cfg(target_os = "windows")]
                {
                    use std::os::windows::process::CommandExt;
                    node.creation_flags(0x08000000);
                }
                let _ = node.output();
                break;
            }
        }
        fs::remove_dir_all(&dir).map_err(|e| format!("删除插件目录失败: {e}"))?;
    }
    let _ = toggle_plugin_enabled(plugin_id, true);
    Ok(())
}

fn apply_proxy_env(cmd: &mut Command, proxy: &ResolvedProxy) {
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
        cmd.creation_flags(0x08000000);
    }
}

pub fn detect_node_version() -> Option<String> {
    let mut cmd = Command::new("node");
    cmd.arg("-v");
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x08000000);
    }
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

#[allow(dead_code)]
fn _is_safe_dir(p: &Path) -> bool {
    p.starts_with(plugins_root_dir())
}
