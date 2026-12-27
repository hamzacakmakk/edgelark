import Foundation
import Testing
import XCTest

@testable import Edgelark

// MARK: - Yardımcılar

/// Test süresince yaşayan geçici klasör; kapsam bitince silinir.
/// `nonisolated`: XCTest'in nonisolated test metotlarından da kurulabilsin.
private nonisolated final class SessionTemporaryDirectory {
    let url: URL

    init() throws {
        url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: "edgelark-session-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

private nonisolated func date(_ seconds: TimeInterval) -> Date {
    Date(timeIntervalSince1970: 1_758_412_800 + seconds) // 2025-09-21 00:00:00 UTC + s
}

private nonisolated var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

// MARK: - Süre hesabı

@Suite("Oturum süresi — zaman damgalarından")
struct WorkSessionDurationTests {
    @Test("Duraklatma süreye sayılmaz")
    func pausesAreExcluded() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        session.record(.paused, at: date(600))      // 10 dk çalıştı
        session.record(.resumed, at: date(900))     // 5 dk duraklattı
        #expect(session.elapsed(at: date(1200)) == 900) // 10 + 5 dk
        #expect(session.isRunning)
    }

    @Test("Duraklatılmışken sayaç ilerlemez")
    func pausedDoesNotAccumulate() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        session.record(.paused, at: date(300))
        #expect(session.isPaused)
        #expect(session.elapsed(at: date(3000)) == 300)
    }

    @Test("Bitmiş oturumda now yok sayılır")
    func endedIgnoresNow() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        session.record(.paused, at: date(100))
        session.record(.resumed, at: date(200))
        session.end(reason: .manual, at: date(500))
        #expect(session.isEnded)
        #expect(!session.isPaused)
        #expect(session.endReason == .manual)
        #expect(session.elapsed(at: date(99_999)) == 400)
    }

    @Test("Art arda iki paused / iki resumed çift sayılmaz")
    func duplicateTransitionsAreIdempotent() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        session.record(.paused, at: date(100))
        session.record(.paused, at: date(150))
        session.record(.resumed, at: date(200))
        session.record(.resumed, at: date(250))
        #expect(session.elapsed(at: date(300)) == 200)
    }

    @Test("Olaylar sırasız gelse de sıralanır")
    func unorderedEventsAreSorted() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        session.events.append(SessionEvent(at: date(200), kind: .resumed))
        session.events.append(SessionEvent(at: date(100), kind: .paused))
        #expect(session.elapsed(at: date(300)) == 200)
    }

    @Test("Diğer olaylar (commit, agent) süreyi etkilemez")
    func activityEventsDoNotAffectDuration() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        session.record(.commit(subject: "a"), at: date(50))
        session.record(.agentFinished(providerID: "claude-code", title: "x"), at: date(60))
        session.record(.noteEdited, at: date(70))
        #expect(session.elapsed(at: date(100)) == 100)
        #expect(session.commitCount == 1)
        #expect(session.finishedAgentCount == 1)
    }

    @Test("Planlanan süre: ilerleme ve kalan")
    func plannedProgress() {
        var session = WorkSession.begin(project: nil, plannedDuration: 1500, at: date(0))
        #expect(session.progress(at: date(750)) == 0.5)
        #expect(session.remaining(at: date(750)) == 750)
        #expect(session.progress(at: date(9000)) == 1)
        #expect(session.remaining(at: date(9000)) == 0)
        #expect(!session.hasReachedPlannedDuration)
        session.record(.plannedDurationReached, at: date(1500))
        #expect(session.hasReachedPlannedDuration)

        let open = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        #expect(open.progress(at: date(10)) == nil)
        #expect(open.remaining(at: date(10)) == nil)
    }

    @Test("Proje geçişi: güncel proje son switched olayından okunur")
    func currentProjectFollowsSwitches() {
        let project = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        var session = WorkSession.begin(project: project, plannedDuration: nil, at: date(0))
        #expect(session.currentProjectID == project.id)
        session.record(.projectSwitched(projectID: "/tmp/matchcut", projectName: "matchcut"), at: date(10))
        #expect(session.currentProjectID == "/tmp/matchcut")
        #expect(session.currentProjectName == "matchcut")
        #expect(session.projectID == project.id, "başlangıç projesi değişmez")
    }

    @Test("Son olaylar en yeniden eskiye, en fazla limit kadar")
    func recentEventsAreNewestFirst() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        for index in 1...8 {
            session.record(.commit(subject: "c\(index)"), at: date(TimeInterval(index)))
        }
        let recent = session.recentEvents(limit: 5)
        #expect(recent.count == 5)
        #expect(recent.first?.kind == .commit(subject: "c8"))
        #expect(recent.last?.kind == .commit(subject: "c4"))
    }

    @Test("record lastActivityAt'i ileri taşır, geri almaz")
    func lastActivityMovesForward() {
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(100))
        session.record(.commit(subject: "x"), at: date(500))
        #expect(session.lastActivityAt == date(500))
        session.record(.paused, at: date(400))
        #expect(session.lastActivityAt == date(500))
    }
}

