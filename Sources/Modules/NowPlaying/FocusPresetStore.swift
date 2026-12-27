import Foundation

// MARK: - Preset

/// Bir projede en son çalan parça — "focus preset".
///
/// Kullanıcı projeye döndüğünde panelde "Bu projede: <parça>" satırı ve ▶ çıkar.
/// **Otomatik çalma yok**: Edgelark kullanıcının sesini izinsiz açmaz.
nonisolated public struct FocusPreset: Codable, Sendable, Equatable {
    public var playerID: MediaPlayerID
    public var trackID: String
    public var title: String
    public var artist: String
    /// Son hatırlanma anı.
    public var savedAt: Date

    public init(playerID: MediaPlayerID, trackID: String, title: String, artist: String, savedAt: Date = .now) {
        self.playerID = playerID
        self.trackID = trackID
        self.title = title
        self.artist = artist
        self.savedAt = savedAt
    }

    /// Bir görüntüden preset üretir.
    public init(_ snapshot: NowPlayingSnapshot, savedAt: Date = .now) {
        self.init(
            playerID: snapshot.playerID,
            trackID: snapshot.trackID,
            title: snapshot.title,
            artist: snapshot.artist,
            savedAt: savedAt
        )
    }

    /// Panelde gösterilen tek satır: "Parça — Sanatçı"; sanatçı yoksa yalnız parça.
    public var displayLine: String {
        artist.isEmpty ? title : "\(title) — \(artist)"
    }
}

public extension EdgelarkDefaultsKeys {
    /// Proje kimliği → JSON kodlanmış ``FocusPreset``.
    static let nowPlayingPresets = EdgelarkDefaultsKey<[String: String]>("nowPlaying.lastTrackByProject", default: [:])
}

// MARK: - Hafıza

/// Proje başına "en son ne çalıyordu" hafızası.
///
/// `UserDefaults`'ta `[projectID: JSON]` olarak durur; ``EdgelarkDefaults`` kalıbına
/// uyar (tip güvenli anahtar, nesnede kopya yok). Aynı parça tekrar hatırlanırsa
/// yazılmaz — 1 sn'lik yoklamalar diski meşgul etmez.
public final class FocusPresetStore {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// - Parameter defaults: Testler kendi suite'ini verir.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    /// Projede en son çalan parça; yoksa `nil`.
    public func preset(for projectID: String) -> FocusPreset? {
        guard let raw = table[projectID], let data = raw.data(using: .utf8) else { return nil }
        return try? decoder.decode(FocusPreset.self, from: data)
    }

    /// Parçayı proje için hatırlar. Aynı parça zaten kayıtlıysa dokunulmaz.
    /// - Returns: Kayıt değiştiyse `true`.
    @discardableResult
    public func remember(_ preset: FocusPreset, for projectID: String) -> Bool {
        if let existing = self.preset(for: projectID),
           existing.playerID == preset.playerID,
           existing.trackID == preset.trackID {
            return false
        }
        guard let data = try? encoder.encode(preset), let json = String(data: data, encoding: .utf8) else {
            return false
        }
        var next = table
        next[projectID] = json
        table = next
        return true
    }

    /// Projenin kaydını siler.
    public func forget(projectID: String) {
        var next = table
        next.removeValue(forKey: projectID)
        table = next
    }

    /// Kayıtlı proje sayısı.
    public var count: Int { table.count }

    private var table: [String: String] {
        get {
            [String: String].edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.nowPlayingPresets.name)
                ?? EdgelarkDefaultsKeys.nowPlayingPresets.defaultValue
        }
        set {
            newValue.edgelarkWrite(to: defaults, key: EdgelarkDefaultsKeys.nowPlayingPresets.name)
        }
    }
}
