import Foundation

/// Modül → Shell yönündeki bildirimler. Modüller Shell'i tanımaz; kapatma gibi
/// istekleri bu bildirimlerle iletir, Shell dinler ve uygular.
public extension Notification.Name {
    /// Bir modül panelinin kapatılmasını istiyor (ör. Notlar'da Escape).
    /// `userInfo[PerchModuleNotification.moduleIDKey]` = `ModuleID.rawValue`.
    static let perchModuleRequestsDismiss = Notification.Name("com.hamzacakmak.perch.module.requestsDismiss")

    /// Bir modül panelinin açılmasını istiyor (ör. agent oturumu bitti).
    /// `userInfo[PerchModuleNotification.moduleIDKey]` = `ModuleID.rawValue`.
    static let perchModuleRequestsExpand = Notification.Name("com.hamzacakmak.perch.module.requestsExpand")

    /// Bir modül panelinin **karar verilene kadar** açık kalmasını istiyor (ör.
    /// agent izin bekliyor). Panel pinlenmiş açılır ama klavye odağını almaz;
    /// kapatmak modülün `perchModuleRequestsDismiss`'idir.
    static let perchModuleRequestsOpen = Notification.Name("com.hamzacakmak.perch.module.requestsOpen")
}

/// Modül → Shell bildirimlerinin `userInfo` anahtarları.
nonisolated public enum PerchModuleNotification {
    /// Değer: `ModuleID.rawValue` (String).
    public static let moduleIDKey = "perch.moduleID"
}
