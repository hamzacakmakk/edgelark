import AppKit
import Foundation
import Observation

/// Deep Work oturumunun durum makinesi.
///
/// Başlat / duraklat / devam / bitir; her adım ``WorkSession`` içine zaman damgalı
/// olay olarak yazılır ve `active.json`'a kaydedilir. Görünür sayaç için saniyelik
/// bir zamanlayıcı vardır ama süre **hiçbir zaman** zamanlayıcıdan hesaplanmaz —
/// Mac uyuyup uyansa sayaç doğru kalır.
///
/// Dinlediği bildirimler:
/// - `.edgelarkAgentSessionDidFinish` → `agentFinished` / `agentWaiting` olayı.
/// - `contextDidChange` (Shell çağırır) → başka projeye geçince `projectSwitched`;
///   oturum **bitmez**.
/// - Aktif projenin `.git/logs/HEAD` dosyası → yeni satır geldiğinde `commit`.
///
/// Yayınladığı bildirimler: `.edgelarkSessionDidStart`, `.edgelarkSessionDidEnd`,
/// `.edgelarkModuleRequestsExpand` (Notlar), `.edgelarkNotesAppendRequest`.
@MainActor
@Observable
public final class SessionEngine {

    // MARK: Gözlemlenen durum

    /// Süren oturum; yoksa `nil`.
    public private(set) var session: WorkSession?
    /// Açılışta `active.json`'da bulunan yarım oturum. Kullanıcı "Devam et" ya da
    /// "Bitir" deyince `nil` olur.
    public private(set) var recovered: WorkSession?
    /// Son biten oturum — özet kartı için. Yeni oturum başlayınca veya kart
    /// kapatılınca `nil` olur.
    public private(set) var lastEnded: WorkSession?
    /// Görünür sayacın referans anı. Zamanlayıcı saniyede bir günceller.
    public private(set) var now: Date = .now
    /// Context Engine'den gelen son bağlam.
    public private(set) var context: WorkContext = .unknown
    /// Kullanıcıya gösterilecek disk hatası. Sessiz veri kaybı yok.
    public private(set) var errorMessage: String?
    /// Panelde geçici olarak gösterilen kısa mesaj (ör. "Notlara eklendi").
    public private(set) var statusMessage: String?
    /// Planlanan süre her dolduğunda artar. Peek şeridi bunu izleyip bir kez nabız atar.
    public private(set) var plannedReachedToken = 0
    /// `shortcuts list` sonucu.
    public private(set) var availableShortcuts: [String] = []
    /// Kısayol listesi çekiliyor.
    public private(set) var isLoadingShortcuts = false

    /// Kullanıcı tercihleri. Görünümler doğrudan okur/yazar.
    @ObservationIgnored public let preferences: SessionPreferences

    // MARK: İç durum

    @ObservationIgnored private let store: SessionStore
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let reminder: SessionReminder
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var wakeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var workQueue: Task<Void, Never>?
    @ObservationIgnored private var commitWatcher: GitCommitWatcher?
    @ObservationIgnored private var lastHeartbeatAt: Date = .distantPast
    @ObservationIgnored private var isStarted = false

    /// Süren oturumun `active.json`'a kaç saniyede bir yenileneceği. Kurtarmada
    /// çökme anı bu hassasiyetle bilinir.
    @ObservationIgnored public var heartbeatInterval: TimeInterval = 30

    /// - Parameters:
    ///   - store: Disk katmanı. Testler geçici klasörlü bir örnek verir.
    ///   - preferences: Tercihler. Testler kendi `UserDefaults` suite'ini verir.
    ///   - notificationCenter: Dinlenen ve yayınlanan bildirimlerin merkezi.
    public init(
        store: SessionStore = .shared,
        preferences: SessionPreferences = .shared,
        notificationCenter: NotificationCenter = .default
    ) {
        self.store = store
        self.preferences = preferences
        self.center = notificationCenter
        self.reminder = SessionReminder(preferences: preferences)
    }

