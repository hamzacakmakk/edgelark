import AppKit
import Observation
import SwiftUI

/// Bir panelin SwiftUI katmanına verilen durum. `PanelPresenter` yazar, görünüm okur.
@Observable
final class PanelViewModel {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    var zone: Zone
    var phase: PanelPhase = .hidden {
        didSet { if phase != .hidden { lastShownPhase = phase } }
    }
    /// En son görünen faz; kapanış animasyonunda hangi katmanın kayarak
    /// çıkacağını belirler.
    private(set) var lastShownPhase: PanelPhase = .peek
    var stageSize: CGSize
    var peekContent: AnyView
    var expandedContent: AnyView
    /// Panel ekrandan tamamen kalktı mı?
    ///
    /// Kapanma animasyonu bittikten sonra `true` olur ve görünüm **hiçbir şey**
    /// çizmez. Sebebi: pencereyi `orderOut` etmek SwiftUI'yi durdurmuyor —
    /// içerideki sonsuz animasyonlar (kota halkası, canlılık noktası, şerit
    /// parlaklığı) görünmez pencerede dönmeye devam ediyor ve AttributeGraph her
    /// karede yeniden değerlendiriliyordu. Bir kez panel gezen kullanıcıda bu,
    /// kalıcı ~%20 CPU demekti.
    var isRetired = false
    /// Açık panel içeriğini sarar mı (bkz. `WorkspaceModule.hugsContent`).
    var hugsContent: Bool
    /// Görünen katmanın sahnedeki dikdörtgeni (sol üst köşe orijinli). İçeriği
    /// saran panel pencereden kısadır; isabet testi pencere çerçevesine değil
    /// buna bakar. Görünüm okumaz, yalnız yazar — gözlemlenmez ki ölçüm yeniden
    /// çizim tetiklemesin.
    @ObservationIgnored var contentRect: CGRect?

    init(zone: Zone, stageSize: CGSize, peekContent: AnyView, expandedContent: AnyView, hugsContent: Bool = true) {
        self.zone = zone
        self.stageSize = stageSize
        self.peekContent = peekContent
        self.expandedContent = expandedContent
        self.hugsContent = hugsContent
    }
}

/// Panelin pencere içindeki görünümü.
///
/// Pencere çerçevesi panelin açık hâldeki nihai konumudur ve hiç oynamaz; kayma
/// `offset` ile yapılır, pencere sınırında (ekran kenarında) kırpılır. Peek → expanded
/// geçişinde çerçeve boyutu `Motion.panel` spring'iyle büyür. Reduce Motion açıkken
/// kayma yerine yalnız fade uygulanır (`Motion.adaptive`).
struct PanelStageView: View {
    static let stageSpace = "perch.panelStage"

