import CoreServices
import Foundation
import OSLog
import UniformTypeIdentifiers

// MARK: - Konum

/// macOS'un ekran görüntülerini kaydettiği klasör.
nonisolated public enum ScreenshotLocation {
    /// `screencapture`'ın tercih alanı.
    public static let defaultsSuite = "com.apple.screencapture"
    /// Kullanıcının seçtiği klasörün anahtarı (⌘⇧5 → Seçenekler → Kaydet).
    public static let locationKey = "location"

    /// Ayarlanmış klasör; yoksa, boşsa ya da klasör değilse `~/Desktop`.
    /// - Parameters:
    ///   - defaults: `com.apple.screencapture` alanı; testler kendi suite'ini verir.
    ///   - fileManager: Klasör varlığı denetimi.
    public static func resolve(
        defaults: UserDefaults? = UserDefaults(suiteName: ScreenshotLocation.defaultsSuite),
        fileManager: FileManager = .default
    ) -> URL {
        if let raw = defaults?.string(forKey: locationKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            let expanded = (raw as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue {
                return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
            }
        }
        return desktop
    }

    /// `~/Desktop`.
    public static var desktop: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Desktop", directoryHint: .isDirectory)
    }
}

// MARK: - Öznitelik

/// Bir dosyanın macOS ekran görüntüsü olup olmadığını söyler.
///
/// Birincil doğruluk kaynağı budur: ad kalıbı dile ve kullanıcı ayarına göre
/// değişir ("Ekran Resmi …", "Screenshot …", "Bildschirmfoto …"), öznitelik
/// değişmez. Ama özniteliği yalnız macOS'un kendi `screencapture`'ı yazar; başka
/// bir aracın yazdığı dosyada hiç oluşmaz. O durumda ``ScreenshotNaming`` devreye
/// girer.
nonisolated public protocol ScreenCaptureAttributeProviding: Sendable {
    /// `true`/`false`: öznitelik okundu. `nil`: öznitelik henüz yok (Spotlight dosyayı
    /// daha indekslemedi) — çağıran yeniden dener.
    func isScreenCapture(_ url: URL) -> Bool?
}

/// Spotlight: `MDItemCreateWithURL` → `kMDItemIsScreenCapture`.
nonisolated public struct SpotlightScreenCaptureAttribute: ScreenCaptureAttributeProviding {
    /// Öznitelik adı. SDK başlıklarında sabit olarak yok; Spotlight'ın yazdığı ad budur.
    public static let attributeName = "kMDItemIsScreenCapture"

    public init() {}

    public func isScreenCapture(_ url: URL) -> Bool? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        guard let value = MDItemCopyAttribute(item, Self.attributeName as CFString) else { return nil }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }
}

// MARK: - Ad kalıbı

/// Dosya adından "bu bir ekran görüntüsü" çıkarımı.
///
/// **İkincil** sinyaldir, birincil değil: `kMDItemIsScreenCapture` varsa o kazanır.
/// Ad kalıbına yalnız öznitelik **hiç oluşmadığında** bakılır ve sebebi şudur:
/// özniteliği macOS'un kendi `screencapture`'ı yazar, başka bir araç PNG'yi kendi
/// yazdığında öznitelik hiç doğmaz — dosya Spotlight'a bile girmeyebilir. Android
/// emülatörü (`Screenshot_1790098214.png`), iOS Simulator ve üçüncü parti yakalama
/// araçları bu gruptadır; kullanıcı için hepsi "ekran görüntüsü", Raf'a düşmeleri
/// beklenir.
///
/// Liste bilerek kısa: macOS'un kendi yerelleştirilmiş adları zaten öznitelikle
/// yakalanıyor, buradaki karşılıklar yalnız öznitelik gecikirse işe yarıyor.
nonisolated public enum ScreenshotNaming {
    /// Adın içinde geçmesi yeterli olan işaretler (aksan ve harf duyarsız).
    public static let markers = [
        "screenshot",      // Android emülatörü, iOS Simulator, çoğu üçüncü parti araç
        "screen shot",     // eski macOS
        "ekran resmi",     // macOS (tr)
        "ekran goruntusu", // yaygın elle adlandırma
    ]

    /// Ad bir ekran görüntüsünü andırıyor mu?
    public static func looksLikeScreenshot(_ name: String) -> Bool {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
        return markers.contains { folded.contains($0) }
    }

    /// Dosya hem görsel hem de adı ekran görüntüsünü andırıyor mu?
    ///
    /// Tür denetimi şart: "screenshot-notlari.txt" ada uyar ama Raf'a görsel olarak
    /// düşmemeli.
    public static func looksLikeScreenshot(_ url: URL, fileManager: FileManager = .default) -> Bool {
        guard looksLikeScreenshot(url.lastPathComponent) else { return false }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }
}