    /// Bkz. `SessionPreferences.deinit` — izole deinit zincirinden kaçınılır.
    /// Zamanlayıcı ve gözlemciler `stop()` ile kapatılır; deinit yalnız bırakır.
    nonisolated deinit {}

    // MARK: Yaşam döngüsü

    /// Motoru çalıştırır: bildirimler dinlenir, `active.json` varsa kurtarma sorulur.
    public func start() {
        guard !isStarted else { return }
        isStarted = true
        installObservers()
        enqueue { [weak self] in
            await self?.loadActiveFromDisk()
        }
    }

    /// Motoru durdurur. Süren oturum `active.json`'da kalır; sonraki açılışta
    /// kurtarma sorulur.
    public func stop() {
        observers.forEach(center.removeObserver)
        observers.removeAll()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        stopTicker()
        commitWatcher?.stop()
        commitWatcher = nil
        if var current = session {
            current.lastActivityAt = .now
            session = current
            persistActive()
        }
        isStarted = false
    }

    // MARK: Oturum eylemleri

    /// Yeni oturum başlatır. Bekleyen bir kurtarma varsa o oturum `abandoned` ile kapanır.
    /// - Parameter plannedDuration: Planlanan süre; `nil` açık uçlu.
    public func begin(plannedDuration: TimeInterval?) {
        guard session == nil else { return }
        if recovered != nil { discardRecovered() }

        let project = context.project
        let fresh = WorkSession.begin(project: project, plannedDuration: plannedDuration, at: .now)
        session = fresh
        lastEnded = nil
        errorMessage = nil
        statusMessage = nil
        preferences.lastPlannedMinutes = plannedDuration.map { Int($0 / 60) }

        persistActive()
        startTicker()
        watchCommits(for: project)
        if plannedDuration != nil { reminder.prepare() }
        applyStartEffects(for: fresh)

        EdgelarkLog.ui.info(
            "Session started: \(project?.name ?? "—", privacy: .public), planned \(plannedDuration.map { SessionFormatting.duration($0) } ?? "open-ended", privacy: .public)"
        )
    }

    /// Duraklatır; sayaç durur, olaylar kaydedilmeye devam eder.
    public func pause() {
        guard var current = session, current.isRunning else { return }
        current.record(.paused)
        session = current
        persistActive()
        stopTicker()
        now = .now
    }

    /// Duraklatılmış oturumu sürdürür.
    public func resume() {
        guard var current = session, current.isPaused else { return }
        current.record(.resumed)
        session = current
        persistActive()
        startTicker()
    }

    /// Duraklat ↔ devam.
    public func togglePause() {
        if session?.isPaused == true { resume() } else { pause() }
    }

    /// Oturumu bitirir. Neden verilmezse: planlanan süre dolmuşsa `completed`,
    /// yoksa `manual`.
    public func end(reason: SessionEndReason? = nil) {
        guard var current = session else { return }
        let resolved = reason ?? (current.hasReachedPlannedDuration ? .completed : .manual)
        current.end(reason: resolved)
        session = nil
        lastEnded = current
        stopTicker()
        commitWatcher?.stop()
        commitWatcher = nil

        enqueue { [weak self] in
            guard let self else { return }
            do {
                try await self.store.archive(current)
                try await self.store.clearActive()
                self.errorMessage = nil
            } catch {
                self.report(error)
            }
        }
        applyEndEffects(for: current)
        EdgelarkLog.ui.info(
            "Session ended: \(resolved.rawValue, privacy: .public), \(SessionFormatting.duration(current.elapsed()), privacy: .public)"
        )
    }

    /// Oturuma serbest olay ekler (ör. `noteEdited`). Oturum yoksa yok sayılır.
    public func record(_ kind: SessionEventKind) {
        guard var current = session, !current.isEnded else { return }
        current.record(kind)
        session = current
        persistActive()
    }

