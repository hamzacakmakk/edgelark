import Foundation

// MARK: - Kimlik

/// Bir AI sağlayıcısının kararlı kimliği. Yapılandırmada ve diskteki önbellekte
/// bu değer saklanır, dolayısıyla asla değiştirilmez.
nonisolated public struct ProviderID: Hashable, Codable, Sendable, RawRepresentable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public static let claudeCode = ProviderID("claude-code")
    public static let codex = ProviderID("codex")
    public static let cursor = ProviderID("cursor")
    public static let copilot = ProviderID("copilot")
}

/// Bir sağlayıcının verisinin ne kadar güvenilir olduğunu beyan eder.
///
/// Bu değer kullanıcıya gösterilir: "türetilmiş" bir sayı, satıcının resmî olarak
/// yayımladığı bir sayı kadar güvenilir değildir ve Edgelark bunu gizlemez.
/// `PLAN.md` bölüm 7'deki risk maddesinin arayüz karşılığıdır.
nonisolated public enum Fidelity: String, Codable, Sendable, CaseIterable {
    /// Satıcının yayımladığı, belgelenmiş API'den gelir.
    case official
    /// Satıcının kendi yanıtlarından/yerel dosyalarından çıkarılmıştır.
    /// Satıcı şemayı değiştirirse kırılabilir — bu yüzden ayrı işaretlenir.
    case derived
    /// Kullanıcının elle yapıştırdığı kimlik bilgisi veya bütçe ile hesaplanır.
    case manual

    /// Satır altında gösterilen kısa Türkçe etiket.
    public var badge: String {
        switch self {
        case .official: String(localized: "official")
        case .derived: String(localized: "derived")
        case .manual: String(localized: "manual")
        }
    }
}

// MARK: - Durum

