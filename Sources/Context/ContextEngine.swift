import AppKit
import Foundation
import Observation

/// Edgelark'ın omurgası: hangi projede çalışıldığını bilen bağlam motoru.
///
/// Parçaları birleştirir:
/// - `FrontmostWatcher` → ön plandaki uygulama + odaklı pencere başlığı
/// - `ProjectResolver` → başlık/bundle → depo yolu (indeks + fallback zinciri)
/// - `GitInspector` → dal, kirli dosya sayısı, ahead/behind, son commit
///
/// Davranış kuralları:
/// - Uygulama/pencere değişimleri **300 ms debounce** edilir; hızlıca birkaç
///   pencere arasında gezinmek panelleri titretmez.
/// - Aynı içerikli bağlam yeniden yayımlanmaz (`resolvedAt` dışındaki alanlar
///   karşılaştırılır).
/// - Edgelark'ın kendi panelleri ön plana geldiğinde bağlam **değişmez**.
/// - Erişilebilirlik izni yoksa çalışmaya devam eder, yalnız başlık okuyamaz.
///
/// Gizlilik: hiçbir şey ağa gitmez, hiçbir dosya içeriği okunmaz. Yalnız yol
/// adları ve git meta verisi işlenir.
@Observable
public final class ContextEngine {
    /// Yayımlanan güncel bağlam. Tüm modüller bunu dinler.
    public private(set) var current: WorkContext = .unknown

    /// Bağlam değiştiğinde çağrılır — Shell modüllere `contextDidChange(_:)` dağıtır.
    @ObservationIgnored
    public var onChange: ((WorkContext) -> Void)?

    /// Erişilebilirlik izninin durumu (arayüzde uyarı göstermek için).
    public var isAccessibilityTrusted: Bool { permission.isTrusted }

    @ObservationIgnored private let watcher: FrontmostWatcher
    @ObservationIgnored private let resolver: ProjectResolver
    @ObservationIgnored private let git: GitInspector
    @ObservationIgnored private let permission: ContextPermissionWatcher

    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let gitRefreshInterval: Duration
    @ObservationIgnored private let ignoredBundleIDs: Set<String>

    @ObservationIgnored private var pendingTask: Task<Void, Never>?
    @ObservationIgnored private var lastScheduledKey: ScheduleKey?
    @ObservationIgnored private var gitRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var isRunning = false

    /// Git tazeleme seyreltmesi: değişmeyen turlar arka arkaya sayılır.
    @ObservationIgnored private var gitUnchangedStreak = 0
    @ObservationIgnored private var lastGitRefreshAt = ContinuousClock.now
    @ObservationIgnored private var lastGitRoot: URL?
    @ObservationIgnored private var lastGitFingerprint: [Date?]?

    /// Hiçbir şey değişmezken git durumu en geç bu kadar turda bir sorulur
    /// (5 → 10 → 15 sn). Git dizini değişirse (commit, checkout, fetch) beklenmez.
    private static let maximumGitBackoffMultiplier = 3

    /// - Parameters:
    ///   - debounceMilliseconds: Uygulama/pencere değişimi debounce süresi.
    ///   - gitRefreshSeconds: Açık projenin git durumunun tazelenme aralığı.
    ///   - additionalIgnoredBundleIDs: Bağlamı değiştirmemesi gereken ek uygulamalar.
    public init(
        debounceMilliseconds: Int = 300,
        gitRefreshSeconds: Int = 5,
        additionalIgnoredBundleIDs: Set<String> = [],
        watcher: FrontmostWatcher = FrontmostWatcher(),
        resolver: ProjectResolver = ProjectResolver(),
        git: GitInspector = GitInspector(),
        permission: ContextPermissionWatcher = ContextPermissionWatcher()
    ) {
        self.debounce = .milliseconds(debounceMilliseconds)
        self.gitRefreshInterval = .seconds(gitRefreshSeconds)
        self.watcher = watcher
        self.resolver = resolver
        self.git = git
        self.permission = permission

        var ignored = additionalIgnoredBundleIDs
        // Edgelark'ın kendi panelleri bağlamı asla değiştirmez.
        ignored.insert(Bundle.main.bundleIdentifier ?? "com.hamzacakmak.edgelark")
        ignored.insert("com.hamzacakmak.edgelark")
        self.ignoredBundleIDs = ignored
    }

