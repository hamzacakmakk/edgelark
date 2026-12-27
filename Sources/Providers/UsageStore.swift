import Foundation
import Observation

/// Bir oturumun durum değişimi. Agent HUD bunu bildirime çevirir.
nonisolated public struct SessionTransition: Hashable, Sendable, Identifiable {
    public var session: AgentSession
    public var previousState: SessionState
    public var newState: SessionState
    /// Bildirim başlığında kullanılan sağlayıcı adı.
    public var providerDisplayName: String
    public var observedAt: Date
    /// Oturumun bu geçişten önce kesintisiz `running` kaldığı süre; bilinmiyorsa `nil`.
    /// Kısa turlar (kullanıcı sohbet ediyor) ile uzun agent koşularını ayırmak için.
    public var runDuration: TimeInterval?

    public var id: String { "\(session.providerID.rawValue)/\(session.id)/\(newState.rawValue)" }

    public init(
        session: AgentSession,
        previousState: SessionState,
        newState: SessionState,
        providerDisplayName: String,
        observedAt: Date = .now,
        runDuration: TimeInterval? = nil
    ) {
        self.session = session
        self.previousState = previousState
        self.newState = newState
        self.providerDisplayName = providerDisplayName
        self.observedAt = observedAt
        self.runDuration = runDuration
    }

    /// Kullanıcıyı ilgilendiren geçiş: koşan bir agent durdu.
    public var isCompletion: Bool {
        previousState == .running && (newState == .finished || newState == .waitingForInput)
    }
}

