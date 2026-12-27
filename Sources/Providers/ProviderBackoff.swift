import Foundation

/// Edgelark'ın disk üzerindeki kalıcı dosyalarının yerleri.
nonisolated public enum EdgelarkPaths {
    /// `~/Library/Application Support/Edgelark` — yoksa oluşturulur.
    public static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let directory = base.appendingPathComponent("Edgelark", isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    /// Kullanıcının ana dizini. Test edilebilirlik için tek noktadan geçer.
    public static var home: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }
}

/// Sağlayıcıların kullanıcı tarafından ayarlanan değerleri.
///
/// Bunlar `UserDefaults`'ta yaşar; Ayarlar paneli (Faz 5) aynı anahtarları yazar.
nonisolated public enum ProviderDefaults {
    /// Claude Code için 5 saatlik token bütçesi. Anthropic kotayı yerel olarak
    /// yayımlamadığı için oran ancak kullanıcı bir sayı verirse hesaplanır;
    /// tanımsızken halka boş kalır ve uydurma yapılmaz.
    public static let claudeTokenBudgetKey = "edgelark.provider.claude.tokenBudget"

    /// Tanımlıysa bütçe, değilse `nil`.
    public static var claudeTokenBudget: Int? {
        let value = UserDefaults.standard.integer(forKey: claudeTokenBudgetKey)
        return value > 0 ? value : nil
    }
}

/// Tek bir sağlayıcının geri çekilme durumu.
///
/// Saf değer tipi: zamanlayıcı yok, disk yok, test edilebilir.
/// 60 sn'den başlar, her hatada ikiye katlanır, 15 dk'da tavan yapar.
nonisolated public struct BackoffState: Hashable, Codable, Sendable {
    /// İlk hatadan sonraki bekleme.
    public static let initialDelay: TimeInterval = 60
    /// Tavan — bundan uzun beklenmez.
    public static let ceilingDelay: TimeInterval = 15 * 60

    /// O an geçerli bekleme süresi; sağlıklıysa 0.
    public private(set) var delay: TimeInterval
    /// Bu andan önce yoklama yapılmaz.
    public private(set) var nextAttemptAt: Date?
    /// Üst üste kaç hata alındı.
    public private(set) var consecutiveFailures: Int

    public init(
        delay: TimeInterval = 0,
        nextAttemptAt: Date? = nil,
        consecutiveFailures: Int = 0
    ) {
        self.delay = delay
        self.nextAttemptAt = nextAttemptAt
        self.consecutiveFailures = consecutiveFailures
    }

    /// Şu an yoklama yapılabilir mi?
    public func mayFetch(at now: Date = .now) -> Bool {
        guard let nextAttemptAt else { return true }
        return now >= nextAttemptAt
    }

    /// Bir hata kaydeder ve beklemeyi ikiye katlar.
    public mutating func recordFailure(at now: Date = .now) {
        consecutiveFailures += 1
        let next = delay <= 0 ? Self.initialDelay : delay * 2
        delay = min(next, Self.ceilingDelay)
        nextAttemptAt = now.addingTimeInterval(delay)
    }

    /// Başarılı okuma geri çekilmeyi tamamen sıfırlar.
    public mutating func recordSuccess() {
        delay = 0
        nextAttemptAt = nil
        consecutiveFailures = 0
    }
}

/// Sağlayıcı başına geri çekilme durumunu tutan ve **diske yazan** aktör.
///
/// Uygulama yeniden başlasa da bekleme korunur: aksi hâlde sürekli çöken bir
/// sağlayıcı her açılışta yeniden 4 kez denenir ve satıcı tarafında
/// hız sınırına takılırız.
public actor ProviderBackoff {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = ProviderBackoff()

    private var states: [String: BackoffState] = [:]
    private let fileURL: URL
    private var loaded = false

    /// - Parameter directory: durum dosyasının yazılacağı dizin.
    public init(directory: URL = EdgelarkPaths.applicationSupport) {
        self.fileURL = directory.appendingPathComponent("provider-backoff.json")
    }

    /// Verilen sağlayıcı şu an yoklanabilir mi?
    public func mayFetch(_ id: ProviderID, at now: Date = .now) -> Bool {
        loadIfNeeded()
        return states[id.rawValue]?.mayFetch(at: now) ?? true
    }

    /// Sağlayıcının o anki geri çekilme durumu.
    public func state(for id: ProviderID) -> BackoffState {
        loadIfNeeded()
        return states[id.rawValue] ?? BackoffState()
    }

    /// Hata kaydeder; yeni durumu döndürür.
    @discardableResult
    public func recordFailure(_ id: ProviderID, at now: Date = .now) -> BackoffState {
        loadIfNeeded()
        var state = states[id.rawValue] ?? BackoffState()
        state.recordFailure(at: now)
        states[id.rawValue] = state
        persist()
        return state
    }

    /// Başarı kaydeder; bekleme sıfırlanır.
    public func recordSuccess(_ id: ProviderID) {
        loadIfNeeded()
        guard var state = states[id.rawValue], state.consecutiveFailures > 0 else { return }
        state.recordSuccess()
        states[id.rawValue] = state
        persist()
    }

    // MARK: - Disk

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: fileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        states = (try? decoder.decode([String: BackoffState].self, from: data)) ?? [:]
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(states) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
