import Foundation

/// Satıcı kota uçlarına (Anthropic `/api/oauth/usage`, ChatGPT `/wham/usage`)
/// yapılan çağrıların ortak hata sözlüğü ve HTTP durum eşlemesi.
///
/// Hepsi MainActor dışıdır. Uçlar belgelenmiş API'ler değildir; bu yüzden her
/// başarısızlık yolu, tahmin yerine arayüzün dürüstçe çizebileceği bir duruma
/// iner.
nonisolated public enum QuotaEndpointError: Error, Hashable, Sendable, LocalizedError {
    /// 401/403 — belirteç reddedildi.
    case unauthorized(status: Int)
    /// 429 — satıcı hız sınırı; `retryAfter` başlıktan okunduysa doludur.
    case rateLimited(retryAfter: TimeInterval?)
    /// 2xx dışında beklenmeyen kod.
    case badStatus(Int)
    /// Gövde beklenen şemada değil.
    case malformed(String)
    /// Yanıt geldi, giriş geçerli, ama hesap için limit listelenmedi
    /// (bazı Enterprise/Team planları böyle döner).
    case noLimits
    /// Bağlantı hatası — çevrimdışı, zaman aşımı, DNS.
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .unauthorized(let status): String(localized: "Token rejected (HTTP \(status))")
        case .rateLimited(let retryAfter):
            retryAfter.map { String(localized: "Vendor rate limit — retrying in \(Int($0)) s") }
                ?? String(localized: "Vendor rate limit")
        case .badStatus(let status): String(localized: "Unexpected response (HTTP \(status))")
        case .malformed(let detail): String(localized: "Expected data schema not found: \(detail)")
        case .noLimits: String(localized: "No quota listed for the account")
        case .network(let detail): String(localized: "No connection: \(detail)")
        }
    }
}

/// Başarılı (2xx) bir uç yanıtı.
nonisolated public struct QuotaEndpointReply: Sendable {
    public var status: Int
    public var data: Data

    public init(status: Int, data: Data) {
        self.status = status
        self.data = data
    }
}

nonisolated public enum QuotaEndpoint {
    /// Codenotch ile aynı: 15 sn. Kota isteği uzun süre asılı kalmamalı.
    public static let timeout: TimeInterval = 15

    /// Test için `protocolClasses` ayarlanmış bir yapılandırma verilebilir.
    /// `waitsForConnectivity` kapalı: çevrimdışıyken beklemek yerine hemen
    /// `network` hatasına düşüp son okumayı **eski** olarak göstermek doğrusu.
    public static func makeSession(configuration: URLSessionConfiguration, timeout: TimeInterval = timeout) -> URLSession {
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }

    /// İsteği gönderir; HTTP durum kodunu ortak hatalara eşler.
    public static func send(_ request: URLRequest, session: URLSession, now: Date = .now) async throws -> QuotaEndpointReply {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw QuotaEndpointError.network(error.localizedDescription)
        }
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        switch status {
        case 200..<300:
            return QuotaEndpointReply(status: status, data: data)
        case 401, 403:
            throw QuotaEndpointError.unauthorized(status: status)
        case 429:
            throw QuotaEndpointError.rateLimited(
                retryAfter: retryAfter(from: http?.value(forHTTPHeaderField: "Retry-After"), now: now)
            )
        default:
            throw QuotaEndpointError.badStatus(status)
        }
    }

    /// `Retry-After` başlığı: saniye ya da HTTP tarihi.
    public static func retryAfter(from header: String?, now: Date = .now) -> TimeInterval? {
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines), !header.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(header), seconds.isFinite { return max(0, seconds) }
        // `DateFormatter` Sendable değil; nadir yol olduğu için yerel kurulur.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: header) else { return nil }
        return max(0, date.timeIntervalSince(now))
    }
}

// MARK: - Son okuma belleği

/// Bir sağlayıcının **son resmî okumasını** ve 429 sonrası bekleme anını tutar.
///
/// Sağlayıcılar durum tutmayan `struct`'lardır; bu sınıf onların `fetch()`
/// çağrıları arasında paylaştığı tek hafızadır. Ağ yokken son okuma
/// `stale(since:)` olarak gösterilir, sıfır uydurulmaz; satıcı 429 dedikten
/// sonra bekleme dolana kadar uca **hiç** gidilmez — dosya izleyicisinden gelen
/// zorlamalı yoklamalar da dâhil.
nonisolated public final class OfficialQuotaMemory: @unchecked Sendable {
    /// Bir resmî okuma.
    public struct Reading: Hashable, Sendable {
        public var limits: [UsageLimit]
        /// Satıcının bildirdiği plan (`"max"`, `"plus"`); bilinmiyorsa `nil`.
        public var plan: String?
        public var capturedAt: Date

        public init(limits: [UsageLimit], plan: String? = nil, capturedAt: Date) {
            self.limits = limits
            self.plan = plan
            self.capturedAt = capturedAt
        }
    }

    /// 429 sonrası en az bu kadar beklenir; satıcının `Retry-After`'ı daha
    /// uzunsa o kullanılır.
    public static let minimumRateLimitPause: TimeInterval = 60
    /// Dosya izleyicisinden gelen yoklamalar, bundan genç bir sonucu yeniden
    /// kullanır; uca yalnız zamanlayıcı ve kullanıcı gider.
    public static let localChangeReuseWindow: TimeInterval = 60

    private let lock = NSLock()
    private var reading: Reading?
    private var retryNoEarlierThan: Date?
    private var lastOutcome: (outcome: OfficialQuotaOutcome, at: Date)?

    public init() {}

    /// Son başarılı resmî okuma.
    public var last: Reading? {
        lock.lock(); defer { lock.unlock() }
        return reading
    }

    /// Yeni okumayı kaydeder ve varsa hız sınırı beklemesini kaldırır.
    public func remember(_ reading: Reading) {
        lock.lock()
        self.reading = reading
        retryNoEarlierThan = nil
        lock.unlock()
    }

    /// 429 alındı: `retryAfter` (ya da tabanı) kadar uca gidilmez. Bekleme
    /// anını döndürür.
    @discardableResult
    public func pause(retryAfter: TimeInterval?, now: Date = .now) -> Date {
        let delay = max(Self.minimumRateLimitPause, retryAfter ?? 0)
        let until = now.addingTimeInterval(delay)
        lock.lock()
        retryNoEarlierThan = until
        lock.unlock()
        return until
    }

    /// Son okuma denemesinin sonucunu (başarılı ya da değil) kaydeder.
    public func recordOutcome(_ outcome: OfficialQuotaOutcome, at date: Date) {
        lock.lock()
        lastOutcome = (outcome, date)
        lock.unlock()
    }

    /// Son deneme `maxAge`'den gençse sonucu; değilse `nil`.
    public func recentOutcome(within maxAge: TimeInterval, now: Date = .now) -> OfficialQuotaOutcome? {
        lock.lock(); defer { lock.unlock() }
        guard let lastOutcome else { return nil }
        let age = now.timeIntervalSince(lastOutcome.at)
        guard age >= 0, age < maxAge else { return nil }
        return lastOutcome.outcome
    }

    /// Bekleme sürüyorsa bitiş anı; geçtiyse ya da yoksa `nil`.
    public func pausedUntil(at now: Date = .now) -> Date? {
        lock.lock(); defer { lock.unlock() }
        guard let until = retryNoEarlierThan, until > now else { return nil }
        return until
    }
}
