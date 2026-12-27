import AppKit
import SwiftUI

/// Ayarlar penceresinin sahibi.
///
/// Pencere uygulamanındır; SwiftUI'nin `Settings` sahnesi kullanılmaz. Nedeni
/// `Sources/App/main.swift`'te yazılı: accessory bir uygulamada o sahneyi açan
/// `showSettingsWindow:` çağrısı yanıtlayıcı zinciri boş olduğu için sessizce
/// düşüyordu. Burada `makeKeyAndOrderFront` var — açılır ya da açılmaz, sessiz
/// başarısızlık yok.
///
/// `OnboardingController` ile aynı kalıp: tekil, `isReleasedWhenClosed = false`,
/// kapanınca yok edilmez; ikinci çağrıda aynı pencere öne gelir.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let model: SettingsModel

    /// - Parameter model: Ayarlar ekranının modeli; AppDelegate'in modeliyle aynı
    ///   nesne olmalıdır ki Shell'e giden köprüler (`onTuningChange` vb.) bağlı kalsın.
    public init(model: SettingsModel) {
        self.model = model

        let size = SettingsRootView.windowSize
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Edgelark Settings")
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.level = .normal
        // Accessory uygulamanın penceresi kullanıcının o an baktığı Space'te açılmalı.
        window.collectionBehavior = [.moveToActiveSpace]
        window.contentMinSize = size
        window.contentMaxSize = size
        self.window = window
        super.init()

        window.contentView = NSHostingView(rootView: SettingsRootView(model: model))
        window.setContentSize(size)
        window.delegate = self
        window.center()
    }

    // Açık deinit: bkz. `SettingsModel.deinit` notu.
    deinit {}

    /// Pencereyi açar ve öne getirir.
    /// - Parameter pane: Açılacak sekme; `nil` ise son seçili sekme korunur.
    public func show(pane: SettingsPane? = nil) {
        if let pane {
            model.selectedPane = pane
        }
        // Tazeleme burada yapılmaz: `GeneralSettingsView` giriş öğesini `onAppear`'da,
        // `PermissionsSettingsView` izinleri `.task` ve `didBecomeKey`'de zaten okur.
        // Burada bir kez daha okumak yalnız açılışı geciktiriyordu.
        if !window.isVisible {
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // Accessory uygulamada aktivasyon bazen bir çalışma döngüsü geç oturuyor;
        // pencere o aralıkta arkada kalmasın.
        window.orderFrontRegardless()
        EdgelarkLog.ui.info("Settings opened")
    }

    /// Pencere şu an ekranda mı?
    public var isPresented: Bool { window.isVisible }

    // MARK: NSWindowDelegate

    public func windowWillClose(_ notification: Notification) {
        EdgelarkLog.ui.info("Settings closed")
    }
}
