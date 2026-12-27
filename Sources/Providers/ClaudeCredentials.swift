import CryptoKit
import Foundation
import Security

// MARK: - Keychain sözleşmesi
//
// Claude Code, OAuth belirtecini macOS giriş anahtar zincirine generic-password
// olarak yazar:
//
//   servis : "Claude Code-credentials"                    (varsayılan ~/.claude)
//            "Claude Code-credentials-<sha256(yol)[0..<8]>" (CLAUDE_CONFIG_DIR ile)
//   hesap  : macOS kullanıcı adı
//   veri   : {"claudeAiOauth":{"accessToken":"…","refreshToken":"…",
//             "expiresAt":1789992000000,"scopes":[…],"subscriptionType":"max"}}
//
// Belirteç yenilenirken Claude Code **yeni bir öğe** ekler, eskisini
// güncellemez; bu yüzden aynı servis altında birden fazla öğe birikir ve
// `kSecMatchLimitOne` rastgele (çoğu zaman süresi dolmuş) birini döndürür.
// Buradaki okuyucu önce yalnız öznitelikleri sayar (bu **asla** izin diyaloğu
// çıkarmaz), `kSecAttrModificationDate`'e göre en yenisini seçer, sonra yalnız
// onun verisini ister. Diyalog çıkarabilen tek çağrı bu ikincisidir.

/// Bir keychain okumasının sonucu. Ya gizli veri ya da neden okunamadığı.
nonisolated public enum KeychainReadOutcome: Sendable {
    /// Veri okundu; `modifiedAt` öğenin sahibi tarafından son yazıldığı an.
    case found(Data, modifiedAt: Date?)
    /// Servis altında hiç öğe yok.
    case notFound
    /// Öğe var ama erişim verilmedi: kullanıcı reddetti ya da diyalog
    /// gösterilmesine izin verilmeyen bir okumada diyalog gerekti.
    case refused(OSStatus)
    /// Kimlik bilgisiyle ilgisi olmayan geçici durum (uyku sonrası "dark wake").
    case transient(OSStatus)
    /// Beklenmeyen hata.
    case failed(OSStatus)
}

/// Anahtar zinciri okuma sözleşmesi. Gerçek uygulama ``SystemKeychain``,
/// testlerde sahte bir uygulama kullanılır — testler gerçek keychain'e dokunmaz.
nonisolated public protocol KeychainReading: Sendable {
    /// Verilen servis adlarındaki generic-password öğelerinden **en yenisinin**
    /// verisini okur.
    ///
    /// - Parameter interactive: `true` ise macOS "Edgelark erişmek istiyor"
    ///   diyaloğu gösterilebilir. `false` ise diyalog gerekiyorsa gösterilmez
    ///   ve sonuç `.refused(errSecInteractionNotAllowed)` olur.
    func readNewestGenericPassword(services: [String], interactive: Bool) -> KeychainReadOutcome

    /// En yeni öğenin sahibi tarafından son yazıldığı an. Yalnız öznitelik
    /// okur, **asla** diyalog çıkarmaz; öğe yoksa `nil`.
    ///
    /// Reddedilmiş bir etkileşimsiz okumadan sonra keychain'e, Claude Code yeni
    /// bir öğe yazana kadar bir daha dokunulmaz — bu damga onu söyler.
    func newestModificationDate(services: [String]) -> Date?
}

// MARK: - Gerçek keychain

