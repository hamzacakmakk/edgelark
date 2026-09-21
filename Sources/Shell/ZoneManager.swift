import AppKit
import Foundation
import Observation

/// Kenar Sistemi'nin sürücüsü.
///
/// Global fare konumunu izler, `ScreenTopology`'nin önceden hesapladığı
/// dikdörtgenlerle O(8) hit-test yapar, sonucu saf durum makinesine
/// (`ZoneHoverState`) besler ve dönen faz değişimlerini `PanelPresenter`'a uygular.
///
/// Performans sözleşmesi: `mouseMoved` başına yapılan iş bir dikdörtgen taramasıdır.
/// İmleç hiçbir zone'a yakın değilken ve ekranda açık panel yokken yalnız hız örneği
/// kaydedilir, başka hiçbir iş yapılmaz.
///
/// Erişilebilirlik izni yoksa `ZoneManager` pasif kalır; çökmez, uyarı yazar ve izin
/// verildiği anda kendiliğinden devreye girer.
@MainActor
@Observable
public final class ZoneManager {
    /// İzleme açık mı? İzin yoksa `false` kalır.
    public private(set) var isActive = false

    /// Zone başına güncel faz — ayarlar ekranı ve testler için okunur.
    public private(set) var phases: [Zone: PanelPhase] = [:]

    /// Hover eşikleri. Çalışma sırasında değiştirilebilir.
    public var tuning: ZoneHoverTuning {
        get { state.tuning }
        set { state.tuning = newValue }
    }

    /// Modül isteğiyle (agent bitti vb.) açılan panelin, imleç gelmezse ekranda
    /// kalma süresi. Pinlenmez; kullanıcı ilgilenmezse kendiliğinden kapanır.
    public var revealHoldDuration: TimeInterval = 8

    private let topology: ScreenTopology
    private let presenter: PanelPresenter
    private let registry: ModuleRegistry
    private let clock: @MainActor () -> TimeInterval

    private var state: ZoneHoverState
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var tickTimer: Timer?
    /// macOS, imleç menü çubuğu veya notch üzerindeyken `mouseMoved` iletmez; son
    /// olay menü çubuğunun hemen altında kalır ve zone'a giriş hiç duyulmaz. İmleç
    /// bir kenara yaklaşınca konum kısa aralıkla doğrudan okunur.
    private var proximityTimer: Timer?
    private let edgeProximity: CGFloat = 48
    private var cancelPermissionWatch: (() -> Void)?
    private var lastScreen: ScreenLayout?

    /// - Parameters:
    ///   - topology: Ekran geometrisi kaynağı.
    ///   - presenter: Faz değişimlerini ekrana yansıtan katman.
    ///   - registry: Zone → modül eşleşmesi.
    ///   - tuning: Hover eşikleri.
    ///   - clock: Monotonik saat; testlerde değiştirilebilir.
    public init(
        topology: ScreenTopology = .shared,
        presenter: PanelPresenter,
        registry: ModuleRegistry,
        tuning: ZoneHoverTuning = .default,
        clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.topology = topology
        self.presenter = presenter
        self.registry = registry
        self.clock = clock
        self.state = ZoneHoverState(tuning: tuning)

        topology.onChange = { [weak self] in
            self?.screensDidChange()
        }
        registry.onAssignmentChange = { [weak self] zone in
            self?.assignmentDidChange(zone)
        }
        installModuleRequestObservers()
    }

    private var moduleObservers: [any NSObjectProtocol] = []

    deinit {
        MainActor.assumeIsolated {
            removeMonitors()
            tickTimer?.invalidate()
            cancelPermissionWatch?()
            moduleObservers.forEach(NotificationCenter.default.removeObserver)
        }
    }

    // MARK: - Yaşam döngüsü

    /// İzlemeyi başlatır. Erişilebilirlik izni yoksa pasif kalır ve izin verilene
    /// kadar yoklar — kullanıcı izni verince yeniden başlatmak gerekmez.
    /// - Parameter promptForPermission: `true` ise sistem izin diyaloğu gösterilir.
    public func start(promptForPermission: Bool = false) {
        guard !isActive else { return }

        guard AccessibilityPermission.check(prompt: promptForPermission) else {
            PerchLog.shell.warning(
                """
                Erişilebilirlik izni yok — kenar panelleri pasif. \
                Sistem Ayarları › Gizlilik ve Güvenlik › Erişilebilirlik'ten Perch'e izin verin.
                """
            )
            cancelPermissionWatch?()
            cancelPermissionWatch = AccessibilityPermission.waitForTrust { [weak self] in
                self?.start()
            }
            return
        }

        cancelPermissionWatch?()
        cancelPermissionWatch = nil
        installMonitors()
        isActive = true
        PerchLog.shell.info("Kenar izleme başladı: \(Zone.all.count, privacy: .public) zone")
    }

