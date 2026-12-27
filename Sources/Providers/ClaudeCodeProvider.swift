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
/// Beklenmedik türde gelen bir alanı yutan okuma yardımcıları.
///
/// Transcript ve rollout şemaları satıcının; bir alanın türü değişirse Edgelark'ın
/// o satırı komple atmaması gerekir. `JSONValue` bunu doğası gereği yapıyordu,
/// dar yapılar için elle sağlanır.
nonisolated private extension KeyedDecodingContainer {
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }

    /// Sayı; metin ya da kesirli gelse de elden geldiğince okunur.
    func lenientInt(_ key: Key) -> Int? {
        if let value = (try? decodeIfPresent(Int.self, forKey: key)) ?? nil { return value }
        if let value = (try? decodeIfPresent(Double.self, forKey: key)) ?? nil { return Int(value) }
        return nil
    }
}

nonisolated public enum ClaudeCodeParsing {

    /// Claude Code'un hesap genelindeki oturum penceresi: 5 saat.
    public static let sessionWindow: TimeInterval = 5 * 60 * 60

    /// Tek bir `sessions/<pid>.json` dosyasını çözer.
    public static func sessionRecord(from data: Data) throws -> ClaudeSessionRecord {
        try JSONDecoder().decode(ClaudeSessionRecord.self, from: data)
    }

    /// Oturum kaydını Edgelark'ın oturum modeline çevirir.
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

    /// Transcript satırının Edgelark'ın ilgilendiği alanları.
    ///
    /// Neden `JSONValue` değil: `JSONValue` satırdaki **her** değeri Swift
    /// nesnesine çevirir — mesaj içeriği, araç girdi/çıktıları, kilobaytlarca
    /// metin dâhil — ve her değer için Bool → Double → String → Array → Object
    /// sırayla deneyip hata fırlatır. Uzun bir Claude Code oturumunda bu, yoklama
    /// başına saniyelerce CPU demekti (örnekleme: `JSONValue.init(from:)` tüm
    /// süreçte baskın semboldü). Bu yapı yalnız gereken alanları nesneye çevirir;
    /// gerisi ayrıştırılır ama bellekte inşa edilmez.
    ///
    /// Şeması bilinen alanlar burada; hız sınırı satırının şeması bilinmediği için
    /// o **tek** satır türünde hâlâ `JSONValue`'ya düşülür (bkz. `digest`).
    fileprivate struct TranscriptLine: Decodable {
        struct Message: Decodable {
            struct Usage: Decodable {
                let inputTokens: Int?
                let outputTokens: Int?
                let cacheCreationInputTokens: Int?
                let cacheReadInputTokens: Int?

                enum CodingKeys: String, CodingKey {
                    case inputTokens = "input_tokens"
                    case outputTokens = "output_tokens"
                    case cacheCreationInputTokens = "cache_creation_input_tokens"
                    case cacheReadInputTokens = "cache_read_input_tokens"
                }

                init(from decoder: any Decoder) throws {
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    inputTokens = container.lenientInt(.inputTokens)
                    outputTokens = container.lenientInt(.outputTokens)
                    cacheCreationInputTokens = container.lenientInt(.cacheCreationInputTokens)
                    cacheReadInputTokens = container.lenientInt(.cacheReadInputTokens)
                }
            }

            enum CodingKeys: String, CodingKey { case usage }

            let usage: Usage?

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                usage = container.lenient(Usage.self, .usage)
            }
        }

        enum CodingKeys: String, CodingKey {
            case type, subtype, cwd, gitBranch, timestamp, aiTitle, message
        }

        let type: String?
        let subtype: String?
        let cwd: String?
        let gitBranch: String?
        let timestamp: String?
        let aiTitle: String?
        let message: Message?

        /// Alan alan hoşgörülü: beklenmedik türde gelen **bir** alan satırın
        /// tamamını düşürmemeli. Transcript şeması Edgelark'ın denetiminde değil ve
        /// eski davranış da böyleydi (`JSONValue` okunamayan alanı sessizce
        /// yutuyordu). Kök nesne değilse yine bozuk sayılır — `container(keyedBy:)`
        /// orada fırlatır.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            type = container.lenient(String.self, .type)
            subtype = container.lenient(String.self, .subtype)
            cwd = container.lenient(String.self, .cwd)
            gitBranch = container.lenient(String.self, .gitBranch)
            timestamp = container.lenient(String.self, .timestamp)
            aiTitle = container.lenient(String.self, .aiTitle)
            message = container.lenient(Message.self, .message)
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
                  let parsed = try? decoder.decode(TranscriptLine.self, from: data)
            else {
                digest.malformedLineCount += 1
                continue
            }

            if let cwd = parsed.cwd, digest.cwd == nil { digest.cwd = cwd }
            if let branch = parsed.gitBranch, digest.gitBranch == nil {
                digest.gitBranch = branch
            }

            let timestamp = parsed.timestamp.flatMap(ProviderIO.parseISO8601(_:))
            if let timestamp {
                digest.lastActivityAt = max(digest.lastActivityAt ?? timestamp, timestamp)
            }

            switch parsed.type {
            case "assistant":
                guard let timestamp, let usage = parsed.message?.usage else { continue }
                digest.entries.append(
                    TranscriptEntry(timestamp: timestamp, tokens: tokenTotals(from: usage))
                )

            case "ai-title":
                if let title = parsed.aiTitle, !title.isEmpty {
                    digest.aiTitle = title
                }

            case "system":
                // Hız sınırı satırının şeması bilinmiyor; yalnız burada, yani
                // binde bir gelen satırda, tam ağaca düşülür.
                guard parsed.subtype == "api_error",
                      let root = try? decoder.decode(JSONValue.self, from: data),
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

    /// Ayrıştırılmış `message.usage`'dan token sayaçlarını okur.
    fileprivate static func tokenTotals(from usage: TranscriptLine.Message.Usage) -> TokenTotals {
        TokenTotals(
            input: usage.inputTokens ?? 0,
            output: usage.outputTokens ?? 0,
            cacheCreation: usage.cacheCreationInputTokens ?? 0,
            cacheRead: usage.cacheReadInputTokens ?? 0
        )
    }

    /// `message.usage` nesnesinden token sayaçlarını okur (genel JSON yolu).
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

/// Claude Code kullanımı: **kota Anthropic'in ucundan, oturumlar `~/.claude/`'dan.**
///
/// İki kaynak, iki sadakat:
/// - `official` verilmişse limitler `GET /api/oauth/usage`'dan gelir (keychain'deki
///   OAuth belirteciyle) → `.official`. Bu Claude Code'un kendi `/usage`
///   ekranının gösterdiği sayının aynısıdır.
/// - `official` yoksa ya da erişilemiyorsa yerel oturum kayıtlarından türetilir
///   → `.derived`. Anthropic bu dosyaların şemasını yayımlamıyor ve hiçbiri
///   hesap kotasını içermiyor; **kullanıcı bir token bütçesi tanımlamadıkça
///   oran üretilmez** — pencere gösterilir, halka boş kalır.
///
/// Ağ yokken son resmî okuma `stale(since:)` ile korunur. `PLAN.md` bölüm 7:
/// uydurma sayı asla.
/// Dosya başına özet önbelleği.
///
/// Transcript dosyalarına yalnız sonuna yazılır. Boyut ve değişiklik tarihi
/// aynıysa içerik de aynıdır, dolayısıyla özeti yeniden hesaplamak boşa iştir.
/// Önbelleksiz her yoklamada **on iki dosya** baştan okunup ayrıştırılıyordu;
/// oysa yoklamalar arasında yalnız aktif oturumun dosyası büyüyor.
///
/// Hesap kilidin dışında yapılır: iki iş parçacığı aynı dosyayı aynı anda
/// hesaplarsa sonuç aynı olur, kilidi ayrıştırma boyunca tutmaya değmez.
nonisolated public final class FileDigestCache<Digest>: @unchecked Sendable {
    public init() {}

    private struct Stamp: Equatable {
        let size: Int
        let modified: Date
    }

    private let lock = NSLock()
    private var entries: [String: (stamp: Stamp, digest: Digest)] = [:]

    /// Dosya değişmediyse saklanan özeti verir, değiştiyse `compute` ile yeniler.
    public func digest(
        for url: URL,
        size: Int,
        modified: Date,
        compute: () -> Digest
    ) -> Digest {
        let stamp = Stamp(size: size, modified: modified)
        let path = url.path
        lock.lock()
        let cached = entries[path]
        lock.unlock()
        if let cached, cached.stamp == stamp { return cached.digest }

        let fresh = compute()
        lock.lock()
        entries[path] = (stamp, fresh)
        lock.unlock()
        return fresh
    }

    /// Artık aday olmayan dosyaların kaydını düşürür; önbellek eski oturumlarla şişmesin.
    public func prune(keeping paths: Set<String>) {
        lock.lock()
        entries = entries.filter { paths.contains($0.key) }
        lock.unlock()
    }

    /// Testler için: her şeyi unut.
    public func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}

/// Claude transcript özetlerinin önbelleği.
public typealias TranscriptDigestCache = FileDigestCache<TranscriptDigest>

// Jenerik bir tipte `static let` saklanamıyor; paylaşılan örnekler dosya
// kapsamında durur, `.shared` yalnız onların üstündeki okunur bir kılıf.
nonisolated(unsafe) private let sharedTranscriptDigestCache = FileDigestCache<TranscriptDigest>()

nonisolated public extension FileDigestCache where Digest == TranscriptDigest {
    /// Uygulama genelinde paylaşılan örnek.
    static var shared: FileDigestCache<TranscriptDigest> { sharedTranscriptDigestCache }
}

nonisolated public struct ClaudeCodeProvider: UsageProvider, KeychainPromptGranting {
    public static let id = ProviderID.claudeCode
    public let displayName = "Claude Code"
    /// Resmî kaynak yapılandırılmışsa `.official`; her görüntü kendi sadakatini
    /// ayrıca taşır (resmî uca ulaşılamadığında türetilmişe düşer).
    public var fidelity: Fidelity { official == nil ? .derived : .official }

    /// `~/.claude` kökü.
    public let root: URL
    /// Kullanıcının elle girdiği 5 saatlik token bütçesi. `nil` ise oran üretilmez.
    public let tokenBudget: Int?
    /// Biten oturumlar listede bu süre boyunca kalır (bildirim ve "bitti" rozeti için).
    public let finishedRetention: TimeInterval
    /// Resmî kota kaynağı; `nil` ise yalnız yerel türetim (testlerin varsayılanı —
    /// gerçek keychain'e ve ağa yalnız ``ClaudeOfficialQuota/live(configDirectory:)``
    /// verilince dokunulur).
    public let official: ClaudeOfficialQuota?
    /// Test edilebilirlik için referans an sağlayıcısı.
    private let clock: @Sendable () -> Date
    /// Dosya başına özet önbelleği. Sınıf olduğu için struct kopyaları aynı
    /// önbelleği paylaşır; anahtar yol + boyut + tarih olduğundan paylaşmak güvenli.
    public let digestCache: TranscriptDigestCache

    public init(
        root: URL = EdgelarkPaths.home.appendingPathComponent(".claude", isDirectory: true),
        tokenBudget: Int? = ProviderDefaults.claudeTokenBudget,
        finishedRetention: TimeInterval = 30 * 60,
        official: ClaudeOfficialQuota? = nil,
        clock: @escaping @Sendable () -> Date = { .now },
        digestCache: TranscriptDigestCache = .shared
    ) {
        self.root = root
        self.tokenBudget = tokenBudget
        self.finishedRetention = finishedRetention
        self.official = official
        self.clock = clock
        self.digestCache = digestCache
    }

    public func allowKeychainPrompt() {
        official?.credentials.allowPrompt()
    }

    public var isKeychainPromptPending: Bool {
        official?.credentials.isPromptPending ?? false
    }

    /// `@concurrent`: bu iş global havuzda koşmalı.
    ///
    /// İmza `nonisolated async`'ti ama Swift 6.2'de nonisolated async fonksiyon
    /// **çağıranın** yürütücüsünde koşuyor; `UsageStore` MainActor olduğu için
    /// transcript okuma ve ayrıştırma ana iş parçacığında yapılıyordu ve arayüz
    /// kasıyordu (örnekleme: `JSONValue.init(from:)` ana iş parçacığında baskın).
    @concurrent
    public func fetch() async throws -> ProviderSnapshot {
        try await fetch(trigger: .scheduled)
    }

    /// `.localChange`: oturum dosyaları değişti; resmî kota yakın zamanda
    /// okunduysa yeniden kullanılır, yalnız yerel kayıtlar okunur.
    @concurrent
    public func fetch(trigger: FetchTrigger) async throws -> ProviderSnapshot {
        let now = clock()
        guard FileManager.default.fileExists(atPath: root.path) else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: String(localized: "Claude Code isn't installed. Run `claude` once."),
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

        let enriched = enrich(sessions: sessions, withHistory: history)
        let digest = readRecentTranscripts(now: now)
        let derived = derivedLimits(from: digest, now: now)
        let policyNotice = readPolicyLimits()?.monitoringNotice.flatMap { $0.isEmpty ? nil : $0 }

        func snapshot(
            fidelity: Fidelity,
            status: ProviderStatus,
            limits: [UsageLimit],
            note: String?,
            authHint: String? = nil
        ) -> ProviderSnapshot {
            let joined = [note, policyNotice].compactMap { $0 }.joined(separator: " · ")
            return ProviderSnapshot(
                providerID: Self.id,
                fidelity: fidelity,
                status: status,
                limits: limits,
                sessions: enriched,
                capturedAt: now,
                note: joined.isEmpty ? nil : joined,
                authHint: authHint
            )
        }

        guard let official else {
            return snapshot(fidelity: .derived, status: .ok, limits: derived.limits, note: derived.note)
        }
        try Task.checkCancellation()

        let reuse = trigger == .localChange ? OfficialQuotaMemory.localChangeReuseWindow : nil
        switch try await official.read(now: now, reusingWithin: reuse) {
        case .fresh(let reading):
            return snapshot(
                fidelity: .official,
                status: .ok,
                limits: reading.limits,
                note: reading.plan.map { String(localized: "Plan: \($0)") }
            )
        case .needsAuth(let hint):
            // Oturumlar yereldir ve giriş gerektirmez; pencere türetilmiş olarak
            // kalır, oran yoktur. Eylem metni ne yapılacağını söyler.
            return snapshot(fidelity: .derived, status: .needsAuth, limits: derived.limits, note: nil, authHint: hint)
        case .unavailable(let reason):
            if let last = official.memory.last {
                return snapshot(fidelity: .official, status: .stale(since: last.capturedAt), limits: last.limits, note: reason)
            }
            return snapshot(fidelity: .derived, status: .error(reason), limits: derived.limits, note: derived.note)
        case .notApplicable(let reason):
            return snapshot(fidelity: .derived, status: .ok, limits: derived.limits, note: [reason, derived.note].compactMap { $0 }.joined(separator: " · "))
        }
    }

    /// Yerel kayıtlardan türetilen pencere: resmî kaynak yokken ana yol, varken
    /// yalnız yedek. Oran ancak bütçe tanımlıysa ya da satıcı "sınırdasın"
    /// dediyse üretilir.
    private func derivedLimits(from digest: TranscriptDigest, now: Date) -> (limits: [UsageLimit], note: String?) {
        let blocks = ClaudeCodeParsing.blocks(from: digest.entries)
        let currentBlock = blocks.last.flatMap { $0.isActive(at: now) ? $0 : nil }

        var note: String?
        var limits: [UsageLimit] = []

        if let hit = digest.rateLimitHit, hit.observedAt > now.addingTimeInterval(-ClaudeCodeParsing.sessionWindow) {
            // Satıcı bize doğrudan "sınırdasın" dedi — bu gerçek bir ölçümdür.
            limits.append(
                UsageLimit(
                    id: "5h",
                    label: String(localized: "5-hour window"),
                    consumption: Consumption(ratio: 1, basis: .vendorReported),
                    window: LimitWindow(
                        kind: .rolling5Hours,
                        duration: ClaudeCodeParsing.sessionWindow,
                        startedAt: currentBlock?.startedAt,
                        resetsAt: hit.resetsAt ?? currentBlock?.endsAt
                    )
                )
            )
            note = hit.message ?? String(localized: "Hit the rate limit")
        } else if let currentBlock {
            let used = currentBlock.tokens.total
            let consumption: Consumption? = tokenBudget.map { budget in
                Consumption(
                    ratio: budget > 0 ? Double(used) / Double(budget) : 0,
                    basis: .tokenBudget(used: used, limit: budget)
                )
            }
            if consumption == nil {
                note = String(localized: "Anthropic doesn't publish the quota locally. ")
                    + String(localized: "Set a 5-hour token budget in Settings to see a ratio.")
            }
            limits.append(
                UsageLimit(
                    id: "5h",
                    label: String(localized: "5-hour window"),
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
            note = String(localized: "No model calls in the last 5 hours.")
            limits.append(
                UsageLimit(
                    id: "5h",
                    label: String(localized: "5-hour window"),
                    consumption: nil,
                    window: LimitWindow(kind: .rolling5Hours, duration: ClaudeCodeParsing.sessionWindow)
                )
            )
        }

        return (limits, note)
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
        let selected = Array(candidates.prefix(12))
        for candidate in selected {
            let size = (try? candidate.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let digest = digestCache.digest(for: candidate.url, size: size, modified: candidate.modified) {
                ClaudeCodeParsing.digest(
                    transcriptLines: ProviderIO.tailLines(of: candidate.url, maxBytes: 1024 * 1024)
                )
            }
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
        digestCache.prune(keeping: Set(selected.map(\.url.path)))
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

// MARK: - Resmî kota

/// Bir resmî kota okumasının sonucu. Hiçbir dalda sayı uydurulmaz.
nonisolated public enum OfficialQuotaOutcome: Sendable {
    /// Satıcıdan taze okuma.
    case fresh(OfficialQuotaMemory.Reading)
    /// Kimlik bilgisi yok/geçersiz/erişilemez; `hint` eyleme dönük Türkçe metin.
    case needsAuth(hint: String)
    /// Kimlik bilgisi var ama uca ulaşılamadı (ağ, 5xx, hız sınırı beklemesi,
    /// geçici keychain durumu). Son okuma varsa **eski** olarak gösterilir.
    case unavailable(reason: String)
    /// Resmî kaynak bu hesap için geçerli değil (ör. Codex API anahtarı modunda
    /// ChatGPT kotası yoktur); yerel türetim ana yoldur, hata değildir.
    case notApplicable(reason: String)
}

/// Keychain'deki OAuth belirteci + `/api/oauth/usage` = Anthropic'in kendi sayısı.
///
/// `ClaudeCodeProvider` durum tutmaz; bu yapının içindeki `credentials` ve
/// `memory` referans tipleridir ve yoklamalar arasında yaşar.
nonisolated public struct ClaudeOfficialQuota: Sendable {
    public let credentials: ClaudeCredentialStore
    public let client: ClaudeOAuthUsageClient
    public let memory: OfficialQuotaMemory

    /// Belirteç 401/403 aldığında ve yeniden okuma da işe yaramadığında.
    public static let rejectedHint = String(localized: "Anthropic rejected the token: run `claude` in a terminal to sign in again.")

    public init(
        credentials: ClaudeCredentialStore,
        client: ClaudeOAuthUsageClient = ClaudeOAuthUsageClient(),
        memory: OfficialQuotaMemory = OfficialQuotaMemory()
    ) {
        self.credentials = credentials
        self.client = client
        self.memory = memory
    }

    /// Uygulamanın gerçek kaynağı: giriş anahtar zinciri + Anthropic ucu.
    /// Testler bunu **kullanmaz**; sahte keychain ve `URLProtocol` verir.
    public static func live(configDirectory: URL) -> ClaudeOfficialQuota {
        ClaudeOfficialQuota(
            credentials: ClaudeCredentialStore(
                services: ClaudeCredentialParsing.keychainServices(forConfigDirectory: configDirectory)
            )
        )
    }

    /// Tek bir okuma.
    ///
    /// - 401/403: önbellek unutulur, keychain **bir kez** yeniden okunur (Claude Code
    ///   belirteci az önce yenilemiş olabilir); yine reddedilirse `needsAuth`.
    /// - 429: bekleme kaydedilir ve `ProviderError.rateLimited` fırlatılır — mağaza
    ///   geri çekilir; bekleme dolana kadar sonraki okumalar uca gitmez.
    /// - Ağ/5xx: `unavailable` — son okuma eski olarak gösterilir.
    /// - `reusingWithin` verilmişse ve son deneme o kadar yeniyse ne keychain'e
    ///   ne uca gidilir; aynı sonuç döner (dosya izleyicisi yoklamaları).
    public func read(now: Date, reusingWithin maxAge: TimeInterval? = nil) async throws -> OfficialQuotaOutcome {
        if let until = memory.pausedUntil(at: now) {
            return .unavailable(
                reason: String(localized: "Anthropic rate limit — retrying after \(until.formatted(date: .omitted, time: .shortened))")
            )
        }
        if let maxAge, let recent = memory.recentOutcome(within: maxAge, now: now) {
            return recent
        }
        let outcome = try await readFromSource(now: now)
        memory.recordOutcome(outcome, at: now)
        return outcome
    }

    private func readFromSource(now: Date) async throws -> OfficialQuotaOutcome {
        let first: ClaudeCredentials
        switch loadCredentials() {
        case .loaded(let value): first = value
        case .failed(let outcome): return outcome
        }

        do {
            return .fresh(try await fetchReading(with: first, now: now))
        } catch QuotaEndpointError.unauthorized {
            // Süresi dolmamış bir belirteç reddedildi: başka hesaba giriş
            // yapılmış ya da belirteç az önce döndürülmüş olabilir.
            credentials.forget()
            let second: ClaudeCredentials
            switch loadCredentials() {
            case .loaded(let value): second = value
            case .failed(let outcome): return outcome
            }
            guard second.accessToken != first.accessToken else {
                return .needsAuth(hint: Self.rejectedHint)
            }
            do {
                return .fresh(try await fetchReading(with: second, now: now))
            } catch QuotaEndpointError.unauthorized {
                return .needsAuth(hint: Self.rejectedHint)
            } catch QuotaEndpointError.rateLimited(let retryAfter) {
                throw ProviderError.rateLimited(until: memory.pause(retryAfter: retryAfter, now: now))
            } catch let error as QuotaEndpointError {
                return .unavailable(reason: error.localizedDescription)
            }
        } catch QuotaEndpointError.rateLimited(let retryAfter) {
            throw ProviderError.rateLimited(until: memory.pause(retryAfter: retryAfter, now: now))
        } catch let error as QuotaEndpointError {
            return .unavailable(reason: error.localizedDescription)
        }
    }

    private enum CredentialLoad {
        case loaded(ClaudeCredentials)
        case failed(OfficialQuotaOutcome)
    }

    private func loadCredentials() -> CredentialLoad {
        do {
            return .loaded(try credentials.load())
        } catch let error as ClaudeCredentialError {
            return .failed(error.isTransient ? .unavailable(reason: error.authHint) : .needsAuth(hint: error.authHint))
        } catch {
            return .failed(.needsAuth(hint: ClaudeCredentialError.malformed.authHint))
        }
    }

    private func fetchReading(with credentials: ClaudeCredentials, now: Date) async throws -> OfficialQuotaMemory.Reading {
        let limits = try await client.fetchLimits(accessToken: credentials.accessToken, now: now)
        let reading = OfficialQuotaMemory.Reading(
            limits: limits,
            plan: credentials.subscriptionType,
            capturedAt: now
        )
        memory.remember(reading)
        return reading
    }
}
