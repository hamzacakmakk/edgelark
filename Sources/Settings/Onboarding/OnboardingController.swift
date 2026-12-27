import AppKit
import SwiftUI

/// İlk çalıştırma penceresini yönetir.
///
/// Standart başlıklı, kapatılabilir, ortalanmış bir `NSWindow`; seviye normal
/// (floating değil). Pencere nasıl kapanırsa kapansın onboarding tamamlanmış
/// sayılır — kullanıcı bir kez geçtiyse tekrar rahatsız etmeyiz; İzinler sekmesi
/// zaten her şeyi gösterir.
///
/// ```swift
/// OnboardingController.presentIfNeeded(settings: .shared, registry: registry)
/// ```
@MainActor
public final class OnboardingController: NSObject, NSWindowDelegate {
    private static var current: OnboardingController?

    private let settings: EdgelarkSettings
    private let window: NSWindow

    private init(settings: EdgelarkSettings, registry: ModuleRegistry) {
        self.settings = settings

        let modules = registry.modules.values.sorted { $0.title < $1.title }
        let model = SettingsModel(registry: registry, settings: settings, modules: modules)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Welcome to Edgelark")
        window.isReleasedWhenClosed = false
        window.level = .normal
        window.collectionBehavior = [.moveToActiveSpace]
        self.window = window
        super.init()

        window.contentView = NSHostingView(
            rootView: OnboardingView(model: model) { [weak self] in
                self?.finish()
            }
        )
        window.delegate = self
        window.center()
    }

    // Açık deinit: bkz. `SettingsModel.deinit` notu. Pencere kapanınca AppKit
    // geri çağrısından serbest bırakılır.
    deinit {}

    /// Kullanıcı akışı daha önce görmediyse pencereyi açar.
    /// - Returns: Gösterilen denetleyici; gerek yoksa `nil`.
    @discardableResult
    public static func presentIfNeeded(settings: EdgelarkSettings, registry: ModuleRegistry) -> OnboardingController? {
        guard !settings.hasCompletedOnboarding else { return nil }
        return present(settings: settings, registry: registry)
    }

    /// Akışı koşulsuz açar (ör. Yardım menüsünden "Tanıtımı Yeniden Göster").
    @discardableResult
    public static func present(settings: EdgelarkSettings, registry: ModuleRegistry) -> OnboardingController {
        if let current {
            current.show()
            return current
        }
        let controller = OnboardingController(settings: settings, registry: registry)
        current = controller
        controller.show()
        EdgelarkLog.ui.info("Onboarding opened")
        return controller
    }

    /// Pencere şu an ekranda mı?
    public static var isPresented: Bool { current != nil }

    private func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        settings.hasCompletedOnboarding = true
        window.close()
    }

    // MARK: NSWindowDelegate

    public func windowWillClose(_ notification: Notification) {
        settings.hasCompletedOnboarding = true
        Self.current = nil
        EdgelarkLog.ui.info("Onboarding closed")
    }
}
