import Foundation
import SQLite3

// MARK: - Local Token Usage Models

public enum TokenUsageRangePreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case today = "today"
    case sevenDays = "7d"
    case thirtyDays = "30d"
    case thisMonth = "month"
    case all = "all"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .today: return "今日"
        case .sevenDays: return "近 7 天"
        case .thirtyDays: return "近 30 天"
        case .thisMonth: return "本月"
        case .all: return "全部"
        }
    }
}

public enum TokenUsageSourceFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case desktop = "desktop"
    case cli = "cli"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .all: return "全部来源"
        case .desktop: return "桌面端"
        case .cli: return "agy CLI"
        }
    }
}

public enum TokenUsageGranularity: String, Codable, CaseIterable, Identifiable, Sendable {
    case hour = "hour"
    case day = "day"
    case week = "week"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hour: return "按小时"
        case .day: return "按天"
        case .week: return "按周"
        }
    }
}

public struct TokenUsageTotals: Equatable, Sendable {
    public var inputTokens: UInt64
    public var thinkingTokens: UInt64
    public var outputTokens: UInt64
    public var cacheReadTokens: UInt64
    public var cacheWriteTokens: UInt64
    public var turnCount: Int

    public init(
        inputTokens: UInt64 = 0,
        thinkingTokens: UInt64 = 0,
        outputTokens: UInt64 = 0,
        cacheReadTokens: UInt64 = 0,
        cacheWriteTokens: UInt64 = 0,
        turnCount: Int = 0
    ) {
        self.inputTokens = inputTokens
        self.thinkingTokens = thinkingTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.turnCount = turnCount
    }

    public var totalTokens: UInt64 {
        inputTokens &+ thinkingTokens &+ outputTokens &+ cacheReadTokens &+ cacheWriteTokens
    }

    public var cacheHitRatePercent: Int {
        let denom = inputTokens &+ cacheReadTokens
        guard denom > 0 else { return 0 }
        return Int((Double(cacheReadTokens) * 100.0 / Double(denom)).rounded())
    }

    public mutating func add(_ other: TokenUsageTotals) {
        inputTokens &+= other.inputTokens
        thinkingTokens &+= other.thinkingTokens
        outputTokens &+= other.outputTokens
        cacheReadTokens &+= other.cacheReadTokens
        cacheWriteTokens &+= other.cacheWriteTokens
        turnCount += other.turnCount
    }
}

public struct TokenUsageTrendPoint: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let tooltipTitle: String
    public let totals: TokenUsageTotals
}

public struct TokenUsageHeatmapDay: Identifiable, Equatable, Sendable {
    public let id: String // yyyy-MM-dd
    public let date: Date
    public let dateLabel: String
    public let totalTokens: UInt64
    public let turnCount: Int
    public let level: Int // 0..4
}

public struct TokenUsageModelRow: Identifiable, Equatable, Sendable {
    public var id: String { modelName }
    public let modelName: String
    public let totals: TokenUsageTotals
    public let sharePercent: Double
    public let conversationCount: Int
}

public struct TokenUsageWorkspaceRow: Identifiable, Equatable, Sendable {
    public var id: String { workspaceKey }
    public let workspaceKey: String
    public let workspaceName: String
    public let workspacePath: String
    public let totals: TokenUsageTotals
    public let sharePercent: Double
    public let conversationCount: Int
}

public struct TokenUsageConversationRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let workspaceName: String
    public let source: LaunchClient
    public let primaryModel: String
    public let lastActiveAt: Date
    public let totals: TokenUsageTotals
}

public struct TokenUsageDashboardSnapshot: Equatable, Sendable {
    public let range: TokenUsageRangePreset
    public let sourceFilter: TokenUsageSourceFilter
    public let granularity: TokenUsageGranularity
    public let totals: TokenUsageTotals
    public let conversationCount: Int
    public let desktopConversationCount: Int
    public let cliConversationCount: Int
    public let activeDays: Int
    public let trend: [TokenUsageTrendPoint]
    public let heatmap: [TokenUsageHeatmapDay]
    public let byModel: [TokenUsageModelRow]
    public let byWorkspace: [TokenUsageWorkspaceRow]
    public let conversations: [TokenUsageConversationRow]
    public let scannedAt: Date
    public let scanDurationMs: Int

    public static let empty = TokenUsageDashboardSnapshot(
        range: .thirtyDays,
        sourceFilter: .all,
        granularity: .day,
        totals: TokenUsageTotals(),
        conversationCount: 0,
        desktopConversationCount: 0,
        cliConversationCount: 0,
        activeDays: 0,
        trend: [],
        heatmap: [],
        byModel: [],
        byWorkspace: [],
        conversations: [],
        scannedAt: Date(),
        scanDurationMs: 0
    )
}

// MARK: - Formatting Helpers

public enum TokenUsageFormatter {
    public static func formatCompactChinese(_ value: UInt64) -> String {
        if value >= 100_000_000 {
            return String(format: "%.2f 亿", Double(value) / 100_000_000.0)
        }
        if value >= 10_000 {
            let wan = Double(value) / 10_000.0
            if wan >= 100 {
                return String(format: "%.1f 万", wan)
            }
            return String(format: "%.1f 万", wan)
        }
        return formatInteger(value)
    }

