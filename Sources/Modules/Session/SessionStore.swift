import Foundation
import OSLog

/// Oturumların disk katmanı.
///
/// ```
/// ~/Library/Application Support/Edgelark/Sessions/
///   ├── active.json        → süren oturum; uygulama çökse bile kurtarılır
///   ├── 2026-09-21.json    → o gün başlayan bitmiş oturumlar ([WorkSession])
///   └── 2026-09-22.json
/// ```
///
/// Gün dosyası oturumun **başladığı** güne göre seçilir; gece yarısını geçen bir
/// oturum başladığı günde kalır. Tüm yazmalar atomiktir. Hatalar yutulmaz, yayılır.
public actor SessionStore {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = SessionStore()

    /// Varsayılan klasör: `~/Library/Application Support/Edgelark/Sessions/`.
    nonisolated public static var defaultDirectory: URL {
        FileStore.supportRoot.appending(path: "Sessions", directoryHint: .isDirectory)
    }

    /// Süren oturumun dosya adı.
    nonisolated public static let activeFileName = "active.json"

    /// Oturum dosyalarının bulunduğu klasör.
    nonisolated public let directory: URL

    nonisolated private let calendar: Calendar

    nonisolated private static let logger = Logger(
        subsystem: "com.hamzacakmak.edgelark",
        category: "store"
    )

    /// - Parameters:
    ///   - directory: Dosyaların yazılacağı klasör. Testler geçici klasör verir.
    ///   - calendar: Gün sınırı için takvim.
    public init(directory: URL = SessionStore.defaultDirectory, calendar: Calendar = .autoupdatingCurrent) {
        self.directory = directory.standardizedFileURL
        self.calendar = calendar
    }

    // MARK: Yollar

    /// `active.json`'ın tam yolu.
    nonisolated public var activeURL: URL {
        directory.appending(path: Self.activeFileName, directoryHint: .notDirectory)
    }

    /// Verilen günün dosya adı: `YYYY-MM-DD.json`.
    nonisolated public func fileName(for day: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        return String(
            format: "%04d-%02d-%02d.json",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    /// Verilen günün dosyasının tam yolu.
    nonisolated public func dayURL(for day: Date) -> URL {
        directory.appending(path: fileName(for: day), directoryHint: .notDirectory)
    }

    // MARK: Aktif oturum

    /// Süren oturumu `active.json`'a yazar.
    public func saveActive(_ session: WorkSession) throws {
        try write(session, to: activeURL)
    }

    /// `active.json` varsa okur; yoksa `nil` — bu bir hata değildir.
    public func loadActive() throws -> WorkSession? {
        try read(WorkSession.self, from: activeURL)
    }

    /// `active.json`'ı siler. Dosya yoksa hiçbir şey yapmaz.
    public func clearActive() throws {
        guard FileManager.default.fileExists(atPath: activeURL.path) else { return }
        do {
            try FileManager.default.removeItem(at: activeURL)
        } catch {
            throw FileStoreError.writeFailed(activeURL, underlying: error.localizedDescription)
        }
    }

    // MARK: Gün dosyaları

    /// Bitmiş oturumu başladığı günün dosyasına ekler. Aynı kimlikli bir kayıt
    /// varsa yerine yazılır — kurtarma sonrası çift kayıt oluşmaz.
    public func archive(_ session: WorkSession) throws {
        let url = dayURL(for: session.startedAt)
        var sessions = try read([WorkSession].self, from: url) ?? []
        sessions.removeAll { $0.id == session.id }
        sessions.append(session)
        sessions.sort { $0.startedAt < $1.startedAt }
        try write(sessions, to: url)
    }

    /// Verilen gün başlayan oturumlar, başlangıca göre sıralı. Dosya yoksa boş dizi.
    public func sessions(on day: Date) throws -> [WorkSession] {
        (try read([WorkSession].self, from: dayURL(for: day)) ?? [])
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// Kayıtlı gün dosyalarının günleri, en yeniden eskiye.
    public func recordedDays() throws -> [Date] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let contents: [URL]
        do {
            contents = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            )
        } catch {
            throw FileStoreError.readFailed(directory, underlying: error.localizedDescription)
        }
        return contents
            .compactMap { Self.day(fromFileName: $0.lastPathComponent, calendar: calendar) }
            .sorted(by: >)
    }

    /// `YYYY-MM-DD.json` adını güne çevirir; `active.json` ve yabancı adlar `nil`.
    nonisolated static func day(fromFileName name: String, calendar: Calendar) -> Date? {
        guard name.hasSuffix(".json") else { return nil }
        let stem = String(name.dropLast(".json".count))
        let parts = stem.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        return calendar.date(from: components)
    }

    // MARK: JSON

    nonisolated private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    nonisolated private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private func write<T: Encodable>(_ value: T, to url: URL) throws {
        try FileStore.ensureDirectory(directory)
        do {
            let data = try Self.encoder.encode(value)
            try data.write(to: url, options: .atomic)
        } catch {
            throw FileStoreError.writeFailed(url, underlying: error.localizedDescription)
        }
    }

    private func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw FileStoreError.readFailed(url, underlying: error.localizedDescription)
        }
        do {
            return try Self.decoder.decode(type, from: data)
        } catch {
            Self.logger.error(
                "Couldn't decode session file: \(url.lastPathComponent, privacy: .public) — \(error.localizedDescription, privacy: .public)"
            )
            throw FileStoreError.readFailed(url, underlying: error.localizedDescription)
        }
    }
}
