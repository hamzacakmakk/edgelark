import Foundation

/// Pencere başlığından çıkarılabilen ipuçları.
///
/// Başlıklar çoğunlukla yalnız bir **proje adı** verir, tam yol vermez. Yol
/// verdiklerinde (terminaller, bazı JetBrains sürümleri) bu çok daha güvenilirdir;
/// `ProjectResolver` bu yüzden önce `path`, sonra `projectName` üzerinden gider.
public nonisolated struct TitleHint: Sendable, Equatable {
    /// Başlıkta görünen proje / kök klasör adı.
    public var projectName: String?
    /// Başlıkta görünen dosya yolu (`~` genişletilmemiş olabilir).
    public var path: String?
    /// Başlıkta görünen dosya adı — yalnız günlükleme ve gelecekteki modüller için.
    public var fileName: String?

    public init(projectName: String? = nil, path: String? = nil, fileName: String? = nil) {
        self.projectName = projectName
        self.path = path
        self.fileName = fileName
    }

    /// Hiçbir şey çıkarılamadı.
    public static let empty = TitleHint()

    /// Proje çözümlemesi için kullanılabilir bir şey var mı?
    public var isEmpty: Bool { projectName == nil && path == nil }
}

/// Başlık biçimi ailesi. Her ailenin kendi saf ayrıştırıcısı vardır.
public nonisolated enum EditorFamily: String, Sendable, CaseIterable {
    /// VS Code, Cursor, Windsurf, Antigravity, VSCodium, Trae — hepsi aynı biçim.
    case vsCode
    case xcode
    case jetBrains
    case appleTerminal
    case iTerm
    /// Ghostty, Alacritty, kitty, WezTerm, Warp, Hyper…
    case terminal
    /// Tanınmayan uygulama — başlıktan proje çıkarılmaya çalışılmaz.
    case other

    /// Bu aile bir terminal mi? (Terminaller için çalışma dizini yoklaması yapılır.)
    public var isTerminal: Bool {
        switch self {
        case .appleTerminal, .iTerm, .terminal: true
        case .vsCode, .xcode, .jetBrains, .other: false
        }
    }

    /// Bundle kimliğinden aileyi bulur. Kimlik bilinmiyorsa `.other`.
    public static func from(bundleID: String?) -> EditorFamily {
        guard let raw = bundleID?.lowercased(), !raw.isEmpty else { return .other }

        if raw == "com.apple.dt.xcode" { return .xcode }
        if raw == "com.apple.terminal" { return .appleTerminal }
        if raw == "com.googlecode.iterm2" { return .iTerm }
        if vsCodeBundleIDs.contains(raw) { return .vsCode }
        // Cursor ve benzeri ToDesktop paketli Electron editörleri; kimlikleri
        // sürümle değişen rastgele bir sonek taşır (com.todesktop.230313mzl4w4u92).
        if raw.hasPrefix("com.todesktop.") { return .vsCode }
        if raw.contains("windsurf") || raw.contains("antigravity") || raw.contains("vscodium") {
            return .vsCode
        }
        if raw.hasPrefix("com.jetbrains.") || raw == "com.google.android.studio" { return .jetBrains }
        if terminalBundleIDs.contains(raw) { return .terminal }
        return .other
    }

    private static let vsCodeBundleIDs: Set<String> = [
        "com.microsoft.vscode",
        "com.microsoft.vscodeinsiders",
        "com.microsoft.vscode-insiders",
        "com.microsoft.vscodeexploration",
        "com.visualstudio.code.oss",
        "com.vscodium",
        "com.trae.app",
        "com.google.antigravity",
    ]

    private static let terminalBundleIDs: Set<String> = [
        "com.mitchellh.ghostty",
        "org.alacritty",
        "io.alacritty",
        "net.kovidgoyal.kitty",
        "com.github.wez.wezterm",
        "dev.warp.warp-stable",
        "dev.warp.warp-preview",
        "co.zeit.hyper",
        "org.tabby",
    ]
}