    /// Özet kartını kapatır.
    public func dismissSummary() {
        lastEnded = nil
        statusMessage = nil
    }

    // MARK: Kurtarma

    /// Yarım oturumu sürdürür. Çökme ile şimdi arasındaki boşluk süreye **sayılmaz**:
    /// son kayıt anında `paused`, şimdi `resumed` yazılır.
    public func resumeRecovered() {
        guard var pending = recovered, session == nil else { return }
        if pending.isRunning {
            pending.record(.paused, at: pending.lastActivityAt)
        }
        pending.record(.resumed, at: .now)
        recovered = nil
        session = pending
        errorMessage = nil
        persistActive()
        startTicker()
        watchCommits(for: context.project)
        EdgelarkLog.ui.info("Interrupted session resumed: \(pending.id.uuidString, privacy: .public)")
    }

    /// Yarım oturumu son kayıt anında `abandoned` ile kapatır ve arşivler.
    public func discardRecovered() {
        guard var pending = recovered else { return }
        pending.end(reason: .abandoned, at: pending.lastActivityAt)
        recovered = nil
        lastEnded = pending
        enqueue { [weak self] in
            guard let self else { return }
            do {
                try await self.store.archive(pending)
                try await self.store.clearActive()
            } catch {
                self.report(error)
            }
        }
        EdgelarkLog.ui.info("Interrupted session closed: \(pending.id.uuidString, privacy: .public)")
    }

    // MARK: Bağlam

    /// Kullanıcı başka bir projeye geçti. Oturum sürüyorsa `projectSwitched` yazılır
    /// ve commit izleyicisi yeni projeye taşınır; oturum **bitmez**. Proje
    /// çözümlenemeyen bağlamlar (Safari, Finder…) gürültü sayılır, kaydedilmez.
    public func contextDidChange(_ context: WorkContext) {
        self.context = context
        guard var current = session, !current.isEnded, let project = context.project else { return }
        guard project.id != current.currentProjectID else { return }

        if current.projectID == nil, !current.events.contains(where: {
            if case .projectSwitched = $0.kind { return true }
            return false
        }) {
            // Oturum projesiz başladı; ilk çözümlenen proje oturumun projesi olur.
            current.projectID = project.id
            current.projectName = project.name
        } else {
            current.record(.projectSwitched(projectID: project.id, projectName: project.name))
        }
        session = current
        persistActive()
        watchCommits(for: project)
    }

    // MARK: Notlar

    /// Son biten oturumun özetini Notlar'a gönderir ve Notlar panelini açar.
    public func appendLastSessionToNotes() {
        guard let ended = lastEnded else { return }
        let text = SessionFormatting.markdownSummary(for: ended)
        center.post(
            name: .edgelarkNotesAppendRequest,
            object: nil,
            userInfo: [
                EdgelarkSessionNotificationKey.text: text,
                EdgelarkSessionNotificationKey.sourceModuleID: ModuleID.session.rawValue,
            ]
        )
        requestNotesPanel(reason: "session-summary")
        statusMessage = String(localized: "Added to Notes")
    }

    // MARK: Kısayollar

    /// `shortcuts list` çalıştırıp kullanılabilir kısayolları tazeler.
    public func refreshShortcuts() async {
        guard !isLoadingShortcuts else { return }
        isLoadingShortcuts = true
        defer { isLoadingShortcuts = false }
        availableShortcuts = await FocusShortcuts.list()
    }

    /// `shortcuts` aracı bu makinede var mı?
    public var isShortcutsToolAvailable: Bool { FocusShortcuts.isAvailable }

