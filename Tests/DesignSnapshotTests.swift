import AppKit
import SwiftUI
import XCTest

@testable import Edgelark

// MARK: - Tasarım anlık görüntüleri

/// Her modülün paneli ve peek şeridi sahte veriyle PNG'ye basılır; tasarım kararı
/// bakılarak verilir ("görmeden düzeltme yok"). Görsel karşılaştırma yapılmaz —
/// test yalnız çizimin başarılı olmasını doğrular, dosyaları geride bırakır.
///
/// Çıktı dizini: `EDGELARK_SNAPSHOT_DIR` ortam değişkeni (xcodebuild'e
/// `TEST_RUNNER_EDGELARK_SNAPSHOT_DIR=… ` ile geçer); yoksa geçici dizinde
/// `edgelark-design-snapshots/`.
///
/// Cam efekti pencere dışında çizilmez; Reduce Transparency açılıp opak yol kullanılır.
/// Çizim `NSHostingView` + `cacheDisplay` ile yapılır; `ImageRenderer` macOS'ta
/// `ScrollView` ve AppKit destekli kontrolleri atlıyordu.
nonisolated final class DesignSnapshotTests: XCTestCase {

    // MARK: Agent HUD

    @MainActor
    func testAgentHUDSnapshots() async throws {
        let directory = try SnapshotSupport.temporaryDirectory()
        let now = Date.now
        let claude = FakeClaudeProvider(snapshot: ProviderSnapshot(
            providerID: .claudeCode,
            fidelity: .derived,
            status: .ok,
            limits: [
                UsageLimit(
                    id: "5h", label: "5 saatlik pencere",
                    consumption: Consumption(ratio: 0.42, basis: .vendorReported),
                    window: LimitWindow(kind: .rolling5Hours, resetsAt: now.addingTimeInterval(2 * 3600 + 13 * 60))
                ),
            ],
            sessions: [
                AgentSession(id: "s1", providerID: .claudeCode, title: "edgelark", projectPath: "/tmp/edgelark",
                             startedAt: now.addingTimeInterval(-25 * 60), updatedAt: now, state: .running),
                AgentSession(id: "s2", providerID: .claudeCode, title: "matchcut", projectPath: "/tmp/matchcut",
                             startedAt: now.addingTimeInterval(-2 * 3600), updatedAt: now.addingTimeInterval(-40 * 60), state: .finished),
            ],
            capturedAt: now
        ))
        let codex = FakeCodexProvider(snapshot: ProviderSnapshot(
            providerID: .codex,
            fidelity: .official,
            status: .ok,
            limits: [
                UsageLimit(
                    id: "week", label: "haftalık pencere",
                    consumption: Consumption(ratio: 0.78, basis: .vendorReported),
                    window: LimitWindow(kind: .weekly, resetsAt: now.addingTimeInterval(3 * 86400))
                ),
            ],
            sessions: [
                AgentSession(id: "c1", providerID: .codex, title: "dmv", projectPath: "/tmp/dmv",
                             startedAt: now.addingTimeInterval(-12 * 60), updatedAt: now, state: .waitingForInput),
            ],
            capturedAt: now
        ))
        let store = UsageStore(
            providers: [claude, codex],
            backoff: ProviderBackoff(directory: directory),
            cacheDirectory: directory
        )
        await store.refresh(.claudeCode, force: true)
        await store.refresh(.codex, force: true)

        let module = AgentHUDModule(
            store: store,
            preferences: AgentHUDPreferences(defaults: SnapshotSupport.isolatedDefaults())
        )
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        XCTAssertEqual(module.visibleSnapshots.count, 2)

        try await SnapshotSupport.panel(module, name: "agenthud-two-providers", edge: .top)
        try await SnapshotSupport.peek(module.peekView, name: "agenthud-peek", edge: .top)

        // Boş durum: hiç sağlayıcı görünmüyor.
        let emptyStore = UsageStore(
            providers: [FakeClaudeProvider(snapshot: .needsAuth(.claudeCode, fidelity: .derived, hint: "`claude login` çalıştır"))],
            backoff: ProviderBackoff(directory: directory),
            cacheDirectory: directory
        )
        await emptyStore.refresh(.claudeCode, force: true)
        let emptyModule = AgentHUDModule(
            store: emptyStore,
            preferences: AgentHUDPreferences(defaults: SnapshotSupport.isolatedDefaults())
        )
        XCTAssertTrue(emptyModule.visibleSnapshots.isEmpty)
        try await SnapshotSupport.panel(emptyModule, name: "agenthud-empty", edge: .top)
        try await SnapshotSupport.peek(emptyModule.peekView, name: "agenthud-peek-empty", edge: .top)
    }

    /// Yanıt bekleyen oturumlar: panelin en üstünde "YANIT BEKLİYOR" bölümü, sağlayıcı
    /// bölümlerinde turuncu satır, peek'te turuncu şerit + bekleyen adedi.
    @MainActor
    func testAgentHUDWaitingSnapshots() async throws {
        let directory = try SnapshotSupport.temporaryDirectory()
        let now = Date.now
        let claude = FakeClaudeProvider(snapshot: ProviderSnapshot(
            providerID: .claudeCode,
            fidelity: .derived,
            status: .ok,
            limits: [
                UsageLimit(
                    id: "5h", label: "5 saatlik pencere",
                    consumption: Consumption(ratio: 0.42, basis: .vendorReported),
                    window: LimitWindow(kind: .rolling5Hours, resetsAt: now.addingTimeInterval(2 * 3600 + 13 * 60))
                ),
            ],
            sessions: [
                AgentSession(id: "s1", providerID: .claudeCode, title: "Edgelark tasarım geçişi", projectPath: "/tmp/edgelark",
                             startedAt: now.addingTimeInterval(-48 * 60), updatedAt: now.addingTimeInterval(-4 * 60),
                             state: .waitingForInput, hostBundleID: "com.todesktop.230313mzl4w4u92"),
                AgentSession(id: "s2", providerID: .claudeCode, title: "matchcut", projectPath: "/tmp/matchcut",
                             startedAt: now.addingTimeInterval(-25 * 60), updatedAt: now, state: .running),
            ],
            capturedAt: now
        ))
        let codex = FakeCodexProvider(snapshot: ProviderSnapshot(
            providerID: .codex,
            fidelity: .official,
            status: .ok,
            limits: [
                UsageLimit(
                    id: "week", label: "haftalık pencere",
                    consumption: Consumption(ratio: 0.78, basis: .vendorReported),
                    window: LimitWindow(kind: .weekly, resetsAt: now.addingTimeInterval(3 * 86400))
                ),
            ],
            sessions: [
                AgentSession(id: "c1", providerID: .codex, title: "dmv", projectPath: "/tmp/dmv",
                             startedAt: now.addingTimeInterval(-90 * 60), updatedAt: now.addingTimeInterval(-37 * 60),
                             state: .waitingForInput),
            ],
            capturedAt: now
        ))
        let store = UsageStore(
            providers: [claude, codex],
            backoff: ProviderBackoff(directory: directory),
            cacheDirectory: directory
        )
        await store.refreshAll()

        let module = AgentHUDModule(
            store: store,
            preferences: AgentHUDPreferences(defaults: SnapshotSupport.isolatedDefaults())
        )
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        XCTAssertEqual(module.waitingSessions.map(\.id), ["c1", "s1"], "en uzun süredir bekleyen önce")
        XCTAssertNotNil(module.lastRefreshedAt)

        try await SnapshotSupport.panel(module, name: "agenthud-waiting", edge: .top)
        try await SnapshotSupport.peek(module.peekView, name: "agenthud-peek-waiting", edge: .top)

        // Bekleyen sağlayıcı gizlenince bölüm ve rozet de düşer.
        module.setProvider(.codex, visible: false)
        module.setProvider(.claudeCode, visible: false)
        XCTAssertTrue(module.waitingSessions.isEmpty)
    }

    // MARK: Notlar

    @MainActor
    func testNotesSnapshots() async throws {
        let directory = try SnapshotSupport.temporaryDirectory()
        let settings = EdgelarkSettings(defaults: SnapshotSupport.isolatedDefaults())
        settings.notesDirectory = directory
        let module = NotesModule(fileStore: FileStore(notesDirectory: directory), settings: settings)
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        try await Task.sleep(for: .milliseconds(400))
        module.editorDidChangeText(
            """
            # Tasarım geçişi

            - [ ] Boşlukları 8 pt gride oturt
            - [x] Panel yüksekliği içeriği sarsın
            - [ ] Peek rozetleri tek stil

            Bkz. `PLAN.md` bölüm 5.
            """
        )
        XCTAssertEqual(module.tasks.count, 3)

        try await SnapshotSupport.panel(module, name: "notes-with-tasks", edge: .leading)
        try await SnapshotSupport.peek(module.peekView, name: "notes-peek", edge: .leading)
        await module.flushPendingSave()
    }

    // MARK: Oturum

    @MainActor
    func testSessionSnapshots() async throws {
        let directory = try SnapshotSupport.temporaryDirectory()
        let preferences = SessionPreferences(defaults: SnapshotSupport.isolatedDefaults())
        preferences.focusShortcutEnabled = false
        preferences.opensNotes = false
        preferences.notifyOnPlannedEnd = false
        preferences.lastPlannedMinutes = 50
        let engine = SessionEngine(
            store: SessionStore(directory: directory),
            preferences: preferences,
            notificationCenter: NotificationCenter()
        )
        let module = SessionModule(engine: engine)
        module.panelWillAppear(on: .top)
        engine.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))

        try await SnapshotSupport.panel(module, name: "session-idle", edge: .top)
        try await SnapshotSupport.peek(module.peekView, name: "session-peek-idle", edge: .top)

        engine.begin(plannedDuration: 50 * 60)
        engine.record(.commit(subject: "Paneller içeriği sarar"))
        engine.record(.agentFinished(providerID: "claude-code", title: "edgelark"))
        engine.record(.noteEdited)
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertNotNil(engine.session)

        try await SnapshotSupport.panel(module, name: "session-active", edge: .top)
        try await SnapshotSupport.peek(module.peekView, name: "session-peek-active", edge: .top)

        engine.end()
        XCTAssertNotNil(engine.lastEnded)
        try await SnapshotSupport.panel(module, name: "session-summary", edge: .top)

        engine.stop()
        await engine.drainPendingWork()
    }

    // MARK: Çalan

    @MainActor
    func testNowPlayingSnapshots() async throws {
        let defaults = SnapshotSupport.isolatedDefaults()
        let artwork = SnapshotSupport.artworkPNG()
        let weightless = NowPlayingSnapshot(
            playerID: .spotify, trackID: "spotify:track:1", title: "Weightless (Ambient Transmission)",
            artist: "Marconi Union", album: "Weightless", artwork: artwork, artworkURL: nil,
            duration: 480, position: 137, isPlaying: true, volume: 55
        )
        let player = SnapshotFakePlayer(id: .spotify, snapshot: weightless)
        let coordinator = MediaCoordinator(players: [player], defaults: defaults)
        let presets = FocusPresetStore(defaults: defaults)
        let module = NowPlayingModule(coordinator: coordinator, presets: presets)
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        module.panelWillAppear(on: .bottom)
        coordinator.stop()
        await coordinator.refresh()
        XCTAssertEqual(coordinator.snapshot?.title, weightless.title)

        try await SnapshotSupport.panel(module, name: "nowplaying-playing", edge: .bottom)
        try await SnapshotSupport.peek(module.peekView, name: "nowplaying-peek", edge: .bottom)

        // Preset satırı: projede başka bir parça hatırlanmış, şu an farklı parça çalıyor.
        player.snapshot = NowPlayingSnapshot(
            playerID: .spotify, trackID: "spotify:track:2", title: "Clair de Lune",
            artist: "Claude Debussy", album: "Suite bergamasque", artwork: nil, artworkURL: nil,
            duration: 312, position: 12, isPlaying: false, volume: 55
        )
        await coordinator.refresh()
        XCTAssertNotNil(module.projectPreset)
        try await SnapshotSupport.panel(module, name: "nowplaying-preset", edge: .bottom)
        // Kapak yok: çipte kapak kutusu yerine oynatıcının kendi simgesi.
        try await SnapshotSupport.peek(module.peekView, name: "nowplaying-peek-no-artwork", edge: .bottom)

        // Müzik'te çalıyor: alt başlıkta ve peek rozetinde Müzik'in simgesi (her Mac'te kurulu).
        let musicPlayer = SnapshotFakePlayer(id: .appleMusic, snapshot: NowPlayingSnapshot(
            playerID: .appleMusic, trackID: "1234", title: "Gymnopédie No. 1",
            artist: "Erik Satie", album: "Gymnopédies", artwork: artwork, artworkURL: nil,
            duration: 200, position: 45, isPlaying: true, volume: 40
        ))
        let musicCoordinator = MediaCoordinator(players: [musicPlayer], defaults: defaults)
        let musicModule = NowPlayingModule(coordinator: musicCoordinator, presets: FocusPresetStore(defaults: SnapshotSupport.isolatedDefaults()))
        musicModule.panelWillAppear(on: .bottom)
        musicCoordinator.stop()
        await musicCoordinator.refresh()
        XCTAssertEqual(musicCoordinator.activePlayerID, .appleMusic)
        XCTAssertNotNil(MediaPlayerID.appleMusic.appIcon, "Müzik her Mac'te kurulu; simgesi sistemden okunmalı")
        try await SnapshotSupport.panel(musicModule, name: "nowplaying-music", edge: .bottom)
        try await SnapshotSupport.peek(musicModule.peekView, name: "nowplaying-peek-music", edge: .bottom)

        // Boş durum: oynatıcı çalışmıyor.
        let idlePlayer = SnapshotFakePlayer(id: .spotify, snapshot: nil, isRunning: false)
        let idleCoordinator = MediaCoordinator(players: [idlePlayer], defaults: defaults)
        let idleModule = NowPlayingModule(coordinator: idleCoordinator, presets: FocusPresetStore(defaults: SnapshotSupport.isolatedDefaults()))
        idleModule.panelWillAppear(on: .bottom)
        idleCoordinator.stop()
        await idleCoordinator.refresh()
        try await SnapshotSupport.panel(idleModule, name: "nowplaying-empty", edge: .bottom)
        try await SnapshotSupport.peek(idleModule.peekView, name: "nowplaying-peek-empty", edge: .bottom)
    }

    // MARK: Raf

    @MainActor
    func testShelfSnapshots() async throws {
        let directory = try SnapshotSupport.temporaryDirectory()
        let report = directory.appending(path: "Q3 raporu.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: report)
        let module = ShelfModule(
            store: ShelfStore(directory: directory.appending(path: "shelf", directoryHint: .isDirectory)),
            settings: EdgelarkSettings(defaults: SnapshotSupport.isolatedDefaults()),
            center: NotificationCenter()
        )
        module.add(.text("Toplantı notu: peek rozetleri tek stile insin, 14 pt halkalar."))
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        module.add(.link(URL(string: "https://developer.apple.com/design/human-interface-guidelines")!), title: "Human Interface Guidelines")
        module.add(.file(report))
        await module.awaitPendingWork()
        XCTAssertEqual(module.items.count, 3)

        try await SnapshotSupport.panel(module, name: "shelf-three-items", edge: .trailing)
        try await SnapshotSupport.peek(module.peekView, name: "shelf-peek", edge: .trailing)
        try await SnapshotSupport.peek(
            ShelfPeek(edge: .trailing, count: 3, isDragActive: true), name: "shelf-peek-drag", edge: .trailing
        )

        let emptyModule = ShelfModule(
            store: ShelfStore(directory: directory.appending(path: "empty", directoryHint: .isDirectory)),
            settings: EdgelarkSettings(defaults: SnapshotSupport.isolatedDefaults()),
            center: NotificationCenter()
        )
        await emptyModule.awaitPendingWork()
        try await SnapshotSupport.panel(emptyModule, name: "shelf-empty", edge: .trailing)
        try await SnapshotSupport.peek(emptyModule.peekView, name: "shelf-peek-empty", edge: .trailing)
    }

    // MARK: Pano

    @MainActor
    func testClipboardSnapshots() async throws {
        let directory = try SnapshotSupport.temporaryDirectory()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.hamzacakmak.edgelark.tests.snapshot.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let module = ClipboardModule(
            store: ClipboardStore(directory: directory.appending(path: "clipboard", directoryHint: .isDirectory)),
            defaults: SnapshotSupport.isolatedDefaults(),
            pasteboard: pasteboard,
            center: NotificationCenter()
        )
        let now = Date.now
        let project = SnapshotSupport.edgelarkProject.id
        let report = directory.appending(path: "Q3 raporu.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: report)

        // Başka projeden / etiketsiz kopyalar (DİĞER).
        module.record(.text("Toplantı yarın 14:00'te; gündem: peek rozetleri ve kenar haritası."),
                      sourceBundleID: "com.apple.Notes", copiedAt: now.addingTimeInterval(-3 * 3600))
        module.record(.file(report), sourceBundleID: "com.apple.finder", copiedAt: now.addingTimeInterval(-26 * 3600))
        await module.awaitPendingWork()
        // Aktif projede kopyalananlar (BU PROJE).
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        module.record(.link(URL(string: "https://developer.apple.com/documentation/appkit/nspasteboard")!),
                      sourceBundleID: "com.apple.Safari", copiedAt: now.addingTimeInterval(-40 * 60))
        module.record(.text("TEST_RUNNER_EDGELARK_SNAPSHOT_DIR=/tmp/snap make test"),
                      sourceBundleID: "com.apple.Terminal", copiedAt: now.addingTimeInterval(-12 * 60))
        module.record(.text("let changeCount = NSPasteboard.general.changeCount\nguard changeCount != lastChangeCount else { return }"),
                      sourceBundleID: "com.apple.dt.Xcode", copiedAt: now.addingTimeInterval(-3 * 60))
        await module.awaitPendingWork()
        // Sabitlenen (SABİTLENENLER).
        module.record(.text("hamza@example.com"), sourceBundleID: "com.apple.mail", copiedAt: now.addingTimeInterval(-5 * 86400))
        await module.awaitPendingWork()
        if let pinned = module.items.first(where: { $0.preview == "hamza@example.com" }) {
            module.togglePin(pinned)
        }
        await module.awaitPendingWork()
        XCTAssertEqual(module.items.count, 6)
        XCTAssertTrue(module.items.allSatisfy { item in
            item.preview != "TEST_RUNNER_EDGELARK_SNAPSHOT_DIR=/tmp/snap make test" || item.projectID == project
        })
        XCTAssertEqual(module.sections.pinned.count, 1)
        XCTAssertEqual(module.sections.project.count, 3)
        XCTAssertEqual(module.sections.other.count, 2)

        try await SnapshotSupport.panel(module, name: "clipboard-full", edge: .bottom)
        try await SnapshotSupport.peek(module.peekView, name: "clipboard-peek", edge: .bottom)

        module.searchQuery = "pasteboard"
        XCTAssertEqual(module.sections.count, 2)
        try await SnapshotSupport.panel(module, name: "clipboard-search", edge: .bottom)
        module.searchQuery = "yokböyle"
        try await SnapshotSupport.panel(module, name: "clipboard-search-empty", edge: .bottom)
        module.searchQuery = ""

        let emptyModule = ClipboardModule(
            store: ClipboardStore(directory: directory.appending(path: "empty", directoryHint: .isDirectory)),
            defaults: SnapshotSupport.isolatedDefaults(),
            pasteboard: pasteboard,
            center: NotificationCenter()
        )
        await emptyModule.awaitPendingWork()
        try await SnapshotSupport.panel(emptyModule, name: "clipboard-empty", edge: .bottom)
        try await SnapshotSupport.peek(emptyModule.peekView, name: "clipboard-peek-empty", edge: .bottom)
    }

    // MARK: Takvim

    @MainActor
    func testCalendarSnapshots() async throws {
        let now = Date.now
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        func color(_ ns: NSColor) -> CalendarColor? { CalendarColor(cgColor: ns.cgColor) }
        func event(
            _ id: String, _ title: String, _ start: Date, minutes: Int = 30,
            allDay: Bool = false, color: CalendarColor? = nil, notes: String? = nil
        ) -> CalendarEvent {
            CalendarEvent(
                eventIdentifier: id, title: title, start: start,
                end: start.addingTimeInterval(TimeInterval(minutes * 60)),
                isAllDay: allDay, calendarTitle: "İş", calendarColor: color, notes: notes
            )
        }
        let blue = color(.systemBlue), green = color(.systemGreen), purple = color(.systemPurple)
        let events = [
            event("standup", "Standup", now.addingTimeInterval(15 * 60 + 20), minutes: 15, color: blue,
                  notes: "Katıl: https://us02web.zoom.us/j/81234567890?pwd=abc"),
            event("review", "Edgelark tasarım incelemesi", now.addingTimeInterval(2 * 3600), minutes: 45, color: purple),
            event("client", "Müşteri görüşmesi", now.addingTimeInterval(3 * 3600), color: green),
            event("release", "Sürüm haftası", calendar.startOfDay(for: now), minutes: 24 * 60, allDay: true, color: green),
            event("plan", "Sprint planlama", tomorrow.addingTimeInterval(9 * 3600), minutes: 60, color: blue),
            event("one", "1:1 — Ayşe", tomorrow.addingTimeInterval(11 * 3600), color: purple),
            event("retro", "Retro", tomorrow.addingTimeInterval(15 * 3600), color: blue),
            event("demo", "Demo", tomorrow.addingTimeInterval(17 * 3600), color: blue),
        ]

        func makeModule(_ source: StaticCalendarSource) -> CalendarModule {
            let defaults = SnapshotSupport.isolatedDefaults()
            defaults.set(0, forKey: EdgelarkDefaultsKeys.calendarRevealMinutesBefore.name)
            return CalendarModule(source: source, defaults: defaults, notificationCenter: NotificationCenter())
        }

        let module = makeModule(StaticCalendarSource(events: events))
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        module.panelWillAppear(on: .top)
        await module.ensureAccessAndRefresh()
        XCTAssertEqual(module.agenda.next?.title, "Standup")
        try await SnapshotSupport.panel(module, name: "calendar-next", edge: .top)
        try await SnapshotSupport.peek(module.peekView, name: "calendar-peek", edge: .top)
        module.stop()

        // 5 dk kala turuncu; sürerken "şimdi".
        let soon = makeModule(StaticCalendarSource(events: [
            event("standup", "Standup", now.addingTimeInterval(4 * 60), minutes: 15, color: blue,
                  notes: "https://meet.google.com/abc-defg-hij"),
        ]))
        await soon.ensureAccessAndRefresh()
        try await SnapshotSupport.panel(soon, name: "calendar-soon", edge: .top)
        try await SnapshotSupport.peek(soon.peekView, name: "calendar-peek-soon", edge: .top)
        soon.stop()

        let ongoing = makeModule(StaticCalendarSource(events: [
            event("standup", "Standup", now.addingTimeInterval(-3 * 60), minutes: 15, color: blue),
        ]))
        await ongoing.ensureAccessAndRefresh()
        try await SnapshotSupport.panel(ongoing, name: "calendar-ongoing", edge: .top)
        try await SnapshotSupport.peek(ongoing.peekView, name: "calendar-peek-now", edge: .top)
        ongoing.stop()

        let empty = makeModule(StaticCalendarSource(events: []))
        await empty.ensureAccessAndRefresh()
        XCTAssertTrue(empty.agenda.isEmpty)
        try await SnapshotSupport.panel(empty, name: "calendar-empty", edge: .top)
        try await SnapshotSupport.peek(empty.peekView, name: "calendar-peek-empty", edge: .top)
        empty.stop()

        let denied = makeModule(StaticCalendarSource(status: .denied, events: events))
        await denied.ensureAccessAndRefresh()
        XCTAssertEqual(denied.authorization, .denied)
        try await SnapshotSupport.panel(denied, name: "calendar-denied", edge: .top)
        denied.stop()

        // İzin henüz sorulmadı: gerekçe metni.
        let rationale = makeModule(StaticCalendarSource(status: .notDetermined, events: events))
        try await SnapshotSupport.panel(rationale, name: "calendar-permission", edge: .top)
    }

    /// Yeni ekran görüntüsü: satırda küçük resim + OCR'ın ilk satırı, peek'te "yeni"
    /// rozeti. OCR gerçek Vision değil, sabit metin döndüren sahte tanıyıcı.
    @MainActor
    func testShelfScreenshotOCRSnapshots() async throws {
        let directory = try SnapshotSupport.temporaryDirectory()
        let shot = directory.appending(path: "Ekran Resmi 2026-09-21 14.32.05.png")
        let png = try XCTUnwrap(ShelfOCRTestImage.png(lines: ["Build succeeded in 42.7 s", "0 errors, 2 warnings"]))
        try png.write(to: shot)
        let ocr = ShelfOCR { _ in
            [ShelfOCR.Fragment("Build succeeded in 42.7 s", boundingBox: CGRect(x: 0.03, y: 0.8, width: 0.6, height: 0.1)),
             ShelfOCR.Fragment("0 errors, 2 warnings", boundingBox: CGRect(x: 0.03, y: 0.55, width: 0.5, height: 0.1))]
        }
        let module = ShelfModule(
            store: ShelfStore(directory: directory.appending(path: "shelf", directoryHint: .isDirectory)),
            settings: EdgelarkSettings(defaults: SnapshotSupport.isolatedDefaults()),
            ocr: ocr,
            center: NotificationCenter()
        )
        module.add(.text("Toplantı notu: peek rozetleri tek stile insin."))
        module.contextDidChange(WorkContext(project: SnapshotSupport.edgelarkProject))
        module.add(.link(URL(string: "https://developer.apple.com/documentation/vision")!), title: "Vision")
        await module.awaitPendingWork()
        let item = await module.ingestScreenshot(at: shot)
        XCTAssertNotNil(item)
        await module.awaitPendingOCR()
        XCTAssertEqual(module.items.first?.subtitle, "Build succeeded in 42.7 s")
        XCTAssertNotNil(module.freshScreenshotID)

        try await SnapshotSupport.panel(module, name: "shelf-screenshot-ocr", edge: .trailing)
        try await SnapshotSupport.peek(module.peekView, name: "shelf-peek-new-screenshot", edge: .trailing)
    }

    // MARK: DesignSystem

    /// DesignSystem'in kendi parçaları: cam yüzey, satır dili, rozet, bölüm
    /// başlığı ve dört kenarın ipucu şeridi. Modül verisi gerekmiyor — köşe
    /// yarıçapı, boşluk ve tipografi kararları burada bakılır.
    @MainActor
    func testDesignSystemSnapshots() async throws {
        for edge in ScreenEdge.allCases {
            try await SnapshotSupport.peek(
                PeekStrip(edge: edge, symbol: "sparkles", badge: "42"),
                name: "designsystem-peek-\(edge.rawValue)",
                edge: edge
            )
        }

        try await SnapshotSupport.write(DesignSystemSample(), name: "designsystem-panel", edge: .top)
        try await SnapshotSupport.write(DesignSystemSample(), name: "designsystem-panel-bottom", edge: .bottom)
    }

    /// Aynı parçalar Increase Contrast ile: kenar kalınlaşır, gradyanlar düşer,
    /// rozet çerçeve kazanır. Kontrast yolu bozulursa burada görülür.
    @MainActor
    func testDesignSystemContrastSnapshots() async throws {
        try await SnapshotSupport.write(
            DesignSystemSample(), name: "designsystem-panel", edge: .top, contrast: .increased
        )
        try await SnapshotSupport.peek(
            PeekStrip(edge: .leading, symbol: "note.text", badge: "3"),
            name: "designsystem-peek-leading",
            edge: .leading,
            contrast: .increased
        )
    }
}

/// Satır dilinin tamamını tek panelde toplayan örnek: bölüm başlığı, rozet,
/// halka değerli satır, alt başlıklı satır ve eylem çubuğu.
private struct DesignSystemSample: View {
    var body: some View {
        PanelChrome(title: "Agent HUD", symbol: "bird", subtitle: "edgelark · main") {
            VStack(alignment: .leading, spacing: Metrics.grid) {
                EdgelarkSectionHeader("Sağlayıcılar") { EdgelarkBadge("2") }
                EdgelarkRow("Claude Code", symbol: "sparkles", subtitle: "3 sa 12 dk sonra sıfırlanır") {
                    UsageRing(progress: 0.42, active: true)
                }
                EdgelarkRow("Codex", symbol: "chevron.left.forwardslash.chevron.right") {
                    Text("78%")
                }
                EdgelarkRow("Cursor", symbol: "cursorarrow.rays", symbolTint: .orange, subtitle: "yetki gerekiyor")
            }
        } actions: {
            Button("Yenile") {}
            Button("Ayarlar…") {}.edgelarkPrimaryAction()
        }
        .frame(width: PanelSize.compact.width)
    }
}

/// Anlık görüntünün kontrast kipi.
///
/// İki taraf birden kurulur: `NSAppearance` sistem renklerini (ayırıcı, metin)
/// kontrast sürümüne çevirir, ortam değeri de SwiftUI tarafındaki
/// `colorSchemeContrast` dallarını açar. Yalnız appearance verilince SwiftUI'ın
/// okuduğu değer değişmiyor ve iki anlık görüntü birebir aynı çıkıyordu.
private enum SnapshotContrast {
    case standard
    case increased

    func appearance(dark: Bool) -> NSAppearance.Name {
        switch self {
        case .standard: dark ? .darkAqua : .aqua
        case .increased: dark ? .accessibilityHighContrastDarkAqua : .accessibilityHighContrastAqua
        }
    }

    var value: ColorSchemeContrast {
        self == .standard ? .standard : .increased
    }

    /// Dosya adına eklenen ek. Standart kipte boş: mevcut anlık görüntülerin
    /// adları değişmesin.
    var suffix: String { self == .standard ? "" : "-contrast" }
}

// MARK: - Çizim yardımcıları

@MainActor
private enum SnapshotSupport {
    static let edgelarkProject = Project(root: URL(fileURLWithPath: "/tmp/edgelark"), name: "edgelark")

    /// Çıktı dizini; yoksa oluşturulur.
    static var directory: URL {
        get throws {
            let environment = ProcessInfo.processInfo.environment
            let url = environment["EDGELARK_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.temporaryDirectory.appending(path: "edgelark-design-snapshots", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "edgelark-design-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func isolatedDefaults() -> UserDefaults {
        let name = "com.hamzacakmak.edgelark.tests.design.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// Panelin açık hâli, Shell'in sardığı gibi: genişlik sabit, yükseklik en fazla
    /// `intrinsicSize.height`; sarmayan modüller tam boyut alır.
    static func panel(_ module: any WorkspaceModule, name: String, edge: ScreenEdge) async throws {
        let size = module.intrinsicSize
        let content = module.expandedView
        if module.hugsContent {
            try await write(
                content
                    .frame(width: size.width)
                    .frame(maxHeight: size.height, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true),
                name: name, edge: edge
            )
        } else {
            try await write(content.frame(width: size.width, height: size.height), name: name, edge: edge)
        }
    }

    /// Peek şeridi kendi doğal boyutunda.
    static func peek(_ view: some View, name: String, edge: ScreenEdge, contrast: SnapshotContrast = .standard) async throws {
        try await write(view.fixedSize(), name: name, edge: edge, contrast: contrast)
    }

    /// Açık ve koyu görünümü ayrı dosyalara basar.
    ///
    /// `ImageRenderer` macOS'ta `ScrollView`, `NSViewRepresentable` ve AppKit destekli
    /// kontrolleri çizmez; panel gövdeleri boş çıkıyordu. Bunun yerine görünüm ekran
    /// dışı bir pencerede `NSHostingView` ile gerçekten yerleştirilir ve
    /// `cacheDisplay` ile 2× bitmap'e alınır.
    ///
    /// Reduce Motion açık basılır: halkanın dönen yayı ve nabzı sonsuz döngüde,
    /// kapatılmazsa her çalıştırmada başka bir karede yakalanıyor ve anlık
    /// görüntüler karşılaştırılamaz hâle geliyordu.
    static func write(
        _ view: some View,
        name: String,
        edge: ScreenEdge,
        contrast: SnapshotContrast = .standard
    ) async throws {
        for dark in [false, true] {
            let root = view
                .edgelarkScreenEdge(edge)
                .environment(\._accessibilityReduceTransparency, true)
                .environment(\._accessibilityReduceMotion, true)
                .environment(\._colorSchemeContrast, contrast.value)
                .padding(Metrics.gutter * 2)
                .background(dark ? Color(white: 0.16) : Color(white: 0.88))
            let hosting = NSHostingView(rootView: root)
            hosting.sizingOptions = [.intrinsicContentSize]
            hosting.appearance = NSAppearance(named: contrast.appearance(dark: dark))
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            // Programatik NSWindow kapanınca kendini bırakır; ARC ile çift serbest bırakma olur.
            window.isReleasedWhenClosed = false
            window.appearance = hosting.appearance
            window.contentView = hosting
            // Ölçüm tabanlı yerleşimler (`HuggingScrollView`) bir tur sonra oturur.
            try await Task.sleep(for: .milliseconds(150))
            let size = hosting.fittingSize
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(80))
            hosting.displayIfNeeded()

            let scale: CGFloat = 2
            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ) else {
                XCTFail("\(name): bitmap oluşturulamadı")
                return
            }
            rep.size = size
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            let url = try directory.appending(path: "\(name)\(contrast.suffix)-\(dark ? "dark" : "light").png")
            guard let png = rep.representation(using: .png, properties: [:]) else {
                XCTFail("\(name): PNG üretilemedi")
                return
            }
            try png.write(to: url)
            window.orderOut(nil)
        }
    }

    /// Sahte kapak: iki renkli gradyan.
    static func artworkPNG() -> Data? {
        let image = NSImage(size: NSSize(width: 240, height: 240), flipped: false) { rect in
            NSGradient(starting: .systemIndigo, ending: .systemPink)?.draw(in: rect, angle: 45)
            return true
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Sahte sağlayıcılar

private nonisolated struct FakeClaudeProvider: UsageProvider {
    static let id = ProviderID.claudeCode
    let displayName = "Claude Code"
    let fidelity = Fidelity.derived
    let snapshot: ProviderSnapshot
    func fetch() async throws -> ProviderSnapshot { snapshot }
}

private nonisolated struct FakeCodexProvider: UsageProvider {
    static let id = ProviderID.codex
    let displayName = "Codex"
    let fidelity = Fidelity.official
    let snapshot: ProviderSnapshot
    func fetch() async throws -> ProviderSnapshot { snapshot }
}

/// AppleEvent göndermeyen oynatıcı; ne döneceği testte kurulur.
@MainActor
private final class SnapshotFakePlayer: MediaPlayer {
    nonisolated deinit {}

    let id: MediaPlayerID
    var isRunning: Bool
    var snapshot: NowPlayingSnapshot?

    init(id: MediaPlayerID, snapshot: NowPlayingSnapshot?, isRunning: Bool = true) {
        self.id = id
        self.snapshot = snapshot
        self.isRunning = isRunning
    }

    func snapshot() async throws -> NowPlayingSnapshot? { snapshot }
    func artwork(for snapshot: NowPlayingSnapshot) async -> Data? { snapshot.artwork }
    func playPause() async throws {}
    func next() async throws {}
    func previous() async throws {}
    func setVolume(_ volume: Int) async throws {}
    func seek(to position: TimeInterval) async throws {}
    func play(trackID: String) async throws {}
}
