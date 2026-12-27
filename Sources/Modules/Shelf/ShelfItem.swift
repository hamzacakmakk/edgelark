import Foundation
import UniformTypeIdentifiers

// MARK: - Öğe türü

/// Raftaki bir öğenin türü. Simge, erişilebilirlik etiketi ve dışa sürükleme
/// biçimi buradan türetilir.
nonisolated public enum ShelfItemKind: String, Codable, Sendable, CaseIterable {
    /// Diskteki bir dosya ya da klasör.
    case file
    /// Web bağlantısı.
    case link
    /// Düz metin parçası.
    case text
    /// Görsel verisi (ekran görüntüsü, tarayıcıdan sürüklenen resim).
    case image

    /// Türün SF Symbol adı.
    public var symbolName: String {
        switch self {
        case .file: "doc"
        case .link: "link"
        case .text: "text.alignleft"
        case .image: "photo"
        }
    }

    /// VoiceOver'ın öğe adının önüne eklediği tür sözcüğü.
    public var localizedName: String {
        switch self {
        case .file: String(localized: "File")
        case .link: String(localized: "Link")
        case .text: String(localized: "Text")
        case .image: String(localized: "Image")
        }
    }
}

// MARK: - Taslak (tür tespiti)

/// Rafa bırakılmak üzere olan ham içerik. Henüz kimliği, tarihi ve dosya
/// bookmark'ı yoktur; ``ShelfStore`` bunları üretip ``ShelfItem``'a çevirir.
///
/// Tür tespiti burada yapılır: dosya URL'si dosyadır, `http(s)` bağlantıdır,
/// bağlantıya benzeyen metin bağlantıya yükseltilir, gerisi metindir.
nonisolated public enum ShelfDraft: Equatable, Sendable {
    case file(URL)
    case link(URL)
    case text(String)
    case image(Data)

    /// Bağlantı sayılan URL şemaları. `file` ayrı ele alınır.
    public static let linkSchemes: Set<String> = ["http", "https", "ftp", "ftps", "mailto"]

    /// Bir URL'yi sınıflandırır: dosya URL'si → `.file`, diğerleri → `.link`.
    public init(url: URL) {
        self = url.isFileURL ? .file(url) : .link(url)
    }

    /// Bir metni sınıflandırır. Tek satırlık ve URL olarak çözümlenebilen metin
    /// bağlantıya, `file://` metni dosyaya yükseltilir; gerisi metin kalır.
    /// Boş veya yalnız boşluktan oluşan metin `nil` döner — rafa boş öğe girmez.
    public init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = Self.url(fromSingleLine: trimmed) {
            self.init(url: url)
        } else {
            self = .text(trimmed)
        }
    }

    /// Taslağın türü.
    public var kind: ShelfItemKind {
        switch self {
        case .file: .file
        case .link: .link
        case .text: .text
        case .image: .image
        }
    }

    /// Tek satırlık metnin bir URL olup olmadığına karar verir.
    ///
    /// Şema zorunludur — `example.com` metin sayılır, `https://example.com` bağlantı.
    /// Boşluk içeren metin asla URL değildir.
    public static func url(fromSingleLine line: String) -> URL? {
        guard !line.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        guard let url = URL(string: line), let scheme = url.scheme?.lowercased() else { return nil }
        if scheme == "file" { return url }
        guard linkSchemes.contains(scheme) else { return nil }
        if scheme == "mailto" { return url }
        guard let host = url.host(), !host.isEmpty else { return nil }
        return url
    }
}

// MARK: - Öğe

