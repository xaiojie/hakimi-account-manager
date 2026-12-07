import Foundation

// MARK: - Plugin Models

public struct InstalledAntigravityPlugin: Equatable, Identifiable, Hashable, Sendable {
    public var id: String // directory name / plugin.json name
    public var displayName: String
    public var version: String
    public var description: String
    public var installPath: String
    public var isEnabled: Bool
    public var repositoryURL: String?
    public var hasInstallScript: Bool
    public var hasUninstallScript: Bool
    public var sidecarKeys: [String]
    public var launchAgentPaths: [String]
    public var purgeDataFiles: [String]

    public init(
        id: String,
        displayName: String,
        version: String,
        description: String,
        installPath: String,
        isEnabled: Bool,
        repositoryURL: String? = nil,
        hasInstallScript: Bool = false,
        hasUninstallScript: Bool = false,
        sidecarKeys: [String] = [],
        launchAgentPaths: [String] = [],
        purgeDataFiles: [String] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.version = version
        self.description = description
        self.installPath = installPath
        self.isEnabled = isEnabled
        self.repositoryURL = repositoryURL
        self.hasInstallScript = hasInstallScript
        self.hasUninstallScript = hasUninstallScript
        self.sidecarKeys = sidecarKeys
        self.launchAgentPaths = launchAgentPaths
        self.purgeDataFiles = purgeDataFiles
    }
}

public struct CuratedPluginItem: Equatable, Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let subtitle: String
    public let description: String
    public let author: String
    public let repositoryURL: String
    public let tags: [String]
    public let accentHex: String

    public init(
        id: String,
        displayName: String,
        subtitle: String,
        description: String,
        author: String,
        repositoryURL: String,
        tags: [String],
        accentHex: String
    ) {
        self.id = id
        self.displayName = displayName
        self.subtitle = subtitle
        self.description = description
        self.author = author
        self.repositoryURL = repositoryURL
        self.tags = tags
        self.accentHex = accentHex
    }
}

public enum PluginInstallStrategy: Equatable, Sendable {
    case shellInstallScript(String)       // e.g. install.sh (agy-powertools)
    case nodeInstallPluginScript(String)  // e.g. tools/install-plugin.cjs --install (obsidian-prism)
    case directPluginCopy(pluginId: String) // standard plugin.json folder copy
}

public enum AntigravityPluginError: LocalizedError {
    case invalidRepositoryURL(String)
    case gitNotFound
    case nodeRuntimeNotFound
    case cloneFailed(String)
    case installFailed(String)
    case uninstallFailed(String)
    case invalidPluginDirectory(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRepositoryURL(let raw):
            return "无效的 GitHub 仓库地址：\(raw)"
        case .gitNotFound:
            return "未检测到 git 命令，请先安装 Xcode Command Line Tools"
        case .nodeRuntimeNotFound:
            return "未检测到可用的 Node.js 运行时（请先启动一次 Antigravity 或安装 Node.js 22+）"
        case .cloneFailed(let msg):
            return "拉取 GitHub 插件仓库失败：\(msg)"
        case .installFailed(let msg):
            return "执行插件安装脚本失败：\(msg)"
        case .uninstallFailed(let msg):
            return "卸载插件失败：\(msg)"
        case .invalidPluginDirectory(let msg):
            return "无效的插件目录：\(msg)"
        }
    }
}

// MARK: - Antigravity Plugin Manager Service