    /// İzlemeyi durdurur ve açık panelleri kapatır.
    public func stop() {
        removeMonitors()
        tickTimer?.invalidate()
        tickTimer = nil
        cancelPermissionWatch?()
        cancelPermissionWatch = nil
        apply(state.reset())
        isActive = false
        PerchLog.shell.info("Kenar izleme durdu")
    }

    /// Bir zone'u imleçsiz açar (kısayol veya komut paleti).
    public func open(_ zone: Zone) {
        apply(state.open(zone, at: clock()))
    }

    /// Bir zone'u pinlemeden gösterir; imleç gelmezse `revealHoldDuration` sonra kapanır.
    public func reveal(_ zone: Zone) {
        apply(state.reveal(zone, at: clock(), holdFor: revealHoldDuration))
    }

    /// Tek bir zone'u kapatır (modülün kapatma isteği).
    public func dismiss(_ zone: Zone) {
        apply(state.dismiss(zone, at: clock()))
    }

    /// Pinli olmayan tüm panelleri kapatır (panel dışına tıklama, Escape).
    public func dismissUnpinned() {
        apply(state.dismissUnpinned(at: clock()))
    }

    /// Tüm panelleri kapatır (Escape, ekran kilidi vb.).
    public func dismissAll() {
        apply(state.reset())
    }

    // MARK: - Modül istekleri

    /// Modüllerden gelen kapat/aç bildirimlerini dinler. Modüller Shell'i tanımaz;
    /// yalnız `ModuleID` gönderir, zone eşlemesini registry yapar.
    private func installModuleRequestObservers() {
        let center = NotificationCenter.default
        // `Notification` Sendable değil; kimlik closure sınırını geçmeden çıkarılır.
        moduleObservers.append(center.addObserver(
            forName: .perchModuleRequestsDismiss, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[PerchModuleNotification.moduleIDKey] as? String
            MainActor.assumeIsolated {
                guard let self, let zone = self.zone(forModuleRawID: raw) else { return }
                self.dismiss(zone)
            }
        })
        moduleObservers.append(center.addObserver(
            forName: .perchModuleRequestsExpand, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[PerchModuleNotification.moduleIDKey] as? String
            MainActor.assumeIsolated {
                guard let self, let zone = self.zone(forModuleRawID: raw) else { return }
                self.reveal(zone)
            }
        })
    }

    private func zone(forModuleRawID raw: String?) -> Zone? {
        guard let raw else { return nil }
        return registry.zone(for: ModuleID(raw))
    }

    /// Bir zone'un güncel fazı.
    public func phase(for zone: Zone) -> PanelPhase {
        state.phase(for: zone)
    }

    // MARK: - Olay izleme

