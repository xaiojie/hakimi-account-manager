import CryptoKit
import Foundation

public struct TwoFactorCode: Equatable, Sendable {
    public let code: String
    public let formatted: String
    public let remainingSeconds: Int
    public let period: Int

    public var progress: Double {
        guard period > 0 else { return 0 }
        return max(0, min(1, Double(remainingSeconds) / Double(period)))
    }
}

public enum TwoFactorError: LocalizedError {
    case invalidSecret
    case invalidURI(String)
    case emptyImport

    public var errorDescription: String? {
        switch self {
        case .invalidSecret:
            return "无效的 Base32 密钥，请检查是否包含非法字符"
        case .invalidURI(let detail):
            return "无法解析 2FA 链接：\(detail)"
        case .emptyImport:
            return "未解析到有效的 2FA 条目"
        }
    }
}

/// Pure-Swift RFC 6238 TOTP generator + `otpauth://` & Google Authenticator `otpauth-migration://` parser.
public enum TwoFactorService {
    private static let base32Alphabet: [Character] = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    // MARK: - TOTP Code Generation

    public static func generateCode(for entry: TwoFactorEntry, at date: Date = Date()) -> TwoFactorCode? {
        guard let keyData = decodeBase32(entry.secret), !keyData.isEmpty else {
            return nil
        }
        let period = max(5, entry.period)
        let digits = (entry.digits == 8) ? 8 : 6
        let timestamp = Int64(date.timeIntervalSince1970)
        let counter = UInt64(max(0, timestamp / Int64(period)))
        let elapsed = Int(timestamp % Int64(period))
        let remaining = period - elapsed

        var bigEndianCounter = counter.bigEndian
        let counterData = Data(bytes: &bigEndianCounter, count: MemoryLayout<UInt64>.size)

        let digestBytes: [UInt8]
        let key = SymmetricKey(data: keyData)
        switch entry.algorithm {
        case .sha1:
            digestBytes = Array(HMAC<Insecure.SHA1>.authenticationCode(for: counterData, using: key))
        case .sha256:
            digestBytes = Array(HMAC<SHA256>.authenticationCode(for: counterData, using: key))
        case .sha512:
            digestBytes = Array(HMAC<SHA512>.authenticationCode(for: counterData, using: key))
        }

        guard let lastByte = digestBytes.last else { return nil }
        let offset = Int(lastByte & 0x0f)
        guard offset + 4 <= digestBytes.count else { return nil }

        let binary: UInt32 =
            (UInt32(digestBytes[offset] & 0x7f) << 24) |
            (UInt32(digestBytes[offset + 1]) << 16) |
            (UInt32(digestBytes[offset + 2]) << 8) |
            UInt32(digestBytes[offset + 3])

        let modulo: UInt32 = digits == 8 ? 100_000_000 : 1_000_000
        let otp = binary % modulo
        let code = String(format: "%0\(digits)u", otp)
        let formatted: String
        if digits == 6 {
            formatted = "\(code.prefix(3)) \(code.suffix(3))"
        } else {
            formatted = "\(code.prefix(4)) \(code.suffix(4))"
        }

        return TwoFactorCode(
            code: code,
            formatted: formatted,
            remainingSeconds: remaining,
            period: period
        )
    }

    // MARK: - Smart Import (`otpauth://`, `otpauth-migration://`, or Raw Base32)

