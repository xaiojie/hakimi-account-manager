import CryptoKit
import Darwin
import Foundation

// MARK: - Update Models

public struct AppReleaseInfo: Equatable, Hashable, Sendable {
    public let tagName: String
    public let version: String
    public let title: String
    public let notes: String
    public let publishedAt: String?
    public let htmlURL: String
    public let zipDownloadURL: String
    public let zipFileName: String
    public let zipSizeBytes: Int64
    public let sha256URL: String?

    public init(
        tagName: String,
        version: String,
        title: String,
        notes: String,
        publishedAt: String?,
        htmlURL: String,
        zipDownloadURL: String,
        zipFileName: String,
        zipSizeBytes: Int64,
        sha256URL: String?
    ) {
        self.tagName = tagName
        self.version = version
        self.title = title
        self.notes = notes
        self.publishedAt = publishedAt
        self.htmlURL = htmlURL
        self.zipDownloadURL = zipDownloadURL
        self.zipFileName = zipFileName
        self.zipSizeBytes = zipSizeBytes
        self.sha256URL = sha256URL
    }

    public var formattedSize: String {
        guard zipSizeBytes > 0 else { return "--" }
        let mb = Double(zipSizeBytes) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }
}

public enum UpdateCheckResult: Equatable, Sendable {
    case upToDate(currentVersion: String, latestVersion: String)
    case updateAvailable(currentVersion: String, release: AppReleaseInfo)
}

public enum AppUpdateError: LocalizedError {
    case networkFailed(String)
    case invalidReleasePayload(String)
    case missingZipAsset
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case invalidAppBundle(String)
    case notRunningFromAppBundle
    case targetNotWritable(String)
    case updaterLaunchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .networkFailed(let msg):
            return "检查/下载更新失败：\(msg)"
        case .invalidReleasePayload(let msg):
            return "解析 GitHub Release 数据失败：\(msg)"
        case .missingZipAsset:
            return "最新版本未附带 macOS .zip 安装包，请前往 GitHub Releases 手动下载"
        case .checksumMismatch(let expected, let actual):
            return "更新包 SHA-256 校验失败（期望 \(expected.prefix(12))…，实际 \(actual.prefix(12))…），已中止安装"
        case .extractionFailed(let msg):
            return "解压更新包失败：\(msg)"
        case .invalidAppBundle(let msg):
            return "更新包内容校验失败：\(msg)"
        case .notRunningFromAppBundle:
            return "当前不是从 .app 应用包运行（如开发模式），无法执行原地自更新"
        case .targetNotWritable(let path):
            return "当前应用位于只读目录（\(path)）。请先将「哈基米账号管理助手.app」拖入「应用程序」文件夹后再使用在线更新"
        case .updaterLaunchFailed(let msg):
            return "启动原地更新脚本失败：\(msg)"
        }
    }
}

// MARK: - Native App Update Service

public enum AppUpdateService {
    public static let githubRepoSlug = "xaiojie/hakimi-account-manager"
    public static let latestReleaseAPI = "https://api.github.com/repos/\(githubRepoSlug)/releases/latest"
    public static let releasesPageURL = "https://github.com/\(githubRepoSlug)/releases"
    public static let expectedBundleIdentifier = "com.jay.antigravity-lite"

