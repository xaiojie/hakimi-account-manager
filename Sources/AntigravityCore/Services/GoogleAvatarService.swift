import Foundation

/// Fetches, normalizes, and caches real Google account profile avatars locally so UI scrolling
/// and window dragging stay 100% stutter-free with zero repeated network requests.
public enum GoogleAvatarService {
    public static var avatarsDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent("AntigravityLite", isDirectory: true)
            .appendingPathComponent("avatars", isDirectory: true)
    }

    public static func cachedAvatarFileURL(for accountId: String) -> URL {
        let safe = accountId.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")) ? ch : "_"
        }
        return avatarsDirectoryURL.appendingPathComponent("\(String(safe)).img", isDirectory: false)
    }

    public static func existingCachedAvatarURL(for accountId: String) -> URL? {
        let url = cachedAvatarFileURL(for: accountId)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              size.intValue > 128 else {
            return nil
        }
        return url
    }

    public static func deleteCachedAvatar(for accountId: String) {
        let url = cachedAvatarFileURL(for: accountId)
        try? FileManager.default.removeItem(at: url)
    }

    /// Extracts the `picture` claim directly from a Google OpenID Connect `id_token` JWT if present.
    public static func extractPictureFromJWT(_ jwt: String?) -> String? {
        guard let jwt = jwt?.trimmingCharacters(in: .whitespacesAndNewlines), !jwt.isEmpty else {
            return nil
        }
        let segments = jwt.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count >= 2 else { return nil }
        var payload = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = payload.count % 4
        if remainder != 0 {
            payload += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: payload),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let picture = obj["picture"] as? String else {
            return nil
        }
        let trimmed = picture.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Upgrades Google avatar thumbnail URLs (e.g. `=s96-c`) to crisp Retina resolution (`=s160-c`).
    public static func normalizedAvatarURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("googleusercontent.com") else { return trimmed }
        if let range = trimmed.range(of: #"=s\d+(-[a-zA-Z0-9-]+)?$"#, options: .regularExpression) {
            return trimmed.replacingCharacters(in: range, with: "=s160-c")
        }
        return trimmed
    }

    public static func downloadAndCacheAvatar(
        urlString: String,
        accountId: String,
        proxy: ResolvedProxy
    ) async throws -> URL {
        let normalized = normalizedAvatarURL(urlString)
        guard let url = URL(string: normalized) else {
            throw NSError(domain: "GoogleAvatarService", code: 1, userInfo: [NSLocalizedDescriptionKey: "头像 URL 无效"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(GoogleOAuthService.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, httpResp): (Data, HTTPURLResponse)
        do {
            (data, httpResp) = try await fetchData(request, proxy: proxy)
        } catch {
            if case .proxyURL = proxy {
                (data, httpResp) = try await fetchData(request, proxy: .followSystem)
            } else {
                throw error
            }
        }

        guard (200...299).contains(httpResp.statusCode), data.count > 128 else {
            throw NSError(
                domain: "GoogleAvatarService",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "下载头像失败（HTTP \(httpResp.statusCode)）"]
            )
        }

        let contentType = (httpResp.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        let isImageHeader = contentType.hasPrefix("image/")
        let hasImageMagic = looksLikeImage(data)
        guard isImageHeader || hasImageMagic else {
            throw NSError(
                domain: "GoogleAvatarService",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "头像响应不是有效图片格式"]
            )
        }

        let dir = avatarsDirectoryURL
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let targetURL = cachedAvatarFileURL(for: accountId)
        try data.write(to: targetURL, options: .atomic)
        return targetURL
    }

    private static func fetchData(_ request: URLRequest, proxy: ResolvedProxy) async throws -> (Data, HTTPURLResponse) {
        let config = ProxyResolver.makeSessionConfiguration(proxy: proxy, timeout: 15)
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let httpResp = response as? HTTPURLResponse else {
            throw NSError(domain: "GoogleAvatarService", code: 4, userInfo: [NSLocalizedDescriptionKey: "无效 HTTP 响应"])
        }
        return (data, httpResp)
    }

    private static func looksLikeImage(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let bytes = [UInt8](data.prefix(12))
        // PNG: 89 50 4E 47
        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 { return true }
        // JPEG: FF D8 FF
        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF { return true }
        // GIF: 47 49 46 38
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 { return true }
        // WebP: RIFF....WEBP
        if bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
            bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 { return true }
        return false
    }
}
