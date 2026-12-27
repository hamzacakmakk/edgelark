import CoreGraphics
import EventKit
import Foundation

// MARK: - Değer tipleri

/// Takvimin rengi, sRGB bileşenleri olarak. EventKit'in `CGColor`'ı aktörler arası
/// taşınamadığı için değer tipine çevrilir.
nonisolated public struct CalendarColor: Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `CGColor`'ı sRGB'ye çevirir; çevrilemiyorsa `nil`.
    public init?(cgColor: CGColor?) {
        guard let cgColor,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = cgColor.converted(to: space, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3
        else { return nil }
        self.init(red: Double(components[0]), green: Double(components[1]), blue: Double(components[2]))
    }
}

/// Panelde gösterilen tek bir takvim olayı. EventKit'ten bağımsız değer tipi.
nonisolated public struct CalendarEvent: Identifiable, Equatable, Hashable, Sendable {
    /// Tekrarlayan olayların her örneği ayrı olsun diye başlangıçla birleştirilir.
    public var id: String { "\(eventIdentifier)@\(Int(start.timeIntervalSinceReferenceDate))" }

    /// `EKEvent.eventIdentifier` — "Takvim'de aç" bununla olayı gösterir.
    public var eventIdentifier: String
    public var title: String
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    public var calendarTitle: String
    public var calendarColor: CalendarColor?
    public var location: String?
    public var notes: String?
    public var url: URL?

    public init(
        eventIdentifier: String,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        calendarTitle: String = "",
        calendarColor: CalendarColor? = nil,
        location: String? = nil,
        notes: String? = nil,
        url: URL? = nil
    ) {
        self.eventIdentifier = eventIdentifier
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarTitle = calendarTitle
        self.calendarColor = calendarColor
        self.location = location
        self.notes = notes
        self.url = url
    }

    /// Katılma bağlantısı (Zoom, Meet, Teams…); yoksa `nil`.
    public var meetingLink: MeetingLink? {
        MeetingLink.extract(url: url, location: location, notes: notes)
    }

    /// Olay bu anda sürüyor mu?
    public func isOngoing(at now: Date) -> Bool {
        start <= now && now < end
    }
}

/// Takvim erişim izninin Edgelark açısından üç hâli.
nonisolated public enum CalendarAuthorization: String, Equatable, Sendable {
    /// Henüz sorulmadı — panel ilk açıldığında sorulur.
    case notDetermined
    /// Tam erişim var.
    case granted
    /// Reddedildi, kısıtlı ya da yalnız yazma izni var (okuyamıyoruz).
    case denied
}

// MARK: - Kaynak sözleşmesi

/// Takvim verisinin kaynağı. Gerçek uygulamada EventKit, test ve anlık
/// görüntülerde ``StaticCalendarSource``.
///
/// Tüm çağrılar `async` ve `nonisolated`: EventKit sorguları ana iş parçacığını
/// bloklamasın diye MainActor dışında koşar.
nonisolated public protocol CalendarSource: Sendable {
    /// Güncel izin durumu. İzin istemez, sistem diyaloğu açmaz.
    func authorizationStatus() async -> CalendarAuthorization

    /// Tam erişim ister (gerekirse sistem diyaloğu). Sonuç durumunu döner.
    func requestAccess() async -> CalendarAuthorization

    /// `[start, end)` aralığındaki olaylar, başlangıca göre sıralı.
    func events(from start: Date, to end: Date) async -> [CalendarEvent]

    /// Takvim veritabanı dışarıdan değiştiğinde (ör. Takvim uygulamasında düzenleme)
    /// bir değer yayan akış.
    func changes() -> AsyncStream<Void>
}

// MARK: - EventKit

