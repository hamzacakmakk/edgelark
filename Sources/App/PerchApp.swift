import AppKit
import SwiftUI

@main
struct PerchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Perch bir accessory uygulamadır: pencere sunmaz, Dock'ta görünmez.
        // Tüm arayüz Shell'in yönettiği kenar panellerinde ve menü çubuğunda yaşar.
        Settings {
            PlaceholderSettingsView()
        }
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
    private let sessionModule = SessionModule()
    private let nowPlaying = NowPlayingModule()
    private let shelf = ShelfModule()
    // Finder'dan kenara sürükleyince Raf'ı açar; AX izni gerekmez.
    private let dragReveal = DragReveal()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installStatusItem()
        registerModules()
        // Onboarding (Faz 5) gelince izin isteği oraya taşınır; şimdilik ilk
        // açılışta sistem diyaloğu gösterilir, izin verilince kendiliğinden başlar.
        zoneManager.start(promptForPermission: true)
        startContextEngine()
        agentHUD.start()
        sessionModule.start()
        nowPlaying.start()
        dragReveal.start()
        // Lisans: PerchPolarOrganizationID boşsa devre dışı, her şey free.
        LicenseManager.shared.start()
        // Sparkle: SUPublicEDKey boşsa veya DEBUG ise updater hiç başlamaz.
        _ = UpdateController.shared
        PerchLog.app.info("Perch başladı")
    }

    func applicationWillTerminate(_ notification: Notification) {
        dragReveal.stop()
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
            NotesModule(),
            sessionModule,
            nowPlaying,
            shelf,
        ])
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(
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

/// Faz 5'te gerçek ayarlar paneliyle değiştirilecek.
private struct PlaceholderSettingsView: View {
    var body: some View {
        Text("Perch")
            .font(.title3)
            .padding(40)
            .frame(width: 420, height: 220)
    }
}