/// Rafa park edilmiş tek bir parça: dosya, bağlantı, metin ya da görsel.
///
/// Kimlik, ekleme zamanı ve proje etiketi her türde ortaktır; türe özgü veri
/// ``ShelfItem/Content`` içinde durur. Dosyalar için normal (sandbox dışı) bookmark
/// saklanır; dosya taşınsa veya yeniden adlandırılsa bile bulunur.
nonisolated public struct ShelfItem: Identifiable, Equatable, Sendable {
    /// Türe özgü içerik.
    public enum Content: Equatable, Sendable {
        /// Dosya: son bilinen konum + bookmark.
        case file(URL, bookmark: Data)
        /// Bağlantı ve varsa sayfa başlığı.
        case link(URL, title: String?)
        /// Düz metin.
        case text(String)
        /// Kodlanmış görsel verisi (PNG/TIFF/JPEG).
        case image(Data)

        public var kind: ShelfItemKind {
            switch self {
            case .file: .file
            case .link: .link
            case .text: .text
            case .image: .image
            }
        }
    }

    /// Kararlı kimlik; blob dosya adı da budur.
    public let id: UUID
    /// Rafa eklendiği an.
    public let addedAt: Date
    /// `Project.id` — depo kökünün yolu. Proje çözümlenmemişken `nil` ("Genel").
    public var projectID: String?
    /// Türe özgü veri.
    public var content: Content
    /// Görseldeki metin (Vision OCR). `nil`: henüz taranmadı; boş metin: tarandı,
    /// metin yok. Eski dizinlerde anahtar yoktur ve `nil` çözülür.
    public var recognizedText: String?
    /// macOS ekran görüntüsü olarak yakalandı (Spotlight `kMDItemIsScreenCapture`).
    /// Eski dizinlerde anahtar yoktur ve `false` çözülür.
    public var isScreenshot: Bool

    public init(
        id: UUID = UUID(),
        addedAt: Date = .now,
        projectID: String? = nil,
        content: Content,
        recognizedText: String? = nil,
        isScreenshot: Bool = false
    ) {
        self.id = id
        self.addedAt = addedAt
        self.projectID = projectID
        self.content = content
        self.recognizedText = recognizedText
        self.isScreenshot = isScreenshot
    }

    /// Öğenin türü.
    public var kind: ShelfItemKind { content.kind }

    // MARK: Görünen metinler

    /// Listede görünen ad: dosya adı, bağlantı başlığı/alan adı, metnin ilk satırı.
    public var displayName: String {
        switch content {
        case let .file(url, _):
            return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        case let .link(url, title):
            if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { return title }
            return url.host() ?? url.absoluteString
        case let .text(text):
            let firstLine = text
                .split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
                .first.map(String.init) ?? ""
            let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return String(localized: "Text") }
            return trimmed.count > Self.maximumDisplayNameLength
                ? String(trimmed.prefix(Self.maximumDisplayNameLength)) + "…"
                : trimmed
        case .image:
            return String(localized: "Image")
        }
    }

    /// Adın altındaki kaynak satırı: klasör, alan adı, uzunluk, boyut.
    public var sourceDescription: String {
        switch content {
        case let .file(url, _):
            let folder = url.deletingLastPathComponent().lastPathComponent
            return folder.isEmpty ? url.deletingLastPathComponent().path : folder
        case let .link(url, _):
            return url.host() ?? url.scheme ?? ""
        case let .text(text):
            return String(localized: "\(text.count) characters")
        case let .image(data):
            return ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        }
    }

    /// Simge: dosyalarda içerik türüne göre incelir (klasör, görsel, PDF).
    public var symbolName: String {
        guard case let .file(url, _) = content else { return kind.symbolName }
        if url.hasDirectoryPath { return "folder" }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return kind.symbolName }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .pdf) { return "doc.richtext" }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) { return "chevron.left.forwardslash.chevron.right" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "film" }
        if type.conforms(to: .audio) { return "waveform" }
        return kind.symbolName
    }

    /// VoiceOver etiketi: tür + ad. Ekran görüntüleri "Dosya" yerine kendi adıyla anılır.
    public var accessibilityLabel: String {
        "\(isScreenshot ? Self.screenshotLocalizedName : kind.localizedName): \(displayName)"
    }

    /// Ekran görüntüsü öğelerinin tür sözcüğü.
    public static let screenshotLocalizedName = String(localized: "Screenshot")

    // MARK: Metin tanıma

    /// Öğe OCR'a uygun mu: görsel verisi, ekran görüntüsü ya da görsel dosyası.
    public var isOCRCandidate: Bool {
        switch content {
        case .image:
            return true
        case let .file(url, _):
            if isScreenshot { return true }
            guard !url.hasDirectoryPath, let type = UTType(filenameExtension: url.pathExtension) else { return false }
            return type.conforms(to: .image)
        case .link, .text:
            return false
        }
    }

    /// Uygun ama henüz taranmamış — panel açılınca kuyruğa girer.
    public var needsOCR: Bool {
        isOCRCandidate && recognizedText == nil
    }

    /// Tanınan metnin ilk dolu satırı; metin yoksa `nil`. Satırda alt yazı olur.
    public var recognizedTextFirstLine: String? {
        guard let recognizedText else { return nil }
        for line in recognizedText.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    /// Satırdaki alt yazı: OCR'ın ilk satırı, yoksa kaynak açıklaması.
    public var subtitle: String {
        recognizedTextFirstLine ?? sourceDescription
    }

    // MARK: Arama

    /// Öğe aramaya uyuyor mu? Sorgu boşluklarla sözcüklere bölünür; her sözcük
    /// ad, OCR metni, metin içeriği veya adreste geçmelidir. Büyük/küçük harf ve
    /// aksan duyarsızdır (`ı`/`i`, `ş`/`s` eşleşir). Boş sorgu her öğeye uyar.
    public func matches(_ query: String) -> Bool {
        let tokens = query
            .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
            .map { Self.searchKey(String($0)) }
        guard !tokens.isEmpty else { return true }
        let haystack = Self.searchKey(searchableText)
        return tokens.allSatisfy { haystack.contains($0) }
    }

    /// Aramada taranan metin.
    private var searchableText: String {
        var parts = [displayName]
        switch content {
        case let .file(url, _): parts.append(url.lastPathComponent)
        case let .link(url, _): parts.append(url.absoluteString)
        case let .text(text): parts.append(text)
        case .image: break
        }
        if let recognizedText { parts.append(recognizedText) }
        return parts.joined(separator: "\n")
    }

    /// Büyük/küçük harf ve aksan duyarsız karşılaştırma anahtarı. Türkçe noktasız
    /// `ı` aksan katlamasıyla `i`'ye inmediği için ayrıca eşlenir.
    static func searchKey(_ string: String) -> String {
        string
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
    }

    /// Bağlantı ve dosyanın açılabilir URL'si; metin ve görselde `nil`.
    public var url: URL? {
        switch content {
        case let .file(url, _): url
        case let .link(url, _): url
        case .text, .image: nil
        }
    }

    /// Öğenin ait olduğu projenin görünen adı — kök klasörün adı; Genel'de `nil`.
    public var projectName: String? {
        guard let projectID else { return nil }
        let name = URL(fileURLWithPath: projectID).lastPathComponent
        return name.isEmpty ? projectID : name
    }

    /// Dosyanın güncel konumu: önce bookmark çözülür (taşınmış/yeniden adlandırılmış
    /// dosya bulunur), olmazsa son bilinen yol döner. Dosya türü değilse `nil`.
    public func resolvedFileURL() -> URL? {
        guard case let .file(url, bookmark) = content else { return nil }
        var isStale = false
        if let resolved = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            return resolved
        }
        return url
    }

    /// Listede gösterilen adın üst sınırı — uzun metinler kırpılır.
    public static let maximumDisplayNameLength = 60
}

