import Foundation

/// Çözümlenmiş proje — `Core/Project`'in MainActor dışındaki eşleniği.
///
/// `Project` varsayılan MainActor yalıtımında olduğundan aktör içinde üretilemez;
/// `ContextEngine` bunu MainActor'da `Project`'e çevirir.
public nonisolated struct ResolvedProject: Sendable, Equatable {
    /// Depo kökü.
    public var root: URL
    /// Görünen ad — kök klasörün adı.
    public var name: String

    public init(root: URL, name: String) {
        self.root = root
        self.name = name
    }
}

/// Projenin hangi yoldan bulunduğu. Günlükleme ve hata ayıklama için taşınır;
/// kullanıcıya "nereden bildin" sorusunun cevabını verir.
public nonisolated enum ResolutionSource: String, Sendable {
    /// Pencere başlığı doğrudan bir yol verdi — en güvenilir kaynak.
    case titlePath
    /// Terminalin çalışma dizininden bulundu.
    case terminalWorkingDirectory
    /// İndekste ada göre tek eşleşme.
    case indexUniqueMatch
    /// İndekste birden fazla eşleşme; en son değiştirilen seçildi.
    case indexMostRecent
    /// Hiçbir şey çözümlenemedi, son bilinen projede kalındı (titreme yok).
    case lastKnown
    /// Hiçbir şey yok.
    case none
}

/// Bir çözümleme sonucu.
public nonisolated struct ProjectResolution: Sendable, Equatable {
    public var project: ResolvedProject?
    public var source: ResolutionSource

    public init(project: ResolvedProject?, source: ResolutionSource) {
        self.project = project
        self.source = source
    }

    /// Hiçbir şeyin bulunamadığı sonuç.
    public static let none = ProjectResolution(project: nil, source: .none)
}