/// `SecItemCopyMatching` ile giriş anahtar zincirini okur.
nonisolated public struct SystemKeychain: KeychainReading {
    /// `errSecInDarkWake` — uykudan uyanırken diyalog gösterilemez; geçici.
    public static let errSecInDarkWake: OSStatus = -25320
    /// `errAuthorizationInternal` — uyku öncesi gözlenen geçici red.
    public static let errAuthorizationInternal: OSStatus = -60008

    /// Süreç genelindeki etkileşim anahtarını serileştirir: iki okuyucu iç içe
    /// kapatıp açsa anahtar kapalı kalabilir ve diyalog bir daha görünmezdi.
    private static let interactionLock = NSLock()

    /// Öğe sahibinin `security` aracıyla yazdığı öğeler, bölüm listesinde
    /// (partition list) yalnız Apple araçlarını kabul eder; "Her Zaman İzin Ver"
    /// bile bazı makinelerde tutmaz. Etkileşimsiz okuma reddedildiğinde, kullanıcı
    /// **açıkça** reddetmemişse, Apple imzalı `/usr/bin/security` ile aynı öğe
    /// okunur — bu araç bölüm listesinde olduğundan diyalog çıkmaz.
    public let rescueWithSecurityTool: Bool

    public init(rescueWithSecurityTool: Bool = true) {
        self.rescueWithSecurityTool = rescueWithSecurityTool
    }

    public func readNewestGenericPassword(services: [String], interactive: Bool) -> KeychainReadOutcome {
        guard let match = Self.newestMatch(services: services) else { return .notFound }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecValuePersistentRef: match.persistentRef,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]

        var result: CFTypeRef?
        let status = Self.copyMatching(query, interactive: interactive, result: &result)

        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { return .failed(status) }
            return .found(data, modifiedAt: match.modifiedAt)
        case errSecItemNotFound:
            return .notFound
        case errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed:
            // Kilitli anahtar zinciri (uyanış sonrası, ekran kilidi) bir ret
            // değildir: kullanıcı kilidi açınca bir sonraki yoklama okur. Bu
            // durumda `security` aracı da kilit diyaloğunu bekleyip asılı kalır.
            if !interactive, Self.isDefaultKeychainLocked() {
                return .transient(status)
            }
            // Kurtarma etkileşim kilidinin **dışında**: araç asılı kalsa bile
            // başka bir okuyucu (ör. kullanıcının diyalog isteği) beklemez.
            if !interactive, rescueWithSecurityTool, let account = match.account,
               let rescued = Self.readViaSecurityTool(service: match.service, account: account) {
                return .found(rescued, modifiedAt: match.modifiedAt)
            }
            return .refused(status)
        case Self.errSecInDarkWake, Self.errAuthorizationInternal:
            return .transient(status)
        default:
            return .failed(status)
        }
    }

    public func newestModificationDate(services: [String]) -> Date? {
        Self.newestMatch(services: services)?.modifiedAt
    }

    // MARK: Öznitelik sayımı (diyalogsuz)

    /// Bir öğenin gizli verisi dışındaki kimliği.
    public struct Match: Sendable {
        public var modifiedAt: Date?
        /// `SecItemCopyMatching` dışında anlamsız; öğeyi yeniden aramadan bulur.
        public var persistentRef: Data
        public var service: String
        public var account: String?

        public init(modifiedAt: Date?, persistentRef: Data, service: String, account: String?) {
            self.modifiedAt = modifiedAt
            self.persistentRef = persistentRef
            self.service = service
            self.account = account
        }
    }

    /// Verilen servislerin tümünde en son yazılmış öğe. Yalnız öznitelik ister;
    /// **asla** diyalog çıkarmaz.
    public static func newestMatch(services: [String]) -> Match? {
        services
            .compactMap { newestMatch(service: $0) }
            .max { ($0.modifiedAt ?? .distantPast) < ($1.modifiedAt ?? .distantPast) }
    }

    private static func newestMatch(service: String) -> Match? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecReturnAttributes: true,
            kSecReturnPersistentRef: true,
            kSecMatchLimit: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        // Tek eşleşme dizi değil sözlük olarak döner.
        let items = (result as? [[CFString: Any]]) ?? (result as? [CFString: Any]).map { [$0] } ?? []
        return winner(among: items)
    }

    /// Seçimin kendisi — sorgudan ayrı, test edilebilir: kopyalar arasından
    /// en yeni olan kazanır. Değişiklik tarihi olmayan bir kopya atılmaz,
    /// yalnız sıralamada en sona düşer.
    public static func winner(among items: [[CFString: Any]]) -> Match? {
        items
            .compactMap { item -> Match? in
                guard let ref = item[kSecValuePersistentRef] as? Data else { return nil }
                return Match(
                    modifiedAt: item[kSecAttrModificationDate] as? Date,
                    persistentRef: ref,
                    service: item[kSecAttrService] as? String ?? "",
                    account: item[kSecAttrAccount] as? String
                )
            }
            .max { ($0.modifiedAt ?? .distantPast) < ($1.modifiedAt ?? .distantPast) }
    }

    /// `SecItemCopyMatching`, etkileşim anahtarı istenen konumdayken. Kilit
    /// yalnız bu çağrıyı kapsar; ne `security` aracı ne başka bir bekleme
    /// kilit tutulurken yapılır.
    private static func copyMatching(_ query: [CFString: Any], interactive: Bool, result: inout CFTypeRef?) -> OSStatus {
        var query = query
        interactionLock.lock()
        defer { interactionLock.unlock() }

        var wasAllowed: DarwinBoolean = true
        if !interactive {
            // Eski (dosya tabanlı) öğeler `kSecUseAuthenticationUIFail`'i yok
            // sayar; süreç genelindeki anahtar onları da kapsar. İkisi birlikte.
            SecKeychainGetUserInteractionAllowed(&wasAllowed)
            SecKeychainSetUserInteractionAllowed(false)
            query[kSecUseAuthenticationUI] = kSecUseAuthenticationUIFail
        }
        defer { if !interactive { SecKeychainSetUserInteractionAllowed(wasAllowed.boolValue) } }

        return SecItemCopyMatching(query as CFDictionary, &result)
    }

    /// Varsayılan anahtar zinciri kilitli mi? Durum okunamazsa `false` —
    /// emin olmadığımız yerde eski davranış (kurtarma denemesi) sürer.
    private static func isDefaultKeychainLocked() -> Bool {
        var status: SecKeychainStatus = 0
        guard SecKeychainGetStatus(nil, &status) == errSecSuccess else { return false }
        return status & SecKeychainStatus(kSecUnlockStateStatus) == 0
    }

    // MARK: `security` aracı

    /// `security` aracının en uzun çalışma süresi. Sağlıklı bir okuma
    /// milisaniyeler sürer; kilitli zincirde araç kilit diyaloğunu sonsuza dek
    /// bekleyebiliyor ve o sürede tüm Claude yoklaması donuyordu.
    public static let securityToolTimeout: TimeInterval = 3

    /// `/usr/bin/security find-generic-password -w` — Apple imzalıdır ve öğeyi
    /// yazan araçla aynı bölüm listesindedir; diyalog çıkarmadan okur.
    /// Gizli veri doğrudan sürece döner; hiçbir yere yazılmaz, loglanmaz.
    private static func readViaSecurityTool(service: String, account: String) -> Data? {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        tool.arguments = ["find-generic-password", "-a", account, "-s", service, "-w"]
        let out = Pipe()
        tool.standardOutput = out
        tool.standardError = FileHandle.nullDevice
        tool.standardInput = FileHandle.nullDevice
        let exited = DispatchSemaphore(value: 0)
        tool.terminationHandler = { _ in exited.signal() }
        do {
            try tool.run()
        } catch {
            return nil
        }
        // Boru ayrı kuyrukta boşaltılır: dolarsa araç yazamaz ve çıkamaz.
        let output = SecurityToolOutput()
        DispatchQueue.global(qos: .utility).async {
            output.store(out.fileHandleForReading.readDataToEndOfFile())
        }
        guard exited.wait(timeout: .now() + securityToolTimeout) == .success else {
            tool.terminate()
            if exited.wait(timeout: .now() + 0.5) == .timedOut {
                kill(tool.processIdentifier, SIGKILL)
            }
            return nil
        }
        guard tool.terminationStatus == 0, let data = output.wait(seconds: 1) else { return nil }
        var trimmed = data
        while trimmed.last == 0x0A || trimmed.last == 0x0D { trimmed.removeLast() }
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// `security` aracının çıktısını okuma kuyruğundan çağırana taşır.
nonisolated private final class SecurityToolOutput: @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var data: Data?

    func store(_ data: Data) {
        lock.lock()
        self.data = data
        lock.unlock()
        ready.signal()
    }

    /// Okuma verilen süre içinde biterse çıktı; bitmezse `nil`.
    func wait(seconds: TimeInterval) -> Data? {
        guard ready.wait(timeout: .now() + seconds) == .success else { return nil }
        lock.lock(); defer { lock.unlock() }
        return data
    }
}