    public static func currentAppVersion(bundle: Bundle = .main) -> String {
        if let short = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
            let trimmed = short.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return normalizeVersion(trimmed) }
        }
        return "1.0.0"
    }

    public static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s.removeFirst()
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s
    }

    /// SemVer comparison: returns `.orderedAscending` if `lhs < rhs`, `.orderedDescending` if `lhs > rhs`.
    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let lParts = normalizeVersion(lhs).split(separator: ".").map { Int($0) ?? 0 }
        let rParts = normalizeVersion(rhs).split(separator: ".").map { Int($0) ?? 0 }
        let maxCount = max(lParts.count, rParts.count)
        for i in 0..<maxCount {
            let lv = i < lParts.count ? lParts[i] : 0
            let rv = i < rParts.count ? rParts[i] : 0
            if lv < rv { return .orderedAscending }
            if lv > rv { return .orderedDescending }
        }
        return .orderedSame
    }

    // MARK: - Check for Updates via GitHub Releases API

    public static func checkForUpdates(
        proxy: ResolvedProxy,
        currentVersion: String = currentAppVersion()
    ) async throws -> UpdateCheckResult {
        guard let url = URL(string: latestReleaseAPI) else {
            throw AppUpdateError.networkFailed("无效的 Release API 地址")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("HakimiAccountManager/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, httpResp) = try await fetchDataWithFallback(request, proxy: proxy, timeout: 15)
        guard (200...299).contains(httpResp.statusCode) else {
            throw AppUpdateError.networkFailed("GitHub API 返回 HTTP \(httpResp.statusCode)")
        }

        let release = try parseGitHubReleaseJSON(data)
        if compareVersions(currentVersion, release.version) == .orderedAscending {
            return .updateAvailable(currentVersion: currentVersion, release: release)
        }
        return .upToDate(currentVersion: currentVersion, latestVersion: release.version)
    }

    public static func parseGitHubReleaseJSON(_ data: Data) throws -> AppReleaseInfo {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppUpdateError.invalidReleasePayload("响应不是有效的 JSON")
        }
        guard let tagName = obj["tag_name"] as? String, !tagName.isEmpty else {
            throw AppUpdateError.invalidReleasePayload("缺少 tag_name 字段")
        }

        let assets = (obj["assets"] as? [[String: Any]]) ?? []
        let zipAsset = assets.first(where: { asset in
            let name = (asset["name"] as? String ?? "").lowercased()
            return name.hasSuffix(".zip") && (name.contains("macos") || name.contains("arm64") || name.contains("hakimi"))
        }) ?? assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".zip") })

        guard let zipAsset,
              let zipURL = zipAsset["browser_download_url"] as? String,
              let zipName = zipAsset["name"] as? String else {
            throw AppUpdateError.missingZipAsset
        }

        let shaAsset = assets.first(where: { (($0["name"] as? String) ?? "").uppercased().contains("SHA256") })
        let shaURL = shaAsset?["browser_download_url"] as? String

        let title = ((obj["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? tagName
        let notes = (obj["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let publishedAt = obj["published_at"] as? String
        let htmlURL = (obj["html_url"] as? String) ?? releasesPageURL
        let size = (zipAsset["size"] as? NSNumber)?.int64Value ?? 0

        return AppReleaseInfo(
            tagName: tagName,
            version: normalizeVersion(tagName),
            title: title,
            notes: notes,
            publishedAt: publishedAt,
            htmlURL: htmlURL,
            zipDownloadURL: zipURL,
            zipFileName: zipName,
            zipSizeBytes: size,
            sha256URL: shaURL
        )
    }

    public static func parseSHA256Checksum(from text: String, matchingFileName: String) -> String? {
        let target = matchingFileName.lowercased()
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let hash = String(parts[0]).lowercased()
            let file = String(parts.dropFirst().joined(separator: " "))
                .trimmingCharacters(in: CharacterSet(charactersIn: "* "))
                .lowercased()
            guard hash.count == 64, hash.allSatisfy({ $0.isHexDigit }) else { continue }
            if file == target || file.hasSuffix("/\(target)") {
                return hash
            }
        }
        return nil
    }

    // MARK: - Download, Verify SHA-256 & Stage New .app

    public static func validateInstallTarget(bundle: Bundle = .main) throws -> URL {
        let appURL = bundle.bundleURL.standardizedFileURL
        guard appURL.pathExtension.lowercased() == "app" else {
            throw AppUpdateError.notRunningFromAppBundle
        }
        let parentDir = appURL.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: parentDir.path) || appURL.path.hasPrefix("/Volumes/") && !isWritableVolume(parentDir) {
            throw AppUpdateError.targetNotWritable(parentDir.path)
        }
        return appURL
    }

    private static func isWritableVolume(_ dir: URL) -> Bool {
        let probe = dir.appendingPathComponent(".hakimi-write-probe-\(UUID().uuidString)")
        let ok = FileManager.default.createFile(atPath: probe.path, contents: Data())
        if ok { try? FileManager.default.removeItem(at: probe) }
        return ok
    }

    public static func downloadAndStageUpdate(
        release: AppReleaseInfo,
        proxy: ResolvedProxy,
        onProgress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> URL {
        let stageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hakimi-update-stage-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)

        let zipFileURL = stageDir.appendingPathComponent(release.zipFileName, isDirectory: false)
        guard let downloadURL = URL(string: release.zipDownloadURL) else {
            throw AppUpdateError.networkFailed("无效的更新包下载地址")
        }

        onProgress?(0.04, "正在连接 GitHub 下载 \(release.zipFileName)...")
        var req = URLRequest(url: downloadURL)
        req.httpMethod = "GET"
        req.setValue("HakimiAccountManager/\(currentAppVersion())", forHTTPHeaderField: "User-Agent")

        let actualSHA256 = try await streamDownloadAndHash(
            request: req,
            to: zipFileURL,
            expectedBytes: release.zipSizeBytes,
            proxy: proxy,
            onProgress: onProgress
        )

        // Verify SHA-256 against SHA256SUMS.txt if provided by release
        if let shaURLStr = release.sha256URL, let shaURL = URL(string: shaURLStr) {
            onProgress?(0.86, "正在校验更新包 SHA-256 完整性...")
            var shaReq = URLRequest(url: shaURL)
            shaReq.httpMethod = "GET"
            shaReq.setValue("HakimiAccountManager/\(currentAppVersion())", forHTTPHeaderField: "User-Agent")
            if let (shaData, shaResp) = try? await fetchDataWithFallback(shaReq, proxy: proxy, timeout: 15),
               (200...299).contains(shaResp.statusCode),
               let shaText = String(data: shaData, encoding: .utf8),
               let expectedHash = parseSHA256Checksum(from: shaText, matchingFileName: release.zipFileName) {
                guard expectedHash == actualSHA256 else {
                    try? FileManager.default.removeItem(at: stageDir)
                    throw AppUpdateError.checksumMismatch(expected: expectedHash, actual: actualSHA256)
                }
            }
        }

        // Extract .zip using macOS native ditto (preserves symlinks, xattrs & signatures)
        onProgress?(0.92, "正在解压并校验新版应用包...")
        let extractDir = stageDir.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

        let dittoProc = Process()
        dittoProc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        dittoProc.arguments = ["-x", "-k", zipFileURL.path, extractDir.path]
        let errPipe = Pipe()
        dittoProc.standardError = errPipe
        try dittoProc.run()
        dittoProc.waitUntilExit()
        guard dittoProc.terminationStatus == 0 else {
            let errText = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "exit \(dittoProc.terminationStatus)"
            try? FileManager.default.removeItem(at: stageDir)
            throw AppUpdateError.extractionFailed(errText.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // Locate extracted .app bundle & verify bundle identifier + executable
        let contents = (try? FileManager.default.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: nil)) ?? []
        guard let extractedApp = contents.first(where: { $0.pathExtension.lowercased() == "app" }) else {
            try? FileManager.default.removeItem(at: stageDir)
            throw AppUpdateError.invalidAppBundle("解压后的压缩包中未找到 .app 应用")
        }

        let plistURL = extractedApp.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
              let bundleId = plist["CFBundleIdentifier"] as? String,
              bundleId == expectedBundleIdentifier else {
            try? FileManager.default.removeItem(at: stageDir)
            throw AppUpdateError.invalidAppBundle("应用包 Bundle ID 校验不匹配")
        }

        let binURL = extractedApp.appendingPathComponent("Contents/MacOS/AntigravityLite")
        guard FileManager.default.isExecutableFile(atPath: binURL.path) else {
            try? FileManager.default.removeItem(at: stageDir)
            throw AppUpdateError.invalidAppBundle("新版应用包缺少主可执行文件")
        }

        onProgress?(1.0, "校验通过，准备替换并重启...")
        return extractedApp
    }

    // MARK: - Detached Atomic In-Place Replacement & Relaunch

    public static func launchDetachedSelfUpdater(
        stagedAppURL: URL,
        targetAppURL: URL,
        currentPID: Int32 = getpid()
    ) throws {
        let stageRoot = stagedAppURL.deletingLastPathComponent().deletingLastPathComponent()
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hakimi-self-update-\(UUID().uuidString).sh")

        func shQuote(_ s: String) -> String {
            "'" + s.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
        }

        let script = """
        #!/bin/sh
        set -u
        OLD_PID=\(currentPID)
        TARGET=\(shQuote(targetAppURL.path))
        STAGED=\(shQuote(stagedAppURL.path))
        STAGE_ROOT=\(shQuote(stageRoot.path))
        BACKUP="${TARGET}.bak.${OLD_PID}"

        # Wait up to 4s for the old process to exit gracefully, then ensure termination so no duplicate Dock icon remains
        i=0
        while kill -0 "$OLD_PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -eq 20 ]; then
            kill -TERM "$OLD_PID" 2>/dev/null || true
          elif [ "$i" -ge 40 ]; then
            kill -KILL "$OLD_PID" 2>/dev/null || true
            break
          fi
          sleep 0.2
        done

        # Atomic swap with automatic rollback on failure
        rm -rf "$BACKUP" 2>/dev/null || true
        if [ -e "$TARGET" ]; then
          if ! mv "$TARGET" "$BACKUP"; then
            rm -rf "$STAGE_ROOT" 2>/dev/null || true
            rm -f "$0" 2>/dev/null || true
            exit 1
          fi
        fi

        if mv "$STAGED" "$TARGET"; then
          rm -rf "$BACKUP" 2>/dev/null || true
          /usr/bin/xattr -cr "$TARGET" 2>/dev/null || true
          /usr/bin/open "$TARGET" 2>/dev/null || true
        else
          # Roll back immediately so the user never loses the app
          if [ -e "$BACKUP" ]; then
            mv "$BACKUP" "$TARGET" 2>/dev/null || true
          fi
          /usr/bin/open "$TARGET" 2>/dev/null || true
        fi

        rm -rf "$STAGE_ROOT" 2>/dev/null || true
        rm -f "$0" 2>/dev/null || true
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))

        var fileActions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fileActions)
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        posix_spawn_file_actions_addopen(&fileActions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0)
        posix_spawn_file_actions_addopen(&fileActions, STDERR_FILENO, "/dev/null", O_WRONLY, 0)

        let argvStrings = ["/bin/sh", scriptURL.path]
        var cArgs = argvStrings.map { strdup($0) }
        cArgs.append(nil)
        defer { for p in cArgs { free(p) } }

        var childPID: pid_t = 0
        let rc = posix_spawn(&childPID, "/bin/sh", &fileActions, &attr, &cArgs, environ)
        guard rc == 0 else {
            throw AppUpdateError.updaterLaunchFailed("posix_spawn 返回错误码 \(rc)")
        }
    }

    // MARK: - Networking Helpers

    private static func fetchDataWithFallback(
        _ request: URLRequest,
        proxy: ResolvedProxy,
        timeout: TimeInterval
    ) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await fetchData(request, proxy: proxy, timeout: timeout)
        } catch {
            if case .proxyURL = proxy {
                return try await fetchData(request, proxy: .followSystem, timeout: timeout)
            }
            throw AppUpdateError.networkFailed(error.localizedDescription)
        }
    }

    private static func fetchData(
        _ request: URLRequest,
        proxy: ResolvedProxy,
        timeout: TimeInterval
    ) async throws -> (Data, HTTPURLResponse) {
        let config = ProxyResolver.makeSessionConfiguration(proxy: proxy, timeout: timeout)
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.networkFailed("无效的 HTTP 响应")
        }
        return (data, http)
    }

    private static func streamDownloadAndHash(
        request: URLRequest,
        to destination: URL,
        expectedBytes: Int64,
        proxy: ResolvedProxy,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> String {
        do {
            return try await performStreamDownload(
                request: request,
                to: destination,
                expectedBytes: expectedBytes,
                proxy: proxy,
                onProgress: onProgress
            )
        } catch {
            if case .proxyURL = proxy {
                onProgress?(0.05, "代理通道重试失败，尝试系统网络下载...")
                return try await performStreamDownload(
                    request: request,
                    to: destination,
                    expectedBytes: expectedBytes,
                    proxy: .followSystem,
                    onProgress: onProgress
                )
            }
            throw AppUpdateError.networkFailed(error.localizedDescription)
        }
    }

    private static func performStreamDownload(
        request: URLRequest,
        to destination: URL,
        expectedBytes: Int64,
        proxy: ResolvedProxy,
        onProgress: (@Sendable (Double, String) -> Void)?
    ) async throws -> String {
        let config = ProxyResolver.makeSessionConfiguration(proxy: proxy, timeout: 60)
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (asyncBytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw AppUpdateError.networkFailed("下载更新包返回 HTTP \(code)")
        }

        let total = http.expectedContentLength > 0 ? http.expectedContentLength : expectedBytes
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var hasher = SHA256()
        var buffer = [UInt8]()
        buffer.reserveCapacity(65536)
        var downloaded: Int64 = 0
        var lastReportedPercent = -1

        for try await byte in asyncBytes {
            buffer.append(byte)
            if buffer.count >= 65536 {
                let chunk = Data(buffer)
                try handle.write(contentsOf: chunk)
                hasher.update(data: chunk)
                downloaded += Int64(chunk.count)
                buffer.removeAll(keepingCapacity: true)

                if total > 0 {
                    let frac = min(1.0, Double(downloaded) / Double(total))
                    let pct = Int(frac * 100)
                    if pct != lastReportedPercent {
                        lastReportedPercent = pct
                        let mbDone = Double(downloaded) / (1024 * 1024)
                        let mbTotal = Double(total) / (1024 * 1024)
                        onProgress?(
                            0.05 + frac * 0.78,
                            String(format: "正在下载更新 %.1f / %.1f MB (%d%%)", mbDone, mbTotal, pct)
                        )
                    }
                }
            }
        }

        if !buffer.isEmpty {
            let chunk = Data(buffer)
            try handle.write(contentsOf: chunk)
            hasher.update(data: chunk)
        }

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