    public static func formatInteger(_ value: UInt64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    public static func displayModelName(raw: String?, modelEnum: UInt64?) -> String {
        if let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let lower = raw.lowercased()
            if lower.contains("neon") { return "Gemini 4 Neon" }
            if lower.contains("hydrogen") { return "Gemini 4 Hydrogen" }
            if lower.contains("carbon") { return "Gemini 4 Carbon" }
            if lower.contains("helium") { return "Gemini 4 Helium" }
            if lower.contains("claude-opus-4-6") || lower.contains("claude-opus-4.6") { return "Claude Opus 4.6" }
            if lower.contains("claude-sonnet-4-6") || lower.contains("claude-sonnet-4.6") { return "Claude Sonnet 4.6" }
            if lower.contains("claude-opus-4-5") { return "Claude Opus 4.5" }
            if lower.contains("claude-sonnet-4-5") { return "Claude Sonnet 4.5" }
            if lower.contains("gemini-3") && lower.contains("pro") { return "Gemini 3 Pro" }
            if lower.contains("gemini-3") && lower.contains("flash") { return "Gemini 3 Flash" }
            if lower.contains("gemini-2.5-pro") { return "Gemini 2.5 Pro" }
            if lower.contains("gemini-2.5-flash") { return "Gemini 2.5 Flash" }
            if !lower.hasPrefix("model_placeholder_") {
                return raw
            }
        }
        if let e = modelEnum, e > 0 {
            return "Model #\(e)"
        }
        return "Antigravity Model"
    }
}

// MARK: - Internal Cached Records

private struct CachedTurnRecord: Sendable {
    let timestamp: Date
    let modelName: String
    let inputTokens: UInt64
    let thinkingTokens: UInt64
    let outputTokens: UInt64
    let cacheReadTokens: UInt64
    let cacheWriteTokens: UInt64

    var totalTokens: UInt64 {
        inputTokens &+ thinkingTokens &+ outputTokens &+ cacheReadTokens &+ cacheWriteTokens
    }
}

private struct CachedConversationRecord: Sendable {
    let id: String
    let source: LaunchClient
    let title: String
    let workspacePath: String
    let workspaceName: String
    let lastModified: Date
    let turns: [CachedTurnRecord]
}

private struct FileCacheEntry: Sendable {
    let mtime: TimeInterval
    let size: UInt64
    let turns: [CachedTurnRecord]
}

private struct SummaryMeta: Sendable {
    let title: String
    let workspacePath: String
    let workspaceName: String
    let lastModified: Date?
}

// MARK: - Local Token Usage Service (Read-Only, Zero-Dep SQLite + Protobuf + JSONL)

public final class LocalTokenUsageService: @unchecked Sendable {
    public static let shared = LocalTokenUsageService()

    private let lock = NSLock()
    private var fileCache: [String: FileCacheEntry] = [:]
    private var cachedConversations: [CachedConversationRecord] = []
    private var lastFullScanAt: Date?

    public init() {}

    public func buildDashboard(
        range: TokenUsageRangePreset,
        sourceFilter: TokenUsageSourceFilter = .all,
        granularity: TokenUsageGranularity = .day,
        forceRescan: Bool = false,
        desktopRoot: URL? = nil,
        cliRoot: URL? = nil,
        now: Date = Date()
    ) -> TokenUsageDashboardSnapshot {
        let startTime = Date()
        let home = FileManager.default.homeDirectoryForCurrentUser
        let resolvedDesktop = desktopRoot ?? home.appendingPathComponent(".gemini/antigravity", isDirectory: true)
        let resolvedCLI = cliRoot ?? home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)

        let conversations: [CachedConversationRecord]
        let isCustomRoots = (desktopRoot != nil || cliRoot != nil)
        if !isCustomRoots, !forceRescan, let lastScan = lock.withLock({ lastFullScanAt }),
           now.timeIntervalSince(lastScan) < 8.0 {
            conversations = lock.withLock { cachedConversations }
        } else {
            var scanned: [CachedConversationRecord] = []
            scanned.append(contentsOf: scanDataRoot(resolvedDesktop, source: .desktop))
            scanned.append(contentsOf: scanDataRoot(resolvedCLI, source: .cli))
            if !isCustomRoots {
                lock.withLock {
                    self.cachedConversations = scanned
                    self.lastFullScanAt = now
                }
            }
            conversations = scanned
        }

