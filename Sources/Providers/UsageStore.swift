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
    /// Son yoklama turunun bittiği an.
    public private(set) var lastSweepAt: Date?

    /// Zamanlayıcı aralığı.
    public var pollInterval: TimeInterval

    /// Oturum durum değişimlerinin bildirileceği geri çağrı.
    /// Agent HUD burayı doldurur; mağaza bildirim/US arayüzü bilmez.
    @ObservationIgnored
    public var onSessionTransition: (@MainActor (SessionTransition) -> Void)?

    @ObservationIgnored private let providers: [any UsageProvider]
    @ObservationIgnored private let backoff: ProviderBackoff
    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private var sweepTask: Task<Void, Never>?
    @ObservationIgnored private var inFlight: [ProviderID: Task<Void, Never>] = [:]
    @ObservationIgnored private var knownStates: [String: SessionState] = [:]
    /// Oturumun en son `running`'e geçtiği an — `SessionTransition.runDuration` için.
    @ObservationIgnored private var runningSince: [String: Date] = [:]
    @ObservationIgnored private var watcher: AgentFileWatcher?

    /// - Parameters:
    ///   - providers: yoklanacak sağlayıcılar; panelde bu sırayla görünürler.
    ///   - pollInterval: zamanlayıcı aralığı.
    ///   - backoff: geri çekilme deposu.
    ///   - cacheDirectory: son geçerli okumanın yazılacağı dizin.
    public init(
        providers: [any UsageProvider] = UsageStore.defaultProviders(),
        pollInterval: TimeInterval = 60,
        backoff: ProviderBackoff = .shared,
        cacheDirectory: URL = PerchPaths.applicationSupport
    ) {
        self.providers = providers
        self.pollInterval = pollInterval
        self.backoff = backoff
        self.cacheURL = cacheDirectory.appendingPathComponent("usage-snapshots.json")
        self.snapshots = Self.placeholders(for: providers)
        restoreCache()
    }

    /// Perch'in varsayılan sağlayıcı dizilimi. Claude Code önce gelir: ürünün
    /// ilk kancası odur.
    public static func defaultProviders() -> [any UsageProvider] {
        [
            ClaudeCodeProvider(),
            CodexProvider(),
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
        watcher?.stop()
        watcher = nil
        for task in inFlight.values { task.cancel() }
        inFlight.removeAll()
    }

    /// Tüm sağlayıcıları sırayla yoklar.
    public func refreshAll() async {
        for provider in providers {
            await refresh(provider.id)
        }
        lastSweepAt = .now
    }

    /// Tek bir sağlayıcıyı yoklar. Satıra tıklandığında bu çağrılır.
    public func refresh(_ id: ProviderID, force: Bool = false) async {
        if let existing = inFlight[id] {
            await existing.value
            return
        }
        guard let provider = providers.first(where: { $0.id == id }) else { return }

        if !force, await !backoff.mayFetch(id) {
            let state = await backoff.state(for: id)
            PerchLog.provider.debug(
                "\(id.rawValue, privacy: .public): geri çekilme sürüyor (\(Int(state.delay), privacy: .public) sn)"
            )
            return
        }

        let task = Task { [weak self] in
            guard let self else { return }
            await self.perform(provider)
        }
        inFlight[id] = task
        refreshing.insert(id)
        await task.value
        refreshing.remove(id)
        inFlight[id] = nil
    }

    // MARK: - Yoklama

    private func perform(_ provider: any UsageProvider) async {
        let id = provider.id
        do {
            // `fetch()` nonisolated async'tir: MainActor'dan çıkıp havuzda koşar.
            let snapshot = try await provider.fetch()
            await backoff.recordSuccess(id)
            apply(snapshot, displayName: provider.displayName)
        } catch is CancellationError {
            PerchLog.provider.debug("\(id.rawValue, privacy: .public): yoklama iptal edildi")
        } catch {
            let state = await backoff.recordFailure(id)
            PerchLog.provider.error(
                """
                \(id.rawValue, privacy: .public) yoklaması başarısız: \
                \(error.localizedDescription, privacy: .public) — \
                sonraki deneme \(Int(state.delay), privacy: .public) sn sonra
                """
            )
            degrade(id, error: error)
        }
    }

    /// Başarılı okumayı yayımlar, oturum geçişlerini bildirir, diske yazar.
    private func apply(_ snapshot: ProviderSnapshot, displayName: String) {
        emitTransitions(for: snapshot, displayName: displayName)
        replace(snapshot)
        persistCache()
    }

    /// Başarısız okumadan sonra son geçerli görüntüyü **koruyup** işaretler.
    private func degrade(_ id: ProviderID, error: any Error) {
        guard let index = snapshots.firstIndex(where: { $0.providerID == id }) else { return }
        var snapshot = snapshots[index]

        if case ProviderError.notAuthenticated(let what) = error {
            snapshot.status = .needsAuth
            snapshot.authHint = "\(what) için oturum açılmamış."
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
        let home = PerchPaths.home
        let paths = [
            home.appendingPathComponent(".claude/sessions").path,
            home.appendingPathComponent(".claude/projects").path,
            home.appendingPathComponent(".codex/sessions").path,
        ]
        let watcher = AgentFileWatcher(paths: paths) { [weak self] changed in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if changed.contains(where: { $0.contains("/.claude/") }) {
                    await self.refresh(ProviderID.claudeCode, force: true)
                }
                if changed.contains(where: { $0.contains("/.codex/") }) {
                    await self.refresh(ProviderID.codex, force: true)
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
                note: "Henüz okunmadı."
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
            PerchLog.store.error("Kullanım önbelleği çözümlenemedi, yok sayılıyor")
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

    private func persistCache() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let payload = snapshots.filter { $0.capturedAt > .distantPast }
        guard let data = try? encoder.encode(payload) else { return }
        try? data.write(to: cacheURL, options: .atomic)
    }
}
