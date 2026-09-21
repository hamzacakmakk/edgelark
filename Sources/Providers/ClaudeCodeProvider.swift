import Foundation

// MARK: - Diskteki şemalar
//
// Aşağıdaki tipler bu makinedeki gerçek dosyalardan çıkarıldı (Claude Code 2.1.276):
//
//   ~/.claude/sessions/<pid>.json          — canlı oturum kaydı (tek satır JSON)
//   ~/.claude/projects/<kodlanmış>/*.jsonl — oturum kaydı, satır başına bir olay
//   ~/.claude/history.jsonl                — kullanıcı istemleri, satır başına biri
//   ~/.claude/policy-limits.json           — kurum politikası (kota **içermez**)
//
// Hiçbiri belgelenmiş bir API değildir; bu yüzden sadakat `.derived`'dır.

/// `~/.claude/sessions/<pid>.json` kaydı.
///
/// Gerçek örnek:
/// ```json
/// {"pid":14147,"sessionId":"1655416b-…","cwd":"/Users/…/github","startedAt":1789988506568,
///  "version":"2.1.276","kind":"interactive","entrypoint":"cli","name":"github-5f",
///  "nameSource":"derived","status":"busy","updatedAt":1789989364744,
///  "statusUpdatedAt":1789989364744}
/// ```
nonisolated public struct ClaudeSessionRecord: Hashable, Codable, Sendable {
    public var pid: Int32
    public var sessionId: String
    public var cwd: String?
    /// Epoch **milisaniye**.
    public var startedAt: Double?
    public var version: String?
    public var kind: String?
    /// `"cli"` veya `"claude-desktop"`.
    public var entrypoint: String?
    public var name: String?
    public var nameSource: String?
    /// Gözlenen değerler: `"busy"`, `"idle"`.
    public var status: String?
    public var updatedAt: Double?
    public var statusUpdatedAt: Double?

    public init(
        pid: Int32,
        sessionId: String,
        cwd: String? = nil,
        startedAt: Double? = nil,
        version: String? = nil,
        kind: String? = nil,
        entrypoint: String? = nil,
        name: String? = nil,
        nameSource: String? = nil,
        status: String? = nil,
        updatedAt: Double? = nil,
        statusUpdatedAt: Double? = nil
    ) {
        self.pid = pid
        self.sessionId = sessionId
        self.cwd = cwd
        self.startedAt = startedAt
        self.version = version
        self.kind = kind
        self.entrypoint = entrypoint
        self.name = name
        self.nameSource = nameSource
        self.status = status
        self.updatedAt = updatedAt
        self.statusUpdatedAt = statusUpdatedAt
    }
}

/// Token sayaçları. Claude Code `message.usage` alanından toplanır.
nonisolated public struct TokenTotals: Hashable, Codable, Sendable {
    public var input: Int = 0
    public var output: Int = 0
    public var cacheCreation: Int = 0
    public var cacheRead: Int = 0

    public init(input: Int = 0, output: Int = 0, cacheCreation: Int = 0, cacheRead: Int = 0) {
        self.input = input
        self.output = output
        self.cacheCreation = cacheCreation
        self.cacheRead = cacheRead
    }

    /// Tüm sayaçların toplamı.
    public var total: Int { input + output + cacheCreation + cacheRead }

    public static func + (lhs: TokenTotals, rhs: TokenTotals) -> TokenTotals {
        TokenTotals(
            input: lhs.input + rhs.input,
            output: lhs.output + rhs.output,
            cacheCreation: lhs.cacheCreation + rhs.cacheCreation,
            cacheRead: lhs.cacheRead + rhs.cacheRead
        )
    }
}

/// Bir oturum kaydından çıkarılmış tek bir model çağrısı.
nonisolated public struct TranscriptEntry: Hashable, Sendable {
    public var timestamp: Date
    public var tokens: TokenTotals

    public init(timestamp: Date, tokens: TokenTotals) {
        self.timestamp = timestamp
        self.tokens = tokens
    }
}

