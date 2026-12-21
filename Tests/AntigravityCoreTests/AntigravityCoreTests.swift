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

    func testMihomoSubscriptionHeaderAndURIParsing() throws {
        let usage = MihomoSubscriptionService.parseSubscriptionUserinfoHeader(
            "upload=104857600; download=209715200; total=1073741824; expire=1796626500"
        )
        XCTAssertNotNil(usage)
        XCTAssertEqual(usage?.usedBytes, 314_572_800)
        XCTAssertEqual(usage?.totalBytes, 1_073_741_824)
        XCTAssertEqual(usage?.formattedUsageText, "机场总用 0.29 GB / 1.00 GB")

        let source = MihomoProxySource(
            name: "测试",
            kind: .subscription,
            rawConfigText: "",
            usage: SubscriptionTrafficUsage(uploadBytes: 0, downloadBytes: 0, totalBytes: 200 * 1_073_741_824),
            appTrackedBytes: 536_870_912 // 0.50 GB
        )
        XCTAssertEqual(source.formattedAppUsageText, "本工具/agy 已用 0.50 GB / 200.00 GB")

        let filename = MihomoSubscriptionService.parseFilenameFromContentDisposition(
            "attachment; filename*=UTF-8''%E8%8B%8F%E8%8F%B2%E5%AE%B6%E5%AE%BD.yaml"
        )
        XCTAssertEqual(filename, "苏菲家宽")

        let vless = MihomoSubscriptionService.parseProxyURI(
            "vless://11111111-2222-3333-4444-555555555555@example.com:443?security=reality&sni=www.apple.com&pbk=pub123&sid=ab#US-Home",
            fallbackIndex: 1
        )
        XCTAssertEqual(vless?["type"] as? String, "vless")
        XCTAssertEqual(vless?["name"] as? String, "US-Home")
        XCTAssertEqual((vless?["reality-opts"] as? [String: Any])?["public-key"] as? String, "pub123")

        let hy2 = MihomoSubscriptionService.parseProxyURI(
            "hy2://pass123@hy.example.com:8443?sni=hy.example.com#HY2-US",
            fallbackIndex: 2
        )
        XCTAssertEqual(hy2?["type"] as? String, "hysteria2")
        XCTAssertEqual(hy2?["port"] as? Int, 8443)
    }

    func testMihomoYAMLSanitizerAndControllerParsing() throws {
        let rawYAML = """
        mixed-port: 7890
        tun:
          enable: true
        dns:
          enable: true
          fake-ip-filter:
            - 'geosite:private'
          nameserver:
            - 1.1.1.1
        proxies:
          - name: "US-01"
            type: vless
            server: 1.2.3.4
            port: 443
        proxy-groups:
          - name: "Auto"
            type: url-test
            proxies: ["US-01"]
        rules:
          - MATCH,PROXY
        """
        let configData = try MihomoRuntimeService.buildRuntimeConfig(
            rawConfigText: rawYAML,
            isJSON: false,
            controllerPort: 45100,
            secret: "sec123",
            nodeListeners: [(nodeName: "US-01", port: 45101)],
            targetNodeIsGroup: false,
            authentication: (username: "u1", password: "p1")
        )
        let rendered = String(data: configData, encoding: .utf8) ?? ""
        XCTAssertTrue(rendered.contains("external-controller: \"127.0.0.1:45100\""))
        XCTAssertTrue(rendered.contains("mixed-port: 45101"))
        XCTAssertTrue(rendered.contains("\"MATCH,AGY_EXIT\""))
        XCTAssertTrue(rendered.contains("name: \"AGY_EXIT\""))
        XCTAssertTrue(rendered.contains("proxies: [\"US-01\"]"))
        XCTAssertTrue(rendered.contains("\"u1:p1\""))
        XCTAssertTrue(rendered.contains("server: 1.2.3.4"))
        XCTAssertFalse(rendered.contains("mixed-port: 7890"))
        XCTAssertFalse(rendered.contains("geosite:private"))
        XCTAssertFalse(rendered.contains("type: url-test"))

        // Group target preserves existing proxy-groups and injects AGY_EXIT cleanly
        let groupConfigData = try MihomoRuntimeService.buildRuntimeConfig(
            rawConfigText: rawYAML,
            isJSON: false,
            controllerPort: 45102,
            secret: "sec123",
            nodeListeners: [(nodeName: "Auto", port: 45103)],
            targetNodeIsGroup: true
        )
        let groupRendered = String(data: groupConfigData, encoding: .utf8) ?? ""
        XCTAssertTrue(groupRendered.contains("mixed-port: 45103"))
        XCTAssertTrue(groupRendered.contains("type: url-test"))
        XCTAssertTrue(groupRendered.contains("name: \"AGY_EXIT\""))
        XCTAssertTrue(groupRendered.contains("proxies: [\"Auto\"]"))

        let controllerResp: [String: Any] = [
            "proxies": [
                "GLOBAL": ["type": "Selector", "all": ["DIRECT", "US-01", "JP-01", "Auto"]],
                "DIRECT": ["type": "Direct"],
                "REJECT": ["type": "Reject"],
                "US-01": ["type": "Vless"],
                "JP-01": ["type": "Trojan"],
                "Auto": ["type": "URLTest"]
            ]
        ]
        let parsed = MihomoRuntimeService.parseControllerProxiesResponse(controllerResp)
        XCTAssertEqual(parsed.map(\.name), ["US-01", "JP-01", "Auto"])
        XCTAssertEqual(parsed.filter { !$0.isGroup }.count, 2)

        // Verify JSON profile uses native mixed-port + AGY_EXIT select group + MATCH,AGY_EXIT
        let jsonConfig = #"{"proxies":[{"name":"US-01","type":"vless","server":"1.2.3.4","port":443}]}"#
        let built = try MihomoRuntimeService.buildRuntimeConfig(
            rawConfigText: jsonConfig,
            isJSON: true,
            controllerPort: 45200,
            secret: "s",
            nodeListeners: [(nodeName: "US-01", port: 45201)]
        )
        let builtObj = try JSONSerialization.jsonObject(with: built) as? [String: Any]
        XCTAssertEqual(builtObj?["mixed-port"] as? Int, 45201)
        XCTAssertEqual(builtObj?["rules"] as? [String], ["MATCH,AGY_EXIT"])
    }

    func testLocalProxyRouterHTTPConnectAndSocks5Relay() throws {
        // 1. Spin up a tiny loopback TCP echo server
        let echoFD = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(echoFD, 0)
        var one: Int32 = 1
        setsockopt(echoFD, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        XCTAssertEqual(withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(echoFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }, 0)
        XCTAssertEqual(Darwin.listen(echoFD, 8), 0)
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(echoFD, $0, &len) }
        }
        let echoPort = UInt16(bigEndian: bound.sin_port)
        defer { Darwin.close(echoFD) }

        DispatchQueue.global().async {
            for _ in 0..<2 {
                let cfd = Darwin.accept(echoFD, nil, nil)
                if cfd < 0 { break }
                var buf = [UInt8](repeating: 0, count: 1024)
                let n = Darwin.recv(cfd, &buf, buf.count, 0)
                if n > 0 {
                    _ = Darwin.send(cfd, &buf, n, 0)
                }
                Darwin.close(cfd)
            }
        }

        // 2. Start isolated LocalProxyRouter pointing to .directTarget
        let router = LocalProxyRouter()
        defer { router.shutdownAll() }
        let routeKey = "test-route-\(UUID().uuidString)"
        let routerPort = try router.ensureEntry(routeKey: routeKey, upstream: .directTarget, upstreamLabel: "echo")

        func connectLoopback(_ port: UInt16) -> Int32 {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            var a = sockaddr_in()
            a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            a.sin_family = sa_family_t(AF_INET)
            a.sin_port = port.bigEndian
            a.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
            let rc = withUnsafePointer(to: &a) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
            XCTAssertEqual(rc, 0)
            var tv = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            return fd
        }

        // 3. Verify HTTP CONNECT ingress
        let httpFD = connectLoopback(routerPort)
        defer { Darwin.close(httpFD) }
        let connectReq = Array("CONNECT 127.0.0.1:\(echoPort) HTTP/1.1\r\nHost: 127.0.0.1:\(echoPort)\r\n\r\n".utf8)
        _ = Darwin.send(httpFD, connectReq, connectReq.count, 0)
        var respBuf = [UInt8](repeating: 0, count: 256)
        let r1 = Darwin.recv(httpFD, &respBuf, respBuf.count, 0)
        XCTAssertTrue(String(bytes: respBuf[0..<max(0, r1)], encoding: .utf8)?.contains("200 Connection Established") == true)
        let ping1 = Array("PING-HTTP".utf8)
        _ = Darwin.send(httpFD, ping1, ping1.count, 0)
        let e1 = Darwin.recv(httpFD, &respBuf, respBuf.count, 0)
        XCTAssertEqual(String(bytes: respBuf[0..<max(0, e1)], encoding: .utf8), "PING-HTTP")

        // 4. Verify SOCKS5 ingress on the exact same port
        let socksFD = connectLoopback(routerPort)
        defer { Darwin.close(socksFD) }
        let greet: [UInt8] = [0x05, 0x01, 0x00]
        _ = Darwin.send(socksFD, greet, greet.count, 0)
        var sReply = [UInt8](repeating: 0, count: 2)
        XCTAssertEqual(Darwin.recv(socksFD, &sReply, 2, 0), 2)
        XCTAssertEqual(sReply, [0x05, 0x00])
        let sReq: [UInt8] = [0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, UInt8(echoPort >> 8), UInt8(echoPort & 0xFF)]
        _ = Darwin.send(socksFD, sReq, sReq.count, 0)
        var sConnResp = [UInt8](repeating: 0, count: 10)
        XCTAssertEqual(Darwin.recv(socksFD, &sConnResp, 10, 0), 10)
        XCTAssertEqual(sConnResp[0], 0x05)
        XCTAssertEqual(sConnResp[1], 0x00)
        let ping2 = Array("PING-SOCKS5".utf8)
        _ = Darwin.send(socksFD, ping2, ping2.count, 0)
        let e2 = Darwin.recv(socksFD, &respBuf, respBuf.count, 0)
        XCTAssertEqual(String(bytes: respBuf[0..<max(0, e2)], encoding: .utf8), "PING-SOCKS5")

        // 5. Verify live telemetry counters
        let stats = router.stats(for: routeKey)
        XCTAssertEqual(stats?.port, routerPort)
        XCTAssertEqual(stats?.httpConnectCount, 1)
        XCTAssertEqual(stats?.socks5Count, 1)
        XCTAssertEqual(stats?.totalConnections, 2)
    }

    func testSanitizedMacOSGUILaunchEnvStripsLeakVars() {
        let dirty: [String: String] = [
            "HOME": "/Users/jay",
            "__CFBundleIdentifier": "com.jay.antigravity-lite",
            "XPC_SERVICE_NAME": "application.com.jay.antigravity-lite",
            "NODE_OPTIONS": "--openssl-legacy-provider",
            "ELECTRON_RUN_AS_NODE": "1",
            "HTTPS_PROXY": "http://127.0.0.1:54002",
            "http_proxy": "socks5h://127.0.0.1:54002"
        ]
        let cleaned = AntigravityLauncherService.sanitizedMacOSGUILaunchEnvironment(base: dirty)
        XCTAssertEqual(cleaned["HOME"], "/Users/jay")
        XCTAssertNil(cleaned["__CFBundleIdentifier"])
        XCTAssertNil(cleaned["XPC_SERVICE_NAME"])
        XCTAssertNil(cleaned["NODE_OPTIONS"])
        XCTAssertNil(cleaned["ELECTRON_RUN_AS_NODE"])
        XCTAssertNil(cleaned["HTTPS_PROXY"])
        XCTAssertNil(cleaned["http_proxy"])

        let launchArgs = AntigravityLauncherService.desktopLaunchArguments(for: .proxyURL("http://127.0.0.1:46253"))
        XCTAssertTrue(launchArgs.contains("--remote-debugging-address=127.0.0.1"))
        XCTAssertTrue(launchArgs.contains("--remote-debugging-port=0"))
        XCTAssertTrue(launchArgs.contains("--proxy-server=socks5://127.0.0.1:46253"))
    }

    func testGoogleAvatarJWTExtractionAndURLNormalization() {
        let header = Data(#"{"alg":"RS256"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let payloadJSON = #"{"email":"user@gmail.com","picture":"https://lh3.googleusercontent.com/a/ACg8ocTest=s96-c"}"#
        let payload = Data(payloadJSON.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let jwt = "\(header).\(payload).sig"

        let extracted = GoogleAvatarService.extractPictureFromJWT(jwt)
        XCTAssertEqual(extracted, "https://lh3.googleusercontent.com/a/ACg8ocTest=s96-c")
        XCTAssertEqual(
            GoogleAvatarService.normalizedAvatarURL(extracted!),
            "https://lh3.googleusercontent.com/a/ACg8ocTest=s160-c"
        )
        XCTAssertNil(GoogleAvatarService.extractPictureFromJWT("invalid.jwt"))
    }

    func testBackwardCompatibleCardOpacityAndAvatarURLDecoding() throws {
        // Legacy v1 AppSettings JSON without `cardOpacity`
        let legacySettingsJSON = #"{"desktopLaunchPath":"/Applications/Antigravity.app","backgroundOpacity":0.55}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(legacySettingsJSON.utf8))
        XCTAssertEqual(settings.backgroundOpacity, 0.55, accuracy: 0.001)
        XCTAssertEqual(settings.cardOpacity, 0.62, accuracy: 0.001)

        // Legacy AntigravityAccount JSON without `avatarURL`
        let legacyAccountJSON = """
        {
          "id": "acc_1",
          "email": "test@gmail.com",
          "tags": [],
          "token": {
            "accessToken": "at",
            "refreshToken": "rt",
            "expiresIn": 3600,
            "expiryTimestamp": 1999999999,
            "tokenType": "Bearer"
          },
          "proxyConfig": { "mode": "followGlobal" },
          "disabled": false,
          "createdAt": 1700000000,
          "lastUsedAt": 1700000000
        }
        """
        let acc = try JSONDecoder().decode(AntigravityAccount.self, from: Data(legacyAccountJSON.utf8))
        XCTAssertEqual(acc.email, "test@gmail.com")
        XCTAssertNil(acc.avatarURL)
    }

    func testMihomoInlineAndBlockGroupMemberExtractionAndPassRuleFilter() {
        let yaml = """
        proxy-groups:
            - { name: '⚡ 智能优选', type: load-balance, proxies: [节点A, '节点B', DIRECT, PASS-RULE, REJECT] }
            - { name: 苏菲家宽, type: select, proxies: ['⚡ 智能优选', '🇭🇰 香港节点', 节点A] }
            - name: 🇭🇰 香港节点
              type: url-test
              proxies:
                - 节点B
                - PASS-RULE
        """
        let map = MihomoRuntimeService.extractGroupMembers(from: yaml, isJSON: false)
        XCTAssertEqual(map["⚡ 智能优选"], ["节点A", "节点B"])
        XCTAssertEqual(map["苏菲家宽"], ["⚡ 智能优选", "🇭🇰 香港节点", "节点A"])
        XCTAssertEqual(map["🇭🇰 香港节点"], ["节点B"])

        // Verify PASS-RULE is stripped by controller response parser and group members are preserved
        let controllerResp: [String: Any] = [
            "proxies": [
                "GLOBAL": ["type": "Selector", "all": ["DIRECT", "PASS-RULE", "节点A", "🇭🇰 香港节点"]],
                "PASS-RULE": ["type": "PassRule"],
                "节点A": ["type": "Vless"],
                "🇭🇰 香港节点": ["type": "URLTest", "all": ["节点A", "PASS-RULE", "DIRECT"]]
            ]
        ]
        let parsed = MihomoRuntimeService.parseControllerProxiesResponse(controllerResp)
        XCTAssertFalse(parsed.contains(where: { $0.name == "PASS-RULE" }))
        let hkGroup = parsed.first(where: { $0.name == "🇭🇰 香港节点" })
        XCTAssertEqual(hkGroup?.members, ["节点A"])
        XCTAssertEqual(hkGroup?.groupStrategyLabel, "自动测速")
    }

    func testTwoFactorRFC6238AndOtpAuthAndGoogleMigrationParsing() throws {
        // RFC 6238 SHA1 test vector: secret = "12345678901234567890" -> Base32 "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", T=59 -> 94287082 (8 digits) / 287082 (6 digits)
        let entry8 = TwoFactorEntry(
            issuer: "Google",
            label: "alice@gmail.com",
            secret: "GEZD GNBV GY3T QOJQ GEZD GNBV GY3T QOJQ",
            digits: 8,
            period: 30,
            algorithm: .sha1
        )
        let code8 = TwoFactorService.generateCode(for: entry8, at: Date(timeIntervalSince1970: 59))
        XCTAssertEqual(code8?.code, "94287082")

        let entry6 = TwoFactorEntry(issuer: "Google", label: "alice@gmail.com", secret: entry8.secret, digits: 6, period: 30, algorithm: .sha1)
        let code6 = TwoFactorService.generateCode(for: entry6, at: Date(timeIntervalSince1970: 59))
        XCTAssertEqual(code6?.code, "287082")
        XCTAssertEqual(code6?.formatted, "287 082")

        // otpauth:// URI parse & export round-trip
        let uri = "otpauth://totp/Google:bob%40gmail.com?secret=JBSWY3DPEHPK3PXP&issuer=Google&digits=6&period=30"
        let parsed = try TwoFactorService.parseImportInput(uri)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].issuer, "Google")
        XCTAssertEqual(parsed[0].label, "bob@gmail.com")
        XCTAssertEqual(parsed[0].secret, "JBSWY3DPEHPK3PXP")
        let exported = TwoFactorService.exportOtpAuthURI(for: parsed[0])
        XCTAssertTrue(exported.contains("secret=JBSWY3DPEHPK3PXP"))

        // Google Authenticator otpauth-migration:// protobuf payload
        // Build minimal MigrationPayload { otp_parameters [field 1] { secret [1]: "Hello!" (base32 JBSWY3DP), name [2]: "carol@gmail.com", issuer [3]: "Google", type [6]: 2 } }
        var inner: [UInt8] = []
        let secretRaw = Array("Hello!".utf8)
        inner.append(contentsOf: [0x0a, UInt8(secretRaw.count)] + secretRaw)
        let nameRaw = Array("carol@gmail.com".utf8)
        inner.append(contentsOf: [0x12, UInt8(nameRaw.count)] + nameRaw)
        let issuerRaw = Array("Google".utf8)
        inner.append(contentsOf: [0x1a, UInt8(issuerRaw.count)] + issuerRaw)
        inner.append(contentsOf: [0x30, 0x02])
        var outer: [UInt8] = [0x0a, UInt8(inner.count)]
        outer.append(contentsOf: inner)
        let b64 = Data(outer).base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let migrated = try TwoFactorService.parseImportInput("otpauth-migration://offline?data=\(b64)")
        XCTAssertEqual(migrated.count, 1)
        XCTAssertEqual(migrated[0].label, "carol@gmail.com")
        XCTAssertEqual(migrated[0].issuer, "Google")
        XCTAssertEqual(migrated[0].secret, TwoFactorService.encodeBase32(Data(secretRaw)))
    }

    func testAntigravityPluginURLStrategyScanAndSafeConfigToggle() throws {
        // 1. GitHub URL normalization
        XCTAssertEqual(
            AntigravityPluginService.normalizeGitHubRepoURL("WhiteBr1ck/agy-powertools"),
            "https://github.com/WhiteBr1ck/agy-powertools"
        )
        XCTAssertEqual(
            AntigravityPluginService.normalizeGitHubRepoURL("git+https://github.com/RMvdesi/obsidian-prism.git"),
            "https://github.com/RMvdesi/obsidian-prism"
        )
        XCTAssertNil(AntigravityPluginService.normalizeGitHubRepoURL("not a url"))

        // 2. Strategy detection + isolated scan + non-destructive config.json toggle
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("agy-plugin-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let pluginsDir = tmp.appendingPathComponent("plugins", isDirectory: true)
        let p1 = pluginsDir.appendingPathComponent("agy-powertools", isDirectory: true)
        let p2 = pluginsDir.appendingPathComponent("obsidian-prism", isDirectory: true)
        let p3 = pluginsDir.appendingPathComponent("simple-plugin", isDirectory: true)
        try FileManager.default.createDirectory(at: p1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: p2.appendingPathComponent("tools", isDirectory: true), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: p3, withIntermediateDirectories: true)

        try "#!/bin/sh\n".write(to: p1.appendingPathComponent("install.sh"), atomically: true, encoding: .utf8)
        try #"{"name":"agy-powertools","displayName":"Agy Powertools","version":"2.19.20"}"#.write(
            to: p1.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8
        )
        try "console.log('ok')".write(to: p2.appendingPathComponent("tools/install-plugin.cjs"), atomically: true, encoding: .utf8)
        try #"{"name":"obsidian-prism","displayName":"Obsidian Prism","version":"1.0.8"}"#.write(
            to: p2.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8
        )
        try #"{"name":"simple-plugin","displayName":"Simple Plugin","version":"0.1.0"}"#.write(
            to: p3.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8
        )

        XCTAssertEqual(AntigravityPluginService.detectInstallStrategy(in: p1), .shellInstallScript(p1.appendingPathComponent("install.sh").path))
        XCTAssertEqual(AntigravityPluginService.detectInstallStrategy(in: p2), .nodeInstallPluginScript(p2.appendingPathComponent("tools/install-plugin.cjs").path))
        XCTAssertEqual(AntigravityPluginService.detectInstallStrategy(in: p3), .directPluginCopy(pluginId: "simple-plugin"))

        let configURL = tmp.appendingPathComponent("config.json")
        let initialConfig: [String: Any] = [
            "plugins": ["agy-powertools": ["enabled": true], "swarm": ["enabled": true]],
            "sidecars": ["agy-powertools/inspector": ["schemaVersion": 1]],
            "userSettings": ["themeMode": "THEME_MODE_DARK"]
        ]
        try AntigravityPluginService.saveConfigDictionary(initialConfig, to: configURL)

        let scanned = AntigravityPluginService.scanInstalledPlugins(pluginsDir: pluginsDir, configURL: configURL, launchAgentsDir: tmp)
        XCTAssertEqual(scanned.count, 3)
        XCTAssertEqual(scanned.first(where: { $0.id == "agy-powertools" })?.sidecarKeys, ["agy-powertools/inspector"])

        try AntigravityPluginService.setPluginEnabled(pluginId: "agy-powertools", enabled: false, configURL: configURL)
        let after = AntigravityPluginService.loadConfigDictionary(at: configURL)
        let pluginsAfter = after["plugins"] as? [String: [String: Any]]
        let userSettingsAfter = after["userSettings"] as? [String: Any]
        XCTAssertEqual(pluginsAfter?["agy-powertools"]?["enabled"] as? Bool, false)
        XCTAssertEqual(pluginsAfter?["swarm"]?["enabled"] as? Bool, true)
        XCTAssertEqual(userSettingsAfter?["themeMode"] as? String, "THEME_MODE_DARK")
    }

    func testAppUpdateSemVerChecksumAndReleaseJSONParsing() throws {
        XCTAssertEqual(AppUpdateService.compareVersions("1.0.0", "1.0.1"), .orderedAscending)
        XCTAssertEqual(AppUpdateService.compareVersions("v1.2.0", "v1.10.0"), .orderedAscending)
        XCTAssertEqual(AppUpdateService.compareVersions("v1.1.0", "1.1.0"), .orderedSame)
        XCTAssertEqual(AppUpdateService.compareVersions("2.0.0", "1.9.9"), .orderedDescending)

        let sums = """
        da09cd47a12d8e7ac2e20fbacbe807a2c9c675bd496348b5f9b0c962211c5641  HakimiAccountManager-v1.1.0-macos-arm64.dmg
        F4B70FE07B2D0B11F306D4FF92CDB95F226DDDC452FD4F63BC7878EA8B133C44  HakimiAccountManager-v1.1.0-macos-arm64.zip
        """
        XCTAssertEqual(
            AppUpdateService.parseSHA256Checksum(from: sums, matchingFileName: "HakimiAccountManager-v1.1.0-macos-arm64.zip"),
            "f4b70fe07b2d0b11f306d4ff92cdb95f226dddc452fd4f63bc7878ea8b133c44"
        )
        XCTAssertNil(AppUpdateService.parseSHA256Checksum(from: sums, matchingFileName: "missing.zip"))

        let json = """
        {
          "tag_name": "v1.1.0",
          "name": "v1.1.0 — 哈基米账号管理助手",
          "body": "新增应用内一键在线更新与 GitHub Actions 自动发版。",
          "published_at": "2026-12-07T02:21:00Z",
          "html_url": "https://github.com/xaiojie/hakimi-account-manager/releases/tag/v1.1.0",
          "assets": [
            {
              "name": "HakimiAccountManager-v1.1.0-macos-arm64.zip",
              "size": 3250000,
              "browser_download_url": "https://example.com/app.zip"
            },
            {
              "name": "SHA256SUMS.txt",
              "size": 220,
              "browser_download_url": "https://example.com/SHA256SUMS.txt"
            }
          ]
        }
        """
        let release = try AppUpdateService.parseGitHubReleaseJSON(Data(json.utf8))
        XCTAssertEqual(release.version, "1.1.0")
        XCTAssertEqual(release.zipFileName, "HakimiAccountManager-v1.1.0-macos-arm64.zip")
        XCTAssertEqual(release.sha256URL, "https://example.com/SHA256SUMS.txt")

        // Rate-limit-free web redirect & SHA256SUMS asset extraction
        let tagURL = URL(string: "https://github.com/xaiojie/hakimi-account-manager/releases/tag/v1.4.1")!
        XCTAssertEqual(AppUpdateService.parseTagFromReleaseURL(tagURL), "v1.4.1")
        XCTAssertNil(AppUpdateService.parseTagFromReleaseURL(URL(string: "https://github.com/xaiojie/hakimi-account-manager/releases/latest")!))

        let unifiedSums = """
        aaaa1111  HakimiAccountManager-v1.4.1-windows-x64-portable.zip
        bbbb2222  HakimiAccountManager-v1.4.1-macos-arm64.zip
        cccc3333  HakimiAccountManager-v1.4.1-windows-x64-setup.exe
        """
        XCTAssertEqual(
            AppUpdateService.parseMacOSZipFileName(fromSHA256Sums: unifiedSums),
            "HakimiAccountManager-v1.4.1-macos-arm64.zip"
        )
    }

    func testQuotaAdvisorRecommendsHealthiestFullAccount() {
        let token = TokenInfo(accessToken: "a", refreshToken: "r")
        func makeQuota(claude: Int, gemini: Int, forbidden: Bool = false) -> QuotaSnapshot {
            QuotaSnapshot(
                groups: [
                    QuotaGroup(name: "Claude", buckets: [QuotaBucket(id: "c5", displayName: "Claude", window: "5h", percentage: claude, remainingFraction: Double(claude) / 100.0)]),
                    QuotaGroup(name: "Gemini", buckets: [QuotaBucket(id: "g5", displayName: "Gemini", window: "5h", percentage: gemini, remainingFraction: Double(gemini) / 100.0)])
                ],
                isForbidden: forbidden
            )
        }

        let current = AntigravityAccount(id: "acc-1", email: "cur@example.com", token: token, quota: makeQuota(claude: 8, gemini: 50))
        let banned = AntigravityAccount(id: "acc-2", email: "ban@example.com", token: token, quota: makeQuota(claude: 100, gemini: 100, forbidden: true))
        let disabled = AntigravityAccount(id: "acc-3", email: "dis@example.com", token: token, quota: makeQuota(claude: 100, gemini: 100), disabled: true)
        let partial = AntigravityAccount(id: "acc-4", email: "part@example.com", token: token, quota: makeQuota(claude: 65, gemini: 80))
        let full = AntigravityAccount(id: "acc-5", email: "full@example.com", notes: "满血主力", token: token, quota: makeQuota(claude: 100, gemini: 100), subscriptionTier: "PRO")

        let best = QuotaAdvisor.recommendBestAccount(
            accounts: [current, banned, disabled, partial, full],
            excludingAccountId: current.id
        )
        XCTAssertEqual(best?.account.id, "acc-5")
        XCTAssertEqual(best?.minPercentage, 100)
        XCTAssertTrue(best?.shortSummary.contains("满血主力") == true)
    }

    func testQuotaAdvisorDetectsLowQuotaAndResetAlerts() {
        let token = TokenInfo(accessToken: "a", refreshToken: "r")
        let account = AntigravityAccount(id: "acc-1", email: "u@example.com", notes: "主力", token: token)

        let prev = QuotaSnapshot(groups: [
            QuotaGroup(name: "Claude", buckets: [
                QuotaBucket(id: "c5", displayName: "Claude", window: "5h", percentage: 25, remainingFraction: 0.25)
            ]),
            QuotaGroup(name: "Gemini", buckets: [
                QuotaBucket(id: "g5", displayName: "Gemini", window: "5h", percentage: 15, remainingFraction: 0.15)
            ])
        ])
        let next = QuotaSnapshot(groups: [
            QuotaGroup(name: "Claude", buckets: [
                QuotaBucket(id: "c5", displayName: "Claude", window: "5h", percentage: 8, remainingFraction: 0.08)
            ]),
            QuotaGroup(name: "Gemini", buckets: [
                QuotaBucket(id: "g5", displayName: "Gemini", window: "5h", percentage: 100, remainingFraction: 1.0)
            ])
        ])

        let events = QuotaAdvisor.detectAlerts(
            account: account,
            previous: prev,
            current: next,
            thresholdPercent: 10,
            isCurrentAccount: true
        )
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events.contains(where: { $0.kind == .lowQuota && $0.bucketLabel.contains("Claude") }))
        XCTAssertTrue(events.contains(where: { $0.kind == .quotaReset && $0.bucketLabel.contains("Gemini") }))

        // Staying low on subsequent refresh should not spam low-quota again
        let secondEvents = QuotaAdvisor.detectAlerts(
            account: account,
            previous: next,
            current: next,
            thresholdPercent: 10,
            isCurrentAccount: true
        )
        XCTAssertTrue(secondEvents.isEmpty)
    }

    func testProxyExitCheckParsesProvidersAndFlagsRestrictedRegions() {
        let usJSON = """
        {
          "success": true,
          "ip": "45.76.12.34",
          "country": "United States",
          "country_code": "US",
          "city": "Los Angeles",
          "connection": { "isp": "Choopa LLC" }
        }
        """
        let usInfo = ProxyExitCheckService.parseExitJSON(Data(usJSON.utf8), latencyMs: 162)
        XCTAssertNotNil(usInfo)
        XCTAssertEqual(usInfo?.ip, "45.76.12.34")
        XCTAssertEqual(usInfo?.countryCode, "US")
        XCTAssertEqual(usInfo?.flagEmoji, "🇺🇸")
        XCTAssertEqual(usInfo?.isp, "Choopa LLC")
        XCTAssertEqual(usInfo?.isRestrictedRegion, false)

        let hkJSON = """
        {
          "ip": "103.10.20.30",
          "country": "Hong Kong",
          "country_code": "HK",
          "organization": "Example HK ISP"
        }
        """
        let hkInfo = ProxyExitCheckService.parseExitJSON(Data(hkJSON.utf8), latencyMs: 42)
        XCTAssertEqual(hkInfo?.flagEmoji, "🇭🇰")
        XCTAssertEqual(hkInfo?.isRestrictedRegion, true)
    }

    func testProxyFailoverAdvisorPrioritizesSameGroupAndRegion() {
        let source = MihomoProxySource(
            name: "测试订阅",
            kind: .subscription,
            rawConfigText: "",
            nodes: [
                MihomoNode(name: "美国分组", protocolType: "select", isGroup: true, members: ["美国01", "美国02", "美国03"]),
                MihomoNode(name: "美国01", protocolType: "vless", delayMs: -1),
                MihomoNode(name: "美国02", protocolType: "vless", delayMs: 210),
                MihomoNode(name: "美国03", protocolType: "vless", delayMs: 125),
                MihomoNode(name: "日本01", protocolType: "vless", delayMs: 65)
            ]
        )

        let candidates = ProxyFailoverAdvisor.candidateReplacementNodes(in: source, replacing: "美国01", limit: 4)
        XCTAssertFalse(candidates.contains(where: { $0.name == "美国01" }))
        // Same group siblings appear first
        XCTAssertEqual(Set(candidates.prefix(2).map { $0.name }), Set(["美国02", "美国03"]))

        // Fastest healthy among same-group candidates
        let fastestSibling = ProxyFailoverAdvisor.pickFastestHealthyNode(from: Array(candidates.prefix(2)))
        XCTAssertEqual(fastestSibling?.name, "美国03")
    }

    func testFixedPortLocalProxyRouterBindConflictAndStop() throws {
        let router = LocalProxyRouter()
        defer { router.shutdownAll() }

        let fixedPort: UInt16 = 48917
        let bound = try router.ensureFixedPortEntry(
            routeKey: "portmap:test-1",
            fixedPort: fixedPort,
            upstream: .directTarget,
            upstreamLabel: "测试节点"
        )
        XCTAssertEqual(bound, fixedPort)
        XCTAssertEqual(router.stats(for: "portmap:test-1")?.isListening, true)

        // Same routeKey + same port hot-swaps cleanly
        let reused = try router.ensureFixedPortEntry(
            routeKey: "portmap:test-1",
            fixedPort: fixedPort,
            upstream: .directTarget,
            upstreamLabel: "测试节点2"
        )
        XCTAssertEqual(reused, fixedPort)
        XCTAssertEqual(router.stats(for: "portmap:test-1")?.upstreamLabel, "测试节点2")

        // Different routeKey requesting the same fixedPort must fail cleanly instead of silently drifting
        XCTAssertThrowsError(
            try router.ensureFixedPortEntry(
                routeKey: "portmap:test-2",
                fixedPort: fixedPort,
                upstream: .directTarget,
                upstreamLabel: "冲突节点"
            )
        )

        // Stopping route frees the fixed port for reuse
        router.stopRoute(routeKey: "portmap:test-1")
        XCTAssertNil(router.stats(for: "portmap:test-1"))

        let rebound = try router.ensureFixedPortEntry(
            routeKey: "portmap:test-2",
            fixedPort: fixedPort,
            upstream: .directTarget,
            upstreamLabel: "重新绑定"
        )
        XCTAssertEqual(rebound, fixedPort)

        let mapping = LocalProxyPortMapping(sourceId: UUID(), nodeName: "美国一", port: 18001, label: "比特窗口1")
        XCTAssertEqual(mapping.socks5URL, "socks5://127.0.0.1:18001")
        XCTAssertEqual(mapping.httpURL, "http://127.0.0.1:18001")
    }

    func testPortableAccountTransferBundleEncodeAndDecode() throws {
        let token = TokenInfo(accessToken: "acc", refreshToken: "ref")
        let a1 = AntigravityAccount(id: "id-1", email: "one@gmail.com", notes: "大号", token: token)
        let a2 = AntigravityAccount(id: "id-2", email: "two@gmail.com", notes: "小号", token: token)
        let tfa1 = TwoFactorEntry(issuer: "Google", label: "one@gmail.com", secret: "JBSWY3DPEHPK3PXP", linkedAccountId: "id-1")
        let tfa2 = TwoFactorEntry(issuer: "Google", label: "other@gmail.com", secret: "GEZDGNBVGY3TQOJQ")

        // Batch export only a1 -> should include tfa1 but NOT unrelated tfa2
        let data = try AccountStore.encodeTransferBundle(accounts: [a1], twoFactorItems: [tfa1, tfa2])
        let decoded = try AccountStore.decodeTransferBundle(from: data)
        XCTAssertEqual(decoded.accounts.count, 1)
        XCTAssertEqual(decoded.accounts.first?.email, "one@gmail.com")
        XCTAssertEqual(decoded.twoFactorItems.count, 1)
        XCTAssertEqual(decoded.twoFactorItems.first?.secret, "JBSWY3DPEHPK3PXP")

        // Also supports decoding plain [AntigravityAccount] array
        let plainData = try JSONEncoder().encode([a1, a2])
        let decodedPlain = try AccountStore.decodeTransferBundle(from: plainData)
        XCTAssertEqual(decodedPlain.accounts.count, 2)
    }

    func testGlobalProxyMasterSwitchOffBypassesAllProxyInjection() async throws {
        let preset = ProxyPreset(name: "节点A", url: "socks5://127.0.0.1:7891")
        let settings = AppSettings(
            globalProxyURL: "http://127.0.0.1:7890",
            proxyPresets: [preset],
            proxyEnabled: false
        )
        let accPreset = AntigravityAccount(
            id: "p1",
            email: "a@gmail.com",
            token: TokenInfo(accessToken: "a", refreshToken: "r"),
            proxyConfig: AccountProxyConfig(mode: .preset, presetId: preset.id)
        )
        let accCustom = AntigravityAccount(
            id: "p2",
            email: "b@gmail.com",
            token: TokenInfo(accessToken: "a", refreshToken: "r"),
            proxyConfig: AccountProxyConfig(mode: .custom, customURL: "http://127.0.0.1:9999")
        )

        XCTAssertEqual(ProxyResolver.resolve(account: accPreset, settings: settings), .followSystem)
        XCTAssertEqual(ProxyResolver.resolve(account: accCustom, settings: settings), .followSystem)
        let live1 = try await ProxyResolver.resolveLive(account: accPreset, settings: settings, mihomoBinaryPath: nil)
        let liveGlobal = try await ProxyResolver.resolveGlobalLive(settings: settings, mihomoBinaryPath: nil)
        XCTAssertEqual(live1, .followSystem)
        XCTAssertEqual(liveGlobal, .followSystem)
        XCTAssertTrue(ProxyResolver.environmentPairs(for: live1).isEmpty)
        XCTAssertTrue(ProxyResolver.desktopLaunchArgs(for: live1).isEmpty)
        XCTAssertEqual(ProxyResolver.displayBadge(for: accPreset, settings: settings), "代理已关闭（不走代理）")
    }

    func testUnifiedCLIOAuthParsingAndIsolatedCredentialLayout() throws {
        let fullURL = "https://accounts.google.com/o/oauth2/auth?access_type=offline&client_id=884354919052-36trc1jjb3tguiac32ov6cod268c5blh.apps.googleusercontent.com&code_challenge=abc&code_challenge_method=S256&prompt=consent&redirect_uri=https%3A%2F%2Fantigravity.google%2Foauth-callback&response_type=code&scope=https%3A%2F%2Fwww.googleapis.com%2Fauth%2Fflexible-api&state=xyz"
        let partialOutput = "Open this URL:\n  " + String(fullURL.dropLast(12))
        XCTAssertNil(GoogleOAuthService.extractCompleteAuthURL(from: partialOutput, reachedEOF: false))

        let completeOutput = "Open this URL:\n  \(fullURL)\n\nPaste code:"
        XCTAssertEqual(
            GoogleOAuthService.extractCompleteAuthURL(from: completeOutput, reachedEOF: false)?.absoluteString,
            fullURL
        )

        XCTAssertEqual(
            GoogleOAuthService.parseStatusEmail(from: "Signed in as nymhs8je@gmail.com (Google OAuth).\n"),
            "nymhs8je@gmail.com"
        )
        XCTAssertNil(GoogleOAuthService.parseStatusEmail(from: "Not signed in"))

        let rawTokenJSON = """
        {
          "token": {
            "access_token": "ya29.unified",
            "refresh_token": "1//unified-refresh",
            "token_type": "Bearer",
            "expiry": "2099-01-02T03:04:05Z"
          },
          "auth_method": "consumer",
          "unified": true,
          "id_token_email": "nymhs8je@gmail.com"
        }
        """
        let (parsedToken, parsedEmail) = try GoogleOAuthService.parseCLITokenFileJSON(
            Data(rawTokenJSON.utf8),
            fromUnifiedFile: true
        )
        XCTAssertEqual(parsedEmail, "nymhs8je@gmail.com")
        XCTAssertTrue(parsedToken.isUnifiedOAuth)
        XCTAssertEqual(parsedToken.oauthClientKey, TokenInfo.unifiedOAuthClientKey)
        XCTAssertEqual(parsedToken.grantedScopes, TokenInfo.flexibleAPIScope)

        let unifiedAccount = AntigravityAccount(email: "nymhs8je@gmail.com", token: parsedToken)
        let payloadJSON = try AntigravityCredentialService.buildCredentialPayloadJSON(for: unifiedAccount, includeEmailHint: false)
        XCTAssertTrue(payloadJSON.contains("\"unified\":true"))

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("agylite-unified-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let writtenFile = try AntigravityCredentialService.writeIsolatedCLIProfile(for: unifiedAccount, into: tmpDir)
        XCTAssertEqual(writtenFile.lastPathComponent, "antigravity-oauth-token-unified")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmpDir.appendingPathComponent("antigravity-oauth-token-unified-session").path))
    }

    func testTokenUsageProtobufDecodingNoDoubleCountingAndFormatting() throws {
        // Helper to encode protobuf varint and length-delimited fields
        func varint(_ v: UInt64) -> [UInt8] {
            var n = v
            var out: [UInt8] = []
            repeat {
                var byte = UInt8(n & 0x7F)
                n >>= 7
                if n != 0 { byte |= 0x80 }
                out.append(byte)
            } while n != 0
            return out
        }
        func fieldVarint(_ num: UInt64, _ val: UInt64) -> [UInt8] {
            varint((num << 3) | 0) + varint(val)
        }
        func fieldBytes(_ num: UInt64, _ bytes: [UInt8]) -> [UInt8] {
            varint((num << 3) | 2) + varint(UInt64(bytes.count)) + bytes
        }

        // Case A: explicit f10 responseOutput + f9 thinking + f3 combined -> MUST NOT double count f3!
        let usageA =
            fieldVarint(1, 300) // modelEnum
            + fieldVarint(2, 1_000) // input
            + fieldVarint(3, 500) // combined thinking+output
            + fieldVarint(4, 120) // cacheWrite
            + fieldVarint(5, 9_000) // cacheRead
            + fieldVarint(9, 200) // thinking
            + fieldVarint(10, 300) // explicit responseOutput

        let parsedA = AntigravityProtobufDecoder.parseUsage(Data(usageA))
        XCTAssertNotNil(parsedA)
        XCTAssertEqual(parsedA?.inputTokens, 1_000)
        XCTAssertEqual(parsedA?.thinkingTokens, 200)
        XCTAssertEqual(parsedA?.outputTokens, 300)
        XCTAssertEqual(parsedA?.cacheWriteTokens, 120)
        XCTAssertEqual(parsedA?.cacheReadTokens, 9_000)
        XCTAssertEqual(parsedA?.totalTokens, 10_620)

        // Case B: missing f10 -> fallback output = max(0, f3 - f9)
        let usageB =
            fieldVarint(2, 500)
            + fieldVarint(3, 450)
            + fieldVarint(9, 150)
        let parsedB = AntigravityProtobufDecoder.parseUsage(Data(usageB))
        XCTAssertEqual(parsedB?.thinkingTokens, 150)
        XCTAssertEqual(parsedB?.outputTokens, 300)
        XCTAssertEqual(parsedB?.totalTokens, 950)

        // Case C: gen_metadata wrapping inner (f3=model, f4=usage, f19=modelStr) + f2=stepIndices
        let inner =
            fieldVarint(3, 300)
            + fieldBytes(4, usageA)
            + fieldBytes(19, Array("gemini-2.5-pro".utf8))
        let genMeta = fieldBytes(1, inner) + fieldVarint(2, 7)
        let parsedGen = AntigravityProtobufDecoder.parseGenMetadata(Data(genMeta))
        XCTAssertEqual(parsedGen.responseModel, "gemini-2.5-pro")
        XCTAssertEqual(parsedGen.stepIndices, [7])
        XCTAssertEqual(parsedGen.usage?.totalTokens, 10_620)

        // Compact Chinese number formatter
        XCTAssertEqual(TokenUsageFormatter.formatCompactChinese(850), "850")
        XCTAssertEqual(TokenUsageFormatter.formatCompactChinese(2_866_000), "286.6 万")
        XCTAssertEqual(TokenUsageFormatter.formatCompactChinese(1_757_000_000), "17.57 亿")
    }

    func testTokenUsageDashboardAggregationFromTranscriptJSONL() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("agylite-usage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let desktopRoot = tmp.appendingPathComponent("antigravity", isDirectory: true)
        let cliRoot = tmp.appendingPathComponent("antigravity-cli", isDirectory: true)
        let desktopLogDir = desktopRoot.appendingPathComponent("brain/conv-desktop-1/.system_generated/logs", isDirectory: true)
        let cliLogDir = cliRoot.appendingPathComponent("brain/conv-cli-1/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: desktopLogDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cliLogDir, withIntermediateDirectories: true)

        let nowIso = ISO8601DateFormatter().string(from: Date())
        let desktopLine = #"{"timestamp":"\#(nowIso)","model":"claude-sonnet-4-5","usage":{"input_tokens":1000,"output_tokens":500,"thinking_tokens":200,"cache_read_input_tokens":9000,"cache_creation_input_tokens":100}}"#
        let cliLine = #"{"timestamp":"\#(nowIso)","model":"gemini-2.5-pro","usage":{"promptTokenCount":400,"candidatesTokenCount":300,"thoughtsTokenCount":100,"cachedContentTokenCount":600}}"#
        try (desktopLine + "\n").write(to: desktopLogDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)
        try (cliLine + "\n").write(to: cliLogDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let service = LocalTokenUsageService()
        let allSnap = service.buildDashboard(range: .thirtyDays, sourceFilter: .all, granularity: .day, forceRescan: true, desktopRoot: desktopRoot, cliRoot: cliRoot)
        XCTAssertEqual(allSnap.totals.turnCount, 2)
        XCTAssertEqual(allSnap.conversationCount, 2)
        XCTAssertEqual(allSnap.totals.inputTokens, 1_400)
        XCTAssertEqual(allSnap.totals.thinkingTokens, 300)
        XCTAssertEqual(allSnap.totals.outputTokens, 800)
        XCTAssertEqual(allSnap.totals.cacheReadTokens, 9_600)
        XCTAssertEqual(allSnap.totals.cacheWriteTokens, 100)
        XCTAssertEqual(allSnap.totals.totalTokens, 12_200)
        XCTAssertEqual(allSnap.byModel.count, 2)
        XCTAssertEqual(allSnap.heatmap.count, 16 * 7)

        let cliOnly = service.buildDashboard(range: .thirtyDays, sourceFilter: .cli, granularity: .day, forceRescan: true, desktopRoot: desktopRoot, cliRoot: cliRoot)
        XCTAssertEqual(cliOnly.totals.turnCount, 1)
        XCTAssertEqual(cliOnly.totals.inputTokens, 400)
    }

    func testClientVersionSemVerAndIsolatedCLILaunchCommand() throws {
        XCTAssertEqual(AntigravityLauncherService.parseSemVer(from: "agy version v1.5.32 (build 123)"), "1.5.32")
        XCTAssertEqual(AntigravityLauncherService.compareVersion("1.5.27", "1.5.28"), .orderedAscending)
        XCTAssertEqual(AntigravityLauncherService.compareVersion("1.5.28", "1.5.28"), .orderedSame)
        XCTAssertEqual(AntigravityLauncherService.compareVersion("1.5.32", "1.5.28"), .orderedDescending)

        let oldStatus = ClientVersionStatus(desktopInstalled: true, desktopVersion: "2.42.0", cliInstalled: true, cliVersion: "1.5.25")
        XCTAssertTrue(oldStatus.cliNeedsUpgrade)
        let okStatus = ClientVersionStatus(desktopInstalled: true, desktopVersion: "2.42.0", cliInstalled: true, cliVersion: "1.5.32")
        XCTAssertFalse(okStatus.cliNeedsUpgrade)

        let tmpCLI = FileManager.default.temporaryDirectory.appendingPathComponent("fake-agy-\(UUID().uuidString)")
        try "#!/bin/sh\necho ok\n".write(to: tmpCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tmpCLI.path)
        defer { try? FileManager.default.removeItem(at: tmpCLI) }

        let token = TokenInfo(
            accessToken: "ya29.iso",
            refreshToken: "1//iso",
            grantedScopes: TokenInfo.flexibleAPIScope,
            oauthClientKey: TokenInfo.unifiedOAuthClientKey
        )
        let acc = AntigravityAccount(id: "iso-test-acc", email: "iso@gmail.com", token: token)
        defer {
            try? FileManager.default.removeItem(at: AntigravityLauncherService.isolatedCLIProfileDirectory(for: acc.id))
        }

        let cmd = try AntigravityLauncherService.buildIsolatedCLILaunchCommand(
            account: acc,
            cliPath: tmpCLI.path,
            workingDirectory: "",
            proxy: .proxyURL("http://127.0.0.1:48889")
        )
        XCTAssertTrue(cmd.contains("HOME="))
        XCTAssertTrue(cmd.contains("GEMINI_HOME="))
        XCTAssertTrue(cmd.contains("AGY_CLI_FORCE_FILE_TOKEN_STORAGE='1'"))
        XCTAssertTrue(cmd.contains("https_proxy='http://127.0.0.1:48889'"))
        XCTAssertTrue(cmd.contains("http_proxy='http://127.0.0.1:48889'") || cmd.contains("http_proxy='socks5h://127.0.0.1:48889'"))

        let profileDir = AntigravityLauncherService.isolatedCLIProfileDirectory(for: acc.id)
        let cliCredsDir = profileDir.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cliCredsDir.appendingPathComponent("antigravity-oauth-token-unified").path))
    }
}
