import Foundation

// MARK: - Claude Code'un gönderdiği istek

/// Claude Code'un `PermissionRequest` kancasına stdin'den verdiği JSON.
///
/// Belge: https://code.claude.com/docs/en/hooks — "PermissionRequest". Kanca,
/// Claude Code kullanıcıya izin sorusu soracağı anda çalışır (her araç
/// çağrısında değil). Yanıt vermezsek veya süre dolarsa terminaldeki normal soru
/// çıkar; Perch'in susması hiçbir şeyi kilitlemez.
nonisolated public struct PermissionRequestPayload: Decodable, Equatable, Sendable {
    public let sessionID: String
    public let cwd: String?
    public let toolName: String
    public let toolInput: JSONValue
    public let toolUseID: String?
    public let permissionMode: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
        case cwd
        case toolName = "tool_name"
        case toolInput = "tool_input"
        case toolUseID = "tool_use_id"
        case permissionMode = "permission_mode"
    }

    public init(
        sessionID: String,
        cwd: String?,
        toolName: String,
        toolInput: JSONValue,
        toolUseID: String? = nil,
        permissionMode: String? = nil
    ) {
        self.sessionID = sessionID
        self.cwd = cwd
        self.toolName = toolName
        self.toolInput = toolInput
        self.toolUseID = toolUseID
        self.permissionMode = permissionMode
    }
}

// MARK: - Karar

/// Kullanıcının bir izin isteğine verdiği yanıt.
nonisolated public enum ApprovalDecision: Equatable, Sendable {
    /// İzin ver.
    case allow
    /// Reddet.
    case deny
    /// Perch karar vermez; Claude Code soruyu terminalde sorar.
    case passToTerminal

    /// Kancanın stdout'una yazılacak JSON.
    ///
    /// `passToTerminal` boş nesnedir: belgeye göre karar içermeyen yanıt
    /// normal izin diyaloğunu açar.
    public var responseBody: Data {
        let object: [String: Any]
        switch self {
        case .allow:
            object = Self.output(["behavior": "allow"])
        case .deny:
            object = Self.output(["behavior": "deny", "message": "Kullanıcı Perch'ten reddetti."])
        case .passToTerminal:
            object = [:]
        }
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    private static func output(_ decision: [String: Any]) -> [String: Any] {
        ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
    }
}

// MARK: - Panelde gösterilen istek

/// Bir izin isteğinin panelde gösterilecek hâli: ne, nerede, ne kadar riskli ve
/// "bu oturumda hep izin ver" denirse neyi kapsar.
nonisolated public struct ApprovalRequest: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let payload: PermissionRequestPayload
    public let receivedAt: Date
    /// Satır başlığı: "Bash", "Düzenle", "Web'den al"…
    public let title: String
    /// Ana ayrıntı — komutun kendisi, dosya yolu, adres. Tek blok, eşaralıklı.
    public let detail: String
    /// İkincil satır: açıklama, satır sayısı, sunucu.
    public let note: String?
    /// Neden dikkat istediği; `nil` ise sıradan.
    public let risk: String?
    /// "Bu oturumda hep izin ver"in kapsamı; `nil` ise o seçenek sunulmaz.
    public let scope: AllowScope?

    public init(payload: PermissionRequestPayload, id: UUID = UUID(), receivedAt: Date = .now) {
        self.id = id
        self.payload = payload
        self.receivedAt = receivedAt
        let summary = ApprovalSummary.make(for: payload)
        title = summary.title
        detail = summary.detail
        note = summary.note
        risk = ApprovalRisk.reason(for: payload)
        scope = risk == nil ? AllowScope.make(for: payload) : nil
    }

    /// İsteğin geldiği projenin adı (çalışma dizininin son bileşeni).
    public var projectName: String? {
        payload.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
    }
}

// MARK: - Özet