// MARK: - Doğrulama

/// Yeni dosyanın ekran görüntüsü olduğunu doğrular ve yazımın bitmesini bekler.
/// Zamanlamalar enjekte edilir; testler kısa süre verir.
nonisolated public struct ScreenshotVerifier: Sendable {
    public let attributes: any ScreenCaptureAttributeProviding
    /// Öznitelik yoksa yeniden deneme sayısı.
    public let attributeRetries: Int
    /// Denemeler arası bekleme (3 × ~333 ms ≈ 1 sn).
    public let attributeRetryInterval: Duration
    /// Boyutun sabit kalması gereken süre.
    public let stableInterval: Duration
    /// Yazım bitmezse vazgeçilen deneme sayısı.
    public let maximumStabilityChecks: Int

    public init(
        attributes: any ScreenCaptureAttributeProviding = SpotlightScreenCaptureAttribute(),
        attributeRetries: Int = 3,
        attributeRetryInterval: Duration = .milliseconds(333),
        stableInterval: Duration = .milliseconds(300),
        maximumStabilityChecks: Int = 40
    ) {
        self.attributes = attributes
        self.attributeRetries = attributeRetries
        self.attributeRetryInterval = attributeRetryInterval
        self.stableInterval = stableInterval
        self.maximumStabilityChecks = maximumStabilityChecks
    }

    /// Öznitelik okunana dek ilk deneme + ``attributeRetries`` kez yeniden dener.
    /// Öznitelik hiç gelmezse ya da `false` ise ekran görüntüsü sayılmaz.
    public func isScreenCapture(_ url: URL) async -> Bool {
        await resolvedAttribute(url) ?? false
    }

    /// Özniteliğin çözülmüş hâli. `nil`: öznitelik **hiç oluşmadı** — dosyayı
    /// macOS yazmamış demektir (başka bir araç yazmış ya da Spotlight dosyayı hiç
    /// indekslememiş). `false` ile karıştırılmamalı: `false`, macOS'un dosyaya
    /// bakıp "ekran görüntüsü değil" demesidir ve ona güvenilir.
    public func resolvedAttribute(_ url: URL) async -> Bool? {
        for attempt in 0...max(0, attributeRetries) {
            if attempt > 0 {
                try? await Task.sleep(for: attributeRetryInterval)
                if Task.isCancelled { return nil }
            }
            if let value = attributes.isScreenCapture(url) { return value }
        }
        return nil
    }

    /// Dosya boyutu ``stableInterval`` boyunca değişmeyene (ve sıfırdan büyük
    /// olana) dek bekler. Dosya kaybolursa ya da süre dolarsa `false`.
    public func waitUntilWritten(_ url: URL) async -> Bool {
        var previous = Self.fileSize(url)
        for _ in 0..<max(1, maximumStabilityChecks) {
            try? await Task.sleep(for: stableInterval)
            if Task.isCancelled { return false }
            let current = Self.fileSize(url)
            guard let current else { return false }
            if current > 0, current == previous { return true }
            previous = current
        }
        return false
    }

    /// Yazım bitince kaynağı belirler.
    ///
    /// Sıra: önce Spotlight özniteliği (macOS'un kendi yakalaması), öznitelik hiç
    /// oluşmadıysa ad + tür kalıbı. Öznitelik açıkça `false` ise ad kalıbına
    /// bakılmaz — macOS dosyaya bakmış ve "değil" demiştir.
    public func verify(_ url: URL) async -> Bool {
        guard await waitUntilWritten(url) else { return false }
        if let attribute = await resolvedAttribute(url) { return attribute }
        return ScreenshotNaming.looksLikeScreenshot(url)
    }

    static func fileSize(_ url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attributes[.size] as? NSNumber)?.int64Value
    }
}

