import AppKit
import ApplicationServices
import Foundation
import UserNotifications

// MARK: - Durum tipleri

/// Bildirim izninin Perch'in ilgilendiği hâlleri.
public enum NotificationPermissionStatus: Equatable, Sendable {
    /// Henüz sorulmadı — ilk bildirimde sistem sorar.
    case notDetermined
    /// Kullanıcı reddetmiş ya da Sistem Ayarları'ndan kapatmış.
    case denied
    /// Verilmiş (geçici/sessiz izin de buraya girer).
    case authorized
    /// Bildirim altyapısı bu süreçte yok (paketlenmemiş ikilik, test koşucusu).
    case unavailable
}

/// Otomasyon (Apple Events) izninin bir hedef uygulama için durumu.
public enum AutomationPermissionStatus: Equatable, Sendable {
    /// Verilmiş.
    case granted
    /// Reddedilmiş.
    case denied
    /// Henüz sorulmadı — ilk kullanımda sistem sorar.
    case notDetermined
    /// Hedef uygulama çalışmıyor; macOS durumu söylemez.
    case appNotRunning
}

/// Otomasyon izni istenen bir uygulama.
public struct AutomationTarget: Hashable, Sendable, Identifiable {
    public let bundleID: String
    public let title: String

    public var id: String { bundleID }

    public init(bundleID: String, title: String) {
        self.bundleID = bundleID
        self.title = title
    }

    public static let spotify = AutomationTarget(bundleID: "com.spotify.client", title: "Spotify")
    public static let music = AutomationTarget(bundleID: "com.apple.Music", title: "Müzik")

    /// Now Playing'in konuştuğu uygulamalar.
    public static let all: [AutomationTarget] = [.spotify, .music]
}

/// Üç iznin tek seferde okunmuş hâli. Ayarlar › İzinler ve onboarding bunu gösterir.
public struct PermissionSnapshot: Equatable, Sendable {
    public var accessibility: Bool
    public var notifications: NotificationPermissionStatus
    public var automation: [AutomationTarget: AutomationPermissionStatus]
    /// Son okuma anı; `nil` ise henüz okunmadı.
    public var refreshedAt: Date?

    public init(
        accessibility: Bool = false,
        notifications: NotificationPermissionStatus = .notDetermined,
        automation: [AutomationTarget: AutomationPermissionStatus] = [:],
        refreshedAt: Date? = nil
    ) {
        self.accessibility = accessibility
        self.notifications = notifications
        self.automation = automation
        self.refreshedAt = refreshedAt
    }

    /// Hiçbir şey okunmamış başlangıç hâli.
    public static let unknown = PermissionSnapshot()

    /// Hedef için durum; okunmamışsa `.notDetermined`.
    public func automation(for target: AutomationTarget) -> AutomationPermissionStatus {
        automation[target] ?? .notDetermined
    }
}

// MARK: - Yoklayıcı

/// İzin durumlarını sistemden okuyan kaynak. Gerçek uygulama `LivePermissionProbe`,
/// testler sahte bir yoklayıcı verir.
public protocol PermissionProbe: AnyObject {
    /// Erişilebilirlik izni var mı? Sistem diyaloğu göstermez.
    func accessibilityGranted() -> Bool
    /// Bildirim izninin durumu.
    func notificationStatus() async -> NotificationPermissionStatus
    /// Bildirim izni ister; sistem diyaloğu bir kez görünür.
    func requestNotifications() async -> NotificationPermissionStatus
    /// Hedef uygulama için otomasyon izni. Sormaz.
    func automationStatus(for target: AutomationTarget) -> AutomationPermissionStatus
}

/// Gerçek sistem izinlerini okur.
///
/// - Erişilebilirlik: `AXIsProcessTrusted`.
/// - Bildirim: `UNUserNotificationCenter` — paketlenmemiş ikilikte (test koşucusu)
///   tuzağa düştüğü için bundle kontrolüyle korunur.
/// - Otomasyon: `AEDeterminePermissionToAutomateTarget`, `askUserIfNeeded: false` ile;
///   hedef çalışmıyorsa macOS `procNotFound` döner ve durum bilinemez.
public final class LivePermissionProbe: PermissionProbe {
    public init() {}

    // Açık deinit: bkz. `SettingsModel.deinit` notu.
    deinit {}

    public func accessibilityGranted() -> Bool {
        AccessibilityPermission.isTrusted
    }

    public func notificationStatus() async -> NotificationPermissionStatus {
        guard Self.notificationsAvailable else { return .unavailable }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return Self.map(settings.authorizationStatus)
    }

    public func requestNotifications() async -> NotificationPermissionStatus {
        guard Self.notificationsAvailable else { return .unavailable }
        let center = UNUserNotificationCenter.current()
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            PerchLog.ui.error("Bildirim izni istenemedi: \(error.localizedDescription, privacy: .public)")
        }
        return Self.map(await center.notificationSettings().authorizationStatus)
    }

    public func automationStatus(for target: AutomationTarget) -> AutomationPermissionStatus {
        let descriptor = NSAppleEventDescriptor(bundleIdentifier: target.bundleID)
        guard let address = descriptor.aeDesc else { return .notDetermined }
        let status = AEDeterminePermissionToAutomateTarget(
            address,
            Self.wildcardType,
            Self.wildcardType,
            false
        )
        switch status {
        case noErr:
            return .granted
        case Self.errEventNotPermitted:
            return .denied
        case Self.errEventWouldRequireUserConsent:
            return .notDetermined
        case Self.errProcNotFound:
            return .appNotRunning
        default:
            PerchLog.ui.notice(
                "Otomasyon izni okunamadı (\(target.bundleID, privacy: .public)): \(status, privacy: .public)"
            )
            return .notDetermined
        }
    }

    // `'****'` — AEDataModel.h'daki `typeWildCard`. Sabit elle yazıldı; Swift 6'da
    // C enum'undan gelen global değişkene izolasyon dışından erişmek istemiyoruz.
    private static let wildcardType: DescType = 0x2A2A_2A2A
    private static let errEventNotPermitted: OSStatus = -1743
    private static let errEventWouldRequireUserConsent: OSStatus = -1744
    private static let errProcNotFound: OSStatus = -600

    private static var notificationsAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    private static func map(_ status: UNAuthorizationStatus) -> NotificationPermissionStatus {
        switch status {
        case .authorized, .provisional, .ephemeral: .authorized
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .notDetermined
        }
    }
}

// MARK: - Sistem Ayarları kısayolları

/// İzinlerle ilgili Sistem Ayarları bölmelerini açan bağlantılar.
public enum PermissionSettingsLink {
    /// Gizlilik ve Güvenlik › Otomasyon.
    public static func openAutomation() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    /// Bildirimler bölmesi.
    public static func openNotifications() {
        open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    /// Gizlilik ve Güvenlik › Erişilebilirlik. `AccessibilityPermission` ile aynı yer;
    /// tek noktadan çağrılsın diye burada da sunulur.
    public static func openAccessibility() {
        AccessibilityPermission.openSystemSettings()
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
