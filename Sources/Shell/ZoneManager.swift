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
    /// Yoklamanın son okuduğu konum; imleç kıpırdamadıysa tur boş geçer.
    private var lastPolledPoint: CGPoint?
    /// Yan ve alt kenarlarda yoklamayı açan yakınlık (pt).
    private let edgeProximity: CGFloat = 48
    /// Üst kenarda menü çubuğunun ALTINDA kalan ek pay (pt). Menü çubuğuna
    /// girildiği an olay kesildiği için yoklama ondan önce açılmalı: hızlı bir
    /// fırlatmada iki olay arası 30–50 pt; notch'lu ekranda 37 pt'lik menü çubuğu
    /// + 48 pt'lik eski bant son olayı kaçırabiliyordu.
    private let topEdgeLeadIn: CGFloat = 72
    /// Kenar izleme açık olduğu sürece App Nap'i kapatan etkinlik.
    ///
    /// Edgelark penceresiz bir accessory uygulama; macOS onu boşta kaldığı anda
    /// App Nap'e alıyor ve zamanlayıcıları saniyelerce, uzun kilitten sonra
    /// dakikalarca erteleyebiliyor. Önce yalnız imleç kenardayken tutuluyordu;
    /// ama uyanıştan sonra fare monitörü de ölmüşse uygulamayı uyandıracak tek
    /// şey nabız zamanlayıcısıydı ve o da uyuyordu: kenarlar ancak başka bir şey
    /// (bağlam değişimi, kota yoklaması) uygulamayı dürtünce dirilebiliyordu.
    /// Bu etkinlik CPU harcamaz; yalnız zamanlayıcıların zamanında atmasını sağlar.
    private var engagementActivity: (any NSObjectProtocol)?
    private var cancelPermissionWatch: (() -> Void)?
    private var lastScreen: ScreenLayout?

    // MARK: Monitör nabzı
    //
    // Uykudan dönüşte (dizüstü kapağını kapat-aç dâhil) global fare monitörleri
    // sessizce ölebiliyor: uygulama ayakta kalır ama olay bir daha gelmez ve
    // hiçbir panel açılmaz. Nabız, imlecin gerçek konumunu doğrudan okuyup
    // monitörden olay gelip gelmediğiyle karşılaştırır; imleç kıpırdadığı hâlde
    // monitör susuyorsa monitörler yeniden kurulur.
    private let activity: SystemActivityObserver
    private var activityToken: SystemActivityObserver.Token?
    private var heartbeatTimer: Timer?
    /// Monitörden en son olay geldiği an.
    private var lastEventAt: TimeInterval = 0
    /// Olay monitörlerinin en son kurulduğu an (teşhis).
    private var monitorsInstalledAt: TimeInterval = 0
    /// Nabzın bir önceki imleç okuması.
    private var lastHeartbeatPoint: CGPoint?
    /// Nabız aralığı (s). Tek iş bir imleç konumu okumak; sık atması bedava.
    /// Monitör ölüyken kenara varan imleç en geç bu kadar sonra fark edilir.
    private let heartbeatInterval: TimeInterval = 0.5
    /// İmleç kıpırdadığı hâlde monitör bu kadar süre susarsa ölmüş sayılır (s).
    /// Yanlış alarm ucuz (iki `NSEvent` çağrısı); geç kalmak pahalı.
    private let monitorSilenceTolerance: TimeInterval = 2
    /// Uyanışın hemen ardından aynı eşik (s); orada ölü monitör beklenen durum.
    private let wakeSilenceTolerance: TimeInterval = 1
    /// Uyanıştan sonra kaç saniye boyunca sıkı davranılır.
    private let wakeSettleWindow: TimeInterval = 10
    /// Sıkı davranışın bittiği an.
    private var settlingUntil: TimeInterval = -.greatestFiniteMagnitude
    /// Uyanışta ikinci kurulumu yapan görev.
    private var wakeRetryTask: Task<Void, Never>?

    /// - Parameters:
    ///   - topology: Ekran geometrisi kaynağı.
    ///   - presenter: Faz değişimlerini ekrana yansıtan katman.
    ///   - registry: Zone → modül eşleşmesi.
    ///   - tuning: Hover eşikleri.
    ///   - activity: Uyku/uyanma kaynağı.
    ///   - clock: Monotonik saat; testlerde değiştirilebilir.
    public init(
        topology: ScreenTopology = .shared,
        presenter: PanelPresenter,
        registry: ModuleRegistry,
        tuning: ZoneHoverTuning = .default,
        activity: SystemActivityObserver = .shared,
        clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.topology = topology
        self.presenter = presenter
        self.registry = registry
        self.activity = activity
        self.clock = clock
        self.state = ZoneHoverState(tuning: tuning)

        topology.onChange = { [weak self] in
            self?.screensDidChange()
        }
        registry.onAssignmentChange = { [weak self] zone in
            self?.assignmentDidChange(zone)
        }
        installModuleRequestObservers()
        activityToken = activity.addObserver(
            onWake: { [weak self] in self?.systemDidWake() },
            onSleep: { [weak self] in self?.systemWillSleep() }
        )
    }

    private var moduleObservers: [any NSObjectProtocol] = []

    deinit {
        MainActor.assumeIsolated {
            removeMonitors()
            if let engagementActivity { ProcessInfo.processInfo.endActivity(engagementActivity) }
            tickTimer?.invalidate()
            cancelPermissionWatch?()
            wakeRetryTask?.cancel()
            if let activityToken { activity.remove(activityToken) }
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
            EdgelarkLog.shell.warning(
                """
                No Accessibility access — edge panels are inactive. \
                Allow Edgelark in System Settings › Privacy & Security › Accessibility.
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
        updateEngagementActivity()
        EdgelarkLog.shell.info("Edge tracking started: \(Zone.all.count, privacy: .public) zones")
    }

    /// İzlemeyi durdurur ve açık panelleri kapatır.
    public func stop() {
        removeMonitors()
        wakeRetryTask?.cancel()
        wakeRetryTask = nil
        tickTimer?.invalidate()
        tickTimer = nil
        cancelPermissionWatch?()
        cancelPermissionWatch = nil
        apply(state.reset())
        isActive = false
        updateEngagementActivity()
        EdgelarkLog.shell.info("Edge tracking stopped")
    }

    /// Kenar izlemeyi sıfırdan kurar: monitörler yeniden takılır, ekran geometrisi
    /// yeniden hesaplanır, açık paneller kapanır.
    ///
    /// Uyanışta kendiliğinden çağrılır; menü çubuğundaki "Kenar Panellerini Yenile"
    /// de buraya iner. İzleme hiç başlamamışsa (izin yoktu) yeniden başlatmayı dener.
    /// - Parameter closingPanels: `false` ise açık paneller yerinde kalır. Uyanış
    ///   böyle çağırır: uykuya girerken her şey zaten kapatıldı; uyanıştan sonra
    ///   (kilit açılışı ayrı bir uyanış sayılır, 2 sn'lik ikinci kurulum da var)
    ///   kapatmak, kullanıcının o arada açtığı paneli elinden alıyordu.
    public func restart(closingPanels: Bool = true) {
        guard isActive else {
            start()
            return
        }
        removeMonitors()
        let before = topology.layouts
        topology.rebuild()
        if closingPanels || topology.layouts != before {
            apply(state.reset())
            lastScreen = topology.activeLayout
        }
        installMonitors()
        EdgelarkLog.shell.info("Edge tracking reinstalled")
    }

    /// Uyanış: monitörler ölmüş olabilir, ekran yapılandırması değişmiş olabilir.
    /// İkisi de en baştan kurulur.
    ///
    /// Bir kez kurmak yetmiyor: uyanış bildirimi pencere sunucusu hazır olmadan
    /// gelebiliyor ve o anda kurulan monitör doğmadan ölüyor. Eskiden bunu ancak
    /// nabız fark ediyordu ve beş saniyelik eşik yüzünden kapağı açtıktan sonraki
    /// ilk birkaç saniye hiçbir panel gelmiyordu. Artık kısa bir gecikmeyle bir
    /// daha kuruluyor ve o pencerede nabız sıkı davranıyor.
    private func systemDidWake() {
        settlingUntil = clock() + wakeSettleWindow
        // Uyku boyunca pencere sunucusu panel pencerelerini düşürmüş olabilir;
        // AppKit onları hâlâ geçerli sanıyor. Gizli olanlar bırakılır, ilk
        // açılışta tertemiz yeniden kurulur.
        presenter.recycleHiddenWindows()
        restart(closingPanels: false)
        wake = WakeReport(at: clock())
        wakeRetryTask?.cancel()
        wakeRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.restart(closingPanels: false)
            try? await Task.sleep(for: .seconds(28))
            guard !Task.isCancelled else { return }
            self.reportWake()
        }
    }

    // MARK: Uyanış raporu
    //
    // "Ekranı kapatıp açınca çalışmıyor" kısa testlerde üretilemiyor; uzun kilit
    // ve parola gerektiriyor. Her uyanıştan 30 sn sonra kalıcı (notice) bir satır
    // yazılır: o sürede kaç fare olayı geldi, monitör kaç kez yeniden kuruldu,
    // nabız kenar yoklamasını kaç kez açtı, kaç panel açıldı.
    // `log show --predicate 'subsystem == "com.hamzacakmak.edgelark"' --last 1d`
    private struct WakeReport {
        let at: TimeInterval
        var events = 0
        var firstEventMs: Int?
        var reinstalls = 0
        var heartbeatPolls = 0
        var opens = 0
    }
    private var wake: WakeReport?

    private func reportWake() {
        guard let wake else { return }
        let first = wake.firstEventMs.map { String(localized: "\($0) ms") } ?? "never came"
        let nap = engagementActivity == nil ? "ON" : "off"
        EdgelarkLog.shell.notice("Wake report (30 s): \(wake.events, privacy: .public) mouse events, first event \(first, privacy: .public), \(wake.reinstalls, privacy: .public) monitor reinstalls, \(wake.heartbeatPolls, privacy: .public) heartbeat polls, strip/panel shown \(wake.opens, privacy: .public) times, App Nap \(nap, privacy: .public)")
        self.wake = nil
    }

    /// Nabzın "monitör öldü" demesi için gereken sessizlik. Uyanışın hemen
    /// ardından kısa, sonrasında normal.
    private var silenceTolerance: TimeInterval {
        clock() < settlingUntil ? wakeSilenceTolerance : monitorSilenceTolerance
    }

    /// Uykuya/kilide giderken ekranda panel bırakma; dönüşte hayalet panel olmasın.
    private func systemWillSleep() {
        guard isActive else { return }
        stopProximityPolling()
        apply(state.reset())
    }

    /// Bir zone'u imleçsiz açar (kısayol veya komut paleti).
    public func open(_ zone: Zone) {
        followPointerScreen()
        apply(state.open(zone, at: clock()))
    }

    /// Zone'u pinli açar ama panel klavye odağını almaz. Modül kendiliğinden
    /// bir şey gösterirken (izin isteği) kullanıcının yazdığı yerden tuş çalınmaz.
    public func openQuietly(_ zone: Zone) {
        followPointerScreen()
        apply(state.open(zone, at: clock()), takesFocus: false)
    }

    /// Odak almadan açılmış paneller (hover, modül isteği). İmleç panelin üstüne
    /// gelince (kullanıcı ilgileniyor) odak verilir; kısayollar (⌘↩) ve metin
    /// alanları o andan itibaren çalışır. Hover'la açılan panel önceden hemen key
    /// oluyordu: menü çubuğunun köşesinde bir an duran imleç, kullanıcının
    /// editörüne yazdığı tuşları panele çekiyordu.
    private var awaitingFocus: Set<Zone> = []

    /// Zone açıksa kapatır, kapalıysa açar.
    ///
    /// Kısayolun beklenen davranışı budur: aynı tuşa ikinci kez basmak paneli
    /// kaldırır. Komut paleti bunu kullanmaz — listeden bir şey seçmek onu
    /// kapatmak anlamına gelmez, palet hep `open` çağırır.
    public func toggle(_ zone: Zone) {
        if phase(for: zone).isOpen {
            dismiss(zone)
        } else {
            open(zone)
        }
    }

    /// Bir zone'u pinlemeden gösterir; imleç gelmezse `revealHoldDuration` sonra kapanır.
    public func reveal(_ zone: Zone) {
        followPointerScreen()
        apply(state.reveal(zone, at: clock(), holdFor: revealHoldDuration), takesFocus: false)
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
            forName: .edgelarkModuleRequestsDismiss, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
            MainActor.assumeIsolated {
                guard let self, let zone = self.zone(forModuleRawID: raw) else { return }
                self.dismiss(zone)
            }
        })
        moduleObservers.append(center.addObserver(
            forName: .edgelarkModuleRequestsOpen, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
            MainActor.assumeIsolated {
                guard let self, let zone = self.zone(forModuleRawID: raw) else { return }
                self.openQuietly(zone)
            }
        })
        moduleObservers.append(center.addObserver(
            forName: .edgelarkModuleRequestsExpand, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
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
        lastHeartbeatPoint = NSEvent.mouseLocation
        startHeartbeat()
        installEventMonitors()
        // Kurulum anında imleç zaten kenardaysa (uyanış, menüden yenileme) ilk
        // olayı beklemeden yoklama başlasın.
        updateProximityPolling(for: NSEvent.mouseLocation)
    }

    private func installEventMonitors() {
        lastEventAt = clock()
        monitorsInstalledAt = lastEventAt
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

    private func removeEventMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }

    private func removeMonitors() {
        removeEventMonitors()
        stopProximityPolling()
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        lastHeartbeatPoint = nil
    }

    // MARK: - Monitör nabzı

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        let timer = Timer(timeInterval: heartbeatInterval, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.heartbeat() }
        }
        // Nabız küçük gecikmeye dayanıklı; sistemin uyanışları birleştirmesine izin ver.
        timer.tolerance = heartbeatInterval / 5
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    /// Kenar izlemenin kendi kendini onaran bekçisi. Saniyede bir imleci okur ve:
    /// - ekran geometrisi bayatsa (uyanışta ekran geç geldi, bildirim kaçtı)
    ///   zone'ları yeniden kurar;
    /// - imleç kenara vardığı hâlde yoklama kapalıysa açar — monitör ölü ya da
    ///   son olay kenardan uzakta kalmış olsa da panel açılır;
    /// - imleç oynadığı hâlde monitör susuyorsa monitörleri yeniden kurar.
    ///
    /// İmleç hiç kıpırdamadıysa monitörün sağ olup olmadığı hakkında bilgi yoktur;
    /// o tur atlanır. Yanlış pozitif pahalı değil: yeniden kurmak iki `NSEvent`
    /// çağrısıdır ve kullanıcıya hiçbir şey göstermez; yoklamaya dokunmaz.
    private func heartbeat() {
        guard isActive else { return }
        let point = NSEvent.mouseLocation
        let previous = lastHeartbeatPoint
        lastHeartbeatPoint = point

        if topologyIsStale() {
            EdgelarkLog.shell.notice("Screen geometry is stale — rebuilding zones")
            topology.rebuild()
            screensDidChange()
        }

        guard let previous, point != previous else { return }
        // Kilit ekranında olay zaten gelmez; orada ne yoklama açılsın ne de
        // monitörler boşuna sökülüp takılsın. Kilit açılınca uyanış akışı kurar.
        guard !Self.isScreenLocked else { return }
        if proximityTimer == nil, isNearEdge(point) { wake?.heartbeatPolls += 1 }
        updateProximityPolling(for: point)

        // Sürüklerken monitörün dinlediği olaylar (`mouseMoved`) gelmez; sessizlik ölüm değil.
        guard NSEvent.pressedMouseButtons == 0 else { return }
        guard clock() - lastEventAt > silenceTolerance, !isEventBlindSpot(point) else { return }
        EdgelarkLog.shell.notice("Mouse monitor went silent — reinstalling edge tracking")
        wake?.reinstalls += 1
        removeEventMonitors()
        installEventMonitors()
    }

    /// Oturum kilit ekranında mı? Pencere sunucusuna tek bir sorgu; yalnız nabız
    /// imleç kıpırdadığında okur.
    private static var isScreenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    /// Hesaplı yerleşim gerçek ekranlarla uyuşmuyor mu? Ekran çerçeveleri
    /// değiştiyse (uyanışta ekran geç geldi, bildirim kaçtı) bayattır — o zaman
    /// imleç bilinen hiçbir ekranda görünmez ve hiçbir zone tetiklenmez.
    /// Saniyede bir çalışır; birkaç dikdörtgen karşılaştırması.
    private func topologyIsStale() -> Bool {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return false }
        return screens.map(\.frame) != topology.layouts.map(\.frame)
    }

    /// Monitörün sağken de olay iletmediği yerler: menü çubuğu / notch ve
    /// Edgelark'ın kendi pencereleri (panel, Ayarlar). Buradaki sessizlik ölüm değil.
    private func isEventBlindSpot(_ point: CGPoint) -> Bool {
        if let layout = topology.layout(containing: point),
           point.y >= layout.frame.maxY - layout.topInset {
            return true
        }
        return NSApp.windows.contains { $0.isVisible && $0.frame.contains(point) }
    }

    // MARK: - Kenar yakınlığı yoklaması

    private func updateProximityPolling(for point: CGPoint) {
        let near = isNearEdge(point)
        if near, proximityTimer == nil {
            // İlk tur konumu her hâlükârda işlesin: yoklamayı nabız açtıysa imleç
            // kenarda duruyor olabilir ve bir daha kıpırdamayabilir.
            lastPolledPoint = nil
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
                MainActor.assumeIsolated { [weak self] in self?.pollPointer() }
            }
            RunLoop.main.add(timer, forMode: .common)
            proximityTimer = timer
            updateEngagementActivity()
        } else if !near, proximityTimer != nil, state.currentZone == nil {
            // `isQuiescent` yerine "imleç hiçbir zone'da değil": pinli bir panel
            // varken durum hiç sakinleşmiyordu ve yoklama 30 Hz'de sonsuza dek
            // dönüyordu. İmleç kenardan uzaklaştıysa zaten normal `mouseMoved`
            // geliyor demektir; yoklamaya gerek yok.
            stopProximityPolling()
        }
    }

    private func stopProximityPolling() {
        proximityTimer?.invalidate()
        proximityTimer = nil
        lastPolledPoint = nil
        updateEngagementActivity()
    }

    /// Yoklama turu. İmleç kıpırdamadıysa iş yok: fare olayı da yalnız hareket
    /// olunca gelir, hareketsizliği durum makinesinin zamanlayıcısı karşılar.
    private func pollPointer() {
        let point = NSEvent.mouseLocation
        guard point != lastPolledPoint else { return }
        lastPolledPoint = point
        handleMove(at: point)
    }

    private func isNearEdge(_ point: CGPoint) -> Bool {
        // Ekran çözümlenemezse imlecin ekranına düş: yoklama, kenara dayanmış
        // imlecin altından kayıp gitmesin (menü çubuğunda tek gözümüz bu).
        guard let layout = topology.layout(containing: point) ?? topology.activeLayout else {
            return false
        }
        let frame = layout.frame
        return point.y >= frame.maxY - (layout.topInset + topEdgeLeadIn)
            || point.y <= frame.minY + edgeProximity
            || point.x <= frame.minX + edgeProximity
            || point.x >= frame.maxX - edgeProximity
    }

    /// İzleme açıkken App Nap'i kapalı tutar (bkz. `engagementActivity`).
    private func updateEngagementActivity() {
        let engaged = isActive
        if engaged, engagementActivity == nil {
            engagementActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Edge panel interaction"
            )
        } else if !engaged, let activity = engagementActivity {
            ProcessInfo.processInfo.endActivity(activity)
            engagementActivity = nil
        }
    }

    private func handle(_ event: NSEvent) {
        if lastEventAt <= monitorsInstalledAt {
            let ms = Int((clock() - monitorsInstalledAt) * 1000)
            EdgelarkLog.shell.debug("First mouse event after install: \(ms, privacy: .public) ms")
        }
        if let at = wake?.at {
            wake?.events += 1
            if wake?.firstEventMs == nil { wake?.firstEventMs = Int((clock() - at) * 1000) }
        }
        lastEventAt = clock()
        switch event.type {
        case .leftMouseDown:
            handleClick(inOwnWindow: event.window != nil)
        default:
            handleMove(at: NSEvent.mouseLocation)
        }
    }

    /// Escape: odaklı panel kapanır (pinli olsa da — kullanıcı açıkça istedi);
    /// odaklı panel yoksa pinli olmayanlar kapanır. Yalnız kendi pencerelerimize
    /// gelen tuşlar buraya düşer; başka uygulamanın Escape'ine karışılmaz.
    /// - Returns: `true` ise olay yutulur.
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53 else { return false }
        if let window = event.window {
            // Panel değilse (komut paleti, Ayarlar) Escape o pencerenindir; yutulursa
            // palet bir panel açıkken kapanamıyordu.
            guard let zone = presenter.zone(of: window) else { return false }
            dismiss(zone)
            return true
        }
        guard !state.isQuiescent else { return false }
        dismissUnpinned()
        return true
    }

    /// Fare hareketinin sıcak yolu. Ağır iş yok: en fazla bir ekran araması,
    /// bir iç bölge testi ve 8 dikdörtgen karşılaştırması.
    private func handleMove(at point: CGPoint) {
        let now = clock()
        updateProximityPolling(for: point)

        var zone: Zone?
        if let over = presenter.zone(containing: point), phase(for: over).isOpen,
           topology.hitTest(point)?.zone != over {
            // Açık panelin üstündeki imleç o paneldedir; panelin altında kalan
            // başka bir zone'un tetik şeridi (köşe paneli kenar ortasına uzanır)
            // ikinci bir paneli açmasın.
            zone = over
            if let awaiting = awaitingFocus.remove(over) { presenter.focus(awaiting) }
        } else if let hit = topology.hitTest(point) {
            zone = hit.zone
            lastScreen = hit.screen
        } else {
            // Açık bir panelin (ya da peek şeridinin) üstündeyken zone'dan çıkmış
            // sayılmayız. Şerit sayılmazken, peek görününce ona doğru 6 pt'den
            // fazla kayan imleç zone'dan düşüyor ve panel hiç açılmıyordu.
            zone = presenter.zone(containing: point, includingPeek: true)
            if let zone, awaitingFocus.remove(zone) != nil {
                presenter.focus(zone)
            }
        }

        // Erken çıkış: imleç hiçbir zone'a değmiyor ve ekranda iş yok.
        if zone == nil, state.isQuiescent {
            state.observePointer(at: point, time: now)
            return
        }

        presenter.updatePointerPassthrough(at: point)
        if zone != state.currentZone {
            EdgelarkLog.shell.debug("Zone: \(zone?.id ?? "none", privacy: .public) (\(Int(point.x), privacy: .public),\(Int(point.y), privacy: .public))")
        }
        apply(state.pointerMoved(to: point, zone: zone, at: now), takesFocus: false)
    }

    /// Tıklama kuralları (popover dili):
    /// - kenar şeridi → pinle / çöz
    /// - panel gövdesi → hiçbir şey (modülün kendi düğmesidir)
    /// - başka yer → pinli olmayan paneller kapanır
    private func handleClick(inOwnWindow: Bool) {
        let point = NSEvent.mouseLocation
        let now = clock()

        if let hit = topology.hitTest(point) {
            // Açık panelin gövdesine yapılan tıklama modülündür (oynat/duraklat,
            // ilerleme çubuğu). Kenara dayalı panelin en dış şeridi tetik şeridiyle
            // çakışıyor; oradaki tıklama paneli istemeden pinliyordu ve "Çalan"
            // imleç gidince bir daha kapanmıyordu. Gövdeden yalnız pin çözülür.
            if inOwnWindow, phase(for: hit.zone) != .pinned { return }
            lastScreen = hit.screen
            // Menü çubuğundaki tıklama (Apple menüsü, saat, Denetim Merkezi) o
            // uygulamanındır; köşe zone'u menü çubuğunun en üst şeridine taştığı
            // için menü açılırken bir de Edgelark paneli sabitleniyordu. Notch'ta
            // menü öğesi yok, orada tıklama pinler.
            guard !isMenuBarItemArea(point, on: hit.screen) else { return }
            apply(state.clicked(in: hit.zone, at: now, allowsUnpin: true))
            return
        }

        if inOwnWindow || presenter.zone(containing: point, includingPeek: true) != nil {
            return
        }

        guard !state.isQuiescent else { return }
        dismissUnpinned()
    }

    private func isMenuBarItemArea(_ point: CGPoint, on layout: ScreenLayout) -> Bool {
        guard point.y >= layout.frame.maxY - layout.topInset else { return false }
        return !(layout.notchRect?.containsIncludingTop(point) ?? false)
    }

    // MARK: - Uygulama

    /// - Parameter takesFocus: `false` ise açılan panel klavye odağını hemen almaz;
    ///   imleç üstüne gelince alır (bkz. `awaitingFocus`).
    private func apply(_ outcome: ZoneHoverOutcome, takesFocus: Bool = true) {
        for change in outcome.changes {
            let module = registry.module(for: change.zone)
            let wasOpen = phases[change.zone, default: .hidden].isOpen
            let willBeOpen = change.phase.isOpen

            // Yaşam döngüsü kancaları: modül açılmadan önce hazırlanır (odak, disk),
            // kapanmadan önce bekleyen işini bitirir (kaydet).
            if phases[change.zone] == nil, change.phase != .hidden { wake?.opens += 1 }
            if change.phase == .hidden { awaitingFocus.remove(change.zone) }
            if !wasOpen && willBeOpen {
                module?.panelWillAppear(on: change.zone.edge)
            } else if wasOpen && !willBeOpen {
                module?.panelWillDisappear()
            }

            if change.phase.isOpen, !takesFocus, !wasOpen { awaitingFocus.insert(change.zone) }
            if change.phase.isOpen, takesFocus { awaitingFocus.remove(change.zone) }
            presenter.apply(change.phase, to: change.zone, module: module, on: currentScreen, takesFocus: takesFocus)
            EdgelarkLog.shell.debug("Phase: \(change.zone.id, privacy: .public) → \(String(describing: change.phase), privacy: .public)")
        }
        if !outcome.changes.isEmpty {
            phases = state.phases
        }
        schedule(outcome.nextDeadline)
        updateEngagementActivity()
    }

    /// İmleçsiz açılışlar (kısayol, palet, modül isteği) imlecin bulunduğu ekranda
    /// olsun; yoksa en son bir zone'a değilen ekranda açılıyordu.
    private func followPointerScreen() {
        guard let layout = topology.layout(containing: NSEvent.mouseLocation) else { return }
        lastScreen = layout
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
                let late = Int((self.clock() - deadline) * 1000)
                if late > 50 { EdgelarkLog.shell.debug("Timer fired \(late, privacy: .public) ms late") }
                self.apply(self.state.advance(to: self.clock()), takesFocus: false)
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
        EdgelarkLog.shell.info("Display configuration changed, zones rebuilt")
        apply(state.reset())
        presenter.screensDidChange { [weak self] zone in
            self?.registry.module(for: zone)
        }
        lastScreen = topology.activeLayout
    }
}

private extension CGRect {
    /// Üst kenarı da içeri sayar: imleç ekranın en üst satırındayken `y == maxY`.
    func containsIncludingTop(_ point: CGPoint) -> Bool {
        point.x >= minX && point.x < maxX && point.y >= minY && point.y <= maxY
    }
}
