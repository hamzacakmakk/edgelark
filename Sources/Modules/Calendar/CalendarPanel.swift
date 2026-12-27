import SwiftUI

// MARK: - Peek

/// Kapalıyken kenardaki ipucu: sıradaki olay yoksa (ya da çok uzaktaysa) sade şerit;
/// varsa "15 dk · Standup". Beş dakika kala turuncu, sürerken accent.
struct CalendarPeekView: View {
    let module: CalendarModule

    var body: some View {
        let agenda = module.agenda
        Group {
            if let label = CalendarFormatting.peekLabel(for: agenda) {
                let tint = Self.tint(for: agenda)
                PeekStripLayout(edge: module.hostEdge, tint: tint) {
                    Image(systemName: module.symbolName)
                        .symbolRenderingMode(.hierarchical)
                        .font(.edgelarkCaption)
                        .foregroundStyle(.secondary)
                    Text(label)
                        .font(.edgelarkCaption.monospacedDigit())
                        .foregroundStyle(tint == .secondary ? AnyShapeStyle(.primary) : AnyShapeStyle(tint))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: Metrics.grid * 20, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                PeekStrip(edge: module.hostEdge, symbol: module.symbolName)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Sürüyor → accent; beş dakikadan az kaldı → turuncu; aksi hâlde ikincil.
    static func tint(for agenda: CalendarAgenda) -> Color {
        guard let next = agenda.next else { return .secondary }
        if next.isOngoing(at: agenda.now) { return .accentColor }
        if let seconds = agenda.secondsUntilNext, seconds <= CalendarFormatting.soonThreshold { return .orange }
        return .secondary
    }
}

// MARK: - Boş durum

/// Takvim panelinin boş gün metinleri.
///
/// "Bugün toplantı yok" tek başına kullanıcıya hiçbir şey söylemiyordu: gün
/// bitti mi, yarın ne var, Edgelark hâlâ bakıyor mu? Üçünün cevabı da elimizdeki
/// olaylarda duruyor — gündem yalnız *kalan* olayları taşıdığı için karar
/// ham olay listesinden verilir.
nonisolated public enum CalendarEmptyState {
    /// Gündemde gösterilecek hiçbir şey kalmadı.
    /// - Parameters:
    ///   - events: Bugün 00:00 – yarından sonra 00:00 arası çekilmiş olaylar.
    ///   - now: Şimdiki an.
    ///   - calendar: Gün sınırlarını çizen takvim.
    ///   - isWatching: ``CalendarModule/isWatching`` — zamanlayıcı ve değişiklik
    ///     akışı ayakta mı?
    public static func day(
        events: [CalendarEvent],
        now: Date,
        calendar: Calendar = .current,
        isWatching: Bool
    ) -> EdgelarkEmptyStateContent {
        let startOfToday = calendar.startOfDay(for: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday)
            ?? startOfToday.addingTimeInterval(86_400)
        let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: startOfToday)
            ?? startOfToday.addingTimeInterval(2 * 86_400)

        let finishedToday = events.filter {
            !$0.isAllDay && $0.start >= startOfToday && $0.start < startOfTomorrow && $0.end <= now
        }
        let tomorrow = events
            .filter { $0.start >= startOfTomorrow && $0.start < endOfTomorrow }
            .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        let tomorrowTimed = tomorrow.filter { !$0.isAllDay }

        return EdgelarkEmptyStateContent(
            title: finishedToday.isEmpty
                ? String(localized: "No meetings today")
                : String(localized: "Done with meetings for today"),
            symbol: "calendar",
            description: tomorrowDescription(timed: tomorrowTimed, all: tomorrow, calendar: calendar),
            status: isWatching
                ? EdgelarkEmptyStateStatus(String(localized: "Watching your calendar"), isLive: true)
                : EdgelarkEmptyStateStatus(String(localized: "Not watching your calendar"), isLive: false)
        )
    }

    /// Yarın satırı: saatli olay varsa ilkinin saati ve adı, yoksa tüm gün olayı,
    /// o da yoksa dürüstçe "yarın da boş".
    private static func tomorrowDescription(
        timed: [CalendarEvent],
        all: [CalendarEvent],
        calendar: Calendar
    ) -> String {
        if let first = timed.first {
            let time = CalendarFormatting.time(first.start, calendar: calendar)
            guard timed.count > 1 else {
                return String(localized: "One meeting tomorrow: \(time) \(first.title).")
            }
            return String(localized: "\(timed.count) meetings tomorrow; the first is \(time) \(first.title).")
        }
        if let allDay = all.first {
            return String(localized: "All day tomorrow: \(allDay.title).")
        }
        return String(localized: "Tomorrow is clear too.")
    }
}

// MARK: - Panel

/// Panel: izin durumuna göre gerekçe / reddedildi / boş / gündem.
struct CalendarPanelView: View {
    let module: CalendarModule

    var body: some View {
        PanelChrome(
            title: module.title,
            symbol: module.symbolName,
            subtitle: CalendarFormatting.day(module.now, calendar: module.calendar)
        ) {
            Group {
                switch module.authorization {
                case .denied:
                    DeniedState(module: module)
                case .notDetermined:
                    PermissionRationale(module: module)
                case .granted:
                    let agenda = module.agenda
                    if agenda.isEmpty {
                        EdgelarkEmptyState(CalendarEmptyState.day(
                            events: module.events,
                            now: module.now,
                            calendar: module.calendar,
                            isWatching: module.isWatching
                        )) {
                            Button("Open Calendar") { module.openCalendarApp() }
                                .accessibilityLabel("Open the Calendar app")
                        }
                    } else {
                        AgendaContent(module: module, agenda: agenda)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: İzin

/// İzin henüz verilmedi: neden istendiğini anlatır. Sistem diyaloğu bu metin
/// görünürken açılır (`PLAN.md` bölüm 5, madde 10).
private struct PermissionRationale: View {
    let module: CalendarModule

    var body: some View {
        EdgelarkEmptyState(
            String(localized: "Calendar access"),
            symbol: "calendar.badge.clock",
            description: String(localized: "Edgelark reads your calendars to show your next meeting and its join link. Nothing leaves this Mac.")
        ) {
            if !module.isRequestingAccess {
                Button("Allow") { module.requestAccessAgain() }
                    .accessibilityLabel("Allow calendar access")
            }
        }
    }
}

/// İzin reddedildi: Sistem Ayarları › Gizlilik › Takvimler'e götürür.
private struct DeniedState: View {
    let module: CalendarModule

    var body: some View {
        EdgelarkEmptyState(
            String(localized: "Calendar access is off"),
            symbol: "calendar.badge.exclamationmark",
            description: String(localized: "Turn on full access for Edgelark in System Settings › Privacy & Security › Calendars.")
        ) {
            Button("Open System Settings") { module.openPrivacySettings() }
                .accessibilityLabel("Open calendar permission in System Settings")
        }
    }
}

// MARK: Gündem

/// Sıradaki olay kartı + BUGÜN + YARIN.
private struct AgendaContent: View {
    let module: CalendarModule
    let agenda: CalendarAgenda

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.grid) {
            if let next = agenda.next {
                NextEventCard(module: module, event: next)
            }
            if hasList {
                HuggingScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !agenda.todayAllDay.isEmpty || !agenda.today.isEmpty {
                            EdgelarkSectionHeader(String(localized: "Today")) {
                                EdgelarkBadge("\(agenda.todayAllDay.count + agenda.today.count)")
                            }
                            ForEach(agenda.todayAllDay) { event in
                                EventRow(module: module, event: event)
                            }
                            ForEach(agenda.today) { event in
                                EventRow(module: module, event: event)
                            }
                        }
                        if !agenda.tomorrow.isEmpty {
                            EdgelarkSectionHeader(String(localized: "Tomorrow"))
                            ForEach(agenda.tomorrow) { event in
                                EventRow(module: module, event: event)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Vurgulu satırın zemini için yanlarda pay; dışarıdaki eksi
                    // dolgu hizayı kart ile aynı tutar.
                    .padding(.horizontal, Metrics.grid / 2)
                }
                .padding(.horizontal, -Metrics.grid / 2)
            }
        }
    }

    private var hasList: Bool {
        !agenda.todayAllDay.isEmpty || !agenda.today.isEmpty || !agenda.tomorrow.isEmpty
    }
}

/// En üstteki olay: ad, saat aralığı, canlı geri sayım, Katıl + Takvim'de aç.
private struct NextEventCard: View {
    let module: CalendarModule
    let event: CalendarEvent

    var body: some View {
        let highlighted = module.isHighlighted(event)
        let link = event.meetingLink
        VStack(alignment: .leading, spacing: Metrics.grid / 2) {
            HStack(alignment: .firstTextBaseline, spacing: Metrics.grid) {
                CalendarDot(color: event.calendarColor)
                Text(event.title)
                    .font(.edgelarkRowTitle.weight(.semibold))
                    .foregroundStyle(highlighted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityTitle(highlighted: highlighted))

            HStack(spacing: Metrics.grid) {
                Text(timeText)
                    .font(.edgelarkMono)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel("Time")
                    .accessibilityValue(timeText)
                Spacer(minLength: Metrics.grid)
                Countdown(event: event)
            }

            HStack(spacing: Metrics.grid * 1.5) {
                Button("Open in Calendar") { module.openInCalendar(event) }
                    .accessibilityLabel("Open \(event.title) in Calendar")
                Spacer(minLength: 0)
                if let link {
                    Button {
                        module.join(event)
                    } label: {
                        Label("Join", systemImage: "video")
                            .labelStyle(.titleAndIcon)
                    }
                    .edgelarkPrimaryAction()
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(link.service == .web
                        ? String(localized: "Join the meeting")
                        : String(localized: "Join the \(link.service.displayName) meeting"))
                    .accessibilityHint(event.title)
                }
            }
            .buttonStyle(.borderless)
            .font(.edgelarkRowTitle)
            .padding(.top, Metrics.grid / 2)
        }
        .padding(Metrics.grid + Metrics.grid / 2)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                .fill(highlighted ? AnyShapeStyle(Color.accentColor.opacity(0.12)) : AnyShapeStyle(.fill.quaternary))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Next event")
    }

    /// Bugünse yalnız saat aralığı; yarınsa "yarın 09:30–10:00".
    private var timeText: String {
        let range = CalendarFormatting.range(event, calendar: module.calendar)
        return module.calendar.isDate(event.start, inSameDayAs: module.now) ? range : String(localized: "tomorrow \(range)")
    }

    private func accessibilityTitle(highlighted: Bool) -> String {
        highlighted ? String(localized: "\(event.title), related to the active project") : event.title
    }
}

/// Saniye saniye geri sayım: başlamadıysa başlangıca, sürüyorsa bitişe.
private struct Countdown: View {
    let event: CalendarEvent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let ongoing = event.isOngoing(at: context.date)
            let remaining = (ongoing ? event.end : event.start).timeIntervalSince(context.date)
            let soon = !ongoing && remaining <= CalendarFormatting.soonThreshold
            HStack(spacing: Metrics.grid / 2) {
                Text(ongoing ? String(localized: "until it ends") : String(localized: "until it starts"))
                    .font(.edgelarkCaption)
                    .foregroundStyle(.secondary)
                Text(CalendarFormatting.countdown(remaining))
                    .font(.edgelarkMono.weight(.semibold))
                    .foregroundStyle(ongoing ? AnyShapeStyle(Color.accentColor)
                                     : soon ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.primary))
            }
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ongoing ? String(localized: "Time until it ends") : String(localized: "Time until it starts"))
            .accessibilityValue(CalendarFormatting.spokenDuration(remaining))
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}

/// BUGÜN / YARIN satırı: takvim rengi nokta + ad + mono saat. Proje adı geçen
/// olaylar accent zeminle vurgulanır.
private struct EventRow: View {
    let module: CalendarModule
    let event: CalendarEvent

    var body: some View {
        let highlighted = module.isHighlighted(event)
        HStack(spacing: Metrics.grid) {
            CalendarDot(color: event.calendarColor)
            EdgelarkRow(event.title) {
                Text(event.isAllDay ? String(localized: "all day") : CalendarFormatting.time(event.start, calendar: module.calendar))
                    .font(.edgelarkMono)
                    .lineLimit(1)
            }
        }
        // Vurgu zemini satırın dışına taşar; nokta ve metin diğer satırlarla hizalı kalır.
        .background(
            RoundedRectangle(cornerRadius: Metrics.cornerInner / 2, style: .continuous)
                .fill(highlighted ? Color.accentColor.opacity(0.12) : Color.clear)
                .padding(.horizontal, -Metrics.grid / 2)
        )
        .accessibilityElement(children: .combine)
        .accessibilityHint(highlighted ? String(localized: "Related to the active project") : "")
    }
}

/// Takvimin rengi: 6 pt nokta. Renk bilinmiyorsa ikincil.
private struct CalendarDot: View {
    let color: CalendarColor?

    var body: some View {
        Circle()
            .fill(color.map { Color(.sRGB, red: $0.red, green: $0.green, blue: $0.blue) } ?? Color.secondary)
            .frame(width: Metrics.peekThickness, height: Metrics.peekThickness)
            .accessibilityHidden(true)
    }
}