/// Bir sağlayıcının son yoklamasının sonucu.
///
/// **Mutlak kural:** veri alınamadığında uydurma sayı üretilmez. Bu enum'un
/// `ok` dışındaki her değeri arayüzde görünür bir işarete dönüşür.
nonisolated public enum ProviderStatus: Hashable, Codable, Sendable {
    /// Taze ve güvenilir okuma.
    case ok
    /// Yeni veri alınamadı; gösterilen değer verilen andan kalma.
    case stale(since: Date)
    /// Kimlik doğrulaması / kurulum gerekiyor. Satır bir eylem düğmesi gösterir.
    case needsAuth
    /// Beklenmedik hata. Mesaj kullanıcıya olduğu gibi gösterilir.
    case error(String)

    /// Bu durum kullanıcının dikkatini gerektiriyor mu?
    public var needsAttention: Bool {
        if case .ok = self { return false }
        return true
    }

    /// Satır altında gösterilecek kısa Türkçe açıklama; `ok` için `nil`.
    public var localizedSummary: String? {
        switch self {
        case .ok: nil
        case .stale(let since): String(localized: "stale — \(Self.relativeText(since))")
        case .needsAuth: String(localized: "sign-in needed")
        case .error(let message): message
        }
    }

    private static func relativeText(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = AppLocale.current
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

// MARK: - Oturum

/// Bir agent oturumunun yaşam durumu.
nonisolated public enum SessionState: String, Codable, Sendable, CaseIterable {
    /// Agent şu an çalışıyor.
    case running
    /// Agent durdu ve kullanıcıdan girdi bekliyor.
    case waitingForInput
    /// Oturum sona erdi (süreç yok).
    case finished

    /// VoiceOver ve satır altı için Türkçe karşılık.
    public var localizedName: String {
        switch self {
        case .running: String(localized: "running")
        case .waitingForInput: String(localized: "waiting for input")
        case .finished: String(localized: "finished")
        }
    }

    /// Duruma karşılık gelen SF Symbol (SF Symbols 7).
    public var symbolName: String {
        switch self {
        case .running: "circle.dotted.circle"
        case .waitingForInput: "hand.raised"
        case .finished: "checkmark.circle"
        }
    }
}

/// Tek bir agent oturumu — Agent HUD'ın Codenotch'tan ayrıldığı yer.
/// Yalnız limit değil, *hangi projede kaç dakikadır ne yaptığı* burada durur.
nonisolated public struct AgentSession: Identifiable, Hashable, Codable, Sendable {
    /// Sağlayıcı içinde kararlı kimlik (Claude Code için `sessionId`).
    public var id: String
    /// Oturumu üreten sağlayıcı.
    public var providerID: ProviderID
    /// Kullanıcıya gösterilen ad — sağlayıcının verdiği başlık ya da proje adı.
    public var title: String
    /// Oturumun koştuğu dizin; çözümlenemezse `nil`.
    public var projectPath: String?
    /// Oturumun başladığı an.
    public var startedAt: Date
    /// Son gözlenen etkinlik anı.
    public var updatedAt: Date
    /// Yaşam durumu.
    public var state: SessionState
    /// Öne alma seçeneği için, oturumu barındıran GUI uygulamasının bundle kimliği.
    /// Terminalde koşan CLI oturumları için `nil` olur ve öne alma atlanır.
    public var hostBundleID: String?

    public init(
        id: String,
        providerID: ProviderID,
        title: String,
        projectPath: String? = nil,
        startedAt: Date,
        updatedAt: Date,
        state: SessionState,
        hostBundleID: String? = nil
    ) {
        self.id = id
        self.providerID = providerID
        self.title = title
        self.projectPath = projectPath
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.state = state
        self.hostBundleID = hostBundleID
    }

    /// Proje yolunun son bileşeni — satırda gösterilen kısa ad.
    public var projectName: String? {
        guard let projectPath, !projectPath.isEmpty else { return nil }
        return URL(fileURLWithPath: projectPath).lastPathComponent
    }

    /// Oturumun verilen ana kadar sürdüğü süre.
    public func duration(at now: Date = .now) -> TimeInterval {
        max(0, (state == .finished ? updatedAt : now).timeIntervalSince(startedAt))
    }

    /// Bu oturum verilen proje yoluna mı ait? `contextDidChange` sonrası
    /// listeyi sıralamak için kullanılır.
    public func belongs(to root: URL?) -> Bool {
        guard let root, let projectPath else { return false }
        let mine = URL(fileURLWithPath: projectPath).standardizedFileURL.path
        let theirs = root.standardizedFileURL.path
        return mine == theirs || mine.hasPrefix(theirs + "/")
    }
}

// MARK: - Limit penceresi

/// Limit penceresinin türü. Süre bilinmiyorsa `unknown` kullanılır — tahmin edilmez.
nonisolated public enum LimitWindowKind: String, Codable, Sendable {
    case rolling5Hours
    case daily
    case weekly
    case monthly
    case unknown

    /// Panelde pencerenin yanında gösterilen Türkçe etiket.
    /// Ek getirilerek üretilmez — Türkçe ünlü uyumu elle yazılır.
    public var localizedName: String {
        switch self {
        case .rolling5Hours: String(localized: "5-hour window")
        case .daily: String(localized: "daily window")
        case .weekly: String(localized: "weekly window")
        case .monthly: String(localized: "monthly window")
        case .unknown: String(localized: "window")
        }
    }

    /// Dakika cinsinden pencere uzunluğundan türü çözer (Codex `window_minutes`).
    public static func from(windowMinutes: Int) -> LimitWindowKind {
        switch windowMinutes {
        case 300: .rolling5Hours
        case 1440: .daily
        case 10080: .weekly
        case 40320...44640: .monthly
        default: .unknown
        }
    }
}

/// Bir limitin zaman penceresi. `resetsAt` bilinmiyorsa `nil` bırakılır;
/// arayüz geri sayım yerine "—" gösterir.
nonisolated public struct LimitWindow: Hashable, Codable, Sendable {
    public var kind: LimitWindowKind
    /// Pencerenin toplam uzunluğu; bilinmiyorsa `nil`.
    public var duration: TimeInterval?
    /// Pencerenin başladığı an; bilinmiyorsa `nil`.
    public var startedAt: Date?
    /// Limitin sıfırlanacağı an; bilinmiyorsa `nil`.
    public var resetsAt: Date?

    public init(
        kind: LimitWindowKind,
        duration: TimeInterval? = nil,
        startedAt: Date? = nil,
        resetsAt: Date? = nil
    ) {
        self.kind = kind
        self.duration = duration
        self.startedAt = startedAt
        self.resetsAt = resetsAt
    }

    /// Sıfırlanmaya kalan süre; `resetsAt` yoksa veya geçmişse `nil`.
    public func timeRemaining(at now: Date = .now) -> TimeInterval? {
        guard let resetsAt else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        return remaining > 0 ? remaining : nil
    }
}

// MARK: - Tüketim

/// Tüketim oranının neye dayandığı. Kullanıcı bir sayıya bakarken onun
/// nereden geldiğini görebilmelidir.
nonisolated public enum ConsumptionBasis: Hashable, Codable, Sendable {
    /// Satıcının kendi yanıtında bildirdiği yüzde (Codex `used_percent`,
    /// Copilot `percent_remaining`).
    case vendorReported
    /// Yerel kayıtlardan sayılan token, kullanıcının belirlediği bütçeye oranlanır.
    case tokenBudget(used: Int, limit: Int)
    /// Sayılan istek/etkileşim, satıcının bildirdiği hakka oranlanır.
    case requestBudget(used: Int, limit: Int)

    /// Panelde yardımcı metin olarak gösterilecek kısa açıklama.
    public var localizedDetail: String? {
        switch self {
        case .vendorReported:
            nil
        case .tokenBudget(let used, let limit):
            "\(Self.compact(used)) / \(Self.compact(limit)) token"
        case .requestBudget(let used, let limit):
            "\(used) / \(limit)"
        }
    }

    private static func compact(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 1
        if value >= 1_000_000 {
            return (formatter.string(from: NSNumber(value: Double(value) / 1_000_000)) ?? "\(value)") + "M"
        }
        if value >= 1_000 {
            return (formatter.string(from: NSNumber(value: Double(value) / 1_000)) ?? "\(value)") + "B"
        }
        return "\(value)"
    }
}

/// Ölçülmüş tüketim. Bu tip **yalnız gerçek bir ölçüm varsa** üretilir;
/// ölçüm yoksa `UsageLimit.consumption` `nil` bırakılır ve halka boş çizilir.
nonisolated public struct Consumption: Hashable, Codable, Sendable {
    /// 0...1 aralığına kırpılmış tüketim oranı.
    public let ratio: Double
    /// Oranın dayanağı.
    public let basis: ConsumptionBasis

    public init(ratio: Double, basis: ConsumptionBasis) {
        self.ratio = ratio.isFinite ? min(max(ratio, 0), 1) : 0
        self.basis = basis
    }

    /// Kalan yüzde — panelde gösterilen ana sayı.
    public var remainingPercent: Int { Int((1 - ratio) * 100 + 0.5) }
    /// Tüketilen yüzde.
    public var usedPercent: Int { Int(ratio * 100 + 0.5) }
}

/// Tek bir limit satırı. Bir sağlayıcının birden fazla penceresi olabilir
/// (Codex: 5 saat + hafta · Copilot: chat + completions + premium).
nonisolated public struct UsageLimit: Identifiable, Hashable, Codable, Sendable {
    /// Sağlayıcı içinde kararlı kimlik (`"5h"`, `"week"`, `"chat"` …).
    public var id: String
    /// Kullanıcıya gösterilen Türkçe etiket.
    public var label: String
    /// Ölçülmüş tüketim; **ölçülemediyse `nil` — asla 0 yazılmaz.**
    public var consumption: Consumption?
    /// Zaman penceresi.
    public var window: LimitWindow
    /// Satıcı bu limiti sınırsız olarak bildirdiyse `true`.
    public var isUnlimited: Bool

    public init(
        id: String,
        label: String,
        consumption: Consumption? = nil,
        window: LimitWindow,
        isUnlimited: Bool = false
    ) {
        self.id = id
        self.label = label
        self.consumption = consumption
        self.window = window
        self.isUnlimited = isUnlimited
    }
}

// MARK: - Anlık görüntü

/// Bir sağlayıcının tek bir yoklamasının tüm sonucu.
///
/// `limits` boş veya `consumption` `nil` olabilir; bu bir hata değil, dürüst bir
/// "ölçemedim" beyanıdır. Arayüz bu durumda kesikli halka ve "—" gösterir.
nonisolated public struct ProviderSnapshot: Hashable, Codable, Sendable {
    public var providerID: ProviderID
    public var fidelity: Fidelity
    public var status: ProviderStatus
    /// Limit pencereleri; ilki ana göstergedir.
    public var limits: [UsageLimit]
    /// O an bilinen agent oturumları.
    public var sessions: [AgentSession]
    /// Bu okumanın alındığı an.
    public var capturedAt: Date
    /// Kullanıcıya gösterilecek ek bilgi (ör. "bütçe tanımlı değil").
    public var note: String?
    /// `needsAuth` durumunda eylem düğmesinin altındaki açıklama.
    public var authHint: String?

    public init(
        providerID: ProviderID,
        fidelity: Fidelity,
        status: ProviderStatus,
        limits: [UsageLimit] = [],
        sessions: [AgentSession] = [],
        capturedAt: Date = .now,
        note: String? = nil,
        authHint: String? = nil
    ) {
        self.providerID = providerID
        self.fidelity = fidelity
        self.status = status
        self.limits = limits
        self.sessions = sessions
        self.capturedAt = capturedAt
        self.note = note
        self.authHint = authHint
    }

    /// Halkada gösterilen ana limit.
    public var primaryLimit: UsageLimit? { limits.first }
    /// Ana limitin tüketim oranı; ölçülemediyse `nil`.
    public var consumptionRatio: Double? { primaryLimit?.consumption?.ratio }
    /// Ana limitin sıfırlanma anı.
    public var resetsAt: Date? { primaryLimit?.window.resetsAt }
    /// Şu an koşan bir oturum var mı? Halkadaki dönen yay buna bakar.
    public var hasRunningSession: Bool { sessions.contains { $0.state == .running } }
    /// Girdi bekleyen oturum var mı? Halkadaki kehribar nabız buna bakar.
    public var hasWaitingSession: Bool { sessions.contains { $0.state == .waitingForInput } }

    /// Kimlik doğrulaması gereken boş bir görüntü üretir.
    public static func needsAuth(
        _ id: ProviderID,
        fidelity: Fidelity,
        hint: String,
        at capturedAt: Date = .now
    ) -> ProviderSnapshot {
        ProviderSnapshot(
            providerID: id,
            fidelity: fidelity,
            status: .needsAuth,
            capturedAt: capturedAt,
            authHint: hint
        )
    }
}

// MARK: - Hata

/// Sağlayıcıların fırlattığı hatalar. Hepsi kullanıcıya gösterilebilir bir
/// Türkçe mesaja çevrilir; sessizce yutulan hata yoktur.
nonisolated public enum ProviderError: LocalizedError, Sendable {
    /// Veri kaynağı bu makinede yok.
    case notInstalled(String)
    /// Kimlik doğrulaması gerekiyor.
    case notAuthenticated(String)
    /// Dosya okunabildi ama beklenen şema yok — satıcı şemayı değiştirmiş olabilir.
    case schemaChanged(String)
    /// Yardımcı komut hata döndürdü.
    case commandFailed(command: String, status: Int32, message: String)
    /// Zaman aşımı.
    case timedOut(seconds: Int)
    /// Geri çekilme penceresi içindeyiz; bu yoklama atlandı.
    case backingOff(until: Date)
    /// Satıcı 429 döndürdü; verilen ana kadar uca gidilmez.
    case rateLimited(until: Date)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let what): String(localized: "\(what) wasn't found on this Mac")
        case .notAuthenticated(let what): String(localized: "Not signed in to \(what)")
        case .schemaChanged(let detail): String(localized: "Expected data schema not found: \(detail)")
        case .commandFailed(let command, let status, let message):
            String(localized: "`\(command)` exited with code \(status): \(message)")
        case .timedOut(let seconds): String(localized: "No response within \(seconds) s")
        case .backingOff(let until):
            String(localized: "Backing off — \(until.formatted(date: .omitted, time: .shortened))")
        case .rateLimited(let until):
            String(localized: "Vendor rate limit — retrying after \(until.formatted(date: .omitted, time: .shortened))")
        }
    }
}

