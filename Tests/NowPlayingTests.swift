import AppKit
import Foundation
import Testing

@testable import Edgelark

// MARK: - Yardımcılar

/// Ayırıcıyla birleştirilmiş script çıktısı üretir.
private func joined(_ fields: [String]) -> String {
    fields.joined(separator: String(NowPlayingScriptParser.separator))
}

/// Testler arası sızmayan `UserDefaults`.
private func isolatedDefaults() -> UserDefaults {
    let name = "com.hamzacakmak.edgelark.tests.nowplaying.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

/// AppleEvent göndermeyen sahte oynatıcı. Ne döneceği testte kurulur.
@MainActor
private final class FakePlayer: MediaPlayer {
    let id: MediaPlayerID
    var isRunning: Bool
    var result: Result<NowPlayingSnapshot?, MediaPlayerError>
    var artworkData: Data?
    private(set) var snapshotCalls = 0
    private(set) var commands: [String] = []

    init(id: MediaPlayerID, isRunning: Bool = true, result: Result<NowPlayingSnapshot?, MediaPlayerError> = .success(nil)) {
        self.id = id
        self.isRunning = isRunning
        self.result = result
    }

    func snapshot() async throws -> NowPlayingSnapshot? {
        snapshotCalls += 1
        return try result.get()
    }

    func artwork(for snapshot: NowPlayingSnapshot) async -> Data? { artworkData }
    func playPause() async throws { commands.append("playPause") }
    func next() async throws { commands.append("next") }
    func previous() async throws { commands.append("previous") }
    func setVolume(_ volume: Int) async throws { commands.append("volume:\(volume)") }
    func seek(to position: TimeInterval) async throws { commands.append("seek:\(Int(position))") }
    func play(trackID: String) async throws { commands.append("play:\(trackID)") }
}

private func sampleSnapshot(
    player: MediaPlayerID = .spotify,
    trackID: String = "spotify:track:abc",
    title: String = "Weightless",
    isPlaying: Bool = true,
    artwork: Data? = nil
) -> NowPlayingSnapshot {
    NowPlayingSnapshot(
        playerID: player,
        trackID: trackID,
        title: title,
        artist: "Marconi Union",
        album: "Weightless",
        artwork: artwork,
        artworkURL: player == .spotify ? URL(string: "https://i.scdn.co/image/abc") : nil,
        duration: 480,
        position: 12,
        isPlaying: isPlaying,
        volume: 55
    )
}

// MARK: - Script çıktısı ayrıştırma

@Suite("Script çıktısı ayrıştırma")
struct NowPlayingParserTests {
    @Test("Spotify çıktısı: tüm alanlar, ms → saniye")
    func spotifyFullOutput() throws {
        let text = joined([
            "playing", "62", "83250.0",
            "spotify:track:4uLU6hMCjMI75M1A2tKUQC", "Never Gonna Give You Up", "Rick Astley",
            "Whenever You Need Somebody", "213573", "https://i.scdn.co/image/ab67616d0000b273",
        ])
        let snapshot = try #require(NowPlayingScriptParser.parse(text, player: .spotify))
        #expect(snapshot.playerID == .spotify)
        #expect(snapshot.isPlaying)
        #expect(snapshot.volume == 62)
        #expect(abs(snapshot.position - 83.25) < 0.001)
        #expect(abs(snapshot.duration - 213.573) < 0.001)
        #expect(snapshot.trackID == "spotify:track:4uLU6hMCjMI75M1A2tKUQC")
        #expect(snapshot.title == "Never Gonna Give You Up")
        #expect(snapshot.artist == "Rick Astley")
        #expect(snapshot.album == "Whenever You Need Somebody")
        #expect(snapshot.artworkURL?.host == "i.scdn.co")
        #expect(snapshot.artworkCacheKey == "https://i.scdn.co/image/ab67616d0000b273")
    }

    @Test("Müzik çıktısı: duraklatılmış, kapak adresi yok, yerel ondalık ve üstel sayılar")
    func appleMusicOutputWithLocaleNumbers() throws {
        let text = joined([
            "paused", "40", "1,25E+4",
            "3A1B2C3D4E5F6071", "Clair de Lune", "Claude Debussy", "Suite bergamasque", "312500,0", "",
        ])
        let snapshot = try #require(NowPlayingScriptParser.parse(text, player: .appleMusic))
        #expect(!snapshot.isPlaying)
        #expect(snapshot.volume == 40)
        #expect(abs(snapshot.position - 12.5) < 0.001)
        #expect(abs(snapshot.duration - 312.5) < 0.001)
        #expect(snapshot.artworkURL == nil)
        #expect(snapshot.artworkCacheKey == "appleMusic:3A1B2C3D4E5F6071")
    }

    @Test("Kimlik yoksa ad + sanatçı + albümden türetilir")
    func fallbackTrackID() throws {
        let text = joined(["playing", "50", "0", "", "Song", "Artist", "Album", "1000", ""])
        let snapshot = try #require(NowPlayingScriptParser.parse(text, player: .appleMusic))
        #expect(snapshot.trackID == "appleMusic:derived:Song|Artist|Album")
    }

    @Test("Yalnız başlık (parça yok) nil döner")
    func headerOnlyIsNil() {
        #expect(NowPlayingScriptParser.parse(joined(["stopped", "50", "0"]), player: .spotify) == nil)
    }

    @Test("Boş ad ve kimlik parça yok sayılır")
    func emptyTrackIsNil() {
        let text = joined(["stopped", "50", "0", "", "", "", "", "0", ""])
        #expect(NowPlayingScriptParser.parse(text, player: .spotify) == nil)
    }

    @Test("Bozuk girdi çökmez, nil döner")
    func garbageIsNil() {
        #expect(NowPlayingScriptParser.parse("", player: .spotify) == nil)
        #expect(NowPlayingScriptParser.parse("missing value", player: .spotify) == nil)
        #expect(NowPlayingScriptParser.parse(joined(["playing", "x", "y", "id"]), player: .spotify) == nil)
    }

    @Test("Sayı olmayan alanlar sıfıra düşer, ses 0…100'e kırpılır")
    func tolerantNumbers() throws {
        let text = joined(["playing", "150", "abc", "id", "T", "A", "B", "-5", ""])
        let snapshot = try #require(NowPlayingScriptParser.parse(text, player: .spotify))
        #expect(snapshot.volume == 100)
        #expect(snapshot.position == 0)
        #expect(snapshot.duration == 0)
        #expect(snapshot.progress == 0)
    }

    @Test("Geçersiz kapak adresi yok sayılır")
    func invalidArtworkURL() throws {
        let text = joined(["playing", "50", "0", "id", "T", "A", "B", "1000", "not a url"])
        let snapshot = try #require(NowPlayingScriptParser.parse(text, player: .spotify))
        #expect(snapshot.artworkURL == nil)
    }

    @Test("Sayı çözümleyici")
    func numberParsing() {
        #expect(NowPlayingScriptParser.number("12,5") == 12.5)
        #expect(NowPlayingScriptParser.number(" 1.0E+4 ") == 10000)
        #expect(NowPlayingScriptParser.number("") == nil)
        #expect(NowPlayingScriptParser.number("abc") == nil)
    }
}

// MARK: - Snapshot birleştirme ve seçim

@Suite("Snapshot birleştirme")
struct NowPlayingMergeTests {
    @Test("Aynı parça: önceki kapak taşınır")
    func carriesArtworkForSameTrack() {
        let previous = sampleSnapshot(artwork: Data([1, 2, 3]))
        var fresh = sampleSnapshot()
        fresh.position = 20
        let merged = fresh.merging(previous: previous)
        #expect(merged.artwork == Data([1, 2, 3]))
        #expect(merged.position == 20)
    }

    @Test("Farklı parça: kapak taşınmaz")
    func dropsArtworkForDifferentTrack() {
        let previous = sampleSnapshot(artwork: Data([1, 2, 3]))
        let fresh = sampleSnapshot(trackID: "spotify:track:other")
        #expect(fresh.merging(previous: previous).artwork == nil)
    }

    @Test("Yeni görüntünün kendi kapağı varsa korunur")
    func keepsFreshArtwork() {
        let previous = sampleSnapshot(artwork: Data([1]))
        let fresh = sampleSnapshot(artwork: Data([2]))
        #expect(fresh.merging(previous: previous).artwork == Data([2]))
    }

    @Test("Farklı oynatıcı aynı kimlik: taşınmaz")
    func differentPlayerDoesNotMerge() {
        let previous = sampleSnapshot(player: .spotify, artwork: Data([1]))
        let fresh = sampleSnapshot(player: .appleMusic)
        #expect(fresh.merging(previous: previous).artwork == nil)
    }

    @Test("İlerleme 0…1'e kırpılır")
    func progressClamped() {
        var snapshot = sampleSnapshot()
        snapshot.position = 1000
        #expect(snapshot.progress == 1)
        snapshot.duration = 0
        #expect(snapshot.progress == 0)
    }
}

@Suite("Aktif oynatıcı seçimi")
struct PreferredPlayerTests {
    @Test("Çalan öncelikli")
    func playingWins() {
        let chosen = MediaCoordinator.preferredPlayer(
            candidates: [(.spotify, false), (.appleMusic, true)],
            previous: .spotify
        )
        #expect(chosen == .appleMusic)
    }

    @Test("İkisi de çalıyorsa önceki kalır")
    func stickyWhenBothPlaying() {
        let chosen = MediaCoordinator.preferredPlayer(
            candidates: [(.spotify, true), (.appleMusic, true)],
            previous: .appleMusic
        )
        #expect(chosen == .appleMusic)
    }

    @Test("Hiçbiri çalmıyorsa önceki, o da yoksa ilk aday")
    func fallbackOrder() {
        #expect(MediaCoordinator.preferredPlayer(candidates: [(.spotify, false), (.appleMusic, false)], previous: .appleMusic) == .appleMusic)
        #expect(MediaCoordinator.preferredPlayer(candidates: [(.spotify, false), (.appleMusic, false)], previous: nil) == .spotify)
        #expect(MediaCoordinator.preferredPlayer(candidates: [], previous: .spotify) == nil)
    }
}

// MARK: - Hata sınıflandırma ve scriptler

@Suite("AppleEvent hataları")
struct AppleScriptFailureTests {
    @Test("Kodlar duruma çevrilir")
    func classification() {
        #expect(AppleScriptFailure.classify(code: -1743, message: "") == .automationDenied)
        #expect(AppleScriptFailure.classify(code: -600, message: "") == .targetNotRunning)
        #expect(AppleScriptFailure.classify(code: -609, message: "") == .targetNotRunning)
        #expect(AppleScriptFailure.classify(code: -1712, message: "") == .timeout)
        #expect(AppleScriptFailure.classify(code: -1728, message: "") == .noSuchObject)
        #expect(AppleScriptFailure.classify(code: -2700, message: "x") == .scriptError(code: -2700, message: "x"))
    }

    @Test("Oynatıcı hatasına çeviri")
    func mediaPlayerErrorMapping() {
        #expect(MediaPlayerError(.automationDenied) == .automationDenied)
        #expect(MediaPlayerError(.timeout) == .timeout)
        #expect(MediaPlayerError(.targetNotRunning) == .notRunning)
        #expect(MediaPlayerError(.compileFailed("syntax")) == .scriptFailed(code: 0, message: "syntax"))
    }
}

@Suite("Script üretimi")
struct MediaScriptsTests {
    @Test("Snapshot scripti bundle kimliğini ve zaman aşımını içerir")
    func snapshotScriptShape() {
        let spotify = MediaScripts.snapshot(.spotify)
        #expect(spotify.contains("tell application id \"com.spotify.client\""))
        #expect(spotify.contains("with timeout of 2 seconds"))
        #expect(spotify.contains("artwork url of t"))
        #expect(spotify.contains("* 1"))

        let music = MediaScripts.snapshot(.appleMusic)
        #expect(music.contains("tell application id \"com.apple.Music\""))
        #expect(music.contains("persistent ID of t"))
        #expect(music.contains("* 1000"))
    }

    @Test("Seek konumu yerelden bağımsız nokta ile yazılır")
    func seekLiteral() {
        let script = MediaScripts.seek(.spotify, to: 83.5)
        #expect(script.contains("set player position to 83.500"))
        #expect(!script.contains("83,5"))
        #expect(MediaScripts.seek(.spotify, to: -3).contains("set player position to 0.000"))
    }

    @Test("Ses 0…100'e kırpılır")
    func volumeClamped() {
        #expect(MediaScripts.setVolume(.appleMusic, 140).contains("set sound volume to 100"))
        #expect(MediaScripts.setVolume(.appleMusic, -1).contains("set sound volume to 0"))
    }

    @Test("Parça kimliği AppleScript dizgesi için kaçışlanır")
    func playEscapes() {
        let script = MediaScripts.play(.spotify, trackID: "spotify:track:a\"b\\c")
        #expect(script.contains("play track \"spotify:track:a\\\"b\\\\c\""))
        let music = MediaScripts.play(.appleMusic, trackID: "ABCDEF0123456789")
        #expect(music.contains("whose persistent ID is \"ABCDEF0123456789\""))
    }
}

@Suite("Süre biçimleri")
struct NowPlayingFormattingTests {
    @Test("m:ss ve h:mm:ss")
    func timeFormats() {
        #expect(NowPlayingFormatting.time(0) == "0:00")
        #expect(NowPlayingFormatting.time(65) == "1:05")
        #expect(NowPlayingFormatting.time(3725) == "1:02:05")
        #expect(NowPlayingFormatting.time(-4) == "0:00")
        #expect(NowPlayingFormatting.time(.infinity) == "0:00")
    }

    @Test("Erişilebilirlik değeri")
    func accessibilityValue() {
        #expect(NowPlayingFormatting.progressAccessibilityValue(position: 125, duration: 250) == "2:05 / 4:10")
    }
}

// MARK: - AppleScript çalıştırıcı

/// Gerçek `NSAppleScript` yolu, hedef uygulama olmadan: script kendi sürecimizde
/// koşar. Spotify/Müzik'e AppleEvent gitmez, Automation diyaloğu çıkmaz.
@Suite("AppleScript çalıştırıcı")
struct AppleScriptRunnerTests {
    @Test("Basit script metin döndürür ve derlenmiş hâli tekrar kullanılır")
    func runsAndCaches() async {
        let runner = AppleScriptRunner(label: "edgelark.tests.applescript")
        let source = "return \"edgelark\" & (character id 31) & \"ok\""
        for _ in 0 ..< 2 {
            let outcome = await runner.run(source)
            guard case let .success(value) = outcome else {
                Issue.record("Beklenmeyen sonuç: \(outcome)")
                return
            }
            #expect(value.text == "edgelark\u{1F}ok")
        }
    }

    @Test("Derleme hatası sınıflandırılır")
    func compileFailure() async {
        let runner = AppleScriptRunner(label: "edgelark.tests.applescript.compile")
        let outcome = await runner.run("set st to \"reserved word\"")
        guard case let .failure(failure) = outcome, case .compileFailed = failure else {
            Issue.record("Derleme hatası bekleniyordu: \(outcome)")
            return
        }
    }

    @Test("Uzun süren script Edgelark tarafında zaman aşımına uğrar, MainActor beklemez")
    func timesOut() async {
        let runner = AppleScriptRunner(label: "edgelark.tests.applescript.timeout")
        let started = ContinuousClock.now
        let outcome = await runner.run("delay 3\nreturn \"late\"", timeout: .milliseconds(300))
        let elapsed = ContinuousClock.now - started
        guard case let .failure(failure) = outcome else {
            Issue.record("Zaman aşımı bekleniyordu: \(outcome)")
            return
        }
        #expect(failure == .timeout)
        #expect(elapsed < .seconds(2))
    }
}

// MARK: - Artwork önbelleği

@Suite("Artwork önbelleği")
struct ArtworkCacheTests {
    @Test("Dosya adı SHA-256 hex, kararlı")
    func stableFileName() {
        let name = ArtworkCache.fileName(forKey: "https://i.scdn.co/image/x")
        #expect(name.count == 64)
        #expect(name == ArtworkCache.fileName(forKey: "https://i.scdn.co/image/x"))
        #expect(name != ArtworkCache.fileName(forKey: "https://i.scdn.co/image/y"))
    }

    @Test("Bellek önbelleği yazar ve okur, sınırı aşınca en eskiyi düşürür")
    func memoryLRU() async {
        let cache = ArtworkCache(directory: nil, memoryLimit: 2)
        await cache.store(Data([1]), forKey: "a")
        await cache.store(Data([2]), forKey: "b")
        #expect(await cache.cached(forKey: "a") == Data([1]))
        await cache.store(Data([3]), forKey: "c")
        // "a" en son okunduğu için kaldı, "b" düştü.
        #expect(await cache.cached(forKey: "b") == nil)
        #expect(await cache.cached(forKey: "a") == Data([1]))
        #expect(await cache.cached(forKey: "c") == Data([3]))
    }

    @Test("Bellek önbelleği bayt sınırını aşınca en eskiyi düşürür, en yeniyi tutar")
    func memoryByteLimit() async {
        let cache = ArtworkCache(directory: nil, memoryLimit: 24, memoryByteLimit: 10)
        await cache.store(Data(repeating: 1, count: 4), forKey: "a")
        await cache.store(Data(repeating: 2, count: 4), forKey: "b")
        await cache.store(Data(repeating: 3, count: 4), forKey: "c")
        #expect(await cache.cached(forKey: "a") == nil)
        #expect(await cache.cached(forKey: "b") != nil)
        #expect(await cache.cached(forKey: "c") != nil)
        // Sınırdan büyük tek görsel de kalır: kapak hiç gösterilmemezlik etmesin.
        await cache.store(Data(repeating: 4, count: 16), forKey: "big")
        #expect(await cache.cached(forKey: "big") != nil)
        #expect(await cache.cached(forKey: "c") == nil)
    }

    @Test("Kapak gösterim boyutunda çözülür")
    func artworkDecodedAtDisplaySize() throws {
        let side = 1_024
        let context = try #require(CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let source = try #require(context.makeImage())
        let png = try #require(ShelfImageCodec.pngData(from: source))

        let image = try #require(MediaCoordinator.displayImage(fromArtwork: png))
        let pixels = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(max(pixels.width, pixels.height) == MediaCoordinator.artworkMaxPixelSize)
    }

    @Test("Boş veri yazılmaz")
    func emptyIgnored() async {
        let cache = ArtworkCache(directory: nil)
        await cache.store(Data(), forKey: "empty")
        #expect(await cache.cached(forKey: "empty") == nil)
    }
}

// MARK: - Focus preset hafızası

@Suite("Focus preset hafızası")
struct FocusPresetStoreTests {
    @Test("Hatırla, geri oku, unut")
    func rememberRecallForget() {
        let store = FocusPresetStore(defaults: isolatedDefaults())
        let preset = FocusPreset(sampleSnapshot())
        #expect(store.preset(for: "/p/a") == nil)
        #expect(store.remember(preset, for: "/p/a"))
        let recalled = store.preset(for: "/p/a")
        #expect(recalled?.trackID == preset.trackID)
        #expect(recalled?.playerID == .spotify)
        #expect(recalled?.title == "Weightless")
        #expect(store.count == 1)
        store.forget(projectID: "/p/a")
        #expect(store.preset(for: "/p/a") == nil)
        #expect(store.count == 0)
    }

    @Test("Aynı parça yeniden yazılmaz, farklı parça ezer")
    func noRewriteForSameTrack() {
        let store = FocusPresetStore(defaults: isolatedDefaults())
        let first = FocusPreset(sampleSnapshot())
        #expect(store.remember(first, for: "/p/a"))
        #expect(!store.remember(first, for: "/p/a"))
        let other = FocusPreset(sampleSnapshot(trackID: "spotify:track:zzz", title: "Other"))
        #expect(store.remember(other, for: "/p/a"))
        #expect(store.preset(for: "/p/a")?.title == "Other")
    }

    @Test("Projeler birbirine karışmaz")
    func perProjectIsolation() {
        let store = FocusPresetStore(defaults: isolatedDefaults())
        store.remember(FocusPreset(sampleSnapshot(trackID: "a")), for: "/p/a")
        store.remember(FocusPreset(sampleSnapshot(trackID: "b")), for: "/p/b")
        #expect(store.preset(for: "/p/a")?.trackID == "a")
        #expect(store.preset(for: "/p/b")?.trackID == "b")
    }

    @Test("Görünen satır")
    func displayLine() {
        #expect(FocusPreset(sampleSnapshot()).displayLine == "Weightless — Marconi Union")
        let noArtist = FocusPreset(playerID: .spotify, trackID: "x", title: "Solo", artist: "")
        #expect(noArtist.displayLine == "Solo")
    }
}

// MARK: - Koordinatör

@Suite("Medya koordinatörü")
struct MediaCoordinatorTests {
    @Test("Panel hiç açılmadıysa AppleEvent gitmez")
    func noEventsBeforeFirstPanelOpen() async {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot()))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        await coordinator.refresh()
        #expect(spotify.snapshotCalls == 0)
        #expect(coordinator.snapshot == nil)
        #expect(coordinator.runningPlayers == [.spotify])
        #expect(!coordinator.hasUserOpenedPanel)
    }

    @Test("Panel açılınca yoklama başlar ve görüntü gelir")
    func snapshotAfterPanelOpen() async {
        let defaults = isolatedDefaults()
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot()))
        let coordinator = MediaCoordinator(players: [spotify], defaults: defaults)
        coordinator.panelDidAppear()
        coordinator.stop()
        await coordinator.refresh()
        #expect(spotify.snapshotCalls >= 1)
        #expect(coordinator.snapshot?.title == "Weightless")
        #expect(coordinator.activePlayerID == .spotify)
        #expect(coordinator.authorization[.spotify] == .authorized)
        #expect(coordinator.hasUserOpenedPanel)
        // Karar kalıcı: yeni koordinatör aynı defaults ile açılmış sayar.
        #expect(MediaCoordinator(players: [], defaults: defaults).hasUserOpenedPanel)
    }

    @Test("İzin reddi kaydedilir, görüntü boş kalır")
    func deniedIsRecorded() async {
        let spotify = FakePlayer(id: .spotify, result: .failure(.automationDenied))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        coordinator.panelDidAppear()
        coordinator.stop()
        await coordinator.refresh()
        #expect(coordinator.authorization[.spotify] == .denied)
        #expect(coordinator.snapshot == nil)
    }

    @Test("Çalan oynatıcı duran oynatıcıya yeğlenir")
    func playingPlayerWins() async {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot(player: .spotify, isPlaying: false)))
        let music = FakePlayer(id: .appleMusic, result: .success(sampleSnapshot(player: .appleMusic, trackID: "M1", title: "Music", isPlaying: true)))
        let coordinator = MediaCoordinator(players: [spotify, music], defaults: isolatedDefaults())
        coordinator.panelDidAppear()
        coordinator.stop()
        await coordinator.refresh()
        #expect(coordinator.activePlayerID == .appleMusic)
        #expect(coordinator.snapshot?.title == "Music")
    }

    @Test("Zaman aşımında son görüntü korunur, hata görünür")
    func timeoutKeepsLastSnapshot() async {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot()))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        coordinator.panelDidAppear()
        coordinator.stop()
        await coordinator.refresh()
        spotify.result = .failure(.timeout)
        await coordinator.refresh()
        #expect(coordinator.snapshot?.title == "Weightless")
        #expect(coordinator.lastError == .timeout)
        spotify.result = .success(sampleSnapshot())
        await coordinator.refresh()
        #expect(coordinator.lastError == nil)
    }

    @Test("Oynatıcı kapanınca görüntü sıfırlanır")
    func clearsWhenPlayerQuits() async {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot()))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        coordinator.panelDidAppear()
        coordinator.stop()
        await coordinator.refresh()
        #expect(coordinator.snapshot != nil)
        spotify.isRunning = false
        await coordinator.refresh()
        #expect(coordinator.snapshot == nil)
        #expect(coordinator.activePlayerID == nil)
        #expect(coordinator.runningPlayers.isEmpty)
    }

    @Test("Oynat/duraklat iyimser güncellenir ve komut gider")
    func playPauseOptimistic() async throws {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot(isPlaying: true)))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        coordinator.panelDidAppear()
        coordinator.stop()
        await coordinator.refresh()
        coordinator.playPause()
        #expect(coordinator.snapshot?.isPlaying == false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(spotify.commands.contains("playPause"))
    }

    @Test("Kapak, parça değişmeden geldiğinde görüntüye işlenir")
    func artworkAttached() async throws {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot()))
        spotify.artworkData = Data([9, 9, 9])
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        coordinator.panelDidAppear()
        coordinator.stop()
        await coordinator.refresh()
        try await Task.sleep(for: .milliseconds(100))
        #expect(coordinator.snapshot?.artwork == Data([9, 9, 9]))
        // Sonraki yoklama kapaksız gelse de kapak taşınır.
        await coordinator.refresh()
        #expect(coordinator.snapshot?.artwork == Data([9, 9, 9]))
    }
}