    public static func parseImportInput(
        _ raw: String,
        defaultIssuer: String = "Google",
        defaultLabel: String = ""
    ) throws -> [TwoFactorEntry] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TwoFactorError.emptyImport }

        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var results: [TwoFactorEntry] = []
        for line in lines {
            let lower = line.lowercased()
            if lower.hasPrefix("otpauth-migration://") {
                let migrated = try parseGoogleMigrationURI(line)
                results.append(contentsOf: migrated)
            } else if lower.hasPrefix("otpauth://") {
                let entry = try parseOtpAuthURI(line)
                results.append(entry)
            } else {
                // Treat as raw Base32 secret (or `label:SECRET` / `issuer|label|SECRET`)
                let cleaned = normalizeBase32(line)
                if let decoded = decodeBase32(cleaned), !decoded.isEmpty {
                    results.append(TwoFactorEntry(
                        issuer: defaultIssuer.isEmpty ? "Google" : defaultIssuer,
                        label: defaultLabel.isEmpty ? "2FA 账号" : defaultLabel,
                        secret: cleaned
                    ))
                } else {
                    throw TwoFactorError.invalidSecret
                }
            }
        }

        guard !results.isEmpty else { throw TwoFactorError.emptyImport }
        return results
    }

    public static func parseOtpAuthURI(_ uriString: String) throws -> TwoFactorEntry {
        guard let components = URLComponents(string: uriString),
              components.scheme?.lowercased() == "otpauth" else {
            throw TwoFactorError.invalidURI("协议不是 otpauth://")
        }
        guard (components.host ?? "").lowercased() == "totp" else {
            throw TwoFactorError.invalidURI("仅支持 TOTP 类型（不支持 HOTP）")
        }

        let queryItems = components.queryItems ?? []
        func query(_ name: String) -> String? {
            queryItems.first(where: { $0.name.lowercased() == name.lowercased() })?.value
        }

        guard let rawSecret = query("secret"), !rawSecret.isEmpty else {
            throw TwoFactorError.invalidURI("缺少 secret 参数")
        }
        let cleanedSecret = normalizeBase32(rawSecret)
        guard let decoded = decodeBase32(cleanedSecret), !decoded.isEmpty else {
            throw TwoFactorError.invalidSecret
        }

        var pathLabel = components.path
        if pathLabel.hasPrefix("/") { pathLabel.removeFirst() }
        pathLabel = pathLabel.removingPercentEncoding ?? pathLabel

        var issuer = query("issuer")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var label = pathLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = label.firstIndex(of: ":") {
            let prefix = String(label[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = String(label[label.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if issuer.isEmpty { issuer = prefix }
            if !rest.isEmpty { label = rest }
        }
        if issuer.isEmpty { issuer = "Google" }
        if label.isEmpty { label = issuer }

        let digits = Int(query("digits") ?? "") == 8 ? 8 : 6
        let period = max(5, Int(query("period") ?? "") ?? 30)
        let algRaw = (query("algorithm") ?? "SHA1").uppercased()
        let algorithm = TwoFactorAlgorithm(rawValue: algRaw) ?? .sha1

        return TwoFactorEntry(
            issuer: issuer,
            label: label,
            secret: cleanedSecret,
            digits: digits,
            period: period,
            algorithm: algorithm
        )
    }

    /// Parses Google Authenticator's `otpauth-migration://offline?data=<base64>` protobuf export payload.
    public static func parseGoogleMigrationURI(_ uriString: String) throws -> [TwoFactorEntry] {
        guard let components = URLComponents(string: uriString),
              components.scheme?.lowercased() == "otpauth-migration",
              let rawDataParam = components.queryItems?.first(where: { $0.name == "data" })?.value,
              !rawDataParam.isEmpty else {
            throw TwoFactorError.invalidURI("缺少 Google Authenticator 迁移 data 参数")
        }

        // URLQueryItem sometimes turns `+` into spaces
        let normalizedBase64 = rawDataParam
            .replacingOccurrences(of: " ", with: "+")
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padded = normalizedBase64 + String(repeating: "=", count: (4 - normalizedBase64.count % 4) % 4)
        guard let payload = Data(base64Encoded: padded), !payload.isEmpty else {
            throw TwoFactorError.invalidURI("迁移 data Base64 解码失败")
        }

        var entries: [TwoFactorEntry] = []
        let bytes = [UInt8](payload)
        var offset = 0

        while offset < bytes.count {
            guard let tag = readVarint(bytes, &offset) else { break }
            let fieldNumber = tag >> 3
            let wireType = tag & 0x07
            if fieldNumber == 1 && wireType == 2 {
                guard let len = readVarint(bytes, &offset) else { break }
                let end = offset + Int(len)
                guard end <= bytes.count else { break }
                let msgBytes = Array(bytes[offset..<end])
                offset = end
                if let entry = parseMigrationOtpParameters(msgBytes) {
                    entries.append(entry)
                }
            } else {
                skipField(bytes, &offset, wireType: wireType)
            }
        }

        guard !entries.isEmpty else {
            throw TwoFactorError.invalidURI("迁移数据中未找到有效的 TOTP 条目")
        }
        return entries
    }

    private static func parseMigrationOtpParameters(_ bytes: [UInt8]) -> TwoFactorEntry? {
        var offset = 0
        var secretBytes: [UInt8] = []
        var name = ""
        var issuer = ""
        var algorithm: TwoFactorAlgorithm = .sha1
        var digits = 6
        var otpType: UInt64 = 2 // 2 = TOTP

        while offset < bytes.count {
            guard let tag = readVarint(bytes, &offset) else { break }
            let fieldNumber = tag >> 3
            let wireType = tag & 0x07
            switch (fieldNumber, wireType) {
            case (1, 2): // secret bytes
                guard let len = readVarint(bytes, &offset), offset + Int(len) <= bytes.count else { return nil }
                secretBytes = Array(bytes[offset..<(offset + Int(len))])
                offset += Int(len)
            case (2, 2): // name
                guard let len = readVarint(bytes, &offset), offset + Int(len) <= bytes.count else { return nil }
                name = String(bytes: bytes[offset..<(offset + Int(len))], encoding: .utf8) ?? ""
                offset += Int(len)
            case (3, 2): // issuer
                guard let len = readVarint(bytes, &offset), offset + Int(len) <= bytes.count else { return nil }
                issuer = String(bytes: bytes[offset..<(offset + Int(len))], encoding: .utf8) ?? ""
                offset += Int(len)
            case (4, 0): // algorithm (1=SHA1, 2=SHA256, 3=SHA512)
                if let val = readVarint(bytes, &offset) {
                    switch val {
                    case 2: algorithm = .sha256
                    case 3: algorithm = .sha512
                    default: algorithm = .sha1
                    }
                }
            case (5, 0): // digits (1=6, 2=8)
                if let val = readVarint(bytes, &offset) {
                    digits = (val == 2) ? 8 : 6
                }
            case (6, 0): // type (1=HOTP, 2=TOTP)
                if let val = readVarint(bytes, &offset) {
                    otpType = val
                }
            default:
                skipField(bytes, &offset, wireType: wireType)
            }
        }

        guard otpType != 1, !secretBytes.isEmpty else { return nil }
        let base32Secret = encodeBase32(Data(secretBytes))
        var cleanLabel = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleanIssuer = issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        if let colon = cleanLabel.firstIndex(of: ":") {
            let p = String(cleanLabel[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
            let r = String(cleanLabel[cleanLabel.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanIssuer.isEmpty { cleanIssuer = p }
            if !r.isEmpty { cleanLabel = r }
        }
        if cleanIssuer.isEmpty { cleanIssuer = "Google" }
        if cleanLabel.isEmpty { cleanLabel = cleanIssuer }

        return TwoFactorEntry(
            issuer: cleanIssuer,
            label: cleanLabel,
            secret: base32Secret,
            digits: digits,
            period: 30,
            algorithm: algorithm
        )
    }

    private static func readVarint(_ bytes: [UInt8], _ offset: inout Int) -> UInt64? {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let b = bytes[offset]
            offset += 1
            result |= UInt64(b & 0x7f) << shift
            if (b & 0x80) == 0 { return result }
            shift += 7
            if shift >= 64 { return nil }
        }
        return nil
    }

    private static func skipField(_ bytes: [UInt8], _ offset: inout Int, wireType: UInt64) {
        switch wireType {
        case 0:
            _ = readVarint(bytes, &offset)
        case 1:
            offset = min(bytes.count, offset + 8)
        case 2:
            if let len = readVarint(bytes, &offset) {
                offset = min(bytes.count, offset + Int(len))
            }
        case 5:
            offset = min(bytes.count, offset + 4)
        default:
            offset = bytes.count
        }
    }

    // MARK: - Export Standard `otpauth://` URI

    public static func exportOtpAuthURI(for entry: TwoFactorEntry) -> String {
        let issuer = entry.issuer.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = entry.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let accountPath = issuer.isEmpty ? label : "\(issuer):\(label)"
        var comps = URLComponents()
        comps.scheme = "otpauth"
        comps.host = "totp"
        comps.path = "/\(accountPath)"
        var items = [
            URLQueryItem(name: "secret", value: normalizeBase32(entry.secret)),
            URLQueryItem(name: "algorithm", value: entry.algorithm.rawValue),
            URLQueryItem(name: "digits", value: String(entry.digits)),
            URLQueryItem(name: "period", value: String(entry.period))
        ]
        if !issuer.isEmpty {
            items.insert(URLQueryItem(name: "issuer", value: issuer), at: 1)
        }
        comps.queryItems = items
        return comps.string ?? ""
    }

    // MARK: - Base32 Codec

    public static func normalizeBase32(_ raw: String) -> String {
        raw.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decodeBase32(_ raw: String) -> Data? {
        let cleaned = normalizeBase32(raw)
        guard !cleaned.isEmpty else { return nil }

        var buffer: UInt32 = 0
        var bitsLeft = 0
        var output = Data()

        for scalar in cleaned.unicodeScalars {
            let val: UInt32
            switch scalar.value {
            case 65...90: // A-Z
                val = scalar.value - 65
            case 50...55: // 2-7
                val = scalar.value - 50 + 26
            default:
                return nil
            }
            buffer = (buffer << 5) | val
            bitsLeft += 5
            if bitsLeft >= 8 {
                bitsLeft -= 8
                output.append(UInt8((buffer >> bitsLeft) & 0xff))
            }
        }
        return output.isEmpty ? nil : output
    }

    public static func encodeBase32(_ data: Data) -> String {
        var result = ""
        var buffer: UInt32 = 0
        var bitsLeft = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bitsLeft += 8
            while bitsLeft >= 5 {
                bitsLeft -= 5
                let index = Int((buffer >> bitsLeft) & 0x1f)
                result.append(base32Alphabet[index])
            }
        }
        if bitsLeft > 0 {
            let index = Int((buffer << (5 - bitsLeft)) & 0x1f)
            result.append(base32Alphabet[index])
        }
        return result
    }
}