// MARK: - Kimlik bilgisi

/// Claude Code'un anahtar zincirindeki OAuth belirteci. Edgelark yalnız **okur**;
/// yenilemek Claude Code'un işidir — başkasının kimlik bilgisini yazmayız.
nonisolated public struct ClaudeCredentials: Hashable, Sendable {
    public var accessToken: String
    public var expiresAt: Date
    /// `"pro"`, `"max"` … — okumanın hangi plana ait olduğunu göstermek için.
    public var subscriptionType: String?

    public init(accessToken: String, expiresAt: Date, subscriptionType: String? = nil) {
        self.accessToken = accessToken
        self.expiresAt = expiresAt
        self.subscriptionType = subscriptionType
    }

    /// Verilen anda süresi dolmuş mu? Dolmuşsa belirteç **kullanılmaz**.
    public func isExpired(at now: Date = .now) -> Bool { expiresAt <= now }
}

/// Kimlik bilgisi okunamama sebepleri. Her biri kullanıcıya gösterilen,
/// **eyleme dönük** Türkçe bir ipucuna çevrilir.
nonisolated public enum ClaudeCredentialError: Error, Hashable, Sendable {
    /// Servis altında hiç öğe yok: Claude Code'da hiç giriş yapılmamış.
    case notFound
    /// Öğe var ama `accessToken` boş: Claude Code'dan çıkış yapılmış.
    case signedOut
    /// Belirtecin süresi dolmuş; Claude Code çalıştırılınca yenilenir.
    case expired(Date)
    /// JSON beklenen şekilde değil.
    case malformed
    /// Etkileşimsiz okumada diyalog gerekti — kullanıcı henüz izin vermedi.
    case accessNotGranted
    /// Kullanıcı diyalogda açıkça reddetti; tıklayana kadar tekrar sorulmaz.
    case accessRefused
    /// Geçici sistem durumu; bir sonraki yoklamada kendiliğinden düzelir.
    case transient(OSStatus)
    /// Beklenmeyen keychain hatası.
    case failed(OSStatus)

    /// `needsAuth` satırının altındaki eylem metni. Ters tırnaklı komut panoya
    /// kopyalanır (`AgentHUDModule.performAuthAction`).
    public var authHint: String {
        switch self {
        case .notFound:
            String(localized: "Not signed in to Claude Code: run `claude` in a terminal and sign in.")
        case .signedOut:
            String(localized: "Signed out of Claude Code: run `claude` in a terminal and sign in.")
        case .expired:
            String(localized: "Claude Code token expired: run `claude` in a terminal to sign in again.")
        case .malformed:
            String(localized: "Couldn't decode Claude Code credentials: run `claude` in a terminal to sign in again.")
        case .accessNotGranted:
            String(localized: "Keychain access needed: click this row and choose \"Always Allow\" in the dialog.")
        case .accessRefused:
            String(localized: "Keychain access denied: click this row to be asked again.")
        case .transient:
            String(localized: "The keychain isn't responding right now; retrying shortly.")
        case .failed(let status):
            String(localized: "Couldn't read the keychain (\(status)): run `claude` in a terminal to sign in again.")
        }
    }

    /// Bu hata kullanıcıya `needsAuth` olarak mı gösterilmeli? Geçici hatalar
    /// eski okumayı korur, giriş istemez.
    public var isTransient: Bool {
        if case .transient = self { return true }
        return false
    }
}

