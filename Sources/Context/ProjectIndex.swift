import CoreServices
import Foundation

/// İndekste tutulan bir depo kaydı.
///
/// Yalnız **yol adı** ve klasör değişiklik tarihi tutulur; hiçbir dosya içeriği
/// okunmaz (PLAN.md gizlilik kuralı).
public nonisolated struct IndexedRepo: Sendable, Equatable, Hashable, Codable {
    /// Depo kökünün mutlak yolu.
    public var path: String
    /// Kök klasörün adı — başlıkta görünen proje adıyla eşleştirilen değer.
    public var name: String
    /// Son değişiklik zamanı; birden fazla eşleşmede en yeni olan kazanır.
    public var modifiedAt: Date

    public init(path: String, name: String, modifiedAt: Date) {
        self.path = path
        self.name = name
        self.modifiedAt = modifiedAt
    }

    /// Dosya URL'si.
    public var url: URL { URL(fileURLWithPath: path) }
}

/// Ad → yol eşlemesini sağlayan depo indeksi.
///
/// Pencere başlığı yalnız bir **proje adı** verir. Bu indeks kullanıcının kök arama
/// dizinlerini tarayıp `.git` içeren klasörleri toplar, böylece "edgelark" adından
/// `~/Desktop/main/github/edgelark` yoluna gidilebilir.
///
/// - İlk tarama arka planda (`Task.detached`) yapılır, arayüzü bloklamaz.
/// - Sonuç diskte önbelleklenir; açılışta indeks anında hazırdır.
/// - `FSEvents` ile kök dizinler izlenir, değişimde indeks tazelenir.
public actor ProjectIndex {
    /// Varsayılan kök arama dizinleri.
    public static let defaultRoots: [String] = [
        "~/Desktop", "~/Developer", "~/Documents", "~/Projects", "~/src",
    ]

    private let roots: [String]
    private let maxDepth: Int
    private let minimumRescanInterval: TimeInterval = 15

    /// Taramadan gelen depolar, normalleştirilmiş ada göre.
    private var byName: [String: [IndexedRepo]] = [:]
    /// Tarama kapsamı dışında kalıp çalışırken öğrenilen depolar (örn. `/tmp/deneme`).
    private var learned: [String: IndexedRepo] = [:]
    private var repoCount = 0

    private var watcher: FSEventsWatcher?
    private var delayedRefreshTask: Task<Void, Never>?
    private var isScanning = false
    private var rescanRequested = false
    private var lastScan: Date = .distantPast

    /// - Parameters:
    ///   - roots: Taranacak kök dizinler (`~` kullanılabilir).
    ///   - maxDepth: Kök altında kaç seviye inileceği.
    public init(roots: [String] = ProjectIndex.defaultRoots, maxDepth: Int = 3) {
        self.roots = roots
        self.maxDepth = maxDepth
    }

    /// Diskteki önbelleği yükler, izlemeyi başlatır ve arka planda taramayı tetikler.
    public func start() async {
        loadCache()
        startWatching()
        await refresh()
    }

    /// İzlemeyi durdurur.
    public func stop() {
        watcher?.stop()
        watcher = nil
        delayedRefreshTask?.cancel()
        delayedRefreshTask = nil
    }

    /// İndeksteki depo sayısı — günlükleme ve testler için.
    public var count: Int { repoCount + learned.count }

    /// Verilen ada uyan depolar. Karşılaştırma büyük/küçük harf ve ayraç duyarsızdır
    /// (`My Project`, `my-project`, `my_project` aynı sayılır).
    public func matches(name: String) -> [IndexedRepo] {
        let key = Self.normalize(name)
        guard !key.isEmpty else { return [] }
        var result = byName[key] ?? []
        if let extra = learned[key], !result.contains(extra) {
            result.append(extra)
        }
        return result
    }

    /// Fallback zincirinin 1. ve 2. adımı: ada göre tek eşleşme, birden fazlaysa
    /// **en son değiştirilen**.
    public func bestMatch(name: String) -> IndexedRepo? {
        matches(name: name).max { $0.modifiedAt < $1.modifiedAt }
    }

    /// Çalışırken keşfedilen bir depoyu indekse ekler (tarama kapsamı dışında olabilir).
    public func remember(_ repo: IndexedRepo) {
        let key = Self.normalize(repo.name)
        guard !key.isEmpty else { return }
        if let existing = byName[key], existing.contains(where: { $0.path == repo.path }) { return }
        learned[key] = repo
    }

    /// Taramayı tazeler. Taranıyorsa sıraya alır, çok sık çağrılırsa yok sayar.
    public func refresh(force: Bool = false) async {
        if isScanning {
            rescanRequested = true
            return
        }
        if !force, Date.now.timeIntervalSince(lastScan) < minimumRescanInterval {
            // Olay düşürülmez, aralık dolunca taranır.
            scheduleDelayedRefresh()
            return
        }

        isScanning = true
        let roots = roots
        let depth = maxDepth
        let started = Date.now
        let found = await Task.detached(priority: .utility) {
            Self.scan(roots: roots, maxDepth: depth)
        }.value
        apply(found)
        isScanning = false
        lastScan = .now
        saveCache(found)
        EdgelarkLog.context.debug(
            "Project index refreshed: \(found.count, privacy: .public) repos, \(Int(Date.now.timeIntervalSince(started) * 1000), privacy: .public) ms"
        )

        if rescanRequested {
            rescanRequested = false
            scheduleDelayedRefresh()
        }
    }

    /// Aralık dolduğunda bir kez tarama planlar. Aynı anda yalnız bir bekleyen
    /// tarama olur; yoğun dosya hareketinde indeks CPU yakmaz.
    private func scheduleDelayedRefresh() {
        guard delayedRefreshTask == nil else { return }
        let wait = max(1, minimumRescanInterval - Date.now.timeIntervalSince(lastScan))
        delayedRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.performDelayedRefresh()
        }
    }

    private func performDelayedRefresh() async {
        delayedRefreshTask = nil
        await refresh(force: true)
    }

    // MARK: - Tarama

    private func apply(_ repos: [IndexedRepo]) {
        var table: [String: [IndexedRepo]] = [:]
        for repo in repos {
            table[Self.normalize(repo.name), default: []].append(repo)
        }
        byName = table
        repoCount = repos.count
        // Artık taramada görünen "öğrenilmiş" kayıtları temizle.
        learned = learned.filter { table[$0.key] == nil }
    }

    /// Kök dizinleri gezip `.git` içeren klasörleri toplar.
    ///
    /// MainActor **dışında** çalışır. Bulunan bir deponun içine inilmez; ağır
    /// klasörler (`node_modules`, `.build`, `Pods`…) atlanır ve toplam ziyaret
    /// sayısı sınırlanır, böylece tarama saniyenin altında kalır.
    nonisolated static func scan(roots: [String], maxDepth: Int) -> [IndexedRepo] {
        let fileManager = FileManager.default
        var result: [IndexedRepo] = []
        var stack: [(url: URL, depth: Int)] = []
        var visited = 0

        for root in roots {
            let expanded = (root as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: expanded, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            stack.append((URL(fileURLWithPath: expanded), 0))
        }

        while let current = stack.popLast() {
            guard current.depth < maxDepth, visited < maxVisitedDirectories else { continue }
            visited += 1

            let children = (try? fileManager.contentsOfDirectory(
                at: current.url,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            )) ?? []

            for child in children {
                guard result.count < maxRepositories else { return result }
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                guard values?.isDirectory == true else { continue }

                let name = child.lastPathComponent
                guard !isSkipped(name) else { continue }

                let gitPath = child.appendingPathComponent(".git").path
                if fileManager.fileExists(atPath: gitPath) {
                    let gitDate = (try? URL(fileURLWithPath: gitPath)
                        .resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                    let folderDate = values?.contentModificationDate
                    let modified = max(gitDate ?? .distantPast, folderDate ?? .distantPast)
                    result.append(
                        IndexedRepo(
                            path: child.standardizedFileURL.path,
                            name: name,
                            modifiedAt: modified
                        )
                    )
                    // İç içe depolara inilmez: monorepo alt modülleri indeksi şişirir.
                    continue
                }
                stack.append((child, current.depth + 1))
            }
        }
        return result
    }

    /// Bir yolun içinde bulunduğu depo kökünü bulur (yukarı doğru `.git` arar).
    ///
    /// Saf disk fonksiyonu; MainActor dışından güvenle çağrılır.
    public nonisolated static func repositoryRoot(containing path: String) -> String? {
        let fileManager = FileManager.default
        var url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL

        // Yol bir dosyaysa klasörüne çık.
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return nil }
        if !isDirectory.boolValue { url.deleteLastPathComponent() }

        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var depth = 0
        while depth < 12, url.path != "/", url.path != home {
            if fileManager.fileExists(atPath: url.appendingPathComponent(".git").path) {
                return url.path
            }
            url.deleteLastPathComponent()
            depth += 1
        }
        return nil
    }

    /// Ad karşılaştırması için normalleştirme: küçük harf, ayraçlar atılır.
    nonisolated static func normalize(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private nonisolated static func isSkipped(_ name: String) -> Bool {
        if name.hasPrefix(".") { return true }
        if skippedSuffixes.contains(where: { name.hasSuffix($0) }) { return true }
        return skippedNames.contains(name.lowercased())
    }

    private nonisolated static let skippedNames: Set<String> = [
        "node_modules", "pods", "carthage", "deriveddata", "build", "dist", "out",
        "target", "vendor", "venv", ".venv", "library", "pkg", "bin", "obj",
        "__pycache__", "coverage", "tmp", "cache", "caches", "applications",
    ]

    private nonisolated static let skippedSuffixes: [String] = [
        ".app", ".xcodeproj", ".xcworkspace", ".framework", ".bundle", ".photoslibrary",
        ".fcpbundle", ".sparsebundle", ".playground", ".download",
    ]

    private nonisolated static let maxVisitedDirectories = 20_000
    private nonisolated static let maxRepositories = 3_000

    // MARK: - Disk önbelleği

    private struct CacheFile: Codable {
        var version: Int
        var generatedAt: Date
        var repos: [IndexedRepo]
    }

    private static let cacheVersion = 1

    private nonisolated static var cacheURL: URL? {
        guard let base = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else { return nil }
        let directory = base.appendingPathComponent("Edgelark", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("project-index.json")
    }

    private func loadCache() {
        guard let url = Self.cacheURL,
              let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(CacheFile.self, from: data),
              cache.version == Self.cacheVersion else { return }
        apply(cache.repos)
        EdgelarkLog.context.debug("Project index loaded from cache: \(cache.repos.count, privacy: .public) repos")
    }

    private func saveCache(_ repos: [IndexedRepo]) {
        guard let url = Self.cacheURL else { return }
        let cache = CacheFile(version: Self.cacheVersion, generatedAt: .now, repos: repos)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - FSEvents

    private func startWatching() {
        guard watcher == nil else { return }
        let paths = roots
            .map { ($0 as NSString).expandingTildeInPath }
            .filter { FileManager.default.fileExists(atPath: $0) }
        guard !paths.isEmpty else { return }

        let watcher = FSEventsWatcher { [weak self] in
            guard let self else { return }
            Task { await self.refresh() }
        }
        watcher.start(paths: paths)
        self.watcher = watcher
    }
}

/// Kök dizinleri izleyen ince `FSEvents` sarmalayıcısı.
///
/// Geri çağırma C işlev işaretçisi olmak zorunda olduğundan bağlam `Unmanaged`
/// ile taşınır. Erişim tek bir seri kuyrukta olduğu için `@unchecked Sendable`
/// burada güvenlidir.
nonisolated final class FSEventsWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.hamzacakmak.edgelark.context.fsevents", qos: .utility)
    private let onChange: @Sendable () -> Void
    private var stream: FSEventStreamRef?

    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    /// İzlemeyi başlatır. `latency` saniyesi boyunca olaylar birleştirilir.
    func start(paths: [String], latency: CFTimeInterval = 2.0) {
        guard stream == nil, !paths.isEmpty else { return }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let flags = UInt32(
            kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            edgelarkFSEventsCallback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            EdgelarkLog.context.error("Couldn't create FSEvents stream — index will only be scanned at launch")
            return
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    /// İzlemeyi durdurur ve akışı serbest bırakır.
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    fileprivate func fire() {
        onChange()
    }
}

/// `FSEvents` C geri çağırması. Olayların ayrıntısı önemsizdir: indeks bütünüyle
/// tazelenir, bu yüzden yalnız "bir şey değişti" bilgisi taşınır.
private nonisolated func edgelarkFSEventsCallback(
    _ stream: ConstFSEventStreamRef,
    _ info: UnsafeMutableRawPointer?,
    _ count: Int,
    _ paths: UnsafeMutableRawPointer,
    _ flags: UnsafePointer<FSEventStreamEventFlags>,
    _ ids: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue().fire()
}
