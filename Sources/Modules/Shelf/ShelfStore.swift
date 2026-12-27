import Foundation
import OSLog

// MARK: - Hatalar

/// Raf deposunun hataları. Yutulmaz; modül kullanıcıya gösterir.
nonisolated public enum ShelfStoreError: LocalizedError, Equatable {
    /// Dizin dosyası okunamadı ya da çözümlenemedi.
    case indexUnreadable(String)
    /// Dizin veya blob yazılamadı.
    case writeFailed(String)
    /// Dosya bookmark'ı üretilemedi (dosya yok, erişim yok).
    case bookmarkFailed(URL, underlying: String)

    public var errorDescription: String? {
        switch self {
        case let .indexUnreadable(reason): String(localized: "Couldn't read the shelf index — \(reason)")
        case let .writeFailed(reason): String(localized: "Couldn't save the shelf — \(reason)")
        case let .bookmarkFailed(url, underlying): String(localized: "Couldn't add the file to the shelf: \(url.lastPathComponent) — \(underlying)")
        }
    }

    /// Panelde gösterilen kısa hâli.
    public var shortDescription: String {
        switch self {
        case .indexUnreadable: String(localized: "Couldn't read the shelf")
        case .writeFailed: String(localized: "Couldn't save")
        case .bookmarkFailed: String(localized: "Couldn't add the file")
        }
    }
}

// MARK: - Depo