        let snapshot = aggregate(
            conversations: conversations,
            range: range,
            sourceFilter: sourceFilter,
            granularity: granularity,
            now: now,
            scanDurationMs: max(1, Int(Date().timeIntervalSince(startTime) * 1000))
        )
        return snapshot
    }

    // MARK: - Root Scanner

    private func scanDataRoot(_ root: URL, source: LaunchClient) -> [CachedConversationRecord] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return [] }

        let summaries = readConversationSummaries(at: root.appendingPathComponent("conversation_summaries.db"))

        var dbByConvId: [String: URL] = [:]
        let convsDir = root.appendingPathComponent("conversations", isDirectory: true)
        if let items = try? fm.contentsOfDirectory(at: convsDir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) {
            for item in items where item.pathExtension.lowercased() == "db" {
                let convId = item.deletingPathExtension().lastPathComponent
                dbByConvId[convId] = item
            }
        }

        var jsonlByConvId: [String: URL] = [:]
        let brainDir = root.appendingPathComponent("brain", isDirectory: true)
        if let dirs = try? fm.contentsOfDirectory(at: brainDir, includingPropertiesForKeys: nil) {
            for dir in dirs {
                let convId = dir.lastPathComponent
                let transcript = dir
                    .appendingPathComponent(".system_generated", isDirectory: true)
                    .appendingPathComponent("logs", isDirectory: true)
                    .appendingPathComponent("transcript.jsonl")
                if fm.fileExists(atPath: transcript.path) {
                    jsonlByConvId[convId] = transcript
                }
            }
        }

        let allIds = Set(dbByConvId.keys).union(jsonlByConvId.keys)
        var records: [CachedConversationRecord] = []
        records.reserveCapacity(allIds.count)

        for convId in allIds {
            var turns: [CachedTurnRecord] = []
            var fallbackMtime = Date(timeIntervalSince1970: 0)

            if let dbURL = dbByConvId[convId] {
                let (dbTurns, mtime) = loadCachedOrParseSQLiteConversation(dbURL: dbURL)
                turns = dbTurns
                fallbackMtime = max(fallbackMtime, mtime)
            }
            if turns.isEmpty, let jsonlURL = jsonlByConvId[convId] {
                let (jTurns, mtime) = loadCachedOrParseTranscriptJSONL(fileURL: jsonlURL)
                turns = jTurns
                fallbackMtime = max(fallbackMtime, mtime)
            }
            guard !turns.isEmpty else { continue }

            let meta = summaries[convId]
            let title = (meta?.title.isEmpty == false ? meta!.title : nil) ?? "会话 \(String(convId.prefix(8)))"
            let wsPath = meta?.workspacePath ?? ""
            let wsName = (meta?.workspaceName.isEmpty == false ? meta!.workspaceName : nil) ?? "未分组工作区"
            let latestTurnDate = turns.map(\.timestamp).max() ?? fallbackMtime
            let lastMod = max(meta?.lastModified ?? Date(timeIntervalSince1970: 0), latestTurnDate)

            records.append(CachedConversationRecord(
                id: "\(source.rawValue)::\(convId)",
                source: source,
                title: title,
                workspacePath: wsPath,
                workspaceName: wsName,
                lastModified: lastMod,
                turns: turns
            ))
        }
        return records
    }

    // MARK: - SQLite Summaries Reader

    private func readConversationSummaries(at dbURL: URL) -> [String: SummaryMeta] {
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return [:] }
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)

        var result: [String: SummaryMeta] = [:]
        let sql = "SELECT conversation_id, title, workspace_uris, last_modified_time FROM conversation_summaries;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let idC = sqlite3_column_text(stmt, 0) else { continue }
            let convId = String(cString: idC)
            let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let wsRaw = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
            let timeRaw = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""

            let (wsPath, wsName) = parseWorkspaceURI(wsRaw)
            let lastMod = parseSQLiteDate(timeRaw)
            result[convId] = SummaryMeta(
                title: title,
                workspacePath: wsPath,
                workspaceName: wsName,
                lastModified: lastMod
            )
        }
        return result
    }

    // MARK: - SQLite Conversation DB Scanner (Protobuf Wire Decoder)

    private func loadCachedOrParseSQLiteConversation(dbURL: URL) -> ([CachedTurnRecord], Date) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: dbURL.path)
        let dbMtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let dbSize = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0

        // Also incorporate WAL file mtime/size so active conversations refresh immediately
        let walPath = dbURL.path + "-wal"
        let walAttrs = try? FileManager.default.attributesOfItem(atPath: walPath)
        let walMtime = (walAttrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let walSize = (walAttrs?[.size] as? NSNumber)?.uint64Value ?? 0

        let combinedMtime = max(dbMtime, walMtime)
        let combinedSize = dbSize &+ walSize
        let cacheKey = "db::\(dbURL.path)"

        if let hit = lock.withLock({ fileCache[cacheKey] }),
           hit.mtime == combinedMtime, hit.size == combinedSize {
            return (hit.turns, Date(timeIntervalSince1970: combinedMtime))
        }

        let turns = parseSQLiteConversation(dbURL: dbURL, fallbackDate: Date(timeIntervalSince1970: max(1, combinedMtime)))
        lock.withLock {
            fileCache[cacheKey] = FileCacheEntry(mtime: combinedMtime, size: combinedSize, turns: turns)
        }
        return (turns, Date(timeIntervalSince1970: combinedMtime))
    }

    private func parseSQLiteConversation(dbURL: URL, fallbackDate: Date) -> [CachedTurnRecord] {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(dbURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 150)

        // 1. Read step timestamps & step-level usage from `steps`
        var stepTimestamps: [Int: Date] = [:]
        var stepUsages: [Int: (usage: ProtoUsage, fallbackModelEnum: UInt64?)] = [:]

        var stepStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT idx, metadata FROM steps WHERE metadata IS NOT NULL;", -1, &stepStmt, nil) == SQLITE_OK,
           let stepStmt {
            defer { sqlite3_finalize(stepStmt) }
            while sqlite3_step(stepStmt) == SQLITE_ROW {
                let idx = Int(sqlite3_column_int64(stepStmt, 0))
                let byteLen = Int(sqlite3_column_bytes(stepStmt, 1))
                guard byteLen > 0, let rawPtr = sqlite3_column_blob(stepStmt, 1) else { continue }
                let bytes = Data(bytes: rawPtr, count: byteLen)
                let parsed = AntigravityProtobufDecoder.parseStepMetadata(bytes)
                if let ts = parsed.timestamp {
                    stepTimestamps[idx] = ts
                }
                if let u = parsed.usage, u.totalTokens > 0 {
                    stepUsages[idx] = (u, parsed.fallbackModelEnum)
                }
            }
        }

        // 2. Read generation-level metadata (`gen_metadata`) which has exact responseModel + usage
        var turns: [CachedTurnRecord] = []
        var coveredSteps: Set<Int> = []

        var genStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT idx, data FROM gen_metadata WHERE data IS NOT NULL;", -1, &genStmt, nil) == SQLITE_OK,
           let genStmt {
            defer { sqlite3_finalize(genStmt) }
            while sqlite3_step(genStmt) == SQLITE_ROW {
                let byteLen = Int(sqlite3_column_bytes(genStmt, 1))
                guard byteLen > 0, let rawPtr = sqlite3_column_blob(genStmt, 1) else { continue }
                let bytes = Data(bytes: rawPtr, count: byteLen)
                let gen = AntigravityProtobufDecoder.parseGenMetadata(bytes)
                for s in gen.stepIndices { coveredSteps.insert(s) }
                guard let u = gen.usage, u.totalTokens > 0 else { continue }

                var ts: Date?
                for s in gen.stepIndices {
                    if let d = stepTimestamps[s] {
                        ts = d
                        break
                    }
                }
                let modelRaw = gen.responseModel ?? gen.modelPlaceholder
                let modelName = TokenUsageFormatter.displayModelName(
                    raw: modelRaw,
                    modelEnum: u.modelEnum ?? gen.modelEnumNumeric
                )
                turns.append(CachedTurnRecord(
                    timestamp: ts ?? fallbackDate,
                    modelName: modelName,
                    inputTokens: u.inputTokens,
                    thinkingTokens: u.thinkingTokens,
                    outputTokens: u.outputTokens,
                    cacheReadTokens: u.cacheReadTokens,
                    cacheWriteTokens: u.cacheWriteTokens
                ))
            }
        }

        // 3. Add any step-level usages not already covered by `gen_metadata` (zero double counting)
        for (idx, item) in stepUsages where !coveredSteps.contains(idx) {
            let u = item.usage
            let modelName = TokenUsageFormatter.displayModelName(
                raw: nil,
                modelEnum: u.modelEnum ?? item.fallbackModelEnum
            )
            turns.append(CachedTurnRecord(
                timestamp: stepTimestamps[idx] ?? fallbackDate,
                modelName: modelName,
                inputTokens: u.inputTokens,
                thinkingTokens: u.thinkingTokens,
                outputTokens: u.outputTokens,
                cacheReadTokens: u.cacheReadTokens,
                cacheWriteTokens: u.cacheWriteTokens
            ))
        }

        return turns
    }

    // MARK: - JSONL Transcript Fallback Scanner

    private func loadCachedOrParseTranscriptJSONL(fileURL: URL) -> ([CachedTurnRecord], Date) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        let cacheKey = "jsonl::\(fileURL.path)"

        if let hit = lock.withLock({ fileCache[cacheKey] }),
           hit.mtime == mtime, hit.size == size {
            return (hit.turns, Date(timeIntervalSince1970: mtime))
        }

        let turns = Self.parseTranscriptJSONLData(
            (try? Data(contentsOf: fileURL)) ?? Data(),
            fallbackDate: Date(timeIntervalSince1970: max(1, mtime))
        )
        lock.withLock {
            fileCache[cacheKey] = FileCacheEntry(mtime: mtime, size: size, turns: turns)
        }
        return (turns, Date(timeIntervalSince1970: mtime))
    }

    fileprivate static func parseTranscriptJSONLData(_ data: Data, fallbackDate: Date) -> [CachedTurnRecord] {
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return [] }
        var turns: [CachedTurnRecord] = []
        for line in text.split(separator: "\n") {
            guard line.contains("input_tokens")
                || line.contains("output_tokens")
                || line.contains("promptTokenCount")
                || line.contains("candidatesTokenCount") else { continue }
            guard let lineData = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            let usageDict = (obj["usage"] as? [String: Any]) ?? obj
            func pickU64(_ keys: [String]) -> UInt64 {
                for key in keys {
                    if let n = usageDict[key] as? NSNumber { return n.uint64Value }
                    if let n = obj[key] as? NSNumber { return n.uint64Value }
                }
                return 0
            }
            let input = pickU64(["input_tokens", "promptTokenCount", "prompt_tokens"])
            let rawOut = pickU64(["output_tokens", "candidatesTokenCount", "completion_tokens"])
            let thinking = pickU64(["thinking_tokens", "thoughtsTokenCount", "reasoning_tokens"])
            let cacheRead = pickU64(["cache_read_tokens", "cache_read_input_tokens", "cachedContentTokenCount"])
            let cacheWrite = pickU64(["cache_write_tokens", "cache_creation_input_tokens"])
            // If both thinking & rawOut exist on flat Antigravity rows where rawOut may include thinking,
            // only subtract when `usage` wasn't already split by provider (nested `usage` keeps them distinct).
            let output: UInt64
            if obj["usage"] is [String: Any] {
                output = rawOut
            } else {
                output = (thinking > 0 && rawOut >= thinking) ? (rawOut - thinking) : rawOut
            }
            guard input > 0 || output > 0 || thinking > 0 || cacheRead > 0 || cacheWrite > 0 else { continue }

            let ts: Date
            if let created = (obj["created_at"] as? String) ?? (obj["timestamp"] as? String),
               let parsed = ISO8601DateParser.parse(created) {
                ts = parsed
            } else {
                ts = fallbackDate
            }
            let modelName = TokenUsageFormatter.displayModelName(raw: obj["model"] as? String, modelEnum: nil)
            turns.append(CachedTurnRecord(
                timestamp: ts,
                modelName: modelName,
                inputTokens: input,
                thinkingTokens: thinking,
                outputTokens: output,
                cacheReadTokens: cacheRead,
                cacheWriteTokens: cacheWrite
            ))
        }
        return turns
    }

    // MARK: - Aggregation

    private func aggregate(
        conversations: [CachedConversationRecord],
        range: TokenUsageRangePreset,
        sourceFilter: TokenUsageSourceFilter,
        granularity: TokenUsageGranularity,
        now: Date,
        scanDurationMs: Int
    ) -> TokenUsageDashboardSnapshot {
        let cal = Calendar.current
        let cutoffDate: Date?
        switch range {
        case .today:
            cutoffDate = cal.startOfDay(for: now)
        case .sevenDays:
            cutoffDate = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: now))
        case .thirtyDays:
            cutoffDate = cal.date(byAdding: .day, value: -29, to: cal.startOfDay(for: now))
        case .thisMonth:
            let comps = cal.dateComponents([.year, .month], from: now)
            cutoffDate = cal.date(from: comps)
        case .all:
            cutoffDate = nil
        }

        let sourceMatched = conversations.filter { conv in
            switch sourceFilter {
            case .all: return true
            case .desktop: return conv.source == .desktop
            case .cli: return conv.source == .cli
            }
        }

        var grandTotals = TokenUsageTotals()
        var desktopConvCount = 0
        var cliConvCount = 0
        var activeDaySet: Set<String> = []

        var trendBuckets: [String: (label: String, tooltip: String, sortKey: String, totals: TokenUsageTotals)] = [:]
        var modelTotals: [String: (totals: TokenUsageTotals, convIds: Set<String>)] = [:]
        var workspaceTotals: [String: (name: String, path: String, totals: TokenUsageTotals, convIds: Set<String>)] = [:]
        var convRows: [TokenUsageConversationRow] = []

        // Heatmap always covers last 112 days (16 full weeks) for sourceMatched conversations
        let heatmapDaysCount = 112
        let todayStart = cal.startOfDay(for: now)
        let heatmapStart = cal.date(byAdding: .day, value: -(heatmapDaysCount - 1), to: todayStart) ?? todayStart
        var heatmapAccumulator: [String: (tokens: UInt64, turns: Int)] = [:]

        let dayKeyFormatter = DateFormatter()
        dayKeyFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayKeyFormatter.dateFormat = "yyyy-MM-dd"

        let shortDayFormatter = DateFormatter()
        shortDayFormatter.locale = Locale(identifier: "en_US_POSIX")
        shortDayFormatter.dateFormat = "MM/dd"

        let hourKeyFormatter = DateFormatter()
        hourKeyFormatter.locale = Locale(identifier: "en_US_POSIX")
        hourKeyFormatter.dateFormat = "yyyy-MM-dd HH"

        let hourLabelFormatter = DateFormatter()
        hourLabelFormatter.locale = Locale(identifier: "en_US_POSIX")
        hourLabelFormatter.dateFormat = "HH:00"

        let hourTooltipFormatter = DateFormatter()
        hourTooltipFormatter.locale = Locale(identifier: "en_US_POSIX")
        hourTooltipFormatter.dateFormat = "MM/dd HH:00"

        for conv in sourceMatched {
            var convTotals = TokenUsageTotals()
            var convModelTokens: [String: UInt64] = [:]
            var convLatest: Date?

            for turn in conv.turns {
                let dayKey = dayKeyFormatter.string(from: turn.timestamp)
                if turn.timestamp >= heatmapStart && turn.timestamp <= now.addingTimeInterval(86400) {
                    var hm = heatmapAccumulator[dayKey] ?? (0, 0)
                    hm.tokens &+= turn.totalTokens
                    hm.turns += 1
                    heatmapAccumulator[dayKey] = hm
                }

                if let cutoffDate, turn.timestamp < cutoffDate {
                    continue
                }

                let t = TokenUsageTotals(
                    inputTokens: turn.inputTokens,
                    thinkingTokens: turn.thinkingTokens,
                    outputTokens: turn.outputTokens,
                    cacheReadTokens: turn.cacheReadTokens,
                    cacheWriteTokens: turn.cacheWriteTokens,
                    turnCount: 1
                )
                grandTotals.add(t)
                convTotals.add(t)
                activeDaySet.insert(dayKey)
                convModelTokens[turn.modelName, default: 0] &+= turn.totalTokens
                if convLatest == nil || turn.timestamp > convLatest! {
                    convLatest = turn.timestamp
                }

                // Trend bucket
                let (bKey, bLabel, bTip): (String, String, String)
                switch granularity {
                case .hour:
                    bKey = hourKeyFormatter.string(from: turn.timestamp)
                    bLabel = hourLabelFormatter.string(from: turn.timestamp)
                    bTip = hourTooltipFormatter.string(from: turn.timestamp)
                case .day:
                    bKey = dayKey
                    bLabel = shortDayFormatter.string(from: turn.timestamp)
                    bTip = dayKey
                case .week:
                    let weekStart = cal.dateInterval(of: .weekOfYear, for: turn.timestamp)?.start ?? cal.startOfDay(for: turn.timestamp)
                    let wkKey = dayKeyFormatter.string(from: weekStart)
                    bKey = wkKey
                    bLabel = shortDayFormatter.string(from: weekStart)
                    bTip = "\(wkKey) 起一周"
                }
                var existingBucket = trendBuckets[bKey] ?? (bLabel, bTip, bKey, TokenUsageTotals())
                existingBucket.totals.add(t)
                trendBuckets[bKey] = existingBucket

                // Model aggregation
                var mEntry = modelTotals[turn.modelName] ?? (TokenUsageTotals(), Set<String>())
                mEntry.totals.add(t)
                mEntry.convIds.insert(conv.id)
                modelTotals[turn.modelName] = mEntry

                // Workspace aggregation
                let wsKey = conv.workspacePath.isEmpty ? conv.workspaceName : conv.workspacePath
                var wEntry = workspaceTotals[wsKey] ?? (conv.workspaceName, conv.workspacePath, TokenUsageTotals(), Set<String>())
                wEntry.totals.add(t)
                wEntry.convIds.insert(conv.id)
                workspaceTotals[wsKey] = wEntry
            }

            if convTotals.turnCount > 0 {
                if conv.source == .desktop {
                    desktopConvCount += 1
                } else {
                    cliConvCount += 1
                }
                let primaryModel = convModelTokens.max(by: { $0.value < $1.value })?.key ?? "Antigravity"
                convRows.append(TokenUsageConversationRow(
                    id: conv.id,
                    title: conv.title,
                    workspaceName: conv.workspaceName,
                    source: conv.source,
                    primaryModel: primaryModel,
                    lastActiveAt: convLatest ?? conv.lastModified,
                    totals: convTotals
                ))
            }
        }

        // Fill continuous empty buckets for clean visual trend charts when range is bounded
        if granularity == .day, range == .sevenDays || range == .thirtyDays {
            let days = range == .sevenDays ? 7 : 30
            for offset in stride(from: days - 1, through: 0, by: -1) {
                if let d = cal.date(byAdding: .day, value: -offset, to: todayStart) {
                    let k = dayKeyFormatter.string(from: d)
                    if trendBuckets[k] == nil {
                        trendBuckets[k] = (shortDayFormatter.string(from: d), k, k, TokenUsageTotals())
                    }
                }
            }
        } else if granularity == .hour, range == .today {
            let currentHour = cal.component(.hour, from: now)
            for h in 0...currentHour {
                if let d = cal.date(bySettingHour: h, minute: 0, second: 0, of: todayStart) {
                    let k = hourKeyFormatter.string(from: d)
                    if trendBuckets[k] == nil {
                        trendBuckets[k] = (hourLabelFormatter.string(from: d), hourTooltipFormatter.string(from: d), k, TokenUsageTotals())
                    }
                }
            }
        }

        let sortedTrend = trendBuckets.values
            .sorted { $0.sortKey < $1.sortKey }
            .suffix(48)
            .map { TokenUsageTrendPoint(id: $0.sortKey, label: $0.label, tooltipTitle: $0.tooltip, totals: $0.totals) }

        // Build 112-day heatmap with quartile intensity levels 0..4
        let nonZeroHeatmap = heatmapAccumulator.values.map(\.tokens).filter { $0 > 0 }.sorted()
        let p25 = nonZeroHeatmap.isEmpty ? 0 : nonZeroHeatmap[nonZeroHeatmap.count / 4]
        let p50 = nonZeroHeatmap.isEmpty ? 0 : nonZeroHeatmap[nonZeroHeatmap.count / 2]
        let p75 = nonZeroHeatmap.isEmpty ? 0 : nonZeroHeatmap[(nonZeroHeatmap.count * 3) / 4]

        var heatmapDays: [TokenUsageHeatmapDay] = []
        heatmapDays.reserveCapacity(heatmapDaysCount)
        for offset in 0..<heatmapDaysCount {
            guard let date = cal.date(byAdding: .day, value: offset, to: heatmapStart) else { continue }
            let key = dayKeyFormatter.string(from: date)
            let stats = heatmapAccumulator[key] ?? (0, 0)
            let level: Int
            if stats.tokens == 0 {
                level = 0
            } else if stats.tokens <= p25 {
                level = 1
            } else if stats.tokens <= p50 {
                level = 2
            } else if stats.tokens <= p75 {
                level = 3
            } else {
                level = 4
            }
            heatmapDays.append(TokenUsageHeatmapDay(
                id: key,
                date: date,
                dateLabel: key,
                totalTokens: stats.tokens,
                turnCount: stats.turns,
                level: level
            ))
        }

        let grandTotalDouble = max(1.0, Double(grandTotals.totalTokens))
        let byModel = modelTotals
            .map { name, entry in
                TokenUsageModelRow(
                    modelName: name,
                    totals: entry.totals,
                    sharePercent: Double(entry.totals.totalTokens) * 100.0 / grandTotalDouble,
                    conversationCount: entry.convIds.count
                )
            }
            .sorted { $0.totals.totalTokens > $1.totals.totalTokens }

        let byWorkspace = workspaceTotals
            .map { key, entry in
                TokenUsageWorkspaceRow(
                    workspaceKey: key,
                    workspaceName: entry.name,
                    workspacePath: entry.path,
                    totals: entry.totals,
                    sharePercent: Double(entry.totals.totalTokens) * 100.0 / grandTotalDouble,
                    conversationCount: entry.convIds.count
                )
            }
            .sorted { $0.totals.totalTokens > $1.totals.totalTokens }

        convRows.sort { $0.totals.totalTokens > $1.totals.totalTokens }

        return TokenUsageDashboardSnapshot(
            range: range,
            sourceFilter: sourceFilter,
            granularity: granularity,
            totals: grandTotals,
            conversationCount: convRows.count,
            desktopConversationCount: desktopConvCount,
            cliConversationCount: cliConvCount,
            activeDays: activeDaySet.count,
            trend: sortedTrend,
            heatmap: heatmapDays,
            byModel: byModel,
            byWorkspace: byWorkspace,
            conversations: Array(convRows.prefix(60)),
            scannedAt: now,
            scanDurationMs: scanDurationMs
        )
    }

    // MARK: - Helpers

    private func parseWorkspaceURI(_ raw: String) -> (path: String, name: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", "独立对话") }

        var firstURI = trimmed
        if trimmed.hasPrefix("["),
           let data = trimmed.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [String],
           let first = arr.first {
            firstURI = first
        } else if let comma = trimmed.split(separator: ",").first {
            firstURI = String(comma).trimmingCharacters(in: CharacterSet(charactersIn: " \"'[]"))
        }

        let path: String
        if let url = URL(string: firstURI), url.isFileURL {
            path = url.path
        } else {
            path = firstURI.replacingOccurrences(of: "file://", with: "").removingPercentEncoding ?? firstURI
        }
        let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return ("", "独立对话") }
        let name = URL(fileURLWithPath: clean).lastPathComponent
        return (clean, name.isEmpty ? clean : name)
    }

    private func parseSQLiteDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let iso = ISO8601DateParser.parse(trimmed) {
            return iso
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for fmt in ["yyyy-MM-dd HH:mm:ss.SSSSSSXXX", "yyyy-MM-dd HH:mm:ssXXX", "yyyy-MM-dd HH:mm:ss"] {
            formatter.dateFormat = fmt
            if let d = formatter.date(from: trimmed) {
                return d
            }
        }
        return nil
    }
}

