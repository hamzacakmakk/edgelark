import Foundation
import UserNotifications

/// Oturum bitişlerini **sistem** bildirimine çevirir.
///
/// `NSUserNotification` macOS 11'de kaldırıldı; burada `UNUserNotificationCenter`
/// kullanılır. Ses `PLAN.md` bölüm 5 madde 9 gereği **varsayılan olarak kapalı**dır.
@MainActor
public final class SessionNotifier {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    public static let shared = SessionNotifier()

    /// Bildirim kategorisi — ileride eylem düğmeleri buraya bağlanır.
    public static let categoryIdentifier = "com.hamzacakmak.perch.agent-session"

    private let preferences: AgentHUDPreferences
    private var authorizationRequested = false

    public init(preferences: AgentHUDPreferences = .shared) {
        self.preferences = preferences
    }

    /// Bildirim iznini bir kez ister.
    ///
    /// `PLAN.md` bölüm 5 madde 10: izinler tek tek ve gerektiğinde istenir,
    /// açılışta toplu izin duvarı yoktur.
    public func prepare() {
        guard !authorizationRequested, isAvailable else { return }
        authorizationRequested = true
        let center = UNUserNotificationCenter.current()
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.categoryIdentifier,
                actions: [],
                intentIdentifiers: [],
                options: []
            )
        ])
        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            let message = error?.localizedDescription
            Task { @MainActor in
                if let message {
                    PerchLog.ui.error("Bildirim izni alınamadı: \(message, privacy: .public)")
                } else {
                    PerchLog.ui.info("Bildirim izni: \(granted, privacy: .public)")
                }
            }
        }
    }

    /// Bir geçişi bildirime çevirir. Tercih kapalıysa hiçbir şey yapmaz.
    public func notify(_ transition: SessionTransition) {
        guard transition.isCompletion, preferences.notifyOnSessionEnd, isAvailable else { return }

        let content = UNMutableNotificationContent()
        content.title = Self.title(for: transition)
        content.body = Self.body(for: transition)
        content.categoryIdentifier = Self.categoryIdentifier
        // Varsayılan kapalı: yalnız kullanıcı açtıysa sistem sesi çalar.
        content.sound = preferences.playSound ? .default : nil
        content.userInfo = [
            PerchNotificationKey.providerID: transition.session.providerID.rawValue,
            PerchNotificationKey.sessionID: transition.session.id,
            PerchNotificationKey.state: transition.newState.rawValue,
        ]

        let request = UNNotificationRequest(
            identifier: "\(transition.session.providerID.rawValue).\(transition.session.id).\(transition.newState.rawValue)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            guard let message = error?.localizedDescription else { return }
            Task { @MainActor in
                PerchLog.ui.error("Bildirim gönderilemedi: \(message, privacy: .public)")
            }
        }
    }

    /// Bildirim başlığı: ne oldu.
    static func title(for transition: SessionTransition) -> String {
        switch transition.newState {
        case .finished: "\(transition.providerDisplayName) oturumu bitti"
        case .waitingForInput: "\(transition.providerDisplayName) girdi bekliyor"
        case .running: "\(transition.providerDisplayName) koşuyor"
        }
    }

    /// Bildirim gövdesi: hangi projede, ne kadar sürdü.
    static func body(for transition: SessionTransition) -> String {
        let session = transition.session
        var parts: [String] = [session.title]
        if let project = session.projectName, project != session.title {
            parts.append(project)
        }
        parts.append(AgentHUDFormatting.duration(session.duration(at: transition.observedAt)))
        return parts.joined(separator: " · ")
    }

    /// Bildirim altyapısı kullanılabilir mi?
    ///
    /// `UNUserNotificationCenter.current()` paketlenmemiş bir ikilikte (ör. test
    /// koşucusu) tuzağa düşer; bu yüzden bundle kimliği kontrol edilir.
    private var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }
}