// MARK: - Biçimlendirme

@Suite("Oturum biçimlendirme")
struct SessionFormattingTests {
    @Test("Sayaç mm:ss, bir saatten sonra h:mm:ss")
    func clock() {
        #expect(SessionFormatting.clock(0) == "00:00")
        #expect(SessionFormatting.clock(65) == "01:05")
        #expect(SessionFormatting.clock(1499.9) == "24:59")
        #expect(SessionFormatting.clock(3600) == "1:00:00")
        #expect(SessionFormatting.clock(-5) == "00:00")
    }

    @Test("Süre metni")
    func duration() {
        #expect(SessionFormatting.duration(42) == "42 sn")
        #expect(SessionFormatting.duration(720) == "12 dk")
        #expect(SessionFormatting.duration(7500) == "2 sa 5 dk")
        #expect(SessionFormatting.duration(7200) == "2 sa")
    }

    @Test("Planlanan süre etiketi")
    func plannedLabel() {
        #expect(SessionFormatting.plannedLabel(25) == "25 dk")
        #expect(SessionFormatting.plannedLabel(nil) == "∞")
        #expect(SessionFormatting.plannedLabel(0) == "∞")
    }

    @Test("Markdown özeti başlık, proje ve sayımları içerir")
    func markdownSummary() {
        let project = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        var session = WorkSession.begin(project: project, plannedDuration: 1500, at: date(0))
        session.record(.commit(subject: "Faz 4: oturum"), at: date(300))
        session.record(.agentFinished(providerID: "claude-code", title: "edgelark"), at: date(400))
        session.end(reason: .completed, at: date(1500))

        let text = SessionFormatting.markdownSummary(for: session, calendar: utcCalendar)
        #expect(text.hasPrefix("## Oturum — "))
        #expect(text.contains("25 dk"))
        #expect(text.contains("- Proje: edgelark"))
        #expect(text.contains("- Commit: 1"))
        #expect(text.contains("- Biten agent: 1"))
        #expect(text.contains("  - Faz 4: oturum"))
    }
}

// MARK: - Kodlama

@Suite("Oturum JSON")
struct WorkSessionCodableTests {
    @Test("Tüm olay türleri gidip gelir")
    func roundTrip() throws {
        var session = WorkSession.begin(
            project: Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark"),
            plannedDuration: 3000,
            at: date(0)
        )
        session.record(.paused, at: date(1))
        session.record(.resumed, at: date(2))
        session.record(.agentFinished(providerID: "claude-code", title: "a"), at: date(3))
        session.record(.agentWaiting(providerID: "codex", title: "b"), at: date(4))
        session.record(.commit(subject: "c"), at: date(5))
        session.record(.noteEdited, at: date(6))
        session.record(.projectSwitched(projectID: "/x", projectName: "x"), at: date(7))
        session.record(.plannedDurationReached, at: date(8))
        session.end(reason: .completed, at: date(9))

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = try encoder.encode(session)
        let decoded = try decoder.decode(WorkSession.self, from: data)
        #expect(decoded == session)
        #expect(decoded.events.count == 10)
    }
}

// MARK: - Store

@Suite("SessionStore disk katmanı")
struct SessionStoreTests {
    @Test("active.json yazılır, okunur, silinir")
    func activeRoundTrip() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        #expect(try await store.loadActive() == nil)

        var session = WorkSession.begin(project: nil, plannedDuration: 1500, at: date(0))
        session.record(.commit(subject: "ilk"), at: date(10))
        try await store.saveActive(session)

        let loaded = try await store.loadActive()
        #expect(loaded == session)
        #expect(FileManager.default.fileExists(atPath: directory.url.appending(path: "active.json").path))

