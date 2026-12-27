#if DEBUG
import Foundation

/// Önizlemeler için sistemden bağımsız bağımlılıklar.
extension SettingsModel {
    /// Geçici bir `UserDefaults` suite'i, dört örnek modül ve sahte izin/giriş
    /// öğesi kaynaklarıyla kurulmuş model. Her erişim yeni bir örnek verir.
    static var preview: SettingsModel {
        let suite = "com.hamzacakmak.edgelark.preview"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)

        let registry = ModuleRegistry(defaults: defaults)
        let settings = EdgelarkSettings(defaults: defaults)
        let modules = [
            ModuleDescriptor(id: .notes, title: String(localized: "Notes"), symbolName: "note.text"),
            ModuleDescriptor(id: .agentHUD, title: String(localized: "Agents"), symbolName: "circle.hexagongrid"),
            ModuleDescriptor(id: .nowPlaying, title: String(localized: "Now Playing"), symbolName: "music.note"),
            ModuleDescriptor(id: .shelf, title: String(localized: "Shelf"), symbolName: "tray"),
        ]
        registry.assign(.notes, to: Zone(.leading, .center))
        registry.assign(.agentHUD, to: Zone(.top, .center))
        registry.assign(.shelf, to: Zone(.trailing, .center))

        return SettingsModel(
            registry: registry,
            settings: settings,
            moduleDescriptors: modules,
            agentHUDPreferences: AgentHUDPreferences(defaults: defaults),
            loginItem: PreviewLoginItem(),
            permissionProbe: PreviewPermissionProbe()
        )
    }
}

/// `SMAppService`'e dokunmayan giriş öğesi.
final class PreviewLoginItem: LoginItemController {
    var status: LaunchAtLoginStatus = .notRegistered
    deinit {}
    func register() throws { status = .enabled }
    func unregister() throws { status = .notRegistered }
}

/// Sabit izin durumları veren yoklayıcı.
final class PreviewPermissionProbe: PermissionProbe {
    deinit {}
    func accessibilityGranted() -> Bool { true }
    func notificationStatus() async -> NotificationPermissionStatus { .notDetermined }
    func requestNotifications() async -> NotificationPermissionStatus { .authorized }
    func automationStatus(for target: AutomationTarget) async -> AutomationPermissionStatus {
        target == .spotify ? .appNotRunning : .granted
    }
}
#endif