// MARK: - Zero-Dependency Binary Protobuf Wire Decoder

public struct ProtoUsage: Equatable, Sendable {
    public let modelEnum: UInt64?
    public let inputTokens: UInt64
    public let thinkingTokens: UInt64
    public let outputTokens: UInt64
    public let cacheReadTokens: UInt64
    public let cacheWriteTokens: UInt64

    public var totalTokens: UInt64 {
        inputTokens &+ thinkingTokens &+ outputTokens &+ cacheReadTokens &+ cacheWriteTokens
    }
}

public struct ProtoStepMetadata: Sendable {
    public let timestamp: Date?
    public let usage: ProtoUsage?
    public let fallbackModelEnum: UInt64?
}

public struct ProtoGenMetadata: Sendable {
    public let stepIndices: [Int]
    public let modelEnumNumeric: UInt64?
    public let modelPlaceholder: String?
    public let responseModel: String?
    public let usage: ProtoUsage?
}

public enum AntigravityProtobufDecoder {
    private static let maxPositiveInt64: UInt64 = 0x7fff_ffff_ffff_ffff

    private enum WireValue {
        case varint(UInt64)
        case bytes(Data)
        case fixed
    }

    private static func readVarint(_ data: Data, offset: inout Int) -> UInt64? {
        guard offset < data.count else { return nil }
        var result: UInt64 = 0
        for i in 0..<10 {
            guard offset < data.count else { return nil }
            let byte = data[offset]
            offset += 1
            if i == 9 {
                guard byte <= 0x01 else { return nil }
                result |= UInt64(byte) << 63
                return result
            }
            result |= UInt64(byte & 0x7f) << UInt64(i * 7)
            if (byte & 0x80) == 0 {
                return result
            }
        }
        return nil
    }

