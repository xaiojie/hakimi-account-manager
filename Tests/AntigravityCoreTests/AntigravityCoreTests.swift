import CryptoKit
import Foundation
import XCTest
@testable import AntigravityCore

final class AntigravityCoreTests: XCTestCase {
    func testCockpitAES256GCMImportDecryption() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("agylite-test-\(UUID().uuidString)")
        let accountsDir = tmp.appendingPathComponent("accounts", isDirectory: true)
        try FileManager.default.createDirectory(at: accountsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let key = SymmetricKey(size: .bits256)
        let rawKeyData = key.withUnsafeBytes { Data($0) }
        try rawKeyData.base64EncodedString().write(
            to: tmp.appendingPathComponent("secure-account-storage.key"),
            atomically: true,
            encoding: .utf8
        )

        let plainAccount: [String: Any] = [
            "id": "acc-1",
            "email": "papajayh04@gmail.com",
            "name": "Jay 01",
            "notes": "自1 · Jay 01",
            "tags": ["主力"],
            "token": [
                "access_token": "ya29.test-access",
                "refresh_token": "1//test-refresh",
                "expires_in": 3600,
                "expiry_timestamp": 1800000000,
                "token_type": "Bearer"
            ],
            "quota": [
                "last_updated": 1796500000,
                "subscription_tier": "g1-pro-tier",
                "quota_summary_groups": [
                    [
                        "name": "Gemini",
                        "windows": [
                            [
                                "id": "gemini-5h",
                                "label": "Gemini 5h",
                                "window": "5h",
                                "percentage": 85,
                                "reset_time": "2026-12-08T00:00:00Z"
                            ]
                        ]
                    ]
                ],
                "credits": [
                    ["credit_type": "AI_CREDITS", "credit_amount": "500"]
                ]
            ],
            "created_at": 1796000000,
            "last_used": 1796500000
        ]
        let plainData = try JSONSerialization.data(withJSONObject: plainAccount)
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(plainData, using: key, nonce: nonce)
        var combined = Data(sealed.ciphertext)
        combined.append(sealed.tag)

        let envelope: [String: Any] = [
            "version": 1,
            "kind": "account",
            "algorithm": "AES-256-GCM",
            "key_id": "v1",
            "nonce": Data(nonce).base64EncodedString(),
            "ciphertext": combined.base64EncodedString()
        ]
        let envelopeData = try JSONSerialization.data(withJSONObject: envelope)
        try envelopeData.write(to: accountsDir.appendingPathComponent("acc-1.json"))

        let indexData = try JSONSerialization.data(withJSONObject: ["current_account_id": "acc-1"])
        try indexData.write(to: tmp.appendingPathComponent("accounts.json"))

        let imported = try CockpitImporter.importAccounts(from: tmp)
        XCTAssertEqual(imported.accounts.count, 1)
        XCTAssertEqual(imported.currentAccountId, "acc-1")
        let acc = imported.accounts[0]
        XCTAssertEqual(acc.email, "papajayh04@gmail.com")
        XCTAssertEqual(acc.notes, "自1 · Jay 01")
        XCTAssertEqual(acc.effectiveTier, "PRO")
        XCTAssertEqual(acc.token.refreshToken, "1//test-refresh")
        XCTAssertEqual(acc.quota?.creditsRemaining, 500)
        XCTAssertEqual(acc.quota?.groups.first?.buckets.first?.percentage, 85)
    }

    func testOAuthLoginHintAndMismatchGuard() throws {
        let url = GoogleOAuthService.buildAuthURL(
            redirectURI: "http://localhost:41234/oauth-callback",
            state: "state123",
            loginHint: "papajayh04@gmail.com"
        )
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first(where: { $0.name == "login_hint" })?.value, "papajayh04@gmail.com")
        XCTAssertEqual(items.first(where: { $0.name == "prompt" })?.value, "consent")
        XCTAssertEqual(items.first(where: { $0.name == "access_type" })?.value, "offline")

