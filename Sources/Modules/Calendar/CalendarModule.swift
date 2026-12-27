import AppKit
import Observation
import SwiftUI
import UserNotifications

/// ``Notification/Name/edgelarkModuleRequestsExpand`` gerekçesi: toplantı yaklaşıyor.
nonisolated public enum CalendarExpandReason {
    public static let meetingSoon = "meeting-soon"
}

/// Takvim / sıradaki toplantı modülü.
///
/// Sağ-üst köşede durur; kapalıyken "15 dk · Standup" gösterir, açıkken sıradaki
/// olay (canlı geri sayım + Katıl), bugün ve yarının ilk üç olayı.
///
/// Shell'in bilmesi gerekenler:
/// - `start()` uygulama açılışında çağrılır. İzin **istemez**; yalnız durumu okur ve
///   izin zaten verilmişse izlemeye başlar (peek ve yaklaşan uyarısı için).
/// - İzin, panel ilk açıldığında (`panelWillAppear`) nedeni panelde yazılıyken istenir
///   (`PLAN.md` bölüm 5, madde 10).
/// - `stop()` kapanışta zamanlayıcıları durdurur.
@MainActor
@Observable
public final class CalendarModule: WorkspaceModule {

    // MARK: WorkspaceModule

    public static let id = ModuleID.calendar
    public let title = String(localized: "Calendar")
    public let symbolName = "calendar"
    public let preferredZones: [Zone] = [Zone(.top, .end)]
    /// `.compact` genişliği; yükseklik üst sınırdır (panel içeriği kadar kalır).
    /// `.compact`'ın 180 pt'si sıradaki kartı + başlığı ancak alıyor, BUGÜN/YARIN
    /// listesi kırpılıyordu; kart + ~8 satır sığacak kadar büyütüldü.
    public let intrinsicSize = PanelSize(width: PanelSize.compact.width, height: 420)
    public let hugsContent = true

    public var peekView: AnyView { AnyView(CalendarPeekView(module: self)) }
    public var expandedView: AnyView { AnyView(CalendarPanelView(module: self)) }

    // MARK: Durum

    /// İzin durumu. Açılışta okunana kadar `.notDetermined`.
    public private(set) var authorization: CalendarAuthorization = .notDetermined
    /// Sistem diyaloğu açık — panel izin gerekçesini gösterir.
    public private(set) var isRequestingAccess = false
    /// Bugün + yarın olayları (tüm gün olayları dahil).
    public private(set) var events: [CalendarEvent] = []
    /// Görünümlerin kullandığı "şimdi"; zamanlayıcı her tikte günceller.
    public private(set) var now: Date
    /// Context Engine'den gelen son bağlam — proje adı geçen olaylar vurgulanır.
    public private(set) var context: WorkContext = .unknown
    /// Zamanlayıcı ve EventKit değişiklik akışı ayakta mı? Boş gün metni "izliyor"
    /// diyebilmek için buna bakar; izin verilmiş olması izlemek demek değildir.
    public private(set) var isWatching = false
    /// Panelin yaslandığı kenar — peek yönü için.
    public var hostEdge: ScreenEdge = .top

    /// Olayların panel için düzenlenmiş hâli.
    public var agenda: CalendarAgenda {
        CalendarAgenda(events: events, now: now, calendar: calendar)
    }

    // MARK: Bağımlılıklar

    @ObservationIgnored private let source: any CalendarSource
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let notificationCenter: NotificationCenter
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored private let notifier: CalendarNotifier

    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var changesTask: Task<Void, Never>?
    @ObservationIgnored private var lastFetchAt: Date?
    @ObservationIgnored private var hasRequestedAccess = false
    /// Yaklaşan uyarısı verilmiş olaylar (`CalendarEvent.id`) — her olay için bir kez.
    @ObservationIgnored private var alertedEventIDs: Set<String> = []

    /// Tik aralığı: geri sayım eşiği ve yaklaşan uyarısı için.
    static let tickInterval: Duration = .seconds(15)
    /// EventKit yeniden sorgu aralığı.
    static let refreshInterval: TimeInterval = 60

