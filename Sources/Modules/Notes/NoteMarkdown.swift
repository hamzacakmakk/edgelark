import Foundation

// MARK: - Görev

/// Not içindeki tek bir checkbox satırı.
nonisolated public struct NoteTask: Sendable, Equatable, Identifiable {
    /// Satır numarası (0'dan başlar) — not içinde kararlı kimlik.
    public let lineNumber: Int
    /// İşaretli mi?
    public let isDone: Bool
    /// Checkbox'tan sonraki metin. Boş olabilir.
    public let title: String
    /// Tıklanabilir alan: madde imi + köşeli parantezler (`- [x]`).
    public let markerRange: NSRange
    /// Parantezlerin içindeki tek karakter — işaretlemede bu değişir.
    public let checkmarkRange: NSRange
    /// Satırın tamamı (satır sonu hariç).
    public let lineRange: NSRange

    public var id: Int { lineNumber }

    public init(
        lineNumber: Int,
        isDone: Bool,
        title: String,
        markerRange: NSRange,
        checkmarkRange: NSRange,
        lineRange: NSRange
    ) {
        self.lineNumber = lineNumber
        self.isDone = isDone
        self.title = title
        self.markerRange = markerRange
        self.checkmarkRange = checkmarkRange
        self.lineRange = lineRange
    }

    /// VoiceOver için okunabilir etiket. Başlık boşsa satır numarası söylenir.
    public var accessibilityLabel: String {
        title.isEmpty ? String(localized: "Empty task, line \(lineNumber + 1)") : title
    }

    /// VoiceOver değeri.
    public var accessibilityValue: String { isDone ? String(localized: "Checked") : String(localized: "Unchecked") }
}

// MARK: - Metin düzenlemesi

/// Metne uygulanacak tek bir değişiklik. Editör bunu `NSTextView` üzerinden
/// uygular; böylece geri alma (undo) zinciri korunur.
nonisolated public struct NoteTextEdit: Sendable, Equatable {
    /// Değiştirilecek aralık (UTF-16).
    public let range: NSRange
    /// Yerine yazılacak metin.
    public let replacement: String
    /// Düzenlemeden sonra önerilen seçim.
    public let selection: NSRange

    public init(range: NSRange, replacement: String, selection: NSRange) {
        self.range = range
        self.replacement = replacement
        self.selection = selection
    }

    /// Düzenlemeyi düz metne uygular — testler ve arayüz dışı kullanım için.
    public func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }
}

// MARK: - Vurgulama belirteçleri

