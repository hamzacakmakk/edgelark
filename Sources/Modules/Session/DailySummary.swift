import Foundation

/// Bir projenin gün içindeki toplam odak süresi.
nonisolated public struct ProjectFocus: Hashable, Sendable, Identifiable {
    /// `Project.id`; proje çözümlenememiş oturumlar için `nil`.
    public var projectID: String?
    /// Gösterilen ad; proje yoksa "Genel".
    public var projectName: String
    public var focusDuration: TimeInterval
    public var sessionCount: Int

    public var id: String { projectID ?? "—" }

    public init(projectID: String?, projectName: String, focusDuration: TimeInterval, sessionCount: Int) {
        self.projectID = projectID
        self.projectName = projectName
        self.focusDuration = focusDuration
        self.sessionCount = sessionCount
    }
}

/// Bir günün oturumlarından türetilen özet. Faz 6'daki "Günün Özeti" kartının
/// veri modeli; burada yalnız model ve saf hesap vardır, görünüm yoktur.
nonisolated public struct DailySummary: Hashable, Sendable {
    /// Özetlenen gün (günün başlangıcı).
    public var day: Date
    /// Gün içindeki oturum sayısı.
    public var sessionCount: Int
    /// Toplam odak süresi — duraklamalar hariç.
    public var totalFocus: TimeInterval
    /// Proje başına dağılım, en uzundan en kısaya.
    public var focusByProject: [ProjectFocus]
    /// Oturumlar sırasında atılan commit sayısı.
    public var commitCount: Int
    /// Oturumlar sırasında biten agent oturumu sayısı.
    public var agentSessionCount: Int
    /// En uzun oturumun kimliği; oturum yoksa `nil`.
    public var longestSessionID: UUID?
    /// En uzun oturumun süresi.
    public var longestSessionDuration: TimeInterval

    /// Proje çözümlenememiş oturumların dağılımda gösterildiği ad.
    public static let fallbackProjectName = String(localized: "General")

    public init(
        day: Date,
        sessionCount: Int = 0,
        totalFocus: TimeInterval = 0,
        focusByProject: [ProjectFocus] = [],
        commitCount: Int = 0,
        agentSessionCount: Int = 0,
        longestSessionID: UUID? = nil,
        longestSessionDuration: TimeInterval = 0
    ) {
        self.day = day
        self.sessionCount = sessionCount
        self.totalFocus = totalFocus
        self.focusByProject = focusByProject
        self.commitCount = commitCount
        self.agentSessionCount = agentSessionCount
        self.longestSessionID = longestSessionID
        self.longestSessionDuration = longestSessionDuration
    }

    /// Bir günün oturumlarından özet üretir. Saf fonksiyondur; disk okumaz.
    ///
    /// - Parameters:
    ///   - sessions: Günün oturumları. Hâlâ süren oturumlar `now`'a kadar sayılır.
    ///   - day: Özetin ait olduğu gün; `calendar.startOfDay` ile normalize edilir.
    ///   - now: Süren oturumlar için referans an.
    ///   - calendar: Gün sınırı için takvim.
    public static func make(
        from sessions: [WorkSession],
        day: Date,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> DailySummary {
        var summary = DailySummary(day: calendar.startOfDay(for: day))
        guard !sessions.isEmpty else { return summary }

        var byProject: [String?: ProjectFocus] = [:]
        var longest: (id: UUID, duration: TimeInterval)?

        for session in sessions {
            let focus = session.elapsed(at: now)
            summary.sessionCount += 1
            summary.totalFocus += focus
            summary.commitCount += session.commitCount
            summary.agentSessionCount += session.finishedAgentCount

            if longest == nil || focus > longest!.duration {
                longest = (session.id, focus)
            }

            let name = session.projectName.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackProjectName
            if var existing = byProject[session.projectID] {
                existing.focusDuration += focus
                existing.sessionCount += 1
                byProject[session.projectID] = existing
            } else {
                byProject[session.projectID] = ProjectFocus(
                    projectID: session.projectID,
                    projectName: name,
                    focusDuration: focus,
                    sessionCount: 1
                )
            }
        }

        summary.focusByProject = byProject.values.sorted {
            if $0.focusDuration != $1.focusDuration { return $0.focusDuration > $1.focusDuration }
            return $0.projectName.localizedStandardCompare($1.projectName) == .orderedAscending
        }
        summary.longestSessionID = longest?.id
        summary.longestSessionDuration = longest?.duration ?? 0
        return summary
    }

    /// Hiç oturum yok mu?
    public var isEmpty: Bool { sessionCount == 0 }
}