    private static func visitFields(_ data: Data, _ body: (UInt32, WireValue) -> Void) {
        var offset = 0
        while offset < data.count {
            guard let tag = readVarint(data, offset: &offset) else { break }
            let fieldNumber = UInt32(tag >> 3)
            let wireType = UInt8(tag & 0x07)
            guard fieldNumber > 0 else { break }
            switch wireType {
            case 0:
                guard let v = readVarint(data, offset: &offset) else { return }
                body(fieldNumber, .varint(v))
            case 1:
                guard offset + 8 <= data.count else { return }
                offset += 8
                body(fieldNumber, .fixed)
            case 2:
                guard let lenU64 = readVarint(data, offset: &offset),
                      lenU64 <= UInt64(data.count - offset) else { return }
                let len = Int(lenU64)
                let slice = data.subdata(in: offset..<(offset + len))
                offset += len
                body(fieldNumber, .bytes(slice))
            case 5:
                guard offset + 4 <= data.count else { return }
                offset += 4
                body(fieldNumber, .fixed)
            default:
                return
            }
        }
    }

    private static func safeTokenCount(_ v: UInt64) -> UInt64 {
        v > maxPositiveInt64 ? 0 : v
    }

    private static func parseTimestamp(_ data: Data) -> Date? {
        var secs: UInt64?
        var nanos: UInt64 = 0
        visitFields(data) { num, val in
            if case .varint(let v) = val {
                if num == 1 { secs = v }
                else if num == 2 { nanos = v }
            }
        }
        guard let secs, secs > 0, secs <= maxPositiveInt64 else { return nil }
        let ts = TimeInterval(secs) + TimeInterval(nanos) / 1_000_000_000.0
        return Date(timeIntervalSince1970: ts)
    }