        try await store.clearActive()
        #expect(try await store.loadActive() == nil)
        try await store.clearActive() // ikinci silme zararsız
    }

    @Test("Kurtarma: çökme sonrası active.json yeni bir motor tarafından bulunur")
    func recoveryAfterCrash() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        session.lastActivityAt = date(600)
        try await store.saveActive(session)

        // "Yeniden başlatma": aynı klasöre bakan yeni bir store.
        let fresh = SessionStore(directory: directory.url, calendar: utcCalendar)
        let recovered = try #require(try await fresh.loadActive())
        #expect(recovered.id == session.id)
        #expect(!recovered.isEnded)
        #expect(recovered.lastActivityAt == date(600))
    }

    @Test("Gün dosyası adı YYYY-MM-DD.json ve başladığı güne göre seçilir")
    func dayFileNaming() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        #expect(store.fileName(for: date(0)) == "2025-09-21.json")

        var session = WorkSession.begin(project: nil, plannedDuration: nil, at: date(23 * 3600 + 3000))
        session.end(reason: .manual, at: date(25 * 3600)) // gece yarısını geçer
        try await store.archive(session)

        #expect(FileManager.default.fileExists(atPath: directory.url.appending(path: "2025-09-21.json").path))
        #expect(!FileManager.default.fileExists(atPath: directory.url.appending(path: "2025-09-22.json").path))
        let sessions = try await store.sessions(on: date(0))
        #expect(sessions.count == 1)
        #expect(sessions.first?.id == session.id)
        #expect(try await store.sessions(on: date(86_400)).isEmpty)
    }

    @Test("Aynı kimlik ikinci kez arşivlenince çift kayıt oluşmaz")
    func archiveReplacesSameID() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        var first = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        first.end(reason: .manual, at: date(100))
        try await store.archive(first)

        var again = first
        again.record(.commit(subject: "sonradan"), at: date(50))
        try await store.archive(again)

        var second = WorkSession.begin(project: nil, plannedDuration: nil, at: date(200))
        second.end(reason: .manual, at: date(300))
        try await store.archive(second)

        let sessions = try await store.sessions(on: date(0))
        #expect(sessions.count == 2)
        #expect(sessions.first?.commitCount == 1)
        #expect(sessions.map(\.id) == [first.id, second.id])
    }

    @Test("Kayıtlı günler listelenir, active.json günden sayılmaz")
    func recordedDays() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        var a = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        a.end(reason: .manual, at: date(1))
        var b = WorkSession.begin(project: nil, plannedDuration: nil, at: date(86_400 * 2))
        b.end(reason: .manual, at: date(86_400 * 2 + 1))
        try await store.archive(a)
        try await store.archive(b)
        try await store.saveActive(WorkSession.begin(project: nil, plannedDuration: nil, at: date(5)))

        let days = try await store.recordedDays()
        #expect(days.count == 2)
        #expect(days.first == utcCalendar.startOfDay(for: date(86_400 * 2)))
    }

    @Test("Bozuk JSON hata verir, uydurma oturum üretilmez")
    func corruptFileThrows() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        try Data("{çöp".utf8).write(to: directory.url.appending(path: "active.json"))
        await #expect(throws: FileStoreError.self) {
            _ = try await store.loadActive()
        }
    }

    @Test("Varsayılan klasör Application Support/Edgelark/Sessions")
    func defaultDirectory() {
        #expect(SessionStore.defaultDirectory.path.hasSuffix("Application Support/Edgelark/Sessions"))
    }
}

// MARK: - Günün özeti

@Suite("Günün özeti")
struct DailySummaryTests {
    private func make() -> [WorkSession] {
        let edgelark = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        let matchcut = Project(root: URL(fileURLWithPath: "/tmp/matchcut"), name: "matchcut")

        var a = WorkSession.begin(project: edgelark, plannedDuration: 1500, at: date(0))
        a.record(.commit(subject: "a1"), at: date(100))
        a.record(.commit(subject: "a2"), at: date(200))
        a.record(.agentFinished(providerID: "claude-code", title: "x"), at: date(300))
        a.record(.paused, at: date(600))
        a.record(.resumed, at: date(900))
        a.end(reason: .completed, at: date(1800)) // 1500 sn odak

        var b = WorkSession.begin(project: matchcut, plannedDuration: nil, at: date(4000))
        b.record(.agentWaiting(providerID: "codex", title: "y"), at: date(4100))
        b.end(reason: .manual, at: date(4600)) // 600 sn

        var c = WorkSession.begin(project: edgelark, plannedDuration: nil, at: date(8000))
        c.record(.commit(subject: "c1"), at: date(8100))
        c.end(reason: .manual, at: date(8300)) // 300 sn

        return [a, b, c]
    }

    @Test("Toplam odak, sayımlar ve en uzun oturum")
    func totals() {
        let sessions = make()
        let summary = DailySummary.make(from: sessions, day: date(0), now: date(9000), calendar: utcCalendar)
        #expect(summary.sessionCount == 3)
        #expect(summary.totalFocus == 2400)
        #expect(summary.commitCount == 3)
        #expect(summary.agentSessionCount == 1, "yalnız biten agent'lar sayılır, bekleyenler değil")
        #expect(summary.longestSessionID == sessions[0].id)
        #expect(summary.longestSessionDuration == 1500)
        #expect(summary.day == utcCalendar.startOfDay(for: date(0)))
        #expect(!summary.isEmpty)
    }

    @Test("Proje başına dağılım en uzundan en kısaya")
    func perProject() {
        let summary = DailySummary.make(from: make(), day: date(0), now: date(9000), calendar: utcCalendar)
        #expect(summary.focusByProject.count == 2)
        #expect(summary.focusByProject[0].projectName == "edgelark")
        #expect(summary.focusByProject[0].focusDuration == 1800)
        #expect(summary.focusByProject[0].sessionCount == 2)
        #expect(summary.focusByProject[1].projectName == "matchcut")
        #expect(summary.focusByProject[1].focusDuration == 600)
    }

