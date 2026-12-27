import Foundation

/// Lisansın o anki durumu. Arayüz ve `FeatureGate` yalnız bunu okur.
nonisolated public enum LicenseState: Equatable, Sendable {
    /// Anahtar yok ya da lisans sistemi devre dışı. Agent HUD + Notlar açık.
    case free
    /// Geçerli Pro lisansı. `expires` `nil` ise ömür boyu.
    case pro(expires: Date?)
    /// Anahtar var ama geçersiz: iptal, süresi dolmuş, bulunamadı ya da 7 günü aşkın
    /// süredir doğrulanamadı. `reason` kullanıcıya gösterilecek Türkçe metin.
    case invalid(reason: String)

    /// Pro özellikleri açık mı?
    public var isPro: Bool {
        if case .pro = self { return true }
        return false
    }
}

/// Lisans durumunun diskteki hâli — `UserDefaults`'ta JSON olarak tutulur.
/// Ağ yokken son bilinen durumu geri yüklemek için.
nonisolated public struct CachedLicense: Codable, Equatable, Sendable {
    /// Son bilinen durum.
    public var state: LicenseState
    /// Sunucunun bu durumu **başarıyla** bildirdiği son an. Grace penceresi buradan sayılır.
    public var validatedAt: Date

    public init(state: LicenseState, validatedAt: Date) {
        self.state = state
        self.validatedAt = validatedAt
    }
}

extension LicenseState: Codable {
    private enum CodingKeys: String, CodingKey { case kind, expires, reason }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "pro": self = .pro(expires: try c.decodeIfPresent(Date.self, forKey: .expires))
        case "invalid": self = .invalid(reason: try c.decodeIfPresent(String.self, forKey: .reason) ?? "")
        default: self = .free
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .free:
            try c.encode("free", forKey: .kind)
        case .pro(let expires):
            try c.encode("pro", forKey: .kind)
            try c.encodeIfPresent(expires, forKey: .expires)
        case .invalid(let reason):
            try c.encode("invalid", forKey: .kind)
            try c.encode(reason, forKey: .reason)
        }
    }
}

/// Lisans kararlarının saf, test edilebilir çekirdeği. Ağ ve saat dışarıdan verilir.
nonisolated public enum LicensePolicy {
    /// Ne sıklıkla yeniden doğrulanır.
    public static let revalidationInterval: TimeInterval = 24 * 60 * 60
    /// Ağ yokken son bilinen durumun korunacağı süre.
    public static let gracePeriod: TimeInterval = 7 * 24 * 60 * 60

    /// Polar'ın 200 yanıtını duruma çevirir.
    public static func state(from response: PolarLicenseResponse, now: Date) -> LicenseState {
        switch response.status {
        case .granted:
            if let expires = response.expiresAt, expires <= now {
                return .invalid(reason: String(localized: "The license expired on \(Self.shortDate(expires))."))
            }
            return .pro(expires: response.expiresAt)
        case .revoked:
            return .invalid(reason: String(localized: "The license key has been revoked."))
        case .disabled:
            return .invalid(reason: String(localized: "The license key has been disabled."))
        }
    }

    /// Sunucuya ulaşılamadığında (ağ yok, 5xx, zaman aşımı) ne gösterilir?
    /// Son başarılı doğrulama `gracePeriod` içindeyse durum korunur; değilse
    /// kullanıcıya nedenini söyleyen `.invalid`. Hiç doğrulama yoksa `.free`.
    public static func stateAfterUnreachable(cached: CachedLicense?, now: Date) -> LicenseState {
        guard let cached else { return .free }
        if now.timeIntervalSince(cached.validatedAt) <= gracePeriod {
            return cached.state
        }
        return .invalid(reason: String(localized: "The license hasn't been verified for over 7 days. It will be retried once you're online."))
    }

    /// Yeniden doğrulama zamanı geldi mi?
    public static func needsRevalidation(cached: CachedLicense?, now: Date) -> Bool {
        guard let cached else { return true }
        return now.timeIntervalSince(cached.validatedAt) >= revalidationInterval
    }

    private static func shortDate(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }
}
