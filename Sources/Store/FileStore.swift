import CryptoKit
import Foundation
import OSLog

// MARK: - Hatalar

/// Disk katmanının hataları. Hiçbiri yutulmaz: yazma başarısızsa çağıran taraf
/// bunu kullanıcıya göstermek zorundadır — sessiz veri kaybı yok.
nonisolated public enum FileStoreError: LocalizedError, Equatable {
    /// Klasör oluşturulamadı.
    case directoryUnavailable(URL, underlying: String)
    /// Dosya okunamadı.
    case readFailed(URL, underlying: String)
    /// Dosya yazılamadı.
    case writeFailed(URL, underlying: String)
    /// Dosya UTF-8 değil.
    case notUTF8(URL)

    public var errorDescription: String? {
        switch self {
        case let .directoryUnavailable(url, underlying):
            String(localized: "Couldn't prepare the folder: \(url.path) — \(underlying)")
        case let .readFailed(url, underlying):
            String(localized: "Couldn't read the file: \(url.lastPathComponent) — \(underlying)")
        case let .writeFailed(url, underlying):
            String(localized: "Couldn't save the file: \(url.lastPathComponent) — \(underlying)")
        case let .notUTF8(url):
            String(localized: "The file isn't UTF-8 text: \(url.lastPathComponent)")
        }
    }

    /// Kullanıcıya panelde gösterilecek kısa hâli.
    public var shortDescription: String {
        switch self {
        case .directoryUnavailable: String(localized: "Couldn't prepare the folder")
        case .readFailed: String(localized: "Couldn't read")
        case .writeFailed: String(localized: "Couldn't save")
        case .notUTF8: String(localized: "Couldn't read the text")
        }
    }
}

// MARK: - Dosya anlık görüntüsü

/// Bir dosyanın belirli bir andaki içeriği ve değişiklik tarihi.
/// Çakışma çözümü bu tarihe değil içeriğe bakar; tarih yalnız teşhis içindir.
nonisolated public struct FileSnapshot: Sendable, Equatable {
    public let url: URL
    public let text: String
    public let modificationDate: Date?

    public init(url: URL, text: String, modificationDate: Date?) {
        self.url = url
        self.text = text
        self.modificationDate = modificationDate
    }
}

// MARK: - Not dosyası dizini