    @Test("Süren oturum now'a kadar sayılır")
    func runningSessionCountsToNow() {
        let running = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        let summary = DailySummary.make(from: [running], day: date(0), now: date(250), calendar: utcCalendar)
        #expect(summary.totalFocus == 250)
        #expect(summary.focusByProject.first?.projectName == DailySummary.fallbackProjectName)
    }

    @Test("Boş gün")
    func emptyDay() {
        let summary = DailySummary.make(from: [], day: date(0), calendar: utcCalendar)
        #expect(summary.isEmpty)
        #expect(summary.totalFocus == 0)
        #expect(summary.longestSessionID == nil)
        #expect(summary.focusByProject.isEmpty)
    }
}

// MARK: - Reflog ayrıştırma

@Suite("Reflog satırı ayrıştırma")
struct ReflogParserTests {
    private let line =
        "5f752c4a1b2c3d4e5f60718293a4b5c6d7e8f901 d1767ba0c1d2e3f405162738495a6b7c8d9e0f12 Hamza Çakmak <h@example.com> 1758412800 +0300\tcommit: Session: model, store, engine"

    @Test("Standart commit satırı")
    func commitLine() throws {
        let entry = try #require(ReflogParser.parse(line: line))
        #expect(entry.oldHash == "5f752c4a1b2c3d4e5f60718293a4b5c6d7e8f901")
        #expect(entry.newHash == "d1767ba0c1d2e3f405162738495a6b7c8d9e0f12")
        #expect(entry.authorName == "Hamza Çakmak")
        #expect(entry.authorEmail == "h@example.com")
        #expect(entry.date == Date(timeIntervalSince1970: 1_758_412_800))
        #expect(entry.action == "commit")
        #expect(entry.subject == "Session: model, store, engine")
        #expect(entry.isCommit)
    }

    @Test("amend, initial ve merge commit sayılır; checkout, reset, pull sayılmaz")
    func actions() throws {
        func entry(_ message: String) -> ReflogEntry? {
            ReflogParser.parse(line: "0000000000000000000000000000000000000000 abcdef1 A <a@b> 1 +0000\t\(message)")
        }
        #expect(entry("commit (amend): düzelt")?.isCommit == true)
        #expect(entry("commit (amend): düzelt")?.subject == "düzelt")
        #expect(entry("commit (initial): ilk")?.isCommit == true)
        #expect(entry("commit (merge): birleştir")?.isCommit == true)
        #expect(entry("checkout: moving from main to faz-4")?.isCommit == false)
        #expect(entry("reset: moving to HEAD~1")?.isCommit == false)
        #expect(entry("pull: Fast-forward")?.isCommit == false)
        #expect(entry("rebase (finish): refs/heads/x onto y")?.isCommit == false)
    }

    @Test("Sekme yoksa, hash bozuksa veya başlık eksikse nil")
    func malformed() {
        #expect(ReflogParser.parse(line: "") == nil)
        #expect(ReflogParser.parse(line: "abc def commit: x") == nil)
        #expect(ReflogParser.parse(line: "zzzz abcdef A <a@b> 1 +0000\tcommit: x") == nil)
        #expect(ReflogParser.parse(line: "abcdef abcdef A <a@b> notanumber +0000\tcommit: x") == nil)
        #expect(ReflogParser.parse(line: "abcdef abcdef A a@b 1 +0000\tcommit: x") == nil)
    }

    @Test("Mesajda iki nokta yoksa eylem mesajın tamamı")
    func noColon() throws {
        let entry = try #require(ReflogParser.parse(line: "abcdef abcdef A <a@b> 1 +0000\tclone"))
        #expect(entry.action == "clone")
        #expect(entry.subject == "")
        #expect(!entry.isCommit)
    }

    @Test("Çok satırlı metin: bozuk satırlar atlanır")
    func multiLine() {
        let text = line + "\nçöp satır\n" + line.replacingOccurrences(of: "commit: Session", with: "commit: İkinci")
        let entries = ReflogParser.parse(lines: text)
        #expect(entries.count == 2)
        #expect(entries[1].subject == "İkinci: model, store, engine")
    }
}

// MARK: - Git dizini çözümleme

@Suite("Git dizini çözümleme")
struct GitDirectoryResolverTests {
    @Test("Klasör .git")
    func plainRepository() throws {
        let directory = try SessionTemporaryDirectory()
        try FileManager.default.createDirectory(
            at: directory.url.appending(path: ".git/logs"), withIntermediateDirectories: true
        )
        let url = try #require(GitDirectoryResolver.headLogURL(for: directory.url))
        #expect(url.path.hasSuffix("/.git/logs/HEAD"))
    }

