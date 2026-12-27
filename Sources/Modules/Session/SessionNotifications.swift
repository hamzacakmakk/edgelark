import Foundation

// MARK: - Bildirim adları

// Bu bildirimler modüller arası sözleşmedir; Core'a (`ModuleNotifications.swift`)
// taşınmaya adaydır. Now Playing ve Notlar modülleri bunları dinler.
public extension Notification.Name {
    /// Bir Deep Work oturumu başladı.
    ///
    /// Bilgilendirmedir. Now Playing bunu dinleyip projenin focus preset'ine geçebilir;
    /// kullanıcının müzik tercihi `userInfo`'da gelir, dinleyen modül buna uyar.
    ///
    /// `userInfo` (``EdgelarkSessionNotificationKey``): `sessionID`, `projectID`,
    /// `projectName`, `plannedSeconds`, `musicRequested`.
    static let edgelarkSessionDidStart =
        Notification.Name("com.hamzacakmak.edgelark.session.didStart")

    /// Bir Deep Work oturumu bitti.
    ///
    /// `userInfo` (``EdgelarkSessionNotificationKey``): `sessionID`, `projectID`,
    /// `projectName`, `reason` (``SessionEndReason`` ham değeri), `elapsedSeconds`,
    /// `musicRequested`.
    static let edgelarkSessionDidEnd =
        Notification.Name("com.hamzacakmak.edgelark.session.didEnd")

    /// Notlar modülünden aktif nota metin eklenmesi isteniyor.
    ///
    /// Notlar bunu alınca `handle(.text(text))` çalıştırır. Gönderen taraf paneli
    /// açmak için ayrıca `.edgelarkModuleRequestsExpand` (`moduleID = "notes"`) yollar.
    ///
    /// `userInfo`: ``EdgelarkSessionNotificationKey/text`` — eklenecek markdown metni;
    /// ``EdgelarkSessionNotificationKey/sourceModuleID`` — isteyen modül.
    static let edgelarkNotesAppendRequest =
        Notification.Name("com.hamzacakmak.edgelark.notes.appendRequest")
}

// MARK: - userInfo anahtarları

/// Oturum bildirimlerinin `userInfo` anahtarları. Değerlerin tamamı `String`'dir —
/// bildirimler aktörler arası geçtiği için basit tutulur.
nonisolated public enum EdgelarkSessionNotificationKey {
    /// `WorkSession.id.uuidString`.
    public static let sessionID = "sessionID"
    /// `Project.id` (depo kökü yolu); proje yoksa boş dize.
    public static let projectID = "projectID"
    /// Proje adı; yoksa boş dize.
    public static let projectName = "projectName"
    /// Planlanan süre, saniye; açık uçluysa boş dize.
    public static let plannedSeconds = "plannedSeconds"
    /// Biten oturumun odak süresi, saniye.
    public static let elapsedSeconds = "elapsedSeconds"
    /// ``SessionEndReason`` ham değeri.
    public static let reason = "reason"
    /// Kullanıcı oturumla birlikte müzik istiyor mu: `"true"` / `"false"`.
    public static let musicRequested = "musicRequested"
    /// `edgelarkNotesAppendRequest` için eklenecek metin.
    public static let text = "text"
    /// İsteği gönderen modülün `ModuleID.rawValue`'su.
    public static let sourceModuleID = "sourceModuleID"
}
