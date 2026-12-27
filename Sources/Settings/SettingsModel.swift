import AppKit
import Foundation
import Observation
import ServiceManagement

// MARK: - Sekmeler

/// Ayarlar penceresinin sidebar öğeleri. Sıra System Settings mantığıyla: genel
/// davranış önce, uygulamaya özgü şeyler ortada, izinler ve hakkında sonda.
public enum SettingsPane: String, CaseIterable, Identifiable, Sendable {
    case general
    case edges
    case modules
    case shortcuts
    case permissions
    case about

    public var id: String { rawValue }

    /// Sidebar ve pencere başlığında görünen ad.
    public var title: String {
        switch self {
        case .general: String(localized: "General")
        case .edges: String(localized: "Edges")
        case .modules: String(localized: "Modules")
        case .shortcuts: String(localized: "Shortcuts")
        case .permissions: String(localized: "Permissions")
        case .about: String(localized: "About")
        }
    }

    /// Sidebar simgesi.
    public var symbolName: String {
        switch self {
        case .general: "gear"
        case .edges: "rectangle.inset.filled"
        case .modules: "square.grid.2x2"
        case .shortcuts: "keyboard"
        case .permissions: "hand.raised"
        case .about: "info.circle"
        }
    }
}

// MARK: - Modül özeti

/// Ayarların ve kenar haritasının bir modül hakkında bildiği her şey.
/// Modülün kendisine erişilmez; yalnız kimlik, ad ve simge okunur.
public struct ModuleDescriptor: Identifiable, Hashable, Sendable {
    public let id: ModuleID
    public let title: String
    public let symbolName: String

    public init(id: ModuleID, title: String, symbolName: String) {
        self.id = id
        self.title = title
        self.symbolName = symbolName
    }

    /// Bir modülden özet çıkarır.
    public init(_ module: any WorkspaceModule) {
        self.init(id: type(of: module).id, title: module.title, symbolName: module.symbolName)
    }
}

// MARK: - Shell zamanlaması

/// Genel sekmesindeki dört sürenin Shell'e uygulanacak hâli.
///
/// `ZoneManager.tuning = shellTuning.hover` ve
/// `ZoneManager.revealHoldDuration = shellTuning.revealHoldDuration`.
public struct ShellTuning: Equatable, Sendable {
    /// Hover durum makinesinin eşikleri.
    public var hover: ZoneHoverTuning
    /// Modül isteğiyle açılan panelin imleç gelmezse ekranda kalma süresi.
    public var revealHoldDuration: TimeInterval

    public init(hover: ZoneHoverTuning, revealHoldDuration: TimeInterval) {
        self.hover = hover
        self.revealHoldDuration = revealHoldDuration
    }
}

// MARK: - Girişte başlat

/// `SMAppService.mainApp`'in Ayarlar'da gösterilen durumu.
public enum LaunchAtLoginStatus: Equatable, Sendable {
    /// Giriş öğesi kayıtlı ve açık.
    case enabled
    /// Kayıtlı değil.
    case notRegistered
    /// Kayıt yapıldı ama kullanıcı Sistem Ayarları'ndan onaylamalı.
    case requiresApproval
    /// Sistem uygulamayı giriş öğesi olarak bulamıyor (imzasız/paketlenmemiş build).
    case notFound
}

/// Giriş öğesi kaydını soyutlar; gerçek uygulama `SMAppService`, testler sahte.
public protocol LoginItemController: AnyObject {
    var status: LaunchAtLoginStatus { get }
    func register() throws
    func unregister() throws
}

/// `SMAppService.mainApp` sarmalayıcısı.
public final class SystemLoginItemController: LoginItemController {
    public init() {}

    public var status: LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .notRegistered: .notRegistered
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .notRegistered
        }
    }

    public func register() throws {
        try SMAppService.mainApp.register()
    }

    public func unregister() throws {
        try SMAppService.mainApp.unregister()
    }

    // Açık deinit: bkz. `SettingsModel.deinit` notu.
    deinit {}
}

// MARK: - Model