/// Editörde boyanacak aralık.
nonisolated public struct NoteHighlight: Sendable, Equatable {
    /// Vurgu türü. Renk ve font eşlemesi editörde yapılır.
    public enum Kind: Sendable, Equatable {
        /// `#` işaretleri.
        case headingMarker
        /// Başlık metni.
        case heading(level: Int)
        /// ``` satırları.
        case codeFence
        /// Kod bloğunun içi.
        case codeBlock
        /// Satır içi `kod`.
        case inlineCode
        /// `- [ ]` / `- [x]` işareti.
        case checkbox(done: Bool)
        /// İşaretli görevin metni — üstü çizili.
        case doneTaskTitle
        /// Bağlantı.
        case link
    }

    public let kind: Kind
    public let range: NSRange

    public init(kind: Kind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

// MARK: - Markdown motoru

/// Notların markdown kurallarını bilen saf metin katmanı.
///
/// Hiçbir arayüz tipine bağlı değil ve tamamen izole (MainActor dışı) çalışır;
/// bu sayede hem editör hem testler hem de peek sayımı aynı kodu kullanır.
nonisolated public enum NoteMarkdown {
    /// İşaretlenmemiş checkbox işareti.
    public static let uncheckedMarker = "- [ ] "

    // NSRegularExpression belgelenmiş biçimde thread-safe'tir; bir kez kurulur.
    private static let linkRegex = try! NSRegularExpression(
        pattern: "\\[[^\\]\\n]*\\]\\([^)\\s]+\\)|https?://[^\\s)\\]]+"
    )
    private static let inlineCodeRegex = try! NSRegularExpression(
        pattern: "`[^`\\n]+`"
    )

    // MARK: Görevler

    /// Nottaki tüm checkbox satırları. Kod bloğu içindeki satırlar sayılmaz —
    /// örnek kod görev değildir.
    public static func tasks(in text: String) -> [NoteTask] {
        var result: [NoteTask] = []
        forEachLine(in: text) { line, lineRange, lineNumber, isInsideCodeBlock in
            guard !isInsideCodeBlock,
                  let parsed = parseCheckbox(line: line, lineRange: lineRange)
            else { return }
            result.append(
                NoteTask(
                    lineNumber: lineNumber,
                    isDone: parsed.isDone,
                    title: parsed.title,
                    markerRange: parsed.markerRange,
                    checkmarkRange: parsed.checkmarkRange,
                    lineRange: lineRange
                )
            )
        }
        return result
    }

    /// Tamamlanmamış görev sayısı. Peek rozetinde bu görünür.
    public static func unfinishedTaskCount(in text: String) -> Int {
        tasks(in: text).count { !$0.isDone }
    }

    /// Verilen konumdaki (UTF-16) görevi bulur — tıklama isabet testi için.
    ///
    /// İsabet alanı işaretin bir karakter sağına taşar: fare tıklaması en yakın
    /// *ekleme noktasına* yuvarlandığı için `]` üzerine yapılan tıklama aksi hâlde
    /// işareti ıskalardı.
    public static func task(atMarkerOffset offset: Int, in text: String) -> NoteTask? {
        tasks(in: text).first {
            NSLocationInRange(
                offset,
                NSRange(location: $0.markerRange.location, length: $0.markerRange.length + 1)
            )
        }
    }

    /// Görevi işaretler / işareti kaldırır.
    public static func setDone(_ done: Bool, for task: NoteTask, in text: String) -> NoteTextEdit {
        NoteTextEdit(
            range: task.checkmarkRange,
            replacement: done ? "x" : " ",
            selection: NSRange(location: task.checkmarkRange.location + 1, length: 0)
        )
    }

    // MARK: Checkbox'a çevirme (⌘↩)

    /// Seçimdeki satır(lar)ı checkbox'a çevirir; hepsi zaten checkbox'sa geri alır.
    ///
    /// - `matchcut planı` → `- [ ] matchcut planı`
    /// - `- madde` → `- [ ] madde`
    /// - `- [ ] madde` → `madde`
    ///
    /// Seçim boşsa yalnız imlecin bulunduğu satır dönüşür ve imleç göreli
    /// konumunu korur.
    public static func toggleCheckboxConversion(in text: String, selection: NSRange) -> NoteTextEdit? {
        let ns = text as NSString
        let location = min(max(selection.location, 0), ns.length)
        let length = min(max(selection.length, 0), ns.length - location)
        let safeSelection = NSRange(location: location, length: length)
        let block = ns.lineRange(for: safeSelection)
        // Satır sonu karakterini düzenlemenin dışında tut.
        var contentRange = block
        while contentRange.length > 0 {
            let last = ns.character(at: contentRange.location + contentRange.length - 1)
            guard last == 0x0A || last == 0x0D else { break }
            contentRange.length -= 1
        }

        let body = ns.substring(with: contentRange)
        let lines = body.isEmpty ? [""] : body.components(separatedBy: "\n")
        let allAreCheckboxes = lines.allSatisfy { isCheckboxLine($0) }

        let converted = lines.map { line in
            allAreCheckboxes ? removingCheckbox(from: line) : addingCheckbox(to: line)
        }
        let replacement = converted.joined(separator: "\n")
        guard replacement != body else { return nil }

        let selectionAfterEdit: NSRange
        if safeSelection.length == 0 {
            let firstDelta = (converted[0] as NSString).length - (lines[0] as NSString).length
            let caret = min(max(safeSelection.location + firstDelta, contentRange.location), contentRange.location + (replacement as NSString).length)
            selectionAfterEdit = NSRange(location: caret, length: 0)
        } else {
            selectionAfterEdit = NSRange(location: contentRange.location, length: (replacement as NSString).length)
        }

        return NoteTextEdit(range: contentRange, replacement: replacement, selection: selectionAfterEdit)
    }

    /// Satır bir checkbox mı?
    public static func isCheckboxLine(_ line: String) -> Bool {
        parseCheckbox(line: line, lineRange: NSRange(location: 0, length: (line as NSString).length)) != nil
    }

    /// Satıra checkbox işareti ekler; madde imi varsa onu tekrarlamaz, satır
    /// zaten checkbox ise olduğu gibi bırakır (karışık seçimde ikinci işaret çıkmasın).
    public static func addingCheckbox(to line: String) -> String {
        guard !isCheckboxLine(line) else { return line }
        let ns = line as NSString
        let indentLength = indentLength(of: ns)
        let indent = ns.substring(to: indentLength)
        var rest = ns.substring(from: indentLength)
        for bullet in ["- ", "* ", "+ "] where rest.hasPrefix(bullet) {
            rest = String(rest.dropFirst(bullet.count))
            break
        }
        return indent + uncheckedMarker + rest
    }

    /// Satırdaki checkbox işaretini kaldırır; işaret yoksa satır aynen döner.
    public static func removingCheckbox(from line: String) -> String {
        let ns = line as NSString
        guard let parsed = parseCheckbox(line: line, lineRange: NSRange(location: 0, length: ns.length))
        else { return line }
        return ns.substring(to: indentLength(of: ns)) + parsed.title
    }

    // MARK: Vurgulama

    /// Editörde boyanacak tüm aralıklar. Tek geçişte satır satır üretilir.
    public static func highlights(in text: String) -> [NoteHighlight] {
        var result: [NoteHighlight] = []

        forEachLine(in: text) { line, lineRange, _, isInsideCodeBlock in
            let lineNS = line as NSString
            let indent = indentLength(of: lineNS)
            let trimmed = lineNS.substring(from: indent)

            if trimmed.hasPrefix("```") {
                result.append(NoteHighlight(kind: .codeFence, range: lineRange))
                return
            }
            if isInsideCodeBlock {
                result.append(NoteHighlight(kind: .codeBlock, range: lineRange))
                return
            }

            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }
                let level = min(hashes.count, 6)
                if level <= 6, trimmed.dropFirst(level).first == " " || trimmed.count == level {
                    let markerLength = level + (trimmed.count == level ? 0 : 1)
                    result.append(
                        NoteHighlight(
                            kind: .headingMarker,
                            range: NSRange(location: lineRange.location + indent, length: markerLength)
                        )
                    )
                    let bodyLocation = lineRange.location + indent + markerLength
                    let bodyLength = max(lineRange.location + lineRange.length - bodyLocation, 0)
                    if bodyLength > 0 {
                        result.append(
                            NoteHighlight(
                                kind: .heading(level: level),
                                range: NSRange(location: bodyLocation, length: bodyLength)
                            )
                        )
                    }
                    return
                }
            }

            if let parsed = parseCheckbox(line: line, lineRange: lineRange) {
                result.append(NoteHighlight(kind: .checkbox(done: parsed.isDone), range: parsed.markerRange))
                if parsed.isDone {
                    let titleLocation = parsed.markerRange.location + parsed.markerRange.length
                    let titleLength = max(lineRange.location + lineRange.length - titleLocation, 0)
                    if titleLength > 0 {
                        result.append(
                            NoteHighlight(
                                kind: .doneTaskTitle,
                                range: NSRange(location: titleLocation, length: titleLength)
                            )
                        )
                    }
                }
            }

            for match in inlineCodeRegex.matches(in: text, range: lineRange) {
                result.append(NoteHighlight(kind: .inlineCode, range: match.range))
            }
            for match in linkRegex.matches(in: text, range: lineRange) {
                result.append(NoteHighlight(kind: .link, range: match.range))
            }
        }
        return result
    }

    // MARK: Yardımcılar

    private struct ParsedCheckbox {
        let isDone: Bool
        let title: String
        let markerRange: NSRange
        let checkmarkRange: NSRange
    }

    /// `- [ ] metin` / `* [x] metin` biçimini çözer. Girinti serbesttir.
    private static func parseCheckbox(line: String, lineRange: NSRange) -> ParsedCheckbox? {
        let ns = line as NSString
        let indent = indentLength(of: ns)
        let rest = ns.substring(from: indent)
        guard rest.count >= 4 else { return nil }

        let bullets = ["- ", "* ", "+ "]
        guard let bullet = bullets.first(where: { rest.hasPrefix($0) }) else { return nil }
        let afterBullet = rest.dropFirst(bullet.count)
        guard afterBullet.first == "[" else { return nil }

        let markSymbol = afterBullet.dropFirst().first
        guard let markSymbol, markSymbol == " " || markSymbol == "x" || markSymbol == "X" else { return nil }
        let afterMark = afterBullet.dropFirst(2)
        guard afterMark.first == "]" else { return nil }

        var title = String(afterMark.dropFirst())
        if title.hasPrefix(" ") { title.removeFirst() }

        let markerLocation = lineRange.location + indent
        let markerLength = bullet.count + 3 // "- " + "[x]"
        let checkmarkLocation = markerLocation + bullet.count + 1

        return ParsedCheckbox(
            isDone: markSymbol != " ",
            title: title,
            markerRange: NSRange(location: markerLocation, length: markerLength),
            checkmarkRange: NSRange(location: checkmarkLocation, length: 1)
        )
    }

    /// Satır başındaki boşluk/tab sayısı (UTF-16).
    private static func indentLength(of line: NSString) -> Int {
        var index = 0
        while index < line.length {
            let character = line.character(at: index)
            guard character == 0x20 || character == 0x09 else { break }
            index += 1
        }
        return index
    }

    /// Satırları, kod bloğu durumunu takip ederek dolaşır.
    private static func forEachLine(
        in text: String,
        body: (_ line: String, _ lineRange: NSRange, _ lineNumber: Int, _ isInsideCodeBlock: Bool) -> Void
    ) {
        let ns = text as NSString
        var lineNumber = 0
        var insideCodeBlock = false
        var location = 0

        while location <= ns.length {
            let enclosing = ns.lineRange(for: NSRange(location: location, length: 0))
            var contentRange = enclosing
            while contentRange.length > 0 {
                let last = ns.character(at: contentRange.location + contentRange.length - 1)
                guard last == 0x0A || last == 0x0D else { break }
                contentRange.length -= 1
            }
            let line = ns.substring(with: contentRange)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            body(line, contentRange, lineNumber, insideCodeBlock)

            if trimmed.hasPrefix("```") { insideCodeBlock.toggle() }

            lineNumber += 1
            if enclosing.length == 0 { break }
            location = enclosing.location + enclosing.length
            if location == ns.length { break }
        }
    }
}