    let model: PanelViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if model.isRetired {
            // Ağaç boş: görünmez pencerede animasyon dönmesin.
            Color.clear.frame(width: model.stageSize.width, height: model.stageSize.height)
        } else {
            stage
        }
    }

    private var stage: some View {
        ZStack(alignment: stageAlignment) {
            Color.clear
            sizedLayer
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named(Self.stageSpace))
                } action: { rect in
                    model.contentRect = rect
                }
                .offset(x: offset.width, y: offset.height)
                .opacity(model.phase == .hidden ? 0 : 1)
        }
        .frame(width: model.stageSize.width, height: model.stageSize.height)
        .coordinateSpace(.named(Self.stageSpace))
        .clipped()
        .animation(Motion.adaptive(Motion.panel, reduceMotion: reduceMotion), value: model.phase)
        .accessibilityHidden(model.phase == .hidden)
    }

    /// Cam yüzeyi modülün `PanelChrome`'u kurar; Shell ikinci bir yüzeyle sarmaz,
    /// yoksa çift gölge ve çift kenar çıkar. Kenar bilgisi ortamdan iner ki
    /// `PanelChrome` alt kenarda yığını aynalayabilsin.
    ///
    /// Yalnız görünen katman ağaçta durur. İkisi birden durup biri `opacity(0)`
    /// ile gizlendiğinde, panel açıkken peek şeridinin sonsuz animasyonları
    /// (ses dalgası 24 Hz, şerit parıltısı) görünmeden dönüp CPU yakıyordu.
    @ViewBuilder private var layer: some View {
        ZStack {
            if displayedPhase == .peek {
                model.peekContent
            } else {
                model.expandedContent
            }
        }
        .perchScreenEdge(model.zone.edge)
        // Arayüz metinleri Türkçe; tarih/süre biçimleri de sistem dilinden bağımsız
        // Türkçe olsun ("now" değil "şimdi"). Yerelleştirme gelince buradan kalkar.
        .environment(\.locale, Locale(identifier: "tr_TR"))
    }

    /// Açık panel içeriğini sarar: genişlik sabit, yükseklik en fazla sahne kadar.
    /// Sarmayan modüller (editör) ve peek şeridi tam boyut alır.
    @ViewBuilder private var sizedLayer: some View {
        if isExpanded, model.hugsContent {
            layer
                .frame(width: currentSize.width)
                .frame(maxHeight: currentSize.height, alignment: stageAlignment)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            layer
                .frame(width: currentSize.width, height: currentSize.height)
        }
    }

    private var isExpanded: Bool {
        model.phase == .expanded || model.phase == .pinned
    }

    /// Çizilen katmanın fazı: kapanırken son görünen katman kayarak çıkar.
    private var displayedPhase: PanelPhase {
        model.phase == .hidden ? model.lastShownPhase : model.phase
    }

    /// Peek şeridinin kutusu. Kalınlık `Metrics.peekThickness` ile verilir ama
    /// içine bir SF Symbol sığması için satır yüksekliğinin altına inilmez.
    private var peekSize: CGSize {
        let thickness = max(Metrics.peekThickness, Metrics.rowHeight)
        return model.zone.edge.isHorizontal
            ? CGSize(width: Metrics.peekLength, height: thickness)
            : CGSize(width: thickness, height: Metrics.peekLength)
    }

    private var currentSize: CGSize {
        isExpanded ? model.stageSize : peekSize
    }

    /// Kapalıyken panel kendi boyutu kadar kenarın dışına itilir.
    /// Reduce Motion açıkken kaymaz, yalnız söner.
    private var offset: CGSize {
        guard model.phase == .hidden, !reduceMotion else { return .zero }
        switch model.zone.edge {
        case .top: return CGSize(width: 0, height: -currentSize.height)
        case .bottom: return CGSize(width: 0, height: currentSize.height)
        case .leading: return CGSize(width: -currentSize.width, height: 0)
        case .trailing: return CGSize(width: currentSize.width, height: 0)
        }
    }

    private var stageAlignment: Alignment {
        switch model.zone.edge {
        case .top: .top
        case .bottom: .bottom
        case .leading: .leading
        case .trailing: .trailing
        }
    }
}

/// `PanelPhase` değişimlerini ekrana yansıtan katman.
///
/// Zone başına bir `PanelWindow` tutar, pencereyi modülün talep ettiği (ve ekrana
/// sığacak şekilde kırpılmış) çerçeveye oturtur ve fazı SwiftUI katmanına aktarır.
/// Durum makinesiyle konuşmaz — yalnız "şu zone şu fazda" der.
@MainActor
public final class PanelPresenter {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Kapanış animasyonu bitene kadar pencere ekranda tutulur (saniye).
    public var exitDuration: TimeInterval = 0.30

    private let topology: ScreenTopology
    private var panels: [Zone: PanelHost] = [:]