/// Ayarlar penceresinin ve onboarding'in tek modeli.
///
/// Kalıcı değerler `EdgelarkSettings`'te, yerleşim `ModuleRegistry`'de yaşar; bu nesne
/// ikisini birleştirir ve Shell'e canlı uygulanması gereken değişimleri closure'larla
/// dışarı verir. AppDelegate şunları bağlar:
///
/// ```swift
/// model.onTuningChange = { zoneManager.tuning = $0.hover; zoneManager.revealHoldDuration = $0.revealHoldDuration }
/// model.onModuleToggle = { id, enabled in ... }
/// model.onMenuBarIconVisibilityChange = { visible in statusItem.isVisible = visible }
/// model.onNotesDirectoryChange = { notes.applyNotesDirectory($0) }
/// ```
@Observable
public final class SettingsModel {
    /// Seçili sekme. Dışarıdan atanarak belirli bir sekmeye açılabilir.
    public var selectedPane: SettingsPane = .general

    /// Kayıtlı modüllerin özetleri, kayıt sırasıyla.
    public let modules: [ModuleDescriptor]

    /// Kullanıcı tercihleri. Görünümler bağlama için doğrudan okur.
    @ObservationIgnored public let settings: EdgelarkSettings

    /// Agent HUD'ın tercihleri; Modüller sekmesi doğrudan bağlar.
    @ObservationIgnored public let agentHUDPreferences: AgentHUDPreferences

    /// Global kısayollar; Kısayollar sekmesi doğrudan bağlar. AppDelegate kendi
    /// örneğini geçer ki Ayarlar'daki değişiklik canlı kayda yansısın.
    @ObservationIgnored public let shortcuts: ShortcutManager

    // MARK: Shell'e köprüler

    /// Genel sekmesindeki süreler değiştiğinde çağrılır. Canlı `ZoneManager`'a uygulanır.
    @ObservationIgnored public var onTuningChange: ((ShellTuning) -> Void)?

    /// Bir modül açılıp kapatıldığında çağrılır: `(modül, açık mı)`.
    @ObservationIgnored public var onModuleToggle: ((ModuleID, Bool) -> Void)?

    /// Menü çubuğu simgesinin görünürlüğü değiştiğinde çağrılır: `(görünür mü)`.
    @ObservationIgnored public var onMenuBarIconVisibilityChange: ((Bool) -> Void)?

    /// Not klasörü değiştiğinde çağrılır. `NotesModule.applyNotesDirectory(_:)`
    /// bağlanmazsa yalnız ayar yazılır, dosyalar taşınmaz ve modül yeniden açılışta geçer.
    @ObservationIgnored public var onNotesDirectoryChange: ((URL) -> Void)?

    // MARK: Okunan durumlar

    /// Girişte başlat durumu. `refreshLaunchAtLogin()` ile tazelenir.
    public private(set) var launchAtLoginStatus: LaunchAtLoginStatus = .notRegistered

    /// Son giriş öğesi işleminin hatası; başarılıysa `nil`.
    public private(set) var launchAtLoginError: String?

    /// İzinlerin son okunan hâli. `refreshPermissions()` ile tazelenir.
    public private(set) var permissions: PermissionSnapshot = .unknown

    @ObservationIgnored private let registry: ModuleRegistry
    @ObservationIgnored private let loginItem: any LoginItemController
    @ObservationIgnored private let permissionProbe: any PermissionProbe
    @ObservationIgnored private var accessibilityWatch: Task<Void, Never>?

    /// Uygulamanın kullandığı başlatıcı.
    /// - Parameters:
    ///   - registry: Zone yerleşiminin sahibi.
    ///   - settings: Kalıcı tercihler.
    ///   - modules: Kayıtlı modüller; yalnız `id`, `title`, `symbolName` okunur.
    public convenience init(
        registry: ModuleRegistry,
        settings: EdgelarkSettings,
        modules: [any WorkspaceModule],
        shortcuts: ShortcutManager = ShortcutManager()
    ) {
        self.init(
            registry: registry,
            settings: settings,
            moduleDescriptors: modules.map(ModuleDescriptor.init),
            shortcuts: shortcuts
        )
    }

    /// Bağımlılıkları tek tek veren başlatıcı — testler ve önizlemeler için.
    public init(
        registry: ModuleRegistry,
        settings: EdgelarkSettings,
        moduleDescriptors: [ModuleDescriptor],
        shortcuts: ShortcutManager = ShortcutManager(),
        agentHUDPreferences: AgentHUDPreferences = .shared,
        loginItem: any LoginItemController = SystemLoginItemController(),
        permissionProbe: any PermissionProbe = LivePermissionProbe()
    ) {
        self.registry = registry
        self.settings = settings
        self.modules = moduleDescriptors
        self.shortcuts = shortcuts
        self.agentHUDPreferences = agentHUDPreferences
        self.loginItem = loginItem
        self.permissionProbe = permissionProbe
    }

