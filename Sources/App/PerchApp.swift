import AppKit
import SwiftUI

@main
struct PerchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Perch bir accessory uygulamadır: pencere sunmaz, Dock'ta görünmez.
        // Tüm arayüz Shell'in yönettiği kenar panellerinde ve menü çubuğunda yaşar.
        Settings {
            SettingsRootView(model: delegate.settingsModel)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    private var statusItem: NSStatusItem?

    // Shell: kenar sistemi. Sıralama önemli — presenter ve registry,
    // ZoneManager'dan önce ayakta olmalı.
    private let registry = ModuleRegistry()
    private let presenter = PanelPresenter()
    private lazy var zoneManager = ZoneManager(presenter: presenter, registry: registry)

    // Omurga: hangi projede olduğumuzu bilir, tüm modülleri yeniden kapsamlandırır.
    private let contextEngine = ContextEngine()
    private let agentHUD = AgentHUDModule()
    private let notes = NotesModule()
    private let sessionModule = SessionModule()
    private let nowPlaying = NowPlayingModule()
    private let shelf = ShelfModule()
    private let clipboard = ClipboardModule()
    private let calendarModule = CalendarModule()
    // Finder'dan kenara sürükleyince Raf'ı açar; AX izni gerekmez.
    private let dragReveal = DragReveal()

    /// Ayarlar penceresinin modeli; `PerchApp`'in `Settings` sahnesi buradan okur.
    private(set) lazy var settingsModel = SettingsModel(
        registry: registry,
        settings: .shared,
        modules: [agentHUD, notes, sessionModule, nowPlaying, shelf, clipboard, calendarModule]
    )
    private var onboarding: OnboardingController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installStatusItem()
        registerModules()
        applySavedSettings()
        // İzin isteği ilk kez onboarding'de, nedeni açıklanarak sorulur (PLAN §5.10).
        // Onboarding geçilmiş ama izin yoksa (kullanıcı kaldırdı, imza değişti, TCC
        // sıfırlandı) uygulama işlevsizdir: macOS'un standart diyaloğu gösterilir —
        // bu çağrı Perch'i Erişilebilirlik listesine de ekler, aksi hâlde kullanıcı
        // listede bulup açamaz.
        let promptNow = PerchSettings.shared.hasCompletedOnboarding && !AccessibilityPermission.isTrusted
        zoneManager.start(promptForPermission: promptNow)
        startContextEngine()
        agentHUD.start()
        sessionModule.start()
        nowPlaying.start()
        clipboard.start()
        // Ekran görüntüsü klasörünü izler (tercih kapalıysa yeni dosyaları almaz).
        shelf.start()
        // Yalnız izin durumunu okur; izin paneli ilk açılışta istenir.
        calendarModule.start()
        dragReveal.start()
        // Lisans: PerchPolarOrganizationID boşsa devre dışı, her şey free.
        LicenseManager.shared.start()
        // Sparkle: SUPublicEDKey boşsa veya DEBUG ise updater hiç başlamaz.
        _ = UpdateController.shared
        onboarding = OnboardingController.presentIfNeeded(settings: .shared, registry: registry)
        PerchLog.app.info("Perch başladı")
    }

    /// Menü çubuğu simgesi gizliyken Ayarlar'a dönüş yolu: Finder/Spotlight'tan
    /// Perch'i yeniden açmak Ayarlar penceresini getirir.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    /// Kaydedilmiş ayarları Shell'e uygular ve Ayarlar penceresinden gelen
    /// değişiklikleri canlı bağlar. Model tek yönlü yayar; Shell'i tanımaz.
    private func applySavedSettings() {
        let settings = PerchSettings.shared
        zoneManager.tuning = settings.hoverTuning
        zoneManager.revealHoldDuration = settings.revealHoldDuration
        statusItem?.isVisible = !settings.hidesMenuBarIcon

        settingsModel.onTuningChange = { [weak self] tuning in
            self?.zoneManager.tuning = tuning.hover
            self?.zoneManager.revealHoldDuration = tuning.revealHoldDuration
        }
        settingsModel.onModuleToggle = { [weak self] id, enabled in
            guard let self else { return }
            if !enabled, let zone = self.registry.zone(for: id) {
                self.zoneManager.dismiss(zone)
            }
            self.registry.moduleAvailabilityDidChange(id)
        }
        settingsModel.onMenuBarIconVisibilityChange = { [weak self] visible in
            self?.statusItem?.isVisible = visible
        }
        settingsModel.onNotesDirectoryChange = { [weak self] url in
            self?.notes.applyNotesDirectory(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        dragReveal.stop()
        calendarModule.stop()
        clipboard.stop()
        shelf.stop()
        nowPlaying.stop()
        sessionModule.stop()
        agentHUD.stop()
        contextEngine.stop()
        zoneManager.stop()
        presenter.teardown()
    }

    /// Bağlam değişimini tek noktadan tüm modüllere yayar. Motor kendi debounce'unu
    /// yapar ve aynı bağlamı iki kez yayınlamaz; burada ek filtre gerekmez.
    private func startContextEngine() {
        contextEngine.onChange = { [weak self] context in
            self?.registry.contextDidChange(context)
        }
        contextEngine.start()
        registry.contextDidChange(contextEngine.current)
    }

    /// Modüller birleştirildikçe buraya eklenir. Zone yerleşimini
    /// `ModuleRegistry` `preferredZones`'a göre kendi yapar.
    private func registerModules() {
        registry.register([
            agentHUD,
            notes,
            sessionModule,
            nowPlaying,
            shelf,
            clipboard,
            calendarModule,
        ])
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // Marka işareti (kenara tünemiş kuş); katalogda yoksa SF Symbol yedeği.
        let mark = NSImage(named: "MenuBarMark")
        mark?.accessibilityDescription = "Perch"
        item.button?.image = mark ?? NSImage(
            systemSymbolName: "bird",
            accessibilityDescription: "Perch"
        )
        item.button?.image?.isTemplate = true

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(
            withTitle: "Ayarlar…",
            action: #selector(openSettings),
            keyEquivalent: ","
        ).target = self
        if UpdateController.shared.isEnabled {
            menu.addItem(
                withTitle: "Güncellemeleri Denetle…",
                action: #selector(checkForUpdates),
                keyEquivalent: ""
            ).target = self
        }
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Perch'ten Çık",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        item.menu = menu
        statusItem = item
    }

    @objc private func checkForUpdates() {
        UpdateController.shared.checkForUpdates()
    }

    @objc private func openAccessibilitySettings() {
        // Önce sistem diyaloğu: Perch'i listeye ekler; sonra ilgili bölme açılır.
        AccessibilityPermission.check(prompt: true)
        AccessibilityPermission.openSystemSettings()
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if #available(macOS 14.0, *) {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }
}

extension AppDelegate: NSMenuDelegate {
    private static let permissionItemTag = 901

    /// Erişilebilirlik izni yokken menünün başında tek tıkla Sistem Ayarları'na
    /// götüren bir satır gösterir; izin gelince satır kaybolur.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if let existing = menu.item(withTag: Self.permissionItemTag) {
            menu.removeItem(existing)
        }
        guard !AccessibilityPermission.isTrusted else { return }

        let item = NSMenuItem(
            title: "Erişilebilirlik izni gerekli…",
            action: #selector(openAccessibilitySettings),
            keyEquivalent: ""
        )
        item.target = self
        item.tag = Self.permissionItemTag
        item.image = NSImage(
            systemSymbolName: "exclamationmark.triangle",
            accessibilityDescription: nil
        )
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
    }
}
