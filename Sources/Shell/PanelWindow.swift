import AppKit
import SwiftUI

/// Kenar panelinin taşıyıcı penceresi.
///
/// Nonactivating bir `NSPanel`'dir: öne geldiğinde Perch'i aktif uygulama yapmaz,
/// dolayısıyla kullanıcının yazdığı editörden odak çalınmaz. `.statusBar`
/// seviyesinde ve `.canJoinAllSpaces + .fullScreenAuxiliary` davranışıyla tam ekran
/// uygulamaların da üstünde, her Space'te görünür.
///
/// Pencerenin çerçevesi panelin açık hâldeki nihai konumudur; kayma animasyonu
/// içerideki SwiftUI katmanının `offset`'iyle yapılır ve pencere sınırında —
/// yani tam ekran kenarında — kırpılır. Böylece pencere çerçevesi hiç oynamaz,
/// spring animasyonu SwiftUI tarafında kalır.
public final class PanelWindow: NSPanel {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Bu pencerenin bağlı olduğu zone.
    public let zone: Zone

    private let host: NSHostingView<AnyView>

    /// - Parameters:
    ///   - zone: Panelin yaslandığı zone.
    ///   - contentRect: Panelin açık hâldeki ekran çerçevesi.
    ///   - rootView: SwiftUI içeriği.
    public init(zone: Zone, contentRect: CGRect, rootView: AnyView) {
        self.zone = zone
        self.host = NSHostingView(rootView: rootView)

        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        // AppKit'in pencere gölgesi cam/visual-effect katmanını opak sayıp panelin
        // TAMAMI için dikdörtgen gölge çiziyor — yuvarlak köşelerin arkasında kare
        // görünüyordu. Gölgeyi yuvarlak şekilden PerchSurface çizer.
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]

        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        // Kayma animasyonunu SwiftUI yürütür; AppKit'in kendi pencere animasyonu kapalı.
        animationBehavior = .none
        // Kapalıyken içeriğin altındaki uygulamaya tıklanabilsin.
        ignoresMouseEvents = true

        host.autoresizingMask = [.width, .height]
        host.frame = CGRect(origin: .zero, size: contentRect.size)
        contentView = host
    }

    /// Nonactivating panel key olabilmelidir; aksi hâlde panel içindeki metin
    /// alanları (örneğin Scratch Notes) yazı alamaz.
    override public var canBecomeKey: Bool { true }

    /// Panel hiçbir zaman ana pencere olmaz — Perch'in ana penceresi yoktur.
    override public var canBecomeMain: Bool { false }

    /// SwiftUI içeriğini değiştirir (modül ataması değişince).
    public func setRootView(_ view: AnyView) {
        host.rootView = view
    }

    /// Panelin açık hâldeki çerçevesini günceller. Ekran yapılandırması değişince
    /// veya modülün talep ettiği boyut değişince çağrılır.
    public func updateStageFrame(_ frame: CGRect) {
        guard self.frame != frame else { return }
        setFrame(frame, display: true)
        host.frame = CGRect(origin: .zero, size: frame.size)
    }

    /// Paneli etkileşime açar veya kapatır. `.peek` şeridi asla etkileşimli
    /// değildir, dolayısıyla saydam gövde altındaki uygulamaya tıklamayı engellemez.
    public func setInteractive(_ interactive: Bool) {
        ignoresMouseEvents = !interactive
    }

    /// Paneli odak çalmadan öne getirir.
    public func present() {
        guard !isVisible else { return }
        orderFrontRegardless()
    }

    /// Paneli ekrandan kaldırır.
    public func dismiss() {
        guard isVisible else { return }
        orderOut(nil)
    }
}