    public init(
        source: any CalendarSource = EventKitCalendarSource(),
        defaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default,
        calendar: Calendar = .current,
        clock: @escaping @MainActor () -> Date = { Date.now }
    ) {
        self.source = source
        self.defaults = defaults
        self.notificationCenter = notificationCenter
        self.calendar = calendar
        self.clock = clock
        self.now = clock()
        self.notifier = CalendarNotifier()
    }

    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    // MARK: Yaşam döngüsü

    /// Açılışta: izin durumunu okur (sormaz). İzin varsa olayları çeker ve izler.
    public func start() {
        guard statusTask == nil else { return }
        statusTask = Task { [weak self] in
            guard let self else { return }
            let status = await source.authorizationStatus()
            authorization = status
            if status == .granted {
                beginMonitoring()
                await refresh()
            }
        }
    }

    /// Zamanlayıcıları ve değişiklik dinleyicisini durdurur.
    public func stop() {
        statusTask?.cancel()
        tickTask?.cancel()
        changesTask?.cancel()
        statusTask = nil
        tickTask = nil
        changesTask = nil
        isWatching = false
    }

    public func contextDidChange(_ context: WorkContext) {
        self.context = context
    }

    public func panelWillAppear(on edge: ScreenEdge) {
        hostEdge = edge
        now = clock()
        Task { await ensureAccessAndRefresh() }
    }

    /// Komut paleti / kısayol:
    /// - `.primary`, `.named("join")`: sıradaki olayın bağlantısını aç.
    /// - `.refresh`: yeniden sorgula.
    public func handle(_ intent: ModuleIntent) async {
        switch intent {
        case .refresh:
            await refresh()
        case .primary, .named("join"):
            if let next = agenda.next { join(next) }
        case .named, .text:
            break
        }
    }

    // MARK: İzin + veri

    /// Panel açılınca: izin hiç sorulmadıysa bir kez sor; varsa tazele.
    /// Kullanıcı Sistem Ayarları'nda izni sonradan açmış olabilir — her açılışta okunur.
    func ensureAccessAndRefresh() async {
        var status = await source.authorizationStatus()
        if status == .notDetermined && !hasRequestedAccess {
            hasRequestedAccess = true
            authorization = .notDetermined
            isRequestingAccess = true
            status = await source.requestAccess()
            isRequestingAccess = false
        }
        authorization = status
        guard status == .granted else { return }
        beginMonitoring()
        await refresh()
    }

    /// Bugün 00:00 → yarından sonraki gün 00:00 arasını yeniden çeker.
    public func refresh() async {
        guard authorization == .granted else { return }
        let current = clock()
        let startOfToday = calendar.startOfDay(for: current)
        let end = calendar.date(byAdding: .day, value: 2, to: startOfToday) ?? startOfToday.addingTimeInterval(2 * 86_400)
        let fetched = await source.events(from: startOfToday, to: end)
        now = clock()
        lastFetchAt = now
        if fetched != events { events = fetched }
        evaluateUpcomingAlert()
    }

