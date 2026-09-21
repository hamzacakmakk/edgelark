import CoreServices
import Foundation
import OSLog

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
/// Ad kalıbı güvenilmez — "Ekran Resmi …", "Screenshot …", "Bildschirmfoto …" dile
/// ve kullanıcı ayarına göre değişir. Doğruluk kaynağı Spotlight özniteliğidir.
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
        for attempt in 0...max(0, attributeRetries) {
            if attempt > 0 {
                try? await Task.sleep(for: attributeRetryInterval)
                if Task.isCancelled { return false }
            }
            if let value = attributes.isScreenCapture(url) { return value }
        }
        return false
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

    /// Yazım bitince özniteliği denetler.
    public func verify(_ url: URL) async -> Bool {
        guard await waitUntilWritten(url) else { return false }
        return await isScreenCapture(url)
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

    nonisolated private static let logger = Logger(subsystem: "com.hamzacakmak.perch", category: "shelf")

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
        source?.cancel()
        source = nil
        directory = nil
    }

    /// Kayıt klasörü değiştiyse izlemeyi yeni klasöre taşır.
    public func checkLocation() {
        let current = resolveDirectory().standardizedFileURL
        guard current != directory else { return }
        source?.cancel()
        source = nil
        watch(current)
    }

    /// Klasörü şimdi tarar (olay kaçtıysa ya da testte elle tetiklemek için).
    public func scan() {
        guard let directory else { return }
        let names = Self.visibleNames(in: directory)
        let added = names.subtracting(known)
        known = names
        for name in added.sorted() {
            consider(directory.appending(path: name, directoryHint: .notDirectory))
        }
    }

    // MARK: İç

    private func watch(_ url: URL) {
        directory = url
        known = Self.visibleNames(in: url)
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            Self.logger.error("Ekran görüntüsü klasörü açılamadı: \(url.path, privacy: .public)")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.scan()
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        self.source = source
        source.resume()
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
