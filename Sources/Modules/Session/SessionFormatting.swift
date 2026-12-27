import Foundation

/// Oturum modülünün metin biçimlendiricileri. Tümü Türkçe ve kısa.
nonisolated public enum SessionFormatting {
    /// Sayaç metni: `mm:ss`; bir saati geçince `h:mm:ss`.
    public static func clock(_ interval: TimeInterval) -> String {
        let total = Int(max(0, interval).rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Süreyi "42 sn" / "12 dk" / "2 sa 5 dk" biçiminde yazar.
    public static func duration(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        if seconds < 60 { return String(localized: "\(seconds) s") }
        let minutes = seconds / 60
        if minutes < 60 { return String(localized: "\(minutes) min") }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? String(localized: "\(hours) h") : String(localized: "\(hours) h \(rest) min")
    }

    /// VoiceOver için okunabilir süre: "25 dakika 4 saniye".
    public static func spokenDuration(_ interval: TimeInterval) -> String {
        let total = Int(max(0, interval))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append(String(localized: "\(hours) hours")) }
        if minutes > 0 || hours > 0 { parts.append(String(localized: "\(minutes) minutes")) }
        parts.append(String(localized: "\(seconds) seconds"))
        return parts.joined(separator: " ")
    }

    /// Süre seçicideki etiket: "25 dk", "90 dk", açık uçlu için "∞".
    public static func plannedLabel(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "∞" }
        return String(localized: "\(minutes) min")
    }

    /// Bir oturumun "Notlara ekle" için markdown özeti.
    ///
    /// Başlık satırı + kısa maddeler. Zaman aralığı ve süre, commit ve agent sayısı;
    /// commit konuları varsa alt madde olarak listelenir. Not dosyası kullanıcıya ait
    /// olduğu için biçim düz ve okunabilir tutulur, Edgelark'a özel işaret yoktur.
    public static func markdownSummary(
        for session: WorkSession,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = AppLocale.current
    ) -> String {
        let end = session.endedAt ?? now
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "d MMM yyyy"
        let day = formatter.string(from: session.startedAt)
        formatter.dateFormat = "HH:mm"
        let range = "\(formatter.string(from: session.startedAt))–\(formatter.string(from: end))"

        var lines: [String] = []
        lines.append(String(localized: "## Session — \(day) \(range) · \(duration(session.elapsed(at: now)))"))
        if let project = session.projectName, !project.isEmpty {
            lines.append(String(localized: "- Project: \(project)"))
        }
        if let planned = session.plannedDuration {
            lines.append(String(localized: "- Planned: \(duration(planned))"))
        }
        lines.append(String(localized: "- Commits: \(session.commitCount)"))
        lines.append(String(localized: "- Finished agents: \(session.finishedAgentCount)"))

        let commits = session.events.compactMap { event -> String? in
            if case let .commit(subject) = event.kind { return subject }
            return nil
        }
        if !commits.isEmpty {
            lines.append(String(localized: "- Commit list:"))
            for subject in commits { lines.append("  - \(subject)") }
        }
        return lines.joined(separator: "\n")
    }
}