/// Pencere başlığı ayrıştırıcıları.
///
/// Buradaki her fonksiyon **saf**tır: dosya sistemine bakmaz, durum tutmaz, aynı
/// girdiye hep aynı çıktıyı verir. Başlık okuma PLAN.md risk tablosundaki en kırılgan
/// noktadır; bu yüzden her biçim ayrı ayrı ve testle korunur.
public nonisolated enum WindowTitleParser {
    /// Başlığı bundle kimliğine göre doğru ayrıştırıcıya yönlendirir.
    public static func parse(title: String?, bundleID: String?) -> TitleHint {
        guard let title, !title.trimmedWhitespace.isEmpty else { return .empty }
        return parse(title: title, family: .from(bundleID: bundleID))
    }

    /// Aile doğrudan biliniyorsa kullanılan sürüm (testler bunu çağırır).
    public static func parse(title: String, family: EditorFamily) -> TitleHint {
        switch family {
        case .vsCode: parseVSCode(title)
        case .xcode: parseXcode(title)
        case .jetBrains: parseJetBrains(title)
        case .appleTerminal: parseAppleTerminal(title)
        case .iTerm: parseITerm(title)
        case .terminal: parseGenericTerminal(title)
        case .other: .empty
        }
    }

    // MARK: - VS Code ailesi

    /// VS Code / Cursor / Windsurf / Antigravity / VSCodium / Trae.
    ///
    /// Varsayılan macOS biçimi `${dirty}${activeEditorShort} — ${rootName}`:
    /// `● WorkContext.swift — edgelark`. Kullanıcı biçimi değiştirebildiği için
    /// uygulama adı soneki, uzak bağlantı `[SSH: …]` etiketi ve `(Workspace)`
    /// eki temizlenir; kalan son bileşen kök addır.
    public static func parseVSCode(_ title: String) -> TitleHint {
        var text = normalize(title)
        text = stripLeadingMarkers(text)
        text = stripTrailingAppName(text, names: vsCodeAppNames)
        guard !text.isEmpty else { return .empty }

        let parts = splitOnDash(text)
        guard let last = parts.last else { return .empty }

        var hint = TitleHint()
        if parts.count >= 2, looksLikeFile(parts[0]) {
            hint.fileName = parts[0]
        }

        let root = cleanComponent(last)
        guard !root.isEmpty else { return hint }

        if looksLikePath(root) {
            hint.path = root
        } else if parts.count == 1, looksLikeFile(root) {
            // Klasör açılmadan tek dosya açılmış: proje yok.
            hint.fileName = root
        } else if isMeaningful(root), !looksLikeFile(root) || parts.count >= 2 {
            hint.projectName = root
        }
        return hint
    }

    // MARK: - Xcode

    /// Xcode: `ProjeAdı — dosya.swift`. Yalnız proje/workspace açıkken tek bileşen
    /// olur ve `.xcodeproj` / `.xcworkspace` uzantısı taşıyabilir.
    public static func parseXcode(_ title: String) -> TitleHint {
        let text = normalize(title)
        guard !text.isEmpty else { return .empty }

        var parts = splitOnDash(text)
        // Xcode belge durumunu başlığa ekleyebilir.
        parts.removeAll { $0 == "Edited" || $0 == "Değiştirildi" }
        guard let first = parts.first else { return .empty }

        var hint = TitleHint()
        if parts.count >= 2, looksLikeFile(parts[1]) {
            hint.fileName = parts[1]
        }

        if looksLikePath(first) {
            hint.path = first
            return hint
        }

        let stripped = stripContainerExtension(first)
        if stripped != first {
            // `.xcodeproj` / `.xcworkspace` / `.playground` → kesin proje adı.
            hint.projectName = stripped
        } else if looksLikeFile(first) {
            // Tek başına bir dosya penceresi (örn. bir `.swift` dosyası açılmış).
            hint.fileName = first
        } else if isMeaningful(first) {
            hint.projectName = first
        }
        return hint
    }

    // MARK: - JetBrains

    /// IntelliJ / PyCharm / WebStorm / Android Studio: `ProjeAdı – dosya` (kısa tire
    /// değil **en dash**). Eski sürümler kök yolu köşeli parantezle verir:
    /// `edgelark [~/Developer/edgelark] – src/Main.java` — bu biçim en güvenilir olandır.
    public static func parseJetBrains(_ title: String) -> TitleHint {
        var text = normalize(title)
        guard !text.isEmpty else { return .empty }
        // "Welcome to IntelliJ IDEA" gibi karşılama pencereleri.
        if text.lowercased().hasPrefix("welcome to") { return .empty }

        var hint = TitleHint()
        if let bracket = bracketContent(in: text), looksLikePath(bracket) {
            hint.path = bracket
            text = removeBrackets(text)
        }

        let parts = splitOnDash(text)
        guard let first = parts.first, !first.isEmpty else { return hint }

        if looksLikePath(first) {
            hint.path = hint.path ?? first
        } else {
            let name = cleanComponent(first)
            if isMeaningful(name) { hint.projectName = name }
        }

        if parts.count >= 2 {
            let second = parts[1]
            hint.fileName = (second as NSString).lastPathComponent
            // `edgelark – ~/Developer/edgelark/src/Main.java` biçiminde kök yolu türetilebilir.
            if hint.path == nil, looksLikePath(second), let name = hint.projectName {
                hint.path = enclosingPath(of: second, projectName: name)
            }
        }
        return hint
    }

    // MARK: - Terminaller

    /// Terminal.app: `klasör — -zsh — 80×24`. "Yolu göster" seçeneği açıksa
    /// ilk bileşen tam yoldur: `~/Desktop/edgelark — -zsh — 120×30`.
    public static func parseAppleTerminal(_ title: String) -> TitleHint {
        parseTerminalTitle(title, appNames: ["Terminal"])
    }

    /// iTerm2: pencere numarası öneki taşıyabilir (`1. ~/src/edgelark`), kabuk
    /// tümleştirmesiyle `kullanıcı@makine: ~/yol` biçimini kullanır.
    ///
    /// Başlık iTerm'de tamamen kullanıcı yapılandırmasına bağlıdır; bu yüzden
    /// `ProjectResolver` iTerm için başlık boş kalırsa süreç çalışma dizinine düşer.
    public static func parseITerm(_ title: String) -> TitleHint {
        var text = normalize(title)
        // "1. " / "12. " pencere-sekme numarası öneki.
        if let range = text.range(of: #"^\d+\.\s+"#, options: .regularExpression) {
            text.removeSubrange(range)
        }
        return parseTerminalTitle(text, appNames: ["iTerm2", "iTerm"])
    }

    /// Ghostty / Alacritty / kitty / WezTerm / Warp / Hyper.
    ///
    /// Bu terminallerin başlığı tamamen kabuğun yazdığı OSC dizgisidir; biçim
    /// kullanıcıdan kullanıcıya değişir. Ortak paydalar: tam yol, `kullanıcı@makine: yol`,
    /// ya da yalnız klasör adı.
    public static func parseGenericTerminal(_ title: String) -> TitleHint {
        parseTerminalTitle(title, appNames: ["Ghostty", "Alacritty", "kitty", "WezTerm", "Warp", "Hyper", "Tabby"])
    }

    /// Tüm terminallerin ortak ayrıştırıcısı.
    static func parseTerminalTitle(_ title: String, appNames: [String]) -> TitleHint {
        var text = normalize(title)
        text = stripTrailingAppName(text, names: appNames + ["NVIM", "nvim"])
        guard !text.isEmpty else { return .empty }

        // Uygulama adının tek başına kaldığı durum (Alacritty'nin varsayılanı).
        if appNames.contains(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) {
            return .empty
        }

        var hint = TitleHint()

        // `dosya.swift (~/Desktop/edgelark) - NVIM` biçimi: parantez içi yol.
        if let bracket = parenContent(in: text), looksLikePath(bracket) {
            hint.path = bracket
            return hint
        }

        var candidates: [String] = []
        for rawPart in splitOnDash(text) {
            // Kabuk adı eki gibi artıklar burada temizlenir: `~/src/dmv (zsh)`.
            let part = cleanComponent(rawPart)
            // `kullanıcı@makine: ~/yol` ve `edgelark: zsh` biçimleri.
            if let colon = part.range(of: ": ") {
                let left = String(part[part.startIndex..<colon.lowerBound]).trimmedWhitespace
                let right = String(part[colon.upperBound...]).trimmedWhitespace
                if looksLikePath(right) { hint.path = right; return hint }
                if looksLikePath(left) { hint.path = left; return hint }
                if !left.contains("@") { candidates.append(left) }
                candidates.append(right)
                continue
            }
            candidates.append(part)
        }

        for candidate in candidates where looksLikePath(candidate) {
            hint.path = candidate
            return hint
        }

        // Yol yok: kalan ilk anlamlı bileşen çalışma dizininin adıdır.
        for candidate in candidates {
            guard isMeaningful(candidate),
                  !isProcessName(candidate),
                  !isWindowDimensions(candidate),
                  !looksLikeFile(candidate) else { continue }
            hint.projectName = candidate
            return hint
        }
        return hint
    }

    // MARK: - Saf yardımcılar

    /// Görünmez boşlukları normalleştirir, kenar boşluklarını atar.
    static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmedWhitespace
    }

    /// VS Code'un "kaydedilmemiş" işaretleri ve benzerleri.
    static func stripLeadingMarkers(_ text: String) -> String {
        var result = text
        let markers: Set<Character> = ["●", "•", "◉", "⬤", "*", "◆", "○"]
        while let first = result.first, markers.contains(first) || first == " " {
            result.removeFirst()
        }
        return result.trimmedWhitespace
    }

    /// Sondaki uygulama adını (varsa) kaldırır: `… — Visual Studio Code`.
    static func stripTrailingAppName(_ text: String, names: [String]) -> String {
        var result = text
        // Uzun adlar önce denenmeli ("Code - OSS", "Code"den önce).
        for name in names.sorted(by: { $0.count > $1.count }) {
            for separator in dashSeparators {
                let suffix = separator + name
                if result.lowercased().hasSuffix(suffix.lowercased()) {
                    result = String(result.dropLast(suffix.count)).trimmedWhitespace
                }
            }
            if result.lowercased() == name.lowercased() { return "" }
        }
        return result
    }

    /// Başlığı tire ayraçlarından böler. Boş bileşenler atılır.
    static func splitOnDash(_ text: String) -> [String] {
        var parts = [text]
        for separator in dashSeparators {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        return parts.map(\.trimmedWhitespace).filter { !$0.isEmpty }
    }

    /// Köşeli parantez etiketlerini (`[SSH: kutu]`), sondaki `(Workspace)` gibi
    /// ekleri ve artık boşlukları temizler.
    static func cleanComponent(_ text: String) -> String {
        var result = removeBrackets(text)
        for suffix in ["(Workspace)", "(workspace)", "(Administrator)", "(Yönetici)", "(zsh)", "(bash)", "(fish)"] {
            if result.hasSuffix(suffix) {
                result = String(result.dropLast(suffix.count)).trimmedWhitespace
            }
        }
        return result.trimmedWhitespace
    }

    /// `[…]` içeriğini döndürür.
    static func bracketContent(in text: String) -> String? {
        guard let open = text.firstIndex(of: "["),
              let close = text[open...].firstIndex(of: "]"),
              text.index(after: open) < close else { return nil }
        return String(text[text.index(after: open)..<close]).trimmedWhitespace
    }

    /// `(…)` içeriğini döndürür.
    static func parenContent(in text: String) -> String? {
        guard let open = text.firstIndex(of: "("),
              let close = text[open...].firstIndex(of: ")"),
              text.index(after: open) < close else { return nil }
        return String(text[text.index(after: open)..<close]).trimmedWhitespace
    }

    /// `[…]` gruplarını tamamen siler.
    static func removeBrackets(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s*\[[^\]]*\]"#, with: "", options: .regularExpression)
            .trimmedWhitespace
    }

    /// Anlamlı bir ad mı? Yalnız ayraç/noktalama içeren bileşenler (`—`, `-`, `·`)
    /// proje adı olamaz; bozuk başlıklarda bunlar sızmamalı.
    static func isMeaningful(_ text: String) -> Bool {
        text.contains { $0.isLetter || $0.isNumber }
    }

    /// Dosya yolu gibi mi görünüyor?
    public static func looksLikePath(_ text: String) -> Bool {
        text.hasPrefix("~/") || text.hasPrefix("/") || text == "~" || text.hasPrefix("$HOME/")
    }

    /// Uzantılı bir dosya adı gibi mi görünüyor?
    public static func looksLikeFile(_ text: String) -> Bool {
        guard let dot = text.lastIndex(of: "."), dot != text.startIndex else { return false }
        let ext = text[text.index(after: dot)...]
        guard (1...6).contains(ext.count) else { return false }
        return ext.allSatisfy { $0.isLetter || $0.isNumber }
    }

    /// Xcode konteyner uzantılarını atar.
    static func stripContainerExtension(_ text: String) -> String {
        for ext in [".xcodeproj", ".xcworkspace", ".playground", ".swiftpm"] where text.hasSuffix(ext) {
            return String(text.dropLast(ext.count))
        }
        return text
    }

    /// Terminal başlığında görülen süreç adları — proje adı sanılmamalı.
    static func isProcessName(_ text: String) -> Bool {
        processNames.contains(text.lowercased())
    }

    /// `80×24` / `120x30` gibi pencere ölçüsü mü?
    static func isWindowDimensions(_ text: String) -> Bool {
        text.range(of: #"^\d+\s*[×x]\s*\d+$"#, options: .regularExpression) != nil
    }

    /// Dosya yolundan proje kökünü türetir: `~/dev/edgelark/src/a.swift` + `edgelark`
    /// → `~/dev/edgelark`.
    static func enclosingPath(of filePath: String, projectName: String) -> String? {
        if filePath.hasSuffix("/" + projectName) { return filePath }
        guard let range = filePath.range(of: "/" + projectName + "/") else { return nil }
        return String(filePath[filePath.startIndex..<range.lowerBound]) + "/" + projectName
    }

    /// En dash, em dash ve kısa tire — hepsi boşlukla çevrili kullanılır.
    private static let dashSeparators = [" — ", " – ", " -- ", " - "]

    private static let vsCodeAppNames = [
        "Visual Studio Code",
        "Visual Studio Code - Insiders",
        "Code - OSS",
        "VSCodium",
        "Cursor",
        "Windsurf",
        "Antigravity",
        "Trae",
        "Code",
    ]

    private static let processNames: Set<String> = [
        "zsh", "-zsh", "bash", "-bash", "fish", "-fish", "sh", "-sh", "csh", "tcsh", "ksh",
        "login", "tmux", "screen", "ssh", "vim", "nvim", "vi", "emacs", "nano", "less",
        "more", "man", "top", "htop", "btop", "node", "python", "python3", "ruby", "irb",
        "git", "claude", "codex", "docker", "make", "npm", "pnpm", "yarn", "bun", "cargo",
        "swift", "java", "gradle", "watch", "tail",
    ]
}

extension String {
    /// Kenar boşlukları atılmış hali — ayrıştırıcılarda sık kullanıldığı için kısaltma.
    fileprivate nonisolated var trimmedWhitespace: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
