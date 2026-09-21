import Foundation

/// FSEvents geri çağrısı. C fonksiyon işaretçisine dönüşebilmesi için hem
/// yakalamasız hem `nonisolated` olmak zorundadır.
private nonisolated func perchFSEventsCallback(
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
/// birkaç kez kayıt dosyasına yazar.
nonisolated public final class AgentFileWatcher: @unchecked Sendable {
    /// İzlenen dizinler.
    public let paths: [String]

    private let debounce: TimeInterval
    private let handler: @Sendable ([String]) -> Void
    private let queue = DispatchQueue(label: "com.hamzacakmak.perch.fsevents", qos: .utility)
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    private var pendingWork: DispatchWorkItem?
    private var pendingPaths: Set<String> = []

    /// - Parameters:
    ///   - paths: izlenecek dizinler; var olmayanlar atlanır.
    ///   - debounce: art arda gelen olayların birleştirileceği süre.
    ///   - handler: değişen yolları alan, MainActor'dan bağımsız geri çağrı.
    public init(
        paths: [String],
        debounce: TimeInterval = 0.75,
        handler: @escaping @Sendable ([String]) -> Void
    ) {
        self.paths = paths.filter { FileManager.default.fileExists(atPath: $0) }
        self.debounce = debounce
        self.handler = handler
    }

    deinit { stopStream() }

    /// İzlemeyi başlatır. İkinci çağrı yok sayılır.
    public func start() {
        lock.lock()
        defer { lock.unlock() }
        guard stream == nil, !paths.isEmpty else { return }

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
            perchFSEventsCallback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            debounce,
            flags
        ) else {
            Task { @MainActor in PerchLog.provider.error("FSEvents akışı kurulamadı") }
            return
        }
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        stream = created
        let count = paths.count
        Task { @MainActor in
            PerchLog.provider.debug("FSEvents izleme başladı: \(count, privacy: .public) dizin")
        }
    }

    /// İzlemeyi durdurur.
    public func stop() {
        stopStream()
    }

    private func stopStream() {
        lock.lock()
        defer { lock.unlock() }
        pendingWork?.cancel()
        pendingWork = nil
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// Geri çağrıdan gelen yolları biriktirip tek seferde bildirir.
    fileprivate func dispatch(paths: [String]) {
        lock.lock()
        pendingPaths.formUnion(paths)
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let batch = Array(self.pendingPaths)
            self.pendingPaths.removeAll()
            self.pendingWork = nil
            self.lock.unlock()
            guard !batch.isEmpty else { return }
            self.handler(batch)
        }
        pendingWork = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + debounce, execute: work)
    }
}