/// Araç girdisinden insanın bir bakışta okuyacağı özet.
nonisolated enum ApprovalSummary {
    struct Content: Equatable {
        let title: String
        let detail: String
        let note: String?
    }

    static func make(for payload: PermissionRequestPayload) -> Content {
        let input = payload.toolInput
        let relative = { (path: String) in Self.relative(path, to: payload.cwd) }
        switch payload.toolName {
        case "Bash":
            let command = input["command"]?.stringValue ?? ""
            return Content(title: "Komut çalıştır", detail: Self.clip(command, lines: 4), note: input["description"]?.stringValue)
        case "Edit":
            let path = input["file_path"]?.stringValue ?? "?"
            let removed = Self.lineCount(input["old_string"]?.stringValue)
            let added = Self.lineCount(input["new_string"]?.stringValue)
            return Content(title: "Dosya düzenle", detail: relative(path), note: "+\(added) −\(removed) satır")
        case "MultiEdit":
            let path = input["file_path"]?.stringValue ?? "?"
            let count: Int
            if case .array(let edits) = input["edits"] { count = edits.count } else { count = 0 }
            return Content(title: "Dosya düzenle", detail: relative(path), note: "\(count) değişiklik")
        case "Write":
            let path = input["file_path"]?.stringValue ?? "?"
            return Content(title: "Dosya yaz", detail: relative(path), note: "\(Self.lineCount(input["content"]?.stringValue)) satır")
        case "NotebookEdit":
            let path = input["notebook_path"]?.stringValue ?? "?"
            return Content(title: "Not defteri düzenle", detail: relative(path), note: nil)
        case "Read":
            return Content(title: "Dosya oku", detail: relative(input["file_path"]?.stringValue ?? "?"), note: nil)
        case "Glob", "Grep":
            let pattern = input["pattern"]?.stringValue ?? "?"
            return Content(title: "Dosyalarda ara", detail: pattern, note: input["path"]?.stringValue.map(relative))
        case "WebFetch":
            let url = input["url"]?.stringValue ?? "?"
            return Content(title: "Web'den al", detail: url, note: input["prompt"]?.stringValue.map { Self.clip($0, lines: 1) })
        case "WebSearch":
            return Content(title: "Web'de ara", detail: input["query"]?.stringValue ?? "?", note: nil)
        case "Task", "Agent":
            return Content(title: "Alt agent başlat", detail: input["description"]?.stringValue ?? "", note: input["subagent_type"]?.stringValue)
        case "ExitPlanMode":
            return Content(title: "Planı onayla", detail: Self.clip(input["plan"]?.stringValue ?? "", lines: 5), note: nil)
        default:
            if payload.toolName.hasPrefix("mcp__") {
                let parts = payload.toolName.split(separator: "_", omittingEmptySubsequences: true)
                // mcp__sunucu__araç → ["mcp", "sunucu", "araç"] (çift alt çizgi boş parçaları düşer)
                let server = parts.count > 1 ? String(parts[1]) : "MCP"
                let tool = parts.count > 2 ? parts[2...].joined(separator: "_") : payload.toolName
                return Content(title: "MCP · \(server)", detail: tool, note: Self.compact(input))
            }
            return Content(title: payload.toolName, detail: Self.compact(input) ?? "", note: nil)
        }
    }

    /// Proje içindeki yolu kısaltır: "/…/perch/Sources/X.swift" → "Sources/X.swift".
    static func relative(_ path: String, to cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return path }
        let root = cwd.hasSuffix("/") ? cwd : cwd + "/"
        return path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path
    }

    static func lineCount(_ text: String?) -> Int {
        guard let text, !text.isEmpty else { return 0 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    /// İlk `lines` satır; fazlası "…" ile kesilir.
    static func clip(_ text: String, lines: Int) -> String {
        let all = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
        let head = all.prefix(lines).joined(separator: "\n")
        return all.count > lines ? head + "\n…" : head
    }

    /// Bilinmeyen araçlar için girdinin tek satırlık JSON'u.
    static func compact(_ value: JSONValue) -> String? {
        guard let data = try? JSONEncoder.sorted.encode(value), var text = String(data: data, encoding: .utf8) else { return nil }
        if text == "{}" { return nil }
        if text.count > 160 { text = String(text.prefix(160)) + "…" }
        return text
    }
}

private extension JSONEncoder {
    nonisolated static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

// MARK: - Risk

/// Kullanıcının iki kez bakması gereken istekler. Bunlar kırmızıyla işaretlenir
/// ve "hep izin ver" sunulmaz; yine de karar kullanıcınındır.
nonisolated enum ApprovalRisk {
    /// (desen, gerekçe). Düzenli ifadeler büyük/küçük harfe duyarsız aranır.
    private static let bashPatterns: [(String, String)] = [
        (#"\brm\s+(-[a-z]*[rf][a-z]*|--recursive|--force)\b"#, "dosyaları kalıcı olarak siler"),
        (#"\bsudo\b"#, "yönetici yetkisiyle çalışır"),
        (#"\bgit\s+push\b[^\n]*(--force\b|--force-with-lease\b|\s-f\b)"#, "uzak dalın geçmişini ezer"),
        (#"\bgit\s+reset\s+--hard\b"#, "kaydedilmemiş değişiklikleri siler"),
        (#"\bgit\s+clean\s+-[a-z]*f"#, "izlenmeyen dosyaları siler"),
        (#"\bgit\s+(checkout|restore)\s+(--\s+)?\.(\s|$)"#, "kaydedilmemiş değişiklikleri siler"),
        (#"\b(curl|wget)\b[^\n|]*\|\s*(sudo\s+)?(sh|bash|zsh)\b"#, "internetten indirdiği betiği çalıştırır"),
        (#"\b(mkfs|diskutil\s+erase|dd\s+if=)"#, "diski yazar"),
        (#"\bch(mod|own)\s+-R\b"#, "izinleri toplu değiştirir"),
        (#"\b(killall|pkill)\b"#, "süreçleri sonlandırır"),
        (#"\blaunchctl\s+(unload|remove|bootout)\b"#, "sistem servislerini kapatır"),
        (#"\bdefaults\s+delete\b"#, "uygulama ayarlarını siler"),
        (#">\s*/dev/(disk|rdisk)"#, "diske doğrudan yazar"),
    ]

    static func reason(for payload: PermissionRequestPayload) -> String? {
        switch payload.toolName {
        case "Bash":
            let command = payload.toolInput["command"]?.stringValue ?? ""
            for (pattern, reason) in bashPatterns
            where command.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                return reason
            }
            return nil
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            let path = payload.toolInput["file_path"]?.stringValue ?? payload.toolInput["notebook_path"]?.stringValue
            guard let path, let cwd = payload.cwd, !cwd.isEmpty else { return nil }
            let root = cwd.hasSuffix("/") ? cwd : cwd + "/"
            return path.hasPrefix(root) ? nil : "proje dışındaki bir dosyaya yazar"
        default:
            return nil
        }
    }
}

// MARK: - "Bu oturumda hep izin ver"

/// "Hep izin ver"in neyi kapsadığı. Kapsam Perch'te tutulur ve yalnız o
/// oturumun sonraki isteklerine uygulanır; Claude Code ayarlarına yazılmaz.
nonisolated public struct AllowScope: Equatable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Aynı iki kelimeyle başlayan tek parça komutlar ("npm test", "git status").
        case commandPrefix(String)
        /// Proje içindeki dosya düzenlemeleri.
        case projectEdits
        /// Aynı alan adına web istekleri.
        case host(String)
        /// Aynı araç (MCP araçları, okuma/arama).
        case tool(String)
    }

    public let kind: Kind
    /// Düğmede gösterilen kapsam: "npm test", "proje içi düzenlemeler"…
    public let label: String

    static let editTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit"]
    /// Kapsamı hiç olmayan araçlar: her seferinde ayrıca sorulmalı.
    static let neverScoped: Set<String> = ["ExitPlanMode", "Task", "Agent"]

    static func make(for payload: PermissionRequestPayload) -> AllowScope? {
        let tool = payload.toolName
        if neverScoped.contains(tool) { return nil }
        if tool == "Bash" {
            guard let command = payload.toolInput["command"]?.stringValue,
                  let prefix = commandPrefix(command) else { return nil }
            return AllowScope(kind: .commandPrefix(prefix), label: "\(prefix) …")
        }
        if editTools.contains(tool) {
            return AllowScope(kind: .projectEdits, label: "proje içi düzenlemeler")
        }
        if tool == "WebFetch" {
            guard let host = payload.toolInput["url"]?.stringValue.flatMap({ URL(string: $0)?.host }) else { return nil }
            return AllowScope(kind: .host(host), label: host)
        }
        return AllowScope(kind: .tool(tool), label: ApprovalSummary.make(for: payload).title)
    }

    /// Bu kapsam verilen isteği de karşılıyor mu?
    func covers(_ payload: PermissionRequestPayload) -> Bool {
        guard ApprovalRisk.reason(for: payload) == nil else { return false }
        switch kind {
        case .commandPrefix(let prefix):
            guard payload.toolName == "Bash",
                  let command = payload.toolInput["command"]?.stringValue,
                  !Self.isCompound(command) else { return false }
            let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed == prefix || trimmed.hasPrefix(prefix + " ")
        case .projectEdits:
            return Self.editTools.contains(payload.toolName)
        case .host(let host):
            return payload.toolName == "WebFetch"
                && payload.toolInput["url"]?.stringValue.flatMap({ URL(string: $0)?.host }) == host
        case .tool(let name):
            return payload.toolName == name
        }
    }

    /// Komutun ilk iki kelimesi; ikinci kelime bayrak ya da yolsa yalnız ilki.
    /// Birleşik komutlarda (`&&`, `|`, `;`, `$(`) kapsam verilmez: "npm test &&
    /// rm -rf" önekle eşleşmesin.
    static func commandPrefix(_ command: String) -> String? {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isCompound(trimmed) else { return nil }
        let words = trimmed.split(separator: " ", omittingEmptySubsequences: true)
        guard let first = words.first else { return nil }
        if words.count > 1, let second = words.dropFirst().first,
           !second.hasPrefix("-"), !second.contains("/"), !second.contains("=") {
            return "\(first) \(second)"
        }
        return String(first)
    }

    static func isCompound(_ command: String) -> Bool {
        let markers = ["&&", "||", ";", "|", "`", "$(", ">", "<", "\n"]
        return markers.contains { command.contains($0) }
    }
}
