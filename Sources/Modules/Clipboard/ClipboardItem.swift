import Foundation
import UniformTypeIdentifiers

// MARK: - Tür

/// Pano geçmişindeki bir öğenin türü. Simge, VoiceOver sözcüğü ve disk biçimi
/// buradan türetilir.
nonisolated public enum ClipboardItemKind: String, Codable, Sendable, CaseIterable {
    case text
    case link
    case image
    case file

    /// Türün SF Symbol adı.
    public var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        }
    }

    /// VoiceOver'ın öğe önizlemesinin önüne eklediği tür sözcüğü.
    public var localizedName: String {
        switch self {
        case .text: String(localized: "Text")
        case .link: String(localized: "Link")
        case .image: String(localized: "Image")
        case .file: String(localized: "File")
        }
    }
}

// MARK: - Öğe

/// Panodan yakalanmış tek bir kopya.
///
/// Kimlik, kopyalanma anı, proje etiketi, kaynak uygulama ve sabitleme her türde
/// ortaktır; türe özgü veri ``ClipboardItem/Content`` içinde durur.
nonisolated public struct ClipboardItem: Identifiable, Equatable, Sendable {
    /// Türe özgü içerik.
    public enum Content: Equatable, Sendable {
        /// Düz metin.
        case text(String)
        /// Web bağlantısı (`http`, `https`, `mailto` …).
        case link(URL)
        /// Kodlanmış görsel verisi (PNG ya da TIFF, panodaki hâliyle).
        case image(Data)
        /// Diskteki dosya: son bilinen konum + bookmark.
        case file(URL, bookmark: Data)

        public var kind: ClipboardItemKind {
            switch self {
            case .text: .text
            case .link: .link
            case .image: .image
            case .file: .file
            }
        }

        /// İki içerik "aynı kopya" mı? Dosyada bookmark değil yol karşılaştırılır —
        /// aynı dosyayı iki kez kopyalamak iki öğe üretmesin.
        public func isSameCopy(as other: Content) -> Bool {
            switch (self, other) {
            case let (.text(lhs), .text(rhs)): lhs == rhs
            case let (.link(lhs), .link(rhs)): lhs.absoluteString == rhs.absoluteString
            case let (.image(lhs), .image(rhs)): lhs == rhs
            case let (.file(lhs, _), .file(rhs, _)): lhs.standardizedFileURL.path == rhs.standardizedFileURL.path
            default: false
            }
        }
    }

    /// Kararlı kimlik; görsel blob'unun dosya adı da budur.
    public let id: UUID
    /// En son kopyalandığı an. Aynı içerik yeniden kopyalanınca güncellenir.
    public var copiedAt: Date
    /// `Project.id` — kopyalandığı andaki aktif proje. Proje yoksa `nil`.
    public var projectID: String?
    /// Kopyalama anında ön plandaki uygulamanın bundle kimliği.
    public var sourceBundleID: String?
    /// Sabitlenmiş öğe üst sınırdan muaftır ve listenin başında durur.
    public var isPinned: Bool
    /// Türe özgü veri.
    public var content: Content

    public init(
        id: UUID = UUID(),
        copiedAt: Date = .now,
        projectID: String? = nil,
        sourceBundleID: String? = nil,
        isPinned: Bool = false,
        content: Content
    ) {
        self.id = id
        self.copiedAt = copiedAt
        self.projectID = projectID
        self.sourceBundleID = sourceBundleID
        self.isPinned = isPinned
        self.content = content
    }

    /// Öğenin türü.
    public var kind: ClipboardItemKind { content.kind }

    // MARK: Görünen metinler

    /// Listede görünen önizleme: metnin ilk satırları, bağlantının adresi, dosya
    /// adı, görselin boyutu. Satır en fazla iki satır gösterir; burada yalnız kaba
    /// bir kırpma yapılır ki çok uzun metin yerleşimi yormasın.
    public var preview: String {
        switch content {
        case let .text(text):
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = trimmed.isEmpty ? text : trimmed
            if Self.looksLikeCode(source) {
                // Kod: ilk iki boş olmayan satır, girinti korunur.
                let lines = source
                    .split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
                    .prefix(2)
                    .map { String($0.prefix(Self.maximumPreviewLength)) }
                return lines.joined(separator: "\n")
            }
            // Düz yazı: satır sonları boşluğa katlanır, iki satırlık akış.
            let collapsed = source
                .split(whereSeparator: { $0.isWhitespace || $0.isNewline })
                .joined(separator: " ")
            return collapsed.count > Self.maximumPreviewLength
                ? String(collapsed.prefix(Self.maximumPreviewLength)) + "…"
                : collapsed
        case let .link(url):
            return url.absoluteString
        case let .image(data):
            let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
            return String(localized: "Image · \(size)")
        case let .file(url, _):
            return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        }
    }

    /// Önizleme kod gibi mi görünüyor? Satır tek aralıklı fontla çizilir.
    public var isCodeLike: Bool {
        guard case let .text(text) = content else { return false }
        return Self.looksLikeCode(text)
    }

    /// Satır simgesi: kodda ve dosyalarda içerik türüne göre incelir.
    public var symbolName: String {
        switch content {
        case let .text(text):
            return Self.looksLikeCode(text) ? "chevron.left.forwardslash.chevron.right" : kind.symbolName
        case let .file(url, _):
            if url.hasDirectoryPath { return "folder" }
            guard let type = UTType(filenameExtension: url.pathExtension) else { return kind.symbolName }
            if type.conforms(to: .image) { return "photo" }
            if type.conforms(to: .pdf) { return "doc.richtext" }
            if type.conforms(to: .sourceCode) || type.conforms(to: .script) {
                return "chevron.left.forwardslash.chevron.right"
            }
            return kind.symbolName
        case .link, .image:
            return kind.symbolName
        }
    }

    /// VoiceOver etiketi: "tür: önizleme".
    public var accessibilityLabel: String {
        let flat = preview.replacingOccurrences(of: "\n", with: " ")
        return "\(kind.localizedName): \(flat)"
    }

    /// Aramada eşleşen tam metin: metnin tamamı, bağlantı, dosya yolu.
    public var searchableText: String {
        switch content {
        case let .text(text): text
        case let .link(url): url.absoluteString
        case .image: String(localized: "Image")
        case let .file(url, _): url.path
        }
    }

    /// Öğe aramayla eşleşiyor mu? Büyük/küçük harf ve aksan duyarsız; Türkçe
    /// "ı/İ" da "i"ye katlanır ("calisma" → "Çalışma").
    public func matches(_ query: String) -> Bool {
        let key = Self.searchKey(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !key.isEmpty else { return true }
        return Self.searchKey(searchableText).contains(key)
            || Self.searchKey(kind.localizedName).contains(key)
    }

    /// Arama için katlanmış metin: küçük harf, aksansız, "ı" → "i".
    static func searchKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
    }

    /// Dosyanın güncel konumu: önce bookmark çözülür, olmazsa son bilinen yol.
    public func resolvedFileURL() -> URL? {
        guard case let .file(url, bookmark) = content else { return nil }
        guard !bookmark.isEmpty else { return url }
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

    /// Önizlemenin kaba üst sınırı (karakter).
    public static let maximumPreviewLength = 240

    // MARK: Kod sezgisi

    /// Metin kod gibi mi görünüyor? Kaba ama ucuz bir sezgi: kabuk istemi, girintili
    /// çok satır, anahtar sözcükler ya da noktalama yoğunluğu (`{}();=<>`).
    public static func looksLikeCode(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let sample = String(trimmed.prefix(2_000))
        if sample.hasPrefix("$ ") || sample.hasPrefix("#!") || sample.hasPrefix("```") { return true }
        // Kabuk komutu ya da ortam değişkeni ataması (`FOO=bar make`).
        let shellPrefixes = [
            "git ", "npm ", "npx ", "yarn ", "pnpm ", "make ", "cd ", "brew ", "swift ", "xcodebuild ",
            "sudo ", "ls ", "curl ", "defaults ", "open ", "cat ", "grep ", "python3 ", "export ",
        ]
        if shellPrefixes.contains(where: { sample.hasPrefix($0) }) { return true }
        if let firstToken = sample.split(whereSeparator: \.isWhitespace).first,
           let equals = firstToken.firstIndex(of: "="), equals != firstToken.startIndex,
           firstToken[..<equals].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
           firstToken[..<equals].contains(where: \.isUppercase) {
            return true
        }

        let lines = sample.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline)
        if lines.count >= 3 {
            let indented = lines.dropFirst().filter { $0.hasPrefix("  ") || $0.hasPrefix("\t") }.count
            if indented * 2 >= lines.count - 1 { return true }
        }

        let keywords = [
            "func ", "let ", "var ", "const ", "import ", "return ", "def ", "class ",
            "=>", "->", "!=", "==", "&&", "||", "</", "();",
        ]
        let keywordHits = keywords.filter { sample.contains($0) }.count
        let symbols: Set<Character> = ["{", "}", "(", ")", ";", "=", "<", ">", "[", "]", "$", "|"]
        let symbolCount = sample.filter { symbols.contains($0) }.count
        let density = Double(symbolCount) / Double(max(sample.count, 1))

        if keywordHits >= 2 { return true }
        if keywordHits >= 1 && density > 0.03 { return true }
        // Boşluksuz tek parça: sembol yolu (`NSPasteboard.general.changeCount`), `snake_case`
        // ya da `a/b` yolu kod gibi okunur. E-posta ve alan adı (`ad@alan.com`,
        // `edgelark.app`) okunmaz.
        if !sample.contains(where: \.isWhitespace), sample.count > 8, !sample.contains("@") {
            let dots = sample.filter { $0 == "." }.count
            if dots >= 2 || sample.contains("_") || sample.contains("/") || sample.contains("::") {
                return true
            }
        }
        return density > 0.08
    }
}

