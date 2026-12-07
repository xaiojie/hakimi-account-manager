import Foundation

/// Lightweight, thread-safe, auto-rotating runtime diagnostic log written to
/// `~/Library/Logs/AntigravityLite/runtime.log` (max ~512 KB).
/// Never logs OAuth tokens or proxy passwords.
public enum DiagnosticLog {
    private static let lock = NSLock()
    private static let maxBytes: UInt64 = 512 * 1024

    public static var logFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AntigravityLite/runtime.log")
    }

    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = .current
        return f
    }()

    public static func info(_ category: String, _ message: String) {
        write(level: "INFO", category: category, message: message)
    }

    public static func warn(_ category: String, _ message: String) {
        write(level: "WARN", category: category, message: message)
    }

    private static func write(level: String, category: String, message: String) {
        lock.lock()
        defer { lock.unlock() }

        let url = logFileURL
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? UInt64,
               size > maxBytes {
                let oldURL = url.deletingLastPathComponent().appendingPathComponent("runtime.old.log")
                try? fm.removeItem(at: oldURL)
                try? fm.moveItem(at: url, to: oldURL)
            }
            let ts = formatter.string(from: Date())
            let line = "[\(ts)] [\(level)] [\(category)] \(message)\n"
            let data = Data(line.utf8)
            if fm.fileExists(atPath: url.path) {
                if let handle = try? FileHandle(forWritingTo: url) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                }
            } else {
                try data.write(to: url, options: [.atomic])
            }
        } catch {
            // Never disrupt runtime behavior if logging fails
        }
    }
}
