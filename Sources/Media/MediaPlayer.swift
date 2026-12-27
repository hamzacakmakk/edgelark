import AppKit
import Foundation
import OSLog

// MARK: - Oynatıcı kimliği

/// Edgelark'ın konuşabildiği medya oynatıcılar.
///
/// macOS 15.4'ten sonra `MediaRemote` üçüncü partiye kapandı; bu yüzden
/// oynatıcılarla **doğrudan AppleEvents** üzerinden konuşulur. Her oynatıcının
/// bundle kimliği burada durur: çalışıp çalışmadığı `NSRunningApplication` ile
/// bakılır, hiçbir AppleEvent uygulamayı **başlatmaz**.
nonisolated public enum MediaPlayerID: String, CaseIterable, Codable, Sendable, Hashable {
    case spotify
    case appleMusic

    /// Uygulamanın bundle kimliği.
    public var bundleID: String {
        switch self {
        case .spotify: "com.spotify.client"
        case .appleMusic: "com.apple.Music"
        }
    }

    /// Kullanıcıya gösterilen ad.
    public var displayName: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: String(localized: "Music")
        }
    }

    /// Uygulama şu an çalışıyor mu? Süreç listesine bakar, AppleEvent göndermez.
    public var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Uygulama bu Mac'te kurulu mu?
    public var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// Uygulamanın sistemdeki **gerçek** simgesi; kurulu değilse `nil` (arayüz
    /// `music.note` gösterir). Marka görseli bundle'a gömülmez — simge her zaman
    /// kullanıcının Mac'indeki kurulu sürümden okunur ve önbelleklenir.
    @MainActor
    public var appIcon: NSImage? {
        MediaPlayerIconCache.shared.icon(for: self)
    }
}

/// Oynatıcı simgelerinin önbelleği. `NSWorkspace.icon(forFile:)` her çağrıda
/// diske gider; görünümler her çizimde sormasın diye sonuç burada tutulur.
/// "Kurulu değil" cevabı da hatırlanır.
@MainActor
final class MediaPlayerIconCache {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    static let shared = MediaPlayerIconCache()

    private var icons: [MediaPlayerID: NSImage?] = [:]

    init() {}