    /// Açık `deinit` bilinçli: varsayılan MainActor izolasyonunda açık deinit'i olmayan
    /// bir sınıf, görev bağlamı dışında (AppKit geri çağrısı, senkron test) serbest
    /// bırakılınca `swift_task_deinitOnExecutor` geri-uyumluluk yoluna girer ve
    /// macOS 26.0 çalışma zamanında `malloc` hatasıyla çöker. Açık deinit düz yolu
    /// kullanır. Bu dosyadaki tüm sınıflar aynı sebeple açık deinit taşır.
    deinit {
        accessibilityWatch?.cancel()
    }

    // MARK: - Kenarlar

    /// Zone'da duran modülün kimliği.
    public func moduleID(in zone: Zone) -> ModuleID? {
        registry.assignments[zone.id]
    }

    /// Zone'da duran modülün özeti. Kayıtlı olmayan (eski ayar) bir kimlik `nil` döner.
    public func descriptor(in zone: Zone) -> ModuleDescriptor? {
        guard let id = moduleID(in: zone) else { return nil }
        return descriptor(for: id)
    }

    /// Kimliğe göre özet.
    public func descriptor(for id: ModuleID) -> ModuleDescriptor? {
        modules.first { $0.id == id }
    }

    /// Modülün durduğu zone.
    public func zone(for id: ModuleID) -> Zone? {
        registry.zone(for: id)
    }

    /// Zone'a modül atar; `nil` zone'u boşaltır. Modül başka zone'daysa oradan taşınır.
    public func assign(_ id: ModuleID?, to zone: Zone) {
        if let id, descriptor(for: id) == nil {
            EdgelarkLog.ui.notice("Tried to assign an unknown module: \(id.rawValue, privacy: .public)")
            return
        }
        guard moduleID(in: zone) != id else { return }
        registry.assign(id, to: zone)
    }

    /// Modülü hedef zone'a taşır. Hedef doluysa oradaki modül kaynağa geçer (takas).
    /// - Returns: Yerleşim değiştiyse `true`.
    @discardableResult
    public func move(_ id: ModuleID, to destination: Zone) -> Bool {
        guard descriptor(for: id) != nil else { return false }
        let source = registry.zone(for: id)
        guard source != destination else { return false }
        let displaced = moduleID(in: destination)
        registry.assign(id, to: destination)
        if let displaced, let source, displaced != id {
            registry.assign(displaced, to: source)
        }
        return true
    }

    /// Yerleşimi modüllerin `preferredZones` tercihine döndürür.
    public func resetLayout() {
        registry.resetLayout()
    }

    // MARK: - Modüller

    /// Modül açık mı?
    public func isModuleEnabled(_ id: ModuleID) -> Bool {
        settings.isModuleEnabled(id)
    }

    /// Modülü açar/kapatır ve Shell'e haber verir.
    public func setModule(_ id: ModuleID, enabled: Bool) {
        guard settings.isModuleEnabled(id) != enabled else { return }
        settings.setModule(id, enabled: enabled)
        onModuleToggle?(id, enabled)
    }

    // MARK: - Notlar

    /// Not klasörü.
    public var notesDirectory: URL { settings.notesDirectory }

    /// Kullanıcı kendi klasörünü seçmemiş mi?
    public var usesDefaultNotesDirectory: Bool { settings.usesDefaultNotesDirectory }

    /// Not klasörünü değiştirir ve modüle taşımayı bildirir.
    public func setNotesDirectory(_ url: URL) {
        let standardized = url.standardizedFileURL
        guard standardized != settings.notesDirectory else { return }
        settings.notesDirectory = standardized
        onNotesDirectoryChange?(standardized)
    }

    /// Not klasörünü varsayılana döndürür.
    public func resetNotesDirectory() {
        guard !settings.usesDefaultNotesDirectory else { return }
        settings.resetNotesDirectory()
        onNotesDirectoryChange?(settings.notesDirectory)
    }

    /// Otomatik kaydetme gecikmesi (ms).
    public var notesAutosaveDelayMilliseconds: Int {
        get { settings.notesAutosaveDelayMilliseconds }
        set { settings.notesAutosaveDelayMilliseconds = newValue }
    }

    // MARK: - Genel: menü çubuğu