    public static func parseUsage(_ data: Data) -> ProtoUsage? {
        guard !data.isEmpty else { return nil }
        var modelEnum: UInt64?
        var input: UInt64 = 0
        var rawCombinedOut: UInt64?
        var cacheWrite: UInt64 = 0
        var cacheRead: UInt64 = 0
        var thinking: UInt64 = 0
        var responseOut: UInt64?
        var sawAny = false

        visitFields(data) { num, val in
            if case .varint(let v) = val {
                switch num {
                case 1:
                    sawAny = true
                    if v > 0 && v <= maxPositiveInt64 { modelEnum = v }
                case 2:
                    sawAny = true
                    input = safeTokenCount(v)
                case 3:
                    sawAny = true
                    rawCombinedOut = safeTokenCount(v)
                case 4:
                    sawAny = true
                    cacheWrite = safeTokenCount(v)
                case 5:
                    sawAny = true
                    cacheRead = safeTokenCount(v)
                case 9:
                    sawAny = true
                    thinking = safeTokenCount(v)
                case 10:
                    sawAny = true
                    responseOut = safeTokenCount(v)
                default:
                    break
                }
            }
        }
        guard sawAny else { return nil }
        let output = responseOut ?? ((rawCombinedOut ?? 0) >= thinking ? (rawCombinedOut ?? 0) - thinking : 0)
        return ProtoUsage(
            modelEnum: modelEnum,
            inputTokens: input,
            thinkingTokens: thinking,
            outputTokens: output,
            cacheReadTokens: cacheRead,
            cacheWriteTokens: cacheWrite
        )
    }