    public init(topology: ScreenTopology = .shared) {
        self.topology = topology
        // Presenter uygulama ömrü boyunca yaşar; gözlemci hiç sökülmez.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.followActiveSpace() }
        }
    }

    /// Space değişti (masaüstü kaydırma, tam ekran uygulamaya geçiş): açık
    /// paneller yeni Space'te de görünmeli. Görünmüyorsa onarılır.
    public func followActiveSpace() {
        for (zone, host) in panels where host.model.phase != .hidden {
            ensureOnActiveSpace(zone, host)
        }
    }

    /// Görünür panel aktif Space'te değilse önce `.canJoinAllSpaces` bağı
    /// tazelenir; yetmezse pencere sıfırdan kurulur. Yeni pencere her zaman
    /// aktif Space'te doğar ve bayrağı temiz alır.
    private func ensureOnActiveSpace(_ zone: Zone, _ host: PanelHost) {
        guard host.window.isVisible, !host.window.isOnActiveSpace else { return }
        host.window.present()
        guard !host.window.isOnActiveSpace else {
            PerchLog.shell.notice("Panel \(zone.id, privacy: .public) başka Space'e yapışmıştı — bağı tazelendi")
            return
        }
        PerchLog.shell.notice("Panel \(zone.id, privacy: .public) başka Space'e yapışmıştı — pencere yeniden kuruluyor")
        let old = host.window
        let window = PanelWindow(
            zone: zone,
            contentRect: old.frame,
            rootView: AnyView(PanelStageView(model: host.model))
        )
        window.setInteractive(host.model.phase.isOpen)
        host.window = window
        window.present()
        if old.isKeyWindow { window.makeKey() }
        old.orderOut(nil)
        old.close()
    }

    /// Bir zone'un fazını uygular.
    /// - Parameters:
    ///   - phase: Yeni faz.
    ///   - zone: Hedef zone.
    ///   - module: Zone'a atanmış modül; yoksa yer tutucu şerit gösterilir.
    ///   - screen: Panelin açılacağı ekran; `nil` ise imlecin bulunduğu ekran.
    public func apply(
        _ phase: PanelPhase,
        to zone: Zone,
        module: (any WorkspaceModule)?,
        on screen: ScreenLayout?,
        takesFocus: Bool = true
    ) {
        guard let layout = screen ?? topology.activeLayout else {
            PerchLog.shell.error("Panel açılacak ekran bulunamadı: \(zone.id, privacy: .public)")
            return
        }

        let host = panel(for: zone, module: module, on: layout)
        host.hideWork?.cancel()
        host.hideWork = nil
        // Kapanan panel yerinde kayarak çıkar; çerçevesi başka ekrana taşınmaz.
        if phase != .hidden {
            host.updateStage(
                frame: topology.panelFrame(for: zone, on: layout, size: module?.intrinsicSize ?? .compact),
                screenID: layout.id
            )
        }
        if phase != .hidden { host.model.isRetired = false }
        host.model.phase = phase
        host.window.setInteractive(phase.isOpen)

        if phase == .hidden {
            scheduleHide(host)
        } else {
            PerchLog.shell.debug("Panel \(zone.id, privacy: .public) \(String(describing: phase), privacy: .public): pencere \(String(describing: host.window.frame.size), privacy: .public), görünen \(String(describing: self.visibleFrame(of: host).size), privacy: .public)")
            host.window.present()
            ensureOnActiveSpace(zone, host)
            // Nonactivating panel key olmadan içindeki metin alanı yazı alamaz.
            // Uygulama aktive edilmez — yalnız bu panel klavye odağını alır.
            if phase.isOpen, takesFocus, !host.window.isKeyWindow {
                host.window.makeKey()
            }
        }
    }

    /// Açık panele klavye odağını verir (uygulamayı öne getirmeden).
    public func focus(_ zone: Zone) {
        guard let host = panels[zone], host.model.phase.isOpen, !host.window.isKeyWindow else { return }
        host.window.makeKey()
    }

    /// Bir pencerenin ait olduğu zone (Escape gibi klavye olayları için).
    public func zone(of window: NSWindow) -> Zone? {
        panels.first { $0.value.window === window }?.key
    }

    /// Noktanın üstünde bulunduğu görünür panelin zone'u. İmleç panelin üstündeyken
    /// zone'dan çıkmış sayılmaz — grace bu sayede tetiklenmez.
    /// - Parameter includingPeek: `true` ise peek şeridi de sayılır.
    public func zone(containing point: CGPoint, includingPeek: Bool = false) -> Zone? {
        for (zone, host) in panels {
            switch host.model.phase {
            case .hidden:
                continue
            case .peek:
                guard includingPeek else { continue }
            case .expanded, .pinned:
                break
            }
            if visibleFrame(of: host).contains(point) { return zone }
        }
        return nil
    }

    /// Açık panellerin saydam bölgesi tıklamayı yutmasın: imleç görünen içeriğin
    /// dışındaysa pencere fare olaylarını alttaki uygulamaya bırakır, içeriğe
    /// girince geri alır. İmleç her kıpırdadığında çağrılır; değişiklik yoksa
    /// pencereye dokunulmaz. Bir düğme basılıyken (sürükleme) dokunulmaz.
    public func updatePointerPassthrough(at point: CGPoint) {
        guard NSEvent.pressedMouseButtons == 0 else { return }
        for host in panels.values where host.model.phase.isOpen {
            host.window.setPointerOutsideContent(!visibleFrame(of: host).contains(point))
        }
    }

    /// Panelin ekranda görünen kısmı (ekran koordinatları). İçerik ölçülmediyse
    /// pencere çerçevesi.
    private func visibleFrame(of host: PanelHost) -> CGRect {
        let frame = host.window.frame
        guard let rect = host.model.contentRect, rect.width >= 1, rect.height >= 1 else { return frame }
        let onScreen = CGRect(
            x: frame.minX + rect.minX,
            y: frame.maxY - rect.maxY,
            width: rect.width,
            height: rect.height
        ).intersection(frame)
        return onScreen.isNull ? frame : onScreen
    }

    /// Zone'a atanan modül değişti; içerik yeniden kurulur.
    public func invalidate(zone: Zone, module: (any WorkspaceModule)?) {
        guard let host = panels[zone] else { return }
        host.model.peekContent = Self.peekView(for: module, zone: zone)
        host.model.expandedContent = Self.expandedView(for: module)
        host.model.hugsContent = module?.hugsContent ?? true
        if let layout = topology.layout(id: host.screenID) ?? topology.activeLayout {
            host.updateStage(
                frame: topology.panelFrame(for: zone, on: layout, size: module?.intrinsicSize ?? .compact),
                screenID: layout.id
            )
        }
    }

    /// Ekran yapılandırması değişti; açık paneller yeni geometriye taşınır.
    public func screensDidChange(moduleProvider: (Zone) -> (any WorkspaceModule)?) {
        for (zone, host) in panels {
            guard let layout = topology.layout(id: host.screenID) ?? topology.activeLayout else {
                host.window.dismiss()
                continue
            }
            let module = moduleProvider(zone)
            host.updateStage(
                frame: topology.panelFrame(for: zone, on: layout, size: module?.intrinsicSize ?? .compact),
                screenID: layout.id
            )
        }
    }

    /// Ekranda olmayan panellerin pencerelerini bırakır; bir sonraki açılışta
    /// yeniden kurulurlar. Uyanışta çağrılır: uyku boyunca pencere sunucusu
    /// pencereleri düşürmüş olabilir ama AppKit onları geçerli sanmaya devam eder.
    public func recycleHiddenWindows() {
        for (zone, host) in panels where host.model.phase == .hidden {
            host.hideWork?.cancel()
            host.window.dismiss()
            host.window.close()
            panels[zone] = nil
        }
    }

    /// Tüm panelleri kapatır ve pencereleri bırakır.
    public func teardown() {
        for host in panels.values {
            host.hideWork?.cancel()
            host.window.dismiss()
            host.window.close()
        }
        panels.removeAll()
    }

    // MARK: - Dahili

    private func panel(for zone: Zone, module: (any WorkspaceModule)?, on layout: ScreenLayout) -> PanelHost {
        if let existing = panels[zone] { return existing }

        let frame = topology.panelFrame(for: zone, on: layout, size: module?.intrinsicSize ?? .compact)
        let model = PanelViewModel(
            zone: zone,
            stageSize: frame.size,
            peekContent: Self.peekView(for: module, zone: zone),
            expandedContent: Self.expandedView(for: module),
            hugsContent: module?.hugsContent ?? true
        )
        let window = PanelWindow(
            zone: zone,
            contentRect: frame,
            rootView: AnyView(PanelStageView(model: model))
        )
        let host = PanelHost(window: window, model: model, screenID: layout.id)
        panels[zone] = host
        return host
    }

    private func scheduleHide(_ host: PanelHost) {
        let delay = exitDuration
        host.hideWork = Task { [weak host] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let host, host.model.phase == .hidden else { return }
            host.window.dismiss()
            host.model.isRetired = true
        }
    }

    private static func peekView(for module: (any WorkspaceModule)?, zone: Zone) -> AnyView {
        guard let module else {
            return AnyView(PeekStrip(edge: zone.edge, symbol: "circle.dashed"))
        }
        return module.peekView
    }

    private static func expandedView(for module: (any WorkspaceModule)?) -> AnyView {
        guard let module else { return AnyView(EmptyView()) }
        return module.expandedView
    }
}

/// Zone başına pencere + görünüm modeli eşleşmesi.
@MainActor
private final class PanelHost {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Space'e yapışan pencere yeniden kurulabildiği için değişken.
    var window: PanelWindow
    let model: PanelViewModel
    var screenID: CGDirectDisplayID
    var hideWork: Task<Void, Never>?

    init(window: PanelWindow, model: PanelViewModel, screenID: CGDirectDisplayID) {
        self.window = window
        self.model = model
        self.screenID = screenID
    }

    func updateStage(frame: CGRect, screenID: CGDirectDisplayID) {
        self.screenID = screenID
        window.updateStageFrame(frame)
        model.stageSize = frame.size
    }
}