// MARK: - Çakışma çözümü

/// Not dosyası Edgelark dışında değiştiğinde ne olacağını belirler.
///
/// Kural: **disk kazanır**, ama kullanıcının yazılmamış metni asla silinmez —
/// çakışma varsa diskteki metnin altına kurtarma başlığıyla eklenir.
nonisolated public enum NoteMerge {
    /// Kurtarılan metnin altına eklendiği başlık.
    public static let rescueHeading = String(localized: "## Rescued by Edgelark")

    /// Yeniden yükleme sonucunda ne yapılacağı.
    public enum Resolution: Sendable, Equatable {
        /// Disk ve editör aynı — yapılacak bir şey yok.
        case unchanged
        /// Editörde yazılmamış değişiklik yok; diskteki metin gösterilir.
        case useDisk(String)
        /// Disk değişmemiş, yalnız editörde değişiklik var; yerel metin korunur.
        case keepLocal
        /// İkisi de değişmiş: disk kazanır, yerel metin kurtarma başlığıyla eklenir.
        case merged(String)
    }

    /// - Parameters:
    ///   - base: En son diske yazılan / diskten okunan metin (referans nokta).
    ///   - disk: Dosyanın şu anki hâli.
    ///   - local: Editördeki metin.
    public static func resolve(base: String, disk: String, local: String) -> Resolution {
        if disk == local { return .unchanged }
        if local == base { return .useDisk(disk) }
        if disk == base { return .keepLocal }
        return .merged(merge(disk: disk, rescuing: local))
    }

    /// Diskteki metne, kurtarılan yerel metni başlıkla ekler.
    public static func merge(disk: String, rescuing local: String) -> String {
        let rescued = local.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rescued.isEmpty else { return disk }

        var result = disk
        while result.hasSuffix("\n") { result.removeLast() }
        if result.isEmpty { return "\(rescueHeading)\n\n\(rescued)\n" }
        return "\(result)\n\n\(rescueHeading)\n\n\(rescued)\n"
    }
}
