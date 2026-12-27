import AppKit
import Combine
import SwiftUI

/// İzinler sekmesi: Erişilebilirlik, Otomasyon, Bildirimler.
///
/// Her satır `LabeledContent`: solda sembollü `Label` + iznin **neden** gerektiğini
/// söyleyen tek cümle, sağda durum rozeti ve tek bir düğme (izin henüz
/// istenmediyse "İzin Ver…", yoksa "Sistem Ayarları'nı Aç"). Rozet pencere öne
/// geldiğinde (`NSWindow.didBecomeKeyNotification`) tazelenir — kullanıcı Sistem
/// Ayarları'ndan dönünce doğru rengi görür.
public struct PermissionsSettingsView: View {
    private let model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                LabeledContent {
                    StatusBadge(
                        granted: model.permissions.accessibility,
                        text: model.permissions.accessibility
                            ? String(localized: "Granted")
                            : String(localized: "Not granted")
                    )
                    if model.permissions.accessibility {
                        Button(String(localized: "Open System Settings")) {
                            PermissionSettingsLink.openAccessibility()
                        }
                    } else {
                        Button(String(localized: "Allow…")) { model.requestAccessibility() }
                    }
                } label: {
                    Label(String(localized: "Accessibility"), systemImage: "accessibility")
                    Text(String(localized: "To open panels when the pointer reaches an edge, and to tell your project from the window title."))
                }
            }

            Section {
                LabeledContent {
                    Button(String(localized: "Open System Settings")) {
                        PermissionSettingsLink.openAutomation()
                    }
                } label: {
                    Label(String(localized: "Automation"), systemImage: "gearshape")
                    Text(String(localized: "Needed to talk to Spotify and Music to show and control the current track; asked for on first use."))
                }
                ForEach(AutomationTarget.all) { target in
                    LabeledContent {
                        automationBadge(for: target)
                    } label: {
                        Label(target.title, systemImage: "music.note")
                    }
                }
            }

            Section {
                LabeledContent {
                    notificationBadge
                    if model.permissions.notifications == .notDetermined {
                        Button(String(localized: "Ask…")) {
                            Task { await model.requestNotifications() }
                        }
                    } else {
                        Button(String(localized: "Open System Settings")) {
                            PermissionSettingsLink.openNotifications()
                        }
                    }
                } label: {
                    Label(String(localized: "Notifications"), systemImage: "bell.badge")
                    Text(String(localized: "To tell you when an agent session finishes or waits for input."))
                }
            }
        }
        .formStyle(.grouped)
        .task { await model.refreshPermissions() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await model.refreshPermissions() }
        }
    }

    // MARK: Rozetler

    @ViewBuilder
    private func automationBadge(for target: AutomationTarget) -> some View {
        switch model.permissions.automation(for: target) {
        case .granted:
            StatusBadge(granted: true, text: String(localized: "Granted"))
        case .denied:
            StatusBadge(granted: false, text: String(localized: "Denied"))
        case .notDetermined:
            StatusBadge(granted: false, text: String(localized: "Asked on first use"))
        case .appNotRunning:
            StatusBadge(granted: false, text: String(localized: "App isn't open"))
        }
    }

    @ViewBuilder
    private var notificationBadge: some View {
        switch model.permissions.notifications {
        case .authorized:
            StatusBadge(granted: true, text: String(localized: "On"))
        case .denied:
            StatusBadge(granted: false, text: String(localized: "Off"))
        case .notDetermined:
            StatusBadge(granted: false, text: String(localized: "Asked on first use"))
        case .unavailable:
            StatusBadge(granted: false, text: String(localized: "Unavailable"))
        }
    }
}

// MARK: - Durum rozeti

/// Küçük yeşil/gri nokta + kısa durum metni (`caption`). VoiceOver tek öğe olarak okur.
struct StatusBadge: View {
    let granted: Bool
    let text: String

    var body: some View {
        HStack(spacing: Metrics.grid / 2) {
            Circle()
                .fill(granted ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
                .frame(width: Metrics.grid, height: Metrics.grid)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("Permissions") {
    PermissionsSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