/// Ardışık çağrılardan oluşan bir kullanım bloğu — Claude Code'un 5 saatlik
/// yuvarlanan penceresinin yerel karşılığı.
nonisolated public struct UsageBlock: Hashable, Sendable {
    public var startedAt: Date
    public var endsAt: Date
    public var lastActivityAt: Date
    public var tokens: TokenTotals
    public var entryCount: Int

    /// Blok verilen anda hâlâ açık mı?
    public func isActive(at now: Date = .now) -> Bool { now < endsAt }
}

/// Bir oturum kaydının (veya birkaçının) özeti.
nonisolated public struct TranscriptDigest: Hashable, Sendable {
    public var entries: [TranscriptEntry] = []
    /// `cwd` alanından okunan proje yolu — dizin adını çözmekten daha güvenilir.
    public var cwd: String?
    public var gitBranch: String?
    /// `type:"ai-title"` satırından gelen insan okunur başlık.
    public var aiTitle: String?
    /// En son gözlenen olay anı.
    public var lastActivityAt: Date?
    /// `type:"system"`, `subtype:"api_error"` satırında **dolu** gelen `rateLimits`.
    /// Bu makinede hep `null` geldi; doldurulduğunda 1.0 tüketim anlamına gelir.
    public var rateLimitHit: RateLimitHit?
    /// Çözümlenemeyen satır sayısı — bozuk girdi sessizce atlanır, çökme olmaz.
    public var malformedLineCount: Int = 0

    public init() {}

    /// Gerçek bir hız sınırı çarpması.
    nonisolated public struct RateLimitHit: Hashable, Sendable {
        public var observedAt: Date
        public var resetsAt: Date?
        public var message: String?

        public init(observedAt: Date, resetsAt: Date? = nil, message: String? = nil) {
            self.observedAt = observedAt
            self.resetsAt = resetsAt
            self.message = message
        }
    }
}

/// `~/.claude/policy-limits.json` içeriği.
///
/// **Önemli:** bu dosya kurum politikası taşır, kullanım kotası **taşımaz**.
/// Buradan bir yüzde üretmek uydurma olurdu; yalnız kurulum doğrulaması ve
/// izleme uyarısı için okunur.
nonisolated public struct ClaudePolicyLimits: Hashable, Codable, Sendable {
    public var complianceTaints: [String]?
    public var monitoringNotice: String?

    private enum CodingKeys: String, CodingKey {
        case complianceTaints = "compliance_taints"
        case monitoringNotice = "monitoring_notice"
    }

    public init(complianceTaints: [String]? = nil, monitoringNotice: String? = nil) {
        self.complianceTaints = complianceTaints
        self.monitoringNotice = monitoringNotice
    }
}

// MARK: - Ayrıştırma

