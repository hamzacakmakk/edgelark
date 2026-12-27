import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - Bildirimler

/// Sürükleme oturumu bildirimleri. Modüller (ör. Raf) bunları dinleyip peek
/// şeridini vurgular. `userInfo[EdgelarkModuleNotification.moduleIDKey]` hedef modül.
///
/// Not: Bu adlar modül → Shell sözleşmesinin parçası olduğu için ileride
/// `Core/ModuleNotifications.swift`'e taşınmalı; Shell dışı dosyalara dokunulmadığı
/// için şimdilik burada tanımlı.
public extension Notification.Name {
    /// Rafa uygun bir sürükleme başladı.
    static let edgelarkDragSessionDidBegin = Notification.Name("com.hamzacakmak.edgelark.drag.sessionDidBegin")
    /// Sürükleme bitti (bırakıldı ya da iptal edildi).
    static let edgelarkDragSessionDidEnd = Notification.Name("com.hamzacakmak.edgelark.drag.sessionDidEnd")
}

/// `DragReveal`'ın gönderdiği bildirimlerin ek `userInfo` anahtarları.
nonisolated public enum DragRevealNotification {
    /// `edgelarkModuleRequestsExpand` için gerekçe anahtarı; değer ``reasonDrag``.
    public static let reasonKey = "reason"
    /// Panel bir sürükleme nedeniyle açıldı.
    public static let reasonDrag = "drag-entered"
    /// Sürüklenen içeriğin pano türleri (`[String]`).
    public static let pasteboardTypesKey = "edgelark.drag.pasteboardTypes"
}

// MARK: - Yönlendirme tablosu

/// Sürüklenen içerik türü → açılacak modül. Sıra önceliktir: bir sürükleme birden
/// çok tür taşıyorsa (bağlantı + metin) ilk eşleşen kazanır.
public struct DragRoute: Equatable, Sendable {
    public let type: UTType
    public let module: ModuleID

    public init(_ type: UTType, _ module: ModuleID) {
        self.type = type
        self.module = module
    }
}

// MARK: - DragReveal

/// Sürükleme farkındalığı: Finder'dan (ya da herhangi bir uygulamadan) bir şey
/// sürüklenirken imleç Raf'ın zone'una girerse paneli açar.
///
/// Neden ayrı bir sınıf: sürükleme sırasında sistem `mouseMoved` üretmez,
/// `leftMouseDragged` üretir ve imleç hızı yüksektir; `ZoneManager`'ın hız koruması
/// bunu haklı olarak eler. Burada hız koruması yoktur — sürükleyen kişi zaten
/// niyetlidir — yalnız 150 ms'lik kısa bir bekleme vardır (kenardan geçerken
/// istemsiz açılmasın).
///
/// Gerçek sürükleme doğrulaması `NSPasteboard(name: .drag).changeCount` ile yapılır:
/// pencere taşımak da `leftMouseDragged` üretir ama sürükleme panosunu değiştirmez.
///
/// `ZoneManager`'a dokunulmaz; iletişim yalnız `.edgelarkModuleRequestsExpand` /
/// `.edgelarkModuleRequestsDismiss` bildirimleriyledir. Açılan panel pinlenmez;
/// bırakma bizim panelimize olmadıysa `dismissDelay` sonra kapatılır. Sürükleme
/// uzun sürerse `holdRefreshInterval` aralıklarla yeniden `expand` gönderilir ki
/// `ZoneManager`'ın reveal bekleme süresi dolup panel elin altından kaybolmasın.
@MainActor
public final class DragReveal {
    /// Varsayılan tablo: dosya, görsel, bağlantı ve metin → Raf.
    public static let defaultRoutes: [DragRoute] = [
        DragRoute(.fileURL, .shelf),
        DragRoute(.image, .shelf),
        DragRoute(.url, .shelf),
        DragRoute(.text, .shelf),
    ]

    /// İmleç zone'a girdikten sonra panelin açılması için beklenen süre.
    public var dwellDelay: TimeInterval = 0.150
    /// Sürükleme bizim panelimize bırakılmadan bittiğinde panelin kapatılma gecikmesi.
    public var dismissDelay: TimeInterval = 2.0
    /// Sürükleme sürerken `expand`'in yenilenme aralığı (reveal bekleme süresinin altında).
    public var holdRefreshInterval: TimeInterval = 3.0
    /// Bu süreyi aşan oturum takılmış sayılır ve kapatılır.
    public var sessionTimeout: TimeInterval = 120

    /// İzleme açık mı?
    public private(set) var isActive = false
    /// Şu an rafa uygun bir sürükleme sürüyor mu?
    public var isDragging: Bool { session != nil }