// MARK: - Protokol

/// Bir AI sağlayıcısının Edgelark'a bağlanma sözleşmesi.
///
/// Uygulamalar `Sendable`'dır ve MainActor **dışında** çalışır; yalnız
/// ``UsageStore`` sonucu MainActor'da yayımlar. Sağlayıcılar durum tutmaz:
/// her `fetch()` çağrısı diskten/CLI'dan baştan okur.
nonisolated public protocol UsageProvider: Sendable {
    /// Kararlı kimlik.
    static var id: ProviderID { get }
    /// Kullanıcıya gösterilen ad.
    var displayName: String { get }
    /// Bu sağlayıcının veri sadakati.
    var fidelity: Fidelity { get }
    /// Tek bir okuma yapar. Hata fırlatabilir — ``UsageStore`` hatayı görünür kılar.
    func fetch() async throws -> ProviderSnapshot
    /// Tetikleyiciyi bilen okuma. Varsayılanı ``fetch()``; satıcı ucuna giden
    /// sağlayıcılar `.localChange`'de yakın tarihli resmî okumayı yeniden kullanır.
    func fetch(trigger: FetchTrigger) async throws -> ProviderSnapshot
}

/// Bir yoklamayı neyin başlattığı.
nonisolated public enum FetchTrigger: Hashable, Sendable {
    /// Zamanlayıcı, panel açılışı, kullanıcı tıklaması: resmî uç okunabilir.
    case scheduled
    /// Dosya izleyicisi: yalnız yerel kayıtlar değişti. Agent çalışırken bu
    /// saniyede bir gelir; her seferinde satıcı ucuna gitmek 429 demekti.
    case localChange
}

