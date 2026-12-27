import AppKit
import SwiftUI

/// Komut paletinin penceresi.
///
/// `PanelWindow` gibi nonactivating bir `NSPanel`: açılınca Edgelark ön plana
/// **gelmez**, dolayısıyla palet kapanınca odak kullanıcının yazdığı uygulamada
/// kalır — araya girmeyen bir araç olmanın tamamı bu. Klavye odağını yalnız panel
/// alır (`canBecomeKey`).
///
/// Palet dışına tıklamak ya da başka bir pencereye geçmek paleti kapatır.
@MainActor
public final class CommandPaletteController: NSObject, NSWindowDelegate {
    /// Paletin sabit genişliği ve en fazla yüksekliği.
    public static let size = CGSize(width: 560, height: 420)

    private let model = CommandPaletteModel()
    private var window: NSPanel?
    private var outsideClickMonitor: Any?
    /// Palet her açılışta komutları yeniden ister; liste bayatlamasın.
    private let commandProvider: () -> [EdgelarkCommand]

    /// - Parameter commandProvider: Palet açılırken çağrılır, güncel komutları verir.
    public init(commandProvider: @escaping () -> [EdgelarkCommand]) {
        self.commandProvider = commandProvider
        super.init()
        model.onDismiss = { [weak self] in self?.close() }
    }

    // Açık deinit: bkz. `SettingsModel.deinit` notu.
    deinit {}

    /// Palet ekranda mı?
    public var isPresented: Bool { window?.isVisible ?? false }

    /// Açık ise kapatır, değilse açar — kısayola iki kez basmak paleti kapatsın.
    public func toggle() {
        if isPresented {
            close()
        } else {
            present()
        }
    }

    /// Paleti açar.
    public func present() {
        model.reload(commandProvider())
        var panel = window ?? makeWindow()
        position(panel)
        panel.rejoinAllSpaces()
        panel.orderFrontRegardless()
        // Tam ekran bir Space'e yapışmış eski pencere (bkz. `rejoinAllSpaces`)
        // burada görünmez; yenisi aktif Space'te doğar.
        if !panel.isOnActiveSpace {
            panel.orderOut(nil)
            panel.close()
            panel = makeWindow()
            position(panel)
            panel.orderFrontRegardless()
        }
        window = panel
        panel.makeKey()
        installOutsideClickMonitor()
        EdgelarkLog.shell.info("Command palette opened")
    }

    /// Paleti kapatır.
    public func close() {
        removeOutsideClickMonitor()
        window?.orderOut(nil)
    }

    // MARK: Pencere

    private func makeWindow() -> NSPanel {
        let panel = CommandPalettePanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Gölgeyi yuvarlak şekilden `EdgelarkSurface` çiziyor; AppKit'inki kare olurdu.
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.delegate = self

        let host = NSHostingView(rootView: CommandPaletteView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        return panel
    }

    /// İmlecin bulunduğu ekranda, yatayda ortalı, üstten ekranın beşte biri —
    /// Spotlight'ın durduğu yer. Göz zaten oraya bakıyor.
    private func position(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        panel.layoutIfNeeded()
        let height = panel.contentView?.fittingSize.height ?? Self.size.height
        let size = CGSize(width: Self.size.width, height: min(height, Self.size.height))
        panel.setFrame(
            CGRect(
                x: area.midX - size.width / 2,
                y: area.maxY - size.height - area.height * 0.2,
                width: size.width,
                height: size.height
            ),
            display: true
        )
    }

    // MARK: Dışarı tıklama

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { [weak self] in self?.close() }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    // MARK: NSWindowDelegate

    /// Başka bir pencere klavyeyi alırsa palet kapanır.
    public func windowDidResignKey(_ notification: Notification) {
        close()
    }
}

/// Borderless panel varsayılan olarak key olamaz; palet klavye ister.
private final class CommandPalettePanel: NSPanel {
    nonisolated deinit {}
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