// MARK: - Codable

extension ShelfItem: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, addedAt, projectID, kind, url, bookmark, title, text, image, recognizedText, isScreenshot
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let addedAt = try container.decode(Date.self, forKey: .addedAt)
        let projectID = try container.decodeIfPresent(String.self, forKey: .projectID)
        let kind = try container.decode(ShelfItemKind.self, forKey: .kind)

        let content: Content
        switch kind {
        case .file:
            content = .file(
                try container.decode(URL.self, forKey: .url),
                bookmark: try container.decodeIfPresent(Data.self, forKey: .bookmark) ?? Data()
            )
        case .link:
            content = .link(
                try container.decode(URL.self, forKey: .url),
                title: try container.decodeIfPresent(String.self, forKey: .title)
            )
        case .text:
            content = .text(try container.decode(String.self, forKey: .text))
        case .image:
            content = .image(try container.decode(Data.self, forKey: .image))
        }
        self.init(
            id: id,
            addedAt: addedAt,
            projectID: projectID,
            content: content,
            recognizedText: try container.decodeIfPresent(String.self, forKey: .recognizedText),
            isScreenshot: try container.decodeIfPresent(Bool.self, forKey: .isScreenshot) ?? false
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(addedAt, forKey: .addedAt)
        try container.encodeIfPresent(projectID, forKey: .projectID)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(recognizedText, forKey: .recognizedText)
        if isScreenshot { try container.encode(true, forKey: .isScreenshot) }
        switch content {
        case let .file(url, bookmark):
            try container.encode(url, forKey: .url)
            try container.encode(bookmark, forKey: .bookmark)
        case let .link(url, title):
            try container.encode(url, forKey: .url)
            try container.encodeIfPresent(title, forKey: .title)
        case let .text(text):
            try container.encode(text, forKey: .text)
        case let .image(data):
            try container.encode(data, forKey: .image)
        }
    }
}

// MARK: - Proje kapsamı

/// Rafın panelde gösterilen iki bölümü: aktif projenin öğeleri ve gerisi.
///
/// Hiçbir öğe gizlenmez — raf bir park yeridir, park edilen şeyin kaybolması
/// kabul edilemez. Başka projeye etiketli öğeler "Genel" altında, proje adıyla
/// birlikte görünür.
nonisolated public struct ShelfSections: Equatable, Sendable {
    /// Aktif projeye etiketli öğeler. Proje yoksa boş.
    public let project: [ShelfItem]
    /// Aktif projeye ait olmayan her şey (etiketsiz + diğer projeler).
    public let general: [ShelfItem]

    public init(project: [ShelfItem], general: [ShelfItem]) {
        self.project = project
        self.general = general
    }

    /// Öğeleri aktif projeye göre böler. Her bölüm en yeni öğe başta olacak
    /// şekilde sıralanır.
    public static func partition(_ items: [ShelfItem], activeProjectID: String?) -> ShelfSections {
        let sorted = items.sorted { $0.addedAt > $1.addedAt }
        guard let activeProjectID else {
            return ShelfSections(project: [], general: sorted)
        }
        var project: [ShelfItem] = []
        var general: [ShelfItem] = []
        for item in sorted {
            if item.projectID == activeProjectID { project.append(item) } else { general.append(item) }
        }
        return ShelfSections(project: project, general: general)
    }

    /// Toplam öğe sayısı.
    public var count: Int { project.count + general.count }

    public var isEmpty: Bool { count == 0 }
}