/// Proje → not dosyası eşleşmesi.
///
/// Notlar kullanıcının klasöründe düz `.md` dosyaları olarak durduğu için dosyanın
/// içine hiçbir Edgelark metadata'sı yazılmaz. Hangi dosyanın hangi projeye ait
/// olduğunu bu dizin hatırlar ve `~/Library/Application Support/Edgelark/Data/` altında
/// saklanır. Dizin kaybolursa hiçbir not kaybolmaz: aynı adlı dosya yeniden sahiplenilir.
nonisolated public struct NotesIndex: Codable, Sendable, Equatable {
    /// Proje çözümlenemediğinde kullanılan dosyanın adı.
    public static let fallbackBaseName = String(localized: "General")
    /// Proje çözümlenemediğinde kullanılan dosya.
    public static let fallbackFileName = "\(fallbackBaseName).md"
    /// Dosya adı için üst sınır — bazı dosya sistemleri 255 bayt sınırlıdır.
    public static let maximumBaseNameLength = 60

    /// `Project.id` (depo kökü yolu) → dosya adı.
    public private(set) var fileNamesByProjectID: [String: String]

    public init(fileNamesByProjectID: [String: String] = [:]) {
        self.fileNamesByProjectID = fileNamesByProjectID
    }

    /// Projenin not dosyasının adını döndürür; ilk kez görülen bir proje için ad
    /// üretip dizine yazar.
    ///
    /// Ad çakışması (aynı ada sahip iki farklı depo) yol hash'i eklenerek çözülür:
    /// `edgelark.md` ve `edgelark-3f9a12.md`. Çözüm kalıcıdır — bir kez verilen ad
    /// sonraki çalıştırmalarda değişmez.
    public mutating func resolveFileName(for project: Project?) -> String {
        guard let project else { return Self.fallbackFileName }
        let key = Self.projectKey(for: project)
        if let existing = fileNamesByProjectID[key] { return existing }

        let base = Self.sanitizedBaseName(project.name)
        var candidate = "\(base).md"
        if isTaken(candidate) {
            let hash = Self.pathHash(project.root)
            candidate = "\(base)-\(hash).md"
            var counter = 2
            while isTaken(candidate) {
                candidate = "\(base)-\(hash)-\(counter).md"
                counter += 1
            }
        }
        fileNamesByProjectID[key] = candidate
        return candidate
    }

    /// Dizine hiç dokunmadan bakar.
    public func fileName(forProjectID id: String) -> String? {
        fileNamesByProjectID[id]
    }

    /// `Project.id` ile birebir aynı değeri üretir (depo kökünün standart yolu).
    /// `Project.id` MainActor izolasyonunda olduğu için disk katmanı kendi
    /// anahtarını hesaplar; iki tarafın aynı kalması bilinçlidir.
    public static func projectKey(for project: Project) -> String {
        project.root.standardizedFileURL.path
    }

    /// Bir dosya adı başka bir proje tarafından sahiplenilmiş mi?
    /// Karşılaştırma büyük/küçük harf duyarsızdır — APFS varsayılanı da öyle.
    private func isTaken(_ fileName: String) -> Bool {
        if fileName.compare(Self.fallbackFileName, options: .caseInsensitive) == .orderedSame { return true }
        return fileNamesByProjectID.values.contains {
            $0.compare(fileName, options: .caseInsensitive) == .orderedSame
        }
    }

    /// Proje adını güvenli bir dosya adına çevirir.
    ///
    /// Yol ayıracı ve iki nokta silinir, kontrol karakterleri atılır, gizli dosya
    /// olmaması için baştaki noktalar kırpılır. Türkçe karakterler korunur —
    /// dosya adı kullanıcıya görünür, okunabilir kalmalı.
    public static func sanitizedBaseName(_ raw: String) -> String {
        var forbidden = CharacterSet(charactersIn: "/\\:")
        forbidden.formUnion(.controlCharacters)
        forbidden.formUnion(.illegalCharacters)

        let replaced = String(
            String.UnicodeScalarView(
                raw.unicodeScalars.map { forbidden.contains($0) ? "-" : $0 }
            )
        )

        var cleaned = replaced
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        while cleaned.hasSuffix(".") { cleaned.removeLast() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)

        if cleaned.count > maximumBaseNameLength {
            cleaned = String(cleaned.prefix(maximumBaseNameLength)).trimmingCharacters(in: .whitespaces)
        }
        return cleaned.isEmpty ? fallbackBaseName : cleaned
    }

    /// Depo yolundan kararlı, kısa bir ayırt edici üretir.
    public static func pathHash(_ url: URL) -> String {
        let path = url.standardizedFileURL.path
        let digest = SHA256.hash(data: Data(path.utf8))
        return digest.prefix(3).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - FileStore

/// Edgelark'ın disk düzenini yöneten tip.
///
/// ```
/// ~/Library/Application Support/Edgelark/     → dahili veri (kullanıcı buraya bakmaz)
///   ├── Data/notes-index.json              → proje ↔ not dosyası eşleşmesi
///   └── Caches/                            → yeniden üretilebilir önbellek
///
/// ~/Documents/Edgelark/Notes/                 → NOTLAR (kullanıcının kendi klasörü)
///   ├── Genel.md
///   └── <proje>.md
/// ```
///
/// Notların kullanıcının görebileceği bir yerde, düz `.md` dosyaları olarak durması
/// bir **ürün kararıdır**: Edgelark silinse bile notlar kullanıcıda kalır. Lock-in yok.
/// Bu bir güven özelliği, değiştirilmez.
///
/// Tüm disk işleri actor üzerinde, yani MainActor dışında yürür.
public actor FileStore {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = FileStore()

    /// Edgelark'ın dahili kökü — önbellek ve metadata. Kullanıcı verisi burada durmaz.
    nonisolated public static var supportRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support")
        return base.appending(path: "Edgelark", directoryHint: .isDirectory)
    }

    /// Yeniden üretilebilir önbellek.
    nonisolated public static var cacheDirectory: URL {
        supportRoot.appending(path: "Caches", directoryHint: .isDirectory)
    }

    /// Dahili veri: dizinler, küçük JSON'lar.
    nonisolated public static var dataDirectory: URL {
        supportRoot.appending(path: "Data", directoryHint: .isDirectory)
    }

    /// Notların varsayılan yeri — kullanıcının Belgeler klasörü.
    nonisolated public static var defaultNotesDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Documents")
        return documents
            .appending(path: "Edgelark", directoryHint: .isDirectory)
            .appending(path: "Notes", directoryHint: .isDirectory)
    }

    /// Not dosyalarının bulunduğu klasör. Kullanıcı değiştirebilir.
    public private(set) var notesDirectory: URL

    private var index: NotesIndex?

    /// `EdgelarkLog` MainActor izolasyonunda olduğu için actor içinde kullanılamıyor;
    /// aynı alt sistem ve kategoriyle yerel bir logger tutulur.
    nonisolated private static let logger = Logger(
        subsystem: "com.hamzacakmak.edgelark",
        category: "store"
    )

    public init(notesDirectory: URL = FileStore.defaultNotesDirectory) {
        self.notesDirectory = notesDirectory.standardizedFileURL
    }

    // MARK: Klasörler

    /// Not klasörünü değiştirir. Klasör yoksa oluşturulur.
    public func setNotesDirectory(_ url: URL) throws {
        let standardized = url.standardizedFileURL
        guard standardized != notesDirectory else { return }
        try Self.ensureDirectory(standardized)
        notesDirectory = standardized
    }

    /// Edgelark'ın ihtiyaç duyduğu tüm klasörleri hazırlar.
    public func prepareDirectories() throws {
        try Self.ensureDirectory(Self.dataDirectory)
        try Self.ensureDirectory(Self.cacheDirectory)
        try Self.ensureDirectory(notesDirectory)
    }

    /// Klasörü (ara klasörleriyle birlikte) oluşturur; zaten varsa hiçbir şey yapmaz.
    nonisolated public static func ensureDirectory(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw FileStoreError.directoryUnavailable(url, underlying: error.localizedDescription)
        }
    }

    // MARK: Okuma / yazma

    /// Dosyanın o andaki hâli. Dosya yoksa `nil` — bu bir hata değildir.
    public func snapshot(of url: URL) throws -> FileSnapshot? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw FileStoreError.readFailed(url, underlying: error.localizedDescription)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw FileStoreError.notUTF8(url)
        }
        return FileSnapshot(url: url, text: text, modificationDate: Self.modificationDate(of: url))
    }

    /// Metni **atomik** yazar: önce geçici dosya, sonra yer değiştirme. Yarım
    /// yazılmış dosya asla oluşmaz. Hata olursa yayılır — yutulmaz.
    @discardableResult
    public func write(_ text: String, to url: URL) throws -> FileSnapshot {
        try Self.ensureDirectory(url.deletingLastPathComponent())
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
            throw FileStoreError.writeFailed(url, underlying: error.localizedDescription)
        }
        return FileSnapshot(url: url, text: text, modificationDate: Self.modificationDate(of: url))
    }

    /// Dosyanın son değişiklik tarihi; okunamıyorsa `nil`.
    nonisolated public static func modificationDate(of url: URL) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.modificationDate] as? Date
    }

    // MARK: Notlar

    /// Projenin not dosyasının tam yolu. Gerekiyorsa yeni bir ad üretip dizine yazar.
    public func noteURL(for project: Project?) throws -> URL {
        var current = loadIndex()
        let fileName = current.resolveFileName(for: project)
        if current != index {
            index = current
            persistIndex(current)
        }
        try Self.ensureDirectory(notesDirectory)
        return notesDirectory.appending(path: fileName, directoryHint: .notDirectory)
    }

    /// Not klasöründeki tüm markdown dosyaları, ada göre sıralı.
    public func noteFiles() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: notesDirectory.path) else { return [] }
        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: notesDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
            )
            return contents
                .filter { $0.pathExtension.lowercased() == "md" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        } catch {
            throw FileStoreError.readFailed(notesDirectory, underlying: error.localizedDescription)
        }
    }

    /// Kullanıcı not klasörünü değiştirdiğinde mevcut `.md` dosyalarını taşır.
    ///
    /// Hedefte aynı adlı bir dosya varsa o dosyaya **dokunulmaz** ve kaynak yerinde
    /// bırakılır; taşınamayanların listesi döner. Üzerine yazarak veri kaybetmektense
    /// iki kopya bırakmak yeğdir.
    @discardableResult
    public func moveNotes(to newDirectory: URL, movingExistingFiles: Bool = true) throws -> [URL] {
        let destination = newDirectory.standardizedFileURL
        try Self.ensureDirectory(destination)
        guard movingExistingFiles, destination != notesDirectory else {
            try setNotesDirectory(destination)
            return []
        }

        var skipped: [URL] = []
        for file in try noteFiles() {
            let target = destination.appending(path: file.lastPathComponent, directoryHint: .notDirectory)
            if FileManager.default.fileExists(atPath: target.path) {
                skipped.append(file)
                continue
            }
            do {
                try FileManager.default.moveItem(at: file, to: target)
            } catch {
                throw FileStoreError.writeFailed(target, underlying: error.localizedDescription)
            }
        }
        try setNotesDirectory(destination)
        return skipped
    }

    // MARK: Dizin kalıcılığı

    private var indexURL: URL {
        Self.dataDirectory.appending(path: "notes-index.json", directoryHint: .notDirectory)
    }

    /// Dizini diskten okur. Okunamazsa boş dizinle devam edilir — bu metadata'dır,
    /// kaybı bir notu kaybettirmez (aynı adlı dosya yeniden sahiplenilir).
    private func loadIndex() -> NotesIndex {
        if let index { return index }
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode(NotesIndex.self, from: data)
        else {
            let fresh = NotesIndex()
            index = fresh
            return fresh
        }
        index = decoded
        return decoded
    }

    /// Dizini diske yazar. Kullanıcı verisi olmadığı için hata yayılmaz, loglanır.
    private func persistIndex(_ index: NotesIndex) {
        do {
            try Self.ensureDirectory(Self.dataDirectory)
            let data = try JSONEncoder().encode(index)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            Self.logger.error("Couldn't write the notes index: \(error.localizedDescription, privacy: .public)")
        }
    }
}
