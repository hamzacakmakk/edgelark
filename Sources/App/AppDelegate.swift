import AppKit

/// Uygulamanın kökü: menü çubuğu simgesi, Shell (kenar sistemi), modüller ve
/// Ayarlar penceresi buradan kurulur ve birbirine bağlanır.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// `MainMenu`'nun bağladığı eylemler.
    static let openSettingsAction = #selector(AppDelegate.openSettings)
    static let checkForUpdatesAction = #selector(AppDelegate.checkForUpdates)

    /// Menü çubuğu simgesi; modüllerin durumunu kendisi dinler.
    private lazy var menuBar = MenuBarPresence(agentHUD: agentHUD, session: sessionModule)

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

    /// Ayarlar penceresinin modeli.
    private(set) lazy var settingsModel = SettingsModel(
        registry: registry,
        settings: .shared,
        modules: [agentHUD, notes, sessionModule, nowPlaying, shelf, clipboard, calendarModule],
        shortcuts: shortcuts
    )
    /// Ayarlar penceresi ilk istendiğinde kurulur, sonra hep aynısı gösterilir.
    private lazy var settingsWindow = SettingsWindowController(model: settingsModel)
    private var onboarding: OnboardingController?

    /// Global kısayollar ve komut paleti.
    private let shortcuts = ShortcutManager()
    private lazy var commandPalette = CommandPaletteController { [weak self] in
        self?.paletteCommands() ?? []
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        MainMenu.install(target: self, showsUpdateCheck: UpdateController.shared.isEnabled)
        installStatusItem()
        registerModules()
        applySavedSettings()
        // İzin isteği ilk kez onboarding'de, nedeni açıklanarak sorulur (PLAN §5.10).
        // Onboarding geçilmiş ama izin yoksa (kullanıcı kaldırdı, imza değişti, TCC
        // sıfırlandı) uygulama işlevsizdir: macOS'un standart diyaloğu gösterilir —
        // bu çağrı Edgelark'ı Erişilebilirlik listesine de ekler, aksi hâlde kullanıcı
        // listede bulup açamaz.
        let promptNow = EdgelarkSettings.shared.hasCompletedOnboarding && !AccessibilityPermission.isTrusted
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
        startShortcuts()
        // Lisans: EdgelarkPolarOrganizationID boşsa devre dışı, her şey free.
        LicenseManager.shared.start()
        // Sparkle: SUPublicEDKey boşsa veya DEBUG ise updater hiç başlamaz.
        _ = UpdateController.shared
        onboarding = OnboardingController.presentIfNeeded(settings: .shared, registry: registry)
        EdgelarkLog.app.info("Edgelark started")
        #if DEBUG
        DebugHarness.launchIfRequested()
        #endif
    }

    /// Menü çubuğu simgesi gizliyken Ayarlar'a dönüş yolu: Finder/Spotlight'tan
    /// Edgelark'ı yeniden açmak Ayarlar penceresini getirir.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    /// Ayarlar penceresi kapanınca uygulama kapanmaz: Edgelark menü çubuğunda yaşar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Kaydedilmiş ayarları Shell'e uygular ve Ayarlar penceresinden gelen
    /// değişiklikleri canlı bağlar. Model tek yönlü yayar; Shell'i tanımaz.
    private func applySavedSettings() {
        let settings = EdgelarkSettings.shared
        zoneManager.tuning = settings.hoverTuning
        zoneManager.revealHoldDuration = settings.revealHoldDuration
        menuBar.isVisible = !settings.hidesMenuBarIcon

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
            self?.menuBar.isVisible = visible
        }
        settingsModel.onNotesDirectoryChange = { [weak self] url in
            self?.notes.applyNotesDirectory(url)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBar.stop()
        shortcuts.stop()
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

    /// Menüyü kurar ve `MenuBarPresence`'a verir; simgenin ne göstereceği
    /// oradan yönetilir.
    private func installStatusItem() {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(
            withTitle: String(localized: "Settings…"),
            action: Self.openSettingsAction,
            keyEquivalent: ","
        ).target = self
        menu.addItem(
            withTitle: String(localized: "Command Palette"),
            action: #selector(showCommandPalette),
            keyEquivalent: ""
        ).target = self
        menu.addItem(
            withTitle: String(localized: "Refresh Edge Panels"),
            action: #selector(restartShell),
            keyEquivalent: ""
        ).target = self
        if UpdateController.shared.isEnabled {
            menu.addItem(
                withTitle: String(localized: "Check for Updates…"),
                action: Self.checkForUpdatesAction,
                keyEquivalent: ""
            ).target = self
        }
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Quit Edgelark"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        menuBar.install(menu: menu)
    }

    @objc private func checkForUpdates() {
        UpdateController.shared.checkForUpdates()
    }

    // MARK: - Kısayollar ve komut paleti

    /// Global kısayolları kurar. Kısayollar Erişilebilirlik izni gerektirmez
    /// (Carbon), dolayısıyla izin verilmemiş olsa da çalışır — kenar panelleri
    /// pasifken bile modüllere klavyeden ulaşılır.
    private func startShortcuts() {
        shortcuts.start(modules: settingsModel.modules) { [weak self] action in
            self?.perform(action)
        }
    }

    private func perform(_ action: ShortcutAction) {
        switch action {
        case .commandPalette:
            commandPalette.toggle()
        case let .openModule(id):
            // Kısayol aç/kapa: aynı tuşa ikinci kez basmak paneli kaldırır.
            openModule(id, toggling: true)
        }
    }

    /// Modülün zone'unu pinli açar. Modül kapalıysa ya da bir zone'a
    /// atanmamışsa sessizce Ayarlar'ın Kenarlar sekmesine götürür — kısayola
    /// basıp hiçbir şey olmaması en kötü sonuç.
    /// - Parameter toggling: `true` ise zone açıksa kapatılır. Kısayol böyle
    ///   davranır; komut paleti davranmaz — listeden bir şey seçmek onu kapatmak
    ///   anlamına gelmez.
    private func openModule(_ id: ModuleID, toggling: Bool = false) {
        guard EdgelarkSettings.shared.isModuleEnabled(id), let zone = registry.zone(for: id) else {
            settingsWindow.show(pane: .edges)
            return
        }
        if toggling {
            zoneManager.toggle(zone)
        } else {
            zoneManager.open(zone)
        }
    }

    /// Paletin her açılışta gösterdiği komutlar: açık modüller + uygulama eylemleri.
    private func paletteCommands() -> [EdgelarkCommand] {
        var commands: [EdgelarkCommand] = settingsModel.modules.compactMap { descriptor in
            guard EdgelarkSettings.shared.isModuleEnabled(descriptor.id) else { return nil }
            let zone = registry.zone(for: descriptor.id)
            return EdgelarkCommand(
                id: "module.\(descriptor.id.rawValue)",
                title: descriptor.title,
                subtitle: zone.map(Self.zoneTitle) ?? String(localized: "unassigned"),
                symbolName: descriptor.symbolName,
                shortcut: shortcuts.shortcut(for: .openModule(descriptor.id))
            ) { [weak self] in
                self?.openModule(descriptor.id)
            }
        }
        commands.append(
            EdgelarkCommand(
                id: "app.settings",
                title: String(localized: "Settings"),
                symbolName: "gear"
            ) { [weak self] in self?.openSettings() }
        )
        commands.append(
            EdgelarkCommand(
                id: "app.refresh",
                title: String(localized: "Refresh Edge Panels"),
                symbolName: "arrow.clockwise"
            ) { [weak self] in self?.restartShell() }
        )
        commands.append(
            EdgelarkCommand(
                id: "app.shortcuts",
                title: String(localized: "Edit Shortcuts"),
                symbolName: "keyboard"
            ) { [weak self] in self?.settingsWindow.show(pane: .shortcuts) }
        )
        commands.append(
            EdgelarkCommand(
                id: "app.quit",
                title: String(localized: "Quit Edgelark"),
                symbolName: "power"
            ) { NSApp.terminate(nil) }
        )
        return commands
    }

    /// "üst · orta" gibi okunur zone adı.
    private static func zoneTitle(_ zone: Zone) -> String {
        let edge: String = switch zone.edge {
        case .top: String(localized: "top")
        case .bottom: String(localized: "bottom")
        case .leading: String(localized: "left")
        case .trailing: String(localized: "right")
        }
        let anchor: String = switch zone.anchor {
        case .start: String(localized: "start")
        case .center: String(localized: "center")
        case .end: String(localized: "end")
        }
        return "\(edge) · \(anchor)"
    }

    /// Kenar sistemini elle yeniden kurar. `ZoneManager` uyanışta bunu kendiliğinden
    /// yapar; bu satır, iş yine de tıkandıysa kullanıcının çıkıp yeniden açmak
    /// zorunda kalmaması içindir.
    @objc private func showCommandPalette() {
        commandPalette.present()
    }

    @objc private func restartShell() {
        zoneManager.restart()
        dragReveal.restart()
    }

    @objc private func openAccessibilitySettings() {
        // Önce sistem diyaloğu: Edgelark'ı listeye ekler; sonra ilgili bölme açılır.
        AccessibilityPermission.check(prompt: true)
        AccessibilityPermission.openSystemSettings()
    }

    /// Ayarlar penceresini açar. Pencerenin sahibi uygulamadır; SwiftUI'nin
    /// `showSettingsWindow:` seçicisine güvenilmez (bkz. `main.swift`).
    @objc private func openSettings() {
        settingsWindow.show()
    }
}

