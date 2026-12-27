import Foundation
import Testing

@testable import Edgelark

// MARK: - Yardımcılar

private nonisolated var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// 2026-09-21 00:00:00 UTC + saniye.
private nonisolated func day0(_ seconds: TimeInterval) -> Date {
    Date(timeIntervalSince1970: 1_789_948_800 + seconds)
}

private nonisolated func hm(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
    day0(TimeInterval(dayOffset * 86_400 + hour * 3600 + minute * 60))
}

private nonisolated func event(
    _ id: String,
    _ title: String,
    _ start: Date,
    minutes: Int = 30,
    allDay: Bool = false,
    location: String? = nil,
    notes: String? = nil,
    url: URL? = nil
) -> CalendarEvent {
    CalendarEvent(
        eventIdentifier: id, title: title, start: start,
        end: start.addingTimeInterval(TimeInterval(minutes * 60)),
        isAllDay: allDay, calendarTitle: "İş", location: location, notes: notes, url: url
    )
}

private nonisolated func isolatedDefaults() -> UserDefaults {
    let name = "com.hamzacakmak.edgelark.tests.calendar.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

/// Testin ilerletebildiği saat.
@MainActor
private final class TestClock {
    nonisolated deinit {}
    var now: Date
    init(_ now: Date) { self.now = now }
}

// MARK: - Katılma bağlantısı

@Suite("Katılma bağlantısı çıkarma")
struct MeetingLinkTests {
    @Test("Zoom: notlardaki alt alan adlı bağlantı")
    func zoomInNotes() {
        let link = MeetingLink.extract(
            url: nil, location: "Ofis 3",
            notes: "Gündem ekte.\nKatıl: https://us02web.zoom.us/j/81234567890?pwd=abc123\nŞifre: 1234"
        )
        #expect(link?.service == .zoom)
        #expect(link?.url.absoluteString == "https://us02web.zoom.us/j/81234567890?pwd=abc123")
    }

    @Test("Google Meet: konum alanında")
    func meetInLocation() {
        let link = MeetingLink.extract(url: nil, location: "https://meet.google.com/abc-defg-hij", notes: nil)
        #expect(link?.service == .googleMeet)
    }

    @Test("Teams: Outlook'un <…> sarmalı içinde")
    func teamsWrapped() {
        let notes = """
        ________________________________________________________________________________
        Microsoft Teams toplantısı
        Bilgisayarınızdan veya mobil uygulamanızdan katılın
        Toplantıya katılmak için burayı tıklatın<https://teams.microsoft.com/l/meetup-join/19%3ameeting_NjQ%40thread.v2/0?context=%7b%22Tid%22%3a%22x%22%7d>
        """
        let link = MeetingLink.extract(url: nil, location: "Microsoft Teams Toplantısı", notes: notes)
        #expect(link?.service == .teams)
        #expect(link?.url.host() == "teams.microsoft.com")
    }

    @Test("Webex ve FaceTime")
    func webexAndFaceTime() {
        #expect(MeetingLink.extract(url: nil, location: nil, notes: "https://acme.webex.com/meet/ayse")?.service == .webex)
        #expect(MeetingLink.extract(url: nil, location: nil, notes: "https://acme.webex.com/acme/j.php?MTID=m123")?.service == .webex)
        #expect(MeetingLink.extract(url: nil, location: nil, notes: "FaceTime: https://facetime.apple.com/join#v=1&p=abc")?.service == .faceTime)
    }

    @Test("Tanınan hizmet genel bağlantıdan önce gelir")
    func knownBeatsGeneric() {
        let link = MeetingLink.extract(
            url: URL(string: "https://intranet.example.com/toplanti/42"),
            location: nil,
            notes: "https://zoom.us/j/111"
        )
        #expect(link?.service == .zoom)
    }

    @Test("Genel https yedeği: yalnız url ve konum alanından")
    func genericFallback() {
        let fromURL = MeetingLink.extract(url: URL(string: "https://whereby.com/edgelark"), location: nil, notes: nil)
        #expect(fromURL?.service == .web)
        let fromLocation = MeetingLink.extract(url: nil, location: "https://whereby.com/edgelark", notes: nil)
        #expect(fromLocation?.service == .web)
        let fromNotes = MeetingLink.extract(url: nil, location: nil, notes: "Belge: https://docs.example.com/plan")
        #expect(fromNotes == nil)
    }

    @Test("Katılma sayfası olmayan hizmet bağlantıları ve http yedeği yok sayılır")
    func rejectsNonJoin() {
        #expect(MeetingLink.extract(url: nil, location: nil, notes: "https://zoom.us/pricing") == nil)
        #expect(MeetingLink.extract(url: nil, location: nil, notes: "https://meet.google.com/") == nil)
        #expect(MeetingLink.extract(url: URL(string: "http://example.com"), location: nil, notes: nil) == nil)
        #expect(MeetingLink.extract(url: URL(string: "https://calendar.google.com/calendar/event?eid=x"), location: nil, notes: nil) == nil)
        #expect(MeetingLink.extract(url: nil, location: "Toplantı odası 4", notes: "mailto:a@b.com") == nil)
    }
}

// MARK: - Gündem

@Suite("Takvim gündemi")
struct CalendarAgendaTests {
    let events = [
        event("a", "Sabah özeti", hm(8)),
        event("b", "Standup", hm(10), minutes: 15),
        event("c", "Tasarım incelemesi", hm(14)),
        event("d", "Tatil", hm(0), minutes: 24 * 60, allDay: true),
        event("e", "Planlama", hm(9, dayOffset: 1)),
        event("f", "1:1", hm(11, dayOffset: 1)),
        event("g", "Retro", hm(15, dayOffset: 1)),
        event("h", "Demo", hm(17, dayOffset: 1)),
    ]

    @Test("Sıradaki: bitmiş olaylar düşer, ilk başlayacak seçilir; tüm gün ayrı")
    func upcoming() {
        let agenda = CalendarAgenda(events: events, now: hm(9, 45), calendar: utcCalendar)
        #expect(agenda.next?.title == "Standup")
        #expect(abs((agenda.secondsUntilNext ?? 0) - 15 * 60) < 0.001)
        #expect(agenda.today.map(\.title) == ["Tasarım incelemesi"])
        #expect(agenda.todayAllDay.map(\.title) == ["Tatil"])
        #expect(agenda.tomorrow.map(\.title) == ["Planlama", "1:1", "Retro"], "yarın ilk 3")
    }

    @Test("Süren olay sıradakidir")
    func ongoing() {
        let agenda = CalendarAgenda(events: events, now: hm(10, 5), calendar: utcCalendar)
        #expect(agenda.next?.title == "Standup")
        #expect(agenda.secondsUntilNext == nil)
        #expect(CalendarFormatting.peekLabel(for: agenda) == "şimdi · Standup")
    }

    @Test("Bugün bittiyse sıradaki yarının ilk olayı ve yarın listesinden düşer")
    func nextIsTomorrow() {
        let agenda = CalendarAgenda(events: events, now: hm(20), calendar: utcCalendar)
        #expect(agenda.next?.title == "Planlama")
        #expect(agenda.today.isEmpty)
        #expect(agenda.tomorrow.map(\.title) == ["1:1", "Retro", "Demo"])
        #expect(CalendarFormatting.peekLabel(for: agenda) == nil, "13 saat sonra: ufkun dışında")
    }

    @Test("Olay yoksa boş")
    func empty() {
        let agenda = CalendarAgenda(events: [], now: hm(9), calendar: utcCalendar)
        #expect(agenda.isEmpty)
        #expect(CalendarFormatting.peekLabel(for: agenda) == nil)
    }
}

@Suite("Takvim biçimlendirme")
struct CalendarFormattingTests {
    @Test("Peek: dakika yukarı yuvarlanır")
    func peekLabel() {
        let agenda = CalendarAgenda(events: [event("b", "Standup", hm(10))], now: hm(9, 45, dayOffset: 0).addingTimeInterval(-20), calendar: utcCalendar)
        #expect(CalendarFormatting.peekLabel(for: agenda) == "16 dk · Standup")
        #expect(CalendarFormatting.shortRelative(3600) == "1 sa")
        #expect(CalendarFormatting.shortRelative(3900) == "1 sa 5 dk")
        #expect(CalendarFormatting.shortRelative(10) == "1 dk")
    }

    @Test("Peek ufku: 12 saatten uzak olay rozetsiz")
    func horizon() {
        let agenda = CalendarAgenda(events: [event("x", "Uzak", hm(22))], now: hm(8), calendar: utcCalendar)
        #expect(CalendarFormatting.peekLabel(for: agenda) == nil)
    }

    @Test("Geri sayım ve sesli karşılığı")
    func countdown() {
        #expect(CalendarFormatting.countdown(872) == "14:32")
        #expect(CalendarFormatting.countdown(4472) == "1:14:32")
        #expect(CalendarFormatting.countdown(-5) == "00:00")
        #expect(CalendarFormatting.spokenDuration(872) == "14 dakika 32 saniye")
        #expect(CalendarFormatting.spokenDuration(4472) == "1 saat 14 dakika")
    }

    @Test("Saat ve gün tr_TR")
    func trFormats() {
        #expect(CalendarFormatting.time(hm(9, 5), calendar: utcCalendar) == "09:05")
        #expect(CalendarFormatting.range(event("b", "Standup", hm(10), minutes: 15), calendar: utcCalendar) == "10:00–10:15")
        #expect(CalendarFormatting.day(hm(12), calendar: utcCalendar) == "21 Eylül Pazartesi")
    }
}

// MARK: - Modül

@Suite("Takvim modülü")
struct CalendarModuleTests {
    @MainActor
    @Test("Açılışta izin istenmez; panel ilk açılınca bir kez istenir")
    func permissionOnlyOnPanelOpen() async throws {
        let source = StaticCalendarSource(status: .notDetermined, statusAfterRequest: .granted,
                                          events: [event("b", "Standup", hm(10))])
        let clock = TestClock(hm(9))
        let module = CalendarModule(source: source, defaults: isolatedDefaults(),
                                    notificationCenter: NotificationCenter(), calendar: utcCalendar,
                                    clock: { clock.now })
        module.start()
        try await Task.sleep(for: .milliseconds(100))
        #expect(source.requestCount == 0)
        #expect(module.authorization == .notDetermined)

        await module.ensureAccessAndRefresh()
        #expect(source.requestCount == 1)
        #expect(module.authorization == .granted)
        #expect(module.agenda.next?.title == "Standup")

        await module.ensureAccessAndRefresh()
        #expect(source.requestCount == 1, "ikinci açılışta tekrar sorulmaz")
        module.stop()
    }

    @MainActor
    @Test("Reddedilince olay çekilmez")
    func denied() async {
        let source = StaticCalendarSource(status: .notDetermined, statusAfterRequest: .denied,
                                          events: [event("b", "Standup", hm(10))])
        let module = CalendarModule(source: source, defaults: isolatedDefaults(),
                                    notificationCenter: NotificationCenter(), calendar: utcCalendar,
                                    clock: { hm(9) })
        await module.ensureAccessAndRefresh()
        #expect(module.authorization == .denied)
        #expect(module.events.isEmpty)
        module.stop()
    }

    @MainActor
    @Test("Yaklaşan toplantı paneli bir kez açtırır")
    func meetingSoonOnce() async {
        let center = NotificationCenter()
        let received = ReceivedNotes()
        let token = center.addObserver(forName: .edgelarkModuleRequestsExpand, object: nil, queue: nil) { note in
            let moduleID = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
            let reason = note.userInfo?[EdgelarkNotificationKey.reason] as? String
            MainActor.assumeIsolated { received.items.append("\(moduleID ?? "")/\(reason ?? "")") }
        }
        defer { center.removeObserver(token) }

        let source = StaticCalendarSource(events: [event("b", "Standup", hm(10))])
        let clock = TestClock(hm(9, 50))
        let module = CalendarModule(source: source, defaults: isolatedDefaults(),
                                    notificationCenter: center, calendar: utcCalendar,
                                    clock: { clock.now })
        await module.ensureAccessAndRefresh()
        #expect(received.items.isEmpty, "10 dk kala henüz değil")

        clock.now = hm(9, 55, dayOffset: 0).addingTimeInterval(30)
        await module.tick()
        #expect(received.items == ["calendar/meeting-soon"])

        clock.now = hm(9, 57)
        await module.tick()
        #expect(received.items.count == 1, "aynı olay için bir kez")
        module.stop()
    }

    @MainActor
    @Test("revealMinutesBefore = 0 uyarıyı kapatır")
    func revealDisabled() async {
        let center = NotificationCenter()
        let received = ReceivedNotes()
        let token = center.addObserver(forName: .edgelarkModuleRequestsExpand, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { received.items.append("x") }
        }
        defer { center.removeObserver(token) }
        let defaults = isolatedDefaults()
        defaults.set(0, forKey: EdgelarkDefaultsKeys.calendarRevealMinutesBefore.name)

        let module = CalendarModule(source: StaticCalendarSource(events: [event("b", "Standup", hm(10))]),
                                    defaults: defaults, notificationCenter: center, calendar: utcCalendar,
                                    clock: { hm(9, 58) })
        await module.ensureAccessAndRefresh()
        #expect(received.items.isEmpty)
        #expect(module.notifies == false, "bildirim varsayılan kapalı")
        module.stop()
    }

    @MainActor
    @Test("Aktif proje adı geçen olay vurgulanır")
    func projectHighlight() async {
        let module = CalendarModule(source: StaticCalendarSource(), defaults: isolatedDefaults(),
                                    notificationCenter: NotificationCenter(), calendar: utcCalendar,
                                    clock: { hm(9) })
        let review = event("c", "Edgelark tasarım incelemesi", hm(14))
        #expect(!module.isHighlighted(review))
        module.contextDidChange(WorkContext(project: Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")))
        #expect(module.isHighlighted(review))
        #expect(!module.isHighlighted(event("b", "Standup", hm(10))))
    }

    @MainActor
    @Test("Kaynak değişince olaylar tazelenir")
    func changesRefresh() async throws {
        let source = StaticCalendarSource(events: [event("b", "Standup", hm(10))])
        let module = CalendarModule(source: source, defaults: isolatedDefaults(),
                                    notificationCenter: NotificationCenter(), calendar: utcCalendar,
                                    clock: { hm(9) })
        await module.ensureAccessAndRefresh()
        source.setEvents([event("b", "Standup", hm(10)), event("c", "Yeni", hm(11))])
        try await Task.sleep(for: .milliseconds(200))
        #expect(module.events.count == 2)
        module.stop()
    }

    @MainActor
    @Test("Modül sözleşmesi")
    func contract() async {
        let module = CalendarModule(source: StaticCalendarSource(), defaults: isolatedDefaults(),
                                    notificationCenter: NotificationCenter())
        #expect(CalendarModule.id == .calendar)
        #expect(module.title == "Takvim")
        #expect(module.symbolName == "calendar")
        #expect(module.preferredZones == [Zone(.top, .end)])
        #expect(module.hugsContent)
    }
}

@MainActor
private final class ReceivedNotes {
    nonisolated deinit {}
    var items: [String] = []
}