/// Keychain içeriğinin saf ayrıştırıcıları ve servis adı türetimi.
nonisolated public enum ClaudeCredentialParsing {
    /// Varsayılan profilin servisi.
    public static let defaultService = "Claude Code-credentials"

    /// Keychain verisini kimlik bilgisine çevirir.
    public static func decode(_ data: Data) throws -> ClaudeCredentials {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let oauth = root["claudeAiOauth"], case .object = oauth
        else { throw ClaudeCredentialError.malformed }

        let token = oauth["accessToken"]?.stringValue ?? ""
        let expiresMilliseconds = oauth["expiresAt"]?.doubleValue ?? 0
        // Claude Code çıkışta öğeyi `accessToken: ""`, `expiresAt: 0` ile yeniden
        // yazar. Bu "hiç giriş yapılmadı" değil, "çıkış yapıldı"dır.
        guard !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClaudeCredentialError.signedOut
        }
        return ClaudeCredentials(
            accessToken: token,
            expiresAt: ProviderIO.dateFromEpochMilliseconds(expiresMilliseconds) ?? .distantPast,
            subscriptionType: oauth["subscriptionType"]?.stringValue
        )
    }

    /// Bir yapılandırma dizininin belirtecinin yazılmış olabileceği servisler,
    /// tercih sırasıyla. Okuma sırasında hepsinde en yeni öğe kazanır.
    ///
    /// Claude Code, `CLAUDE_CONFIG_DIR` ayarlıyken servise dizin yolunun
    /// SHA-256'sının ilk 8 onaltılık hanesini ekler; ayarsızken çıplak adı
    /// kullanır. `~/.claude-<slug>` profilleri için hem hash'li hem `<slug>`
    /// sonekli ad denenir — öznitelik sayımı diyalog çıkarmadığından fazladan
    /// aday bedava.
    public static func keychainServices(forConfigDirectory directory: URL, home: URL = EdgelarkPaths.home) -> [String] {
        let path = directory.standardizedFileURL.path
        let hashed = "\(defaultService)-\(keychainSuffix(forPath: path))"
        let defaultDirectory = home.appendingPathComponent(".claude", isDirectory: true).standardizedFileURL.path
        if path == defaultDirectory { return [hashed, defaultService] }
        let name = directory.lastPathComponent
        if name.hasPrefix(".claude-"), name.count > ".claude-".count {
            return [hashed, "\(defaultService)-\(name.dropFirst(".claude-".count))"]
        }
        return [hashed]
    }

    /// Claude Code'un kuralı: yolun SHA-256'sının ilk 8 onaltılık hanesi.
    public static func keychainSuffix(forPath path: String) -> String {
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(8).description
    }
}