    private let topology: ScreenTopology
    private let settings: EdgelarkSettings
    private let routes: [DragRoute]
    private let center: NotificationCenter
    private let activity: SystemActivityObserver
    private let clock: @MainActor () -> TimeInterval

    private var activityToken: SystemActivityObserver.Token?
    private var monitor: Any?
    private var lastChangeCount: Int = 0
    private var session: Session?
    private var dwellTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    private var watchdog: Timer?

    /// Bir sürükleme oturumunun durumu.
    private struct Session {
        let changeCount: Int
        let module: ModuleID
        let zone: Zone
        let startedAt: TimeInterval
        /// Panel sürükleme başlamadan önce zaten açıktı — biz açmadık, biz kapatmayız.
        let wasOpenBefore: Bool
        var isPointerInZone = false
        var revealed = false
        var lastRefresh: TimeInterval = 0
    }

    /// - Parameters:
    ///   - topology: Zone geometrisi (hit-test).
    ///   - settings: Modülün hangi zone'da oturduğu buradan okunur.
    ///   - routes: Tür → modül tablosu.
    ///   - center: Bildirim merkezi.
    ///   - activity: Uyku/uyanma kaynağı.
    ///   - clock: Monotonik saat; testlerde değiştirilebilir.
    public init(
        topology: ScreenTopology = .shared,
        settings: EdgelarkSettings = .shared,
        routes: [DragRoute] = DragReveal.defaultRoutes,
        center: NotificationCenter = .default,
        activity: SystemActivityObserver = .shared,
        clock: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.topology = topology
        self.settings = settings
        self.routes = routes
        self.center = center
        self.activity = activity
        self.clock = clock
    }

    deinit {
        MainActor.assumeIsolated {
            if let activityToken { activity.remove(activityToken) }
            teardown()
        }
    }

    // MARK: Yaşam döngüsü

    /// Global fare izlemesini başlatır. Erişilebilirlik izni gerekmez — fare
    /// olayları izinsiz de izlenebilir.
    public func start() {
        guard !isActive else { return }
        lastChangeCount = NSPasteboard(name: .drag).changeCount
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { event in
            // `NSEvent` Sendable değil; izolasyon sınırından yalnız tür geçer.
            let type = event.type
            MainActor.assumeIsolated { [weak self] in
                self?.handle(type)
            }
        }
        isActive = true
        if activityToken == nil {
            // Uyanışta global monitör ölmüş olabilir; yeniden kurulur.
            activityToken = activity.addObserver(onWake: { [weak self] in self?.restart() })
        }
        EdgelarkLog.shell.info("Drag tracking started")
    }

    /// Global monitörü sıfırdan kurar. Uykudan dönüşte kendiliğinden çağrılır.
    public func restart() {
        guard isActive else { return }
        teardown()
        isActive = false
        start()
    }

    /// İzlemeyi durdurur; açık oturum varsa panel kapatma isteği gönderilmez.
    public func stop() {
        teardown()
        isActive = false
        EdgelarkLog.shell.info("Drag tracking stopped")
    }