/// `EKEventStore` üzerinden gerçek takvim kaynağı.
///
/// Depo tembel kurulur: uygulama açılışında EventKit'e hiç dokunulmaz, ilk erişim
/// panel ilk açıldığında gelir (`PLAN.md` bölüm 5, madde 10).
nonisolated public final class EventKitCalendarSource: CalendarSource, @unchecked Sendable {
    // `EKEventStore` iş parçacığı güvenlidir ama `Sendable` işaretli değildir;
    // tek örneğe erişim kilitle korunur.
    private let lock = NSLock()
    private var storage: EKEventStore?

    public init() {}

    private var store: EKEventStore {
        lock.lock()
        defer { lock.unlock() }
        if let storage { return storage }
        let created = EKEventStore()
        storage = created
        return created
    }

    public func authorizationStatus() async -> CalendarAuthorization {
        Self.map(EKEventStore.authorizationStatus(for: .event))
    }

    public func requestAccess() async -> CalendarAuthorization {
        do {
            let granted = try await store.requestFullAccessToEvents()
            return granted ? .granted : .denied
        } catch {
            return Self.map(EKEventStore.authorizationStatus(for: .event))
        }
    }

    public func events(from start: Date, to end: Date) async -> [CalendarEvent] {
        guard Self.map(EKEventStore.authorizationStatus(for: .event)) == .granted else { return [] }
        let store = self.store
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { $0.status != .canceled }
            .map { event in
                CalendarEvent(
                    eventIdentifier: event.eventIdentifier ?? event.calendarItemIdentifier,
                    title: event.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? String(localized: "Untitled event"),
                    start: event.startDate,
                    end: event.endDate,
                    isAllDay: event.isAllDay,
                    calendarTitle: event.calendar?.title ?? "",
                    calendarColor: CalendarColor(cgColor: event.calendar?.cgColor),
                    location: event.location,
                    notes: event.notes,
                    url: event.url
                )
            }
            .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    public func changes() -> AsyncStream<Void> {
        // Değişiklik bildirimi yalnız bir depo örneği varken gelir.
        _ = store
        return AsyncStream { continuation in
            let token = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged, object: nil, queue: nil
            ) { _ in
                continuation.yield()
            }
            let box = ObserverToken(token)
            continuation.onTermination = { _ in
                NotificationCenter.default.removeObserver(box.token)
            }
        }
    }

    static func map(_ status: EKAuthorizationStatus) -> CalendarAuthorization {
        switch status {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        case .denied, .restricted, .writeOnly: .denied
        @unknown default: .denied
        }
    }
}

/// `NotificationCenter` gözlemci jetonu `Sendable` değil; kaldırma kapanışına taşımak için.
nonisolated private final class ObserverToken: @unchecked Sendable {
    let token: any NSObjectProtocol
    init(_ token: any NSObjectProtocol) { self.token = token }
}

private extension String {
    nonisolated var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Sabit kaynak (test / anlık görüntü)

/// EventKit'e dokunmayan kaynak: izin durumu ve olaylar dışarıdan kurulur.
/// Testler ve tasarım anlık görüntüleri bunu kullanır.
nonisolated public final class StaticCalendarSource: CalendarSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: CalendarAuthorization
    private var _statusAfterRequest: CalendarAuthorization
    private var _events: [CalendarEvent]
    private var _requestCount = 0
    private var continuations: [AsyncStream<Void>.Continuation] = []

    /// - Parameters:
    ///   - status: Başlangıç izin durumu.
    ///   - statusAfterRequest: `requestAccess()` sonrası durum (kullanıcının cevabı).
    ///   - events: Aralık sorgusunda süzülerek dönecek olaylar.
    public init(
        status: CalendarAuthorization = .granted,
        statusAfterRequest: CalendarAuthorization = .granted,
        events: [CalendarEvent] = []
    ) {
        _status = status
        _statusAfterRequest = statusAfterRequest
        _events = events
    }

    /// `requestAccess()` kaç kez çağrıldı — "izin yalnız panel açılınca" testi için.
    public var requestCount: Int { lock.withLock { _requestCount } }

    /// Olayları değiştirir ve `changes()` dinleyicilerini uyarır.
    public func setEvents(_ events: [CalendarEvent]) {
        let listeners = lock.withLock {
            _events = events
            return continuations
        }
        listeners.forEach { $0.yield() }
    }

    public func authorizationStatus() async -> CalendarAuthorization {
        lock.withLock { _status }
    }

    public func requestAccess() async -> CalendarAuthorization {
        lock.withLock {
            _requestCount += 1
            if _status == .notDetermined { _status = _statusAfterRequest }
            return _status
        }
    }

    public func events(from start: Date, to end: Date) async -> [CalendarEvent] {
        lock.withLock {
            guard _status == .granted else { return [] }
            return _events
                .filter { $0.end > start && $0.start < end }
                .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        }
    }

    public func changes() -> AsyncStream<Void> {
        AsyncStream { continuation in
            lock.withLock { continuations.append(continuation) }
        }
    }
}