/// Rafın disk katmanı.
///
/// ```
/// ~/Library/Application Support/Edgelark/Shelf/
///   ├── index.json        → öğe listesi (görsel verisi hariç)
///   └── blobs/<id>        → görsel baytları, öğe kimliğiyle adlandırılmış
/// ```
///
/// Görseller dizine gömülmez: `index.json` küçük ve okunabilir kalır, tek bir
/// görsel silindiğinde yalnız kendi blob'u gider. Dosya ve bağlantılar için blob yok;
/// dosyanın kendisine dokunulmaz, yalnız bookmark saklanır.
///
/// Tüm yazmalar atomiktir (geçici dosya + yer değiştirme). Öğe sayısı
/// `maximumItemCount`'u aşarsa en eskiler düşer. Tüm iş actor üzerinde,
/// MainActor dışında yürür.
public actor ShelfStore {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = ShelfStore()

    /// Varsayılan kök: `~/Library/Application Support/Edgelark/Shelf/`.
    nonisolated public static var defaultDirectory: URL {
        FileStore.supportRoot.appending(path: "Shelf", directoryHint: .isDirectory)
    }

    /// Varsayılan öğe üst sınırı.
    nonisolated public static let defaultMaximumItemCount = 200

    /// Diskteki dizin biçiminin sürümü; ileride geçiş gerekirse okunur.
    nonisolated static let indexVersion = 1

    /// Rafın kök klasörü.
    public let directory: URL

    /// Raf bu sayıyı aşınca en eski öğeler düşer. `EdgelarkSettings` üzerinden ayarlanır.
    public private(set) var maximumItemCount: Int

    private var cache: [ShelfItem]?

    /// `EdgelarkLog` MainActor izolasyonunda; actor kendi logger'ını tutar.
    nonisolated private static let logger = Logger(subsystem: "com.hamzacakmak.edgelark", category: "store")

    /// - Parameters:
    ///   - directory: Rafın kök klasörü. Testler geçici klasör verir.
    ///   - maximumItemCount: Öğe üst sınırı; 1'in altına inmez.
    public init(directory: URL = ShelfStore.defaultDirectory, maximumItemCount: Int = ShelfStore.defaultMaximumItemCount) {
        self.directory = directory.standardizedFileURL
        self.maximumItemCount = max(1, maximumItemCount)
    }

    // MARK: Yollar

    private var indexURL: URL {
        directory.appending(path: "index.json", directoryHint: .notDirectory)
    }

    private var blobsDirectory: URL {
        directory.appending(path: "blobs", directoryHint: .isDirectory)
    }

    /// Bir öğenin blob dosyası (yalnız görseller için vardır).
    public func blobURL(for id: UUID) -> URL {
        blobsDirectory.appending(path: id.uuidString, directoryHint: .notDirectory)
    }

    // MARK: Okuma

    /// Tüm öğeler, en yeni başta. İlk çağrıda diskten okunur, sonra önbellekten.
    public func items() throws -> [ShelfItem] {
        if let cache { return cache }
        let loaded = try loadIndex()
        cache = loaded
        return loaded
    }

    /// Aramaya uyan öğeler, en yeni başta: ad, OCR metni, metin içeriği ve adres
    /// taranır (bkz. ``ShelfItem/matches(_:)``). Boş sorgu tüm öğeleri döndürür.
    public func items(matching query: String) throws -> [ShelfItem] {
        try items().filter { $0.matches(query) }
    }

    /// Önbelleği atar; bir sonraki okuma diskten gelir.
    public func invalidate() {
        cache = nil
    }

    // MARK: Ayar

    /// Üst sınırı değiştirir ve fazlalığı hemen düşürür.
    @discardableResult
    public func setMaximumItemCount(_ count: Int) throws -> [ShelfItem] {
        maximumItemCount = max(1, count)
        var current = try items()
        let removed = trimToLimit(&current)
        guard !removed.isEmpty else { return current }
        try persist(current)
        deleteBlobs(for: removed)
        return current
    }

    // MARK: Ekleme

    /// Taslağı öğeye çevirir (kimlik, tarih, bookmark, blob) ve rafın başına ekler.
    /// Üst sınır aşılırsa en eski öğeler düşer. Görseller PNG'ye normalize edilir
    /// (TIFF gibi sıkıştırmasız biçimler diskte şişmesin).
    /// - Parameters:
    ///   - draft: Tür tespiti yapılmış ham içerik.
    ///   - projectID: Etiketlenecek proje; `nil` ise Genel.
    ///   - addedAt: Ekleme anı; testler sabit tarih verir.
    ///   - linkTitle: Bağlantı taslağı için sayfa başlığı (sürüklemeden gelirse).
    ///   - isScreenshot: Öğe macOS ekran görüntüsü olarak yakalandı.
    /// - Returns: Eklenen öğe.
    @discardableResult
    public func add(
        _ draft: ShelfDraft,
        projectID: String?,
        addedAt: Date = .now,
        linkTitle: String? = nil,
        isScreenshot: Bool = false
    ) throws -> ShelfItem {
        let content: ShelfItem.Content
        switch draft {
        case let .file(url):
            content = .file(url.standardizedFileURL, bookmark: try Self.bookmark(for: url))
        case let .link(url):
            content = .link(url, title: linkTitle)
        case let .text(text):
            content = .text(text)
        case let .image(data):
            content = .image(ShelfImageCodec.normalized(data))
        }
        let item = ShelfItem(addedAt: addedAt, projectID: projectID, content: content, isScreenshot: isScreenshot)
        try add(item)
        return item
    }

    /// Öğeye OCR sonucunu yazar. Öğe bu arada silindiyse hiçbir şey yapmaz.
    /// - Returns: Güncel liste.
    @discardableResult
    public func setRecognizedText(_ text: String, forID id: UUID) throws -> [ShelfItem] {
        var current = try items()
        guard let index = current.firstIndex(where: { $0.id == id }),
              current[index].recognizedText != text
        else { return current }
        current[index].recognizedText = text
        try persist(current)
        return current
    }

    /// Hazır bir öğeyi rafın başına ekler. Aynı kimlikli öğe varsa yerine geçer.
    public func add(_ item: ShelfItem) throws {
        var current = try items()
        current.removeAll { $0.id == item.id }
        current.insert(item, at: 0)
        current.sort { $0.addedAt > $1.addedAt }
        let removed = trimToLimit(&current)

        if case let .image(data) = item.content {
            try writeBlob(data, for: item.id)
            // Bırakılan görsel yığında durmasın: rafta blob'un eşlenmiş hâli
            // tutulur (bkz. ``mappedBlob(at:)``).
            if let mapped = Self.mappedBlob(at: blobURL(for: item.id)),
               let index = current.firstIndex(where: { $0.id == item.id }) {
                current[index].content = .image(mapped)
            }
        }
        try persist(current)
        deleteBlobs(for: removed.filter { $0.id != item.id })
    }

    /// Bağlantı başlığını sonradan günceller (sayfa başlığı geç gelir).
    public func setTitle(_ title: String?, forLinkID id: UUID) throws {
        var current = try items()
        guard let index = current.firstIndex(where: { $0.id == id }),
              case let .link(url, _) = current[index].content
        else { return }
        current[index].content = .link(url, title: title)
        try persist(current)
    }

    // MARK: Silme

    /// Öğeyi ve varsa blob'unu siler. Olmayan kimlik hata değildir.
    /// - Returns: Silme sonrası liste.
    @discardableResult
    public func remove(id: UUID) throws -> [ShelfItem] {
        var current = try items()
        let removed = current.filter { $0.id == id }
        guard !removed.isEmpty else { return current }
        current.removeAll { $0.id == id }
        try persist(current)
        deleteBlobs(for: removed)
        return current
    }

    /// Bir projenin (ya da `nil` ile etiketsizlerin) tüm öğelerini siler.
    @discardableResult
    public func removeAll(projectID: String?) throws -> [ShelfItem] {
        var current = try items()
        let removed = current.filter { $0.projectID == projectID }
        guard !removed.isEmpty else { return current }
        current.removeAll { $0.projectID == projectID }
        try persist(current)
        deleteBlobs(for: removed)
        return current
    }

    // MARK: Bookmark

    /// Normal (sandbox dışı) bookmark. Dosya yoksa hata.
    nonisolated static func bookmark(for url: URL) throws -> Data {
        do {
            return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            throw ShelfStoreError.bookmarkFailed(url, underlying: error.localizedDescription)
        }
    }

    // MARK: Disk biçimi

    /// `index.json`'daki kayıt. Görsel verisi dizine girmez; yalnız blob adı durur.
    ///
    /// Sonradan eklenen alanlar (`recognizedText`, `isScreenshot`) isteğe bağlıdır:
    /// eski dizinler olduğu gibi çözülür, OCR'lanmamış görünür.
    private struct StoredItem: Codable {
        var id: UUID
        var addedAt: Date
        var projectID: String?
        var kind: ShelfItemKind
        var url: URL?
        var bookmark: Data?
        var title: String?
        var text: String?
        var blob: String?
        var recognizedText: String?
        var isScreenshot: Bool?

        init(_ item: ShelfItem) {
            id = item.id
            addedAt = item.addedAt
            projectID = item.projectID
            kind = item.kind
            recognizedText = item.recognizedText
            isScreenshot = item.isScreenshot ? true : nil
            switch item.content {
            case let .file(fileURL, bookmarkData):
                url = fileURL
                bookmark = bookmarkData
            case let .link(linkURL, linkTitle):
                url = linkURL
                title = linkTitle
            case let .text(body):
                text = body
            case .image:
                blob = item.id.uuidString
            }
        }

        /// Kaydı öğeye çevirir; görsel blob'u okunur. Blob kayıpsa `nil` — öğe düşer.
        func item(blobsDirectory: URL) -> ShelfItem? {
            let content: ShelfItem.Content
            switch kind {
            case .file:
                guard let url else { return nil }
                content = .file(url, bookmark: bookmark ?? Data())
            case .link:
                guard let url else { return nil }
                content = .link(url, title: title)
            case .text:
                guard let text else { return nil }
                content = .text(text)
            case .image:
                let name = blob ?? id.uuidString
                let blobURL = blobsDirectory.appending(path: name, directoryHint: .notDirectory)
                guard let data = ShelfStore.mappedBlob(at: blobURL) else { return nil }
                content = .image(data)
            }
            return ShelfItem(
                id: id,
                addedAt: addedAt,
                projectID: projectID,
                content: content,
                recognizedText: recognizedText,
                isScreenshot: isScreenshot ?? false
            )
        }
    }

    private struct StoredIndex: Codable {
        var version: Int
        var items: [StoredItem]
    }

    private func loadIndex() throws -> [ShelfItem] {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: indexURL)
        } catch {
            throw ShelfStoreError.indexUnreadable(error.localizedDescription)
        }
        let index: StoredIndex
        do {
            index = try Self.decoder.decode(StoredIndex.self, from: data)
        } catch {
            throw ShelfStoreError.indexUnreadable(error.localizedDescription)
        }
        let items = index.items.compactMap { $0.item(blobsDirectory: blobsDirectory) }
        if items.count != index.items.count {
            Self.logger.notice("Shelf: dropped \(index.items.count - items.count, privacy: .public) items with missing blobs")
        }
        return items.sorted { $0.addedAt > $1.addedAt }
    }

    /// Dizini atomik yazar ve önbelleği günceller.
    private func persist(_ items: [ShelfItem]) throws {
        do {
            try FileStore.ensureDirectory(directory)
            let index = StoredIndex(version: Self.indexVersion, items: items.map(StoredItem.init))
            let data = try Self.encoder.encode(index)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            throw ShelfStoreError.writeFailed(error.localizedDescription)
        }
        cache = items
    }

    private func writeBlob(_ data: Data, for id: UUID) throws {
        do {
            try FileStore.ensureDirectory(blobsDirectory)
            try data.write(to: blobURL(for: id), options: .atomic)
        } catch {
            throw ShelfStoreError.writeFailed(error.localizedDescription)
        }
    }

    /// Blob'u belleğe kopyalamadan, dosyaya eşlenmiş (mmap) olarak okur.
    ///
    /// Raftaki görsellerin boyut sınırı yok ve iki yüz öğeye kadar birikebiliyor;
    /// okunarak açılsaydı hepsi yığına kopyalanırdı. Eşlenmiş sayfalar temizdir:
    /// yalnız dokunulunca (küçük resim, OCR, sürükleme) diskten gelir, çekirdek
    /// gerektiğinde bırakır ve uygulamanın bellek ayak izine yazılmaz. Blob'lar hiç
    /// yerinde değiştirilmez (yazma atomik, silme bağlantıyı koparır), eşleme bu
    /// yüzden güvenlidir.
    nonisolated static func mappedBlob(at url: URL) -> Data? {
        try? Data(contentsOf: url, options: .alwaysMapped)
    }

    /// Blob silme hatası yayılmaz: dizin zaten güncellendi, artık dosya bir sonraki
    /// temizlikte de gidebilir.
    private func deleteBlobs(for items: [ShelfItem]) {
        for item in items where item.kind == .image {
            try? FileManager.default.removeItem(at: blobURL(for: item.id))
        }
    }

    /// Listeyi üst sınıra kırpar; düşen (en eski) öğeleri döndürür.
    private func trimToLimit(_ items: inout [ShelfItem]) -> [ShelfItem] {
        guard items.count > maximumItemCount else { return [] }
        let removed = Array(items[maximumItemCount...])
        items.removeSubrange(maximumItemCount...)
        return removed
    }

    nonisolated private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    nonisolated private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
