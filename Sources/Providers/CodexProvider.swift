import Foundation

// MARK: - Diskteki şemalar
//
// Bu makinedeki gerçek dosyalardan çıkarıldı (Codex CLI 0.153.4):
//
//   ~/.codex/auth.json          — {"auth_mode":"chatgpt","OPENAI_API_KEY":null,"tokens":{…}}
//   ~/.codex/session_index.jsonl— {"id":"01a0…","thread_name":"…","updated_at":"…Z"}
//   ~/.codex/sessions/YYYY/MM/DD/rollout-<iso>-<uuid>.jsonl
//
// Rollout satır türleri: session_meta · turn_context · response_item ·
// token_usage_record · world_state · compacted · event_msg.
// `event_msg` içindeki `payload.type` değerleri: token_count, task_started,
// task_complete, item_completed, thread_settings_applied.
//
// `token_count` satırı OpenAI'ın **kendi yanıtından** gelen hız sınırını taşır:
//   "rate_limits":{"limit_id":"codex","primary":{"used_percent":87.0,
//     "window_minutes":300,"resets_at":1789269580},
//     "secondary":{"used_percent":29.0,"window_minutes":10080,"resets_at":1789828068},
//     "credits":{"has_credits":false,"unlimited":false,"balance":"0"}}

/// Codex'in bir hız sınırı penceresi.
nonisolated public struct CodexRateWindow: Hashable, Sendable {
    /// Satıcının bildirdiği tüketim yüzdesi (0...100).
    public var usedPercent: Double
    /// Pencere uzunluğu (dakika): 300 = 5 saat, 10080 = hafta.
    public var windowMinutes: Int
    /// Sıfırlanma anı (epoch saniye).
    public var resetsAt: Date?

    public init(usedPercent: Double, windowMinutes: Int, resetsAt: Date? = nil) {
        self.usedPercent = usedPercent
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
    }
}

/// `payload.rate_limits` bloğunun tamamı.
nonisolated public struct CodexRateLimits: Hashable, Sendable {
    public var limitID: String?
    public var primary: CodexRateWindow?
    public var secondary: CodexRateWindow?
    /// `credits.unlimited` — sınırsız hesaplarda oran gösterilmez.
    public var creditsUnlimited: Bool
    /// Bu okumanın alındığı an (satırın `timestamp`'i).
    public var observedAt: Date

    public init(
        limitID: String? = nil,
        primary: CodexRateWindow? = nil,
        secondary: CodexRateWindow? = nil,
        creditsUnlimited: Bool = false,
        observedAt: Date
    ) {
        self.limitID = limitID
        self.primary = primary
        self.secondary = secondary
        self.creditsUnlimited = creditsUnlimited
        self.observedAt = observedAt
    }
}

/// Tek bir rollout dosyasının özeti.
nonisolated public struct CodexRolloutDigest: Hashable, Sendable {
    public var sessionID: String?
    public var threadID: String?
    public var cwd: String?
    /// `Codex Desktop`, `codex_cli_rs` gibi.
    public var originator: String?
    public var startedAt: Date?
    public var lastActivityAt: Date?
    /// En son görülen hız sınırı bloğu.
    public var rateLimits: CodexRateLimits?
    /// Başlayan ama bitmeyen görev sayısı — 0'dan büyükse iş uçuyor demektir.
    public var openTaskCount: Int = 0
    public var malformedLineCount: Int = 0

    public init() {}
}

// MARK: - Ayrıştırma

