import CryptoKit
import XCTest
@testable import Edgelark

/// Resmî kota yolunun testleri: keychain **sahtesi**, `URLProtocol` ile taklit
/// edilmiş ağ ve mağaza kadansı.
///
/// Gerçek anahtar zincirine ve ağa hiçbir test dokunmaz — gerçek keychain
/// okuması kullanıcıya izin diyaloğu çıkarır, gerçek uç gerçek belirteç ister.
/// JSON örnekleri gerçek kayıtların **şeklini** taşır; değerler sahtedir.
nonisolated final class OfficialQuotaTests: XCTestCase {

    // MARK: - Sahteler

    /// Senaryolu keychain: sonuçlar sırayla tüketilir, sonuncusu tekrar eder.
    nonisolated final class FakeKeychain: KeychainReading, @unchecked Sendable {
        struct Read: Equatable { var services: [String]; var interactive: Bool }

        private let lock = NSLock()
        private var outcomes: [KeychainReadOutcome]
        private(set) var reads: [Read] = []
        var modifiedAt: Date?

        init(_ outcomes: [KeychainReadOutcome], modifiedAt: Date? = Date(timeIntervalSince1970: 1_789_200_000)) {
            self.outcomes = outcomes
            self.modifiedAt = modifiedAt
        }

        func readNewestGenericPassword(services: [String], interactive: Bool) -> KeychainReadOutcome {
            lock.lock(); defer { lock.unlock() }
            reads.append(Read(services: services, interactive: interactive))
            guard let first = outcomes.first else { return .notFound }
            if outcomes.count > 1 { outcomes.removeFirst() }
            return first
        }

        func newestModificationDate(services: [String]) -> Date? {
            lock.lock(); defer { lock.unlock() }
            return modifiedAt
        }

        var readCount: Int { lock.lock(); defer { lock.unlock() }; return reads.count }
        var lastRead: Read? { lock.lock(); defer { lock.unlock() }; return reads.last }
    }

    /// Gerçek keychain kaydının şekli; belirteç değerleri sahte.
    static func credentialData(
        expiresAt: Date,
        token: String = "sk-ant-oat01-SAHTE",
        subscription: String = "max"
    ) -> Data {
        Data("""
        {"claudeAiOauth":{"accessToken":"\(token)","refreshToken":"sk-ant-ort01-SAHTE",\
        "expiresAt":\(Int(expiresAt.timeIntervalSince1970 * 1000)),\
        "scopes":["user:inference","user:profile"],"subscriptionType":"\(subscription)"}}
        """.utf8)
    }

    /// `/api/oauth/usage` yanıtı — `limits[]` ve eski `five_hour`/`seven_day` birlikte.
    static let usageJSON = """
    {"five_hour":{"utilization":42.0,"resets_at":"2026-09-21T15:00:00.000000+00:00"},\
    "seven_day":{"utilization":18.5,"resets_at":"2026-09-25T09:00:00.000000+00:00"},\
    "limits":[\
    {"kind":"weekly_opus","percent":3.0,"resets_at":"2026-09-25T09:00:00.000000+00:00",\
    "scope":{"model":{"display_name":"Opus"}}},\
    {"kind":"session","percent":42.0,"resets_at":"2026-09-21T15:00:00.000000+00:00"},\
    {"kind":"weekly_all","percent":18.5,"resets_at":"2026-09-25T09:00:00.000000+00:00"}]}
    """

    // MARK: - Kimlik bilgisi çözümleme

    func testCredentialDecodeReadsRealShape() throws {
        let expires = Date(timeIntervalSince1970: 1_789_992_000)
        let credentials = try ClaudeCredentialParsing.decode(Self.credentialData(expiresAt: expires))
        XCTAssertEqual(credentials.accessToken, "sk-ant-oat01-SAHTE")
        XCTAssertEqual(credentials.expiresAt, expires)
        XCTAssertEqual(credentials.subscriptionType, "max")
        XCTAssertTrue(credentials.isExpired(at: expires))
        XCTAssertFalse(credentials.isExpired(at: expires.addingTimeInterval(-1)))
    }

    func testCredentialDecodeDistinguishesSignedOutFromMalformed() {
        // Claude Code çıkışta öğeyi boş belirteçle yeniden yazar: bu "çıkış"tır.
        XCTAssertThrowsError(try ClaudeCredentialParsing.decode(Self.credentialData(expiresAt: .distantPast, token: ""))) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .signedOut)
        }
        XCTAssertThrowsError(try ClaudeCredentialParsing.decode(Data("çöp".utf8))) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .malformed)
        }
        XCTAssertThrowsError(try ClaudeCredentialParsing.decode(Data(#"{"baskaBirSey":{}}"#.utf8))) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .malformed)
        }
    }

    func testKeychainServicesForDefaultAndProfile() {
        let home = URL(fileURLWithPath: "/Users/test", isDirectory: true)
        let defaultDirectory = home.appendingPathComponent(".claude", isDirectory: true)
        let defaultServices = ClaudeCredentialParsing.keychainServices(forConfigDirectory: defaultDirectory, home: home)
        let digest = SHA256.hash(data: Data("/Users/test/.claude".utf8))
        let suffix = digest.map { String(format: "%02x", $0) }.joined().prefix(8)
        XCTAssertEqual(defaultServices, ["Claude Code-credentials-\(suffix)", "Claude Code-credentials"])

        let profile = home.appendingPathComponent(".claude-science", isDirectory: true)
        let profileServices = ClaudeCredentialParsing.keychainServices(forConfigDirectory: profile, home: home)
        XCTAssertEqual(profileServices.count, 2)
        XCTAssertTrue(profileServices[0].hasPrefix("Claude Code-credentials-"))
        XCTAssertEqual(profileServices[1], "Claude Code-credentials-science")
        XCTAssertFalse(profileServices.contains("Claude Code-credentials"), "Profil çıplak servisi okumamalı")
    }

    func testKeychainWinnerPicksNewestDuplicate() throws {
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        let new = Date(timeIntervalSince1970: 1_789_000_000)
        let items: [[CFString: Any]] = [
            [kSecValuePersistentRef: Data([1]), kSecAttrModificationDate: old, kSecAttrService: "s", kSecAttrAccount: "a"],
            [kSecValuePersistentRef: Data([2]), kSecAttrService: "s"],                           // tarihsiz kopya
            [kSecValuePersistentRef: Data([3]), kSecAttrModificationDate: new, kSecAttrService: "s", kSecAttrAccount: "a"],
            [kSecAttrModificationDate: Date(), kSecAttrService: "s"],                          // referanssız: atlanır
        ]
        let winner = try XCTUnwrap(SystemKeychain.winner(among: items))
        XCTAssertEqual(winner.persistentRef, Data([3]))
        XCTAssertEqual(winner.modifiedAt, new)
        XCTAssertEqual(winner.account, "a")
        XCTAssertNil(SystemKeychain.winner(among: []))
    }

    // MARK: - Kimlik deposu: diyalog disiplini

    func testCredentialStoreNeverPromptsFromTimer() {
        let keychain = FakeKeychain([.refused(errSecInteractionNotAllowed)])
        let store = ClaudeCredentialStore(keychain: keychain, services: ["s"], defaults: nil)

        XCTAssertThrowsError(try store.load()) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .accessNotGranted)
        }
        XCTAssertEqual(keychain.lastRead?.interactive, false, "Zamanlayıcı okuması diyalog gösteremez")
        XCTAssertFalse(store.isRefused, "Sorulmadan gelen ret kullanıcının hayır demesi değildir")

        // Öğe değişmedikçe keychain'e bir daha dokunulmaz.
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(keychain.readCount, 1)

        // Claude Code yeni öğe yazdı: yeniden denenir.
        keychain.modifiedAt = Date(timeIntervalSince1970: 1_789_300_000)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(keychain.readCount, 2)

        // Panel açıldı / kullanıcı tıkladı: bir sonraki okuma etkileşimli.
        store.allowPrompt()
        XCTAssertTrue(store.isPromptPending)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(keychain.lastRead?.interactive, true)
        XCTAssertFalse(store.isPromptPending, "Hak bir kez kullanılır")
    }

    func testCredentialStoreRemembersExplicitDenial() throws {
        let valid = Self.credentialData(expiresAt: .distantFuture)
        let keychain = FakeKeychain([.refused(errSecUserCanceled), .found(valid, modifiedAt: nil)])
        let store = ClaudeCredentialStore(keychain: keychain, services: ["s"], defaults: nil)

        store.allowPrompt()
        XCTAssertThrowsError(try store.load()) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .accessRefused)
        }
        XCTAssertTrue(store.isRefused)

        // Ret hatırlanır: tıklanmadan keychain'e gidilmez.
        XCTAssertThrowsError(try store.load()) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .accessRefused)
        }
        XCTAssertEqual(keychain.readCount, 1)

        // Kullanıcı yeniden sordu ve bu kez izin verdi.
        store.allowPrompt()
        let credentials = try store.load()
        XCTAssertEqual(credentials.subscriptionType, "max")
        XCTAssertFalse(store.isRefused)
    }

    func testCredentialStoreRejectsExpiredTokenAndCachesValidOne() throws {
        let now = Date(timeIntervalSince1970: 1_789_200_000)
        let expired = Self.credentialData(expiresAt: now.addingTimeInterval(-60))
        let expiredKeychain = FakeKeychain([.found(expired, modifiedAt: nil)])
        let expiredStore = ClaudeCredentialStore(keychain: expiredKeychain, services: ["s"], defaults: nil, clock: { now })
        XCTAssertThrowsError(try expiredStore.load()) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .expired(now.addingTimeInterval(-60)))
        }

        let valid = Self.credentialData(expiresAt: now.addingTimeInterval(3600))
        let keychain = FakeKeychain([.found(valid, modifiedAt: nil)])
        let store = ClaudeCredentialStore(keychain: keychain, services: ["s"], defaults: nil, clock: { now })
        _ = try store.load()
        _ = try store.load()
        XCTAssertEqual(keychain.readCount, 1, "Süresi dolmamış belirteç önbellekten gelmeli")
        store.forget()
        _ = try store.load()
        XCTAssertEqual(keychain.readCount, 2)
    }

    func testCredentialStoreMapsNotFoundAndTransient() {
        let notFound = ClaudeCredentialStore(keychain: FakeKeychain([.notFound]), services: ["s"], defaults: nil)
        XCTAssertThrowsError(try notFound.load()) {
            XCTAssertEqual($0 as? ClaudeCredentialError, .notFound)
        }
        let transient = ClaudeCredentialStore(
            keychain: FakeKeychain([.transient(SystemKeychain.errSecInDarkWake)]),
            services: ["s"],
            defaults: nil
        )
        XCTAssertThrowsError(try transient.load()) {
            XCTAssertEqual(($0 as? ClaudeCredentialError)?.isTransient, true)
        }
    }

    func testCredentialErrorHintsAreActionable() {
        // Her ipucu ya bir komut ya bir tıklama söyler; boş ya da İngilizce değil.
        let cases: [ClaudeCredentialError] = [.notFound, .signedOut, .expired(.now), .malformed, .accessNotGranted, .accessRefused, .failed(-1)]
        for error in cases {
            XCTAssertTrue(error.authHint.contains("`claude`") || error.authHint.contains("tıkla"), error.authHint)
        }
        XCTAssertTrue(ClaudeCredentialError.accessNotGranted.authHint.contains("Her Zaman İzin Ver"))
    }

    // MARK: - Uç yanıtı çözümleme

    func testOAuthParsingPrefersLimitsAndOrdersThem() throws {
        let limits = try ClaudeOAuthParsing.limits(from: Data(Self.usageJSON.utf8))
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all", "weekly_opus"])

        XCTAssertEqual(limits[0].window.kind, .rolling5Hours)
        XCTAssertEqual(limits[0].label, "5 saatlik pencere")
        XCTAssertEqual(try XCTUnwrap(limits[0].consumption?.ratio), 0.42, accuracy: 0.0001)
        XCTAssertEqual(limits[0].consumption?.basis, .vendorReported)
        XCTAssertEqual(limits[0].window.resetsAt, ProviderIO.parseISO8601("2026-09-21T15:00:00.000000+00:00"))
        XCTAssertEqual(limits[0].window.duration, 5 * 3600)
        XCTAssertEqual(limits[0].window.startedAt, limits[0].window.resetsAt?.addingTimeInterval(-5 * 3600))

        XCTAssertEqual(limits[1].window.kind, .weekly)
        XCTAssertEqual(limits[1].label, "haftalık pencere")
        XCTAssertEqual(try XCTUnwrap(limits[1].consumption?.ratio), 0.185, accuracy: 0.0001)

        XCTAssertEqual(limits[2].label, "Opus haftalık")
        XCTAssertEqual(limits[2].window.kind, .weekly)
        XCTAssertEqual(limits[2].window.duration, 7 * 86400)
    }

    func testOAuthParsingFallsBackToLegacyWindows() throws {
        let legacy = """
        {"five_hour":{"utilization":80.0,"resets_at":"2026-09-21T15:00:00Z"},\
        "seven_day":{"utilization":10.0,"resets_at":"2026-09-25T09:00:00Z"}}
        """
        let limits = try ClaudeOAuthParsing.limits(from: Data(legacy.utf8))
        XCTAssertEqual(limits.map(\.id), ["session", "weekly_all"])
        XCTAssertEqual(limits[0].consumption?.usedPercent, 80)
        XCTAssertEqual(limits[1].consumption?.remainingPercent, 90)
    }

    func testOAuthParsingSkipsBrokenEntriesButNeverInventsZero() throws {
        let partial = """
        {"limits":[{"kind":"session"},{"kind":"weekly_all","percent":"çok"},\
        {"kind":"weekly_scoped","percent":7.5},{"kind":"weekly_all","percent":12.0}]}
        """
        let limits = try ClaudeOAuthParsing.limits(from: Data(partial.utf8))
        XCTAssertEqual(limits.map(\.id), ["weekly_all", "weekly_scoped"])
        XCTAssertEqual(limits[0].consumption?.usedPercent, 12)
        XCTAssertEqual(limits[1].label, "Modele özel haftalık")
        XCTAssertNil(limits[1].window.resetsAt, "`resets_at` yoksa tahmin edilmez")

        XCTAssertThrowsError(try ClaudeOAuthParsing.limits(from: Data("[]".utf8)))
        XCTAssertThrowsError(try ClaudeOAuthParsing.limits(from: Data("{}".utf8))) {
            XCTAssertEqual($0 as? QuotaEndpointError, .noLimits)
        }
    }

    func testOAuthLabelsUseModelNameWhenGiven() {
        XCTAssertEqual(ClaudeOAuthParsing.label(forKind: "weekly_scoped", modelDisplayName: "Sonnet 5"), "Sonnet 5 haftalık")
        XCTAssertEqual(ClaudeOAuthParsing.label(forKind: "weekly_sonnet", modelDisplayName: nil), "Sonnet haftalık")
        XCTAssertEqual(ClaudeOAuthParsing.label(forKind: "weekly_haiku", modelDisplayName: nil), "Haiku haftalık")
        XCTAssertEqual(ClaudeOAuthParsing.label(forKind: "gizemli", modelDisplayName: nil), "gizemli")
        XCTAssertEqual(ClaudeOAuthParsing.windowKind(forKind: "gizemli"), .unknown)
        XCTAssertNil(ClaudeOAuthParsing.duration(forKind: "gizemli"))
    }

    func testISO8601ParsesAnthropicOffsets() {
        XCTAssertNotNil(ProviderIO.parseISO8601("2026-09-21T15:00:00.000000+00:00"))
        XCTAssertNotNil(ProviderIO.parseISO8601("2026-09-21T15:00:00.123+03:00"))
        XCTAssertEqual(
            ProviderIO.parseISO8601("2026-09-21T15:00:00.000000+00:00"),
            ProviderIO.parseISO8601("2026-09-21T15:00:00Z")
        )
    }

    // MARK: - Uç istemcisi (URLProtocol)

    func testOAuthClientSendsBearerAndBetaHeader() async throws {
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }

        let client = ClaudeOAuthUsageClient(configuration: QuotaMockURLProtocol.configuration())
        let limits = try await client.fetchLimits(accessToken: "sk-ant-oat01-SAHTE")
        XCTAssertEqual(limits.count, 3)

        let request = try XCTUnwrap(QuotaMockURLProtocol.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url, ClaudeOAuthUsageClient.defaultEndpoint)
        XCTAssertEqual(request.url?.absoluteString, "https://api.anthropic.com/api/oauth/usage")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-ant-oat01-SAHTE")
        XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "oauth-2025-04-20")
        XCTAssertEqual(request.timeoutInterval, 15)
    }

    func testOAuthClientMapsStatuses() async {
        let client = ClaudeOAuthUsageClient(configuration: QuotaMockURLProtocol.configuration())

        QuotaMockURLProtocol.install { _ in .init(status: 401, body: Data()) }
        await assertThrows(try await client.fetchLimits(accessToken: "x"), equals: .unauthorized(status: 401))

        QuotaMockURLProtocol.install { _ in .init(status: 429, body: Data(), headers: ["Retry-After": "120"]) }
        await assertThrows(try await client.fetchLimits(accessToken: "x"), equals: .rateLimited(retryAfter: 120))

        QuotaMockURLProtocol.install { _ in .init(status: 503, body: Data()) }
        await assertThrows(try await client.fetchLimits(accessToken: "x"), equals: .badStatus(503))

        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data("<html>".utf8)) }
        do {
            _ = try await client.fetchLimits(accessToken: "x")
            XCTFail("HTML gövde şema hatası vermeli")
        } catch let error as QuotaEndpointError {
            if case .malformed = error {} else { XCTFail("malformed bekleniyordu: \(error)") }
        } catch { XCTFail("QuotaEndpointError bekleniyordu: \(error)") }

        QuotaMockURLProtocol.uninstall() // handler yok → bağlantı hatası
        do {
            _ = try await client.fetchLimits(accessToken: "x")
            XCTFail("Ağ yokken hata vermeli")
        } catch let error as QuotaEndpointError {
            if case .network = error {} else { XCTFail("network bekleniyordu: \(error)") }
        } catch { XCTFail("QuotaEndpointError bekleniyordu: \(error)") }
    }

    func testRetryAfterHeaderParsing() {
        let now = Date(timeIntervalSince1970: 1_789_200_000)
        XCTAssertEqual(QuotaEndpoint.retryAfter(from: "120", now: now), 120)
        XCTAssertEqual(QuotaEndpoint.retryAfter(from: " 0 ", now: now), 0)
        let threePM = try! XCTUnwrap(ProviderIO.parseISO8601("2026-09-21T15:00:00Z"))
        XCTAssertEqual(QuotaEndpoint.retryAfter(from: "Mon, 21 Sep 2026 15:00:30 GMT", now: threePM), 30)
        XCTAssertNil(QuotaEndpoint.retryAfter(from: "yarın", now: now))
        XCTAssertNil(QuotaEndpoint.retryAfter(from: nil, now: now))
    }

    // MARK: - Sağlayıcı: resmî kota önce, yerel türetim yedek

    /// Resmî kaynağı sahte keychain + taklit ağ ile kurar.
    private func makeProvider(
        root: URL,
        keychain: FakeKeychain,
        tokenBudget: Int? = nil,
        memory: OfficialQuotaMemory = OfficialQuotaMemory(),
        clock: @escaping @Sendable () -> Date = { .now }
    ) -> ClaudeCodeProvider {
        let official = ClaudeOfficialQuota(
            credentials: ClaudeCredentialStore(keychain: keychain, services: ["s"], defaults: nil, clock: clock),
            client: ClaudeOAuthUsageClient(configuration: QuotaMockURLProtocol.configuration()),
            memory: memory
        )
        return ClaudeCodeProvider(root: root, tokenBudget: tokenBudget, official: official, clock: clock)
    }

    func testClaudeProviderUsesOfficialQuotaOverTranscripts() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: true)
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }
        let keychain = FakeKeychain([.found(Self.credentialData(expiresAt: .distantFuture), modifiedAt: nil)])

        // Bütçe tanımlı olsa bile resmî sayı kazanır.
        let provider = makeProvider(root: root, keychain: keychain, tokenBudget: 100_000)
        XCTAssertEqual(provider.fidelity, .official)
        let snapshot = try await provider.fetch()

        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.fidelity, .official)
        XCTAssertEqual(snapshot.limits.map(\.id), ["session", "weekly_all", "weekly_opus"])
        XCTAssertEqual(try XCTUnwrap(snapshot.consumptionRatio), 0.42, accuracy: 0.0001)
        XCTAssertEqual(snapshot.primaryLimit?.consumption?.basis, .vendorReported)
        XCTAssertEqual(snapshot.note, "Plan: max")
        XCTAssertEqual(keychain.lastRead?.interactive, false, "Zamanlayıcı yoklaması diyalog açamaz")
    }

    func testClaudeProviderNeedsAuthWhenKeychainNotGranted() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: true)
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }
        let keychain = FakeKeychain([.refused(errSecInteractionNotAllowed)])

        let snapshot = try await makeProvider(root: root, keychain: keychain).fetch()
        XCTAssertEqual(snapshot.status, .needsAuth)
        XCTAssertEqual(snapshot.fidelity, .derived)
        XCTAssertTrue(try XCTUnwrap(snapshot.authHint).contains("Anahtar Zinciri"))
        XCTAssertNil(snapshot.consumptionRatio, "Giriş yokken oran uydurulmaz")
        XCTAssertEqual(snapshot.primaryLimit?.window.kind, .rolling5Hours, "Pencere yerel kayıttan bilinir")
        XCTAssertTrue(QuotaMockURLProtocol.requests.isEmpty, "Belirteç yokken uca gidilmez")
    }

    func testClaudeProviderExpiredTokenAsksForRenewal() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: false)
        let keychain = FakeKeychain([.found(Self.credentialData(expiresAt: .distantPast), modifiedAt: nil)])
        let snapshot = try await makeProvider(root: root, keychain: keychain).fetch()
        XCTAssertEqual(snapshot.status, .needsAuth)
        XCTAssertTrue(try XCTUnwrap(snapshot.authHint).contains("`claude`"))
        XCTAssertTrue(QuotaMockURLProtocol.requests.isEmpty)
    }

    func testClaudeProviderRetriesOnceWithFreshTokenAfterUnauthorized() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: false)
        QuotaMockURLProtocol.install { request in
            request.value(forHTTPHeaderField: "Authorization") == "Bearer YENI"
                ? .init(status: 200, body: Data(Self.usageJSON.utf8))
                : .init(status: 401, body: Data())
        }
        defer { QuotaMockURLProtocol.uninstall() }

        // Claude Code belirteci yoklamalar arasında döndürmüş: ikinci okuma yeni belirteci getirir.
        let rotated = FakeKeychain([
            .found(Self.credentialData(expiresAt: .distantFuture, token: "ESKI"), modifiedAt: nil),
            .found(Self.credentialData(expiresAt: .distantFuture, token: "YENI"), modifiedAt: nil),
        ])
        let snapshot = try await makeProvider(root: root, keychain: rotated).fetch()
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 2)
        XCTAssertEqual(rotated.readCount, 2)

        // Aynı belirteç yine reddedilirse ikinci istek atılmaz: giriş yenilenmeli.
        QuotaMockURLProtocol.reset()
        let same = FakeKeychain([.found(Self.credentialData(expiresAt: .distantFuture, token: "ESKI"), modifiedAt: nil)])
        let rejected = try await makeProvider(root: root, keychain: same).fetch()
        XCTAssertEqual(rejected.status, .needsAuth)
        XCTAssertEqual(rejected.authHint, ClaudeOfficialQuota.rejectedHint)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1)
    }

    func testClaudeProviderKeepsLastOfficialReadingWhenOffline() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: false)
        let first = Date(timeIntervalSince1970: 1_789_200_000)
        let second = first.addingTimeInterval(30)
        let now = ClockBox(first)
        let keychain = FakeKeychain([.found(Self.credentialData(expiresAt: .distantFuture), modifiedAt: nil)])
        let memory = OfficialQuotaMemory()
        let provider = makeProvider(root: root, keychain: keychain, memory: memory, clock: { now.value })

        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        let fresh = try await provider.fetch()
        XCTAssertEqual(fresh.status, .ok)
        XCTAssertEqual(memory.last?.capturedAt, first)

        // Ağ gitti: son resmî okuma aynen, ama **eski** işaretiyle.
        QuotaMockURLProtocol.uninstall()
        now.value = second
        let offline = try await provider.fetch()
        XCTAssertEqual(offline.status, .stale(since: first))
        XCTAssertEqual(offline.fidelity, .official)
        XCTAssertEqual(offline.limits, fresh.limits)
        XCTAssertEqual(offline.capturedAt, second)
        XCTAssertTrue(try XCTUnwrap(offline.note).contains("Bağlantı yok"))
    }

    func testClaudeProviderFallsBackToDerivedWithoutPriorReading() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: true)
        QuotaMockURLProtocol.uninstall()
        let keychain = FakeKeychain([.found(Self.credentialData(expiresAt: .distantFuture), modifiedAt: nil)])
        let snapshot = try await makeProvider(root: root, keychain: keychain).fetch()
        guard case .error(let message) = snapshot.status else {
            return XCTFail("Resmî okuma hiç yokken ağ hatası görünür olmalı: \(snapshot.status)")
        }
        XCTAssertTrue(message.contains("Bağlantı yok"))
        XCTAssertEqual(snapshot.fidelity, .derived)
        XCTAssertNil(snapshot.consumptionRatio)
        XCTAssertEqual(snapshot.primaryLimit?.window.kind, .rolling5Hours)
    }

    func testClaudeProviderRateLimitPausesEndpoint() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: false)
        let start = Date(timeIntervalSince1970: 1_789_200_000)
        let now = ClockBox(start)
        let keychain = FakeKeychain([.found(Self.credentialData(expiresAt: .distantFuture), modifiedAt: nil)])
        let memory = OfficialQuotaMemory()
        let provider = makeProvider(root: root, keychain: keychain, memory: memory, clock: { now.value })

        QuotaMockURLProtocol.install { _ in .init(status: 429, body: Data(), headers: ["Retry-After": "5"]) }
        defer { QuotaMockURLProtocol.uninstall() }

        // İlk 429 fırlatır: mağaza geri çekilir.
        do {
            _ = try await provider.fetch()
            XCTFail("429 fırlatmalı")
        } catch ProviderError.rateLimited(let until) {
            XCTAssertEqual(until, start.addingTimeInterval(OfficialQuotaMemory.minimumRateLimitPause))
        }
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1)

        // Bekleme dolmadan (zorlamalı yoklama dâhil) uca gidilmez; hata görünür.
        now.value = start.addingTimeInterval(10)
        let paused = try await provider.fetch()
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1)
        guard case .error(let message) = paused.status else { return XCTFail("\(paused.status)") }
        XCTAssertTrue(message.contains("hız sınırı"))

        // Bekleme dolunca yeniden denenir (`install` kayıt listesini sıfırlar).
        now.value = start.addingTimeInterval(OfficialQuotaMemory.minimumRateLimitPause + 1)
        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        let recovered = try await provider.fetch()
        XCTAssertEqual(recovered.status, .ok)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1)
    }

    func testClaudeProviderWithoutOfficialSourceStaysDerived() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: true)
        let provider = ClaudeCodeProvider(root: root, tokenBudget: nil)
        XCTAssertEqual(provider.fidelity, .derived)
        XCTAssertFalse(provider.isKeychainPromptPending)
        provider.allowKeychainPrompt() // kaynak yokken sessizce yok sayılır
        let snapshot = try await provider.fetch()
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.fidelity, .derived)
        XCTAssertNil(snapshot.consumptionRatio)
    }

    func testLocalChangeFetchReusesRecentOfficialReading() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: false)
        let start = Date(timeIntervalSince1970: 1_789_200_000)
        let now = ClockBox(start)
        let keychain = FakeKeychain([.found(Self.credentialData(expiresAt: .distantFuture), modifiedAt: nil)])
        let provider = makeProvider(root: root, keychain: keychain, clock: { now.value })

        QuotaMockURLProtocol.install { _ in .init(status: 200, body: Data(Self.usageJSON.utf8)) }
        defer { QuotaMockURLProtocol.uninstall() }
        let first = try await provider.fetch()
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1)

        // Dosya izleyicisi 30 sn sonra: uca gidilmez, aynı resmî sayı taze görünür.
        now.value = start.addingTimeInterval(30)
        let watched = try await provider.fetch(trigger: .localChange)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1, "İzleyici yoklaması uca gitmemeli")
        XCTAssertEqual(watched.status, .ok)
        XCTAssertEqual(watched.fidelity, .official)
        XCTAssertEqual(watched.limits, first.limits)
        XCTAssertEqual(watched.capturedAt, start.addingTimeInterval(30), "Yerel kısım yine de yeniden okunur")

        // Zamanlayıcı ve kullanıcı uca gitmeye devam eder.
        _ = try await provider.fetch()
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 2)

        // Son denemenin üzerinden 60 sn geçince izleyici de uca gider.
        now.value = start.addingTimeInterval(30 + OfficialQuotaMemory.localChangeReuseWindow + 1)
        _ = try await provider.fetch(trigger: .localChange)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 3)
    }

    func testLocalChangeFetchDoesNotHammerEndpointAfterFailure() async throws {
        let root = try makeClaudeRoot(withRecentTranscript: false)
        let start = Date(timeIntervalSince1970: 1_789_200_000)
        let now = ClockBox(start)
        let keychain = FakeKeychain([.found(Self.credentialData(expiresAt: .distantFuture), modifiedAt: nil)])
        let provider = makeProvider(root: root, keychain: keychain, clock: { now.value })

        QuotaMockURLProtocol.install { _ in .init(status: 503, body: Data()) }
        defer { QuotaMockURLProtocol.uninstall() }
        _ = try await provider.fetch()
        now.value = start.addingTimeInterval(5)
        let watched = try await provider.fetch(trigger: .localChange)
        XCTAssertEqual(QuotaMockURLProtocol.requests.count, 1, "Başarısız deneme de 60 sn yeniden kullanılır")
        guard case .error(let message) = watched.status else { return XCTFail("\(watched.status)") }
        XCTAssertTrue(message.contains("503"))
    }

    // MARK: - Mağaza kadansı

    @MainActor
    func testStorePassesWatcherTriggerToProvider() async throws {
        let directory = try makeTemporaryDirectory()
        let counter = CountingProvider()
        let store = UsageStore(providers: [counter], backoff: ProviderBackoff(directory: directory), cacheDirectory: directory)
        await store.refresh(.copilot, force: true, trigger: .localChange)
        await store.refresh(.copilot, force: true)
        XCTAssertEqual(counter.triggers, [.localChange, .scheduled])
    }

    @MainActor
    func testStoreAbandonsStuckProviderAtDeadline() async throws {
        let directory = try makeTemporaryDirectory()
        // Senkron bir çağrıda asılı kalan (iptali duymayan) sağlayıcı.
        let stuck = CountingProvider(blockingFor: 1.0)
        let store = UsageStore(
            providers: [stuck],
            backoff: ProviderBackoff(directory: directory),
            cacheDirectory: directory,
            fetchDeadline: 0.2
        )

        let started = Date()
        await store.refreshAll()
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.8, "Tur asılı sağlayıcıyı beklememeli")
        XCTAssertNotNil(store.lastRefreshedAt)
        guard case .error = store.snapshot(for: .copilot)?.status else {
            return XCTFail("Zaman aşımı görünür olmalı: \(String(describing: store.snapshot(for: .copilot)?.status))")
        }

        // Asılı yoklama bitmeden ikincisi başlatılmaz.
        await store.refresh(.copilot, force: true)
        XCTAssertEqual(stuck.count, 1)

        // Bitince sağlayıcı yeniden yoklanabilir.
        try await Task.sleep(for: .seconds(1.2))
        await store.refresh(.copilot, force: true)
        XCTAssertEqual(stuck.count, 2)
    }

    @MainActor
    func testStoreDefaultsToThirtySecondsAndPublishesLastRefresh() async throws {
        let directory = try makeTemporaryDirectory()
        let counter = CountingProvider()
        let store = UsageStore(providers: [counter], backoff: ProviderBackoff(directory: directory), cacheDirectory: directory)
        XCTAssertEqual(store.pollInterval, 30)
        XCTAssertEqual(UsageStore.defaultPollInterval, 30)
        XCTAssertNil(store.lastRefreshedAt)

        await store.refreshAll()
        XCTAssertEqual(counter.count, 1)
        let stamp = try XCTUnwrap(store.lastRefreshedAt)
        XCTAssertEqual(store.lastSweepAt, stamp)

        // Az önce yenilendi: panel açılışı boşa istek atmaz.
        await store.refreshIfStale(olderThan: 10)
        XCTAssertEqual(counter.count, 1)
        // Eşik geçmiş sayılınca yeniler.
        await store.refreshIfStale(olderThan: 10, now: stamp.addingTimeInterval(11))
        XCTAssertEqual(counter.count, 2)
    }

    @MainActor
    func testStoreRefreshAllIsSingleFlight() async throws {
        let directory = try makeTemporaryDirectory()
        let slow = CountingProvider(delay: 0.3)
        let store = UsageStore(providers: [slow], backoff: ProviderBackoff(directory: directory), cacheDirectory: directory)

        async let first: Void = store.refreshAll()
        async let second: Void = store.refreshAll()
        async let third: Void = store.refreshIfStale(olderThan: 10)
        _ = await (first, second, third)
        XCTAssertEqual(slow.count, 1, "Süren tura katılınmalı, yeni tur açılmamalı")
        XCTAssertNotNil(store.lastRefreshedAt)
    }

    @MainActor
    func testStoreGrantsKeychainPromptOnlyToPromptingProviders() async throws {
        let directory = try makeTemporaryDirectory()
        let prompting = PromptingProvider()
        let plain = CountingProvider()
        let store = UsageStore(providers: [prompting, plain], backoff: ProviderBackoff(directory: directory), cacheDirectory: directory)
        XCTAssertFalse(store.isKeychainPromptPending)

        await store.grantKeychainPrompt()
        XCTAssertEqual(prompting.grants, 1)
        XCTAssertEqual(prompting.count, 1, "Hak verilen sağlayıcı hemen yoklanır")
        XCTAssertEqual(plain.count, 0, "Keychain kullanmayan sağlayıcıya dokunulmaz")
    }

    func testEarliestFutureResetPicksSoonestAcrossProviders() {
        let now = Date(timeIntervalSince1970: 1_789_200_000)
        func snapshot(_ id: ProviderID, resets: [TimeInterval?]) -> ProviderSnapshot {
            ProviderSnapshot(
                providerID: id,
                fidelity: .official,
                status: .ok,
                limits: resets.enumerated().map { index, offset in
                    UsageLimit(
                        id: "\(index)",
                        label: "",
                        window: LimitWindow(kind: .unknown, resetsAt: offset.map { now.addingTimeInterval($0) })
                    )
                },
                capturedAt: now
            )
        }
        let result = UsageStore.earliestFutureReset(
            in: [
                snapshot(.claudeCode, resets: [-60, 900, nil]),   // geçmiş olan sayılmaz
                snapshot(.codex, resets: [300, 7 * 86400]),
            ],
            after: now
        )
        XCTAssertEqual(result?.providerID, .codex)
        XCTAssertEqual(result?.at, now.addingTimeInterval(300))
        XCTAssertNil(UsageStore.earliestFutureReset(in: [snapshot(.codex, resets: [-1, nil])], after: now))
    }

    // MARK: - Yardımcılar

    private func assertThrows(
        _ expression: @autoclosure () async throws -> [UsageLimit],
        equals expected: QuotaEndpointError,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await expression()
            XCTFail("\(expected) bekleniyordu, hata yok", file: file, line: line)
        } catch let error as QuotaEndpointError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("QuotaEndpointError bekleniyordu: \(error)", file: file, line: line)
        }
    }

    /// `~/.claude` benzeri geçici kök; istenirse az önceki zaman damgalı bir
    /// `assistant` satırı içeren oturum kaydı.
    private func makeClaudeRoot(withRecentTranscript: Bool) throws -> URL {
        let root = try makeTemporaryDirectory()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions"), withIntermediateDirectories: true)
        guard withRecentTranscript else { return root }
        let projects = root.appendingPathComponent("projects/-tmp-proje")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        let stamp = Date().addingTimeInterval(-600).formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
        let line = """
        {"type":"assistant","timestamp":"\(stamp)","cwd":"/tmp/proje","sessionId":"s",\
        "message":{"usage":{"input_tokens":2,"cache_creation_input_tokens":12409,\
        "cache_read_input_tokens":24448,"output_tokens":639}}}
        """
        try Data((line + "\n").utf8).write(to: projects.appendingPathComponent("s.jsonl"))
        return root
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("edgelark-quota-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}

// MARK: - Test sağlayıcıları

/// Kaç kez yoklandığını sayan, isteğe bağlı yavaş sağlayıcı.
nonisolated private final class CountingProvider: UsageProvider, @unchecked Sendable {
    static let id = ProviderID.copilot
    let displayName = "Sayaç"
    let fidelity = Fidelity.derived
    private let lock = NSLock()
    private var fetches = 0
    private var seenTriggers: [FetchTrigger] = []
    private let delay: TimeInterval
    private let blocking: TimeInterval

    /// - Parameters:
    ///   - delay: iptal edilebilir bekleme.
    ///   - blockingFor: iptali duymayan, iş parçacığını tutan bekleme (asılı keychain gibi).
    init(delay: TimeInterval = 0, blockingFor blocking: TimeInterval = 0) {
        self.delay = delay
        self.blocking = blocking
    }

    var count: Int { lock.lock(); defer { lock.unlock() }; return fetches }
    var triggers: [FetchTrigger] { lock.lock(); defer { lock.unlock() }; return seenTriggers }

    func fetch() async throws -> ProviderSnapshot {
        try await fetch(trigger: .scheduled)
    }

    func fetch(trigger: FetchTrigger) async throws -> ProviderSnapshot {
        lock.withLock { fetches += 1; seenTriggers.append(trigger) }
        if blocking > 0 { usleep(useconds_t(blocking * 1_000_000)) }
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        return ProviderSnapshot(providerID: Self.id, fidelity: fidelity, status: .ok, capturedAt: .now)
    }
}

/// Keychain diyalog hakkı alabilen sahte sağlayıcı.
nonisolated private final class PromptingProvider: UsageProvider, KeychainPromptGranting, @unchecked Sendable {
    static let id = ProviderID.claudeCode
    let displayName = "Sahte Claude"
    let fidelity = Fidelity.official
    private let lock = NSLock()
    private var fetches = 0
    private var granted = 0
    private var pending = false

    var count: Int { lock.lock(); defer { lock.unlock() }; return fetches }
    var grants: Int { lock.lock(); defer { lock.unlock() }; return granted }

    func allowKeychainPrompt() { lock.lock(); granted += 1; pending = true; lock.unlock() }
    var isKeychainPromptPending: Bool { lock.lock(); defer { lock.unlock() }; return pending }

    func fetch() async throws -> ProviderSnapshot {
        lock.withLock { fetches += 1; pending = false }
        return ProviderSnapshot(providerID: Self.id, fidelity: fidelity, status: .ok, capturedAt: .now)
    }
}

/// Testin ilerlettiği saat.
nonisolated final class ClockBox: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date) { self.date = date }
    var value: Date {
        get { lock.lock(); defer { lock.unlock() }; return date }
        set { lock.lock(); date = newValue; lock.unlock() }
    }
}

// MARK: - Taklit ağ

/// `URLSession`'ı ağa çıkmadan taklit eder; istekleri kaydeder.
/// `handler` `nil` ise bağlantı hatası üretir. `CodexOfficialQuotaTests` de kullanır.
nonisolated final class QuotaMockURLProtocol: URLProtocol {
    struct Reply: Sendable {
        var status: Int
        var body: Data
        var headers: [String: String] = [:]
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest) -> Reply)?
    nonisolated(unsafe) private static var recorded: [URLRequest] = []

    static func install(_ handler: @escaping @Sendable (URLRequest) -> Reply) {
        lock.lock(); self.handler = handler; recorded = []; lock.unlock()
    }

    static func uninstall() {
        lock.lock(); handler = nil; recorded = []; lock.unlock()
    }

    static func reset() {
        lock.lock(); recorded = []; lock.unlock()
    }

    static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }; return recorded
    }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [QuotaMockURLProtocol.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.recorded.append(request)
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let reply = handler(request)
        var headers = reply.headers
        headers["Content-Type"] = "application/json"
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: reply.status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
