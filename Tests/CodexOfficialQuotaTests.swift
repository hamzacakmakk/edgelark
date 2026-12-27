import XCTest
@testable import Edgelark

/// Codex resmî kota yolu: `auth.json` çözümleme, `/wham/usage` istemcisi
/// (`URLProtocol` ile taklit) ve sağlayıcının resmî/yedek seçimi.
/// Gerçek `~/.codex/auth.json` okunmaz, gerçek uca gidilmez; JWT'ler sahtedir.
nonisolated final class CodexOfficialQuotaTests: XCTestCase {

    // MARK: - Sahte veriler

    /// Base64URL gövdeli, imzasız sahte JWT.
    static func jwt(_ claims: [String: Any]) -> String {
        let payload = try! JSONSerialization.data(withJSONObject: claims)
        let body = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "eyJhbGciOiJSUzI1NiJ9.\(body).SAHTE"
    }

    /// Bu makinedeki `auth.json`'ın **şekli** (anahtar adları gerçek, değerler sahte).
    static func authJSON(expiresAt: Date?, accessToken: String? = nil, apiKeyOnly: Bool = false) -> Data {
        var access: [String: Any] = ["sub": "user-1", "https://api.openai.com/auth": ["chatgpt_account_id": "acct-1"]]
        if let expiresAt { access["exp"] = expiresAt.timeIntervalSince1970 }
        let identity: [String: Any] = [
            "email": "test@example.com",
            "https://api.openai.com/auth": ["chatgpt_plan_type": "plus", "chatgpt_account_id": "acct-1"],
        ]
        var root: [String: Any] = ["auth_mode": apiKeyOnly ? "apikey" : "chatgpt", "last_refresh": "2026-09-21T10:00:00Z"]
        if apiKeyOnly {
            root["OPENAI_API_KEY"] = "sk-SAHTE"
            root["tokens"] = NSNull()
        } else {
            root["OPENAI_API_KEY"] = NSNull()
            root["tokens"] = [
                "access_token": accessToken ?? jwt(access),
                "account_id": "acct-1",
                "id_token": jwt(identity),
                "refresh_token": "rt-SAHTE",
            ]
        }
        return try! JSONSerialization.data(withJSONObject: root)
    }

    /// `/wham/usage` yanıtı.
    static let usageJSON = """
    {"plan_type":"plus","rate_limit":{"allowed":true,"limit_reached":false,\
    "primary_window":{"used_percent":45.0,"limit_window_seconds":18000,\
    "reset_after_seconds":3600,"reset_at":1789140954},\
    "secondary_window":{"used_percent":34.0,"limit_window_seconds":604800,\
    "reset_after_seconds":100000,"reset_at":1789605651}},\
    "additional_rate_limits":[{"limit_name":"Spark","rate_limit":{"primary_window":{"used_percent":99.0,"limit_window_seconds":18000}}}],\
    "code_review_rate_limit":{"primary_window":{"used_percent":12.0,"limit_window_seconds":18000}}}
    """

    /// Gerçek `event_msg`/`token_count` satırı (ProviderParsingTests ile aynı).
    static let rolloutTokenCountLine = """
    {"timestamp":"2026-09-11T15:06:14.031Z","ordinal":18,"type":"event_msg",\
    "payload":{"type":"token_count","rate_limits":{"limit_id":"codex",\
    "primary":{"used_percent":87.0,"window_minutes":300,"resets_at":1789140954},\
    "secondary":{"used_percent":29.0,"window_minutes":10080,"resets_at":1789605651},\
    "credits":{"has_credits":false,"unlimited":false,"balance":"0"}}}}
    """

    // MARK: - Kimlik bilgisi

    func testCredentialDecodeReadsTokensAndClaims() throws {
        let expires = Date(timeIntervalSince1970: 1_789_992_000)
        let credentials = try CodexCredentialParsing.decode(Self.authJSON(expiresAt: expires))
        XCTAssertEqual(credentials.accountID, "acct-1")
        XCTAssertTrue(credentials.accessToken.hasPrefix("eyJ"))
        XCTAssertEqual(credentials.expiresAt, expires)
        XCTAssertEqual(credentials.planType, "plus")
        XCTAssertEqual(credentials.email, "test@example.com")
        XCTAssertFalse(credentials.isExpired(at: expires.addingTimeInterval(-1)))
        XCTAssertTrue(credentials.isExpired(at: expires))
    }

    func testCredentialDecodeDistinguishesModes() {
        XCTAssertThrowsError(try CodexCredentialParsing.decode(Self.authJSON(expiresAt: nil, apiKeyOnly: true))) {
            XCTAssertEqual($0 as? CodexCredentialError, .apiKeyOnly)
        }
        XCTAssertThrowsError(try CodexCredentialParsing.decode(Data("{}".utf8))) {
            XCTAssertEqual($0 as? CodexCredentialError, .signedOut)
        }
        XCTAssertThrowsError(try CodexCredentialParsing.decode(Data("çöp".utf8))) {
            XCTAssertEqual($0 as? CodexCredentialError, .malformed)
        }
        // `exp` iddiası olmayan belirteç süresiz sayılır; sunucu karar verir.
        let opaque = try? CodexCredentialParsing.decode(Self.authJSON(expiresAt: nil, accessToken: "opak-belirtec"))
        XCTAssertNil(opaque?.expiresAt)
        XCTAssertEqual(opaque?.isExpired(), false)
    }

    func testJWTClaimsDecodeBase64URLWithoutPadding() {
        let claims = CodexCredentialParsing.jwtClaims(Self.jwt(["exp": 1_789_992_000, "x": "ç~?"]))
        XCTAssertEqual(claims?["exp"]?.doubleValue, 1_789_992_000)
        XCTAssertEqual(claims?["x"]?.stringValue, "ç~?")
        XCTAssertNil(CodexCredentialParsing.jwtClaims("tek-parça"))
        XCTAssertNil(CodexCredentialParsing.jwtClaims("a.!!!.c"))
    }

    func testCredentialStoreRereadsOnlyWhenFileChanges() throws {
        let directory = try makeTemporaryDirectory()
        let authURL = directory.appendingPathComponent("auth.json")
        try Self.authJSON(expiresAt: .distantFuture, accessToken: Self.jwt(["exp": Date.distantFuture.timeIntervalSince1970, "v": 1])).write(to: authURL)
        let store = CodexCredentialStore(authURL: authURL)

        let first = try store.load()
        // Aynı içerik, aynı mtime: önbellek.
        XCTAssertEqual(try store.load().accessToken, first.accessToken)

        // Codex belirteci döndürdü: dosya yeniden yazıldı (mtime ileri alınır).
        try Self.authJSON(expiresAt: .distantFuture, accessToken: Self.jwt(["exp": Date.distantFuture.timeIntervalSince1970, "v": 2])).write(to: authURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: authURL.path)
        XCTAssertNotEqual(try store.load().accessToken, first.accessToken)

        // Süresi dolmuş belirteç kullanılmaz.
        try Self.authJSON(expiresAt: Date().addingTimeInterval(-1)).write(to: authURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(120)], ofItemAtPath: authURL.path)
        XCTAssertThrowsError(try store.load()) {
            if case .expired = $0 as? CodexCredentialError {} else { XCTFail("expired bekleniyordu: \($0)") }
        }

        XCTAssertThrowsError(try CodexCredentialStore(authURL: directory.appendingPathComponent("yok.json")).load()) {
            XCTAssertEqual($0 as? CodexCredentialError, .notFound)
        }
    }

    func testCredentialErrorHintsAreActionable() {
        for error in [CodexCredentialError.notFound, .apiKeyOnly, .signedOut, .malformed, .expired(.now)] {
            XCTAssertTrue(error.authHint.contains("`codex"), error.authHint)
        }
    }

    // MARK: - Uç yanıtı

    func testUsageParsingReadsMainWindowsOnly() throws {
        let now = Date(timeIntervalSince1970: 1_789_137_354)
        let limits = try CodexOAuthParsing.limits(from: Data(Self.usageJSON.utf8), now: now)
        XCTAssertEqual(limits.map(\.id), ["primary", "secondary"], "Spark ve kod incelemesi halkaya alınmaz")
        XCTAssertEqual(limits[0].window.kind, .rolling5Hours)
        XCTAssertEqual(limits[0].label, "5 saatlik pencere")
        XCTAssertEqual(limits[0].consumption?.ratio, 0.45)
        XCTAssertEqual(limits[0].consumption?.basis, .vendorReported)
        XCTAssertEqual(limits[0].window.resetsAt, Date(timeIntervalSince1970: 1_789_140_954))
        XCTAssertEqual(limits[0].window.duration, 18000)
        XCTAssertEqual(limits[0].window.startedAt, Date(timeIntervalSince1970: 1_789_140_954 - 18000))
        XCTAssertEqual(limits[1].window.kind, .weekly)
        XCTAssertEqual(limits[1].consumption?.ratio, 0.34)
        XCTAssertEqual(CodexOAuthParsing.plan(from: Data(Self.usageJSON.utf8)), "plus")
    }

    func testUsageParsingSurvivesOddShapes() throws {
        let now = Date(timeIntervalSince1970: 1_789_137_354)
        // `reset_at` yok → `reset_after_seconds`; ücretsiz planın 30 günlük penceresi etiketlenir.
        let free = """
        {"plan_type":"free","rate_limit":{"primary_window":{"used_percent":10.0,\
        "limit_window_seconds":2592000,"reset_after_seconds":600},\
        "secondary_window":{"used_percent":null}}}
        """
        let limits = try CodexOAuthParsing.limits(from: Data(free.utf8), now: now)
        XCTAssertEqual(limits.map(\.id), ["primary"], "`used_percent` null olan pencere sıfır diye gösterilmez")
        XCTAssertEqual(limits[0].window.kind, .monthly)
        XCTAssertEqual(limits[0].window.resetsAt, now.addingTimeInterval(600))

        XCTAssertThrowsError(try CodexOAuthParsing.limits(from: Data("[]".utf8), now: now))
        XCTAssertThrowsError(try CodexOAuthParsing.limits(from: Data(#"{"plan_type":"plus"}"#.utf8), now: now)) {
            XCTAssertEqual($0 as? QuotaEndpointError, .noLimits)
        }
        XCTAssertThrowsError(try CodexOAuthParsing.limits(from: Data(#"{"rate_limit":{"primary_window":{}}}"#.utf8), now: now))

        let unknown = CodexOAuthParsing.limit(id: "primary", usedPercent: 5, windowSeconds: 0, resetsAt: nil)
        XCTAssertEqual(unknown.window.kind, .unknown)
        XCTAssertEqual(unknown.label, "oturum penceresi")
        XCTAssertNil(unknown.window.duration)
    }

    func testUsageClientSendsCodexHeaders() async throws {
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }
        let client = CodexOAuthUsageClient(configuration: QuotaMockURLProtocol.configuration())
        let credentials = CodexCredentials(accessToken: "TOKEN", accountID: "acct-1", planType: "pro")

        let (limits, plan) = try await client.fetch(credentials: credentials)
        XCTAssertEqual(limits.count, 2)
        XCTAssertEqual(plan, "plus", "Yanıttaki plan belirteçtekine yeğlenir")

        let request = try XCTUnwrap(QuotaMockURLProtocol.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString, "https://chatgpt.com/backend-api/wham/usage")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer TOKEN")
        XCTAssertEqual(request.value(forHTTPHeaderField: "ChatGPT-Account-Id"), "acct-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache, no-store")
    }

    // MARK: - Sağlayıcı

    private func makeCodexRoot(withRollout: Bool, auth: Data?) throws -> URL {
        let root = try makeTemporaryDirectory()
        if let auth { try auth.write(to: root.appendingPathComponent("auth.json")) }
        guard withRollout else { return root }
        let day = root.appendingPathComponent("sessions/2026/09/21", isDirectory: true)
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        let meta = #"{"timestamp":"2026-09-21T10:00:00.000Z","type":"session_meta","payload":{"id":"t1","cwd":"/tmp/dmv","originator":"codex_cli_rs"}}"#
        try Data((meta + "\n" + Self.rolloutTokenCountLine + "\n").utf8)
            .write(to: day.appendingPathComponent("rollout-2026-09-21T10-00-00-t1.jsonl"))
        return root
    }

    private func makeProvider(root: URL, memory: OfficialQuotaMemory = OfficialQuotaMemory(), clock: @escaping @Sendable () -> Date = { .now }) -> CodexProvider {
        CodexProvider(
            root: root,
            official: CodexOfficialQuota(
                credentials: CodexCredentialStore(authURL: root.appendingPathComponent("auth.json"), clock: clock),
                client: CodexOAuthUsageClient(configuration: QuotaMockURLProtocol.configuration()),
                memory: memory
            ),
            clock: clock
        )
    }

    func testCodexProviderPrefersLiveEndpointOverRollout() async throws {
        let root = try makeCodexRoot(withRollout: true, auth: Self.authJSON(expiresAt: .distantFuture))
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }

        let provider = makeProvider(root: root)
        XCTAssertEqual(provider.fidelity, .official)
        let snapshot = try await provider.fetch()
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.fidelity, .official)
        XCTAssertEqual(snapshot.consumptionRatio, 0.45, "Rollout'taki %87 değil, canlı %45")
        XCTAssertEqual(snapshot.note, "Plan: plus")
        XCTAssertEqual(snapshot.sessions.count, 1, "Oturumlar rollout'tan gelmeye devam eder")
    }

    func testCodexLocalChangeFetchReusesRecentOfficialReading() async throws {
        let root = try makeCodexRoot(withRollout: true, auth: Self.authJSON(expiresAt: .distantFuture))
        let start = Date(timeIntervalSince1970: 1_789_200_000)
        let now = ClockBox(start)
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }

        let provider = makeProvider(root: root, clock: { now.value })
        _ = try await provider.fetch()
        now.value = start.addingTimeInterval(20)
        let watched = try await provider.fetch(trigger: .localChange)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1, "Rollout yazımı uca gitmemeli")
        XCTAssertEqual(watched.fidelity, .official)
        XCTAssertEqual(watched.consumptionRatio, 0.45)
        XCTAssertEqual(watched.sessions.count, 1, "Oturumlar yine yerelden okunur")

        now.value = start.addingTimeInterval(OfficialQuotaMemory.localChangeReuseWindow + 1)
        _ = try await provider.fetch(trigger: .localChange)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 2)
    }

    func testCodexProviderFallsBackToRolloutWhenOfflineWithoutPriorReading() async throws {
        let root = try makeCodexRoot(withRollout: true, auth: Self.authJSON(expiresAt: .distantFuture))
        QuotaMockURLProtocol.uninstall()
        let snapshot = try await makeProvider(root: root).fetch()
        XCTAssertEqual(snapshot.fidelity, .derived)
        XCTAssertEqual(snapshot.consumptionRatio, 0.87, "Rollout'taki gerçek satıcı sayısı gösterilir")
        if case .stale = snapshot.status {} else { XCTFail("Eski rollout eski işaretlenmeli: \(snapshot.status)") }
        XCTAssertTrue(try XCTUnwrap(snapshot.note).contains("Resmî kota alınamadı"))
    }

    func testCodexProviderKeepsLastOfficialReadingWhenOffline() async throws {
        let root = try makeCodexRoot(withRollout: false, auth: Self.authJSON(expiresAt: .distantFuture))
        let first = Date(timeIntervalSince1970: 1_789_200_000)
        let now = ClockBox(first)
        let memory = OfficialQuotaMemory()
        let provider = makeProvider(root: root, memory: memory, clock: { now.value })

        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        let fresh = try await provider.fetch()
        XCTAssertEqual(fresh.status, .ok)
        XCTAssertEqual(fresh.fidelity, .official)
        XCTAssertEqual(fresh.consumptionRatio, 0.45, "Rollout olmasa da resmî kota okunur")

        QuotaMockURLProtocol.uninstall()
        now.value = first.addingTimeInterval(30)
        let offline = try await provider.fetch()
        XCTAssertEqual(offline.status, .stale(since: first))
        XCTAssertEqual(offline.fidelity, .official)
        XCTAssertEqual(offline.limits, fresh.limits)
    }

    func testCodexProviderWithoutRolloutOrOfficialIsEmptyButHonest() async throws {
        let root = try makeCodexRoot(withRollout: false, auth: Self.authJSON(expiresAt: .distantFuture))
        let snapshot = try await CodexProvider(root: root).fetch()
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertTrue(snapshot.limits.isEmpty)
        XCTAssertEqual(snapshot.note, "Henüz oturum kaydı yok.")
    }

    func testCodexProviderApiKeyModeStaysDerivedWithoutError() async throws {
        let root = try makeCodexRoot(withRollout: true, auth: Self.authJSON(expiresAt: nil, apiKeyOnly: true))
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }
        let snapshot = try await makeProvider(root: root).fetch()
        XCTAssertEqual(snapshot.fidelity, .derived)
        XCTAssertNotEqual(snapshot.status, .needsAuth, "API anahtarı geçerli bir moddur, giriş istenmez")
        XCTAssertEqual(snapshot.consumptionRatio, 0.87)
        XCTAssertTrue(QuotaMockURLProtocol.requests.isEmpty)
    }

    func testCodexProviderExpiredTokenNeedsAuthButKeepsSessions() async throws {
        let root = try makeCodexRoot(withRollout: true, auth: Self.authJSON(expiresAt: Date(timeIntervalSinceNow: -60)))
        let snapshot = try await makeProvider(root: root).fetch()
        XCTAssertEqual(snapshot.status, .needsAuth)
        XCTAssertTrue(try XCTUnwrap(snapshot.authHint).contains("`codex"))
        XCTAssertEqual(snapshot.sessions.count, 1)
        XCTAssertTrue(QuotaMockURLProtocol.requests.isEmpty)
    }

    func testCodexProviderRateLimitThrowsThenPauses() async throws {
        let root = try makeCodexRoot(withRollout: true, auth: Self.authJSON(expiresAt: .distantFuture))
        let start = Date(timeIntervalSince1970: 1_789_200_000)
        let now = ClockBox(start)
        let provider = makeProvider(root: root, clock: { now.value })
        QuotaMockURLProtocol.install { _ in .init(status: 429, body: Data(), headers: ["Retry-After": "300"]) }
        defer { QuotaMockURLProtocol.uninstall() }

        do {
            _ = try await provider.fetch()
            XCTFail("429 fırlatmalı")
        } catch ProviderError.rateLimited(let until) {
            XCTAssertEqual(until, start.addingTimeInterval(300))
        }
        now.value = start.addingTimeInterval(60)
        let paused = try await provider.fetch()
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1, "Bekleme sürerken uca gidilmez")
        XCTAssertEqual(paused.fidelity, .derived)
        XCTAssertTrue(try XCTUnwrap(paused.note).contains("hız sınırı"))
    }

    // MARK: - Yardımcılar

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("edgelark-codex-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