// MARK: - Modül

@Suite("Now Playing modülü")
struct NowPlayingModuleTests {
    private static func project(_ name: String) -> Project {
        Project(root: URL(fileURLWithPath: "/Users/h/code/\(name)"), name: name)
    }

    @Test("Sözleşme: kimlik, başlık, zone, boyut")
    func contract() {
        let module = NowPlayingModule(
            coordinator: MediaCoordinator(players: [], defaults: isolatedDefaults()),
            presets: FocusPresetStore(defaults: isolatedDefaults())
        )
        #expect(NowPlayingModule.id == .nowPlaying)
        #expect(module.title == "Çalan")
        #expect(module.symbolName == "music.note")
        #expect(module.preferredZones == [Zone(.bottom, .start)])
        // Panel içeriği sarar; üst sınır kapak + ilerleme + kontroller + ses çubuğuna yeter.
        #expect(module.hugsContent)
        #expect(module.intrinsicSize.width == PanelSize.compact.width)
        #expect(module.intrinsicSize.height > PanelSize.compact.height)
    }

    @Test("Çalan parça projeye yazılır; projeye dönünce farklı parça çalıyorsa satır çıkar")
    func presetLifecycle() async {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot(trackID: "A", title: "Track A")))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        let presets = FocusPresetStore(defaults: isolatedDefaults())
        let module = NowPlayingModule(coordinator: coordinator, presets: presets)
        let baseSize = module.intrinsicSize

        module.contextDidChange(WorkContext(project: Self.project("alpha")))
        module.panelWillAppear(on: .bottom)
        coordinator.stop()
        await coordinator.refresh()

        // Aynı parça çalıyor: satır yok, ama hafızaya yazıldı.
        #expect(module.projectPreset == nil)
        #expect(presets.preset(for: Self.project("alpha").id)?.trackID == "A")

        // Başka projede başka parça.
        module.contextDidChange(WorkContext(project: Self.project("beta")))
        spotify.result = .success(sampleSnapshot(trackID: "B", title: "Track B"))
        await coordinator.refresh()
        #expect(module.projectPreset == nil)
        #expect(presets.preset(for: Self.project("beta").id)?.trackID == "B")

        // alpha'ya dönüş: B çalıyor, alpha'da A çalıyordu → satır çıkar, boyut uzar.
        module.contextDidChange(WorkContext(project: Self.project("alpha")))
        #expect(module.projectPreset?.trackID == "A")
        #expect(module.projectPreset?.title == "Track A")
        #expect(module.intrinsicSize.height > baseSize.height)
        #expect(spotify.commands.isEmpty, "Otomatik oynatma yok")

        // ▶: parça komutu ilgili oynatıcıya gider.
        module.playProjectPreset()
        try? await Task.sleep(for: .milliseconds(300))
        #expect(spotify.commands.contains("play:A"))
    }

    @Test("Duraklatılmış parça hafızaya yazılmaz")
    func pausedTrackNotRemembered() async {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot(isPlaying: false)))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        let presets = FocusPresetStore(defaults: isolatedDefaults())
        let module = NowPlayingModule(coordinator: coordinator, presets: presets)
        module.contextDidChange(WorkContext(project: Self.project("alpha")))
        module.panelWillAppear(on: .bottom)
        coordinator.stop()
        await coordinator.refresh()
        #expect(presets.count == 0)
    }

    @Test("Proje yokken hiçbir şey yazılmaz")
    func noProjectNoPreset() async {
        let spotify = FakePlayer(id: .spotify, result: .success(sampleSnapshot()))
        let coordinator = MediaCoordinator(players: [spotify], defaults: isolatedDefaults())
        let presets = FocusPresetStore(defaults: isolatedDefaults())
        let module = NowPlayingModule(coordinator: coordinator, presets: presets)
        module.contextDidChange(.unknown)
        module.panelWillAppear(on: .bottom)
        coordinator.stop()
        await coordinator.refresh()
        #expect(presets.count == 0)
        #expect(module.projectPreset == nil)
    }

    @Test("Panel kancaları yoklama sıklığını değiştirir")
    func panelHooksToggleVisibility() {
        let coordinator = MediaCoordinator(players: [], defaults: isolatedDefaults())
        let module = NowPlayingModule(coordinator: coordinator, presets: FocusPresetStore(defaults: isolatedDefaults()))
        module.panelWillAppear(on: .leading)
        #expect(coordinator.isPanelVisible)
        #expect(module.hostEdge == .leading)
        module.panelWillDisappear()
        #expect(!coordinator.isPanelVisible)
        coordinator.stop()
    }
}
