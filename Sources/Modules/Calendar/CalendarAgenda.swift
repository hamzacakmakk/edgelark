import Foundation

// MARK: - Gündem

/// Bugün + yarın olaylarının panel için düzenlenmiş hâli. Saf değer tipi: saat ve
/// takvim dışarıdan verilir, test edilebilir.
nonisolated public struct CalendarAgenda: Equatable, Sendable {
    /// Yarın bölümünde gösterilen en fazla olay sayısı.
    public static let tomorrowLimit = 3

    public let now: Date
    /// Sıradaki olay: sürüyorsa o (birden fazlaysa en son başlayan), yoksa ilk
    /// başlayacak saatli olay. Tüm gün olayları hiçbir zaman "sıradaki" olmaz.
    public let next: CalendarEvent?
    /// Bugün kalan saatli olaylar (`next` hariç), başlangıca göre.
    public let today: [CalendarEvent]
    /// Bugünün tüm gün olayları.
    public let todayAllDay: [CalendarEvent]
    /// Yarının ilk ``tomorrowLimit`` saatli olayı (`next` hariç).
    public let tomorrow: [CalendarEvent]

    public init(events: [CalendarEvent], now: Date, calendar: Calendar = .current) {
        self.now = now
        let startOfToday = calendar.startOfDay(for: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? startOfToday.addingTimeInterval(86_400)
        let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: startOfToday) ?? startOfToday.addingTimeInterval(2 * 86_400)

        let sorted = events.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        let timed = sorted.filter { !$0.isAllDay && $0.end > now }

        let ongoing = timed.filter { $0.isOngoing(at: now) }
        let next = ongoing.last ?? timed.first { $0.start > now && $0.start < endOfTomorrow }
        self.next = next

        today = timed.filter { $0.id != next?.id && $0.start < startOfTomorrow }
        tomorrow = Array(
            timed
                .filter { $0.id != next?.id && $0.start >= startOfTomorrow && $0.start < endOfTomorrow }
                .prefix(Self.tomorrowLimit)
        )
        todayAllDay = sorted.filter { $0.isAllDay && $0.start < startOfTomorrow && $0.end > startOfToday }
    }

    /// Gösterilecek hiçbir şey yok mu?
    public var isEmpty: Bool {
        next == nil && today.isEmpty && todayAllDay.isEmpty && tomorrow.isEmpty
    }

    /// Sıradaki olaya kalan süre (saniye); sürüyorsa ya da yoksa `nil`.
    public var secondsUntilNext: TimeInterval? {
        guard let next, !next.isOngoing(at: now) else { return nil }
        return next.start.timeIntervalSince(now)
    }
}

// MARK: - Biçimlendirme

/// Takvim metinleri — arayüz dilinde, saat biçimi bölgeye göre.
nonisolated public enum CalendarFormatting {
    public static let locale = AppLocale.current

    /// Peek şeridinde rozet ancak bu kadar yakın olaylar için görünür.
    public static let peekHorizon: TimeInterval = 12 * 3600

    /// "Yaklaşıyor" vurgusu (turuncu) bu eşikten itibaren.
    public static let soonThreshold: TimeInterval = 5 * 60

    /// "09:30"
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        // 12 saatlik bölgede ÖÖ/ÖS yazılmazsa 09:30 ile 21:30 ayırt edilemez.
        let uses24Hours = [.zeroToTwentyThree, .oneToTwentyFour].contains(locale.hourCycle)
        style = uses24Hours
            ? style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
            : style.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits)
        return date.formatted(style)
    }

    /// "09:30–10:00"
    public static func range(_ event: CalendarEvent, calendar: Calendar = .current) -> String {
        guard !event.isAllDay else { return String(localized: "All day") }
        return "\(time(event.start, calendar: calendar))–\(time(event.end, calendar: calendar))"
    }

    /// Panel alt başlığı: "21 Eylül Pazartesi".
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .day().month(.wide).weekday(.wide)
        return date.formatted(style)
    }

    /// Kısa göreli süre: "1 dk", "15 dk", "2 sa", "2 sa 5 dk". Dakika yukarı yuvarlanır.
    public static func shortRelative(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        guard minutes >= 60 else { return String(localized: "\(minutes) min") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? String(localized: "\(hours) h") : String(localized: "\(hours) h \(rest) min")
    }

    /// Peek rozeti: "15 dk · Standup", sürüyorsa "şimdi · Standup". Olay çok
    /// uzaktaysa (``peekHorizon``) ya da yoksa `nil` — sade şerit.
    public static func peekLabel(for agenda: CalendarAgenda) -> String? {
        guard let next = agenda.next else { return nil }
        if next.isOngoing(at: agenda.now) { return String(localized: "now · \(next.title)") }
        guard let seconds = agenda.secondsUntilNext, seconds <= peekHorizon else { return nil }
        return "\(shortRelative(seconds)) · \(next.title)"
    }

    /// Canlı geri sayım: "14:32" ya da "1:14:32".
    public static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// VoiceOver için: "1 saat 14 dakika 32 saniye".
    public static func spokenDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append(String(localized: "\(hours) hours")) }
        if minutes > 0 { parts.append(String(localized: "\(minutes) minutes")) }
        if hours == 0 { parts.append(String(localized: "\(secs) seconds")) }
        return parts.joined(separator: " ")
    }
}