        XCTAssertNoThrow(try GoogleOAuthService.verifyExpectedEmail(expected: "papajayh04@gmail.com", actual: "PAPAJAYH04@gmail.com"))
        XCTAssertThrowsError(try GoogleOAuthService.verifyExpectedEmail(expected: "papajayh04@gmail.com", actual: "other@gmail.com")) { error in
            guard case OAuthError.accountMismatch = error else {
                return XCTFail("Expected accountMismatch, got \(error)")
            }
        }
    }

    func testAgyUsageAndCreditsParsing() throws {
        let usageJSON = """
        {
          "status": "SUCCESS",
          "command": {
            "name": "usage",
            "data": {
              "groups": [
                {
                  "name": "Gemini",
                  "buckets": [
                    {"id": "g-5h", "name": "Gemini 5h", "window": "5h", "remaining_fraction": 0.724, "reset_time": "2026-12-08T10:00:00Z"},
                    {"id": "g-wk", "name": "Gemini Weekly", "window": "weekly", "remaining_fraction": 0.0},
                    {"id": "disabled-1", "window": "5h", "disabled": true, "remaining_fraction": 0.5}
                  ]
                },
                {
                  "name": "Claude",
                  "buckets": [
                    {"id": "c-5h", "name": "Claude 5h", "window": "5h", "remaining_fraction": 1.0}
                  ]
                }
              ]
            }
          }
        }
        """
        let quota = try AgyQuotaService.parseUsageOutput(stdout: Data(usageJSON.utf8), stderr: Data(), success: true)
        XCTAssertEqual(quota.groups.count, 2)
        XCTAssertEqual(quota.groups[0].buckets.count, 2)
        XCTAssertEqual(quota.groups[0].buckets[0].percentage, 72)
        XCTAssertTrue(quota.groups[0].buckets[1].isExhausted)
        XCTAssertEqual(quota.groups[1].buckets[0].percentage, 100)

        let creditsJSON = #"{"status":"SUCCESS","command":{"name":"credits","data":{"remaining_credits":240}}}"#
        XCTAssertEqual(try AgyQuotaService.parseCreditsOutput(stdout: Data(creditsJSON.utf8)), 240)
    }

    func testCLILogIdentityVerification() throws {
        let validLog = """
        composite_token_storage.go:42 Using file-based token storage
        server_oauth.go:88 applyAuthResult: email=papajayh04@gmail.com
        """
        XCTAssertNoThrow(try AgyQuotaService.verifyCLILogIdentity(logText: validLog, expectedEmail: "PAPAJAYH04@gmail.com"))

        let wrongEmailLog = """
        composite_token_storage.go:42 Using file-based token storage
        server_oauth.go:88 applyAuthResult: email=other@gmail.com
        """
        XCTAssertThrowsError(try AgyQuotaService.verifyCLILogIdentity(logText: wrongEmailLog, expectedEmail: "papajayh04@gmail.com"))
    }

    func testBatchUniformProxyAssignmentAndResolution() {
        let preset = ProxyPreset(name: "美西节点", url: "socks5://127.0.0.1:7891")
        let settings = AppSettings(proxyPresets: [preset])
        var accounts = [
            AntigravityAccount(id: "1", email: "a@gmail.com", token: TokenInfo(accessToken: "a", refreshToken: "r")),
            AntigravityAccount(id: "2", email: "b@gmail.com", token: TokenInfo(accessToken: "a", refreshToken: "r")),
            AntigravityAccount(id: "3", email: "c@gmail.com", token: TokenInfo(accessToken: "a", refreshToken: "r"))
        ]

        let updatedCount = AccountStore.applyBatchProxy(
            accounts: &accounts,
            targetIds: ["1", "2"],
            proxyConfig: AccountProxyConfig(mode: .preset, presetId: preset.id)
        )
        XCTAssertEqual(updatedCount, 2)
        XCTAssertEqual(ProxyResolver.resolve(account: accounts[0], settings: settings), .proxyURL("socks5://127.0.0.1:7891"))
        XCTAssertEqual(ProxyResolver.resolve(account: accounts[1], settings: settings), .proxyURL("socks5://127.0.0.1:7891"))
        XCTAssertEqual(ProxyResolver.resolve(account: accounts[2], settings: settings), .followSystem)

        let envPairs = ProxyResolver.environmentPairs(for: .proxyURL("socks5://127.0.0.1:7891"))
        XCTAssertTrue(envPairs.contains(where: { $0.0 == "https_proxy" && $0.1 == "socks5h://127.0.0.1:7891" }))

        let directArgs = ProxyResolver.desktopLaunchArgs(for: .direct)
        XCTAssertEqual(directArgs, ["--no-proxy-server"])
    }

    func testLaunchClientExcludesIDE() {
        XCTAssertEqual(LaunchClient.allCases, [.desktop, .cli])
        XCTAssertFalse(LaunchClient.allCases.map(\.title).contains(where: { $0.contains("IDE") }))
    }
}
