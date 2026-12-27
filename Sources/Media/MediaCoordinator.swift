import AppKit
import Foundation
import ImageIO
import Observation

// MARK: - İzin durumu

/// Bir oynatıcı için Automation izninin bilinen durumu.
///
/// macOS izni sormaz, biz de sormayız: ilk AppleEvent gittiğinde sistem diyaloğu
/// çıkar. Sonuç yalnız cevaptan anlaşılır — başarı `authorized`, `-1743` `denied`.
nonisolated public enum MediaAuthorization: String, Sendable, Equatable {
    /// Henüz hiç AppleEvent gönderilmedi.
    case notDetermined
    /// En az bir AppleEvent başarıyla yanıtlandı.
    case authorized
    /// Kullanıcı Sistem Ayarları'nda reddetmiş.
    case denied
}

public extension EdgelarkDefaultsKeys {
    /// Kullanıcı Çalan panelini en az bir kez açtı mı? Automation diyaloğu ancak
    /// bundan sonra çıkabilir (`PLAN.md` §5.10: izin duvarı yok, açılışta soru yok).
    static let mediaAutomationPrompted = EdgelarkDefaultsKey<Bool>("media.automationPrompted", default: false)
}

// MARK: - Koordinatör

/// Oynatıcıları yoklar, aktif olanı seçer ve tek bir ``NowPlayingSnapshot`` sunar.
///
/// Yoklama sıklığı panelin görünürlüğüne bağlıdır:
/// - panel açıkken **1 sn** (ilerleme çubuğu canlı kalsın),
/// - kapalıyken **10 sn** hafif kontrol (peek'teki kapak ve dalga için).
///
/// İzin kuralı: kullanıcı paneli ilk kez açana kadar **hiç AppleEvent gitmez**;
/// kapalıyken yalnız süreç listesine bakılır. Panel bir kez açıldıysa bu hatırlanır
/// ve sonraki açılışlarda kapalıyken de yoklama yapılır.
///
/// Aktif oynatıcı seçimi: çalan öncelikli; ikisi de duruyorsa son aktif olan;
/// o da yoksa sıradaki ilk oynatıcı. Oynatıcı yoksa `snapshot` `nil`.
@Observable
public final class MediaCoordinator {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    // MARK: Gözlemlenen durum

    /// Aktif oynatıcının güncel görüntüsü; oynatıcı ya da parça yoksa `nil`.
    public private(set) var snapshot: NowPlayingSnapshot?
    /// Kapak görselinin çözülmüş hâli. `snapshot.artwork` her değiştiğinde yenilenir;
    /// görünümler her çizimde `NSImage(data:)` kurmasın diye burada tutulur.
    public private(set) var artworkImage: NSImage?
    /// Görüntünün geldiği oynatıcı.
    public private(set) var activePlayerID: MediaPlayerID?
    /// Şu an çalışan oynatıcılar (AppleEvent'siz süreç kontrolü).
    public private(set) var runningPlayers: [MediaPlayerID] = []
    /// Oynatıcı başına izin durumu.
    public private(set) var authorization: [MediaPlayerID: MediaAuthorization] = [:]
    /// Panel açık mı? Yoklama sıklığını belirler.
    public private(set) var isPanelVisible = false
    /// Son yoklamada görülen geçici hata (zaman aşımı vb.). Bir sonraki başarılı yoklama siler.
    public private(set) var lastError: MediaPlayerError?
    /// Kullanıcı paneli en az bir kez açtı mı? `UserDefaults`'ta kalıcıdır.
    public private(set) var hasUserOpenedPanel: Bool

    /// Panel açıkken yoklama aralığı.
    public var activeInterval: Duration = .seconds(1)
    /// Panel kapalıyken yoklama aralığı.
    public var idleInterval: Duration = .seconds(10)

    /// Görüntü her değiştiğinde çağrılır (modülün focus preset hafızası için).
    /// Gözlem dışı: SwiftUI zaten `snapshot`'ı izler.
    @ObservationIgnored public var onSnapshotChange: ((NowPlayingSnapshot?) -> Void)?

    // MARK: İç durum

    @ObservationIgnored private let players: [any MediaPlayer]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var isPolling = false
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var artworkDecodeTask: Task<Void, Never>?
    @ObservationIgnored private var artworkDecodeGeneration = 0
    @ObservationIgnored private var artworkKeyInFlight: String?
    @ObservationIgnored private var artworkFailedKeys: Set<String> = []
    @ObservationIgnored private var pendingVolume: Int?
    @ObservationIgnored private var volumeTask: Task<Void, Never>?
    @ObservationIgnored private var lastVolumeChangeAt: Date = .distantPast
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var lastSeekAt: Date = .distantPast