    /// Oynatıcının uygulama simgesi; kurulu değilse `nil`.
    func icon(for id: MediaPlayerID) -> NSImage? {
        if let cached = icons[id] { return cached }
        let icon = NSWorkspace.shared
            .urlForApplication(withBundleIdentifier: id.bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        icons[id] = .some(icon)
        return icon
    }

    /// Önbelleği boşaltır (uygulama sonradan kurulduysa/silindiyse).
    func invalidate() {
        icons.removeAll()
    }
}

// MARK: - Anlık görüntü

/// Bir oynatıcının belirli bir andaki durumu: parça, konum, ses.
///
/// Tek bir script çalıştırmasından üretilir ve değişmezdir; bir sonraki yoklama
/// yeni bir görüntü verir. Artwork ağır olduğu için ayrı çekilir ve
/// ``merging(previous:)`` ile parça değişmediği sürece önceki görüntüden taşınır.
nonisolated public struct NowPlayingSnapshot: Sendable, Equatable {
    /// Görüntünün geldiği oynatıcı.
    public var playerID: MediaPlayerID
    /// Parçanın kararlı kimliği (Spotify URI'si ya da Müzik persistent ID).
    public var trackID: String
    public var title: String
    public var artist: String
    public var album: String
    /// Kapak görselinin ham baytları (JPEG/PNG). Henüz çekilmediyse `nil`.
    public var artwork: Data?
    /// Spotify'ın verdiği kapak adresi; Müzik için `nil`.
    public var artworkURL: URL?
    /// Parça süresi (saniye).
    public var duration: TimeInterval
    /// Parça içindeki konum (saniye).
    public var position: TimeInterval
    public var isPlaying: Bool
    /// Uygulama ses seviyesi, 0…100.
    public var volume: Int
    /// Görüntünün alındığı an.
    public var capturedAt: Date

    public init(
        playerID: MediaPlayerID,
        trackID: String,
        title: String,
        artist: String,
        album: String,
        artwork: Data? = nil,
        artworkURL: URL? = nil,
        duration: TimeInterval,
        position: TimeInterval,
        isPlaying: Bool,
        volume: Int,
        capturedAt: Date = .now
    ) {
        self.playerID = playerID
        self.trackID = trackID
        self.title = title
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.artworkURL = artworkURL
        self.duration = duration
        self.position = position
        self.isPlaying = isPlaying
        self.volume = volume
        self.capturedAt = capturedAt
    }

    /// 0…1 aralığında ilerleme. Süre bilinmiyorsa 0.
    public var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// Artwork için önbellek anahtarı: Spotify'da adres, Müzik'te parça kimliği.
    public var artworkCacheKey: String {
        if let artworkURL { return artworkURL.absoluteString }
        return "\(playerID.rawValue):\(trackID)"
    }

    /// Yeni görüntüyü öncekiyle birleştirir: aynı parçaysa ve yeni görüntüde
    /// artwork yoksa önceki artwork taşınır. Farklı parçaysa hiçbir şey taşınmaz —
    /// eski kapağın yeni parçanın üstünde bir an bile görünmesi istenmez.
    public func merging(previous: NowPlayingSnapshot?) -> NowPlayingSnapshot {
        guard let previous,
              previous.playerID == playerID,
              previous.trackID == trackID,
              artwork == nil
        else { return self }
        var merged = self
        merged.artwork = previous.artwork
        return merged
    }
}

// MARK: - Hatalar

/// Oynatıcıyla konuşurken çıkabilecek hatalar. Hiçbiri yutulmaz; arayüz duruma
/// göre "izin ver" ya da "çalmıyor" gösterir.
nonisolated public enum MediaPlayerError: Error, Sendable, Equatable {
    /// Uygulama çalışmıyor. Edgelark onu **başlatmaz**.
    case notRunning
    /// Kullanıcı Automation iznini reddetmiş (`-1743`).
    case automationDenied
    /// Uygulama 2 saniyede yanıt vermedi.
    case timeout
    /// Script hatası; kod ve uygulamanın verdiği mesaj.
    case scriptFailed(code: Int, message: String)

    /// Runner'ın hatasını oynatıcı hatasına çevirir.
    public init(_ failure: AppleScriptFailure) {
        switch failure {
        case .automationDenied: self = .automationDenied
        case .timeout: self = .timeout
        case .targetNotRunning: self = .notRunning
        case .noSuchObject: self = .scriptFailed(code: -1728, message: String(localized: "Object not found"))
        case let .compileFailed(message): self = .scriptFailed(code: 0, message: message)
        case let .scriptError(code, message): self = .scriptFailed(code: code, message: message)
        }
    }
}

// MARK: - Protokol

/// Bir medya oynatıcıyla konuşma sözleşmesi.
///
/// Her çağrı arka planda (ayrı kuyruk, 2 sn zaman aşımı) yürür; MainActor asla
/// bloklanmaz. Uygulama çalışmıyorsa çağrılar `MediaPlayerError.notRunning` atar ve
/// **uygulamayı başlatmaz** — `tell application` bloğu çalışmayan uygulamayı ayağa
/// kaldırır, bu yüzden her gönderimden önce süreç listesine bakılır.
@MainActor
public protocol MediaPlayer: AnyObject {
    /// Oynatıcının kimliği.
    var id: MediaPlayerID { get }

    /// Uygulama çalışıyor mu? AppleEvent göndermez.
    var isRunning: Bool { get }

    /// Güncel durum. Uygulama çalışıyor ama parça yoksa `nil`.
    func snapshot() async throws -> NowPlayingSnapshot?

    /// Kapak görselini getirir (Spotify'da HTTP, Müzik'te AppleEvent). Önbellekli.
    func artwork(for snapshot: NowPlayingSnapshot) async -> Data?

    func playPause() async throws
    func next() async throws
    func previous() async throws

    /// Uygulama ses seviyesini ayarlar (0…100).
    func setVolume(_ volume: Int) async throws

    /// Parça içinde konuma atlar (saniye).
    func seek(to position: TimeInterval) async throws

    /// Belirli bir parçayı çalar (focus preset). Parça bulunamazsa hata atar.
    func play(trackID: String) async throws
}

// MARK: - Log

public extension EdgelarkLog {
    /// Medya katmanı: AppleEvents, artwork, yoklama.
    nonisolated static let media = Logger(subsystem: "com.hamzacakmak.edgelark", category: "media")
}