    /// Panelde "Focus için bir Kısayol bağla" ipucu gösterilsin mi?
    public var needsFocusShortcutHint: Bool {
        preferences.focusShortcutEnabled
            && preferences.focusShortcutName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: Türetilen değerler

    /// Süren oturumun odak süresi; oturum yoksa 0.
    public var elapsed: TimeInterval { session?.elapsed(at: now) ?? 0 }

    /// Planlanan süreye oran; açık uçlu veya oturum yoksa `nil`.
    public var progress: Double? { session?.progress(at: now) }

    /// Planlanan süreden kalan; açık uçlu veya oturum yoksa `nil`.
    public var remaining: TimeInterval? { session?.remaining(at: now) }

    /// Panel alt başlığı: oturumun projesi, yoksa bağlamdaki proje.
    public var displayProjectName: String? {
        session?.currentProjectName ?? recovered?.currentProjectName ?? context.project?.name
    }

    // MARK: - Zamanlayıcı

    private func startTicker() {
        stopTicker()
        now = .now
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.tick()
            }
        }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    /// Saniyelik tık: sayacı tazeler, planlanan süreyi kontrol eder, kalp atışı yazar.
    private func tick() {
        now = .now
        guard var current = session, current.isRunning else { return }

        if let planned = current.plannedDuration,
           !current.hasReachedPlannedDuration,
           current.elapsed(at: now) >= planned {
            current.record(.plannedDurationReached, at: now)
            session = current
            persistActive()
            plannedReachedToken &+= 1
            reminder.notifyPlannedDurationReached(for: current)
            return
        }

        if now.timeIntervalSince(lastHeartbeatAt) >= heartbeatInterval {
            current.lastActivityAt = now
            session = current
            persistActive()
        }
    }

    // MARK: - Bildirimler

    private func installObservers() {
        observers.append(center.addObserver(
            forName: .edgelarkAgentSessionDidFinish, object: nil, queue: .main
        ) { [weak self] note in
            // `Notification` Sendable değil; değerler closure sınırını geçmeden çıkarılır.
            let providerID = note.userInfo?[EdgelarkNotificationKey.providerID] as? String ?? ""
            let title = note.userInfo?[EdgelarkNotificationKey.title] as? String ?? ""
            let state = note.userInfo?[EdgelarkNotificationKey.state] as? String ?? ""
            MainActor.assumeIsolated {
                self?.handleAgentTransition(providerID: providerID, title: title, state: state)
            }
        })

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Bir agent koşmayı bıraktı: oturum sürüyorsa olay yazılır.
    private func handleAgentTransition(providerID: String, title: String, state: String) {
        guard session != nil else { return }
        let label = title.isEmpty ? providerID : title
        switch state {
        case SessionState.finished.rawValue:
            record(.agentFinished(providerID: providerID, title: label))
        case SessionState.waitingForInput.rawValue:
            record(.agentWaiting(providerID: providerID, title: label))
        default:
            break
        }
    }

    // MARK: - Commit izleme

    /// Aktif projenin `.git/logs/HEAD` dosyasını izler. Oturum yoksa izleme yapılmaz.
    private func watchCommits(for project: Project?) {
        commitWatcher?.stop()
        commitWatcher = nil
        guard session != nil, let project else { return }

        guard let watcher = GitCommitWatcher(projectRoot: project.root, handler: { [weak self] entries in
            let subjects = entries.filter(\.isCommit).map(\.subject)
            guard !subjects.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.recordCommits(subjects)
            }
        }) else {
            EdgelarkLog.ui.debug("Commit watching: not a repo — \(project.name, privacy: .public)")
            return
        }

        if watcher.start() {
            commitWatcher = watcher
        } else {
            EdgelarkLog.ui.debug("Commit izleme: logs/HEAD yok — \(project.name, privacy: .public)")
        }
    }

    private func recordCommits(_ subjects: [String]) {
        guard var current = session, !current.isEnded else { return }
        for subject in subjects {
            current.record(.commit(subject: subject))
        }
        session = current
        persistActive()
    }

    // MARK: - Sistem etkileri