/// Kimlik bilgisini macOS Anahtar Zinciri'nden okuyan sağlayıcılar.
///
/// İlk okuma "Edgelark, … erişmek istiyor" diyaloğu çıkarır. `PLAN.md` §5.10:
/// bu diyalog **yalnız** panel ilk açıldığında ya da kullanıcı satıra
/// tıkladığında tetiklenir, uygulama açılışında ya da zamanlayıcıdan asla.
/// ``UsageStore/grantKeychainPrompt()`` bu kancayı çağırır.
nonisolated public protocol KeychainPromptGranting: UsageProvider {
    /// Bir sonraki yoklamada diyalog gösterilmesine izin verir.
    func allowKeychainPrompt()
    /// Verilmiş ama henüz harcanmamış bir diyalog hakkı var mı?
    var isKeychainPromptPending: Bool { get }
}

public extension UsageProvider {
    /// Var olan bir değer üzerinden kimliğe erişim (`any UsageProvider` için).
    var id: ProviderID { Self.id }

    /// Tetikleyiciyi umursamayan sağlayıcılar için.
    nonisolated func fetch(trigger: FetchTrigger) async throws -> ProviderSnapshot {
        try await fetch()
    }

    /// Sağlayıcının kendi SF Symbol'ü — arayüzde satır sembolü olarak kullanılır.
    var symbolName: String {
        switch id {
        case .claudeCode: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .cursor: "cursorarrow.rays"
        case .copilot: "airplane"
        default: "circle.hexagongrid"
        }
    }
}
