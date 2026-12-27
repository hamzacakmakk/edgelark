import Foundation

/// FSEvents geri çağrısı. C fonksiyon işaretçisine dönüşebilmesi için hem
/// yakalamasız hem `nonisolated` olmak zorundadır.
private nonisolated func edgelarkFSEventsCallback(
    _ stream: ConstFSEventStreamRef,
    _ info: UnsafeMutableRawPointer?,
    _ eventCount: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _ eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    _ eventIDs: UnsafePointer<FSEventStreamEventId>
) {
    guard let info, eventCount > 0 else { return }
    let watcher = Unmanaged<AgentFileWatcher>.fromOpaque(info).takeUnretainedValue()
    let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
    watcher.dispatch(paths: paths)
}

/// Agent sağlayıcılarının veri dizinlerini FSEvents ile izler.
///
/// Zamanlayıcı 60 sn'de bir yoklarken bu izleyici, `~/.claude/sessions/` gibi
/// dizinlere dokunulduğu anda haber verir: bir agent bittiğinde HUD'ın
/// bir dakika beklemesi, ürünün en önemli anını kaçırması olurdu.
///
/// Gelen olaylar `debounce` süresi kadar biriktirilir — Claude Code saniyede
/// birkaç kez kayıt dosyasına yazar. Yazım hiç durmasa bile en geç `maxWait`
/// sonra bildirilir; yalnız sondan erteleme sürekli yazımda hiç tetiklenmezdi.
///
/// Açılışta olmayan dizinler (Codex ilk kez sonradan kurulmuş, `~/.codex/sessions`
/// henüz yok) `recheckInterval`'da bir yoklanır; belirince akış onlarla
/// yeniden kurulur.
nonisolated public final class AgentFileWatcher: @unchecked Sendable {
    /// İzlenmesi istenen dizinler (henüz var olmayanlar dâhil).
    public let requestedPaths: [String]

    private let debounce: TimeInterval
    private let maxWait: TimeInterval
    private let recheckInterval: TimeInterval
    private let handler: @Sendable ([String]) -> Void
    private let queue = DispatchQueue(label: "com.hamzacakmak.edgelark.fsevents", qos: .utility)
    /// Eksik dizin yoklaması ayrı kuyrukta: akış, kendi geri çağrı kuyruğundan
    /// durdurulmasın.
    private let recheckQueue = DispatchQueue(label: "com.hamzacakmak.edgelark.fsevents.recheck", qos: .utility)
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    private var watched: [String] = []
    private var running = false
    private var recheckTimer: (any DispatchSourceTimer)?
    private var pendingWork: DispatchWorkItem?
    private var pendingPaths: Set<String> = []
    /// Biriken ilk olayın anı — `maxWait` buna göre sayılır.
    private var pendingSince: DispatchTime?

    /// - Parameters:
    ///   - paths: izlenecek dizinler; var olmayanlar belirince izlenir.
    ///   - debounce: art arda gelen olayların birleştirileceği süre.
    ///   - maxWait: sürekli yazımda bile bildirimin en geç gecikmesi.
    ///   - recheckInterval: eksik dizinlerin yeniden aranma aralığı.
    ///   - handler: değişen yolları alan, MainActor'dan bağımsız geri çağrı.
    public init(
        paths: [String],
        debounce: TimeInterval = 0.75,
        maxWait: TimeInterval = 3,
        recheckInterval: TimeInterval = 30,
        handler: @escaping @Sendable ([String]) -> Void
    ) {
        self.requestedPaths = paths
        self.debounce = debounce
        self.maxWait = max(maxWait, debounce)
        self.recheckInterval = recheckInterval
        self.handler = handler
    }

    deinit { stopStream() }

    /// Şu an izlenen (var olan) dizinler.
    public var paths: [String] {
        lock.lock(); defer { lock.unlock() }
        return watched
    }

    /// İzlemeyi başlatır. İkinci çağrı yok sayılır.
    public func start() {
        lock.lock()
        guard !running else { lock.unlock(); return }
        running = true
        let replaced = rebuildStream()
        lock.unlock()
        Self.release(replaced)
    }

    /// Var olan dizinlerle akışı (yeniden) kurar; eksik dizin kaldıysa yoklama
    /// zamanlayıcısını açık tutar. Kilit tutulurken çağrılır; yerine konan eski
    /// akışı döndürür — çağıran onu kilit **dışında** ``release(_:)`` eder.
    private func rebuildStream() -> FSEventStreamRef? {
        let existing = requestedPaths.filter { FileManager.default.fileExists(atPath: $0) }
        let missing = existing.count < requestedPaths.count
        if missing { startRecheckTimer() } else { stopRecheckTimer() }
        guard existing != watched || (stream == nil && !existing.isEmpty) else { return nil }

        let replaced = stream
        stream = nil
        watched = existing
        guard !existing.isEmpty else { return replaced }
        let paths = existing

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = UInt32(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            edgelarkFSEventsCallback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            debounce,
            flags
        ) else {
            Task { @MainActor in EdgelarkLog.provider.error("Couldn't create FSEvents stream") }
            return replaced
        }
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        stream = created
        let count = paths.count
        Task { @MainActor in
            EdgelarkLog.provider.debug("FSEvents watching started: \(count, privacy: .public) directories")
        }
        return replaced
    }

    /// İzlemeyi durdurur.
    public func stop() {
        stopStream()
    }

    private func stopStream() {
        lock.lock()
        running = false
        stopRecheckTimer()
        pendingWork?.cancel()
        pendingWork = nil
        pendingPaths.removeAll()
        pendingSince = nil
        let stopped = stream
        stream = nil
        watched = []
        lock.unlock()
        Self.release(stopped)
    }

    /// Akışı durdurup bırakır. Kilit **dışında** çağrılır: geri çağrı da aynı
    /// kilidi alır.
    private static func release(_ stream: FSEventStreamRef?) {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    /// Kilit tutulurken çağrılır.
    private func startRecheckTimer() {
        guard recheckTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: recheckQueue)
        timer.schedule(deadline: .now() + recheckInterval, repeating: recheckInterval, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.running else { self.lock.unlock(); return }
            let before = self.watched
            let replaced = self.rebuildStream()
            // Yeni beliren dizinde, akış kurulmadan yazılmış dosyalar olabilir.
            let appeared = self.watched.filter { !before.contains($0) }
            if !appeared.isEmpty { self.enqueue(appeared) }
            self.lock.unlock()
            Self.release(replaced)
        }
        timer.resume()
        recheckTimer = timer
    }

    /// Kilit tutulurken çağrılır.
    private func stopRecheckTimer() {
        recheckTimer?.cancel()
        recheckTimer = nil
    }

    /// Geri çağrıdan gelen yolları biriktirip tek seferde bildirir.
    fileprivate func dispatch(paths: [String]) {
        lock.lock()
        enqueue(paths)
        lock.unlock()
    }

    /// Yolları biriktirir; bildirimi son olaydan `debounce` sonraya, ama ilk
    /// olaydan en geç `maxWait` sonraya kurar. Kilit tutulurken çağrılır.
    private func enqueue(_ paths: [String]) {
        pendingPaths.formUnion(paths)
        pendingWork?.cancel()
        let now = DispatchTime.now()
        let since = pendingSince ?? now
        pendingSince = since
        let fireAt = min(now + debounce, since + maxWait)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let batch = Array(self.pendingPaths)
            self.pendingPaths.removeAll()
            self.pendingWork = nil
            self.pendingSince = nil
            self.lock.unlock()
            guard !batch.isEmpty else { return }
            self.handler(batch)
        }
        pendingWork = work
        queue.asyncAfter(deadline: fireAt, execute: work)
    }
}
