import Foundation

// MARK: - Script üreticisi

/// Spotify ve Müzik için AppleScript kaynak metinleri.
///
/// İki uygulamanın sözlüğü büyük ölçüde örtüşür (`playpause`, `next track`,
/// `sound volume`, `player position`), yalnız parça kimliği ve süre birimi
/// ayrılır. Bu yüzden şablon tektir, farklar parametredir.
///
/// Tasarım kuralları:
/// - `tell application id "…"` — ad yerine bundle kimliği; yerelleştirilmiş uygulama
///   adlarından etkilenmez.
/// - `with timeout of 2 seconds` — AppleEvent yanıt beklemesi de sınırlanır.
/// - Tüm alanlar **tek çalıştırmada** toplanıp `U+001F` ile birleştirilir; sayı
///   çevrimleri `tell` bloğunun **dışında** yapılır ki Standard Additions komutları
///   hedef uygulamaya gönderilmesin.
/// - `player state` ilk ifadedir ve `try` içinde değildir: Automation reddi (-1743)
///   burada yüzeye çıkar, parça alanlarındaki `try`'lara yutulmaz.
nonisolated public enum MediaScripts {
    /// Bir oynatıcının sözlük farkları.
    public struct Dialect: Sendable, Equatable {
        /// `tell application id "…"` hedefi.
        public var bundleID: String
        /// Parça kimliğini veren ifade (`t` geçerli parça).
        public var trackIDExpression: String
        /// `duration of t` değerini milisaniyeye çeviren çarpan.
        public var durationToMilliseconds: Int
        /// Kapak adresi veren ifade; yoksa boş metin ifadesi.
        public var artworkURLExpression: String
        /// Parça kimliğiyle çalma komutu üreten kalıp; `%@` kaçışlanmış kimlik.
        public var playTrackTemplate: String

        public init(
            bundleID: String,
            trackIDExpression: String,
            durationToMilliseconds: Int,
            artworkURLExpression: String,
            playTrackTemplate: String
        ) {
            self.bundleID = bundleID
            self.trackIDExpression = trackIDExpression
            self.durationToMilliseconds = durationToMilliseconds
            self.artworkURLExpression = artworkURLExpression
            self.playTrackTemplate = playTrackTemplate
        }

        /// Spotify: `id` = `spotify:track:…`, süre milisaniye, `artwork url` var.
        public static let spotify = Dialect(
            bundleID: MediaPlayerID.spotify.bundleID,
            trackIDExpression: "id of t",
            durationToMilliseconds: 1,
            artworkURLExpression: "artwork url of t",
            playTrackTemplate: "play track \"%@\""
        )

        /// Müzik: `persistent ID`, süre saniye, kapak ayrı AppleEvent'le (`raw data`).
        public static let appleMusic = Dialect(
            bundleID: MediaPlayerID.appleMusic.bundleID,
            trackIDExpression: "persistent ID of t",
            durationToMilliseconds: 1000,
            artworkURLExpression: "\"\"",
            playTrackTemplate: "play (first track of library playlist 1 whose persistent ID is \"%@\")"
        )
    }

    /// Durum + parça bilgisini tek çalıştırmada toplayan script.
    public static func snapshot(_ dialect: Dialect) -> String {
        """
        on txt(v)
            if v is missing value then return ""
            return v as text
        end txt
        on num(v)
            if v is missing value then return 0
            return v
        end num
        set sep to character id 31
        set pstate to "stopped"
        set vol to 0
        set pos to 0
        set hasTrack to false
        set tid to ""
        set ttl to ""
        set art to ""
        set alb to ""
        set dur to 0
        set aurl to ""
        tell application id "\(dialect.bundleID)"
            with timeout of 2 seconds
                if player state is playing then
                    set pstate to "playing"
                else if player state is paused then
                    set pstate to "paused"
                end if
                try
                    set vol to sound volume
                end try
                try
                    set pos to player position
                end try
                try
                    set t to current track
                    set ttl to name of t
                    set hasTrack to true
                    try
                        set tid to \(dialect.trackIDExpression)
                    end try
                    try
                        set art to artist of t
                    end try
                    try
                        set alb to album of t
                    end try
                    try
                        set dur to duration of t
                    end try
                    try
                        set aurl to \(dialect.artworkURLExpression)
                    end try
                end try
            end timeout
        end tell
        set head to pstate & sep & my txt(my num(vol)) & sep & my txt((my num(pos)) * 1000)
        if not hasTrack then return head
        return head & sep & my txt(tid) & sep & my txt(ttl) & sep & my txt(art) & sep & my txt(alb) & sep & my txt((my num(dur)) * \(dialect.durationToMilliseconds)) & sep & my txt(aurl)
        """
    }

    /// Tek komutluk scriptler: `playpause`, `next track`, `previous track` vb.
    public static func command(_ dialect: Dialect, _ statement: String) -> String {
        """
        tell application id "\(dialect.bundleID)"
            with timeout of 2 seconds
                \(statement)
            end timeout
        end tell
        """
    }

    public static func playPause(_ dialect: Dialect) -> String { command(dialect, "playpause") }
    public static func nextTrack(_ dialect: Dialect) -> String { command(dialect, "next track") }
    public static func previousTrack(_ dialect: Dialect) -> String { command(dialect, "previous track") }

    /// Ses seviyesi 0…100'e kırpılır.
    public static func setVolume(_ dialect: Dialect, _ volume: Int) -> String {
        command(dialect, "set sound volume to \(min(max(volume, 0), 100))")
    }

    /// Konum saniye cinsindendir; ondalık nokta ile yazılır (AppleScript kaynak
    /// metni yerelden bağımsızdır).
    public static func seek(_ dialect: Dialect, to position: TimeInterval) -> String {
        let clamped = max(0, position.isFinite ? position : 0)
        let literal = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clamped)
        return command(dialect, "set player position to \(literal)")
    }

    /// Parça kimliğiyle çalma. Kimlik AppleScript dizgesi için kaçışlanır.
    public static func play(_ dialect: Dialect, trackID: String) -> String {
        let statement = dialect.playTrackTemplate.replacingOccurrences(of: "%@", with: escaped(trackID))
        return command(dialect, statement)
    }

    /// Müzik kapağı: `raw data` (özgün JPEG/PNG baytları); yoksa `data`.
    public static func appleMusicArtwork() -> String {
        """
        tell application id "\(MediaPlayerID.appleMusic.bundleID)"
            with timeout of 2 seconds
                try
                    return raw data of artwork 1 of current track
                on error
                    return data of artwork 1 of current track
                end try
            end timeout
        end tell
        """
    }

    /// AppleScript dizge sabiti için kaçış: ters bölü ve çift tırnak.
    public static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}