// MARK: - Yakalanan içerik

/// İzleyicinin panodan okuduğu ham kopya. Henüz kimliği, tarihi ve dosya
/// bookmark'ı yoktur; ``ClipboardStore`` bunları üretip ``ClipboardItem``'a çevirir.
nonisolated public enum ClipboardCapture: Equatable, Sendable {
    case text(String)
    case link(URL)
    case image(Data)
    case file(URL)

    /// Bağlantı sayılan şemalar.
    public static let linkSchemes: Set<String> = ["http", "https", "ftp", "ftps", "mailto"]

    public var kind: ClipboardItemKind {
        switch self {
        case .text: .text
        case .link: .link
        case .image: .image
        case .file: .file
        }
    }

    /// Bir metni sınıflandırır: tek satırlık, şemalı URL bağlantıya yükseltilir.
    /// Boş ya da yalnız boşluk metin `nil` döner — geçmişe boş öğe girmez. Metin
    /// kırpılmaz; kopyalanan birebir geri konur.
    public init?(string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = Self.link(fromSingleLine: trimmed) {
            self = .link(url)
        } else {
            self = .text(string)
        }
    }

    /// Tek satırlık metnin bağlantı olup olmadığına karar verir. Şema zorunlu.
    public static func link(fromSingleLine line: String) -> URL? {
        guard !line.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }
        guard let url = URL(string: line), let scheme = url.scheme?.lowercased(),
              linkSchemes.contains(scheme) else { return nil }
        if scheme == "mailto" { return url }
        guard let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    /// Yakalanan içeriğin bayt cinsinden büyüklüğü (1 MB sınırı için).
    public var byteCount: Int {
        switch self {
        case let .text(text): text.utf8.count
        case let .link(url): url.absoluteString.utf8.count
        case let .image(data): data.count
        case let .file(url): url.path.utf8.count
        }
    }
}
