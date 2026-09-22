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
                        .font(.perchCaption)
                        .foregroundStyle(.secondary)
                    Text(label)
                        .font(.perchCaption.monospacedDigit())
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
/// bitti mi, yarın ne var, Perch hâlâ bakıyor mu? Üçünün cevabı da elimizdeki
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
    ) -> PerchEmptyStateContent {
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

        return PerchEmptyStateContent(
            title: finishedToday.isEmpty
                ? String(localized: "Bugün toplantı yok")
                : String(localized: "Bugünkü toplantılar bitti"),
            symbol: "calendar",
            description: tomorrowDescription(timed: tomorrowTimed, all: tomorrow, calendar: calendar),
            status: isWatching
                ? PerchEmptyStateStatus(String(localized: "Takvimi izliyor"), isLive: true)
                : PerchEmptyStateStatus(String(localized: "Takvim izlenmiyor"), isLive: false)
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
                return String(localized: "Yarın tek toplantı: \(time) \(first.title).")
            }
            return String(localized: "Yarın \(timed.count) toplantı var; ilki \(time) \(first.title).")
        }
        if let allDay = all.first {
            return String(localized: "Yarın tüm gün: \(allDay.title).")
        }
        return String(localized: "Yarın da boş.")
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
                        PerchEmptyState(CalendarEmptyState.day(
                            events: module.events,
                            now: module.now,
                            calendar: module.calendar,
                            isWatching: module.isWatching
                        )) {
                            Button("Takvim'i aç") { module.openCalendarApp() }
                                .accessibilityLabel("Takvim uygulamasını aç")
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
        PerchEmptyState(
            "Takvimine erişim",
            symbol: "calendar.badge.clock",
            description: "Sıradaki toplantını ve katılma bağlantısını göstermek için Perch takvimlerini okur. Veriler bu Mac'ten çıkmaz."
        ) {
            if !module.isRequestingAccess {
                Button("İzin ver") { module.requestAccessAgain() }
                    .accessibilityLabel("Takvim erişimine izin ver")
            }
        }
    }
}

/// İzin reddedildi: Sistem Ayarları › Gizlilik › Takvimler'e götürür.
private struct DeniedState: View {
    let module: CalendarModule

    var body: some View {
        PerchEmptyState(
            "Takvim erişimi kapalı",
            symbol: "calendar.badge.exclamationmark",
            description: "Sistem Ayarları › Gizlilik ve Güvenlik › Takvimler altında Perch için tam erişimi aç."
        ) {
            Button("Sistem Ayarları'nı Aç") { module.openPrivacySettings() }
                .accessibilityLabel("Sistem Ayarları'nda takvim iznini aç")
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
                            PerchSectionHeader("Bugün") {
                                PerchBadge("\(agenda.todayAllDay.count + agenda.today.count)")
                            }
                            ForEach(agenda.todayAllDay) { event in
                                EventRow(module: module, event: event)
                            }
                            ForEach(agenda.today) { event in
                                EventRow(module: module, event: event)
                            }
                        }
                        if !agenda.tomorrow.isEmpty {
                            PerchSectionHeader("Yarın")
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
                    .font(.perchRowTitle.weight(.semibold))
                    .foregroundStyle(highlighted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityTitle(highlighted: highlighted))

            HStack(spacing: Metrics.grid) {
                Text(timeText)
                    .font(.perchMono)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityLabel("Saat")
                    .accessibilityValue(timeText)
                Spacer(minLength: Metrics.grid)
                Countdown(event: event)
            }

            HStack(spacing: Metrics.grid * 1.5) {
                Button("Takvim'de aç") { module.openInCalendar(event) }
                    .accessibilityLabel("\(event.title) olayını Takvim'de aç")
                Spacer(minLength: 0)
                if let link {
                    Button {
                        module.join(event)
                    } label: {
                        Label("Katıl", systemImage: "video")
                            .labelStyle(.titleAndIcon)
                    }
                    .perchPrimaryAction()
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(link.service == .web
                        ? "Toplantıya katıl"
                        : "\(link.service.displayName) toplantısına katıl")
                    .accessibilityHint(event.title)
                }
            }
            .buttonStyle(.borderless)
            .font(.perchRowTitle)
            .padding(.top, Metrics.grid / 2)
        }
        .padding(Metrics.grid + Metrics.grid / 2)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                .fill(highlighted ? AnyShapeStyle(Color.accentColor.opacity(0.12)) : AnyShapeStyle(.fill.quaternary))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sıradaki olay")
    }

    /// Bugünse yalnız saat aralığı; yarınsa "yarın 09:30–10:00".
    private var timeText: String {
        let range = CalendarFormatting.range(event, calendar: module.calendar)
        return module.calendar.isDate(event.start, inSameDayAs: module.now) ? range : "yarın \(range)"
    }

    private func accessibilityTitle(highlighted: Bool) -> String {
        highlighted ? "\(event.title), aktif projeyle ilgili" : event.title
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
                Text(ongoing ? "bitmesine" : "başlamasına")
                    .font(.perchCaption)
                    .foregroundStyle(.secondary)
                Text(CalendarFormatting.countdown(remaining))
                    .font(.perchMono.weight(.semibold))
                    .foregroundStyle(ongoing ? AnyShapeStyle(Color.accentColor)
                                     : soon ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.primary))
            }
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ongoing ? "Bitmesine kalan süre" : "Başlamasına kalan süre")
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
            PerchRow(event.title) {
                Text(event.isAllDay ? "tüm gün" : CalendarFormatting.time(event.start, calendar: module.calendar))
                    .font(.perchMono)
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
        .accessibilityHint(highlighted ? "Aktif projeyle ilgili" : "")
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
