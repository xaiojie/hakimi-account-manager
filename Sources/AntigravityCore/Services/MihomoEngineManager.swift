import Foundation

public struct MihomoEngineStatus: Equatable, Sendable {
    public let isInstalled: Bool
    public let version: String?
    public let binaryPath: String?
    public let sourceDescription: String
    public let recommendedAssetName: String

    public init(
        isInstalled: Bool,
        version: String? = nil,
        binaryPath: String? = nil,
        sourceDescription: String = "未安装",
        recommendedAssetName: String = MihomoEngineManager.recommendedAssetName
    ) {
        self.isInstalled = isInstalled
        self.version = version
        self.binaryPath = binaryPath
        self.sourceDescription = sourceDescription
        self.recommendedAssetName = recommendedAssetName
    }
}

public enum MihomoEngineError: LocalizedError {
    case binaryNotFound
    case downloadFailed(String)
    case extractionFailed(String)
    case invalidBinary(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "未检测到 Mihomo 代理内核，请先在「代理管理」中下载或本地导入 Mihomo 内核"
        case .downloadFailed(let msg):
            return "下载 Mihomo 内核失败：\(msg)"
        case .extractionFailed(let msg):
            return "解压 Mihomo 内核失败：\(msg)"
        case .invalidBinary(let msg):
            return "无效的 Mihomo 内核文件：\(msg)"
        }
    }
}

/// Manages Mihomo kernel discovery (auto-reusing existing Cockpit Tools or managed install),
/// GitHub official release download, and local `.gz`/binary import.
public enum MihomoEngineManager {
    public static let pinnedVersion = "1.19.33"

    public static var archName: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "amd64"
        #endif
    }

    public static var recommendedAssetName: String {
        "mihomo-darwin-\(archName)-v\(pinnedVersion).gz"
    }

    public static var officialDownloadURL: URL {
        URL(string: "https://github.com/MetaCubeX/mihomo/releases/download/v\(pinnedVersion)/\(recommendedAssetName)")!
    }

    public static var managedDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport
            .appendingPathComponent("AntigravityLite", isDirectory: true)
            .appendingPathComponent("mihomo", isDirectory: true)
    }

    public static var managedBinaryURL: URL {
        managedDirectory.appendingPathComponent("mihomo")
    }

    public static func detectStatus(customPath: String = "") -> MihomoEngineStatus {
        let fm = FileManager.default
        var candidates: [(path: String, label: String)] = []

        let trimmedCustom = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty {
            candidates.append((trimmedCustom, "自定义路径"))
        }

        candidates.append((managedBinaryURL.path, "Antigravity Lite 独立内核"))

        // Auto-detect Cockpit Tools already-installed Mihomo kernel so user doesn't need to re-download
        let cockpitEngineDir = CockpitImporter.defaultCockpitDirectory.appendingPathComponent("proxy-engine", isDirectory: true)
        if let releases = try? fm.contentsOfDirectory(at: cockpitEngineDir, includingPropertiesForKeys: nil) {
            for dir in releases.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                let candidate = dir.appendingPathComponent("mihomo").path
                if fm.isExecutableFile(atPath: candidate) {
                    candidates.append((candidate, "复用本机已安装内核"))
                }
            }
        }

        for systemPath in ["/opt/homebrew/bin/mihomo", "/usr/local/bin/mihomo"] {
            candidates.append((systemPath, "系统 Homebrew 内核"))
        }

        for item in candidates {
            guard fm.isExecutableFile(atPath: item.path) else { continue }
            if let version = queryVersion(at: item.path) {
                return MihomoEngineStatus(
                    isInstalled: true,
                    version: version,
                    binaryPath: item.path,
                    sourceDescription: item.label,
                    recommendedAssetName: recommendedAssetName
                )
            }
        }

        return MihomoEngineStatus(isInstalled: false)
    }

    public static func queryVersion(at binaryPath: String) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["-v"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        proc.standardInput = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            // Format: "Mihomo Meta v1.19.33 darwin arm64 ..."
            let tokens = out.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if tokens.count >= 3, tokens[0].lowercased() == "mihomo" {
                let ver = tokens[2].hasPrefix("v") ? String(tokens[2].dropFirst()) : tokens[2]
                return ver
            }
            return nil
        } catch {
            return nil
        }
    }

    /// Download official Mihomo `.gz` from GitHub and install to managed directory.
    public static func downloadOfficialKernel(
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> MihomoEngineStatus {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let (bytes, response) = try await session.bytes(from: officialDownloadURL)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw MihomoEngineError.downloadFailed("HTTP \(code)")
        }

        let expectedLength = http.expectedContentLength
        let tempArchive = FileManager.default.temporaryDirectory
            .appendingPathComponent("mihomo-download-\(UUID().uuidString).gz")
        FileManager.default.createFile(atPath: tempArchive.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: tempArchive) }

        let handle = try FileHandle(forWritingTo: tempArchive)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        var received: Int64 = 0

        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 64 * 1024 {
                handle.write(buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expectedLength > 0 {
                    progress(min(0.95, Double(received) / Double(expectedLength)))
                }
            }
        }
        if !buffer.isEmpty {
            handle.write(buffer)
            received += Int64(buffer.count)
        }
        try handle.close()
        progress(0.98)

        let status = try importLocalFile(from: tempArchive)
        progress(1.0)
        return status
    }

    /// Import a local `.gz` archive or raw `mihomo` binary and install to managed directory.
    public static func importLocalFile(from sourceURL: URL) throws -> MihomoEngineStatus {
        let fm = FileManager.default
        try fm.createDirectory(at: managedDirectory, withIntermediateDirectories: true)

        let stagedBinary = managedDirectory.appendingPathComponent("mihomo.staging.\(UUID().uuidString)")
        defer { try? fm.removeItem(at: stagedBinary) }

        let ext = sourceURL.pathExtension.lowercased()
        if ext == "gz" {
            let gunzip = Process()
            gunzip.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
            gunzip.arguments = ["-c", sourceURL.path]
            fm.createFile(atPath: stagedBinary.path, contents: nil)
            let outHandle = try FileHandle(forWritingTo: stagedBinary)
            let errPipe = Pipe()
            gunzip.standardOutput = outHandle
            gunzip.standardError = errPipe
            try gunzip.run()
            gunzip.waitUntilExit()
            try outHandle.close()
            if gunzip.terminationStatus != 0 {
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                throw MihomoEngineError.extractionFailed(err.isEmpty ? "gunzip exit \(gunzip.terminationStatus)" : err)
            }
        } else {
            try fm.copyItem(at: sourceURL, to: stagedBinary)
        }

        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagedBinary.path)

        // Remove quarantine attribute if downloaded via browser
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-d", "com.apple.quarantine", stagedBinary.path]
        xattr.standardOutput = Pipe()
        xattr.standardError = Pipe()
        try? xattr.run()
        xattr.waitUntilExit()

        guard let version = queryVersion(at: stagedBinary.path) else {
            throw MihomoEngineError.invalidBinary("执行 `mihomo -v` 校验失败，请确认导入的是 macOS \(archName) 版 Mihomo 内核")
        }

        if fm.fileExists(atPath: managedBinaryURL.path) {
            _ = try fm.replaceItemAt(managedBinaryURL, withItemAt: stagedBinary)
        } else {
            try fm.moveItem(at: stagedBinary, to: managedBinaryURL)
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: managedBinaryURL.path)

        return MihomoEngineStatus(
            isInstalled: true,
            version: version,
            binaryPath: managedBinaryURL.path,
            sourceDescription: "Antigravity Lite 独立内核",
            recommendedAssetName: recommendedAssetName
        )
    }
}