// MARK: - Önbellekli okuyucu

/// Bir profilin belirtecini, keychain'in izin verdiği kadar seyrek okur.
///
/// - Belirteç süresi dolana ya da sunucu reddedene kadar önbellekte kalır
///   (Claude Code saatte bir yeniler → saatte bir okuma, dakikada iki değil).
/// - **Diyalog yalnız izinle çıkar.** Zamanlayıcıdan gelen okumalar etkileşimsizdir;
///   ``allowPrompt()`` çağrılmışsa (panel açıldı / kullanıcı tıkladı) bir
///   sonraki okuma diyalog gösterebilir. İzin ``promptWindow`` içinde
///   kullanılmazsa düşer; diyalog asla bir zamanlayıcıdan çıkmaz.
/// - Kullanıcı diyalogda **reddettiyse** bu hatırlanır ve tıklayana kadar
///   keychain'e dokunulmaz — sessizce tekrar deneme yok.
///
/// MainActor dışıdır; ``ClaudeCodeProvider`` `fetch()` içinden çağırır.
nonisolated public final class ClaudeCredentialStore: @unchecked Sendable {
    /// "İzin ver" tıklamasından sonra diyalog hakkının geçerli kaldığı süre.
    public static let promptWindow: TimeInterval = 60
    /// Kullanıcının reddini kalıcı tutan `UserDefaults` anahtarı.
    public static let refusalKey = "edgelark.provider.claude.keychainRefused"

    public let services: [String]
    private let keychain: any KeychainReading
    private let defaults: UserDefaults?
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var cached: ClaudeCredentials?
    private var promptPermittedUntil: Date?
    private var refusedInMemory = false
    /// Etkileşimsiz okuma reddedildiğinde en yeni öğenin damgası. Damga
    /// değişmedikçe (Claude Code yeni öğe yazmadıkça) keychain'e dokunulmaz;
    /// `allowPrompt()` bunu sıfırlar.
    private var deniedStamp: Date??

    /// - Parameters:
    ///   - keychain: gerçek ya da sahte okuyucu.
    ///   - services: denenecek servis adları (bkz. `ClaudeCredentialParsing.keychainServices`).
    ///   - defaults: reddin kalıcı tutulacağı yer; testlerde `nil` (bellek içi).
    public init(
        keychain: any KeychainReading = SystemKeychain(),
        services: [String] = ClaudeCredentialParsing.keychainServices(
            forConfigDirectory: EdgelarkPaths.home.appendingPathComponent(".claude", isDirectory: true)
        ),
        defaults: UserDefaults? = .standard,
        clock: @escaping @Sendable () -> Date = { .now }
    ) {
        self.keychain = keychain
        self.services = services
        self.defaults = defaults
        self.clock = clock
    }

    /// Panel açıldı ya da kullanıcı satıra tıkladı: bir sonraki okuma macOS
    /// diyaloğunu gösterebilir. Önceki bir ret de bununla geri alınır.
    public func allowPrompt() {
        lock.lock()
        promptPermittedUntil = clock().addingTimeInterval(Self.promptWindow)
        cached = nil
        deniedStamp = nil
        lock.unlock()
    }

    /// Diyalog hakkı bekliyor mu (verildi, henüz harcanmadı)?
    public var isPromptPending: Bool {
        lock.lock(); defer { lock.unlock() }
        guard let until = promptPermittedUntil else { return false }
        return clock() < until
    }

    /// Kullanıcı diyalogda reddetmiş ve henüz yeniden sormamış mı?
    public var isRefused: Bool {
        lock.lock(); defer { lock.unlock() }
        return readRefusal()
    }

    /// Sunucu belirteci reddettiğinde (401/403): eldeki kopya yanlış olabilir
    /// (başka hesapla giriş yapılmıştır); bir sonraki okuma keychain'den gelir.
    public func forget() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    /// Süresi dolmamış bir kimlik bilgisi döndürür ya da sebebiyle fırlatır.
    public func load() throws -> ClaudeCredentials {
        let now = clock()

        lock.lock()
        if let cached, !cached.isExpired(at: now) {
            lock.unlock()
            return cached
        }
        // Hak bir kez kullanılır: reddedilse bile bir sonraki yoklamaya kalmaz.
        var interactive = false
        if let until = promptPermittedUntil {
            promptPermittedUntil = nil
            interactive = now < until
        }
        let refused = readRefusal()
        let denied = deniedStamp
        lock.unlock()

        if refused, !interactive { throw ClaudeCredentialError.accessRefused }

        // Daha önce sorulmadan reddedildiyse ve öğe değişmediyse tekrar deneme:
        // her 30 sn'de bir keychain'i dürtmenin faydası yok, maliyeti var.
        if !interactive, let denied, keychain.newestModificationDate(services: services) == denied {
            throw ClaudeCredentialError.accessNotGranted
        }

        // Keychain okuması kilit dışında: diyalog açıkken MainActor'daki
        // `allowPrompt()` bloklanmasın.
        let outcome = keychain.readNewestGenericPassword(services: services, interactive: interactive)

        switch outcome {
        case .found(let data, _):
            let credentials = try ClaudeCredentialParsing.decode(data)
            lock.lock()
            deniedStamp = nil
            if interactive { writeRefusal(false) }
            if credentials.isExpired(at: now) {
                cached = nil
                lock.unlock()
                throw ClaudeCredentialError.expired(credentials.expiresAt)
            }
            cached = credentials
            lock.unlock()
            return credentials

        case .notFound:
            throw ClaudeCredentialError.notFound

        case .refused:
            if interactive {
                // Yalnız diyaloğun kendi cevabı kaydedilir; arka plandaki bir
                // "sorulmadan red" kimsenin hayır demesi değildir.
                lock.lock()
                writeRefusal(true)
                lock.unlock()
                throw ClaudeCredentialError.accessRefused
            }
            let stamp = keychain.newestModificationDate(services: services)
            lock.lock()
            deniedStamp = .some(stamp)
            lock.unlock()
            throw ClaudeCredentialError.accessNotGranted

        case .transient(let status):
            throw ClaudeCredentialError.transient(status)

        case .failed(let status):
            throw ClaudeCredentialError.failed(status)
        }
    }

    // Kilit tutulurken çağrılır.
    private func readRefusal() -> Bool {
        defaults?.bool(forKey: Self.refusalKey) ?? refusedInMemory
    }

    private func writeRefusal(_ refused: Bool) {
        if let defaults {
            if refused { defaults.set(true, forKey: Self.refusalKey) } else { defaults.removeObject(forKey: Self.refusalKey) }
        } else {
            refusedInMemory = refused
        }
    }
}
