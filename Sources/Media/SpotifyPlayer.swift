import Foundation

/// Spotify ile AppleEvents üzerinden konuşan oynatıcı.
///
/// Spotify Web API bu fazda **yok**: yerel uygulama scriptable'dır, çalan parçayı,
/// konumu ve sesi doğrudan verir. Kapak görseli `artwork url` ile gelir; HTTP'den
/// indirilir ve ``ArtworkCache`` ile diskte saklanır.
///
/// Uygulama çalışmıyorsa hiçbir çağrı Spotify'ı **başlatmaz**.
public final class SpotifyPlayer: MediaPlayer {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    public let id: MediaPlayerID = .spotify

    private let core: ScriptedPlayerCore
    private let artworkCache: ArtworkCache

    public init(runner: AppleScriptRunner = .shared, artworkCache: ArtworkCache = .shared) {
        self.core = ScriptedPlayerCore(id: .spotify, dialect: .spotify, runner: runner)
        self.artworkCache = artworkCache
    }

    public var isRunning: Bool { core.isRunning }

    public func snapshot() async throws -> NowPlayingSnapshot? {
        try await core.snapshot()
    }

    /// Kapak: `artwork url` adresinden indirilir, önbelleklidir. Adres yoksa `nil`.
    public func artwork(for snapshot: NowPlayingSnapshot) async -> Data? {
        guard let url = snapshot.artworkURL else { return nil }
        return await artworkCache.fetch(url)
    }

    public func playPause() async throws {
        _ = try await core.run(MediaScripts.playPause(.spotify))
    }

    public func next() async throws {
        _ = try await core.run(MediaScripts.nextTrack(.spotify))
    }

    public func previous() async throws {
        _ = try await core.run(MediaScripts.previousTrack(.spotify))
    }

    public func setVolume(_ volume: Int) async throws {
        _ = try await core.run(MediaScripts.setVolume(.spotify, volume))
    }

    public func seek(to position: TimeInterval) async throws {
        _ = try await core.run(MediaScripts.seek(.spotify, to: position))
    }

    /// `spotify:track:…` URI'sini çalar.
    public func play(trackID: String) async throws {
        _ = try await core.run(MediaScripts.play(.spotify, trackID: trackID))
    }
}
