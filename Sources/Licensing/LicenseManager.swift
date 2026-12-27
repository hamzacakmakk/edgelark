import Foundation
import Observation

/// Edgelark'ın lisans durumunu yöneten tek nokta.
///
/// - Anahtar **Keychain**'de durur (`KeychainLicenseStore`).
/// - Sunucu (Polar) 24 saatte bir yeniden sorulur.
/// - Sunucuya ulaşılamazsa son bilinen durum **7 gün** korunur; sonra `.invalid`.
/// - `organization_id` `Info.plist`'teki `EdgelarkPolarOrganizationID`'den okunur.
///   Boşsa lisans sistemi **devre dışıdır**: `isEnabled == false`, durum `.free`,
///   ve `FeatureGate` her şeyi açar (geliştirme ve henüz satışa çıkmamış sürümler için).
///
/// Ağ ve Keychain çağrıları MainActor dışında yürür; bu sınıf yalnız durumu tutar.
@Observable
public final class LicenseManager {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = LicenseManager()

    /// Son bilinen durumun `UserDefaults` anahtarı (JSON `CachedLicense`).
    public static let cacheDefaultsKey = "license.cache"
    /// `Info.plist`'te Polar organizasyon kimliğinin anahtarı.
    public static let organizationInfoKey = "EdgelarkPolarOrganizationID"

    /// Arayüzün gösterdiği durum.
    public private(set) var state: LicenseState = .free
    /// Şu an sunucuyla konuşuluyor mu? Arayüz düğmeyi kilitler.
    public private(set) var isValidating = false
    /// Son başarılı sunucu doğrulamasının zamanı.
    public private(set) var lastValidatedAt: Date?
    /// Kayıtlı anahtarın maskelenmiş hâli ("****-ABCD"); anahtar yoksa `nil`.
    public private(set) var displayKey: String?
    /// Keychain'de anahtar var mı?
    public private(set) var hasStoredKey = false

    /// Lisans sistemi etkin mi? `organizationID` boşsa `false`.
    public let isEnabled: Bool
    /// Polar organizasyon kimliği.
    public let organizationID: String

    @ObservationIgnored private let keyStore: any LicenseKeyStore
    @ObservationIgnored private let validator: any LicenseValidating
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var revalidationTask: Task<Void, Never>?

    /// - Parameters:
    ///   - organizationID: `nil` verilirse `Info.plist`'ten okunur.
    ///   - keyStore: Anahtarın saklandığı yer; varsayılan Keychain.
    ///   - validator: Sunucu istemcisi; varsayılan Polar.
    ///   - defaults: Önbellek için; testler kendi suite'ini verir.
    ///   - now: Saat; testler sabitler.
    public init(
        organizationID: String? = nil,
        keyStore: any LicenseKeyStore = KeychainLicenseStore(),
        validator: any LicenseValidating = PolarLicenseClient(),
        defaults: UserDefaults = .standard,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let resolvedOrganization = organizationID
            ?? (Bundle.main.object(forInfoDictionaryKey: Self.organizationInfoKey) as? String)
            ?? ""
        self.organizationID = resolvedOrganization.trimmingCharacters(in: .whitespacesAndNewlines)
        isEnabled = !self.organizationID.isEmpty
        self.keyStore = keyStore
        self.validator = validator
        self.defaults = defaults
        self.now = now
    }

    // MARK: Yaşam döngüsü