    public static func parseStepMetadata(_ data: Data) -> ProtoStepMetadata {
        var ts: Date?
        var usage: ProtoUsage?
        var fallbackModel: UInt64?

        visitFields(data) { num, val in
            switch (num, val) {
            case (1, .bytes(let b)):
                ts = parseTimestamp(b)
            case (9, .bytes(let b)):
                usage = parseUsage(b)
            case (11, .varint(let v)):
                if v > 0 && v <= maxPositiveInt64 { fallbackModel = v }
            default:
                break
            }
        }
        return ProtoStepMetadata(timestamp: ts, usage: usage, fallbackModelEnum: fallbackModel)
    }

    public static func parseGenMetadata(_ data: Data) -> ProtoGenMetadata {
        var stepIndices: [Int] = []
        var modelEnumNum: UInt64?
        var modelPlaceholder: String?
        var responseModel: String?
        var usage: ProtoUsage?

        visitFields(data) { num, val in
            switch (num, val) {
            case (2, .varint(let v)):
                if v <= maxPositiveInt64 { stepIndices.append(Int(v)) }
            case (2, .bytes(let b)):
                var off = 0
                while off < b.count {
                    guard let v = readVarint(b, offset: &off) else { break }
                    if v <= maxPositiveInt64 { stepIndices.append(Int(v)) }
                }
            case (1, .bytes(let inner)):
                visitFields(inner) { inNum, inVal in
                    switch (inNum, inVal) {
                    case (3, .varint(let v)):
                        if v > 0 && v <= maxPositiveInt64 { modelEnumNum = v }
                    case (4, .bytes(let uBuf)):
                        if let u = parseUsage(uBuf) { usage = u }
                    case (19, .bytes(let rmBuf)):
                        if let s = String(data: rmBuf, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                            responseModel = s
                        }
                    case (20, .bytes(let kvBuf)):
                        var k: String?
                        var v: String?
                        visitFields(kvBuf) { kvNum, kvVal in
                            if case .bytes(let sb) = kvVal, let s = String(data: sb, encoding: .utf8) {
                                if kvNum == 1 { k = s }
                                else if kvNum == 2 { v = s }
                            }
                        }
                        if k == "model_enum", let v = v?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                            modelPlaceholder = v
                        }
                    default:
                        break
                    }
                }
            default:
                break
            }
        }

        return ProtoGenMetadata(
            stepIndices: stepIndices,
            modelEnumNumeric: modelEnumNum,
            modelPlaceholder: modelPlaceholder,
            responseModel: responseModel,
            usage: usage
        )
    }
}
