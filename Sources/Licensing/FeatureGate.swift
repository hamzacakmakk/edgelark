import Foundation

/// Lisansla kapılanan özellikler.
///
/// Ücretsiz katman: Agent HUD + Notlar. Geri kalanı Pro (8 USD/ay · 69 USD ömür boyu).
nonisolated public enum Feature: String, CaseIterable, Sendable {
    /// AI limitleri ve oturum durumu — ücretsiz.
    case agentHUD
    /// Proje-scoped notlar — ücretsiz.
    case notes
    /// Spotify / Müzik denetimi — Pro.
    case nowPlaying
    /// Dosya / link park yeri — Pro.
    case shelf
    /// Odak oturumu (DND + müzik + zamanlayıcı) — Pro.
    case session
    /// GitHub Actions / PR / Linear radarı — Pro.
    case radar

    /// Bu özellik Pro lisansı ister mi?
    public var requiresPro: Bool {
        switch self {
        case .agentHUD, .notes: false
        case .nowPlaying, .shelf, .session, .radar: true
        }
    }

    /// Ayarlar ve kilit ekranında gösterilen Türkçe ad.
    public var localizedName: String {
        switch self {
        case .agentHUD: "Agent HUD"
        case .notes: String(localized: "Notes")
        case .nowPlaying: String(localized: "Now Playing Track")
        case .shelf: String(localized: "Shelf")
        case .session: String(localized: "Session")
        case .radar: String(localized: "Project Radar")
        }
    }
}

/// Bir özelliğin açık olup olmadığına karar verir. Modüller `expandedView`
/// üretmeden önce buraya bakar; kapalıysa kilit ekranı gösterir.
public enum FeatureGate {
    /// Uygulama genelindeki lisans durumuna göre. `LicenseManager.shared` MainActor'dadır.
    public static func isUnlocked(_ feature: Feature) -> Bool {
        let manager = LicenseManager.shared
        // Lisans sistemi kurulmamışsa (organizasyon kimliği boş) hiçbir şey kilitlenmez.
        guard manager.isEnabled else { return true }
        return isUnlocked(feature, in: manager.state)
    }

    /// Saf karar: verilen durumda bu özellik açık mı? Testler bunu kullanır.
    nonisolated public static func isUnlocked(_ feature: Feature, in state: LicenseState) -> Bool {
        guard feature.requiresPro else { return true }
        return state.isPro
    }

    /// Verilen durumda kilitli kalan özellikler.
    nonisolated public static func lockedFeatures(in state: LicenseState) -> [Feature] {
        Feature.allCases.filter { !isUnlocked($0, in: state) }
    }
}