    /// Uygulama açılışında çağrılır: önbelleği yükler, Keychain'deki anahtarı okur,
    /// gerekiyorsa doğrular ve günlük yeniden doğrulama döngüsünü başlatır.
    public func start() {
        guard isEnabled else {
            state = .free
            return
        }
        restoreFromCache()
        revalidationTask?.cancel()
        revalidationTask = Task { [weak self] in
            await self?.refreshIfNeeded()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60 * 60))
                await self?.refreshIfNeeded()
            }
        }
    }

    /// Döngüyü durdurur. Uygulama kapanırken.
    public func stop() {
        revalidationTask?.cancel()
        revalidationTask = nil
    }

    // MARK: Kullanıcı eylemleri

    /// Kullanıcının girdiği anahtarı doğrular; geçerliyse Keychain'e yazar.
    /// Sonuç `state`'e yansır; arayüz ayrıca `false` dönüşünde hata gösterebilir.
    @discardableResult
    public func activate(key rawKey: String) async -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnabled else { return false }
        guard !key.isEmpty else {
            state = .invalid(reason: String(localized: "The license key is empty."))
            return false
        }

        isValidating = true
        defer { isValidating = false }

        let outcome: LicenseValidationOutcome
        do {
            outcome = try await validator.validate(key: key, organizationID: organizationID)
        } catch {
            state = .invalid(reason: String(localized: "Couldn't reach the server. Check your internet connection and try again."))
            EdgelarkLog.app.error("License activation failed: \(String(describing: error))")
            return false
        }

        apply(outcome)
        guard state.isPro else { return false }

        do {
            try await keyStore.write(key)
            hasStoredKey = true
        } catch {
            EdgelarkLog.app.error("Couldn't write license key to Keychain: \(String(describing: error))")
        }
        return true
    }

    /// Anahtarı Keychain'den ve önbellekten siler; ücretsiz sürüme döner.
    public func deactivate() async {
        do {
            try await keyStore.delete()
        } catch {
            EdgelarkLog.app.error("Couldn't delete license key: \(String(describing: error))")
        }
        hasStoredKey = false
        displayKey = nil
        lastValidatedAt = nil
        defaults.removeObject(forKey: Self.cacheDefaultsKey)
        state = .free
    }

    /// Son doğrulama 24 saatten eskiyse (ya da hiç yoksa) sunucuya sorar.
    public func refreshIfNeeded() async {
        guard isEnabled, !isValidating else { return }
        let cached = loadCache()
        guard LicensePolicy.needsRevalidation(cached: cached, now: now()) else { return }
        await refresh()
    }

    /// Süreyi beklemeden hemen sunucuya sorar. Ulaşılamazsa grace kuralı uygulanır.
    public func refresh() async {
        guard isEnabled, !isValidating else { return }

        let storedKey: String?
        do {
            storedKey = try await keyStore.read()
        } catch {
            // Okuma *hatası* "anahtar yok" değildir: kilitli keychain, karanlık
            // uyanış (dark wake) ya da geçici securityd sorunu. Pro kullanıcı bu
            // yüzden ücretsize düşmesin; son durum korunur, sonraki turda yeniden denenir.
            // Anahtarın gerçekten olmaması (`errSecItemNotFound`) hata değil `nil` döner.
            EdgelarkLog.app.error("Couldn't read Keychain, keeping last state: \(String(describing: error))")
            return
        }
        hasStoredKey = storedKey != nil
        guard let storedKey else {
            state = .free
            return
        }

        isValidating = true
        defer { isValidating = false }

        do {
            apply(try await validator.validate(key: storedKey, organizationID: organizationID))
        } catch {
            state = LicensePolicy.stateAfterUnreachable(cached: loadCache(), now: now())
            EdgelarkLog.app.notice("Couldn't verify license, keeping last state: \(String(describing: error))")
        }
    }

    // MARK: İç işler

    /// Sunucu yanıtını duruma çevirir ve başarılı bir sunucu cevabı olduğu için önbelleğe yazar.
    private func apply(_ outcome: LicenseValidationOutcome) {
        let timestamp = now()
        switch outcome {
        case .recognized(let response):
            state = LicensePolicy.state(from: response, now: timestamp)
            displayKey = response.displayKey
        case .rejected(let reason):
            state = .invalid(reason: reason)
        }
        lastValidatedAt = timestamp
        saveCache(CachedLicense(state: state, validatedAt: timestamp))
    }

    private func restoreFromCache() {
        guard let cached = loadCache() else { return }
        lastValidatedAt = cached.validatedAt
        // Açılışta ağ henüz yoksa bile son durum hemen görünür; grace burada da geçerli.
        state = LicensePolicy.stateAfterUnreachable(cached: cached, now: now())
    }

    private func loadCache() -> CachedLicense? {
        guard let data = defaults.data(forKey: Self.cacheDefaultsKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedLicense.self, from: data)
    }

    private func saveCache(_ cache: CachedLicense) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(cache) else { return }
        defaults.set(data, forKey: Self.cacheDefaultsKey)
    }
}
