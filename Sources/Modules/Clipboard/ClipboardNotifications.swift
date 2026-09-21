import Foundation

// MARK: - Bildirim adları

// Modüller arası sözleşme; Core'a (`ModuleNotifications.swift`) taşınmaya adaydır.
public extension Notification.Name {
    /// Bir modül Raf'a öğe eklenmesini istiyor (ör. Pano geçmişinde "Rafa gönder").
    ///
    /// `userInfo` (``PerchShelfAddRequestKey``): ya `text` (String) ya da `url`
    /// (String — `URL.absoluteString`; dosya için `file://` URL'si); isteğe bağlı
    /// `sourceModuleID`. Raf tarafı bunu dinleyip taslağa çevirir.
    static let perchShelfAddRequest =
        Notification.Name("com.hamzacakmak.perch.shelf.addRequest")
}

/// ``Foundation/Notification/Name/perchShelfAddRequest`` `userInfo` anahtarları.
/// Değerlerin tamamı `String`'dir.
nonisolated public enum PerchShelfAddRequestKey {
    /// Eklenecek düz metin.
    public static let text = "text"
    /// Eklenecek bağlantı ya da dosya URL'si (`absoluteString`).
    public static let url = "url"
    /// İsteyen modülün `ModuleID.rawValue`'su.
    public static let sourceModuleID = "sourceModuleID"
}