public enum AntigravityPluginService {
    public static var geminiConfigDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/config", isDirectory: true)
    }

    public static var pluginsDirectory: URL {
        geminiConfigDir.appendingPathComponent("plugins", isDirectory: true)
    }

    public static var configJSONURL: URL {
        geminiConfigDir.appendingPathComponent("config.json", isDirectory: false)
    }

    public static var launchAgentsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
    }

    /// Built-in curated Antigravity community plugins
    public static let curatedCatalog: [CuratedPluginItem] = [
        CuratedPluginItem(
            id: "agy-powertools",
            displayName: "Agy Powertools",
            subtitle: "原生 UI 增强 · 会话分支 · 用量遥测",
            description: "为 Antigravity 2.0 提供中文汉化、Codex 紧凑阶段布局、会话从任意轮次分支、上下文窗口/缓存命中率监控与本地用量统计面板。",
            author: "WhiteBr1ck",
            repositoryURL: "https://github.com/WhiteBr1ck/agy-powertools",
            tags: ["效率增强", "会话分支", "用量统计"],
            accentHex: "#FF6F30"
        ),
        CuratedPluginItem(
            id: "obsidian-prism",
            displayName: "Obsidian Prism (黑曜棱镜)",
            subtitle: "光学 UI 动效 · 512K 遥测瓶 · 思考翻译",
            description: "为 Antigravity 打造四层弹簧动效体系、日间晶体/暗黑主题、512K 上下文遥测瓶、思考过程双语翻译与推理强度滑块。",
            author: "RMvdesi",
            repositoryURL: "https://github.com/RMvdesi/obsidian-prism",
            tags: ["视觉主题", "弹簧动效", "思考翻译"],
            accentHex: "#9E7DFA"
        )
    ]

    // MARK: - GitHub URL Normalization

    public static func normalizeGitHubRepoURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Short shorthand: owner/repo
        if !trimmed.contains("://") && !trimmed.contains(" ") {
            let parts = trimmed.split(separator: "/").map(String.init)
            if parts.count == 2 && !parts[0].isEmpty && !parts[1].isEmpty {
                let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
                return "https://github.com/\(parts[0])/\(repo)"
            }
        }

        var candidate = trimmed
        if candidate.hasPrefix("git+") {
            candidate = String(candidate.dropFirst(4))
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        if candidate.hasSuffix(".git") {
            candidate = String(candidate.dropLast(4))
        }
        if candidate.hasSuffix("/") {
            candidate = String(candidate.dropLast())
        }
        return candidate
    }

    // MARK: - Node.js & Git Runtime Detection

    public static func detectNodeRuntimePath() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "\(home)/Library/Application Support/Antigravity/bin/agy-node",
            "\(home)/.volta/bin/node",
            "\(home)/.asdf/shims/node",
            "/usr/bin/node"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        if let which = runSimpleCommand("/usr/bin/which", args: ["node"]),
           !which.isEmpty,
           fm.isExecutableFile(atPath: which) {
            return which
        }
        return nil
    }

    public static func detectNodeVersion() -> String? {
        guard let node = detectNodeRuntimePath() else { return nil }
        return runSimpleCommand(node, args: ["-v"])
    }

    public static func detectGitPath() -> String? {
        let fm = FileManager.default
        for p in ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"] where fm.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    // MARK: - Scan Installed Plugins

    public static func scanInstalledPlugins(
        pluginsDir: URL = pluginsDirectory,
        configURL: URL = configJSONURL,
        launchAgentsDir: URL = launchAgentsDirectory
    ) -> [InstalledAntigravityPlugin] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: pluginsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let configObj = loadConfigDictionary(at: configURL)
        let pluginsReg = configObj["plugins"] as? [String: [String: Any]] ?? [:]
        let sidecarsReg = configObj["sidecars"] as? [String: Any] ?? [:]

        // Pre-scan LaunchAgents so we can show which plugins have background watchers
        let agentFiles = (try? fm.contentsOfDirectory(at: launchAgentsDir, includingPropertiesForKeys: nil)) ?? []
        let agentContents: [(path: String, text: String)] = agentFiles
            .filter { $0.pathExtension.lowercased() == "plist" }
            .compactMap { url in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
                return (url.path, text)
            }

        var results: [InstalledAntigravityPlugin] = []

        for dir in entries {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else { continue }

            let dirName = dir.lastPathComponent
            let pluginJSON = readJSONDictionary(at: dir.appendingPathComponent("plugin.json"))
            let packageJSON = readJSONDictionary(at: dir.appendingPathComponent("package.json"))
            let installManifest = readJSONDictionary(at: dir.appendingPathComponent("install-manifest.json"))

            // Skip unrelated folders that have neither plugin.json nor package.json
            if pluginJSON == nil && packageJSON == nil { continue }

            let id = (pluginJSON?["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty ?? dirName
            let displayName = (pluginJSON?["displayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmpty ?? curatedCatalog.first(where: { $0.id == id })?.displayName ?? id
            let version = (pluginJSON?["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? (packageJSON?["version"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? "未知"
            let description = (pluginJSON?["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? (packageJSON?["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? curatedCatalog.first(where: { $0.id == id })?.description
                ?? "Antigravity 本地插件"

            let repoURL = extractRepositoryURL(packageJSON: packageJSON, pluginId: id)
            let isEnabled = (pluginsReg[id]?["enabled"] as? Bool) ?? (pluginsReg[dirName]?["enabled"] as? Bool) ?? true

            let sidecars = sidecarsReg.keys.filter { $0.hasPrefix("\(id)/") || $0.hasPrefix("\(dirName)/") }.sorted()
            let matchingAgents = agentContents
                .filter { $0.text.contains(dir.path) || $0.text.contains("/\(id)") || $0.path.lowercased().contains(id.lowercased()) }
                .map(\.path)
            let purgeFiles = (installManifest?["purgeDataFiles"] as? [String]) ?? []

            let hasInstall = fm.fileExists(atPath: dir.appendingPathComponent("install.sh").path)
                || fm.fileExists(atPath: dir.appendingPathComponent("tools/install-plugin.cjs").path)
            let hasUninstall = fm.fileExists(atPath: dir.appendingPathComponent("uninstall.sh").path)
                || fm.fileExists(atPath: dir.appendingPathComponent("tools/install-plugin.cjs").path)
                || fm.fileExists(atPath: dir.appendingPathComponent("remove.js").path)

            results.append(InstalledAntigravityPlugin(
                id: id,
                displayName: displayName,
                version: version,
                description: description,
                installPath: dir.path,
                isEnabled: isEnabled,
                repositoryURL: repoURL,
                hasInstallScript: hasInstall,
                hasUninstallScript: hasUninstall,
                sidecarKeys: sidecars,
                launchAgentPaths: matchingAgents,
                purgeDataFiles: purgeFiles
            ))
        }

        results.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        return results
    }

    // MARK: - Enable / Disable Toggle (Non-Destructive)

    public static func setPluginEnabled(
        pluginId: String,
        enabled: Bool,
        configURL: URL = configJSONURL
    ) throws {
        var config = loadConfigDictionary(at: configURL)
        var plugins = config["plugins"] as? [String: Any] ?? [:]
        var entry = plugins[pluginId] as? [String: Any] ?? [:]
        entry["enabled"] = enabled
        plugins[pluginId] = entry
        config["plugins"] = plugins
        try saveConfigDictionary(config, to: configURL)
    }

    // MARK: - Detect Installation Strategy

    public static func detectInstallStrategy(in repoDir: URL) -> PluginInstallStrategy? {
        let fm = FileManager.default
        let installSh = repoDir.appendingPathComponent("install.sh")
        if fm.fileExists(atPath: installSh.path) {
            return .shellInstallScript(installSh.path)
        }
        let installPluginCjs = repoDir.appendingPathComponent("tools/install-plugin.cjs")
        if fm.fileExists(atPath: installPluginCjs.path) {
            return .nodeInstallPluginScript(installPluginCjs.path)
        }
        let pluginJSON = repoDir.appendingPathComponent("plugin.json")
        if let meta = readJSONDictionary(at: pluginJSON) {
            let id = (meta["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                ?? repoDir.lastPathComponent
            return .directPluginCopy(pluginId: id)
        }
        return nil
    }

    // MARK: - Install / Update from GitHub Repository

    public static func installFromGitHub(
        repoInput: String,
        proxy: ResolvedProxy,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard let normalizedURL = normalizeGitHubRepoURL(repoInput) else {
            throw AntigravityPluginError.invalidRepositoryURL(repoInput)
        }
        guard let gitPath = detectGitPath() else {
            throw AntigravityPluginError.gitNotFound
        }

        let tempBase = FileManager.default.temporaryDirectory
            .appendingPathComponent("hakimi-plugin-install-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempBase, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempBase) }

        let repoName = URL(string: normalizedURL)?.lastPathComponent ?? "plugin-repo"
        let cloneDir = tempBase.appendingPathComponent(repoName, isDirectory: true)

        onLog?("==> 正在克隆仓库：\(normalizedURL)")
        if case .proxyURL(let p) = proxy {
            onLog?("==> 已通过本地 Mihomo 代理加速：\(ProxyResolver.redactedDisplay(p))")
        }

        let cloneResult = try await runStreamingProcess(
            executable: gitPath,
            arguments: ["clone", "--depth", "1", "\(normalizedURL).git", cloneDir.path],
            workingDirectory: tempBase,
            proxy: proxy,
            onLog: onLog
        )
        guard cloneResult.exitCode == 0 else {
            throw AntigravityPluginError.cloneFailed(cloneResult.tailSummary)
        }

        return try await installFromLocalDirectory(
            cloneDir,
            sourceRepoURL: normalizedURL,
            proxy: proxy,
            onLog: onLog
        )
    }

    // MARK: - Install from Local Directory

    public static func installFromLocalDirectory(
        _ sourceDir: URL,
        sourceRepoURL: String? = nil,
        proxy: ResolvedProxy = .followSystem,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard let strategy = detectInstallStrategy(in: sourceDir) else {
            throw AntigravityPluginError.invalidPluginDirectory("目录中未找到 install.sh、tools/install-plugin.cjs 或 plugin.json")
        }

        let pluginMeta = readJSONDictionary(at: sourceDir.appendingPathComponent("plugin.json"))
        let packageMeta = readJSONDictionary(at: sourceDir.appendingPathComponent("package.json"))
        let inferredName = (pluginMeta?["displayName"] as? String)?.nonEmpty
            ?? (pluginMeta?["name"] as? String)?.nonEmpty
            ?? (packageMeta?["name"] as? String)?.nonEmpty
            ?? sourceDir.lastPathComponent

        switch strategy {
        case .shellInstallScript(let scriptPath):
            onLog?("==> 检测到官方安装脚本：install.sh")
            let res = try await runStreamingProcess(
                executable: "/bin/sh",
                arguments: [scriptPath],
                workingDirectory: sourceDir,
                proxy: proxy,
                onLog: onLog
            )
            guard res.exitCode == 0 else {
                throw AntigravityPluginError.installFailed(res.tailSummary)
            }
            onLog?("==> 安装完成：\(inferredName)")
            return inferredName

        case .nodeInstallPluginScript(let scriptPath):
            guard let nodePath = detectNodeRuntimePath() else {
                throw AntigravityPluginError.nodeRuntimeNotFound
            }
            // Install production npm dependencies if package.json declares any
            if let deps = packageMeta?["dependencies"] as? [String: Any],
               !deps.isEmpty,
               !FileManager.default.fileExists(atPath: sourceDir.appendingPathComponent("node_modules").path) {
                if let npmPath = detectNpmPath(nearNode: nodePath) {
                    onLog?("==> 正在安装插件依赖 (npm install --omit=dev)...")
                    let npmRes = try await runStreamingProcess(
                        executable: npmPath,
                        arguments: ["install", "--omit=dev", "--no-audit", "--no-fund"],
                        workingDirectory: sourceDir,
                        proxy: proxy,
                        onLog: onLog
                    )
                    if npmRes.exitCode != 0 {
                        onLog?("WARN: npm install 返回 \(npmRes.exitCode)，继续尝试执行插件安装脚本...")
                    }
                }
            }
            onLog?("==> 检测到 Node 安装脚本：tools/install-plugin.cjs --install")
            let res = try await runStreamingProcess(
                executable: nodePath,
                arguments: [scriptPath, "--install"],
                workingDirectory: sourceDir,
                proxy: proxy,
                onLog: onLog
            )
            guard res.exitCode == 0 else {
                throw AntigravityPluginError.installFailed(res.tailSummary)
            }
            onLog?("==> 安装完成：\(inferredName)")
            return inferredName

        case .directPluginCopy(let pluginId):
            onLog?("==> 标准 Antigravity 插件包，正在复制到 ~/.gemini/config/plugins/\(pluginId)...")
            let fm = FileManager.default
            try fm.createDirectory(at: pluginsDirectory, withIntermediateDirectories: true)
            let dest = pluginsDirectory.appendingPathComponent(pluginId, isDirectory: true)
            if fm.fileExists(atPath: dest.path) {
                try fm.removeItem(at: dest)
            }
            try fm.copyItem(at: sourceDir, to: dest)
            let gitDir = dest.appendingPathComponent(".git")
            if fm.fileExists(atPath: gitDir.path) {
                try? fm.removeItem(at: gitDir)
            }
            try setPluginEnabled(pluginId: pluginId, enabled: true)
            onLog?("==> 已注册并启用插件：\(inferredName)")
            return inferredName
        }
    }

    // MARK: - Clean Uninstall Plugin

    public static func uninstallPlugin(
        _ plugin: InstalledAntigravityPlugin,
        purgeData: Bool = false,
        onLog: (@Sendable (String) -> Void)? = nil
    ) async throws {
        let fm = FileManager.default
        let pluginDir = URL(fileURLWithPath: plugin.installPath, isDirectory: true)
        onLog?("==> 开始卸载插件：\(plugin.displayName) (\(plugin.id))")

        // 1. Run official uninstaller script if bundled inside plugin directory
        let uninstallSh = pluginDir.appendingPathComponent("uninstall.sh")
        let installPluginCjs = pluginDir.appendingPathComponent("tools/install-plugin.cjs")
        let removeJs = pluginDir.appendingPathComponent("remove.js")

        if fm.fileExists(atPath: uninstallSh.path) {
            onLog?("==> 执行官方卸载脚本：uninstall.sh")
            let res = try await runStreamingProcess(
                executable: "/bin/sh",
                arguments: [uninstallSh.path],
                workingDirectory: pluginDir,
                proxy: .followSystem,
                onLog: onLog
            )
            if res.exitCode != 0 {
                onLog?("WARN: uninstall.sh 退出码 \(res.exitCode)，继续执行本地清理...")
            }
        } else if fm.fileExists(atPath: installPluginCjs.path), let node = detectNodeRuntimePath() {
            onLog?("==> 执行官方卸载脚本：tools/install-plugin.cjs --uninstall")
            let res = try await runStreamingProcess(
                executable: node,
                arguments: [installPluginCjs.path, "--uninstall"],
                workingDirectory: pluginDir,
                proxy: .followSystem,
                onLog: onLog
            )
            if res.exitCode != 0 {
                onLog?("WARN: install-plugin.cjs --uninstall 退出码 \(res.exitCode)，继续执行本地清理...")
            }
        } else if fm.fileExists(atPath: removeJs.path), let node = detectNodeRuntimePath() {
            onLog?("==> 执行官方移除脚本：remove.js")
            let res = try await runStreamingProcess(
                executable: node,
                arguments: [removeJs.path],
                workingDirectory: pluginDir,
                proxy: .followSystem,
                onLog: onLog
            )
            if res.exitCode != 0 {
                onLog?("WARN: remove.js 退出码 \(res.exitCode)，继续执行本地清理...")
            }
        }

        // 2. Unload & remove any LaunchAgents associated with this plugin
        let uid = getuid()
        for plistPath in plugin.launchAgentPaths {
            if fm.fileExists(atPath: plistPath) {
                onLog?("==> 停止并移除后台守护 LaunchAgent：\(URL(fileURLWithPath: plistPath).lastPathComponent)")
                _ = try? await runStreamingProcess(
                    executable: "/bin/launchctl",
                    arguments: ["bootout", "gui/\(uid)", plistPath],
                    workingDirectory: launchAgentsDirectory,
                    proxy: .followSystem,
                    onLog: nil
                )
                try? fm.removeItem(atPath: plistPath)
            }
        }

        // 3. Remove remaining plugin folder cleanly
        if fm.fileExists(atPath: pluginDir.path) {
            onLog?("==> 清理插件目录：\(pluginDir.path)")
            try fm.removeItem(at: pluginDir)
        }

        // 4. Clean plugin & sidecars entries from ~/.gemini/config/config.json (preserving all other keys!)
        var config = loadConfigDictionary(at: configJSONURL)
        if var plugins = config["plugins"] as? [String: Any] {
            plugins.removeValue(forKey: plugin.id)
            plugins.removeValue(forKey: pluginDir.lastPathComponent)
            config["plugins"] = plugins
        }
        if var sidecars = config["sidecars"] as? [String: Any] {
            for key in Array(sidecars.keys) where key.hasPrefix("\(plugin.id)/") || key.hasPrefix("\(pluginDir.lastPathComponent)/") {
                sidecars.removeValue(forKey: key)
            }
            config["sidecars"] = sidecars
        }
        try saveConfigDictionary(config, to: configJSONURL)
        onLog?("==> 已更新 ~/.gemini/config/config.json 注册表")

        // 5. Optional purge of auxiliary cache/data files
        if purgeData {
            for file in plugin.purgeDataFiles {
                let target = geminiConfigDir.appendingPathComponent(file)
                if fm.fileExists(atPath: target.path) {
                    try? fm.removeItem(at: target)
                    onLog?("==> 已清理缓存文件：\(file)")
                }
            }
            let appSupportDir = fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/\(plugin.id)", isDirectory: true)
            if fm.fileExists(atPath: appSupportDir.path) {
                try? fm.removeItem(at: appSupportDir)
                onLog?("==> 已清理支持目录：\(appSupportDir.path)")
            }
        }

        onLog?("==> 卸载完成！重启 Antigravity 后将完全恢复默认界面。")
    }

    // MARK: - Private Helpers

    private static func extractRepositoryURL(packageJSON: [String: Any]?, pluginId: String) -> String? {
        if let repoStr = packageJSON?["repository"] as? String,
           let norm = normalizeGitHubRepoURL(repoStr) {
            return norm
        }
        if let repoObj = packageJSON?["repository"] as? [String: Any],
           let urlStr = repoObj["url"] as? String,
           let norm = normalizeGitHubRepoURL(urlStr) {
            return norm
        }
        return curatedCatalog.first(where: { $0.id == pluginId })?.repositoryURL
    }

    private static func detectNpmPath(nearNode nodePath: String) -> String? {
        let fm = FileManager.default
        let sibling = URL(fileURLWithPath: nodePath).deletingLastPathComponent().appendingPathComponent("npm").path
        if fm.isExecutableFile(atPath: sibling) { return sibling }
        for p in ["/opt/homebrew/bin/npm", "/usr/local/bin/npm"] where fm.isExecutableFile(atPath: p) {
            return p
        }
        return nil
    }

    private static func readJSONDictionary(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    public static func loadConfigDictionary(at url: URL = configJSONURL) -> [String: Any] {
        readJSONDictionary(at: url) ?? [:]
    }

    public static func saveConfigDictionary(_ dict: [String: Any], to url: URL = configJSONURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: [.atomic])
    }

    private static func runSimpleCommand(_ executable: String, args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private struct ProcessStreamResult {
        let exitCode: Int32
        let tailSummary: String
    }

    private static func runStreamingProcess(
        executable: String,
        arguments: [String],
        workingDirectory: URL,
        proxy: ResolvedProxy,
        onLog: (@Sendable (String) -> Void)?
    ) async throws -> ProcessStreamResult {
        try await withCheckedThrowingContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executable)
            proc.arguments = arguments
            proc.currentDirectoryURL = workingDirectory

            var env = ProcessInfo.processInfo.environment
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let extraPaths = [
                "/opt/homebrew/bin",
                "/usr/local/bin",
                "\(home)/Library/Application Support/Antigravity/bin",
                "/usr/bin",
                "/bin"
            ]
            let existingPath = env["PATH"] ?? ""
            env["PATH"] = (extraPaths + [existingPath]).filter { !$0.isEmpty }.joined(separator: ":")
            env["GIT_TERMINAL_PROMPT"] = "0"
            for (k, v) in ProxyResolver.environmentPairs(for: proxy) {
                env[k] = v
            }
            proc.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            let tailBuffer = TailLineBuffer()

            @Sendable func consume(_ data: Data) {
                guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                let lines = chunk
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                guard !lines.isEmpty else { return }
                tailBuffer.append(lines)
                for line in lines {
                    onLog?(line)
                }
            }

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                consume(data)
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                consume(data)
            }

            proc.terminationHandler = { process in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                consume(outPipe.fileHandleForReading.readDataToEndOfFile())
                consume(errPipe.fileHandleForReading.readDataToEndOfFile())
                let summary = tailBuffer.summary(last: 6)
                continuation.resume(returning: ProcessStreamResult(exitCode: process.terminationStatus, tailSummary: summary))
            }

            do {
                try proc.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

private final class TailLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ newLines: [String]) {
        lock.lock()
        lines.append(contentsOf: newLines)
        if lines.count > 25 {
            lines.removeFirst(lines.count - 25)
        }
        lock.unlock()
    }

    func summary(last count: Int) -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.suffix(count).joined(separator: "\n")
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