    /// Zamanlayıcı ve `.EKEventStoreChanged` dinleyicisi; ikinci çağrı etkisizdir.
    private func beginMonitoring() {
        if tickTask == nil {
            tickTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.tickInterval)
                    guard !Task.isCancelled, let self else { return }
                    await self.tick()
                }
            }
        }
        if changesTask == nil {
            let stream = source.changes()
            changesTask = Task { [weak self] in
                for await _ in stream {
                    guard let self else { return }
                    await self.refresh()
                }
            }
        }
        isWatching = true
    }

    /// Saati ilerletir, yaklaşan uyarısını değerlendirir; 60 sn dolduysa yeniden sorgular.
    func tick() async {
        now = clock()
        evaluateUpcomingAlert()
        if let lastFetchAt, now.timeIntervalSince(lastFetchAt) < Self.refreshInterval { return }
        await refresh()
    }

    // MARK: Yaklaşan uyarısı

    /// Toplantıdan kaç dakika önce panel açılsın (0 = kapalı).
    public var revealMinutesBefore: Int {
        max(0, Int.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.calendarRevealMinutesBefore.name)
            ?? EdgelarkDefaultsKeys.calendarRevealMinutesBefore.defaultValue)
    }

    /// Yaklaşan toplantı için sistem bildirimi gönderilsin mi?
    public var notifies: Bool {
        Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.calendarNotifies.name)
            ?? EdgelarkDefaultsKeys.calendarNotifies.defaultValue
    }

    /// Sıradaki olay eşiğin içine girdiyse paneli bir kez açtırır (ve istenirse bildirir).
    func evaluateUpcomingAlert() {
        let minutes = revealMinutesBefore
        guard minutes > 0 else { return }
        let agenda = self.agenda
        guard let next = agenda.next,
              let seconds = agenda.secondsUntilNext,
              seconds > 0, seconds <= TimeInterval(minutes * 60),
              alertedEventIDs.insert(next.id).inserted
        else { return }

        notificationCenter.post(
            name: .edgelarkModuleRequestsExpand,
            object: nil,
            userInfo: [
                EdgelarkModuleNotification.moduleIDKey: Self.id.rawValue,
                EdgelarkNotificationKey.reason: CalendarExpandReason.meetingSoon,
            ]
        )
        if notifies {
            notifier.notify(next, secondsUntilStart: seconds, calendar: calendar)
        }
    }

    // MARK: Proje vurgusu

    /// Olayın başlığında aktif projenin adı geçiyor mu? (büyük/küçük harf ve aksan duyarsız)
    public func isHighlighted(_ event: CalendarEvent) -> Bool {
        guard let name = context.project?.name.trimmingCharacters(in: .whitespaces), name.count >= 2 else { return false }
        return event.title.range(of: name, options: [.caseInsensitive, .diacriticInsensitive], locale: CalendarFormatting.locale) != nil
    }

    // MARK: Eylemler

    /// Katılma bağlantısını açar.
    public func join(_ event: CalendarEvent) {
        guard let link = event.meetingLink else { return }
        NSWorkspace.shared.open(link.url)
    }

    /// Olayı Takvim uygulamasında gösterir; olay açılamazsa Takvim'i o güne açar.
    public func openInCalendar(_ event: CalendarEvent) {
        let encoded = event.eventIdentifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? event.eventIdentifier
        if let url = URL(string: "ical://ekevent/\(encoded)?method=show&options=more"),
           NSWorkspace.shared.open(url) {
            return
        }
        openCalendarApp()
    }

    /// Takvim uygulamasını açar. Boş günde kullanıcının gidebileceği tek yer orası.
    public func openCalendarApp() {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Gizlilik › Takvimler bölmesini açar.
    public func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Kullanıcı panelden "İzin ver" dedi (ilk soru kapatıldıysa ikinci şans).
    public func requestAccessAgain() {
        hasRequestedAccess = false
        Task { await ensureAccessAndRefresh() }
    }
}

// MARK: - Bildirim

/// Yaklaşan toplantı için sistem bildirimi. Varsayılan kapalıdır (`calendar.notifies`);
/// bildirim izni yalnız ilk bildirimde istenir. Ses yok (`PLAN.md` bölüm 5, madde 9).
@MainActor
final class CalendarNotifier {
    nonisolated deinit {}

    private var authorizationRequested = false

    func notify(_ event: CalendarEvent, secondsUntilStart: TimeInterval, calendar: Calendar) {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        if !authorizationRequested {
            authorizationRequested = true
            center.requestAuthorization(options: [.alert]) { _, _ in }
        }
        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = String(localized: "in \(CalendarFormatting.shortRelative(secondsUntilStart)) · \(CalendarFormatting.range(event, calendar: calendar))")
        content.sound = nil
        let request = UNNotificationRequest(identifier: "calendar.\(event.id)", content: content, trigger: nil)
        center.add(request) { error in
            guard let message = error?.localizedDescription else { return }
            Task { @MainActor in
                EdgelarkLog.ui.error("Couldn't send calendar notification: \(message, privacy: .public)")
            }
        }
    }

    /// Paketlenmemiş ikilikte (test koşucusu) `UNUserNotificationCenter` tuzağa düşer.
    private var isAvailable: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }
}
