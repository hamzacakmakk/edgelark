import Foundation
import Security
import XCTest

@testable import Edgelark

/// Lisans katmanı: Polar yanıtı ayrıştırma, `LicensePolicy` kararları, grace
/// penceresi, `FeatureGate` ve `URLProtocol` ile taklit edilmiş ağ üzerinden
/// `PolarLicenseClient`.
///
/// Sınıf `nonisolated`: varsayılan MainActor izolasyonu `XCTestCase`'in
/// nonisolated init'leriyle çakışıyor. Üyeler tek tek `@MainActor` işaretlenir.
nonisolated final class LicensingTests: XCTestCase {
    private let organization = "org_test"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Polar yanıtı ayrıştırma

    @MainActor
    func testParsesGrantedResponseWithExpiry() {
        let json = """
        {"id":"lk_1","status":"granted","display_key":"****-ABCD",
         "expires_at":"2027-01-01T00:00:00.000000Z","limit_activations":3,"usage":0}
        """
        let response = PolarLicenseResponse.parse(Data(json.utf8))
        XCTAssertEqual(response?.status, .granted)
        XCTAssertEqual(response?.displayKey, "****-ABCD")
        XCTAssertEqual(response?.limitActivations, 3)
        XCTAssertEqual(response?.expiresAt, PolarDate.parse("2027-01-01T00:00:00Z"))
    }

    @MainActor
    func testParsesLifetimeResponse() {
        let json = #"{"status":"granted","expires_at":null,"limit_activations":null}"#
        let response = PolarLicenseResponse.parse(Data(json.utf8))
        XCTAssertEqual(response?.status, .granted)
        XCTAssertNil(response?.expiresAt)
        XCTAssertNil(response?.limitActivations)
    }

    @MainActor
    func testParsesRevokedAndDisabled() {
        XCTAssertEqual(PolarLicenseResponse.parse(Data(#"{"status":"revoked"}"#.utf8))?.status, .revoked)
        XCTAssertEqual(PolarLicenseResponse.parse(Data(#"{"status":"disabled"}"#.utf8))?.status, .disabled)
    }

    @MainActor
    func testUnknownStatusIsNotInvented() {
        XCTAssertNil(PolarLicenseResponse.parse(Data(#"{"status":"pending"}"#.utf8)))
        XCTAssertNil(PolarLicenseResponse.parse(Data("{}".utf8)))
        XCTAssertNil(PolarLicenseResponse.parse(Data("not json".utf8)))
    }

    @MainActor
    func testDateParsingAcceptsFractionalAndPlainSeconds() {
        XCTAssertNotNil(PolarDate.parse("2027-01-01T00:00:00.123456Z"))
        XCTAssertNotNil(PolarDate.parse("2027-01-01T00:00:00Z"))
        XCTAssertNil(PolarDate.parse("2027-01-01"))
    }

    // MARK: - HTTP yorumlama

    @MainActor
    func testInterpretsStatusCodes() throws {
        let granted = Data(#"{"status":"granted"}"#.utf8)
        XCTAssertEqual(
            try PolarLicenseClient.interpret(statusCode: 200, body: granted),
            .recognized(PolarLicenseResponse(status: .granted))
        )
        XCTAssertEqual(
            try PolarLicenseClient.interpret(statusCode: 404, body: Data()),
            .rejected(reason: "Bu lisans anahtarı bulunamadı.")
        )
        XCTAssertEqual(
            try PolarLicenseClient.interpret(statusCode: 403, body: Data(#"{"detail":"License key is expired."}"#.utf8)),
            .rejected(reason: "License key is expired.")
        )
        XCTAssertEqual(
            try PolarLicenseClient.interpret(statusCode: 422, body: Data(#"{"detail":[{"msg":"Invalid key format"}]}"#.utf8)),
            .rejected(reason: "Invalid key format")
        )
        XCTAssertThrowsError(try PolarLicenseClient.interpret(statusCode: 503, body: Data())) { error in
            XCTAssertEqual(error as? LicenseValidationError, .serverError(statusCode: 503))
        }
        XCTAssertThrowsError(try PolarLicenseClient.interpret(statusCode: 200, body: Data("{}".utf8))) { error in
            XCTAssertEqual(error as? LicenseValidationError, .malformedResponse)
        }
    }

    // MARK: - LicensePolicy

    @MainActor
    func testGrantedBecomesPro() {
        let future = now.addingTimeInterval(86_400 * 30)
        let state = LicensePolicy.state(from: PolarLicenseResponse(status: .granted, expiresAt: future), now: now)
        XCTAssertEqual(state, .pro(expires: future))
        XCTAssertTrue(state.isPro)
    }

    @MainActor
    func testGrantedWithoutExpiryIsLifetimePro() {
        let state = LicensePolicy.state(from: PolarLicenseResponse(status: .granted), now: now)
        XCTAssertEqual(state, .pro(expires: nil))
    }

    @MainActor
    func testExpiredGrantIsInvalid() {
        let past = now.addingTimeInterval(-1)
        let state = LicensePolicy.state(from: PolarLicenseResponse(status: .granted, expiresAt: past), now: now)
        guard case .invalid(let reason) = state else { return XCTFail("expired → invalid bekleniyordu, \(state)") }
        XCTAssertTrue(reason.contains("süresi"))
        XCTAssertFalse(state.isPro)
    }

    @MainActor
    func testRevokedAndDisabledAreInvalid() {
        XCTAssertFalse(LicensePolicy.state(from: PolarLicenseResponse(status: .revoked), now: now).isPro)
        XCTAssertFalse(LicensePolicy.state(from: PolarLicenseResponse(status: .disabled), now: now).isPro)
    }

    // MARK: - Grace penceresi

    @MainActor
    func testUnreachableWithinGraceKeepsLastState() {
        let cached = CachedLicense(state: .pro(expires: nil), validatedAt: now.addingTimeInterval(-6 * 86_400))
        XCTAssertEqual(LicensePolicy.stateAfterUnreachable(cached: cached, now: now), .pro(expires: nil))
    }

    @MainActor
    func testUnreachableAtGraceBoundaryStillKeeps() {
        let cached = CachedLicense(state: .pro(expires: nil), validatedAt: now.addingTimeInterval(-LicensePolicy.gracePeriod))
        XCTAssertEqual(LicensePolicy.stateAfterUnreachable(cached: cached, now: now), .pro(expires: nil))
    }

    @MainActor
    func testUnreachableBeyondGraceIsInvalid() {
        let cached = CachedLicense(state: .pro(expires: nil), validatedAt: now.addingTimeInterval(-8 * 86_400))
        let state = LicensePolicy.stateAfterUnreachable(cached: cached, now: now)
        guard case .invalid = state else { return XCTFail("grace dışı → invalid bekleniyordu, \(state)") }
    }

    @MainActor
    func testUnreachableWithoutCacheIsFree() {
        XCTAssertEqual(LicensePolicy.stateAfterUnreachable(cached: nil, now: now), .free)
    }

    @MainActor
    func testRevalidationEveryTwentyFourHours() {
        XCTAssertTrue(LicensePolicy.needsRevalidation(cached: nil, now: now))
        let fresh = CachedLicense(state: .pro(expires: nil), validatedAt: now.addingTimeInterval(-3600))
        XCTAssertFalse(LicensePolicy.needsRevalidation(cached: fresh, now: now))
        let stale = CachedLicense(state: .pro(expires: nil), validatedAt: now.addingTimeInterval(-25 * 3600))
        XCTAssertTrue(LicensePolicy.needsRevalidation(cached: stale, now: now))
    }

    @MainActor
    func testCachedLicenseRoundTripsThroughJSON() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for state: LicenseState in [.free, .pro(expires: nil), .invalid(reason: "x")] {
            let cached = CachedLicense(state: state, validatedAt: Date(timeIntervalSince1970: 1_700_000_000))
            let data = try encoder.encode(cached)
            XCTAssertEqual(try decoder.decode(CachedLicense.self, from: data), cached)
        }
    }

    // MARK: - FeatureGate

    @MainActor
    func testFreeTierUnlocksOnlyAgentHUDAndNotes() {
        XCTAssertTrue(FeatureGate.isUnlocked(.agentHUD, in: .free))
        XCTAssertTrue(FeatureGate.isUnlocked(.notes, in: .free))
        XCTAssertFalse(FeatureGate.isUnlocked(.nowPlaying, in: .free))
        XCTAssertFalse(FeatureGate.isUnlocked(.shelf, in: .free))
        XCTAssertFalse(FeatureGate.isUnlocked(.session, in: .free))
        XCTAssertFalse(FeatureGate.isUnlocked(.radar, in: .free))
        XCTAssertEqual(FeatureGate.lockedFeatures(in: .free), [.nowPlaying, .shelf, .session, .radar])
    }

    @MainActor
    func testProUnlocksEverything() {
        for feature in Feature.allCases {
            XCTAssertTrue(FeatureGate.isUnlocked(feature, in: .pro(expires: nil)), "\(feature)")
        }
    }

    @MainActor
    func testInvalidBehavesLikeFree() {
        XCTAssertEqual(
            FeatureGate.lockedFeatures(in: .invalid(reason: "x")),
            FeatureGate.lockedFeatures(in: .free)
        )
    }

    // `async`: MainActor sınıflarının deinit'i Swift 6.2 varsayılan izolasyonunda
    // MainActor'a izole; senkron (Task'sız) test yönteminde serbest bırakılınca
    // macOS 15 back-deploy shim'i (`swift_task_deinitOnExecutorMainActorBackDeploy`)
    // çöküyor. Bir Task içinde sorun yok.
    @MainActor
    func testGateIsOpenWhenLicensingDisabled() async {
        // Organizasyon kimliği boş → sistem devre dışı → hiçbir şey kilitlenmez.
        let manager = LicenseManager(organizationID: "", keyStore: InMemoryKeyStore(), validator: StubValidator(.throwing))
        XCTAssertFalse(manager.isEnabled)
        manager.start()
        XCTAssertEqual(manager.state, .free)
        manager.stop()
    }

    // MARK: - LicenseManager akışı (sahte ağ + bellek içi Keychain)

    @MainActor
    func testActivateStoresKeyAndBecomesPro() async {
        let store = InMemoryKeyStore()
        let validator = StubValidator(.recognized(PolarLicenseResponse(status: .granted, displayKey: "****-ZZZZ")))
        let manager = makeManager(store: store, validator: validator)

        let ok = await manager.activate(key: "  EDGELARK-1234  ")
        XCTAssertTrue(ok)
        XCTAssertEqual(manager.state, .pro(expires: nil))
        XCTAssertEqual(manager.displayKey, "****-ZZZZ")
        XCTAssertTrue(manager.hasStoredKey)
        XCTAssertEqual(store.key, "EDGELARK-1234")
        XCTAssertEqual(validator.calls, 1)
        XCTAssertEqual(validator.lastKey, "EDGELARK-1234")
        XCTAssertEqual(validator.lastOrganization, organization)
    }

    @MainActor
    func testActivateRevokedKeyIsNotStored() async {
        let store = InMemoryKeyStore()
        let manager = makeManager(store: store, validator: StubValidator(.recognized(PolarLicenseResponse(status: .revoked))))
        let ok = await manager.activate(key: "EDGELARK-BAD")
        XCTAssertFalse(ok)
        XCTAssertFalse(manager.state.isPro)
        XCTAssertNil(store.key)
    }

    @MainActor
    func testRefreshKeepsProWhileOfflineWithinGrace() async {
        let defaults = makeDefaults()
        let store = InMemoryKeyStore()
        let online = makeManager(store: store, validator: StubValidator(.recognized(PolarLicenseResponse(status: .granted))), defaults: defaults)
        await online.activate(key: "EDGELARK-OK")
        XCTAssertTrue(online.state.isPro)

        // Aynı Keychain + aynı önbellek, 3 gün sonra, ağ yok.
        let offline = makeManager(store: store, validator: StubValidator(.throwing), defaults: defaults, now: now.addingTimeInterval(3 * 86_400))
        offline.start()
        XCTAssertTrue(offline.state.isPro, "açılışta önbellekten Pro gelmeli")
        await offline.refresh()
        XCTAssertTrue(offline.state.isPro, "grace içinde durum korunmalı")
        offline.stop()
    }

    @MainActor
    func testRefreshDropsProBeyondGrace() async {
        let defaults = makeDefaults()
        let store = InMemoryKeyStore()
        let online = makeManager(store: store, validator: StubValidator(.recognized(PolarLicenseResponse(status: .granted))), defaults: defaults)
        await online.activate(key: "EDGELARK-OK")

        let offline = makeManager(store: store, validator: StubValidator(.throwing), defaults: defaults, now: now.addingTimeInterval(9 * 86_400))
        await offline.refresh()
        XCTAssertFalse(offline.state.isPro)
        guard case .invalid = offline.state else { return XCTFail("grace dışı → invalid, \(offline.state)") }
    }

    @MainActor
    func testRefreshIfNeededSkipsNetworkWhenFresh() async {
        let defaults = makeDefaults()
        let store = InMemoryKeyStore()
        let validator = StubValidator(.recognized(PolarLicenseResponse(status: .granted)))
        let manager = makeManager(store: store, validator: validator, defaults: defaults)
        await manager.activate(key: "EDGELARK-OK")
        XCTAssertEqual(validator.calls, 1)

        await manager.refreshIfNeeded()
        XCTAssertEqual(validator.calls, 1, "24 saat dolmadan ağa çıkılmamalı")

        let later = makeManager(store: store, validator: validator, defaults: defaults, now: now.addingTimeInterval(25 * 3600))
        await later.refreshIfNeeded()
        XCTAssertEqual(validator.calls, 2, "24 saat sonra yeniden doğrulanmalı")
    }

    @MainActor
    func testDeactivateClearsEverything() async {
        let defaults = makeDefaults()
        let store = InMemoryKeyStore()
        let manager = makeManager(store: store, validator: StubValidator(.recognized(PolarLicenseResponse(status: .granted))), defaults: defaults)
        await manager.activate(key: "EDGELARK-OK")
        await manager.deactivate()
        XCTAssertEqual(manager.state, .free)
        XCTAssertNil(store.key)
        XCTAssertFalse(manager.hasStoredKey)
        XCTAssertNil(defaults.data(forKey: LicenseManager.cacheDefaultsKey))
    }

    /// Kilitli keychain (okuma hatası) Pro'yu ücretsize düşürmez; ağa da çıkılmaz.
    @MainActor
    func testKeychainReadErrorKeepsLastState() async {
        let defaults = makeDefaults()
        let store = InMemoryKeyStore()
        let validator = StubValidator(.recognized(PolarLicenseResponse(status: .granted)))
        let manager = makeManager(store: store, validator: validator, defaults: defaults)
        await manager.activate(key: "EDGELARK-OK")
        XCTAssertTrue(manager.state.isPro)

        store.readError = KeychainError(status: errSecInteractionNotAllowed)
        await manager.refresh()
        XCTAssertTrue(manager.state.isPro, "okuma hatası anahtar yok sayılmamalı")
        XCTAssertTrue(manager.hasStoredKey)
        XCTAssertEqual(validator.calls, 1)

        // Keychain açılınca normal akış sürer.
        store.readError = nil
        await manager.refresh()
        XCTAssertTrue(manager.state.isPro)
        XCTAssertEqual(validator.calls, 2)
    }

    @MainActor
    func testRefreshWithoutStoredKeyIsFree() async {
        let manager = makeManager(store: InMemoryKeyStore(), validator: StubValidator(.throwing))
        await manager.refresh()
        XCTAssertEqual(manager.state, .free)
    }

    // MARK: - PolarLicenseClient + URLProtocol

    @MainActor
    func testClientPostsKeyAndOrganizationAndParsesResponse() async throws {
        let client = makeClient()
        MockURLProtocol.handler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://polar.test/validate")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let body = MockURLProtocol.body(of: request)
            let json = (try? JSONSerialization.jsonObject(with: body) as? [String: String]) ?? [:]
            XCTAssertEqual(json["key"], "EDGELARK-NET")
            XCTAssertEqual(json["organization_id"], "org_net")
            return (200, Data(#"{"status":"granted","display_key":"****-NET","expires_at":null}"#.utf8))
        }
        defer { MockURLProtocol.handler = nil }

        let outcome = try await client.validate(key: "EDGELARK-NET", organizationID: "org_net")
        XCTAssertEqual(outcome, .recognized(PolarLicenseResponse(status: .granted, displayKey: "****-NET")))
    }

    @MainActor
    func testClientMapsNotFoundToRejected() async throws {
        let client = makeClient()
        MockURLProtocol.handler = { _ in (404, Data(#"{"error":"ResourceNotFound","detail":"License key does not exist."}"#.utf8)) }
        defer { MockURLProtocol.handler = nil }
        let outcome = try await client.validate(key: "nope", organizationID: "org")
        XCTAssertEqual(outcome, .rejected(reason: "Bu lisans anahtarı bulunamadı."))
    }

    @MainActor
    func testClientTreatsServerErrorAsTransient() async {
        let client = makeClient()
        MockURLProtocol.handler = { _ in (502, Data()) }
        defer { MockURLProtocol.handler = nil }
        do {
            _ = try await client.validate(key: "k", organizationID: "org")
            XCTFail("502 fırlatmalıydı")
        } catch {
            XCTAssertEqual(error as? LicenseValidationError, .serverError(statusCode: 502))
        }
    }

    @MainActor
    func testClientTreatsNetworkFailureAsUnreachable() async {
        let client = makeClient()
        MockURLProtocol.handler = nil // handler yok → bağlantı hatası
        do {
            _ = try await client.validate(key: "k", organizationID: "org")
            XCTFail("ağ hatası fırlatmalıydı")
        } catch let error as LicenseValidationError {
            guard case .unreachable = error else { return XCTFail("unreachable bekleniyordu: \(error)") }
        } catch {
            XCTFail("beklenmeyen hata: \(error)")
        }
    }

    @MainActor
    func testClientRequestTimeoutIsTenSeconds() {
        XCTAssertEqual(PolarLicenseClient.timeout, 10)
    }

    // MARK: - Yardımcılar

    @MainActor
    private func makeManager(
        store: InMemoryKeyStore,
        validator: StubValidator,
        defaults: UserDefaults? = nil,
        now: Date? = nil
    ) -> LicenseManager {
        let clock = now ?? self.now
        return LicenseManager(
            organizationID: organization,
            keyStore: store,
            validator: validator,
            defaults: defaults ?? makeDefaults(),
            now: { clock }
        )
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "com.hamzacakmak.edgelark.tests.licensing.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private func makeClient() -> PolarLicenseClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return PolarLicenseClient(configuration: configuration, endpoint: URL(string: "https://polar.test/validate")!)
    }
}

// MARK: - Sahteler

/// Bellek içi anahtar deposu; Keychain'e dokunmaz.
nonisolated private final class InMemoryKeyStore: LicenseKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: String?
    private var _readError: KeychainError?

    var key: String? { lock.withLock { storage } }
    /// Verilirse `read()` bu hatayı fırlatır (kilitli keychain benzetimi).
    var readError: KeychainError? {
        get { lock.withLock { _readError } }
        set { lock.withLock { _readError = newValue } }
    }

    func read() async throws -> String? {
        if let readError { throw readError }
        return key
    }
    func write(_ key: String) async throws { lock.withLock { storage = key } }
    func delete() async throws { lock.withLock { storage = nil } }
}

/// Sabit sonuç dönen (ya da fırlatan) ve çağrıları sayan doğrulayıcı.
nonisolated private final class StubValidator: LicenseValidating, @unchecked Sendable {
    enum Behavior {
        case recognized(PolarLicenseResponse)
        case rejected(String)
        case throwing
    }

    private let lock = NSLock()
    private let behavior: Behavior
    private var _calls = 0
    private var _lastKey: String?
    private var _lastOrganization: String?

    init(_ behavior: Behavior) { self.behavior = behavior }

    var calls: Int { lock.withLock { _calls } }
    var lastKey: String? { lock.withLock { _lastKey } }
    var lastOrganization: String? { lock.withLock { _lastOrganization } }

    func validate(key: String, organizationID: String) async throws -> LicenseValidationOutcome {
        lock.withLock {
            _calls += 1
            _lastKey = key
            _lastOrganization = organizationID
        }
        switch behavior {
        case .recognized(let response): return .recognized(response)
        case .rejected(let reason): return .rejected(reason: reason)
        case .throwing: throw LicenseValidationError.unreachable("test")
        }
    }
}

/// `URLSession`'ı ağa çıkmadan taklit eder. `handler` `nil` ise bağlantı hatası üretir.
nonisolated private final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// `URLProtocol` içinde `httpBody` boştur; gövde akıştan okunur.
    static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
