import AppKit

/// Uygulamanın ana menü çubuğu.
///
/// Accessory bir uygulamanın da ana menüsü olmalıdır: pencere öne geldiğinde
/// menü çubuğu onunla değişir ve **Düzen menüsü olmadan metin alanlarında
/// ⌘C / ⌘V çalışmaz** (bu kısayollar yanıtlayıcı zincirine ana menü üzerinden
/// iner). SwiftUI'nin `App` sahnesi bu menüyü bedava veriyordu; giriş noktası
/// AppKit'e taşındığı için burada elle kuruluyor.
@MainActor
enum MainMenu {
    /// Ana menüyü kurar ve `NSApp.mainMenu`'ya bağlar.
    /// - Parameters:
    ///   - target: "Ayarlar…" ve "Güncellemeleri Denetle…" eylemlerinin hedefi.
    ///   - showsUpdateCheck: Sparkle etkin değilse güncelleme satırı gizlenir.
    static func install(target: AnyObject, showsUpdateCheck: Bool) {
        let main = NSMenu()
        main.addItem(appMenuItem(target: target, showsUpdateCheck: showsUpdateCheck))
        main.addItem(editMenuItem())
        main.addItem(windowMenuItem())
        NSApp.mainMenu = main
    }

    // MARK: - Uygulama menüsü

    private static func appMenuItem(target: AnyObject, showsUpdateCheck: Bool) -> NSMenuItem {
        let name = appName
        let menu = NSMenu(title: name)

        menu.addItem(
            withTitle: String(localized: "\(name) Hakkında"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())

        menu.addItem(
            withTitle: String(localized: "Ayarlar…"),
            action: AppDelegate.openSettingsAction,
            keyEquivalent: ","
        ).target = target

        if showsUpdateCheck {
            menu.addItem(
                withTitle: String(localized: "Güncellemeleri Denetle…"),
                action: AppDelegate.checkForUpdatesAction,
                keyEquivalent: ""
            ).target = target
        }
        menu.addItem(.separator())

        let services = NSMenu(title: String(localized: "Servisler"))
        let servicesItem = NSMenuItem(title: services.title, action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        menu.addItem(servicesItem)
        NSApp.servicesMenu = services
        menu.addItem(.separator())

        menu.addItem(
            withTitle: String(localized: "\(name)'i Gizle"),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = menu.addItem(
            withTitle: String(localized: "Diğerlerini Gizle"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(
            withTitle: String(localized: "Tümünü Göster"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())

        menu.addItem(
            withTitle: String(localized: "\(name)'ten Çık"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    // MARK: - Düzen menüsü

    /// Kes/Kopyala/Yapıştır burada olmazsa Ayarlar'daki metin alanları ve lisans
    /// anahtarı kutusu kısayollara yanıt vermez.
    private static func editMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Düzen"))

        menu.addItem(withTitle: String(localized: "Geri Al"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = menu.addItem(withTitle: String(localized: "Yinele"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(.separator())

        menu.addItem(withTitle: String(localized: "Kes"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: String(localized: "Kopyala"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: String(localized: "Yapıştır"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: String(localized: "Sil"), action: #selector(NSText.delete(_:)), keyEquivalent: "")
        menu.addItem(
            withTitle: String(localized: "Tümünü Seç"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )

        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    // MARK: - Pencere menüsü

    private static func windowMenuItem() -> NSMenuItem {
        let menu = NSMenu(title: String(localized: "Pencere"))

        menu.addItem(
            withTitle: String(localized: "Simge Durumuna Küçült"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        menu.addItem(
            withTitle: String(localized: "Kapat"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        menu.addItem(.separator())
        menu.addItem(
            withTitle: String(localized: "Tümünü Öne Getir"),
            action: #selector(NSApplication.arrangeInFront(_:)),
            keyEquivalent: ""
        )

        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        NSApp.windowsMenu = menu
        return item
    }

    private static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? "Perch"
    }
}
