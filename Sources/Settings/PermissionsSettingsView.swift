import AppKit
import Combine
import SwiftUI

/// İzinler sekmesi: Erişilebilirlik, Otomasyon, Bildirimler.
///
/// Her satır iznin **neden** gerektiğini tek cümleyle söyler; durum rozeti pencere
/// öne geldiğinde (`NSWindow.didBecomeKeyNotification`) tazelenir — kullanıcı
/// Sistem Ayarları'ndan dönünce doğru rengi görür.
public struct PermissionsSettingsView: View {
    private let model: SettingsModel

    public init(model: SettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack(spacing: Metrics.grid) {
                        StatusBadge(
                            granted: model.permissions.accessibility,
                            text: model.permissions.accessibility
                                ? String(localized: "Verildi")
                                : String(localized: "Verilmedi")
                        )
                        if !model.permissions.accessibility {
                            Button(String(localized: "İzin Ver…")) { model.requestAccessibility() }
                        }
                        Button(String(localized: "Sistem Ayarları'nı Aç")) {
                            PermissionSettingsLink.openAccessibility()
                        }
                    }
                } label: {
                    Text(String(localized: "Erişilebilirlik"))
                    Text(String(localized: "İmleç kenara gelince paneli açmak ve hangi projede olduğunuzu pencere başlığından anlamak için."))
                }
            }

            Section {
                ForEach(AutomationTarget.all) { target in
                    LabeledContent {
                        automationBadge(for: target)
                    } label: {
                        Text(target.title)
                    }
                }
                LabeledContent {
                    Button(String(localized: "Sistem Ayarları'nı Aç")) {
                        PermissionSettingsLink.openAutomation()
                    }
                } label: {
                    Text(String(localized: "Otomasyon"))
                    Text(String(localized: "Çalan parçayı gösterip kontrol etmek için Spotify ve Müzik ile konuşmak gerekir; izin ilk kullanımda istenir."))
                }
            } header: {
                Text(String(localized: "Otomasyon"))
            }

            Section {
                LabeledContent {
                    HStack(spacing: Metrics.grid) {
                        notificationBadge
                        if model.permissions.notifications == .notDetermined {
                            Button(String(localized: "İzin İste…")) {
                                Task { await model.requestNotifications() }
                            }
                        }
                        Button(String(localized: "Sistem Ayarları'nı Aç")) {
                            PermissionSettingsLink.openNotifications()
                        }
                    }
                } label: {
                    Text(String(localized: "Bildirimler"))
                    Text(String(localized: "Bir agent oturumu bitince ya da girdi beklediğinde haber vermek için."))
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
            StatusBadge(granted: true, text: String(localized: "Verildi"))
        case .denied:
            StatusBadge(granted: false, text: String(localized: "Reddedildi"))
        case .notDetermined:
            StatusBadge(granted: false, text: String(localized: "İlk kullanımda istenir"))
        case .appNotRunning:
            StatusBadge(granted: false, text: String(localized: "Uygulama açık değil"))
        }
    }

    @ViewBuilder
    private var notificationBadge: some View {
        switch model.permissions.notifications {
        case .authorized:
            StatusBadge(granted: true, text: String(localized: "Açık"))
        case .denied:
            StatusBadge(granted: false, text: String(localized: "Kapalı"))
        case .notDetermined:
            StatusBadge(granted: false, text: String(localized: "İlk kullanımda istenir"))
        case .unavailable:
            StatusBadge(granted: false, text: String(localized: "Kullanılamıyor"))
        }
    }
}

// MARK: - Durum rozeti

/// Yeşil/gri nokta + kısa durum metni. VoiceOver tek öğe olarak okur.
struct StatusBadge: View {
    let granted: Bool
    let text: String

    var body: some View {
        HStack(spacing: Metrics.grid / 2) {
            Image(systemName: "circle.fill")
                .imageScale(.small)
                .foregroundStyle(granted ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            Text(text)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

// MARK: - Önizleme

#if DEBUG
#Preview("İzinler") {
    PermissionsSettingsView(model: .preview)
        .frame(width: 520, height: 480)
}
#endif
