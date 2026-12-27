import Foundation
import OSLog

// MARK: - Hatalar

/// Pano geçmişi deposunun hataları. Modül kısa hâlini kullanıcıya gösterir.
nonisolated public enum ClipboardStoreError: LocalizedError, Equatable {
    /// Dizin dosyası okunamadı ya da çözümlenemedi.
    case indexUnreadable(String)
    /// Dizin veya blob yazılamadı.
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .indexUnreadable(reason): String(localized: "Couldn't read clipboard history — \(reason)")
        case let .writeFailed(reason): String(localized: "Couldn't save clipboard history — \(reason)")
        }
    }

    /// Panelde gösterilen kısa hâli.
    public var shortDescription: String {
        switch self {
        case .indexUnreadable: String(localized: "Couldn't read history")
        case .writeFailed: String(localized: "Couldn't save")
        }
    }
}

// MARK: - Depo

/// Pano geçmişinin disk katmanı.
///
/// ```
/// ~/Library/Application Support/Edgelark/Clipboard/
///   ├── index.json        → öğe listesi (görsel verisi hariç)
///   └── blobs/<id>        → görsel baytları, öğe kimliğiyle adlandırılmış
/// ```
///
/// Kurallar:
/// - Aynı içerik yeniden kopyalanırsa yeni öğe açılmaz; mevcut öğe üste taşınır
///   (tarihi, kaynağı ve proje etiketi güncellenir).
/// - Sabitlenmemiş öğe sayısı `maximumItemCount`'u aşarsa en eskiler düşer.
///   Sabitlenen öğeler sınırdan muaftır.
/// - Tüm yazmalar atomiktir; tüm iş actor üzerinde, MainActor dışında yürür.
/// - İçerik asla loglanmaz; loglarda yalnız sayılar görünür.
public actor ClipboardStore {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = ClipboardStore()

    /// Varsayılan kök: `~/Library/Application Support/Edgelark/Clipboard/`.
    nonisolated public static var defaultDirectory: URL {
        FileStore.supportRoot.appending(path: "Clipboard", directoryHint: .isDirectory)
    }

    /// Varsayılan öğe üst sınırı.
    nonisolated public static let defaultMaximumItemCount = 300

    /// Diskteki dizin biçiminin sürümü.
    nonisolated static let indexVersion = 1

    /// Geçmişin kök klasörü.
    public let directory: URL

    /// Sabitlenmemiş öğelerin üst sınırı.
    public private(set) var maximumItemCount: Int

    private var cache: [ClipboardItem]?

    nonisolated private static let logger = Logger(subsystem: "com.hamzacakmak.edgelark", category: "clipboard")

    /// - Parameters:
    ///   - directory: Kök klasör. Testler geçici klasör verir.
    ///   - maximumItemCount: Sabitlenmemiş öğe üst sınırı; 1'in altına inmez.
    public init(
        directory: URL = ClipboardStore.defaultDirectory,
        maximumItemCount: Int = ClipboardStore.defaultMaximumItemCount
    ) {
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

    /// Bir görsel öğenin blob dosyası.
    public func blobURL(for id: UUID) -> URL {
        blobsDirectory.appending(path: id.uuidString, directoryHint: .notDirectory)
    }

    // MARK: Okuma

    /// Tüm öğeler: sabitlenenler önce, her grup en yeni başta.
    public func items() throws -> [ClipboardItem] {
        if let cache { return cache }
        let loaded = Self.ordered(try loadIndex())
        cache = loaded
        return loaded
    }

    /// Önbelleği atar; bir sonraki okuma diskten gelir.
    public func invalidate() {
        cache = nil
    }

    // MARK: Ayar

    /// Üst sınırı değiştirir ve fazlalığı hemen düşürür.
    @discardableResult
    public func setMaximumItemCount(_ count: Int) throws -> [ClipboardItem] {
        maximumItemCount = max(1, count)
        var current = try items()
        let removed = trimToLimit(&current)
        guard !removed.isEmpty else { return current }
        try persist(current)
        deleteBlobs(for: removed)
        return current
    }

    // MARK: Kayıt

    /// Yakalanan kopyayı geçmişe işler. Aynı içerik zaten varsa o öğe üste taşınır
    /// (kimliği ve sabitlemesi korunur); yoksa yeni öğe açılır.
    /// - Parameters:
    ///   - capture: Panodan okunan ham içerik.
    ///   - projectID: Aktif proje; `nil` ise etiketsiz. Tekrar kopyada `nil` gelirse
    ///     eski etiket korunur.
    ///   - sourceBundleID: Kopyalama anında ön plandaki uygulama.
    ///   - copiedAt: Kopyalama anı; testler sabit tarih verir.
    /// - Returns: Kaydedilen (yeni ya da üste taşınan) öğe.
    @discardableResult
    public func record(
        _ capture: ClipboardCapture,
        projectID: String?,
        sourceBundleID: String?,
        copiedAt: Date = .now
    ) throws -> ClipboardItem {
        let content: ClipboardItem.Content
        switch capture {
        case let .text(text): content = .text(text)
        case let .link(url): content = .link(url)
        case let .image(data): content = .image(data)
        case let .file(url):
            let bookmark = (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)) ?? Data()
            content = .file(url.standardizedFileURL, bookmark: bookmark)
        }

        var current = try items()
        var item: ClipboardItem
        if let index = current.firstIndex(where: { $0.content.isSameCopy(as: content) }) {
            var existing = current.remove(at: index)
            existing.copiedAt = copiedAt
            existing.sourceBundleID = sourceBundleID ?? existing.sourceBundleID
            existing.projectID = projectID ?? existing.projectID
            item = existing
        } else {
            item = ClipboardItem(
                copiedAt: copiedAt,
                projectID: projectID,
                sourceBundleID: sourceBundleID,
                content: content
            )
            if case let .image(data) = content {
                try writeBlob(data, for: item.id)
                // Panodan gelen kopya yığında durmasın: geçmişte blob'un eşlenmiş
                // hâli tutulur (bkz. ``mappedBlob(at:)``).
                if let mapped = Self.mappedBlob(at: blobURL(for: item.id)) {
                    item.content = .image(mapped)
                }
            }
        }
        current.append(item)
        current = Self.ordered(current)
        let removed = trimToLimit(&current)
        try persist(current)
        deleteBlobs(for: removed)
        return item
    }

    /// Öğeyi üste taşır (panoya geri konduğunda). Olmayan kimlik hata değildir.
    @discardableResult
    public func touch(id: UUID, at date: Date = .now) throws -> [ClipboardItem] {
        var current = try items()
        guard let index = current.firstIndex(where: { $0.id == id }) else { return current }
        current[index].copiedAt = date
        current = Self.ordered(current)
        try persist(current)
        return current
    }

    /// Öğeyi sabitler ya da sabitlemesini çözer. Çözülen öğe sınıra yeniden tabidir.
    @discardableResult
    public func setPinned(_ pinned: Bool, id: UUID) throws -> [ClipboardItem] {
        var current = try items()
        guard let index = current.firstIndex(where: { $0.id == id }),
              current[index].isPinned != pinned else { return current }
        current[index].isPinned = pinned
        current = Self.ordered(current)
        let removed = trimToLimit(&current)
        try persist(current)
        deleteBlobs(for: removed)
        return current
    }

    // MARK: Silme

    /// Öğeyi ve varsa blob'unu siler.
    @discardableResult
    public func remove(id: UUID) throws -> [ClipboardItem] {
        var current = try items()
        let removed = current.filter { $0.id == id }
        guard !removed.isEmpty else { return current }
        current.removeAll { $0.id == id }
        try persist(current)
        deleteBlobs(for: removed)
        return current
    }

    /// Geçmişi temizler.
    /// - Parameter includingPinned: `false` (varsayılan) ise sabitlenenler kalır.
    @discardableResult
    public func removeAll(includingPinned: Bool = false) throws -> [ClipboardItem] {
        var current = try items()
        let removed = current.filter { includingPinned || !$0.isPinned }
        guard !removed.isEmpty else { return current }
        current.removeAll { includingPinned || !$0.isPinned }
        try persist(current)
        deleteBlobs(for: removed)
        return current
    }

    // MARK: Sıralama ve sınır

    /// Sabitlenenler önce; her grup kopyalanma anına göre en yeni başta.
    nonisolated static func ordered(_ items: [ClipboardItem]) -> [ClipboardItem] {
        items.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.copiedAt > rhs.copiedAt
        }
    }

    /// Sabitlenmemiş öğeleri üst sınıra kırpar; düşenleri (en eskiler) döndürür.
    private func trimToLimit(_ items: inout [ClipboardItem]) -> [ClipboardItem] {
        var unpinnedSeen = 0
        var kept: [ClipboardItem] = []
        var removed: [ClipboardItem] = []
        for item in items {
            if item.isPinned {
                kept.append(item)
            } else if unpinnedSeen < maximumItemCount {
                unpinnedSeen += 1
                kept.append(item)
            } else {
                removed.append(item)
            }
        }
        items = kept
        return removed
    }

    // MARK: Disk biçimi

    /// `index.json`'daki kayıt. Görsel verisi dizine girmez.
    private struct StoredItem: Codable {
        var id: UUID
        var copiedAt: Date
        var projectID: String?
        var sourceBundleID: String?
        var isPinned: Bool?
        var kind: ClipboardItemKind
        var text: String?
        var url: URL?
        var bookmark: Data?

        init(_ item: ClipboardItem) {
            id = item.id
            copiedAt = item.copiedAt
            projectID = item.projectID
            sourceBundleID = item.sourceBundleID
            isPinned = item.isPinned ? true : nil
            kind = item.kind
            switch item.content {
            case let .text(body): text = body
            case let .link(link): url = link
            case .image: break
            case let .file(fileURL, bookmarkData):
                url = fileURL
                bookmark = bookmarkData
            }
        }

        /// Kaydı öğeye çevirir; görsel blob'u okunur. Blob kayıpsa `nil` — öğe düşer.
        func item(blobsDirectory: URL) -> ClipboardItem? {
            let content: ClipboardItem.Content
            switch kind {
            case .text:
                guard let text else { return nil }
                content = .text(text)
            case .link:
                guard let url else { return nil }
                content = .link(url)
            case .image:
                let blobURL = blobsDirectory.appending(path: id.uuidString, directoryHint: .notDirectory)
                guard let data = ClipboardStore.mappedBlob(at: blobURL) else { return nil }
                content = .image(data)
            case .file:
                guard let url else { return nil }
                content = .file(url, bookmark: bookmark ?? Data())
            }
            return ClipboardItem(
                id: id,
                copiedAt: copiedAt,
                projectID: projectID,
                sourceBundleID: sourceBundleID,
                isPinned: isPinned ?? false,
                content: content
            )
        }
    }

    private struct StoredIndex: Codable {
        var version: Int
        var items: [StoredItem]
    }

    private func loadIndex() throws -> [ClipboardItem] {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return [] }
        let index: StoredIndex
        do {
            let data = try Data(contentsOf: indexURL)
            index = try Self.decoder.decode(StoredIndex.self, from: data)
        } catch {
            throw ClipboardStoreError.indexUnreadable(error.localizedDescription)
        }
        let items = index.items.compactMap { $0.item(blobsDirectory: blobsDirectory) }
        if items.count != index.items.count {
            Self.logger.notice("Clipboard: dropped \(index.items.count - items.count, privacy: .public) items with missing blobs")
        }
        return items
    }

    /// Dizini atomik yazar ve önbelleği günceller. Dosya yalnız kullanıcıya okunur.
    private func persist(_ items: [ClipboardItem]) throws {
        do {
            try FileStore.ensureDirectory(directory)
            let index = StoredIndex(version: Self.indexVersion, items: items.map(StoredItem.init))
            let data = try Self.encoder.encode(index)
            try data.write(to: indexURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
        } catch {
            throw ClipboardStoreError.writeFailed(error.localizedDescription)
        }
        cache = items
    }

    private func writeBlob(_ data: Data, for id: UUID) throws {
        do {
            try FileStore.ensureDirectory(blobsDirectory)
            let url = blobURL(for: id)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw ClipboardStoreError.writeFailed(error.localizedDescription)
        }
    }

    /// Blob'u belleğe kopyalamadan, dosyaya eşlenmiş (mmap) olarak okur.
    ///
    /// Geçmiş her görselin baytını taşır (öğe başına 1 MB'a kadar, yüzlerce öğe).
    /// Okunarak açılsaydı hepsi yığına kopyalanır ve uygulama yaşadıkça bellek
    /// büyürdü. Eşlenmiş sayfalar temizdir: yalnız dokunulunca (geri koyma,
    /// sürükleme) diskten gelir, çekirdek gerektiğinde bırakır ve uygulamanın bellek
    /// ayak izine yazılmaz. Blob'lar hiç yerinde değiştirilmez (yazma atomik, silme
    /// bağlantıyı koparır), eşleme bu yüzden güvenlidir.
    nonisolated static func mappedBlob(at url: URL) -> Data? {
        try? Data(contentsOf: url, options: .alwaysMapped)
    }

    /// Blob silme hatası yayılmaz: dizin zaten güncellendi.
    private func deleteBlobs(for items: [ClipboardItem]) {
        for item in items where item.kind == .image {
            try? FileManager.default.removeItem(at: blobURL(for: item.id))
        }
    }

    nonisolated private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        // Kesirli saniye: aynı saniyede kopyalanan öğelerin sırası diskten dönüşte korunur.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(ClipboardStore.dateStyle))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    nonisolated private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = try? ClipboardStore.dateStyle.parse(raw) { return date }
            if let date = try? Date.ISO8601FormatStyle().parse(raw) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Couldn't parse date")
        }
        return decoder
    }()

    nonisolated private static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
}