/// Codex rollout dosyalarının saf ayrıştırıcıları.
nonisolated public enum CodexParsing {

    /// Bir rollout (JSONL) dosyasının satırlarını özetler.
    public static func digest(rolloutLines lines: [String]) -> CodexRolloutDigest {
        var digest = CodexRolloutDigest()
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

            let timestamp = root["timestamp"]?.stringValue.flatMap(ProviderIO.parseISO8601(_:))
            if let timestamp {
                digest.lastActivityAt = max(digest.lastActivityAt ?? timestamp, timestamp)
            }
            let payload = root["payload"]

            switch root["type"]?.stringValue {
            case "session_meta":
                digest.sessionID = payload?["session_id"]?.stringValue ?? digest.sessionID
                digest.threadID = payload?["id"]?.stringValue ?? digest.threadID
                digest.cwd = payload?["cwd"]?.stringValue ?? digest.cwd
                digest.originator = payload?["originator"]?.stringValue ?? digest.originator
                if digest.startedAt == nil {
                    digest.startedAt = payload?["timestamp"]?.stringValue
                        .flatMap(ProviderIO.parseISO8601(_:)) ?? timestamp
                }

            case "event_msg":
                switch payload?["type"]?.stringValue {
                case "token_count":
                    guard let rateLimits = payload?["rate_limits"], !rateLimits.isNull else { continue }
                    digest.rateLimits = self.rateLimits(
                        from: rateLimits,
                        observedAt: timestamp ?? digest.lastActivityAt ?? .now
                    )
                case "task_started":
                    digest.openTaskCount += 1
                case "task_complete":
                    digest.openTaskCount = max(0, digest.openTaskCount - 1)
                default:
                    continue
                }

            default:
                continue
            }
        }
        return digest
    }

    /// `rate_limits` nesnesini çözer.
    public static func rateLimits(from node: JSONValue, observedAt: Date) -> CodexRateLimits {
        CodexRateLimits(
            limitID: node["limit_id"]?.stringValue,
            primary: node["primary"].flatMap(rateWindow(from:)),
            secondary: node["secondary"].flatMap(rateWindow(from:)),
            creditsUnlimited: {
                if case .bool(let value) = node["credits"]?["unlimited"] ?? .null { return value }
                return false
            }(),
            observedAt: observedAt
        )
    }

    private static func rateWindow(from node: JSONValue) -> CodexRateWindow? {
        guard case .object = node,
              let usedPercent = node["used_percent"]?.doubleValue
        else { return nil }
        return CodexRateWindow(
            usedPercent: usedPercent,
            windowMinutes: Int(node["window_minutes"]?.doubleValue ?? 0),
            resetsAt: node["resets_at"]?.doubleValue.flatMap(ProviderIO.dateFromEpochSeconds(_:))
        )
    }

    /// Hız sınırı bloğunu Edgelark limit satırlarına çevirir.
    public static func limits(from rateLimits: CodexRateLimits) -> [UsageLimit] {
        var result: [UsageLimit] = []
        if let primary = rateLimits.primary {
            result.append(limit(id: "primary", window: primary, unlimited: rateLimits.creditsUnlimited))
        }
        if let secondary = rateLimits.secondary {
            result.append(limit(id: "secondary", window: secondary, unlimited: rateLimits.creditsUnlimited))
        }
        return result
    }

    private static func limit(id: String, window: CodexRateWindow, unlimited: Bool) -> UsageLimit {
        let kind = LimitWindowKind.from(windowMinutes: window.windowMinutes)
        return UsageLimit(
            id: id,
            label: kind == .unknown ? String(localized: "\(window.windowMinutes)-minute window") : kind.localizedName,
            consumption: unlimited ? nil : Consumption(ratio: window.usedPercent / 100, basis: .vendorReported),
            window: LimitWindow(
                kind: kind,
                duration: TimeInterval(window.windowMinutes) * 60,
                startedAt: window.resetsAt.map { $0.addingTimeInterval(-TimeInterval(window.windowMinutes) * 60) },
                resetsAt: window.resetsAt
            ),
            isUnlimited: unlimited
        )
    }

    /// `session_index.jsonl` — iş parçacığı kimliği → insan okunur ad.
    public static func threadNames(indexLines lines: [String]) -> [String: String] {
        var names: [String: String] = [:]
        let decoder = JSONDecoder()
        for line in lines {
            guard let data = line.data(using: .utf8),
                  let root = try? decoder.decode(JSONValue.self, from: data),
                  let id = root["id"]?.stringValue,
                  let name = root["thread_name"]?.stringValue, !name.isEmpty
            else { continue }
            names[id] = name
        }
        return names
    }

    /// `originator` alanından öne alınacak GUI uygulamasını çözer.
    public static func hostBundleID(forOriginator originator: String?) -> String? {
        guard let originator else { return nil }
        return originator.localizedCaseInsensitiveContains("desktop") ? "com.openai.codex" : nil
    }

    /// Bir rollout özetinden oturum durumunu çıkarır.
    ///
    /// - Parameters:
    ///   - modified: dosyanın son değişiklik zamanı — süreç canlılığının vekili.
    ///   - activeHorizon: bu kadar süredir dokunulmayan dosya artık koşmuyor sayılır.
    ///   - idleHorizon: bu kadar süredir dokunulmayan oturum bitmiş sayılır.
    public static func sessionState(
        digest: CodexRolloutDigest,
        modified: Date,
        now: Date,
        activeHorizon: TimeInterval = 120,
        idleHorizon: TimeInterval = 20 * 60
    ) -> SessionState {
        let age = now.timeIntervalSince(modified)
        if age > idleHorizon { return .finished }
        if digest.openTaskCount > 0, age <= activeHorizon { return .running }
        return .waitingForInput
    }
}

// MARK: - Sağlayıcı