    @Test("Worktree: .git dosyası gitdir'e işaret eder")
    func worktreeFile() throws {
        let directory = try SessionTemporaryDirectory()
        let gitdir = directory.url.appending(path: "main/.git/worktrees/wt", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: gitdir, withIntermediateDirectories: true)
        let worktree = directory.url.appending(path: "wt", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: worktree, withIntermediateDirectories: true)
        try Data("gitdir: \(gitdir.path)\n".utf8).write(to: worktree.appending(path: ".git"))

        let resolved = try #require(GitDirectoryResolver.gitDirectory(for: worktree))
        #expect(resolved.standardizedFileURL.path == gitdir.standardizedFileURL.path)
    }

    @Test("Depo değilse nil")
    func notARepository() throws {
        let directory = try SessionTemporaryDirectory()
        #expect(GitDirectoryResolver.headLogURL(for: directory.url) == nil)
    }
}

// MARK: - Commit izleyici (gerçek DispatchSource)

/// `logs/HEAD` dosyasına satır eklendiğinde izleyicinin yalnız **yeni** satırları
/// bildirdiğini doğrular. `XCTestExpectation` gerektiği için XCTest.
nonisolated final class GitCommitWatcherTests: XCTestCase {
    func testReportsOnlyLinesAppendedAfterStart() throws {
        let directory = try SessionTemporaryDirectory()
        let logs = directory.url.appending(path: ".git/logs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let head = logs.appending(path: "HEAD")
        let old = "0000000000000000000000000000000000000000 aaaaaaa A <a@b> 1 +0000\tcommit (initial): eski\n"
        try Data(old.utf8).write(to: head)

        let expectation = expectation(description: "yeni commit bildirildi")
        expectation.assertForOverFulfill = false
        let box = SubjectsBox()
        let watcher = try XCTUnwrap(GitCommitWatcher(projectRoot: directory.url) { entries in
            box.append(entries.map(\.subject))
            expectation.fulfill()
        })
        XCTAssertTrue(watcher.start())
        defer { watcher.stop() }

        let fresh = "aaaaaaa bbbbbbb A <a@b> 2 +0000\tcommit: yeni\ncheckout: yok\n"
        let handle = try FileHandle(forWritingTo: head)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(fresh.utf8))
        try handle.close()

        wait(for: [expectation], timeout: 5)
        XCTAssertEqual(box.subjects, ["yeni"])
    }

    /// `reflog expire` gibi dosyayı yeniden yazıp yerine taşıyan işlemden sonra
    /// eski satırlar yeniden bildirilmez; yeni dosyaya eklenen satır bildirilir.
    func testRewrittenLogDoesNotReplayHistory() throws {
        let directory = try SessionTemporaryDirectory()
        let logs = directory.url.appending(path: ".git/logs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let head = logs.appending(path: "HEAD")
        let history = (1...5).map { "aaaaaaa bbbbbbb A <a@b> \($0) +0000\tcommit: eski \($0)\n" }.joined()
        try Data(history.utf8).write(to: head)

        let expectation = expectation(description: "yeni commit bildirildi")
        expectation.assertForOverFulfill = false
        let box = SubjectsBox()
        let watcher = try XCTUnwrap(GitCommitWatcher(projectRoot: directory.url) { entries in
            box.append(entries.map(\.subject))
            if entries.contains(where: { $0.subject == "yeni" }) { expectation.fulfill() }
        })
        XCTAssertTrue(watcher.start())
        defer { watcher.stop() }

        // Kilit dosyasına yaz, üstüne taşı (git'in yaptığı gibi): olay `delete`/`rename`.
        let lock = logs.appending(path: "HEAD.lock")
        try Data(history.utf8).write(to: lock)
        XCTAssertEqual(rename(lock.path, head.path), 0)

        // Yeniden açılmayı bekle, sonra yeni satır ekle.
        Thread.sleep(forTimeInterval: 1.0)
        let handle = try FileHandle(forWritingTo: head)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("bbbbbbb ccccccc A <a@b> 9 +0000\tcommit: yeni\n".utf8))
        try handle.close()

        wait(for: [expectation], timeout: 5)
        XCTAssertEqual(box.subjects, ["yeni"])
    }

    func testReopenBackoffDoublesAndCaps() {
        XCTAssertEqual(GitCommitWatcher.nextReopenDelay(after: 0.5), 1)
        XCTAssertEqual(GitCommitWatcher.nextReopenDelay(after: 1), 2)
        XCTAssertEqual(GitCommitWatcher.nextReopenDelay(after: 20), GitCommitWatcher.reopenMaximumDelay)
        XCTAssertEqual(GitCommitWatcher.nextReopenDelay(after: 30), GitCommitWatcher.reopenMaximumDelay)
    }

    /// Dosya bir süre yoksa izleme vazgeçmez; geri gelince yeniden kurulur.
    func testReopensAfterLogMissingForAWhile() throws {
        let directory = try SessionTemporaryDirectory()
        let logs = directory.url.appending(path: ".git/logs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let head = logs.appending(path: "HEAD")
        try Data("aaaaaaa bbbbbbb A <a@b> 1 +0000\tcommit: eski\n".utf8).write(to: head)

        let expectation = expectation(description: "geri gelen dosyadaki commit bildirildi")
        expectation.assertForOverFulfill = false
        let box = SubjectsBox()
        let watcher = try XCTUnwrap(GitCommitWatcher(projectRoot: directory.url) { entries in
            box.append(entries.map(\.subject))
            expectation.fulfill()
        })
        XCTAssertTrue(watcher.start())
        defer { watcher.stop() }

        try FileManager.default.removeItem(at: head)
        // 0,5 sn'lik ilk deneme dosyayı bulamaz; 1 sn sonraki deneme bulur.
        Thread.sleep(forTimeInterval: 0.8)
        try Data().write(to: head)
        Thread.sleep(forTimeInterval: 1.5)
        let handle = try FileHandle(forWritingTo: head)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("bbbbbbb ccccccc A <a@b> 2 +0000\tcommit: döndü\n".utf8))
        try handle.close()

        wait(for: [expectation], timeout: 5)
        XCTAssertEqual(box.subjects, ["döndü"])
    }

    func testStartFailsWhenLogMissing() throws {
        let directory = try SessionTemporaryDirectory()
        try FileManager.default.createDirectory(
            at: directory.url.appending(path: ".git"), withIntermediateDirectories: true
        )
        let watcher = try XCTUnwrap(GitCommitWatcher(projectRoot: directory.url) { _ in })
        XCTAssertFalse(watcher.start())
        watcher.stop()
    }
}