/// Pencere başlığı + bundle kimliğinden depo yolunu çözer.
///
/// Fallback zinciri (sırasıyla):
/// 1. Başlıktaki yol → yukarı doğru `.git` araması
/// 2. Terminaller için sürecin çalışma dizini
/// 3. İndekste ada göre eşleşme; birden fazlaysa **en son değiştirilen**
/// 4. Hiçbiri yoksa **son bilinen projede kal** — panellerin titremesi yasak
/// 5. Son bilinen de yoksa `nil` — bağlam projesiz kalır (uygulama bilgisi korunur;
///    ön planda uygulama da yoksa bu `WorkContext.unknown`'dır)
///
/// Tüm disk erişimi ve süreç çağrısı MainActor dışında, bu aktörde yapılır.
public actor ProjectResolver {
    private let index: ProjectIndex
    private var lastProject: ResolvedProject?

    /// Başlık → proje belleği. Aynı pencereye her dönüşte disk taranmasın diye.
    private var memo: [String: (project: ResolvedProject, source: ResolutionSource)] = [:]
    private var memoOrder: [String] = []
    private let memoLimit = 64

    /// Terminal çalışma dizini yoklamasının kısa ömürlü önbelleği.
    private var cwdCache: [pid_t: (path: String?, storedAt: Date)] = [:]
    private let cwdCacheTTL: TimeInterval = 3.0

    public init(index: ProjectIndex = ProjectIndex()) {
        self.index = index
    }

    /// İndeksi yükler ve arka plan taramasını başlatır.
    public func start() async {
        await index.start()
    }

    /// İndeks izlemesini durdurur.
    public func stop() async {
        await index.stop()
    }

    /// Son bilinen proje — `ContextEngine` başlangıçta buna bakar.
    public func lastKnown() -> ResolvedProject? { lastProject }

    /// Belleği ve son bilinen projeyi sıfırlar (testler ve ayar değişimleri için).
    public func reset() {
        lastProject = nil
        memo.removeAll()
        memoOrder.removeAll()
        cwdCache.removeAll()
    }

    /// Ön plandaki uygulamadan projeyi çözer.
    ///
    /// - Parameters:
    ///   - bundleID: Ön plandaki uygulamanın bundle kimliği.
    ///   - windowTitle: Odaklı pencerenin başlığı (izin yoksa `nil`).
    ///   - processID: Terminal çalışma dizini yoklaması için süreç kimliği.
    public func resolve(
        bundleID: String?,
        windowTitle: String?,
        processID: pid_t?
    ) async -> ProjectResolution {
        let family = EditorFamily.from(bundleID: bundleID)
        let key = "\(bundleID ?? "-")|\(windowTitle ?? "-")"

        if let cached = memo[key] {
            lastProject = cached.project
            return ProjectResolution(project: cached.project, source: cached.source)
        }

        let hint = windowTitle.map { WindowTitleParser.parse(title: $0, family: family) } ?? .empty

        // 1. Başlıktaki yol.
        if let path = hint.path, let project = projectFromPath(path) {
            remember(key: key, project: project, source: .titlePath)
            await index.remember(
                IndexedRepo(path: project.root.path, name: project.name, modifiedAt: .now)
            )
            return ProjectResolution(project: project, source: .titlePath)
        }

        // 2. Terminalse çalışma dizinine bak (başlık biçimleri çok değişken).
        if family.isTerminal, let processID, hint.projectName == nil {
            if let path = await workingDirectory(of: processID), let project = projectFromPath(path) {
                // Terminal sekmesi değiştikçe değişir; belleğe alınmaz.
                lastProject = project
                return ProjectResolution(project: project, source: .terminalWorkingDirectory)
            }
        }

        // 3. Ada göre indeks eşleşmesi.
        if let name = hint.projectName {
            let matches = await index.matches(name: name)
            if matches.count == 1, let match = matches.first {
                let project = ResolvedProject(root: match.url, name: match.name)
                remember(key: key, project: project, source: .indexUniqueMatch)
                return ProjectResolution(project: project, source: .indexUniqueMatch)
            }
            if matches.count > 1, let newest = matches.max(by: { $0.modifiedAt < $1.modifiedAt }) {
                let project = ResolvedProject(root: newest.url, name: newest.name)
                remember(key: key, project: project, source: .indexMostRecent)
                EdgelarkLog.context.debug(
                    "\(matches.count, privacy: .public) matches for '\(name, privacy: .public)' — picked the most recently modified"
                )
                return ProjectResolution(project: project, source: .indexMostRecent)
            }
        }

        // 4. Son bilinen projede kal.
        if let lastProject {
            return ProjectResolution(project: lastProject, source: .lastKnown)
        }

        // 5. Hiçbir şey.
        return .none
    }

    // MARK: - Yardımcılar

    /// Bir yol dizgisinden proje üretir: önce depo kökü aranır, bulunamazsa
    /// klasörün kendisi kullanılır (ev dizini ve kök hariç).
    private func projectFromPath(_ path: String) -> ResolvedProject? {
        let expanded = (path as NSString).expandingTildeInPath
        if let root = ProjectIndex.repositoryRoot(containing: expanded) {
            let url = URL(fileURLWithPath: root)
            return ResolvedProject(root: url, name: url.lastPathComponent)
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory) else { return nil }
        var url = URL(fileURLWithPath: expanded).standardizedFileURL
        if !isDirectory.boolValue { url.deleteLastPathComponent() }

        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        guard url.path != "/", url.path != home else { return nil }
        return ResolvedProject(root: url, name: url.lastPathComponent)
    }

    private func remember(key: String, project: ResolvedProject, source: ResolutionSource) {
        lastProject = project
        if memo[key] == nil {
            memoOrder.append(key)
            if memoOrder.count > memoLimit, let oldest = memoOrder.first {
                memoOrder.removeFirst()
                memo[oldest] = nil
            }
        }
        memo[key] = (project, source)
    }

    // MARK: - Terminal çalışma dizini

    /// Terminalin ön plandaki kabuğunun çalışma dizinini bulmaya çalışır.
    ///
    /// Başlık okuma iTerm2 ve Ghostty gibi terminallerde tamamen kullanıcı
    /// yapılandırmasına bağlıdır; bu yüzden süreç ağacındaki torunların çalışma
    /// dizinlerine bakılır. Bir depo kökü içinde olan en yeni süreç seçilir.
    /// Sonuç kısa süreli önbelleklenir — sekme değişimi sık olur, `lsof` pahalıdır.
    private func workingDirectory(of pid: pid_t) async -> String? {
        if let cached = cwdCache[pid], Date.now.timeIntervalSince(cached.storedAt) < cwdCacheTTL {
            return cached.path
        }

        let result = await probeWorkingDirectory(of: pid)
        cwdCache[pid] = (result, .now)
        return result
    }

    private func probeWorkingDirectory(of pid: pid_t) async -> String? {
        guard let ps = await ProcessRunner.run("/bin/ps", ["-axo", "pid=,ppid="], timeout: 1.0),
              ps.isUsable else { return nil }

        let tree = Self.parseProcessTree(ps.text)
        let descendants = Self.descendants(of: pid, in: tree)
        guard !descendants.isEmpty else { return nil }

        // En yeni süreçler önce: yüksek pid ≈ en son açılan sekme.
        let candidates = descendants.sorted(by: >).prefix(24)
        let argument = candidates.map(String.init).joined(separator: ",")
        guard let lsof = await ProcessRunner.run(
            "/usr/sbin/lsof",
            ["-a", "-w", "-d", "cwd", "-Fn", "-p", argument],
            timeout: 1.2
        ) else { return nil }

        let directories = Self.parseLsofWorkingDirectories(lsof.text)
        guard !directories.isEmpty else { return nil }

        // Önce bir depo kökü içinde olanı seç.
        for candidate in candidates {
            guard let path = directories[candidate] else { continue }
            if ProjectIndex.repositoryRoot(containing: path) != nil { return path }
        }
        // Depo yoksa en yeni sürecin dizini.
        for candidate in candidates {
            if let path = directories[candidate] { return path }
        }
        return nil
    }

    /// `ps -axo pid=,ppid=` çıktısını `ppid → [pid]` haritasına çevirir.
    nonisolated static func parseProcessTree(_ text: String) -> [pid_t: [pid_t]] {
        var tree: [pid_t: [pid_t]] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 2,
                  let pid = pid_t(fields[0]),
                  let parent = pid_t(fields[1]) else { continue }
            tree[parent, default: []].append(pid)
        }
        return tree
    }

    /// Bir sürecin tüm torunları (kendisi hariç).
    nonisolated static func descendants(of pid: pid_t, in tree: [pid_t: [pid_t]], limit: Int = 128) -> [pid_t] {
        var result: [pid_t] = []
        var queue = tree[pid] ?? []
        while let current = queue.popLast(), result.count < limit {
            result.append(current)
            queue.append(contentsOf: tree[current] ?? [])
        }
        return result
    }

    /// `lsof -Fn` çıktısını `pid → çalışma dizini` haritasına çevirir.
    nonisolated static func parseLsofWorkingDirectories(_ text: String) -> [pid_t: String] {
        var result: [pid_t: String] = [:]
        var currentPID: pid_t?
        for line in text.split(separator: "\n") {
            guard let marker = line.first else { continue }
            let value = line.dropFirst()
            switch marker {
            case "p":
                currentPID = pid_t(value)
            case "n":
                if let pid = currentPID, result[pid] == nil, value.hasPrefix("/") {
                    result[pid] = String(value)
                }
            default:
                break
            }
        }
        return result
    }
}