// MARK: - İzleyici

/// macOS ekran görüntüsü klasörünü izler; yeni ve doğrulanmış her ekran
/// görüntüsü için ``onScreenshot`` çağrılır.
///
/// Klasör `DispatchSource` ile izlenir (dizine yazma olayı); olay gelince içerik
/// bilinen listeyle karşılaştırılır. Gizli dosyalar (`screencapture`'ın geçici
/// `.Ekran Resmi…` dosyası) ve izleme başlamadan önce oluşmuş dosyalar atlanır.
/// Kullanıcı kayıt klasörünü değiştirirse (⌘⇧5) bir sonraki denetimde izleme
/// yeni klasöre taşınır.
///
/// Olay başına klasör listesi MainActor dışında alınır (Masaüstü binlerce dosya
/// taşıyabilir); aynı anda tek tarama yürür, arada gelen olaylar bir sonraki
/// taramaya katılır. Klasörün kendisi silinir ya da taşınırsa (`delete`/`rename`)
/// izleme aynı yolda yeniden kurulur; o an açılamazsa konum denetimi yeniden dener.
@MainActor
public final class ScreenshotWatcher {
    /// Doğrulanmış yeni ekran görüntüsü.
    public var onScreenshot: ((URL) -> Void)?
    /// `false` dönerse yeni dosyalar doğrulanmaz bile (tercih kapalı).
    public var isEnabled: () -> Bool = { true }

    /// İzlenen klasör.
    public private(set) var directory: URL?

    private let resolveDirectory: () -> URL
    private let verifier: ScreenshotVerifier
    private let locationCheckInterval: Duration

    private var source: (any DispatchSourceFileSystemObject)?
    private var known: Set<String> = []
    private var inFlight: Set<String> = []
    private var startedAt = Date.distantPast
    private var locationTask: Task<Void, Never>?
    private var verifyTasks: [String: Task<Void, Never>] = [:]
    private var scanTask: Task<Void, Never>?
    private var rescanRequested = false
    private var rearmTask: Task<Void, Never>?

    nonisolated private static let logger = Logger(subsystem: "com.hamzacakmak.edgelark", category: "shelf")

    /// - Parameters:
    ///   - resolveDirectory: İzlenecek klasör; varsayılanı `screencapture` ayarı.
    ///   - verifier: Öznitelik ve yazım denetimi.
    ///   - locationCheckInterval: Kayıt klasörü değişikliğinin yoklanma aralığı.
    public init(
        resolveDirectory: @escaping () -> URL = { ScreenshotLocation.resolve() },
        verifier: ScreenshotVerifier = ScreenshotVerifier(),
        locationCheckInterval: Duration = .seconds(30)
    ) {
        self.resolveDirectory = resolveDirectory
        self.verifier = verifier
        self.locationCheckInterval = locationCheckInterval
    }

    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    // Kaynaklar `stop()` ile bırakılır.
    nonisolated deinit {}