/// Geri çağrı arka plan kuyruğunda gelir; kilitle toplanır.
private nonisolated final class SubjectsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ values: [String]) {
        lock.lock()
        storage.append(contentsOf: values)
        lock.unlock()
    }

    var subjects: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

// MARK: - Kısayollar

@Suite("Kısayol listesi ayrıştırma")
struct FocusShortcutsTests {
    @Test("Boş satırlar atılır, adlar sıralanır, tekrarlar düşer")
    func parseList() {
        let names = FocusShortcuts.parseList("Odak Aç\n\n  Odak Kapat  \nOdak Aç\n")
        #expect(names == ["Odak Aç", "Odak Kapat"])
        #expect(FocusShortcuts.parseList("").isEmpty)
    }

    @Test("Boş ad çalıştırılmaz")
    func emptyNameIsRejected() async {
        #expect(await FocusShortcuts.run("   ") == false)
    }

    @Test("Kurulum tarifi üç satır")
    func instructions() {
        #expect(FocusShortcuts.setupInstructions.count == 3)
    }
}

// MARK: - Motor

/// Motor MainActor'da yaşar; testler tek tek `@MainActor` işaretlenir.
/// Sistem etkileri (kısayol, Notlar) test suite'inde kapatılır.
nonisolated final class SessionEngineTests: XCTestCase {
    @MainActor
    private func makeEngine(directory: URL) -> (SessionEngine, NotificationCenter, SessionPreferences) {
        let suite = UserDefaults(suiteName: "edgelark.session.tests.\(UUID().uuidString)")!
        let preferences = SessionPreferences(defaults: suite)
        preferences.focusShortcutEnabled = false
        preferences.opensNotes = false
        preferences.notifyOnPlannedEnd = false
        let center = NotificationCenter()
        let store = SessionStore(directory: directory, calendar: utcCalendar)
        let engine = SessionEngine(store: store, preferences: preferences, notificationCenter: center)
        return (engine, center, preferences)
    }

    @MainActor
    func testBeginPauseResumeEndWritesEventsAndArchives() async throws {
        let directory = try SessionTemporaryDirectory()
        let (engine, center, _) = makeEngine(directory: directory.url)
        engine.start()
        defer { engine.stop() }

        let project = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        engine.contextDidChange(WorkContext(project: project))

        var started: [String: String] = [:]
        let token = center.addObserver(forName: .edgelarkSessionDidStart, object: nil, queue: nil) { note in
            started = note.userInfo as? [String: String] ?? [:]
        }
        defer { center.removeObserver(token) }

        engine.begin(plannedDuration: 1500)
        let session = try XCTUnwrap(engine.session)
        XCTAssertEqual(session.projectName, "edgelark")
        XCTAssertEqual(session.plannedDuration, 1500)
        XCTAssertEqual(session.events.map(\.kind), [.started])
        XCTAssertEqual(started[EdgelarkSessionNotificationKey.sessionID], session.id.uuidString)
        XCTAssertEqual(started[EdgelarkSessionNotificationKey.projectID], project.id)
        XCTAssertEqual(started[EdgelarkSessionNotificationKey.plannedSeconds], "1500")
        XCTAssertEqual(started[EdgelarkSessionNotificationKey.musicRequested], "false")

        await engine.drainPendingWork()
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.url.appending(path: "active.json").path))

        engine.pause()
        XCTAssertTrue(engine.session?.isPaused == true)
        engine.resume()
        XCTAssertTrue(engine.session?.isRunning == true)
        XCTAssertEqual(engine.session?.events.map(\.kind), [.started, .paused, .resumed])

        engine.end()
        XCTAssertNil(engine.session)
        let ended = try XCTUnwrap(engine.lastEnded)
        XCTAssertEqual(ended.endReason, .manual)

        await engine.drainPendingWork()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.url.appending(path: "active.json").path))
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        let archived = try await store.sessions(on: ended.startedAt)
        XCTAssertEqual(archived.map(\.id), [ended.id])
    }

    @MainActor
    func testAgentNotificationBecomesEvent() throws {
        let directory = try SessionTemporaryDirectory()
        let (engine, center, _) = makeEngine(directory: directory.url)
        engine.start()
        defer { engine.stop() }
        engine.begin(plannedDuration: nil)

        center.post(
            name: .edgelarkAgentSessionDidFinish,
            object: nil,
            userInfo: [
                EdgelarkNotificationKey.providerID: "claude-code",
                EdgelarkNotificationKey.title: "edgelark",
                EdgelarkNotificationKey.state: SessionState.finished.rawValue,
            ]
        )
        center.post(
            name: .edgelarkAgentSessionDidFinish,
            object: nil,
            userInfo: [
                EdgelarkNotificationKey.providerID: "codex",
                EdgelarkNotificationKey.title: "matchcut",
                EdgelarkNotificationKey.state: SessionState.waitingForInput.rawValue,
            ]
        )
        center.post(
            name: .edgelarkAgentSessionDidFinish,
            object: nil,
            userInfo: [
                EdgelarkNotificationKey.providerID: "cursor",
                EdgelarkNotificationKey.title: "x",
                EdgelarkNotificationKey.state: SessionState.running.rawValue,
            ]
        )

        let kinds = try XCTUnwrap(engine.session?.events.map(\.kind))
        XCTAssertEqual(kinds, [
            .started,
            .agentFinished(providerID: "claude-code", title: "edgelark"),
            .agentWaiting(providerID: "codex", title: "matchcut"),
        ])
        XCTAssertEqual(engine.session?.finishedAgentCount, 1)
    }

    @MainActor
    func testProjectSwitchIsRecordedButDoesNotEndSession() throws {
        let directory = try SessionTemporaryDirectory()
        let (engine, _, _) = makeEngine(directory: directory.url)
        engine.start()
        defer { engine.stop() }

        let edgelark = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        let matchcut = Project(root: URL(fileURLWithPath: "/tmp/matchcut"), name: "matchcut")
        engine.contextDidChange(WorkContext(project: edgelark))
        engine.begin(plannedDuration: nil)

        engine.contextDidChange(WorkContext(project: nil)) // Safari vb. — gürültü
        engine.contextDidChange(WorkContext(project: edgelark)) // aynı proje — olay yok
        engine.contextDidChange(WorkContext(project: matchcut))

        let session = try XCTUnwrap(engine.session)
        XCTAssertFalse(session.isEnded)
        XCTAssertEqual(session.events.map(\.kind), [
            .started,
            .projectSwitched(projectID: matchcut.id, projectName: "matchcut"),
        ])
        XCTAssertEqual(session.currentProjectName, "matchcut")
        XCTAssertEqual(engine.displayProjectName, "matchcut")
    }

    @MainActor
    func testSessionStartedWithoutProjectAdoptsFirstResolvedProject() throws {
        let directory = try SessionTemporaryDirectory()
        let (engine, _, _) = makeEngine(directory: directory.url)
        engine.start()
        defer { engine.stop() }

        engine.begin(plannedDuration: nil)
        XCTAssertNil(engine.session?.projectID)
        let edgelark = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")
        engine.contextDidChange(WorkContext(project: edgelark))
        XCTAssertEqual(engine.session?.projectID, edgelark.id)
        XCTAssertEqual(engine.session?.events.map(\.kind), [.started])
    }

    @MainActor
    func testRecoveryResumeCutsTheGap() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        var crashed = WorkSession.begin(project: nil, plannedDuration: nil, at: Date.now.addingTimeInterval(-3600))
        crashed.lastActivityAt = Date.now.addingTimeInterval(-3000) // 10 dk çalışmış, sonra çökmüş
        try await store.saveActive(crashed)

        let (engine, _, _) = makeEngine(directory: directory.url)
        engine.start()
        defer { engine.stop() }
        await engine.drainPendingWork()

        let recovered = try XCTUnwrap(engine.recovered)
        XCTAssertEqual(recovered.id, crashed.id)
        XCTAssertNil(engine.session)

        engine.resumeRecovered()
        XCTAssertNil(engine.recovered)
        let resumed = try XCTUnwrap(engine.session)
        XCTAssertEqual(resumed.events.map(\.kind), [.started, .paused, .resumed])
        // Çökme ile şimdi arasındaki 50 dk sayılmaz: ~600 sn.
        XCTAssertEqual(resumed.elapsed(), 600, accuracy: 5)
    }

    @MainActor
    func testRecoveryDiscardArchivesAsAbandoned() async throws {
        let directory = try SessionTemporaryDirectory()
        let store = SessionStore(directory: directory.url, calendar: utcCalendar)
        var crashed = WorkSession.begin(project: nil, plannedDuration: nil, at: date(0))
        crashed.lastActivityAt = date(900)
        try await store.saveActive(crashed)

        let (engine, _, _) = makeEngine(directory: directory.url)
        engine.start()
        defer { engine.stop() }
        await engine.drainPendingWork()
        XCTAssertNotNil(engine.recovered)

        engine.discardRecovered()
        await engine.drainPendingWork()

        XCTAssertNil(engine.recovered)
        XCTAssertEqual(engine.lastEnded?.endReason, .abandoned)
        XCTAssertEqual(engine.lastEnded?.endedAt, date(900))
        XCTAssertEqual(engine.lastEnded?.elapsed(), 900)
        let stillActive = try await store.loadActive()
        XCTAssertNil(stillActive)
        let archived = try await store.sessions(on: date(0))
        XCTAssertEqual(archived.map(\.id), [crashed.id])
    }

    @MainActor
    func testAppendToNotesPostsTextAndExpandRequest() throws {
        let directory = try SessionTemporaryDirectory()
        let (engine, center, _) = makeEngine(directory: directory.url)
        engine.start()
        defer { engine.stop() }
        engine.begin(plannedDuration: nil)
        engine.record(.commit(subject: "Faz 4"))
        engine.end()

        var appended: [String: String] = [:]
        var expandedModule: String?
        let first = center.addObserver(forName: .edgelarkNotesAppendRequest, object: nil, queue: nil) { note in
            appended = note.userInfo as? [String: String] ?? [:]
        }
        let second = center.addObserver(forName: .edgelarkModuleRequestsExpand, object: nil, queue: nil) { note in
            expandedModule = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
        }
        defer {
            center.removeObserver(first)
            center.removeObserver(second)
        }

        engine.appendLastSessionToNotes()
        XCTAssertEqual(appended[EdgelarkSessionNotificationKey.sourceModuleID], ModuleID.session.rawValue)
        XCTAssertTrue(appended[EdgelarkSessionNotificationKey.text]?.contains("Faz 4") == true)
        XCTAssertEqual(expandedModule, ModuleID.notes.rawValue)
        XCTAssertEqual(engine.statusMessage, "Notlara eklendi")
    }

    @MainActor
    func testStartEffectsRespectPreferences() throws {
        let directory = try SessionTemporaryDirectory()
        let (engine, center, preferences) = makeEngine(directory: directory.url)
        preferences.opensNotes = true
        preferences.musicEnabled = true
        engine.start()
        defer { engine.stop() }

        var expandedModule: String?
        var music: String?
        let first = center.addObserver(forName: .edgelarkModuleRequestsExpand, object: nil, queue: nil) { note in
            expandedModule = note.userInfo?[EdgelarkModuleNotification.moduleIDKey] as? String
        }
        let second = center.addObserver(forName: .edgelarkSessionDidStart, object: nil, queue: nil) { note in
            music = note.userInfo?[EdgelarkSessionNotificationKey.musicRequested] as? String
        }
        defer {
            center.removeObserver(first)
            center.removeObserver(second)
        }

        engine.begin(plannedDuration: nil)
        XCTAssertEqual(expandedModule, ModuleID.notes.rawValue)
        XCTAssertEqual(music, "true")
        XCTAssertNil(engine.preferences.lastPlannedMinutes)
    }

    @MainActor
    func testModuleContractAndPrimaryIntent() async throws {
        let directory = try SessionTemporaryDirectory()
        let (engine, _, preferences) = makeEngine(directory: directory.url)
        let module = SessionModule(engine: engine)
        module.start()
        defer { module.stop() }

        XCTAssertEqual(SessionModule.id, .session)
        XCTAssertEqual(module.title, "Oturum")
        XCTAssertEqual(module.symbolName, "timer")
        XCTAssertEqual(module.preferredZones, [Zone(.top, .start)])
        // Panel içeriği sarar; `intrinsicSize` sayaç + beş olay satırı için üst sınırdır.
        XCTAssertTrue(module.hugsContent)
        XCTAssertEqual(module.intrinsicSize.width, PanelSize.compact.width)
        XCTAssertGreaterThan(module.intrinsicSize.height, PanelSize.compact.height)

        preferences.lastPlannedMinutes = 50
        await module.handle(.primary)
        XCTAssertEqual(engine.session?.plannedDuration, 3000)
        await module.handle(.primary)
        XCTAssertTrue(engine.session?.isPaused == true)
        await module.handle(.named("end"))
        XCTAssertNil(engine.session)
    }
}
