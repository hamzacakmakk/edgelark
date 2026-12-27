import CryptoKit
import Foundation

/// Kapak görseli önbelleği: bellekte küçük bir LRU + diskte `Caches` klasörü.
///
/// Spotify kapağı HTTP'den iner, Müzik kapağı AppleEvent'le gelir; ikisi de aynı
/// anahtar-değer önbelleğine yazılır. Diskteki kopya `~/Library/Caches/` altında
/// durur, sistem yer açmak için silebilir — silinirse yeniden çekilir.
///
/// Artwork'ten renk çıkarılmaz (`PLAN.md` bölüm 5, madde 5): görsel olduğu gibi
/// gösterilir, panel semantik renklerde kalır.
public actor ArtworkCache {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = ArtworkCache()

    /// Varsayılan disk klasörü: `~/Library/Caches/com.hamzacakmak.edgelark/Artwork`.
    nonisolated public static var defaultDirectory: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        return caches
            .appendingPathComponent("com.hamzacakmak.edgelark", isDirectory: true)
            .appendingPathComponent("Artwork", isDirectory: true)
    }

    /// Diske ve belleğe alınacak en büyük görsel (bayt). Daha büyüğü atılır.
    public static let maximumBytes = 5 * 1024 * 1024

    private var memory: [String: Data] = [:]
    private var recency: [String] = []
    /// Bellekteki görsellerin toplam baytı.
    private var memoryBytes = 0
    private var directoryPrepared = false

    private let memoryLimit: Int
    private let memoryByteLimit: Int
    private let directory: URL?
    private let session: URLSession

    /// - Parameters:
    ///   - directory: Disk klasörü; `nil` ise yalnız bellek.
    ///   - memoryLimit: Bellekte tutulacak görsel sayısı.
    ///   - memoryByteLimit: Bellekteki görsellerin toplam bayt sınırı. Sayı sınırı
    ///     tek başına yetmiyor: Müzik kapağı tam çözünürlükte gelir (görsel başına
    ///     5 MB'a kadar), 24 tanesi 120 MB eder. En yeni görsel her zaman kalır.
    ///   - session: İndirme oturumu; testler sahte bir oturum verebilir.
    public init(
        directory: URL? = ArtworkCache.defaultDirectory,
        memoryLimit: Int = 24,
        memoryByteLimit: Int = 12 * 1024 * 1024,
        session: URLSession? = nil
    ) {
        self.directory = directory
        self.memoryLimit = max(1, memoryLimit)
        self.memoryByteLimit = max(1, memoryByteLimit)
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 5
            configuration.timeoutIntervalForResource = 8
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    // MARK: Okuma / yazma

    /// Önbellekteki görsel: önce bellek, sonra disk. Yoksa `nil`.
    public func cached(forKey key: String) -> Data? {
        if let data = memory[key] {
            touch(key)
            return data
        }
        guard let url = fileURL(forKey: key), let data = try? Data(contentsOf: url) else { return nil }
        remember(data, forKey: key)
        return data
    }

    /// Görseli belleğe ve diske yazar. Çok büyükse ya da boşsa yazılmaz.
    public func store(_ data: Data, forKey key: String) {
        guard !data.isEmpty, data.count <= Self.maximumBytes else { return }
        remember(data, forKey: key)
        guard let url = fileURL(forKey: key) else { return }
        prepareDirectoryIfNeeded()
        try? data.write(to: url, options: .atomic)
    }

    /// Adresteki görseli getirir: önbellekteyse hemen, değilse indirip yazar.
    /// İndirme başarısızsa `nil` — hata gösterilmez, kapak yerine sembol çıkar.
    public func fetch(_ url: URL) async -> Data? {
        let key = url.absoluteString
        if let data = cached(forKey: key) { return data }
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
                EdgelarkLog.media.notice("Couldn't download artwork: HTTP \(http.statusCode, privacy: .public)")
                return nil
            }
            guard !data.isEmpty, data.count <= Self.maximumBytes else { return nil }
            store(data, forKey: key)
            return data
        } catch {
            EdgelarkLog.media.notice("Couldn't download artwork: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Bellek önbelleğini boşaltır. Disk dokunulmaz.
    public func purgeMemory() {
        memory.removeAll()
        recency.removeAll()
        memoryBytes = 0
    }

    // MARK: Yardımcılar

    /// Anahtarın diskteki dosya adı: SHA-256 hex. Anahtarda URL ya da `:` olabilir,
    /// dosya adına doğrudan yazılamaz.
    nonisolated public static func fileName(forKey key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func fileURL(forKey key: String) -> URL? {
        directory?.appendingPathComponent(Self.fileName(forKey: key), isDirectory: false)
    }

    private func prepareDirectoryIfNeeded() {
        guard !directoryPrepared, let directory else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        directoryPrepared = true
    }

    private func remember(_ data: Data, forKey key: String) {
        memoryBytes += data.count - (memory.updateValue(data, forKey: key)?.count ?? 0)
        touch(key)
        while recency.count > 1, recency.count > memoryLimit || memoryBytes > memoryByteLimit,
              let oldest = recency.first {
            recency.removeFirst()
            memoryBytes -= memory.removeValue(forKey: oldest)?.count ?? 0
        }
    }

    private func touch(_ key: String) {
        recency.removeAll { $0 == key }
        recency.append(key)
    }
}