    deinit {
        pendingTask?.cancel()
        gitRefreshTask?.cancel()
    }

    /// Motoru başlatır: indeks yüklenir, izleme başlar, ilk bağlam yayımlanır.
    public func start() {
        guard !isRunning else { return }
        isRunning = true

        watcher.onChange = { [weak self] snapshot in
            self?.schedule(snapshot)
        }

        permission.onGranted = { [weak self] in
            // İzin sonradan verildi: başlık okuma açıldı, hemen tazele.
            self?.watcher.refresh()
            self?.reresolveCurrent()
        }
        permission.start()

        // İndeks taraması arka planda; arayüz beklemez. Tarama bitince bağlam
        // yeniden çözümlenir: açılışta indeks henüz boşken çözümlenemeyen proje
        // böylece ilk taramadan hemen sonra yerine oturur.
        Task { [weak self, resolver] in
            await resolver.start()
            self?.reresolveCurrent()
        }

        watcher.start()
        startGitRefreshLoop()
        EdgelarkLog.context.info("Context engine started")
    }

    /// Motoru durdurur.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        watcher.stop()
        permission.stop()
        pendingTask?.cancel()
        pendingTask = nil
        gitRefreshTask?.cancel()
        gitRefreshTask = nil
        lastScheduledKey = nil
        Task { [resolver] in
            await resolver.stop()
        }
    }

    /// Erişilebilirlik izin diyaloğunu gösterir (onboarding'de tek seferlik).
    public func requestAccessibilityPermission() {
        AccessibilityPermission.check(prompt: true)
    }

    /// Git durumunu hemen tazeler (örneğin bir commit sonrası).
    public func refreshGitNow() async {
        await git.invalidate(current.project?.root)
        gitUnchangedStreak = 0
        await refreshGit()
    }

    // MARK: - Debounce

    /// Çözümlemeyi etkileyen alanların özeti.
    ///
    /// Başlık, projeyi değiştirmeden sürekli değişebilir: bir terminalde koşan
    /// komutun çevirici animasyonu saniyede birkaç kez başlığı günceller. Böyle bir
    /// akışta düz debounce **hiç tetiklenmez** (her olay bekleyen işi iptal eder).
    /// Bu yüzden önce ucuz ve saf olan başlık ayrıştırması yapılır; yalnız bu özet
    /// değiştiyse yeni bir çözümleme planlanır.
    private struct ScheduleKey: Equatable {
        var bundleID: String?
        var appName: String?
        var projectName: String?
        var path: String?
    }

    private func schedule(_ snapshot: FrontmostSnapshot) {
        // Edgelark'ın kendi pencereleri bağlamı değiştirmez.
        if let bundleID = snapshot.bundleID, ignoredBundleIDs.contains(bundleID) { return }

        let hint = WindowTitleParser.parse(title: snapshot.windowTitle, bundleID: snapshot.bundleID)
        let key = ScheduleKey(
            bundleID: snapshot.bundleID,
            appName: snapshot.appName,
            projectName: hint.projectName,
            path: hint.path
        )
        // Yalnız dosya adı veya animasyon karakteri değiştiyse yeniden çözümleme yok.
        guard key != lastScheduledKey else { return }
        lastScheduledKey = key

        pendingTask?.cancel()
        pendingTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.debounce)
            guard !Task.isCancelled else { return }
            await self.apply(snapshot)
        }
    }

    /// Bekleyen anahtarı sıfırlayıp mevcut durumu yeniden çözümler.
    /// İndeks hazır olduğunda ve izin sonradan verildiğinde kullanılır.
    private func reresolveCurrent() {
        guard let snapshot = watcher.snapshot else { return }
        lastScheduledKey = nil
        schedule(snapshot)
    }

    private func apply(_ snapshot: FrontmostSnapshot) async {
        let resolution = await resolver.resolve(
            bundleID: snapshot.bundleID,
            windowTitle: snapshot.windowTitle,
            processID: snapshot.processID
        )

        var project: Project?
        if let resolved = resolution.project {
            let status = await git.snapshot(for: resolved.root)
            project = Project(
                root: resolved.root,
                name: resolved.name,
                git: status.map(Self.gitStatus(from:))
            )
        }

        publish(
            WorkContext(
                frontmostBundleID: snapshot.bundleID,
                frontmostAppName: snapshot.appName,
                project: project,
                resolvedAt: .now
            ),
            source: resolution.source
        )
    }

    // MARK: - Git tazeleme

    private func startGitRefreshLoop() {
        gitRefreshTask?.cancel()
        gitRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.gitRefreshInterval else { return }
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                await self.refreshGitIfNeeded()
            }
        }
    }

    /// Döngünün bir turu. `git status` her turda çalıştırılmaz: git dizini
    /// değişmediyse ve son turlar aynı sonucu verdiyse aralık 5 sn'den 15 sn'ye
    /// kadar seyreltilir. Proje değişince, git dizini değişince ya da sonuç
    /// değişince yeniden 5 sn'ye dönülür. Çalışma ağacındaki düzenlemeler git
    /// dizinine yansımaz; onlar en geç seyreltilmiş aralıkta görünür.
    private func refreshGitIfNeeded() async {
        guard let root = current.project?.root else { return }
        if root != lastGitRoot {
            lastGitRoot = root
            lastGitFingerprint = nil
            gitUnchangedStreak = 0
        }

        let fingerprint = await git.fingerprint(for: root)
        let multiplier = min(gitUnchangedStreak + 1, Self.maximumGitBackoffMultiplier)
        let due = ContinuousClock.now - lastGitRefreshAt >= gitRefreshInterval * multiplier
        let gitDirectoryChanged = fingerprint == nil || fingerprint != lastGitFingerprint
        guard due || gitDirectoryChanged else { return }
        lastGitFingerprint = fingerprint

        let changed = await refreshGit()
        gitUnchangedStreak = changed || gitDirectoryChanged ? 0 : gitUnchangedStreak + 1
    }

    /// - Returns: Git durumu bir öncekinden farklı mı?
    @discardableResult
    private func refreshGit() async -> Bool {
        lastGitRefreshAt = .now
        guard var project = current.project else { return false }
        let previous = project.git
        let status = await git.snapshot(for: project.root)
        project.git = status.map(Self.gitStatus(from:))
        // Beklerken proje değiştiyse eski deponun sonucu yayımlanmaz.
        guard current.project?.root == project.root else { return false }

        var updated = current
        updated.project = project
        updated.resolvedAt = .now
        publish(updated, source: nil)
        return project.git != previous
    }

    // MARK: - Yayın

    private func publish(_ context: WorkContext, source: ResolutionSource?) {
        guard !Self.hasSameContent(current, context) else { return }
        current = context

        if let source {
            EdgelarkLog.context.info(
                """
                Context: \(context.frontmostAppName ?? "?", privacy: .public) \
                → \(context.project?.name ?? "no project", privacy: .public) \
                (\(source.rawValue, privacy: .public))
                """
            )
        }
        onChange?(context)
    }

    /// `WorkContext` `Equatable`'dır ama `resolvedAt` her çözümlemede değişir.
    /// Aynı projeye tekrar geçişte yeniden yayın yapmamak için içerik karşılaştırılır.
    static func hasSameContent(_ lhs: WorkContext, _ rhs: WorkContext) -> Bool {
        lhs.frontmostBundleID == rhs.frontmostBundleID
            && lhs.frontmostAppName == rhs.frontmostAppName
            && lhs.project == rhs.project
    }

    /// Aktörden gelen anlık görüntüyü çekirdek tipine çevirir.
    static func gitStatus(from snapshot: GitSnapshot) -> GitStatus {
        GitStatus(
            branch: snapshot.branch,
            dirtyCount: snapshot.dirtyCount,
            ahead: snapshot.ahead,
            behind: snapshot.behind,
            lastCommitSubject: snapshot.lastCommitSubject,
            lastCommitDate: snapshot.lastCommitDate
        )
    }
}
