import Foundation

/// Oynatıcı scriptlerinin tek satırlık çıktısını ``NowPlayingSnapshot``'a çevirir.
///
/// Script, alanları **birim ayırıcı** (`U+001F`) ile birleştirip tek bir metin
/// döndürür; böylece bir çalıştırmada her şey gelir ve ayrıştırma AppleEvent'ten
/// bağımsız olarak test edilebilir. Alan sırası iki oynatıcı için de aynıdır:
///
/// ```
/// state ␟ volume ␟ positionMs [␟ trackID ␟ title ␟ artist ␟ album ␟ durationMs ␟ artworkURL]
/// ```
///
/// İlk üç alan her zaman vardır. Parça yüklü değilse script köşeli kısmı hiç
/// eklemez ve ayrıştırıcı `nil` döner. Sayılar script tarafında tam sayı
/// milisaniyeye yuvarlanır; yine de AppleScript'in yerel ondalık ayırıcı
/// (`12,5`) ve üstel (`1.2E+5`) biçimleri hoşgörülür.
nonisolated public enum NowPlayingScriptParser {
    /// Alan ayırıcı: ASCII unit separator. Parça adlarında geçmez.
    public static let separator: Character = "\u{1F}"

    /// Alan sırası. Script ve ayrıştırıcı bu sırayı paylaşır.
    public enum Field: Int, CaseIterable, Sendable {
        case state = 0, volume, positionMs, trackID, title, artist, album, durationMs, artworkURL
    }

    /// Yalnız oynatıcı durumu geldiğinde (parça yok) alan sayısı.
    public static let headerFieldCount = 3
    /// Parça bilgisi dahil tam alan sayısı.
    public static let fullFieldCount = Field.allCases.count

    /// Script çıktısını ayrıştırır.
    ///
    /// - Parameters:
    ///   - text: Scriptin döndürdüğü metin.
    ///   - player: Çıktının geldiği oynatıcı.
    ///   - capturedAt: Görüntü zamanı; testlerde sabitlenir.
    /// - Returns: Parça yüklüyse görüntü; parça yoksa ya da çıktı bozuksa `nil`.
    public static func parse(
        _ text: String,
        player: MediaPlayerID,
        capturedAt: Date = .now
    ) -> NowPlayingSnapshot? {
        let fields = text
            .split(separator: separator, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .newlines) }

        guard fields.count >= fullFieldCount else { return nil }

        let state = fields[Field.state.rawValue].lowercased()
        let title = fields[Field.title.rawValue]
        let artist = fields[Field.artist.rawValue]
        let album = fields[Field.album.rawValue]
        let rawTrackID = fields[Field.trackID.rawValue]

        // Boş bir parça (ad ve kimlik yok) "parça yok" demektir.
        guard !(title.isEmpty && rawTrackID.isEmpty) else { return nil }

        let trackID = rawTrackID.isEmpty
            ? fallbackTrackID(player: player, title: title, artist: artist, album: album)
            : rawTrackID

        let volume = Int((number(fields[Field.volume.rawValue]) ?? 0).rounded())
        let positionMs = number(fields[Field.positionMs.rawValue]) ?? 0
        let durationMs = number(fields[Field.durationMs.rawValue]) ?? 0

        let artworkURL: URL? = {
            let raw = fields[Field.artworkURL.rawValue]
            guard !raw.isEmpty, let url = URL(string: raw), url.scheme?.hasPrefix("http") == true else {
                return nil
            }
            return url
        }()

        return NowPlayingSnapshot(
            playerID: player,
            trackID: trackID,
            title: title,
            artist: artist,
            album: album,
            artworkURL: artworkURL,
            duration: max(durationMs / 1000, 0),
            position: max(positionMs / 1000, 0),
            isPlaying: state == "playing",
            volume: min(max(volume, 0), 100),
            capturedAt: capturedAt
        )
    }

    /// AppleScript'in verdiği sayı metnini çözer: yerel ondalık ayırıcı (`,`),
    /// üstel gösterim (`1.0E+4`) ve çevresindeki boşluk hoşgörülür.
    public static func number(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }

    /// Oynatıcı kimlik vermediğinde (ör. Müzik'te kütüphane dışı akış) parçayı
    /// ad + sanatçı + albümden türetilen kararlı bir kimlikle temsil eder.
    public static func fallbackTrackID(player: MediaPlayerID, title: String, artist: String, album: String) -> String {
        "\(player.rawValue):derived:\(title)|\(artist)|\(album)"
    }
}

// MARK: - Biçimlendirme

/// Panelde ve VoiceOver'da kullanılan süre biçimleri.
nonisolated public enum NowPlayingFormatting {
    /// `m:ss` ya da saatliyse `h:mm:ss`. Negatif ve sonsuz değerler `0:00`.
    public static func time(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// İlerleme kaydırıcısının `accessibilityValue` metni.
    public static func progressAccessibilityValue(position: TimeInterval, duration: TimeInterval) -> String {
        "\(time(position)) / \(time(duration))"
    }
}