// MARK: - Ortak gövde

/// İki oynatıcının ortak gövdesi: çalışma kontrolü, runner, hata çevirisi.
///
/// Her gönderimden önce süreç listesine bakılır; uygulama çalışmıyorsa
/// **hiçbir AppleEvent gönderilmez** — `tell application` çalışmayan uygulamayı
/// başlatır, Edgelark bunu asla yapmaz. Bakış iki kez yapılır: burada ve runner'ın
/// kuyruğunda, script tam çalışacakken (kuyrukta beklerken kullanıcı uygulamayı
/// kapatmış olabilir).
@MainActor
final class ScriptedPlayerCore {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    let id: MediaPlayerID
    let dialect: MediaScripts.Dialect
    private let runner: AppleScriptRunner

    init(id: MediaPlayerID, dialect: MediaScripts.Dialect, runner: AppleScriptRunner) {
        self.id = id
        self.dialect = dialect
        self.runner = runner
    }

    var isRunning: Bool { id.isRunning }

    /// Scripti çalıştırır, hatayı `MediaPlayerError`'a çevirir.
    /// - Parameter coalescing: Yoklama ve kapak çekimi için `true`: aynı script hâlâ
    ///   yoldaysa yenisi gönderilmez, kullanıcı komutlarının arkasında bekler.
    func run(_ source: String, coalescing: Bool = false) async throws -> AppleScriptValue {
        guard isRunning else { throw MediaPlayerError.notRunning }
        switch await runner.run(source, targetBundleID: dialect.bundleID, coalescing: coalescing) {
        case let .success(value):
            return value
        case let .failure(failure):
            let error = MediaPlayerError(failure)
            switch error {
            case .timeout:
                EdgelarkLog.media.notice("\(self.id.displayName, privacy: .public) didn't respond (2 s)")
            case .automationDenied:
                EdgelarkLog.media.notice("\(self.id.displayName, privacy: .public): Automation access denied")
            case .notRunning:
                break
            case let .scriptFailed(code, message):
                EdgelarkLog.media.error(
                    "\(self.id.displayName, privacy: .public) script error \(code, privacy: .public): \(message, privacy: .public)"
                )
            }
            throw error
        }
    }

    func snapshot() async throws -> NowPlayingSnapshot? {
        let value = try await run(MediaScripts.snapshot(dialect), coalescing: true)
        return NowPlayingScriptParser.parse(value.text ?? "", player: id)
    }
}