    /// Menü çubuğu simgesi gizli mi? Değişince AppDelegate'e haber verilir.
    public var hidesMenuBarIcon: Bool {
        get { settings.hidesMenuBarIcon }
        set {
            guard settings.hidesMenuBarIcon != newValue else { return }
            settings.hidesMenuBarIcon = newValue
            onMenuBarIconVisibilityChange?(!newValue)
        }
    }

    // MARK: - Genel: girişte başlat

    /// Giriş öğesi durumunu sistemden yeniden okur.
    public func refreshLaunchAtLogin() {
        launchAtLoginStatus = loginItem.status
    }

    /// Girişte başlatmayı açar/kapatır. Hata yutulmaz; `launchAtLoginError` dolar.
    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try loginItem.register()
            } else {
                try loginItem.unregister()
            }
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = error.localizedDescription
            EdgelarkLog.ui.error("Couldn't change login item: \(error.localizedDescription, privacy: .public)")
        }
        refreshLaunchAtLogin()
    }

    /// Toggle'ın gösterdiği değer: yalnız `.enabled` açık sayılır.
    public var launchesAtLogin: Bool {
        launchAtLoginStatus == .enabled
    }

    // MARK: - Genel: kenar hassasiyeti

    /// İpucu şeridinin belirme gecikmesi (s).
    public var peekDelay: TimeInterval {
        get { settings.hoverPeekDelay }
        set {
            settings.hoverPeekDelay = newValue
            publishTuning()
        }
    }

    /// Tam panele geçiş gecikmesi (s).
    public var expandDelay: TimeInterval {
        get { settings.hoverExpandDelay }
        set {
            settings.hoverExpandDelay = newValue
            publishTuning()
        }
    }

    /// İmleç çıkınca kapanmadan önceki bekleme (s).
    public var graceInterval: TimeInterval {
        get { settings.hoverGraceInterval }
        set {
            settings.hoverGraceInterval = newValue
            publishTuning()
        }
    }

    /// Kendiliğinden açılan panelin ekranda kalma süresi (s).
    public var revealHoldDuration: TimeInterval {
        get { settings.revealHoldDuration }
        set {
            settings.revealHoldDuration = newValue
            publishTuning()
        }
    }

    /// Shell'e uygulanacak güncel değerler.
    public var tuning: ShellTuning {
        ShellTuning(hover: settings.hoverTuning, revealHoldDuration: settings.revealHoldDuration)
    }

    /// Dört süre de varsayılanda mı?
    public var usesDefaultTuning: Bool {
        settings.usesDefaultHoverTuning
    }

    /// Süreleri varsayılana döndürür ve Shell'e uygular.
    public func resetTuning() {
        settings.resetHoverTuning()
        publishTuning()
    }

    private func publishTuning() {
        onTuningChange?(tuning)
    }

    // MARK: - İzinler

    /// Üç izni de sistemden yeniden okur.
    ///
    /// Sonuçlar tek tek yayımlanır, hepsi birden değil: otomasyon yoklaması hedef
    /// uygulamaya senkron bir round-trip yapar ve saniyeler sürebilir. Erişilebilirlik
    /// rozeti onu beklemez.
    public func refreshPermissions() async {
        permissions.accessibility = permissionProbe.accessibilityGranted()
        for target in AutomationTarget.all {
            permissions.automation[target] = await permissionProbe.automationStatus(for: target)
        }
        permissions.notifications = await permissionProbe.notificationStatus()
        permissions.refreshedAt = .now
    }

    /// Erişilebilirlik iznini ister ve verilene kadar yoklar.
    ///
    /// macOS'un diyaloğu yalnız ilk seferde görünür; sonrasında kullanıcı Sistem
    /// Ayarları'na gitmelidir. İki yol da burada: önce diyalog, ardından yoklama.
    public func requestAccessibility() {
        AccessibilityPermission.check(prompt: true)
        accessibilityWatch?.cancel()
        guard !AccessibilityPermission.isTrusted else {
            permissions.accessibility = true
            return
        }
        // `AccessibilityPermission.waitForTrust` yerine kendi Task'ımız: iptal
        // tutamacı `Sendable` olsun ki nonisolated deinit'ten iptal edilebilsin.
        accessibilityWatch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, let self else { return }
                if AccessibilityPermission.isTrusted {
                    self.permissions.accessibility = true
                    self.accessibilityWatch = nil
                    return
                }
            }
        }
    }

    /// Bildirim izni ister; sistem diyaloğu bir kez görünür.
    public func requestNotifications() async {
        permissions.notifications = await permissionProbe.requestNotifications()
    }
}
