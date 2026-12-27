import Foundation
import UserNotifications

/// Planlanan süre dolduğunda **sistem** bildirimi gönderir.
///
/// Otomatik bitirme yoktur: bildirim yalnız haber verir, karar kullanıcının.
/// Ses `PLAN.md` bölüm 5 madde 9 gereği varsayılan olarak kapalıdır. İzin, ilk
/// planlı oturum başlarken istenir — açılışta toplu izin duvarı yok (madde 10).
@MainActor
public final class SessionReminder {
    /// Bildirim kategorisi — ileride "Bitir" / "10 dk uzat" eylemleri buraya bağlanır.
    public static let categoryIdentifier = "com.hamzacakmak.edgelark.session"

    private let preferences: SessionPreferences
    private var authorizationRequested = false

    public init(preferences: SessionPreferences) {
        self.preferences = preferences
    }

    /// Bkz. `SessionPreferences.deinit` — izole deinit zincirinden kaçınılır.
    nonisolated deinit {}

    /// Bildirim iznini bir kez ister. Tercih kapalıysa hiçbir şey yapmaz.
    public func prepare() {
        guard preferences.notifyOnPlannedEnd, !authorizationRequested, isAvailable else { return }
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
                    EdgelarkLog.ui.error("Couldn't get session notification permission: \(message, privacy: .public)")
                } else {
                    EdgelarkLog.ui.info("Session notification permission: \(granted, privacy: .public)")
                }
            }
        }
    }

    /// Planlanan süre doldu bildirimi. Tercih kapalıysa hiçbir şey yapmaz.
    public func notifyPlannedDurationReached(for session: WorkSession) {
        guard preferences.notifyOnPlannedEnd, isAvailable else { return }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Planned time is up")
        content.body = Self.body(for: session)
        content.categoryIdentifier = Self.categoryIdentifier
        // Varsayılan kapalı: yalnız kullanıcı açtıysa sistem sesi çalar.
        content.sound = preferences.playSound ? .default : nil
        content.userInfo = [
            EdgelarkSessionNotificationKey.sessionID: session.id.uuidString,
            EdgelarkSessionNotificationKey.projectID: session.currentProjectID ?? "",
        ]

        let request = UNNotificationRequest(
            identifier: "edgelark.session.planned.\(session.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            guard let message = error?.localizedDescription else { return }
            Task { @MainActor in
                EdgelarkLog.ui.error("Couldn't send session notification: \(message, privacy: .public)")
            }
        }
    }

    /// Bildirim gövdesi: proje ve planlanan süre; bitirmenin kullanıcıya kaldığı
    /// tek cümleyle söylenir.
    static func body(for session: WorkSession) -> String {
        var parts: [String] = []
        if let project = session.currentProjectName, !project.isEmpty { parts.append(project) }
        if let planned = session.plannedDuration {
            parts.append(String(localized: "\(SessionFormatting.duration(planned)) of focus done"))
        }
        parts.append(String(localized: "End it or keep going, your call."))
        return parts.joined(separator: " · ")
    }

    /// Bildirim altyapısı kullanılabilir mi? Paketlenmemiş ikilikte (test koşucusu)
    /// `UNUserNotificationCenter.current()` tuzağa düşer; bundle kontrol edilir.
    private var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }
}
