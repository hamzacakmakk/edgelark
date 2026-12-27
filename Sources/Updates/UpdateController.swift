import Foundation
import Observation
@preconcurrency import Sparkle

/// Sparkle'ın `SPUStandardUpdaterController`'ını SwiftUI'nin gözlemleyebileceği
/// biçimde saran denetleyici.
///
/// Menü çubuğundaki "Güncellemeleri Denetle…" ve Ayarlar > Hakkında buradan beslenir.
/// Sparkle'ın kendi arayüzü (bulundu / indiriliyor / kur) olduğu gibi kullanılır;
/// bu sınıf yalnız durum ve komut köprüsüdür.
///
/// **Geliştirme derlemesinde Sparkle başlatılmaz.** `DEBUG` koşulunda ya da
/// `Info.plist`'teki `SUPublicEDKey` boşken güncelleyici `startingUpdater: false`
/// ile kurulur ve `startUpdater()` hiç çağrılmaz; aksi hâlde Sparkle birkaç saniye
/// sonra "misconfigured" uyarısı gösterir. Bu durumda `isEnabled == false` olur ve
/// arayüz güncelleme satırını gizler.
@Observable
public final class UpdateController {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = UpdateController()

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private let bridge: UpdaterDelegateBridge
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    /// Güncelleyici gerçekten çalışıyor mu? Debug/imzasız derlemede `false`.
    public let isEnabled: Bool

    /// Neden devre dışı? Ayarlar bunu yardımcı metin olarak gösterebilir. Etkinse `nil`.
    public let disabledReason: String?

    /// Şu an el ile denetim yapılabilir mi? Denetim sürerken `false`.
    /// Sparkle'ın KVO yayınından beslenir; menü öğesi doğrulaması için uygundur.
    public private(set) var canCheckForUpdates: Bool = false

    /// Son denetimin zamanı (başarılı ya da değil). Hiç denetlenmediyse `nil`.
    public private(set) var lastCheckDate: Date?

    /// Günde bir (`SUScheduledCheckInterval`) otomatik denetim açık mı?
    /// Değer Sparkle'ın kendi `UserDefaults` kaydında yaşar.
    public var automaticallyChecks: Bool {
        get {
            access(keyPath: \.automaticallyChecks)
            return controller.updater.automaticallyChecksForUpdates
        }
        set {
            withMutation(keyPath: \.automaticallyChecks) {
                controller.updater.automaticallyChecksForUpdates = newValue
            }
        }
    }

    /// Uygulamanın çalışan sürümü — "0.1.0 (1)" biçiminde, Hakkında ekranı için.
    public var currentVersionDescription: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// - Parameters:
    ///   - bundle: Sparkle anahtarlarının okunduğu paket; testler başka paket verebilir.
    ///   - forceEnabled: Debug derlemesinde bile Sparkle'ı başlatır (yalnız el ile deneme için).
    public init(bundle: Bundle = .main, forceEnabled: Bool = false) {
        let publicKey = (bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) ?? ""
        let hasKey = !publicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        var reason: String?
        #if DEBUG
        if !forceEnabled {
            reason = String(localized: "Update checks are off in development builds.")
        }
        #endif
        if !hasKey {
            reason = String(localized: "SUPublicEDKey is empty; it's set in signed release builds.")
        }

        let enabled = reason == nil
        isEnabled = enabled
        disabledReason = reason

        let bridge = UpdaterDelegateBridge()
        self.bridge = bridge
        controller = SPUStandardUpdaterController(
            startingUpdater: enabled,
            updaterDelegate: bridge,
            userDriverDelegate: nil
        )

        bridge.onCycleFinished = { [weak self] in
            Task { @MainActor [weak self] in self?.refreshFromUpdater() }
        }
        observations.append(
            controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor [weak self] in self?.canCheckForUpdates = value }
            }
        )
        refreshFromUpdater()

        if enabled {
            let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? "-"
            EdgelarkLog.app.info("Sparkle started; feed: \(feed)")
        } else {
            EdgelarkLog.app.debug("Sparkle disabled: \(reason ?? "-")")
        }
    }

    /// Kullanıcı isteğiyle şimdi denetler. Sparkle kendi pencerelerini gösterir;
    /// güncelleyici devre dışıysa hiçbir şey yapmaz.
    public func checkForUpdates() {
        guard isEnabled, canCheckForUpdates else { return }
        controller.checkForUpdates(nil)
    }

    private func refreshFromUpdater() {
        lastCheckDate = controller.updater.lastUpdateCheckDate
        canCheckForUpdates = controller.updater.canCheckForUpdates
    }
}

// MARK: - Delegate köprüsü

/// Sparkle'ın nonisolated delegate çağrılarını MainActor'a taşıyan ince köprü.
/// `UpdateController`'ın kendisi delegate olsaydı Sparkle'ın çağrı iş parçacığına
/// güvenmek gerekirdi; burada yalnız `@Sendable` bir kapanış tetiklenir.
nonisolated private final class UpdaterDelegateBridge: NSObject, SPUUpdaterDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _onCycleFinished: (@Sendable () -> Void)?

    var onCycleFinished: (@Sendable () -> Void)? {
        get { lock.withLock { _onCycleFinished } }
        set { lock.withLock { _onCycleFinished = newValue } }
    }

    func updater(
        _ updater: SPUUpdater,
        didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
        error: (any Error)?
    ) {
        onCycleFinished?()
    }
}
