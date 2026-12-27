import Foundation

/// Arayüz dilinin bölge ayarı.
///
/// Arayüz varsayılan olarak İngilizcedir; sistem dili Türkçeyse Türkçe katalog
/// (`Localizable.xcstrings`) devreye girer. Tarih ve göreli süreler de metinle
/// aynı dilde yazılsın diye biçimlendiriciler `Locale.current` yerine bunu kullanır.
nonisolated public enum AppLocale {
    /// Bundle'ın seçtiği arayüz dili ("en", "tr").
    public static let language = Bundle.main.preferredLocalizations.first ?? "en"

    /// Dil sistem bölgesiyle aynıysa kullanıcının kendi ayarı (24 saat tercihi dahil),
    /// değilse o dilin varsayılan bölgesi.
    public static let current: Locale = {
        if Locale.current.language.languageCode?.identifier == language { return .current }
        return Locale(identifier: language == "tr" ? "tr_TR" : "en_US")
    }()
}
