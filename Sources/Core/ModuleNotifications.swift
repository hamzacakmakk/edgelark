import Foundation

/// Modül → Shell yönündeki bildirimler. Modüller Shell'i tanımaz; kapatma gibi
/// istekleri bu bildirimlerle iletir, Shell dinler ve uygular.
public extension Notification.Name {
    /// Bir modül panelinin kapatılmasını istiyor (ör. Notlar'da Escape).
    /// `userInfo[EdgelarkModuleNotification.moduleIDKey]` = `ModuleID.rawValue`.
    static let edgelarkModuleRequestsDismiss = Notification.Name("com.hamzacakmak.edgelark.module.requestsDismiss")

    /// Bir modül panelinin açılmasını istiyor (ör. agent oturumu bitti).
    /// `userInfo[EdgelarkModuleNotification.moduleIDKey]` = `ModuleID.rawValue`.
    static let edgelarkModuleRequestsExpand = Notification.Name("com.hamzacakmak.edgelark.module.requestsExpand")

    /// Bir modül panelinin **karar verilene kadar** açık kalmasını istiyor (ör.
    /// agent izin bekliyor). Panel pinlenmiş açılır ama klavye odağını almaz;
    /// kapatmak modülün `edgelarkModuleRequestsDismiss`'idir.
    static let edgelarkModuleRequestsOpen = Notification.Name("com.hamzacakmak.edgelark.module.requestsOpen")
}

/// Modül → Shell bildirimlerinin `userInfo` anahtarları.
nonisolated public enum EdgelarkModuleNotification {
    /// Değer: `ModuleID.rawValue` (String).
    public static let moduleIDKey = "edgelark.moduleID"
}
