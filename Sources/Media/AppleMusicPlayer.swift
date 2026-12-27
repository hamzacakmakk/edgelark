import Foundation

/// Apple Music (Müzik.app) ile AppleEvents üzerinden konuşan oynatıcı.
///
/// Parça kimliği `persistent ID`'dir. Kapak görseli ayrı bir AppleEvent'le
/// (`raw data of artwork 1`) gelir; yalnız parça değiştiğinde çekilir ve
/// ``ArtworkCache`` ile saklanır. Kütüphane dışı akışlarda kimlik yoksa
/// ayrıştırıcı ad + sanatçı + albümden türetilmiş kimlik üretir.
///
/// Uygulama çalışmıyorsa hiçbir çağrı Müzik'i **başlatmaz**.
public final class AppleMusicPlayer: MediaPlayer {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    public let id: MediaPlayerID = .appleMusic

    private let core: ScriptedPlayerCore
    private let artworkCache: ArtworkCache

    public init(runner: AppleScriptRunner = .shared, artworkCache: ArtworkCache = .shared) {
        self.core = ScriptedPlayerCore(id: .appleMusic, dialect: .appleMusic, runner: runner)
        self.artworkCache = artworkCache
    }

    public var isRunning: Bool { core.isRunning }

    public func snapshot() async throws -> NowPlayingSnapshot? {
        try await core.snapshot()
    }

    /// Kapak: önbellekte yoksa `raw data of artwork 1 of current track` çekilir.
    /// Çekim sırasında parça değiştiyse (script hâlâ "current track"e bakar)
    /// yanlış kapak önbelleğe girmesin diye sonuç yalnız aynı parça için saklanır.
    public func artwork(for snapshot: NowPlayingSnapshot) async -> Data? {
        let key = snapshot.artworkCacheKey
        if let cached = await artworkCache.cached(forKey: key) { return cached }
        guard let value = try? await core.run(MediaScripts.appleMusicArtwork(), coalescing: true),
              let data = value.data, !data.isEmpty
        else { return nil }
        guard let current = try? await core.snapshot(), current.trackID == snapshot.trackID else {
            return nil
        }
        await artworkCache.store(data, forKey: key)
        return data
    }

    public func playPause() async throws {
        _ = try await core.run(MediaScripts.playPause(.appleMusic))
    }

    public func next() async throws {
        _ = try await core.run(MediaScripts.nextTrack(.appleMusic))
    }

    public func previous() async throws {
        _ = try await core.run(MediaScripts.previousTrack(.appleMusic))
    }

    public func setVolume(_ volume: Int) async throws {
        _ = try await core.run(MediaScripts.setVolume(.appleMusic, volume))
    }

    public func seek(to position: TimeInterval) async throws {
        _ = try await core.run(MediaScripts.seek(.appleMusic, to: position))
    }

    /// Kütüphanedeki `persistent ID` ile parçayı çalar. Türetilmiş kimlikler
    /// (`appleMusic:derived:…`) kütüphanede aranamaz; bu durumda hata atar.
    public func play(trackID: String) async throws {
        guard !trackID.hasPrefix("\(MediaPlayerID.appleMusic.rawValue):derived:") else {
            throw MediaPlayerError.scriptFailed(code: -1728, message: String(localized: "Track isn't in the library"))
        }
        _ = try await core.run(MediaScripts.play(.appleMusic, trackID: trackID))
    }
}