    private func teardown() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        dwellTask?.cancel()
        dwellTask = nil
        dismissTask?.cancel()
        dismissTask = nil
        watchdog?.invalidate()
        watchdog = nil
        if session != nil {
            session = nil
            post(.edgelarkDragSessionDidEnd, module: nil)
        }
    }

    // MARK: Yönlendirme

    /// Pano türlerinden hedef modülü çözer. Tablo sırası önceliktir.
    /// Bilinmeyen türler yok sayılır; hiçbir tür eşleşmezse `nil`.
    nonisolated public static func module(forPasteboardTypes types: [String], routes: [DragRoute]) -> ModuleID? {
        let utTypes = types.compactMap { UTType($0) }
        for route in routes where utTypes.contains(where: { $0.conforms(to: route.type) }) {
            return route.module
        }
        return nil
    }

    // MARK: Olaylar

    private func handle(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDragged:
            handleDragged()
        case .leftMouseUp:
            endSession()
        default:
            break
        }
    }

    private func handleDragged() {
        if session == nil {
            beginSessionIfNeeded()
        }
        guard var current = session else { return }
        let now = clock()

        if now - current.startedAt > sessionTimeout {
            endSession()
            return
        }

        let inZone = topology.hitTest(NSEvent.mouseLocation)?.zone == current.zone
        if inZone != current.isPointerInZone {
            current.isPointerInZone = inZone
            if inZone {
                startDwell()
            } else {
                dwellTask?.cancel()
                dwellTask = nil
            }
        }

        if current.revealed, now - current.lastRefresh >= holdRefreshInterval {
            current.lastRefresh = now
            postExpand(current.module)
        }
        session = current
    }

    /// Sürükleme panosu değiştiyse yeni bir sürükleme başlamıştır. Tür tabloda
    /// yoksa ya da modülün zone'u yoksa oturum açılmaz; aynı sürükleme için bir
    /// daha bakılmaz (`lastChangeCount` güncellenir).
    private func beginSessionIfNeeded() {
        let pasteboard = NSPasteboard(name: .drag)
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count

        let types = (pasteboard.types ?? []).map(\.rawValue)
        guard let module = Self.module(forPasteboardTypes: types, routes: routes) else { return }
        guard let zone = settings.zone(for: module) else {
            EdgelarkLog.shell.debug("Drag: \(module.rawValue, privacy: .public) isn't assigned to a zone")
            return
        }

        dismissTask?.cancel()
        dismissTask = nil
        session = Session(
            changeCount: count,
            module: module,
            zone: zone,
            startedAt: clock(),
            wasOpenBefore: Self.isPanelOpen(at: zone)
        )
        startWatchdog()
        center.post(
            name: .edgelarkDragSessionDidBegin,
            object: nil,
            userInfo: [
                EdgelarkModuleNotification.moduleIDKey: module.rawValue,
                DragRevealNotification.pasteboardTypesKey: types,
            ]
        )
        EdgelarkLog.shell.debug("Drag started → \(module.rawValue, privacy: .public)")
    }

    private func startDwell() {
        dwellTask?.cancel()
        let delay = dwellDelay
        dwellTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reveal()
        }
    }

    private func reveal() {
        guard var current = session, current.isPointerInZone else { return }
        current.revealed = true
        current.lastRefresh = clock()
        session = current
        postExpand(current.module)
    }

    /// Sürükleme bitti: bizim panelimize bırakıldıysa hover devralır; aksi hâlde
    /// açtığımız panel `dismissDelay` sonra kapatılır. Kullanıcının kendi açtığı
    /// (pinlediği) panele dokunulmaz.
    private func endSession() {
        guard let current = session else { return }
        session = nil
        dwellTask?.cancel()
        dwellTask = nil
        watchdog?.invalidate()
        watchdog = nil
        post(.edgelarkDragSessionDidEnd, module: current.module)

        let droppedOnPanel = Self.isPointerOverOpenPanel()
        guard current.revealed, !current.wasOpenBefore, !droppedOnPanel else { return }

        let delay = dismissDelay
        let module = current.module
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            // Bu arada imleç panele geldiyse kullanıcı ilgileniyor; kapatma.
            guard !Self.isPointerOverOpenPanel() else { return }
            self.center.post(
                name: .edgelarkModuleRequestsDismiss,
                object: nil,
                userInfo: [EdgelarkModuleNotification.moduleIDKey: module.rawValue]
            )
        }
    }

    /// `leftMouseUp` her zaman global monitöre düşmeyebilir (bırakma bizim
    /// penceremize olduğunda olay yerel kalır). Fare düğmesi bırakılmışsa oturum biter.
    private func startWatchdog() {
        watchdog?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in
                guard let self else { return }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    self.endSession()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    // MARK: Bildirim

    private func postExpand(_ module: ModuleID) {
        center.post(
            name: .edgelarkModuleRequestsExpand,
            object: nil,
            userInfo: [
                EdgelarkModuleNotification.moduleIDKey: module.rawValue,
                DragRevealNotification.reasonKey: DragRevealNotification.reasonDrag,
            ]
        )
    }

    private func post(_ name: Notification.Name, module: ModuleID?) {
        var userInfo: [String: Any] = [:]
        if let module { userInfo[EdgelarkModuleNotification.moduleIDKey] = module.rawValue }
        center.post(name: name, object: nil, userInfo: userInfo)
    }

    // MARK: Pencere sorguları

    /// Zone'un paneli görünür ve etkileşimli mi (yani açık mı)?
    private static func isPanelOpen(at zone: Zone) -> Bool {
        NSApp.windows.contains { window in
            guard let panel = window as? PanelWindow, panel.zone == zone else { return false }
            return panel.isVisible && !panel.ignoresMouseEvents
        }
    }

    /// İmleç açık bir panelin üstünde mi?
    private static func isPointerOverOpenPanel() -> Bool {
        let point = NSEvent.mouseLocation
        return NSApp.windows.contains { window in
            guard let panel = window as? PanelWindow, panel.isVisible, !panel.ignoresMouseEvents else { return false }
            return panel.frame.contains(point)
        }
    }
}