    /// İzlemeyi başlatır. Zaten çalışıyorsa hiçbir şey yapmaz.
    public func start() {
        guard source == nil else { return }
        startedAt = Date.now
        watch(resolveDirectory())
        let interval = locationCheckInterval
        locationTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                self.checkLocation()
            }
        }
    }

    /// İzlemeyi durdurur; süren doğrulamalar iptal edilir.
    public func stop() {
        locationTask?.cancel()
        locationTask = nil
        verifyTasks.values.forEach { $0.cancel() }
        verifyTasks = [:]
        inFlight = []
        cancelScan()
        rearmTask?.cancel()
        rearmTask = nil
        source?.cancel()
        source = nil
        directory = nil
    }

    /// Kayıt klasörü değiştiyse izlemeyi yeni klasöre taşır. Klasör aynı ama
    /// izleme kaynağı yoksa (klasör silinmiş ya da açılamamıştı) yeniden kurar.
    public func checkLocation() {
        let current = resolveDirectory().standardizedFileURL
        if current == directory {
            if source == nil, rearm(current) { scan() }
            return
        }
        source?.cancel()
        source = nil
        cancelScan()
        watch(current)
    }

    /// Klasörü şimdi tarar (olay kaçtıysa ya da testte elle tetiklemek için).
    /// Liste arka planda alınır; sonuç gelince yeni dosyalar doğrulamaya girer.
    public func scan() {
        guard let directory else { return }
        guard scanTask == nil else {
            rescanRequested = true
            return
        }
        rescanRequested = false
        scanTask = Task { [weak self] in
            let names = await Task.detached(priority: .utility) {
                ScreenshotWatcher.visibleNames(in: directory)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.scanTask = nil
            // Bu arada izlenen klasör değiştiyse eski liste işlenmez.
            guard self.directory == directory else { return }
            let added = names.subtracting(self.known)
            self.known = names
            for name in added.sorted() {
                self.consider(directory.appending(path: name, directoryHint: .notDirectory))
            }
            if self.rescanRequested { self.scan() }
        }
    }

    // MARK: İç

    private func cancelScan() {
        scanTask?.cancel()
        scanTask = nil
        rescanRequested = false
    }

    private func watch(_ url: URL) {
        directory = url
        // Başlangıç listesi senkron: izleme kurulmadan önce var olan dosyalar
        // "yeni" sayılmasın. Yalnız başlangıçta ve klasör değişince alınır.
        known = Self.visibleNames(in: url)
        rearm(url)
    }

    /// Klasöre `DispatchSource` bağlar. Açılamazsa `false`; konum denetimi yeniden dener.
    @discardableResult
    private func rearm(_ url: URL) -> Bool {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            Self.logger.error("Couldn't open screenshot folder: \(url.path, privacy: .public)")
            return false
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        // Kaynağı tutan döngü `cancel()` ile kırılır (iptal işleyicileri bırakır).
        source.setEventHandler { [weak self] in
            let events = source.data
            MainActor.assumeIsolated {
                if events.contains(.delete) || events.contains(.rename) {
                    self?.directoryReplaced()
                } else {
                    self?.scan()
                }
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        self.source = source
        source.resume()
        return true
    }

    /// İzlenen klasörün kendisi silindi ya da taşındı: kaynak artık ölü bir
    /// düğümü izliyor. Kısa bir süre sonra aynı yolda yeniden kurulur (klasör
    /// geri oluşturulmuş olabilir); olmazsa konum denetimi devralır.
    private func directoryReplaced() {
        source?.cancel()
        source = nil
        rearmTask?.cancel()
        rearmTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, !Task.isCancelled else { return }
            self.rearmTask = nil
            guard self.source == nil else { return }
            self.checkLocation()
        }
    }

    private func consider(_ url: URL) {
        let path = url.path
        guard isEnabled(), !inFlight.contains(path) else { return }
        // Başka yerden taşınan eski dosya (ör. arşivden geri sürüklenen eski ekran
        // görüntüsü) yeni yakalama değildir.
        if let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
           created < startedAt.addingTimeInterval(-2) {
            return
        }
        inFlight.insert(path)
        let verifier = verifier
        verifyTasks[path] = Task { [weak self] in
            let confirmed = await verifier.verify(url)
            guard let self else { return }
            self.inFlight.remove(path)
            self.verifyTasks[path] = nil
            guard confirmed, !Task.isCancelled, self.isEnabled() else { return }
            self.onScreenshot?(url)
        }
    }

    /// Klasördeki gizli olmayan dosya adları.
    nonisolated static func visibleNames(in directory: URL) -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(names.filter { !$0.hasPrefix(".") })
    }
}
