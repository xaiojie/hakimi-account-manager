<div align="center">
  <img src="docs/screenshots/app-icon.png" alt="哈基米账号管理助手" width="112" />
  <h1>哈基米账号管理助手</h1>
  <p><strong>纯原生 macOS SwiftUI 打造的 Antigravity 桌面端 & CLI (<code>agy</code>) 账号驾驶舱</strong></p>
  <p>
    <a href="https://github.com/xaiojie/hakimi-account-manager/releases"><img src="https://img.shields.io/github/v/release/xaiojie/hakimi-account-manager?style=flat&color=ff6f30" alt="GitHub release" /></a>
    <a href="https://github.com/xaiojie/hakimi-account-manager/releases"><img src="https://img.shields.io/github/downloads/xaiojie/hakimi-account-manager/total?style=flat&color=2dd4a7" alt="GitHub downloads" /></a>
    <a href="https://github.com/xaiojie/hakimi-account-manager/stargazers"><img src="https://img.shields.io/github/stars/xaiojie/hakimi-account-manager?style=flat&color=faa825" alt="GitHub stars" /></a>
    <img src="https://img.shields.io/badge/macOS-14.0%2B-161619?style=flat&logo=apple" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/SwiftUI-Native%20Zero%20Deps-9e7dfa?style=flat&logo=swift" alt="SwiftUI" />
  </p>
  <p>
    <a href="#功能概览">功能概览</a> ·
    <a href="#安装与使用">安装与使用</a> ·
    <a href="#从源码构建">从源码构建</a> ·
    <a href="#常见问题">常见问题</a> ·
    <a href="#致谢">致谢</a>
  </p>
</div>

> **哈基米账号管理助手**是一款专为 **macOS 14+** 打造的轻量级纯原生 SwiftUI 应用，聚焦 **Google Antigravity 桌面端**与官方 **Antigravity CLI（`agy`）**（不包含 Antigravity IDE 及其他冗余平台），集 **多账号一键切号启动、真实 Google 头像同步、内置 Mihomo 策略分组代理、RFC 6238 2FA 两步验证、Antigravity 插件管理与常驻菜单栏**于一体。零第三方依赖、安装包仅约 10 MB、自定义壁纸与透明度调节零拖动卡顿。

**核心能力**：一键切号与启动 · 真实 Google 头像缓存 · 多维配额环形遥测 · Cockpit Tools 只读导入 · 内置 Mihomo 代理与 `LocalProxyRouter` · 策略分组二级选节点与测速 · 本地 2FA（TOTP）与二维码识别 · Antigravity 插件一键安装/更新/卸载 · 顶部菜单栏极速切号 · 自定义壁纸与实时透明度调节

---

## 功能概览

### 1. 账号工作台（Antigravity 桌面端 & `agy` CLI）

一站式管理所有 Antigravity 账号，支持列表遥测视图与双列环形卡片视图自由切换：

- **双客户端无缝切号启动**：支持 **Antigravity Desktop**（`/Applications/Antigravity.app`）与 **Antigravity CLI（`agy`）**，可选择「仅切号」或「切换并启动」；桌面端自动写入 macOS Keychain 与独立凭据、平滑重建 `agy --hub` 守护进程，并通过独立脱离会话注入代理环境变量启动；CLI 支持在 Terminal / iTerm2 / Ghostty / Warp 中带代理一键拉起，也支持一键复制带代理启动命令。
- **真实 Google 头像自动同步**：优先提取 `id_token` JWT 头像，缺失时自动经由当前账号代理请求 Google `userinfo`（过期自动续期重试）并高清本地磁盘缓存，启动秒出图、滚动零网络开销。
- **多维配额环形遥测**：实时拉取 Gemini / Claude 5 小时及周配额、重置倒计时与 AI 积分，一眼锁定高余量账号。
- **零重登一键迁移 & 原地重授权**：支持从 `~/.antigravity_cockpit` 只读解密导入现有账号（绝不修改原 Cockpit Tools 数据）；内置本地 Google OAuth 回调服务，重授权自动附带 `login_hint` 与严格邮箱防误覆盖校验。
- **2FA 联动**：已绑定 2FA 的账号会在顶部聚焦卡片与账号行自动显示绿色盾牌按钮，点击直接复制当前 6 位动态码。

> ![账号工作台](docs/screenshots/accounts.png)

---

### 2. 代理中心（Mihomo 分组二级选择 & 稳定回环路由）

内置独立 **Mihomo 代理内核管理**与自研 **`LocalProxyRouter`**，彻底隔离系统代理，确保 Antigravity 主进程与 `language_server` 稳定走对应出口：

