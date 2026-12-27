import Foundation

// MARK: - Bildirim adları

// Modüller arası sözleşme; Core'a (`ModuleNotifications.swift`) taşınmaya adaydır.
public extension Notification.Name {
    /// Bir modül Raf'a öğe eklenmesini istiyor (ör. Pano geçmişinde "Rafa gönder").
    ///
    /// `userInfo` (``EdgelarkShelfAddRequestKey``): ya `text` (String) ya da `url`
    /// (String — `URL.absoluteString`; dosya için `file://` URL'si); isteğe bağlı
    /// `sourceModuleID`. Raf tarafı bunu dinleyip taslağa çevirir.
    static let edgelarkShelfAddRequest =
        Notification.Name("com.hamzacakmak.edgelark.shelf.addRequest")
}

/// ``Foundation/Notification/Name/edgelarkShelfAddRequest`` `userInfo` anahtarları.
/// Değerlerin tamamı `String`'dir.
nonisolated public enum EdgelarkShelfAddRequestKey {
    /// Eklenecek düz metin.
    public static let text = "text"
    /// Eklenecek bağlantı ya da dosya URL'si (`absoluteString`).
    public static let url = "url"
    /// İsteyen modülün `ModuleID.rawValue`'su.
    public static let sourceModuleID = "sourceModuleID"
}
