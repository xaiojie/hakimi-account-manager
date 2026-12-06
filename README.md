# Antigravity Lite

纯原生 macOS SwiftUI 打造的轻量级 **Antigravity** 账号管理器（仅支持 **Antigravity 桌面端** 与 **Antigravity CLI (`agy`)**，不含 IDE 及其他无关平台）。

## 核心特性

- **极速轻量**：零第三方依赖、纯原生 SwiftUI + CryptoKit + Network.framework，编译秒级完成，`.app` 体积约数 MB。
- **双客户端切换与启动**：
  - **Antigravity 桌面端**（`/Applications/Antigravity.app`）：支持「仅切号」与「切换并启动」，自动写入 macOS Keychain（无 `-A/-T` 弹窗）、`~/.gemini/jetski-standalone-oauth-token`，平滑重启 `agy --hub` 守护进程并按账号代理参数通过 `open -n -a --env` 启动。
  - **Antigravity CLI (`agy`)**：支持「仅切号」与「切换并启动」，可在终端、iTerm2、Ghostty、Warp 中打开并自动注入账号代理环境变量，也支持一键复制启动命令。
- **零重登一键导入**：只读解密导入 `~/.antigravity_cockpit` 中的现有 Antigravity 账号与令牌，不修改原 Cockpit Tools 数据。
- **OAuth 登录与原地重新授权**：内置本地回调服务，自动附带 `login_hint`（无缝配合 Finicky + Chrome 多个人资料自动分流），带严格邮箱防误覆盖校验与手动粘贴回调兜底。
- **配额查询**：通过隔离临时 `HOME` 调用 `agy usage --json` 与 `/credits`，展示各模型 5h/周配额进度条、重置倒计时与 AI 积分。
- **代理节点与批量统一分配**：支持全局代理、代理节点测速、单账号代理以及「全选 → 批量分配代理」一键统一指向同一节点。
- **菜单栏常驻**：点击顶部菜单栏图标即可查看配额并一键切号 / 启动。

## 构建与打包

```bash
# 如果默认 xcode-select 是 CommandLineTools，请指向完整 Xcode
export DEVELOPER_DIR=/Volumes/OS/Applications/Xcode.app/Contents/Developer

# 运行单元测试
swift test

# 打包为原生 macOS .app
chmod +x scripts/package_app.sh
./scripts/package_app.sh
```

打包产物位于 `dist/Antigravity Lite.app`。