- **双协议稳定本地回环入口**：`LocalProxyRouter` 在单一确定性本地端口（如 `127.0.0.1:46253`）上同时支持 **HTTP CONNECT** 与 **SOCKS5**，采用独立轻量线程转发与持续管道排空，杜绝 64 KB 管道死锁或连接池耗尽；同时自动传递 `--remote-debugging-address=127.0.0.1 --remote-debugging-port=0`，兼容 Obsidian Prism 等 CDP 插件不丢失代理。
- **策略分组 → 成员节点二级管理**：自动过滤 `PASS-RULE` / `DIRECT` / `REJECT` 等控制项，完整解析 Clash/Mihomo 策略分组（`手动选择` / `自动测速` / `故障转移` / `负载均衡` / `链式代理`），支持分组标签快速切换、「默认 / 名称 / 延迟」三档排序、按组测速以及「分配代理」二级联动弹窗。
- **灵活导入与批量绑定**：支持一键从 Cockpit Tools 只读导入订阅、粘贴订阅链接 / Clash YAML / 多协议节点 URI（`vless` / `vmess` / `trojan` / `ss` / `hy2` / `socks5` / `http`）及手动添加节点，可批量将指定出口统一分配给多个账号或设为全局默认。

> ![代理中心](docs/screenshots/proxy-groups.png)

---

### 3. 2FA 两步验证中心（内置 RFC 6238 TOTP）

纯 Swift `CryptoKit` 原生实现的离线动态验证码管理器，无需额外安装第三方验证器：

- **全格式导入**：支持手动输入 Base32 密钥（实时预览验证码）、批量粘贴 `otpauth://totp/...`、**Google Authenticator 迁移协议（`otpauth-migration://offline?data=...`）**，以及调用 macOS 原生 `Vision` 框架**直接选择二维码截图识别导入**。
- **实时倒计时与一键复制**：每秒平滑刷新动态码与倒计时圆环，点击卡片即复制验证码到剪贴板，并支持随时导出标准 `otpauth://` 备份链接。
- **账号自动关联**：同邮箱导入自动绑定工作台账号，在账号卡片上即可一键复制 2FA 验证码。

> ![2FA 两步验证中心](docs/screenshots/two-factor.png)

---

### 4. Antigravity 插件管理

专为 Antigravity 2.0 生态设计的插件安装、开关与卸载中心，原生兼容 `~/.gemini/config/plugins/` 与 `config.json` 注册表：

