import Foundation

// MARK: - Bitiş nedeni

/// Bir çalışma oturumunun nasıl bittiği.
nonisolated public enum SessionEndReason: String, Codable, Sendable, CaseIterable {
    /// Planlanan süre dolduktan sonra kullanıcı bitirdi.
    case completed
    /// Kullanıcı süre dolmadan kendi bitirdi.
    case manual
    /// Uygulama kapanmış/çökmüş, oturum yarım kalmış; açılışta "Bitir" seçildi.
    case abandoned

    /// Olay akışında ve özet kartında gösterilen Türkçe ad.
    public var localizedName: String {
        switch self {
        case .completed: String(localized: "completed")
        case .manual: String(localized: "ended by hand")
        case .abandoned: String(localized: "left unfinished")
        }
    }
}

// MARK: - Olay türü

/// Oturum sırasında kaydedilen olayların türü. Her olay ``SessionEvent`` içinde
/// zaman damgasıyla saklanır; süre hesabı bu damgalardan yapılır, zamanlayıcıdan değil.
nonisolated public enum SessionEventKind: Codable, Hashable, Sendable {
    /// Oturum başladı.
    case started
    /// Kullanıcı duraklattı; süre saymaz.
    case paused
    /// Kullanıcı devam etti; süre yeniden sayar.
    case resumed
    /// Bir agent oturumu bitti (`.edgelarkAgentSessionDidFinish`, durum `finished`).
    case agentFinished(providerID: String, title: String)
    /// Bir agent kullanıcıdan girdi bekliyor (`.edgelarkAgentSessionDidFinish`, durum `waitingForInput`).
    case agentWaiting(providerID: String, title: String)
    /// Aktif projede yeni bir commit atıldı (`.git/logs/HEAD` izlemesi).
    case commit(subject: String)
    /// Notlar düzenlendi.
    case noteEdited
    /// Kullanıcı oturum sırasında başka bir projeye geçti. Oturum bitmez.
    case projectSwitched(projectID: String?, projectName: String?)
    /// Planlanan süre doldu. Otomatik bitirme yoktur; kullanıcı karar verir.
    case plannedDurationReached
    /// Oturum bitti.
    case ended(reason: SessionEndReason)

    /// Olay akışında gösterilen SF Symbol.
    public var symbolName: String {
        switch self {
        case .started, .resumed: "play.circle"
        case .paused: "pause.circle"
        case .agentFinished: "checkmark.circle"
        case .agentWaiting: "hand.raised"
        case .commit: "arrow.triangle.branch"
        case .noteEdited: "note.text"
        case .projectSwitched: "arrow.left.arrow.right"
        case .plannedDurationReached: "bell"
        case .ended: "stop.circle"
        }
    }

    /// Olay akışında gösterilen tek satırlık Türkçe açıklama.
    public var localizedDescription: String {
        switch self {
        case .started: String(localized: "Started")
        case .paused: String(localized: "Paused")
        case .resumed: String(localized: "Resumed")
        case let .agentFinished(_, title): String(localized: "\(title) finished")
        case let .agentWaiting(_, title): String(localized: "\(title) is waiting for input")
        case let .commit(subject): String(localized: "Commit: \(subject)")
        case .noteEdited: String(localized: "Note edited")
        case let .projectSwitched(_, name): String(localized: "Switched to project: \(name ?? "—")")
        case .plannedDurationReached: String(localized: "Planned time is up")
        case let .ended(reason): String(localized: "Ended — \(reason.localizedName)")
        }
    }

    /// Bu olay bir commit mi?
    public var isCommit: Bool {
        if case .commit = self { return true }
        return false
    }

    /// Bu olay biten bir agent oturumu mu?
    public var isAgentFinished: Bool {
        if case .agentFinished = self { return true }
        return false
    }
}

// MARK: - Olay

/// Zaman damgalı tek bir oturum olayı.
nonisolated public struct SessionEvent: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Olayın gerçekleştiği an.
    public var at: Date
    public var kind: SessionEventKind

    public init(id: UUID = UUID(), at: Date, kind: SessionEventKind) {
        self.id = id
        self.at = at
        self.kind = kind
    }
}

// MARK: - Oturum

