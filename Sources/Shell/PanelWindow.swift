import AppKit
import QuartzCore
import SwiftUI

/// Kenar panelinin taşıyıcı penceresi.
///
/// Nonactivating bir `NSPanel`'dir: öne geldiğinde Edgelark'ı aktif uygulama yapmaz,
/// dolayısıyla kullanıcının yazdığı editörden odak çalınmaz. `.statusBar`
/// seviyesinde ve `.canJoinAllSpaces + .fullScreenAuxiliary` davranışıyla tam ekran
/// uygulamaların da üstünde, her Space'te görünür.
///
/// Pencerenin çerçevesi panelin açık hâldeki nihai konumudur; kayma animasyonu
/// içerideki SwiftUI katmanının `offset`'iyle yapılır ve pencere sınırında —
/// yani tam ekran kenarında — kırpılır. Böylece pencere çerçevesi hiç oynamaz,
/// spring animasyonu SwiftUI tarafında kalır.
///
/// Açılış ölçeği (`edgelarkPanelEntry`) buraya düşer: SwiftUI katmanı fazı biliyor
/// ama "az önce açıldı" anını bilmiyor — paneli etkileşime açan taraf pencere.
public final class PanelWindow: NSPanel {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Bu pencerenin bağlı olduğu zone.
    public let zone: Zone

    private let host: FirstMouseHostingView

    /// Açılış ölçeğinin tetikleyicisi; `setInteractive(_:)` besler.
    private let entry: PanelEntryState

    /// Panelin şu anki etkileşim durumu. Açılış animasyonu yalnız kapalıdan
    /// açığa geçişte oynasın diye tutuluyor: Shell aynı fazı (ör. pinlenmiş
    /// panel) art arda uygulayabiliyor, her seferinde yeniden büyümemeli.
    private var interactive = false

    /// - Parameters:
    ///   - zone: Panelin yaslandığı zone.
    ///   - contentRect: Panelin açık hâldeki ekran çerçevesi.
    ///   - rootView: SwiftUI içeriği.
    public init(zone: Zone, contentRect: CGRect, rootView: AnyView) {
        let entry = PanelEntryState()
        self.zone = zone
        self.entry = entry
        self.host = FirstMouseHostingView(rootView: Self.staged(rootView, zone: zone, entry: entry))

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
        // görünüyordu. Gölgeyi yuvarlak şekilden EdgelarkSurface çizer.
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
        // İmleç panelin üstündeyken hareket olayları yerel monitöre düşsün:
        // Shell paneli "imleç burada" diye bundan öğrenir (grace, sessiz açılan
        // panele odak verme).
        acceptsMouseMovedEvents = true

        host.autoresizingMask = [.width, .height]
        host.frame = CGRect(origin: .zero, size: contentRect.size)
        contentView = host
    }

    /// Nonactivating panel key olabilmelidir; aksi hâlde panel içindeki metin
    /// alanları (örneğin Scratch Notes) yazı alamaz.
    override public var canBecomeKey: Bool { true }

    /// Panel hiçbir zaman ana pencere olmaz — Edgelark'ın ana penceresi yoktur.
    override public var canBecomeMain: Bool { false }

    /// SwiftUI içeriğini değiştirir (modül ataması değişince).
    public func setRootView(_ view: AnyView) {
        host.rootView = Self.staged(view, zone: zone, entry: entry)
    }

    /// Panelin açık hâldeki çerçevesini günceller. Ekran yapılandırması değişince
    /// veya modülün talep ettiği boyut değişince çağrılır.
    public func updateStageFrame(_ frame: CGRect) {
        guard self.frame != frame else { return }
        // Çerçeve değişince CALayer örtük animasyonu içeriği bir kare boyunca
        // gerip bırakıyordu (panel yer değiştirirken diyagonal bir kayma).
        // Hareketin tamamı SwiftUI'da; katmanın kendi animasyonu kapatılıyor.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setFrame(frame, display: true)
        host.frame = CGRect(origin: .zero, size: frame.size)
        CATransaction.commit()
    }

    /// Paneli etkileşime açar veya kapatır. `.peek` şeridi asla etkileşimli
    /// değildir, dolayısıyla saydam gövde altındaki uygulamaya tıklamayı engellemez.
    ///
    /// Kapalıdan açığa geçiş aynı zamanda açılış ölçeğini tetikler; peek → tam
    /// panel geçişinde kayma olmadığı için hareketi tek başına bu taşıyor.
    public func setInteractive(_ interactive: Bool) {
        if interactive, !self.interactive {
            entry.open()
            pointerOutsideContent = false
        }
        self.interactive = interactive
        updateMouseAcceptance()
    }

    /// İmleç panelin saydam bölgesinde mi (bkz. `PanelPresenter.updatePointerPassthrough`).
    /// İçerik saran panelin penceresi sahne boyundadır; `ignoresMouseEvents` açıkça
    /// `false` yapılınca AppKit saydam pikselleri de pencereye sayar ve alttaki
    /// uygulamaya gidecek tıklamaları yutar.
    public func setPointerOutsideContent(_ outside: Bool) {
        guard outside != pointerOutsideContent else { return }
        pointerOutsideContent = outside
        updateMouseAcceptance()
    }

    private var pointerOutsideContent = false

    private func updateMouseAcceptance() {
        let ignores = !interactive || pointerOutsideContent
        if ignoresMouseEvents != ignores { ignoresMouseEvents = ignores }
    }

    /// SwiftUI içeriğini açılış ölçeğiyle sarar. `init` içinde `self`'e
    /// dokunulamadığı için statik.
    private static func staged(_ view: AnyView, zone: Zone, entry: PanelEntryState) -> AnyView {
        AnyView(view.edgelarkPanelEntry(edge: zone.edge, state: entry))
    }

    /// Paneli odak çalmadan öne getirir.
    ///
    /// `isVisible` koşulu yok: ekran uyuyup döndüğünde veya bağlı ekran değiştiğinde
    /// AppKit pencereyi hâlâ "görünür" sayarken pencere sunucusu onu ekrandan
    /// düşürmüş olabiliyor; o koşul paneli bir daha hiç öne getirmiyordu. Yalnız
    /// faz değişiminde çağrılır, tekrar öne almak zararsız.
    public func present() {
        rejoinAllSpaces()
        orderFrontRegardless()
    }

    /// Paneli ekrandan kaldırır.
    public func dismiss() {
        guard isVisible else { return }
        orderOut(nil)
    }
}

extension NSWindow {
    /// `.canJoinAllSpaces` davranışını pencere sunucusuna yeniden bildirir.
    ///
    /// Tam ekran uygulamalar (her biri ayrı Space) arasında gezerken klavye
    /// odağı almış panel bazen tek bir Space'e yapışıyordu: davranış bayrağı
    /// AppKit'te duruyor, pencere sunucusunda ise pencere yalnız o tam ekran
    /// Space'e bağlı kalıyor ve başka masaüstünde hiç görünmüyordu. Bayrağı
    /// silip geri yazmak bağı tazeler; ucuz, görünür bir etkisi yok.
    func rejoinAllSpaces() {
        let behavior = collectionBehavior
        guard behavior.contains(.canJoinAllSpaces) else { return }
        collectionBehavior = []
        collectionBehavior = behavior
    }
}

/// Panelin içeriği. Pencere key değilken de (ör. izin paneli odak almadan açıldı)
/// ilk tıklama doğrudan düğmeye gider; önce pencereyi seçip ikinci tıklama
/// beklenmez.
final class FirstMouseHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