    /// Başlatırken: Rahatsız Etmeyin kısayolu, `edgelarkSessionDidStart`, Notlar paneli.
    private func applyStartEffects(for session: WorkSession) {
        if preferences.focusShortcutEnabled {
            let name = preferences.focusShortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { runShortcut(name) }
        }

        var info = userInfo(for: session)
        info[EdgelarkSessionNotificationKey.plannedSeconds] = session.plannedDuration.map { String(Int($0)) } ?? ""
        center.post(name: .edgelarkSessionDidStart, object: nil, userInfo: info)

        if preferences.opensNotes {
            requestNotesPanel(reason: "session-started")
        }
    }

    /// Bitirirken: bitiş kısayolu (varsa) ve `edgelarkSessionDidEnd`.
    private func applyEndEffects(for session: WorkSession) {
        if preferences.focusShortcutEnabled {
            let name = preferences.focusEndShortcutName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { runShortcut(name) }
        }

        var info = userInfo(for: session)
        info[EdgelarkSessionNotificationKey.reason] = session.endReason?.rawValue ?? ""
        info[EdgelarkSessionNotificationKey.elapsedSeconds] = String(Int(session.elapsed()))
        center.post(name: .edgelarkSessionDidEnd, object: nil, userInfo: info)
    }

    private func userInfo(for session: WorkSession) -> [String: String] {
        [
            EdgelarkSessionNotificationKey.sessionID: session.id.uuidString,
            EdgelarkSessionNotificationKey.projectID: session.currentProjectID ?? "",
            EdgelarkSessionNotificationKey.projectName: session.currentProjectName ?? "",
            EdgelarkSessionNotificationKey.musicRequested: preferences.musicEnabled ? "true" : "false",
        ]
    }

    private func requestNotesPanel(reason: String) {
        center.post(
            name: .edgelarkModuleRequestsExpand,
            object: nil,
            userInfo: [
                EdgelarkModuleNotification.moduleIDKey: ModuleID.notes.rawValue,
                EdgelarkNotificationKey.reason: reason,
            ]
        )
    }

    /// Kısayolu MainActor dışında çalıştırır; başarısızlık panelde görünür.
    private func runShortcut(_ name: String) {
        Task { [weak self] in
            let succeeded = await FocusShortcuts.run(name)
            guard let self else { return }
            if succeeded {
                EdgelarkLog.ui.info("Shortcut ran: \(name, privacy: .public)")
            } else {
                self.statusMessage = String(localized: "Couldn't run shortcut: \(name)")
                EdgelarkLog.ui.error("Couldn't run shortcut: \(name, privacy: .public)")
            }
        }
    }

    // MARK: - Disk

    private func loadActiveFromDisk() async {
        do {
            guard let stored = try await store.loadActive() else { return }
            if stored.isEnded {
                try await store.archive(stored)
                try await store.clearActive()
                return
            }
            recovered = stored
            EdgelarkLog.ui.info("Found an interrupted session: \(stored.id.uuidString, privacy: .public)")
        } catch {
            report(error)
        }
    }

    /// Süren oturumu `active.json`'a yazar. Yazma sırası korunur.
    private func persistActive() {
        guard let snapshot = session else { return }
        lastHeartbeatAt = .now
        enqueue { [weak self] in
            guard let self else { return }
            do {
                try await self.store.saveActive(snapshot)
                self.errorMessage = nil
            } catch {
                self.report(error)
            }
        }
    }

    private func report(_ error: any Error) {
        if let storeError = error as? FileStoreError {
            errorMessage = storeError.shortDescription
        } else {
            errorMessage = error.localizedDescription
        }
        EdgelarkLog.store.error("Session: \(error.localizedDescription, privacy: .public)")
    }

    /// Disk işlerini sıraya alır: `saveActive` ardından `archive` gelirse sıra bozulmaz.
    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = workQueue
        workQueue = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    /// Testler için: sıradaki tüm disk işlerinin bitmesini bekler.
    public func drainPendingWork() async {
        await workQueue?.value
    }
}