    private func installMonitors() {
        globalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved, .leftMouseDown]
        ) { event in
            MainActor.assumeIsolated { [weak self] in
                self?.handle(event)
            }
        }

        // Panel açıkken olaylar bize gelir ve global monitöre düşmez; imlecin panel
        // üstünde olduğunu bu monitörden öğreniriz.
        localMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.mouseMoved, .mouseEntered, .leftMouseDown, .keyDown]
        ) { event in
            // `NSEvent` Sendable değil; izolasyon sınırından yalnız Bool geçer.
            let swallow: Bool = MainActor.assumeIsolated { [weak self] in
                guard let self else { return false }
                if event.type == .keyDown {
                    return self.handleKeyDown(event)
                }
                self.handle(event)
                return false
            }
            return swallow ? nil : event
        }
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        proximityTimer?.invalidate()
        proximityTimer = nil
    }

    // MARK: - Kenar yakınlığı yoklaması

    private func updateProximityPolling(for point: CGPoint) {
        let near = isNearEdge(point)
        if near, proximityTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
                MainActor.assumeIsolated { [weak self] in self?.handleMove() }
            }
            RunLoop.main.add(timer, forMode: .common)
            proximityTimer = timer
        } else if !near, let timer = proximityTimer, state.isQuiescent {
            timer.invalidate()
            proximityTimer = nil
        }
    }

    private func isNearEdge(_ point: CGPoint) -> Bool {
        guard let frame = topology.layout(containing: point)?.frame else { return false }
        return point.y >= frame.maxY - edgeProximity
            || point.y <= frame.minY + edgeProximity
            || point.x <= frame.minX + edgeProximity
            || point.x >= frame.maxX - edgeProximity
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            handleClick(inOwnWindow: event.window != nil)
        default:
            handleMove()
        }
    }

    /// Escape: odaklı panel kapanır (pinli olsa da — kullanıcı açıkça istedi);
    /// odaklı panel yoksa pinli olmayanlar kapanır. Yalnız kendi pencerelerimize
    /// gelen tuşlar buraya düşer; başka uygulamanın Escape'ine karışılmaz.
    /// - Returns: `true` ise olay yutulur.
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53 else { return false }
        if let window = event.window, let zone = presenter.zone(of: window) {
            dismiss(zone)
            return true
        }
        guard !state.isQuiescent else { return false }
        dismissUnpinned()
        return true
    }

    /// Fare hareketinin sıcak yolu. Ağır iş yok: en fazla bir ekran araması,
    /// bir iç bölge testi ve 8 dikdörtgen karşılaştırması.
    private func handleMove() {
        let point = NSEvent.mouseLocation
        let now = clock()
        updateProximityPolling(for: point)

        var zone: Zone?
        if let hit = topology.hitTest(point) {
            zone = hit.zone
            lastScreen = hit.screen
        } else {
            // Açık bir panelin üstündeyken zone'dan çıkmış sayılmayız.
            zone = presenter.zone(containing: point)
        }

        // Erken çıkış: imleç hiçbir zone'a değmiyor ve ekranda iş yok.
        if zone == nil, state.isQuiescent {
            state.observePointer(at: point, time: now)
            return
        }

        apply(state.pointerMoved(to: point, zone: zone, at: now))
    }

    /// Tıklama kuralları (popover dili):
    /// - kenar şeridi → pinle / çöz
    /// - panel gövdesi → hiçbir şey (modülün kendi düğmesidir)
    /// - başka yer → pinli olmayan paneller kapanır
    private func handleClick(inOwnWindow: Bool) {
        let point = NSEvent.mouseLocation
        let now = clock()

        if let hit = topology.hitTest(point) {
            lastScreen = hit.screen
            apply(state.clicked(in: hit.zone, at: now, allowsUnpin: true))
            return
        }

        if inOwnWindow || presenter.zone(containing: point, includingPeek: true) != nil {
            return
        }

        guard !state.isQuiescent else { return }
        dismissUnpinned()
    }

    // MARK: - Uygulama

    private func apply(_ outcome: ZoneHoverOutcome) {
        for change in outcome.changes {
            let module = registry.module(for: change.zone)
            let wasOpen = phases[change.zone, default: .hidden].isOpen
            let willBeOpen = change.phase.isOpen

            // Yaşam döngüsü kancaları: modül açılmadan önce hazırlanır (odak, disk),
            // kapanmadan önce bekleyen işini bitirir (kaydet).
            if !wasOpen && willBeOpen {
                module?.panelWillAppear(on: change.zone.edge)
            } else if wasOpen && !willBeOpen {
                module?.panelWillDisappear()
            }

            presenter.apply(change.phase, to: change.zone, module: module, on: currentScreen)
        }
        if !outcome.changes.isEmpty {
            phases = state.phases
        }
        schedule(outcome.nextDeadline)
    }

    /// Panellerin açılacağı ekran: imlecin en son değdiği ekranın güncel hâli.
    private var currentScreen: ScreenLayout? {
        lastScreen.flatMap { topology.layout(id: $0.id) } ?? topology.activeLayout
    }

    private func schedule(_ deadline: TimeInterval?) {
        tickTimer?.invalidate()
        tickTimer = nil
        guard let deadline else { return }
        let delay = max(0, deadline - clock())
        let timer = Timer(timeInterval: delay, repeats: false) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                self.apply(self.state.advance(to: self.clock()))
            }
        }
        // `.common` modu: menü veya kaydırma sürerken de tik atmalı.
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    /// Zone'a atanan modül değişti; panel içeriği tazelenir.
    private func assignmentDidChange(_ zone: Zone) {
        presenter.invalidate(zone: zone, module: registry.module(for: zone))
    }

    private func screensDidChange() {
        PerchLog.shell.info("Ekran yapılandırması değişti, zone'lar yeniden kuruldu")
        apply(state.reset())
        presenter.screensDidChange { [weak self] zone in
            self?.registry.module(for: zone)
        }
        lastScreen = topology.activeLayout
    }
}