- **精选社区插件一键装/更**：内置 [WhiteBr1ck/agy-powertools](https://github.com/WhiteBr1ck/agy-powertools) 与 [RMvdesi/obsidian-prism](https://github.com/RMvdesi/obsidian-prism)，拉取 GitHub 仓库与依赖时自动复用当前 Mihomo 代理隧道加速，并自动探测本机 Node 或 Antigravity 内置 `agy-node`。
- **支持任意 GitHub / 本地插件**：输入任意 `https://github.com/owner/repo`（或 `owner/repo` 简写）或导入本地目录，自动识别 `install.sh`、`tools/install-plugin.cjs` 或标准 `plugin.json` 插件包，顶部实时流式展示执行日志。
- **无损开关 & 彻底干净卸载**：随时在 `config.json` 中启用/禁用插件而不删文件；卸载时优先调用插件官方卸载脚本，自动 `launchctl bootout` 清理关联的 macOS LaunchAgent 守护进程与 Sidecar 注册项，可选同步清理插件缓存，且**绝不强杀正在运行的 Antigravity**。

> ![Antigravity 插件管理](docs/screenshots/plugins.png)

---

### 5. 常驻菜单栏 & 自定义透明壁纸

- **常驻菜单栏 & 自定义壁纸**：关闭主窗口后自动静默常驻菜单栏继续托管本地 Mihomo 代理；点击图标即可查看当前账号配额、实时代理端口连接数，一键启动 Antigravity / `agy` CLI 或快速切换账号。
- **内置默认壁纸与实时透明度调节**：开箱自带高清默认壁纸，也支持自定义图片或一键切换纯黑模式；通过右上角快捷透明度浮窗（或设置页）实时调节**壁纸不透明度（5%–100%）**与**卡片/顶栏不透明度（25%–100%）**，内置「通透 / 均衡 / 深邃」三档预设与低不透明度高对比深墨基底，零高斯模糊、窗口拖动丝滑流畅。
- **应用内一键在线更新**：启动后自动经由本地 Mihomo 代理检测 GitHub Releases 新版本并弹出更新选择窗口（支持「立即更新并重启 / 稍后提醒 / 跳过此版本」），内置实时进度下载、SHA-256 完整性校验、原子备份替换（失败自动回滚）与自动重启，数据零丢失；配合仓库内 `.github/workflows/release.yml`，推送 `v*` 标签即可全自动云端测试并发布新版本。

<div align="center">
  <img src="docs/screenshots/menubar.png" alt="菜单栏快捷弹窗" width="360" />
</div>

---

## 安装与使用

### 方式一：直接下载预编译安装包（推荐）

1. 前往 [GitHub Releases](https://github.com/xaiojie/hakimi-account-manager/releases) 下载最新版本的 macOS（Apple Silicon `arm64`）安装包：
   - `HakimiAccountManager-vX.Y.Z-macos-arm64.dmg`（打开后按窗口引导箭头，直接将左侧 **哈基米账号管理助手.app** 拖入右侧 `Applications` 文件夹即可安装）
   - 或 `HakimiAccountManager-vX.Y.Z-macos-arm64.zip`（解压后直接使用）
2. 可使用同版本附带的 `SHA256SUMS.txt` 校验文件完整性：
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. **系统要求**：macOS 14.0（Sonoma）及以上，Apple Silicon（M1/M2/M3/M4）。

> [!NOTE]
> 当前开源发布包使用本地 ad-hoc 签名（未经过 Apple Developer ID 公证）。首次从互联网下载打开时，如果 macOS 提示「无法验证开发者」或「应用已损坏」，可在终端执行以下任一操作后正常打开：
> ```bash
> xattr -cr "/Applications/哈基米账号管理助手.app"
> ```
> 或右键点击应用 → 选择「打开」→ 在弹窗中确认打开。

### 方式二：从源码构建

前置要求：macOS 14+ 与完整 Xcode（Swift 5.9+）。

```bash
git clone https://github.com/xaiojie/hakimi-account-manager.git
cd hakimi-account-manager

# 若系统默认 xcode-select 指向 CommandLineTools，请显式指定 Xcode
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer

# 运行全部 15 项单元测试
swift test

# 编译并打包为原生 macOS .app
chmod +x scripts/package_app.sh
./scripts/package_app.sh
```

打包产物位于 `dist/哈基米账号管理助手.app`。

---

## 安全与隐私说明

- **100% 本地存储**：所有账号凭据、头像缓存、2FA 密钥与代理订阅均仅存储在你的本机 `~/Library/Application Support/AntigravityLite/`，不上传任何第三方服务器。
- **不修改系统代理**：内置 Mihomo 隧道仅监听本机回环地址，仅向由本工具拉起的 Antigravity 与 `agy` 进程注入代理参数，不干扰系统其他软件网络。
- **只读迁移保护**：从 Cockpit Tools 导入账号与代理订阅时严格只读，绝不改动 `~/.antigravity_cockpit` 原有数据。
- **运行时诊断日志**：自动轮转写入 `~/Library/Logs/AntigravityLite/runtime.log`（上限 ~512 KB），日志中绝不打印 OAuth 令牌、2FA 密钥或代理密码。

---

## 常见问题

<details>
<summary><strong>关闭主窗口后，Antigravity 的代理会断开吗？</strong></summary>

不会。点击窗口左上角红色关闭按钮仅隐藏主界面，应用会继续静默常驻顶部菜单栏托管本地 Mihomo 隧道。只有主动按 `⌘Q` 或在菜单栏点击「退出」时，才会彻底关闭所有本地代理监听与 Mihomo 子进程。
</details>

<details>
<summary><strong>切号启动 Antigravity 后，如何确认代理已生效？</strong></summary>

主窗口顶部聚焦卡片与菜单栏弹窗均会显示当前本地回环入口（例如 `127.0.0.1:46253 · 18 连接`）。当指示圆点变为绿色且连接数持续增长，即代表 Antigravity 主进程与 `language_server` 已成功接入代理通道。
</details>

<details>
<summary><strong>为什么之前在 Cockpit Tools 中添加的账号和订阅能直接用？</strong></summary>

点击「账号工作台」顶栏的下载图标或「设置 → 从 Cockpit Tools 只读迁移」，即可一键解密导入已有账号；在「Mihomo 代理」页点击「导入 Cockpit」可同步现有订阅源与分组节点。
</details>

---

## 致谢

本项目在账号切号流程、Mihomo 代理架构与 Antigravity 插件生态兼容上参考并致谢以下优秀开源项目：

- [jlcodes99/cockpit-tools](https://github.com/jlcodes99/cockpit-tools) — Antigravity 凭据切换与 Mihomo 分组选节点交互参考
- [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo) — 高性能多协议代理内核（内核由用户按需下载或导入，本仓库源码不包含二进制）
- [WhiteBr1ck/agy-powertools](https://github.com/WhiteBr1ck/agy-powertools) — Antigravity 2.0 社区原生增强插件
- [RMvdesi/obsidian-prism](https://github.com/RMvdesi/obsidian-prism) — Antigravity 光学动效主题与遥测插件

---

## 免责声明

本项目仅供个人学习、研究与提升多账号日常开发效率使用。使用本项目请遵守相关服务条款及当地法律法规，项目作者不对使用过程中产生的任何直接或间接损失承担责任。