/// Claude Code dosyalarının saf ayrıştırıcıları.
///
/// Hepsi `static` ve yan etkisizdir; `Tests/ProviderParsingTests.swift` doğrudan
/// bunları çağırır. Bozuk girdi **asla** çökmez, sayaç olarak raporlanır.
nonisolated public enum ClaudeCodeParsing {

    /// Claude Code'un hesap genelindeki oturum penceresi: 5 saat.
    public static let sessionWindow: TimeInterval = 5 * 60 * 60

    /// Tek bir `sessions/<pid>.json` dosyasını çözer.
    public static func sessionRecord(from data: Data) throws -> ClaudeSessionRecord {
        try JSONDecoder().decode(ClaudeSessionRecord.self, from: data)
    }

    /// Oturum kaydını Perch'in oturum modeline çevirir.
    ///
    /// - Parameters:
    ///   - isAlive: pid hâlâ yaşıyor mu (`kill(pid, 0)`).
    ///   - now: referans an; canlı oturumlarda süre bundan hesaplanır.
    public static func agentSession(
        from record: ClaudeSessionRecord,
        isAlive: Bool,
        now: Date = .now
    ) -> AgentSession {
        let started = record.startedAt.flatMap(ProviderIO.dateFromEpochMilliseconds(_:)) ?? now
        let updatedMilliseconds = record.statusUpdatedAt ?? record.updatedAt
        let updated = updatedMilliseconds.flatMap(ProviderIO.dateFromEpochMilliseconds(_:)) ?? started

        let state: SessionState
        if !isAlive {
            state = .finished
        } else if record.status == "busy" {
            state = .running
        } else {
            // "idle" ve bilinmeyen durumlar: süreç ayakta ama iş yapmıyor.
            state = .waitingForInput
        }

        let fallbackName = record.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        let title = record.name?.isEmpty == false
            ? (record.name ?? "")
            : (fallbackName ?? "Claude Code")

        return AgentSession(
            id: record.sessionId,
            providerID: ProviderID.claudeCode,
            title: title,
            projectPath: record.cwd,
            startedAt: started,
            updatedAt: max(updated, started),
            state: state,
            hostBundleID: hostBundleID(forEntrypoint: record.entrypoint)
        )
    }

    /// `entrypoint` alanından, öne alınacak GUI uygulamasını çözer.
    /// CLI oturumlarının sahibi bir terminaldir ve güvenle tahmin edilemez → `nil`.
    public static func hostBundleID(forEntrypoint entrypoint: String?) -> String? {
        switch entrypoint {
        case "claude-desktop": "com.anthropic.claudefordesktop"
        default: nil
        }
    }

    /// Oturum kaydı satırlarını (JSONL) özetler.
    ///
    /// Tanınan satır türleri: `assistant` (token sayaçları), `ai-title`,
    /// `system`/`api_error` (hız sınırı). Diğerleri sessizce atlanır.
    public static func digest(transcriptLines lines: [String]) -> TranscriptDigest {
        var digest = TranscriptDigest()
        let decoder = JSONDecoder()

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let data = trimmed.data(using: .utf8),
                  let root = try? decoder.decode(JSONValue.self, from: data),
                  case .object = root
            else {
                digest.malformedLineCount += 1
                continue
            }

            if let cwd = root["cwd"]?.stringValue, digest.cwd == nil { digest.cwd = cwd }
            if let branch = root["gitBranch"]?.stringValue, digest.gitBranch == nil {
                digest.gitBranch = branch
            }

            let timestamp = root["timestamp"]?.stringValue.flatMap(ProviderIO.parseISO8601(_:))
            if let timestamp {
                digest.lastActivityAt = max(digest.lastActivityAt ?? timestamp, timestamp)
            }

            switch root["type"]?.stringValue {
            case "assistant":
                guard let timestamp, let usage = root["message"]?["usage"] else { continue }
                digest.entries.append(
                    TranscriptEntry(timestamp: timestamp, tokens: tokenTotals(from: usage))
                )

            case "ai-title":
                if let title = root["aiTitle"]?.stringValue, !title.isEmpty {
                    digest.aiTitle = title
                }

            case "system":
                guard root["subtype"]?.stringValue == "api_error",
                      let error = root["error"],
                      let rateLimits = error["rateLimits"],
                      !rateLimits.isNull
                else { continue }
                // Şema bilinmiyor (bu makinede hep null geldi) — tanıdık
                // anahtarları arayıp bulamazsak yalnız "çarptık" bilgisini tutarız.
                let resetSeconds = rateLimits.firstNumber(
                    forAnyOf: ["resetsAt", "resets_at", "resetAt", "reset_at"]
                )
                let retryAfter = rateLimits.firstNumber(forAnyOf: ["retryAfter", "retry_after"])
                let observedAt = timestamp ?? .now
                var resetsAt = resetSeconds.flatMap(ProviderIO.dateFromEpochSeconds(_:))
                if resetsAt == nil, let retryAfter, retryAfter > 0 {
                    resetsAt = observedAt.addingTimeInterval(retryAfter)
                }
                digest.rateLimitHit = TranscriptDigest.RateLimitHit(
                    observedAt: observedAt,
                    resetsAt: resetsAt,
                    message: error["formatted"]?.stringValue ?? error["message"]?.stringValue
                )

            default:
                continue
            }
        }
        return digest
    }

    /// `message.usage` nesnesinden token sayaçlarını okur.
    public static func tokenTotals(from usage: JSONValue) -> TokenTotals {
        TokenTotals(
            input: Int(usage["input_tokens"]?.doubleValue ?? 0),
            output: Int(usage["output_tokens"]?.doubleValue ?? 0),
            cacheCreation: Int(usage["cache_creation_input_tokens"]?.doubleValue ?? 0),
            cacheRead: Int(usage["cache_read_input_tokens"]?.doubleValue ?? 0)
        )
    }

    /// `~/.claude/history.jsonl` satırlarından proje yolu → son istem anı eşlemesi.
    ///
    /// Gerçek satır: `{"display":"/model","timestamp":1789989915104,
    /// "project":"/Users/…/github","sessionId":"1655416b-…"}`
    public static func lastPromptByProject(historyLines lines: [String]) -> [String: Date] {
        var result: [String: Date] = [:]
        let decoder = JSONDecoder()
        for line in lines {
            guard let data = line.data(using: .utf8),
                  let root = try? decoder.decode(JSONValue.self, from: data),
                  let project = root["project"]?.stringValue,
                  let milliseconds = root["timestamp"]?.doubleValue,
                  let date = ProviderIO.dateFromEpochMilliseconds(milliseconds)
            else { continue }
            result[project] = max(result[project] ?? date, date)
        }
        return result
    }

    /// `policy-limits.json` — kota içermez, yalnız politika.
    public static func policyLimits(from data: Data) -> ClaudePolicyLimits? {
        try? JSONDecoder().decode(ClaudePolicyLimits.self, from: data)
    }

    /// Model çağrılarını 5 saatlik bloklara böler.
    ///
    /// Kural: ilk çağrı bloğu açar (saat başına yuvarlanır); blok başlangıcından
    /// `window` kadar sonra ya da iki çağrı arası `window` kadar boşlukta yeni
    /// blok başlar. Claude Code'un hesap genelindeki oturum penceresi böyle davranır.
    public static func blocks(
        from entries: [TranscriptEntry],
        window: TimeInterval = sessionWindow,
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> [UsageBlock] {
        let sorted = entries.sorted { $0.timestamp < $1.timestamp }
        guard !sorted.isEmpty else { return [] }

        var blocks: [UsageBlock] = []
        var start = floorToHour(sorted[0].timestamp, calendar: calendar)
        var last = sorted[0].timestamp
        var tokens = TokenTotals()
        var count = 0

        func close() {
            blocks.append(
                UsageBlock(
                    startedAt: start,
                    endsAt: start.addingTimeInterval(window),
                    lastActivityAt: last,
                    tokens: tokens,
                    entryCount: count
                )
            )
        }

        for entry in sorted {
            let overflowed = entry.timestamp.timeIntervalSince(start) >= window
            let gapped = entry.timestamp.timeIntervalSince(last) >= window
            if count > 0, overflowed || gapped {
                close()
                start = floorToHour(entry.timestamp, calendar: calendar)
                tokens = TokenTotals()
                count = 0
            }
            tokens = tokens + entry.tokens
            last = entry.timestamp
            count += 1
        }
        close()
        return blocks
    }

    /// Zaman damgasını saat başına yuvarlar (blok sınırlarının kararlı olması için).
    public static func floorToHour(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date {
        var calendar = calendar
        calendar.timeZone = TimeZone(identifier: "UTC") ?? calendar.timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        return calendar.date(from: parts) ?? date
    }

    /// `~/.claude/projects/` altındaki kodlanmış dizin adını proje yoluna çevirmeye
    /// çalışır.
    ///
    /// Kodlama kayıplıdır (`/` ve `.` ikisi de `-` olur:
    /// `…/nabla/.claude/worktrees/x` → `-Users-…-nabla--claude-worktrees-x`), bu
    /// yüzden **yalnız son çare**dir; asıl yol kayıt satırlarındaki `cwd`'den okunur.
    public static func decodeProjectDirectoryName(_ name: String) -> String {
        "/" + name.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            .replacingOccurrences(of: "-", with: "/")
    }
}

// MARK: - Sağlayıcı

/// Claude Code kullanımını `~/.claude/` altındaki yerel dosyalardan okur.
///
/// Sadakat `.derived`: Anthropic bu dosyaların şemasını yayımlamıyor ve hiçbiri
/// hesap kotasını içermiyor. Bu yüzden **kullanıcı bir token bütçesi
/// tanımlamadıkça oran üretilmez** — pencere ve sıfırlanma saati gösterilir,
/// halka boş kalır. `PLAN.md` bölüm 7: uydurma sayı asla.
nonisolated public struct ClaudeCodeProvider: UsageProvider {
    public static let id = ProviderID.claudeCode
    public let displayName = "Claude Code"
    public let fidelity = Fidelity.derived

    /// `~/.claude` kökü.
    public let root: URL
    /// Kullanıcının elle girdiği 5 saatlik token bütçesi. `nil` ise oran üretilmez.
    public let tokenBudget: Int?
    /// Biten oturumlar listede bu süre boyunca kalır (bildirim ve "bitti" rozeti için).
    public let finishedRetention: TimeInterval
    /// Test edilebilirlik için referans an sağlayıcısı.
    private let clock: @Sendable () -> Date

    public init(
        root: URL = PerchPaths.home.appendingPathComponent(".claude", isDirectory: true),
        tokenBudget: Int? = ProviderDefaults.claudeTokenBudget,
        finishedRetention: TimeInterval = 30 * 60,
        clock: @escaping @Sendable () -> Date = { .now }
    ) {
        self.root = root
        self.tokenBudget = tokenBudget
        self.finishedRetention = finishedRetention
        self.clock = clock
    }

    public func fetch() async throws -> ProviderSnapshot {
        let now = clock()
        guard FileManager.default.fileExists(atPath: root.path) else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: "Claude Code kurulu değil. `claude` komutunu bir kez çalıştır.",
                at: now
            )
        }

        let sessions = readSessions(now: now)
        try Task.checkCancellation()

        let history = ClaudeCodeParsing.lastPromptByProject(
            historyLines: ProviderIO.tailLines(
                of: root.appendingPathComponent("history.jsonl"),
                maxBytes: 128 * 1024
            )
        )
        try Task.checkCancellation()

        let digest = readRecentTranscripts(now: now)
        let blocks = ClaudeCodeParsing.blocks(from: digest.entries)
        let currentBlock = blocks.last.flatMap { $0.isActive(at: now) ? $0 : nil }

        var note: String?
        var limits: [UsageLimit] = []

        if let hit = digest.rateLimitHit, hit.observedAt > now.addingTimeInterval(-ClaudeCodeParsing.sessionWindow) {
            // Satıcı bize doğrudan "sınırdasın" dedi — bu gerçek bir ölçümdür.
            limits.append(
                UsageLimit(
                    id: "5h",
                    label: "5 saatlik pencere",
                    consumption: Consumption(ratio: 1, basis: .vendorReported),
                    window: LimitWindow(
                        kind: .rolling5Hours,
                        duration: ClaudeCodeParsing.sessionWindow,
                        startedAt: currentBlock?.startedAt,
                        resetsAt: hit.resetsAt ?? currentBlock?.endsAt
                    )
                )
            )
            note = hit.message ?? "Hız sınırına takıldı"
        } else if let currentBlock {
            let used = currentBlock.tokens.total
            let consumption: Consumption? = tokenBudget.map { budget in
                Consumption(
                    ratio: budget > 0 ? Double(used) / Double(budget) : 0,
                    basis: .tokenBudget(used: used, limit: budget)
                )
            }
            if consumption == nil {
                note = "Kota Anthropic tarafından yerel olarak yayımlanmıyor. "
                    + "Oran için Ayarlar'da 5 saatlik token bütçesi tanımla."
            }
            limits.append(
                UsageLimit(
                    id: "5h",
                    label: "5 saatlik pencere",
                    consumption: consumption,
                    window: LimitWindow(
                        kind: .rolling5Hours,
                        duration: ClaudeCodeParsing.sessionWindow,
                        startedAt: currentBlock.startedAt,
                        resetsAt: currentBlock.endsAt
                    )
                )
            )
        } else {
            note = "Son 5 saatte model çağrısı yok."
            limits.append(
                UsageLimit(
                    id: "5h",
                    label: "5 saatlik pencere",
                    consumption: nil,
                    window: LimitWindow(kind: .rolling5Hours, duration: ClaudeCodeParsing.sessionWindow)
                )
            )
        }

        if let policy = readPolicyLimits(), let notice = policy.monitoringNotice, !notice.isEmpty {
            note = [note, notice].compactMap { $0 }.joined(separator: " · ")
        }

        let enriched = enrich(sessions: sessions, withHistory: history)
        return ProviderSnapshot(
            providerID: Self.id,
            fidelity: fidelity,
            status: .ok,
            limits: limits,
            sessions: enriched,
            capturedAt: now,
            note: note
        )
    }

    // MARK: - Okuma adımları

    /// `sessions/<pid>.json` kayıtlarını okur, pid canlılığına göre durum atar.
    private func readSessions(now: Date) -> [AgentSession] {
        let directory = root.appendingPathComponent("sessions", isDirectory: true)
        let files = ProviderIO.filesByRecency(in: directory, pathExtension: "json")

        var sessions: [AgentSession] = []
        for file in files {
            guard let data = try? Data(contentsOf: file.url),
                  let record = try? ClaudeCodeParsing.sessionRecord(from: data)
            else { continue }
            let alive = ProviderIO.processIsAlive(record.pid)
            let session = ClaudeCodeParsing.agentSession(from: record, isAlive: alive, now: now)
            // Biten oturumlar mezarlığa dönüşmesin: kısa süre görünüp düşerler.
            if session.state == .finished,
               now.timeIntervalSince(session.updatedAt) > finishedRetention {
                continue
            }
            sessions.append(session)
        }
        return sessions.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Son 5 saat + pay içinde dokunulmuş oturum kayıtlarını özetler.
    ///
    /// Kayıtlar 11 MB'a kadar büyüyebildiği için her dosyanın yalnız kuyruğu
    /// okunur; bu, blok başlangıcının gerçekte olduğundan geç görünmesine yol
    /// açabilir — sadakatin `.derived` olmasının bir sebebi de budur.
    private func readRecentTranscripts(now: Date) -> TranscriptDigest {
        let projects = root.appendingPathComponent("projects", isDirectory: true)
        guard let directories = try? FileManager.default.contentsOfDirectory(
            at: projects,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return TranscriptDigest() }

        let horizon = now.addingTimeInterval(-ClaudeCodeParsing.sessionWindow - 60 * 60)
        var candidates: [(url: URL, modified: Date)] = []
        for directory in directories {
            let isDirectory = (try? directory.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            guard isDirectory else { continue }
            candidates += ProviderIO.filesByRecency(in: directory, pathExtension: "jsonl")
                .filter { $0.modified >= horizon }
        }
        candidates.sort { $0.modified > $1.modified }

        var merged = TranscriptDigest()
        for candidate in candidates.prefix(12) {
            let lines = ProviderIO.tailLines(of: candidate.url, maxBytes: 1024 * 1024)
            let digest = ClaudeCodeParsing.digest(transcriptLines: lines)
            merged.entries += digest.entries
            merged.malformedLineCount += digest.malformedLineCount
            if merged.cwd == nil { merged.cwd = digest.cwd }
            if merged.aiTitle == nil { merged.aiTitle = digest.aiTitle }
            if let activity = digest.lastActivityAt {
                merged.lastActivityAt = max(merged.lastActivityAt ?? activity, activity)
            }
            if let hit = digest.rateLimitHit,
               hit.observedAt > (merged.rateLimitHit?.observedAt ?? .distantPast) {
                merged.rateLimitHit = hit
            }
        }
        return merged
    }

    private func readPolicyLimits() -> ClaudePolicyLimits? {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("policy-limits.json")) else {
            return nil
        }
        return ClaudeCodeParsing.policyLimits(from: data)
    }

    /// `history.jsonl`'den gelen son istem anıyla oturum etkinliğini tazeler.
    private func enrich(sessions: [AgentSession], withHistory history: [String: Date]) -> [AgentSession] {
        sessions.map { session in
            guard let path = session.projectPath, let prompt = history[path] else { return session }
            var copy = session
            copy.updatedAt = max(copy.updatedAt, prompt)
            return copy
        }
    }
}