/// Tüm sağlayıcıları yoklayan, son geçerli okumayı diskte tutan ve sonucu
/// MainActor'da yayımlayan mağaza.
///
/// Sağlayıcılar `nonisolated`'dır ve `fetch()` MainActor dışında koşar; bu sınıf
/// yalnız sonucu alıp yayımlar. Arayüzün tek veri kaynağı budur.
///
/// **Uydurma sayı yok:** bir yoklama başarısız olursa son geçerli okuma
/// korunur ama durumu `stale`/`needsAuth`/`error` olarak işaretlenir. Hiçbir
/// koşulda sıfır ya da tahmini bir oran üretilmez.
@MainActor
@Observable
public final class UsageStore {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}


    /// Sağlayıcı sırasına göre son görüntüler.
    public private(set) var snapshots: [ProviderSnapshot] = []
    /// O an yoklanan sağlayıcılar — satırda ilerleme göstergesi için.
    public private(set) var refreshing: Set<ProviderID> = []
    /// Son tam yoklama turunun bittiği an. Panel "son güncelleme" için bunu gösterir;
    /// ``refreshIfStale(olderThan:)`` buna bakar.
    public private(set) var lastRefreshedAt: Date?
    /// Eski ad; ``lastRefreshedAt`` ile aynı.
    public var lastSweepAt: Date? { lastRefreshedAt }

    /// Zamanlayıcı aralığı.
    public var pollInterval: TimeInterval

    /// Varsayılan yoklama aralığı. Kota resmî uçtan okunduğu için 60 sn
    /// gereksiz gecikmeydi; 30 sn hem uca nazik hem "direkt güncel".
    public static let defaultPollInterval: TimeInterval = 30
    /// Bir limit sıfırlandığında, satıcının sayıyı güncellemesi için bırakılan pay.
    public static let resetSlack: TimeInterval = 2
    /// Tek bir sağlayıcı yoklamasının en uzun süresi. İki kota isteği (401
    /// sonrası yeniden deneme) 2 × 15 sn, keychain kurtarması 3 sn; açık bir
    /// keychain diyaloğuna da pay kalır. Aşan yoklama bırakılır, diğerleri beklemez.
    public static let defaultFetchDeadline: TimeInterval = 60
    /// Diske yazmadan önce birikme süresi: dosya izleyicisi saniyede bir sonuç
    /// üretirken her biri için JSON kodlayıp yazmak gereksizdi.
    static let persistDelay: Duration = .seconds(2)

    /// Oturum durum değişimlerinin bildirileceği geri çağrı.
    /// Agent HUD burayı doldurur; mağaza bildirim/US arayüzü bilmez.
    @ObservationIgnored
    public var onSessionTransition: (@MainActor (SessionTransition) -> Void)?

    @ObservationIgnored private let providers: [any UsageProvider]
    @ObservationIgnored private let backoff: ProviderBackoff
    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private var sweepTask: Task<Void, Never>?
    /// Süren tam tur — ikinci `refreshAll()` yenisini başlatmaz, buna katılır.
    @ObservationIgnored private var sweepInFlight: Task<Void, Never>?
    /// En yakın sıfırlanma anını bekleyen zamanlayıcı.
    @ObservationIgnored private var resetTask: Task<Void, Never>?
    @ObservationIgnored private var scheduledReset: Date?
    @ObservationIgnored private var inFlight: [ProviderID: Task<Void, Never>] = [:]
    @ObservationIgnored private var knownStates: [String: SessionState] = [:]
    /// Oturumun en son `running`'e geçtiği an — `SessionTransition.runDuration` için.
    @ObservationIgnored private var runningSince: [String: Date] = [:]
    @ObservationIgnored private var watcher: AgentFileWatcher?
    @ObservationIgnored private let fetchDeadline: TimeInterval
    /// Süresini aşıp bırakılan, ama hâlâ bitmemiş yoklamalar. Biri sürerken o
    /// sağlayıcıya yenisi başlatılmaz: asılı senkron çağrılar (keychain)
    /// birikip iş parçacığı havuzunu tüketmesin.
    @ObservationIgnored private var abandoned: [ProviderID: Task<ProviderSnapshot, any Error>] = [:]
    /// Ertelenmiş önbellek yazımı.
    @ObservationIgnored private var persistTask: Task<Void, Never>?

    /// - Parameters:
    ///   - providers: yoklanacak sağlayıcılar; panelde bu sırayla görünürler.
    ///   - pollInterval: zamanlayıcı aralığı.
    ///   - backoff: geri çekilme deposu.
    ///   - cacheDirectory: son geçerli okumanın yazılacağı dizin.
    ///   - fetchDeadline: tek bir sağlayıcı yoklamasının en uzun süresi.
    public init(
        providers: [any UsageProvider] = UsageStore.defaultProviders(),
        pollInterval: TimeInterval = UsageStore.defaultPollInterval,
        backoff: ProviderBackoff = .shared,
        cacheDirectory: URL = EdgelarkPaths.applicationSupport,
        fetchDeadline: TimeInterval = UsageStore.defaultFetchDeadline
    ) {
        self.providers = providers
        self.pollInterval = pollInterval
        self.backoff = backoff
        self.fetchDeadline = fetchDeadline
        self.cacheURL = cacheDirectory.appendingPathComponent("usage-snapshots.json")
        self.snapshots = Self.placeholders(for: providers)
        restoreCache()
    }

    /// Edgelark'ın varsayılan sağlayıcı dizilimi. Claude Code önce gelir: ürünün
    /// ilk kancası odur. Resmî kota kaynakları **yalnız burada** bağlanır;
    /// testler sağlayıcıları yerel/sahte kaynaklarla kurar.
    public static func defaultProviders() -> [any UsageProvider] {
        let claudeRoot = EdgelarkPaths.home.appendingPathComponent(".claude", isDirectory: true)
        let codexRoot = EdgelarkPaths.home.appendingPathComponent(".codex", isDirectory: true)
        return [
            ClaudeCodeProvider(root: claudeRoot, official: .live(configDirectory: claudeRoot)),
            CodexProvider(root: codexRoot, official: .live(root: codexRoot)),
            CursorProvider(),
            CopilotProvider(),
        ]
    }

    // MARK: - Sorgu

    /// Verilen sağlayıcının son görüntüsü.
    public func snapshot(for id: ProviderID) -> ProviderSnapshot? {
        snapshots.first { $0.providerID == id }
    }

    /// Verilen sağlayıcının kullanıcıya gösterilen adı.
    public func displayName(for id: ProviderID) -> String {
        providers.first { $0.id == id }?.displayName ?? id.rawValue
    }

    /// Verilen sağlayıcının satır sembolü.
    public func symbolName(for id: ProviderID) -> String {
        providers.first { $0.id == id }?.symbolName ?? "circle.hexagongrid"
    }

    /// Tüm sağlayıcılardaki oturumlar, en son etkinliğe göre.
    public var allSessions: [AgentSession] {
        snapshots.flatMap(\.sessions).sorted { $0.updatedAt > $1.updatedAt }
    }

    // MARK: - Yaşam döngüsü

    /// Zamanlayıcıyı ve dosya izlemeyi başlatır.
    public func start() {
        guard sweepTask == nil else { return }
        startWatching()
        sweepTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAll()
                try? await Task.sleep(for: .seconds(self.pollInterval))
            }
        }
    }

    /// Zamanlayıcıyı ve izlemeyi durdurur.
    public func stop() {
        sweepTask?.cancel()
        sweepTask = nil
        resetTask?.cancel()
        resetTask = nil
        scheduledReset = nil
        watcher?.stop()
        watcher = nil
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
        // Kapanışta bekleyen yazım kaybolmasın; bir kez, ana iş parçacığında.
        if persistTask != nil {
            persistTask?.cancel()
            persistTask = nil
            Self.writeCache(cachePayload, to: cacheURL)
        }
    }

    /// Tüm sağlayıcıları sırayla yoklar. **Tek uçuş:** bir tur sürerken gelen
    /// ikinci çağrı yeni tur başlatmaz, sürene katılıp onun bitmesini bekler —
    /// zamanlayıcı, panel açılışı ve kullanıcı tıklaması üst üste gelince uca
    /// üç istek gitmez.
    public func refreshAll() async {
        if let sweepInFlight {
            await sweepInFlight.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            for provider in self.providers {
                await self.refresh(provider.id)
            }
        }
        sweepInFlight = task
        await task.value
        sweepInFlight = nil
        lastRefreshedAt = .now
    }

    /// Son tam tur verilen süreden eskiyse yeniler; değilse hiçbir şey yapmaz.
    ///
    /// Panel açıldığında çağrılır: zamanlayıcı az önce geçtiyse boşa istek
    /// atılmaz, geçmediyse kullanıcı taze sayı görür.
    public func refreshIfStale(olderThan maxAge: TimeInterval = 10, now: Date = .now) async {
        if let lastRefreshedAt, now.timeIntervalSince(lastRefreshedAt) < maxAge { return }
        await refreshAll()
    }

    /// Panel ilk açıldığında ya da kullanıcı `needsAuth` satırına tıkladığında.
    ///
    /// Keychain okuyan sağlayıcılara bir sonraki okumada macOS izin diyaloğunu
    /// gösterme hakkı verir ve onları hemen yoklar. Uygulama açılışında ya da
    /// zamanlayıcıdan **asla** çağrılmaz (`PLAN.md` §5.10).
    public func grantKeychainPrompt() async {
        var granted: [ProviderID] = []
        for provider in providers {
            guard let prompting = provider as? any KeychainPromptGranting else { continue }
            prompting.allowKeychainPrompt()
            granted.append(provider.id)
        }
        for id in granted {
            await refresh(id, force: true)
        }
    }

    /// Diyalog hakkı verilmiş ve henüz harcanmamış bir sağlayıcı var mı?
    public var isKeychainPromptPending: Bool {
        providers.contains { ($0 as? any KeychainPromptGranting)?.isKeychainPromptPending == true }
    }

    /// Tek bir sağlayıcıyı yoklar. Satıra tıklandığında bu çağrılır.
    ///
    /// - Parameter trigger: `.localChange` dosya izleyicisinden gelir; sağlayıcı
    ///   satıcı ucuna gitmeden son resmî okumayı yeniden kullanabilir.
    public func refresh(_ id: ProviderID, force: Bool = false, trigger: FetchTrigger = .scheduled) async {
        if let existing = inFlight[id] {
            await existing.value
            return
        }
        guard let provider = providers.first(where: { $0.id == id }) else { return }

        if !force, await !backoff.mayFetch(id) {
            let state = await backoff.state(for: id)
            EdgelarkLog.provider.debug(
                "\(id.rawValue, privacy: .public): backing off (\(Int(state.delay), privacy: .public) s)"
            )
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.perform(provider, trigger: trigger)
        }
        inFlight[id] = task
        refreshing.insert(id)
        await task.value
        refreshing.remove(id)
        inFlight[id] = nil
    }

    // MARK: - Yoklama

    private func perform(_ provider: any UsageProvider, trigger: FetchTrigger) async {
        let id = provider.id
        if abandoned[id] != nil {
            EdgelarkLog.provider.error("\(id.rawValue, privacy: .public): previous poll still hanging, skipping")
            return
        }
        // `fetch()` nonisolated async'tir: MainActor'dan çıkıp havuzda koşar.
        let work = Task.detached { try await provider.fetch(trigger: trigger) }
        do {
            let snapshot = try await ProviderIO.awaitResult(of: work, deadline: fetchDeadline)
            await backoff.recordSuccess(id)
            apply(snapshot, displayName: provider.displayName)
        } catch is CancellationError {
            EdgelarkLog.provider.debug("\(id.rawValue, privacy: .public): poll cancelled")
        } catch {
            if case ProviderError.timedOut = error { abandon(work, for: id) }
            let state = await backoff.recordFailure(id)
            EdgelarkLog.provider.error(
                """
                \(id.rawValue, privacy: .public) poll failed: \
                \(error.localizedDescription, privacy: .public) — \
                next attempt in \(Int(state.delay), privacy: .public) s
                """
            )
            degrade(id, error: error)
        }
    }

    /// Süresi dolan yoklamayı kenara koyar; bitince (iptali duyarsa hemen,
    /// senkron bir çağrıda asılıysa o dönünce) sağlayıcı yeniden yoklanabilir.
    private func abandon(_ work: Task<ProviderSnapshot, any Error>, for id: ProviderID) {
        abandoned[id] = work
        Task { [weak self] in
            _ = await work.result
            self?.abandoned[id] = nil
        }
    }

    /// Başarılı okumayı yayımlar, oturum geçişlerini bildirir, diske yazar.
    private func apply(_ snapshot: ProviderSnapshot, displayName: String) {
        emitTransitions(for: snapshot, displayName: displayName)
        replace(snapshot)
        schedulePersist()
        scheduleResetRefresh()
    }

    // MARK: - Sıfırlanma zamanlayıcısı

    /// Görüntülerdeki en yakın gelecek sıfırlanma anı ve sahibi.
    ///
    /// Saf ve `static`: test doğrudan çağırır.
    nonisolated public static func earliestFutureReset(
        in snapshots: [ProviderSnapshot],
        after now: Date
    ) -> (providerID: ProviderID, at: Date)? {
        var best: (ProviderID, Date)?
        for snapshot in snapshots {
            for limit in snapshot.limits {
                guard let resetsAt = limit.window.resetsAt, resetsAt > now else { continue }
                if best == nil || resetsAt < best!.1 { best = (snapshot.providerID, resetsAt) }
            }
        }
        return best.map { (providerID: $0.0, at: $0.1) }
    }

    /// En yakın sıfırlanma anından `resetSlack` sonra ilgili sağlayıcıyı
    /// yeniden yoklar: kullanıcı "%100 doldu"dan "sıfırlandı"ya geçişi
    /// 30 sn'lik zamanlayıcıyı beklemeden görür.
    private func scheduleResetRefresh() {
        guard sweepTask != nil else { return }
        guard let next = Self.earliestFutureReset(in: snapshots, after: .now) else {
            resetTask?.cancel()
            resetTask = nil
            scheduledReset = nil
            return
        }
        let fireAt = next.at.addingTimeInterval(Self.resetSlack)
        if scheduledReset == fireAt, resetTask != nil { return }
        resetTask?.cancel()
        scheduledReset = fireAt
        let id = next.providerID
        resetTask = Task { [weak self] in
            let delay = max(0, fireAt.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.scheduledReset = nil
            EdgelarkLog.store.debug("\(id.rawValue, privacy: .public): reset time passed, polling again")
            await self.refresh(id, force: true)
        }
    }

    /// Başarısız okumadan sonra son geçerli görüntüyü **koruyup** işaretler.
    private func degrade(_ id: ProviderID, error: any Error) {
        guard let index = snapshots.firstIndex(where: { $0.providerID == id }) else { return }
        var snapshot = snapshots[index]

        if case ProviderError.notAuthenticated(let what) = error {
            snapshot.status = .needsAuth
            snapshot.authHint = String(localized: "Not signed in to \(what).")
        } else if snapshot.limits.contains(where: { $0.consumption != nil }) || !snapshot.sessions.isEmpty {
            // Elimizde gerçek bir okuma var: sil yerine "eski" olarak işaretle.
            snapshot.status = .stale(since: snapshot.capturedAt)
        } else {
            snapshot.status = .error(error.localizedDescription)
        }
        snapshots[index] = snapshot
    }

    private func replace(_ snapshot: ProviderSnapshot) {
        if let index = snapshots.firstIndex(where: { $0.providerID == snapshot.providerID }) {
            snapshots[index] = snapshot
        } else {
            snapshots.append(snapshot)
        }
    }

    // MARK: - Oturum geçişleri

    private func emitTransitions(for snapshot: ProviderSnapshot, displayName: String) {
        var seen: Set<String> = []
        for session in snapshot.sessions {
            let key = "\(session.providerID.rawValue)/\(session.id)"
            seen.insert(key)
            let previous = knownStates[key]
            knownStates[key] = session.state
            if session.state == .running, previous != .running {
                runningSince[key] = snapshot.capturedAt
            }
            guard let previous, previous != session.state else { continue }
            let runDuration = runningSince[key].map { snapshot.capturedAt.timeIntervalSince($0) }
            if session.state != .running { runningSince[key] = nil }
            let transition = SessionTransition(
                session: session,
                previousState: previous,
                newState: session.state,
                providerDisplayName: displayName,
                observedAt: snapshot.capturedAt,
                runDuration: runDuration
            )
            onSessionTransition?(transition)
        }
        // Görüntüden düşen oturumlar için kayıt tutmayı bırak.
        let prefix = "\(snapshot.providerID.rawValue)/"
        for key in knownStates.keys where key.hasPrefix(prefix) && !seen.contains(key) {
            knownStates[key] = nil
            runningSince[key] = nil
        }
    }

    // MARK: - Dosya izleme

    private func startWatching() {
        let home = EdgelarkPaths.home
        let paths = [
            home.appendingPathComponent(".claude/sessions").path,
            home.appendingPathComponent(".claude/projects").path,
            home.appendingPathComponent(".codex/sessions").path,
        ]
        let watcher = AgentFileWatcher(paths: paths) { [weak self] changed in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Yerel değişiklik: oturumlar hemen okunur, resmî kota son
                // 60 sn içinde okunduysa uca gidilmez.
                if changed.contains(where: { $0.contains("/.claude/") }) {
                    await self.refresh(ProviderID.claudeCode, force: true, trigger: .localChange)
                }
                if changed.contains(where: { $0.contains("/.codex/") }) {
                    await self.refresh(ProviderID.codex, force: true, trigger: .localChange)
                }
            }
        }
        watcher.start()
        self.watcher = watcher
    }

    // MARK: - Kalıcılık

    /// Sağlayıcı başına boş, durumu "henüz okunmadı" olan başlangıç görüntüleri.
    private static func placeholders(for providers: [any UsageProvider]) -> [ProviderSnapshot] {
        providers.map { provider in
            ProviderSnapshot(
                providerID: provider.id,
                fidelity: provider.fidelity,
                status: .stale(since: .distantPast),
                capturedAt: .distantPast,
                note: String(localized: "Not read yet.")
            )
        }
    }

    /// Diskteki son geçerli okumaları geri yükler ve **eski** olarak işaretler.
    ///
    /// Launch'lar arası süreklilik: uygulama açılır açılmaz panel boş değil,
    /// ama gösterdiği her sayının yanında "eski" işareti var.
    private func restoreCache() {
        guard let data = try? Data(contentsOf: cacheURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let cached = try? decoder.decode([ProviderSnapshot].self, from: data) else {
            EdgelarkLog.store.error("Couldn't decode usage cache, ignoring it")
            return
        }
        for var snapshot in cached {
            guard providers.contains(where: { $0.id == snapshot.providerID }) else { continue }
            if case .ok = snapshot.status {
                snapshot.status = .stale(since: snapshot.capturedAt)
            }
            // Açılışta biten oturumlar için bildirim gönderilmemeli: durumları
            // "bilinen" olarak tohumla, geçiş üretme.
            for session in snapshot.sessions {
                knownStates["\(session.providerID.rawValue)/\(session.id)"] = session.state
            }
            replace(snapshot)
        }
    }

    private var cachePayload: [ProviderSnapshot] {
        snapshots.filter { $0.capturedAt > .distantPast }
    }

    /// Yazımı `persistDelay` kadar erteler; aradaki sonuçlar tek yazımda birleşir.
    /// Kodlama ve yazma MainActor dışında yapılır.
    private func schedulePersist() {
        guard persistTask == nil else { return }
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: Self.persistDelay)
            guard !Task.isCancelled, let self else { return }
            self.persistTask = nil
            await Self.writeCacheInBackground(self.cachePayload, to: self.cacheURL)
        }
    }

    @concurrent
    nonisolated private static func writeCacheInBackground(_ payload: [ProviderSnapshot], to url: URL) async {
        writeCache(payload, to: url)
    }

    nonisolated private static func writeCache(_ payload: [ProviderSnapshot], to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