/// Tek bir Deep Work oturumu.
///
/// Süre hesabı **yalnız** zaman damgalarından yapılır: `started`/`resumed` sayacı
/// açar, `paused`/`ended` kapatır. Böylece Mac uyusa, uygulama çökse ya da saat
/// ileri alınsa sayaç bozulmaz. Görünür sayaç için kullanılan zamanlayıcı sadece
/// ekranı tazeler, süreye katkısı yoktur.
nonisolated public struct WorkSession: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// `Project.id` (depo kökü). Proje çözümlenemediyse `nil`.
    public var projectID: String?
    /// Oturum başladığındaki proje adı.
    public var projectName: String?
    public var startedAt: Date
    /// Bitiş anı; sürüyorsa `nil`.
    public var endedAt: Date?
    /// Planlanan odak süresi; `nil` = açık uçlu.
    public var plannedDuration: TimeInterval?
    /// Zaman sırasına göre olaylar.
    public var events: [SessionEvent]
    /// Oturumun en son diske yazıldığı an. Kurtarmada, çökme ile yeniden açılış
    /// arasındaki boşluğu dürüstçe kesmek için kullanılır.
    public var lastActivityAt: Date

    public init(
        id: UUID = UUID(),
        projectID: String? = nil,
        projectName: String? = nil,
        startedAt: Date,
        endedAt: Date? = nil,
        plannedDuration: TimeInterval? = nil,
        events: [SessionEvent] = [],
        lastActivityAt: Date? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.projectName = projectName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.plannedDuration = plannedDuration
        self.events = events
        self.lastActivityAt = lastActivityAt ?? startedAt
    }

    /// Verilen anda, verilen proje için yeni bir oturum. `started` olayı eklenir.
    public static func begin(
        project: Project?,
        plannedDuration: TimeInterval?,
        at date: Date = .now
    ) -> WorkSession {
        WorkSession(
            projectID: project?.id,
            projectName: project?.name,
            startedAt: date,
            plannedDuration: plannedDuration,
            events: [SessionEvent(at: date, kind: .started)],
            lastActivityAt: date
        )
    }

    // MARK: Durum

    /// Oturum bitti mi?
    public var isEnded: Bool { endedAt != nil }

    /// Şu an duraklatılmış mı? Bitmiş oturum duraklatılmış sayılmaz.
    public var isPaused: Bool {
        guard !isEnded else { return false }
        for event in events.reversed() {
            switch event.kind {
            case .paused: return true
            case .resumed, .started, .ended: return false
            default: continue
            }
        }
        return false
    }

    /// Sayaç ilerliyor mu? (Başlamış, bitmemiş, duraklatılmamış.)
    public var isRunning: Bool { !isEnded && !isPaused }

    /// Planlanan süre doldu olayı kaydedilmiş mi?
    public var hasReachedPlannedDuration: Bool {
        events.contains { $0.kind == .plannedDurationReached }
    }

    // MARK: Süre

    /// Verilen ana kadar biriken **odak** süresi — duraklamalar sayılmaz.
    ///
    /// Bitmiş oturumda `now` yok sayılır, süre `endedAt`'e kadar hesaplanır.
    public func elapsed(at now: Date = .now) -> TimeInterval {
        var total: TimeInterval = 0
        var runningSince: Date? = startedAt

        for event in events.sorted(by: { $0.at < $1.at }) {
            switch event.kind {
            case .started, .resumed:
                if runningSince == nil { runningSince = event.at }
            case .paused, .ended:
                if let since = runningSince {
                    total += max(0, event.at.timeIntervalSince(since))
                    runningSince = nil
                }
            default:
                continue
            }
        }

        if let since = runningSince {
            let end = endedAt ?? now
            total += max(0, end.timeIntervalSince(since))
        }
        return total
    }

    /// Planlanan süreye oran (0...1). Açık uçlu oturumda `nil`.
    public func progress(at now: Date = .now) -> Double? {
        guard let plannedDuration, plannedDuration > 0 else { return nil }
        return min(1, max(0, elapsed(at: now) / plannedDuration))
    }

    /// Planlanan süreden kalan; dolmuşsa 0, açık uçlu oturumda `nil`.
    public func remaining(at now: Date = .now) -> TimeInterval? {
        guard let plannedDuration else { return nil }
        return max(0, plannedDuration - elapsed(at: now))
    }

    // MARK: Sayımlar

    /// Oturum boyunca atılan commit sayısı.
    public var commitCount: Int { events.count { $0.kind.isCommit } }

    /// Oturum boyunca biten agent oturumu sayısı.
    public var finishedAgentCount: Int { events.count { $0.kind.isAgentFinished } }

    /// Son `limit` olay, en yeniden eskiye. Olay akışı bunu gösterir.
    public func recentEvents(limit: Int = 5) -> [SessionEvent] {
        Array(events.sorted { $0.at > $1.at }.prefix(limit))
    }

    /// Bitiş nedeni; sürüyorsa `nil`.
    public var endReason: SessionEndReason? {
        for event in events.reversed() {
            if case let .ended(reason) = event.kind { return reason }
        }
        return nil
    }

    /// Kullanıcının şu an içinde olduğu proje: son `projectSwitched` olayı, yoksa
    /// oturumun başladığı proje.
    public var currentProjectID: String? {
        for event in events.reversed() {
            if case let .projectSwitched(id, _) = event.kind { return id }
        }
        return projectID
    }

    /// `currentProjectID`'nin görünen adı.
    public var currentProjectName: String? {
        for event in events.reversed() {
            if case let .projectSwitched(_, name) = event.kind { return name }
        }
        return projectName
    }

    // MARK: Değişiklikler

    /// Olay ekler ve `lastActivityAt`'i günceller. Yazma yolu tek buradan geçer.
    public mutating func record(_ kind: SessionEventKind, at date: Date = .now) {
        events.append(SessionEvent(at: date, kind: kind))
        lastActivityAt = max(lastActivityAt, date)
    }

    /// Oturumu bitirir: `ended` olayı eklenir, `endedAt` set edilir.
    public mutating func end(reason: SessionEndReason, at date: Date = .now) {
        guard !isEnded else { return }
        record(.ended(reason: reason), at: date)
        endedAt = date
    }
}