extension AppDelegate: NSMenuDelegate {
    /// Menünün başındaki, her açılışta yeniden kurulan satırların ortak etiketi.
    private static let headerItemTag = 901

    /// Menünün başı: önce canlı özet (oturum · kota), sonra izin uyarısı.
    ///
    /// Özet en üstte: menü tıklandığı an bakılan yer orası ve orada bir cevap
    /// varsa kullanıcının panele gitmesi gerekmez. Bölgenin tamamı her açılışta
    /// silinip yeniden kuruluyor — satırlar ayraçlarıyla birlikte gitmezse menü
    /// her açılışta bir ayraç daha uzardı.
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where item.tag == Self.headerItemTag {
            menu.removeItem(item)
        }

        var header: [NSMenuItem] = []
        if let summary = menuBar.summaryItem() {
            header.append(summary)
        }
        if !AccessibilityPermission.isTrusted {
            header.append(permissionItem())
        }
        guard !header.isEmpty else { return }
        header.append(.separator())

        for (index, item) in header.enumerated() {
            item.tag = Self.headerItemTag
            menu.insertItem(item, at: index)
        }
    }

    /// Erişilebilirlik izni yokken tek tıkla Sistem Ayarları'na götüren satır.
    private func permissionItem() -> NSMenuItem {
        let item = NSMenuItem(
            title: String(localized: "Accessibility access needed…"),
            action: #selector(openAccessibilitySettings),
            keyEquivalent: ""
        )
        item.target = self
        item.image = NSImage(
            systemSymbolName: "exclamationmark.triangle",
            accessibilityDescription: nil
        )
        return item
    }
}