    /// Kullanıcı kaydırıcıyı bıraktıktan sonra uygulamadan gelen değerin yerel
    /// değeri ezmemesi için tanınan süre — uygulama komutu işleyene kadar.
    private static let localOverrideWindow: TimeInterval = 1.5

    /// - Parameters:
    ///   - players: Yoklanacak oynatıcılar, öncelik sırasıyla. Varsayılan Spotify + Müzik.
    ///   - defaults: "panel bir kez açıldı" bilgisinin yazıldığı yer.
    public init(
        players: [any MediaPlayer]? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.players = players ?? [SpotifyPlayer(), AppleMusicPlayer()]
        self.defaults = defaults
        self.hasUserOpenedPanel = Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.mediaAutomationPrompted.name)
            ?? EdgelarkDefaultsKeys.mediaAutomationPrompted.defaultValue
        for player in self.players {
            authorization[player.id] = .notDetermined
        }
    }

    // MARK: Yaşam döngüsü

    /// Kapalı hâldeki hafif yoklamayı başlatır. AppDelegate açılışta çağırır.
    public func start() {
        guard pollTask == nil else { return }
        restartPolling()
    }

    /// Yoklamayı durdurur ve bekleyen işleri iptal eder.
    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        artworkTask?.cancel()
        artworkTask = nil
        artworkKeyInFlight = nil
        artworkDecodeTask?.cancel()
        artworkDecodeTask = nil
        volumeTask?.cancel()
        volumeTask = nil
        pendingVolume = nil
    }

    /// Panel açıldı: 1 sn'lik yoklama başlar. İlk açılış, ilk AppleEvent'in
    /// gidebileceği andır — Automation diyaloğu varsa burada çıkar.
    public func panelDidAppear() {
        isPanelVisible = true
        if !hasUserOpenedPanel {
            hasUserOpenedPanel = true
            true.edgelarkWrite(to: defaults, key: EdgelarkDefaultsKeys.mediaAutomationPrompted.name)
        }
        restartPolling()
    }

    /// Panel kapandı: 10 sn'lik hafif yoklamaya dönülür.
    public func panelDidDisappear() {
        isPanelVisible = false
        isSeeking = false
        restartPolling()
    }

    /// Tek seferlik yoklama (komut paleti `refresh`).
    public func refresh() async {
        await poll()
    }

    // MARK: Kontroller

    /// Aktif oynatıcı.
    public var activePlayer: (any MediaPlayer)? {
        guard let activePlayerID else { return nil }
        return players.first { $0.id == activePlayerID }
    }

    /// Oynat / duraklat. Arayüz beklemesin diye durum önce yerelde çevrilir.
    public func playPause() {
        guard let player = activePlayer else { return }
        snapshot?.isPlaying.toggle()
        perform { try await player.playPause() }
    }

    public func next() {
        guard let player = activePlayer else { return }
        perform { try await player.next() }
    }

    public func previous() {
        guard let player = activePlayer else { return }
        perform { try await player.previous() }
    }

    /// Ses seviyesi (0…100). Kaydırıcı sürüklenirken çağrılar birleştirilir:
    /// aynı anda en fazla bir AppleEvent yolda olur, en son değer kazanır.
    public func setVolume(_ volume: Int) {
        let clamped = min(max(volume, 0), 100)
        snapshot?.volume = clamped
        lastVolumeChangeAt = .now
        pendingVolume = clamped
        guard volumeTask == nil else { return }
        volumeTask = Task { [weak self] in
            while let self, let target = self.pendingVolume {
                self.pendingVolume = nil
                if let player = self.activePlayer {
                    do {
                        try await player.setVolume(target)
                    } catch let error as MediaPlayerError {
                        self.record(error)
                    } catch {}
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            self?.volumeTask = nil
        }
    }

    /// Kullanıcı ilerleme kaydırıcısını tutmaya başladı; yoklamalar konumu ezmez.
    public func beginSeeking() {
        isSeeking = true
    }

    /// Sürükleme sırasında yerel konum.
    public func updateSeekPosition(_ position: TimeInterval) {
        snapshot?.position = position
    }

    /// Kullanıcı kaydırıcıyı bıraktı: konuma atlanır.
    public func seek(to position: TimeInterval) {
        isSeeking = false
        lastSeekAt = .now
        snapshot?.position = position
        guard let player = activePlayer else { return }
        perform { try await player.seek(to: position) }
    }

    /// Belirli bir parçayı çalar (focus preset). Oynatıcı çalışmıyorsa uygulama
    /// açılır ama komut gönderilmez — kullanıcı açıkça istedi, yine de Edgelark
    /// arka planda uygulama başlatıp çalmaya başlamaz.
    public func play(trackID: String, on playerID: MediaPlayerID) {
        guard let player = players.first(where: { $0.id == playerID }) else { return }
        guard player.isRunning else {
            Self.openPlayer(playerID)
            return
        }
        perform { try await player.play(trackID: trackID) }
    }

    /// Oynatıcı uygulamasını öne alır ya da açar. Yalnız kullanıcının düğmesinden çağrılır.
    public static func openPlayer(_ id: MediaPlayerID) {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: id.bundleID).first {
            running.activate()
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id.bundleID) else {
            EdgelarkLog.media.notice("\(id.displayName, privacy: .public) isn't installed")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Sistem Ayarları › Gizlilik ve Güvenlik › Otomasyon.
    public static func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: Seçim kuralı

    /// Aktif oynatıcıyı seçer. Saf fonksiyon; testler doğrudan çağırır.
    ///
    /// - Parameters:
    ///   - candidates: Parça yüklü oynatıcılar ve çalıp çalmadıkları, öncelik sırasıyla.
    ///   - previous: Bir önceki aktif oynatıcı — geçişlerde yapışkanlık.
    /// - Returns: Çalan varsa (önceki çalıyorsa o, yoksa ilk çalan); yoksa önceki hâlâ
    ///   adaysa o; o da yoksa ilk aday. Aday yoksa `nil`.
    nonisolated public static func preferredPlayer(
        candidates: [(id: MediaPlayerID, isPlaying: Bool)],
        previous: MediaPlayerID?
    ) -> MediaPlayerID? {
        let playing = candidates.filter(\.isPlaying).map(\.id)
        if !playing.isEmpty {
            if let previous, playing.contains(previous) { return previous }
            return playing.first
        }
        if let previous, candidates.contains(where: { $0.id == previous }) { return previous }
        return candidates.first?.id
    }

    // MARK: Yoklama

    private func restartPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.poll()
                let interval = self.isPanelVisible ? self.activeInterval : self.idleInterval
                try? await Task.sleep(for: interval)
            }
        }
    }

    private func poll() async {
        guard !isPolling else { return }
        isPolling = true
        defer { isPolling = false }

        let running = players.filter(\.isRunning)
        runningPlayers = running.map(\.id)
        guard !running.isEmpty else {
            apply(nil, from: nil)
            return
        }
        // §5.10: kullanıcı paneli açmadan önce tek bir AppleEvent bile gitmez.
        guard hasUserOpenedPanel else { return }

        var results: [MediaPlayerID: NowPlayingSnapshot] = [:]
        var transientFailure: MediaPlayerError?
        for player in running {
            do {
                let fetched = try await player.snapshot()
                authorization[player.id] = .authorized
                if let fetched { results[player.id] = fetched }
            } catch let error as MediaPlayerError {
                switch error {
                case .automationDenied:
                    authorization[player.id] = .denied
                case .notRunning:
                    break
                case .timeout, .scriptFailed:
                    transientFailure = error
                }
            } catch {
                transientFailure = .scriptFailed(code: 0, message: error.localizedDescription)
            }
        }

        let candidates = running.compactMap { player -> (id: MediaPlayerID, isPlaying: Bool)? in
            guard let result = results[player.id] else { return nil }
            return (player.id, result.isPlaying)
        }
        let chosen = Self.preferredPlayer(candidates: candidates, previous: activePlayerID)

        if let chosen, let fresh = results[chosen] {
            lastError = nil
            apply(fresh, from: chosen)
        } else if let transientFailure, activePlayerID != nil, snapshot != nil {
            // Geçici hata: son bilinen görüntü ekranda kalır, hata görünür olur.
            lastError = transientFailure
        } else {
            lastError = transientFailure
            apply(nil, from: nil)
        }
    }

    /// Yeni görüntüyü öncekiyle birleştirip yayınlar; kapak gerekiyorsa çeker.
    private func apply(_ fresh: NowPlayingSnapshot?, from playerID: MediaPlayerID?) {
        guard var next = fresh, let playerID else {
            activePlayerID = nil
            setSnapshot(nil)
            return
        }
        next = next.merging(previous: snapshot)
        if let current = snapshot, current.trackID == next.trackID {
            if isSeeking || Date.now.timeIntervalSince(lastSeekAt) < Self.localOverrideWindow {
                next.position = current.position
            }
            if pendingVolume != nil || Date.now.timeIntervalSince(lastVolumeChangeAt) < Self.localOverrideWindow {
                next.volume = current.volume
            }
        }
        activePlayerID = playerID
        setSnapshot(next)
        if next.artwork == nil, let player = players.first(where: { $0.id == playerID }) {
            fetchArtworkIfNeeded(for: next, using: player)
        }
    }

    private func setSnapshot(_ next: NowPlayingSnapshot?) {
        let previousKey = snapshot?.artworkCacheKey
        let previousHadArtwork = snapshot?.artwork != nil
        snapshot = next
        let nextHadArtwork = next?.artwork != nil
        if next?.artworkCacheKey != previousKey || previousHadArtwork != nextHadArtwork {
            decodeArtwork(next?.artwork)
        }
        onSnapshotChange?(next)
    }

    /// Kapağı MainActor dışında çözer (Müzik'in `raw data`'sı megabaytlarca olabilir).
    /// Çözülene dek görsel boştur: önceki parçanın kapağı yeni parçanın üstünde
    /// bir an bile görünmesin. Bu arada kapak yine değiştiyse sonuç atılır.
    private func decodeArtwork(_ data: Data?) {
        artworkDecodeTask?.cancel()
        artworkDecodeTask = nil
        artworkDecodeGeneration &+= 1
        artworkImage = nil
        guard let data else { return }
        let generation = artworkDecodeGeneration
        artworkDecodeTask = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) {
                Self.displayImage(fromArtwork: data)
            }.value
            guard let self, !Task.isCancelled, self.artworkDecodeGeneration == generation else { return }
            self.artworkImage = image
            self.artworkDecodeTask = nil
        }
    }

    /// Kapağın çözülürken aşmayacağı en uzun kenar (piksel). En büyük gösterim
    /// paneldeki 56 pt'lik kare; 2x ekranda 112 px. Pay bırakılmış hâli.
    nonisolated static let artworkMaxPixelSize = 256

    /// Kapak verisini gösterim boyutunda çözer.
    ///
    /// `NSImage(data:)` görseli tam çözünürlükte açar: Spotify kapağı 640 px
    /// (~1,6 MB), Müzik'in `raw data`'sı ise çoğu zaman 1400–3000 px (~8–36 MB)
    /// geliyordu — 56 pt'lik bir kare için. ImageIO küçük resmi doğrudan hedef
    /// boyutta üretir; çözülemezse eski yola düşülür.
    nonisolated static func displayImage(fromArtwork data: Data) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: artworkMaxPixelSize,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return NSImage(data: data) }
        return NSImage(cgImage: image, size: .zero)
    }

    private func fetchArtworkIfNeeded(for target: NowPlayingSnapshot, using player: any MediaPlayer) {
        let key = target.artworkCacheKey
        guard artworkKeyInFlight != key, !artworkFailedKeys.contains(key) else { return }
        artworkTask?.cancel()
        artworkKeyInFlight = key
        artworkTask = Task { [weak self] in
            let data = await player.artwork(for: target)
            guard let self, !Task.isCancelled else { return }
            self.artworkKeyInFlight = nil
            guard let data else {
                self.artworkFailedKeys.insert(key)
                return
            }
            guard var current = self.snapshot, current.artworkCacheKey == key else { return }
            current.artwork = data
            self.setSnapshot(current)
        }
    }

    /// Bir kontrol komutunu çalıştırır, ardından durumu tazeler. Uygulama komutu
    /// işleyene kadar kısa bir pay bırakılır; hemen yoklanırsa eski durum gelir.
    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        Task { [weak self] in
            do {
                try await operation()
            } catch let error as MediaPlayerError {
                self?.record(error)
            } catch {}
            try? await Task.sleep(for: .milliseconds(150))
            await self?.poll()
        }
    }

    private func record(_ error: MediaPlayerError) {
        switch error {
        case .automationDenied:
            if let activePlayerID { authorization[activePlayerID] = .denied }
        case .notRunning:
            break
        case .timeout, .scriptFailed:
            lastError = error
        }
    }
}