/// Codex kullanımı: **kota ChatGPT ucundan canlı, oturumlar `~/.codex/` rollout'larından.**
///
/// - `official` verilmişse limitler `GET /wham/usage`'dan gelir (`auth.json`
///   belirteciyle) → `.official`. Codex çalışmasa da sayı günceldir.
/// - `official` yoksa, API anahtarı modundaysa ya da uca ulaşılamıyorsa rollout
///   kayıtlarındaki `rate_limits` bloğu okunur → `.derived`. Yüzdeler yine
///   OpenAI'ındır ama diske düşmüş bir kopyadır; eskiyse **eski** işaretlenir.
/// Codex rollout özetlerinin önbelleği.
public typealias CodexDigestCache = FileDigestCache<CodexRolloutDigest>

nonisolated(unsafe) private let sharedCodexDigestCache = FileDigestCache<CodexRolloutDigest>()

nonisolated public extension FileDigestCache where Digest == CodexRolloutDigest {
    /// Uygulama genelinde paylaşılan örnek.
    static var shared: FileDigestCache<CodexRolloutDigest> { sharedCodexDigestCache }
}

nonisolated public struct CodexProvider: UsageProvider {
    public static let id = ProviderID.codex
    public let displayName = "Codex"
    public var fidelity: Fidelity { official == nil ? .derived : .official }

    /// `~/.codex` kökü.
    public let root: URL
    /// Hız sınırı okuması bundan eskiyse durum `stale` olur.
    public let stalenessHorizon: TimeInterval
    /// Biten oturumların listede kalma süresi.
    public let finishedRetention: TimeInterval
    /// Resmî kota kaynağı; `nil` ise yalnız rollout (testlerin varsayılanı).
    public let official: CodexOfficialQuota?
    private let clock: @Sendable () -> Date
    /// Rollout başına özet önbelleği. Rollout dosyaları yüz megabaytları bulabiliyor
    /// ve Codex kullanılmadığı sürece hiç değişmiyor; her yoklamada yeniden
    /// ayrıştırmak boşa CPU demekti.
    public let digestCache: CodexDigestCache

    public init(
        root: URL = EdgelarkPaths.home.appendingPathComponent(".codex", isDirectory: true),
        stalenessHorizon: TimeInterval = 30 * 60,
        finishedRetention: TimeInterval = 30 * 60,
        official: CodexOfficialQuota? = nil,
        clock: @escaping @Sendable () -> Date = { .now },
        digestCache: CodexDigestCache = .shared
    ) {
        self.root = root
        self.stalenessHorizon = stalenessHorizon
        self.finishedRetention = finishedRetention
        self.official = official
        self.clock = clock
        self.digestCache = digestCache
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

    /// `.localChange`: rollout dosyaları değişti; resmî kota yakın zamanda
    /// okunduysa yeniden kullanılır, yalnız yerel kayıtlar okunur.
    @concurrent
    public func fetch(trigger: FetchTrigger) async throws -> ProviderSnapshot {
        let now = clock()
        guard FileManager.default.fileExists(atPath: root.path) else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: String(localized: "Codex isn't installed on this Mac."),
                at: now
            )
        }
        guard isAuthenticated() else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: String(localized: "Not signed in to Codex. Run `codex login` in a terminal."),
                at: now
            )
        }

        let names = CodexParsing.threadNames(
            indexLines: ProviderIO.tailLines(
                of: root.appendingPathComponent("session_index.jsonl"),
                maxBytes: 256 * 1024
            )
        )
        try Task.checkCancellation()

        let rollouts = ProviderIO.filesByRecencyRecursive(
            in: root.appendingPathComponent("sessions", isDirectory: true),
            pathExtension: "jsonl",
            limit: 8
        )

        var sessions: [AgentSession] = []
        var newest: CodexRateLimits?

        for rollout in rollouts {
            try Task.checkCancellation()
            let size = (try? rollout.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let digest = digestCache.digest(for: rollout.url, size: size, modified: rollout.modified) {
                let lines = ProviderIO.tailLines(of: rollout.url, maxBytes: 512 * 1024)
                var digest = CodexParsing.digest(rolloutLines: lines)
                // `session_meta` ilk satırdadır; kuyruk okumasında görünmeyebilir.
                if digest.cwd == nil, let head = ProviderIO.firstLine(of: rollout.url) {
                    let headDigest = CodexParsing.digest(rolloutLines: [head])
                    digest.cwd = headDigest.cwd
                    digest.sessionID = digest.sessionID ?? headDigest.sessionID
                    digest.threadID = digest.threadID ?? headDigest.threadID
                    digest.originator = digest.originator ?? headDigest.originator
                    digest.startedAt = digest.startedAt ?? headDigest.startedAt
                }
                return digest
            }

            if let limits = digest.rateLimits,
               limits.observedAt > (newest?.observedAt ?? .distantPast) {
                newest = limits
            }

            let state = CodexParsing.sessionState(digest: digest, modified: rollout.modified, now: now)
            if state == .finished, now.timeIntervalSince(rollout.modified) > finishedRetention { continue }

            let identifier = digest.threadID ?? digest.sessionID
                ?? rollout.url.deletingPathExtension().lastPathComponent
            let title = digest.threadID.flatMap { names[$0] }
                ?? digest.sessionID.flatMap { names[$0] }
                ?? digest.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
                ?? "Codex"

            sessions.append(
                AgentSession(
                    id: identifier,
                    providerID: Self.id,
                    title: title,
                    projectPath: digest.cwd,
                    startedAt: digest.startedAt ?? rollout.modified,
                    updatedAt: digest.lastActivityAt ?? rollout.modified,
                    state: state,
                    hostBundleID: CodexParsing.hostBundleID(forOriginator: digest.originator)
                )
            )
        }
        // Claude tarafındaki gibi: listeden düşen rollout'ların özeti tutulmasın.
        // Budanmadan her yeni Codex oturumu önbellekte bir kayıt daha bırakıyordu.
        digestCache.prune(keeping: Set(rollouts.map(\.url.path)))

        let ordered = sessions.sorted { $0.updatedAt > $1.updatedAt }

        func snapshot(
            fidelity: Fidelity,
            status: ProviderStatus,
            limits: [UsageLimit],
            note: String?,
            authHint: String? = nil
        ) -> ProviderSnapshot {
            ProviderSnapshot(
                providerID: Self.id,
                fidelity: fidelity,
                status: status,
                limits: limits,
                sessions: ordered,
                capturedAt: now,
                note: note,
                authHint: authHint
            )
        }

        /// Rollout kaydından türetilen görüntü — resmî kaynak yokken ana yol,
        /// varken yedek. `prefix` resmî yolun neden kullanılamadığını söyler.
        func derived(status override: ProviderStatus? = nil, prefix: String? = nil, authHint: String? = nil) -> ProviderSnapshot {
            guard let newest else {
                // Hiç kayıt yoksa bu bir hata değil, boş bir başlangıçtır; kayıt
                // var ama `rate_limits` yoksa şema değişmiş olabilir — görünür olsun.
                let fallback: ProviderStatus = rollouts.isEmpty
                    ? .ok
                    : .error(String(localized: "No `rate_limits` in the rollout logs — the schema may have changed."))
                let notes = [prefix, rollouts.isEmpty ? String(localized: "No session logs yet.") : nil].compactMap { $0 }
                return snapshot(
                    fidelity: .derived,
                    status: override ?? fallback,
                    limits: [],
                    note: notes.isEmpty ? nil : notes.joined(separator: " · "),
                    authHint: authHint
                )
            }
            let age = now.timeIntervalSince(newest.observedAt)
            let status: ProviderStatus = override ?? (age > stalenessHorizon ? .stale(since: newest.observedAt) : .ok)
            let notes = [prefix, newest.creditsUnlimited ? String(localized: "The account is reported as unlimited.") : nil].compactMap { $0 }
            return snapshot(
                fidelity: .derived,
                status: status,
                limits: CodexParsing.limits(from: newest),
                note: notes.isEmpty ? nil : notes.joined(separator: " · "),
                authHint: authHint
            )
        }

        guard let official else { return derived() }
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
            return derived(status: .needsAuth, authHint: hint)
        case .unavailable(let reason):
            if let last = official.memory.last {
                return snapshot(fidelity: .official, status: .stale(since: last.capturedAt), limits: last.limits, note: reason)
            }
            // Rollout'taki kopya gerçek bir satıcı sayısıdır: kendi eski/taze
            // durumuyla gösterilir, sebep notta görünür.
            return derived(prefix: String(localized: "Couldn't get the official quota (\(reason))"))
        case .notApplicable(let reason):
            return derived(prefix: reason)
        }
    }

    /// `auth.json` bir oturum ya da API anahtarı taşıyor mu?
    private func isAuthenticated() -> Bool {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("auth.json")),
              let root = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return false }
        if let mode = root["auth_mode"]?.stringValue, !mode.isEmpty { return true }
        if let key = root["OPENAI_API_KEY"]?.stringValue, !key.isEmpty { return true }
        if let token = root["tokens"]?["access_token"]?.stringValue, !token.isEmpty { return true }
        return false
    }
}
