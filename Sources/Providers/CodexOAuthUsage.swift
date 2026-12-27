import Foundation

// MARK: - Uzaktaki şema
//
// Codex CLI'ın `/status` ekranının okuduğu uç (Codenotch `CodexLocalProvider`'da
// doğrulanmış):
//
//   GET https://chatgpt.com/backend-api/wham/usage
//   Authorization: Bearer <auth.json tokens.access_token>
//   ChatGPT-Account-Id: <auth.json tokens.account_id>
//   Accept: application/json
//   Cache-Control: no-cache, no-store
//
// Yanıt:
//   {"plan_type":"plus",
//    "rate_limit":{"allowed":true,"limit_reached":false,
//      "primary_window":  {"used_percent":45.0,"limit_window_seconds":18000,
//                          "reset_after_seconds":3600,"reset_at":1789140954},
//      "secondary_window":{"used_percent":34.0,"limit_window_seconds":604800,
//                          "reset_after_seconds":100000,"reset_at":1789605651}},
//    "additional_rate_limits":[…Spark…],"code_review_rate_limit":{…}}
//
// Rollout JSONL'deki `rate_limits` bloğu bu yanıtın diske düşmüş kopyasıdır;
// oradan okumak Codex çalışmadığında **eski** kalır. Buradan okumak canlıdır:
// sadakat `.official`. `additional_rate_limits` (Spark) ve `code_review_rate_limit`
// halkaya alınmaz — hesap limiti ile karışmasın.

/// `/wham/usage` yanıtının saf ayrıştırıcısı.
nonisolated public enum CodexOAuthParsing {

    /// Ana pencere çifti. Kimlikler rollout yoluyla aynıdır (`primary`/`secondary`)
    /// ki resmî ve türetilmiş okumalar arasında satırlar yer değiştirmesin.
    public static func limits(from data: Data, now: Date) throws -> [UsageLimit] {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data), case .object = root else {
            throw QuotaEndpointError.malformed(String(localized: "`/wham/usage` response isn't a JSON object"))
        }
        guard let rateLimit = root["rate_limit"], case .object = rateLimit else {
            throw QuotaEndpointError.noLimits
        }
        var result: [UsageLimit] = []
        for (id, key) in [("primary", "primary_window"), ("secondary", "secondary_window")] {
            guard let window = rateLimit[key], case .object = window,
                  let usedPercent = window["used_percent"]?.doubleValue
            else { continue } // Bir pencere bozuksa kardeşi gitmesin; sıfır uydurulmaz.
            let seconds = window["limit_window_seconds"]?.doubleValue ?? 0
            let resetsAt = window["reset_at"]?.doubleValue.flatMap(ProviderIO.dateFromEpochSeconds(_:))
                ?? window["reset_after_seconds"]?.doubleValue.map { now.addingTimeInterval($0) }
            result.append(limit(id: id, usedPercent: usedPercent, windowSeconds: seconds, resetsAt: resetsAt))
        }
        guard !result.isEmpty else { throw QuotaEndpointError.noLimits }
        return result
    }

    /// Satıcının bildirdiği plan (`"plus"`, `"pro"`, `"free"` …).
    public static func plan(from data: Data) -> String? {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let plan = root["plan_type"]?.stringValue, !plan.isEmpty
        else { return nil }
        return plan
    }

    /// Tek bir limit satırı. Etiket pencerenin **gerçek** uzunluğundan türetilir:
    /// ücretsiz planlarda ana pencere 5 saat değil 30 gün gelebiliyor.
    public static func limit(id: String, usedPercent: Double, windowSeconds: Double, resetsAt: Date?) -> UsageLimit {
        let minutes = Int((windowSeconds / 60).rounded())
        let kind = minutes > 0 ? LimitWindowKind.from(windowMinutes: minutes) : .unknown
        let label: String
        if kind != .unknown {
            label = kind.localizedName
        } else if minutes > 0 {
            label = String(localized: "\(minutes)-minute window")
        } else {
            label = id == "primary" ? String(localized: "session window") : String(localized: "long window")
        }
        let duration: TimeInterval? = windowSeconds > 0 ? windowSeconds : nil
        return UsageLimit(
            id: id,
            label: label,
            consumption: Consumption(ratio: usedPercent / 100, basis: .vendorReported),
            window: LimitWindow(
                kind: kind,
                duration: duration,
                startedAt: duration.flatMap { length in resetsAt.map { $0.addingTimeInterval(-length) } },
                resetsAt: resetsAt
            )
        )
    }
}

// MARK: - İstemci

/// `/wham/usage` ucunu çağıran ince istemci. MainActor dışında çalışır; test
/// için `protocolClasses` ile taklit edilir, gerçek belirteçle asla çağrılmaz.
nonisolated public struct CodexOAuthUsageClient: Sendable {
    public static let defaultEndpoint = URL(string: "https://chatgpt.com/backend-api/wham/usage")!

    public let endpoint: URL
    private let session: URLSession

    public init(
        configuration: URLSessionConfiguration = .ephemeral,
        endpoint: URL = CodexOAuthUsageClient.defaultEndpoint
    ) {
        self.endpoint = endpoint
        self.session = QuotaEndpoint.makeSession(configuration: configuration)
    }

    /// Kota pencerelerini ve planı okur. Hatalar ``QuotaEndpointError``'dır.
    public func fetch(credentials: CodexCredentials, now: Date = .now) async throws -> (limits: [UsageLimit], plan: String?) {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = QuotaEndpoint.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(credentials.accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")

        let reply = try await QuotaEndpoint.send(request, session: session, now: now)
        return (
            try CodexOAuthParsing.limits(from: reply.data, now: now),
            CodexOAuthParsing.plan(from: reply.data) ?? credentials.planType
        )
    }
}

// MARK: - Resmî kota

/// `auth.json` belirteci + `/wham/usage` = OpenAI'ın kendi sayısı, canlı.
nonisolated public struct CodexOfficialQuota: Sendable {
    public let credentials: CodexCredentialStore
    public let client: CodexOAuthUsageClient
    public let memory: OfficialQuotaMemory

    public static let rejectedHint = String(localized: "OpenAI rejected the token: run `codex login` in a terminal.")

    public init(
        credentials: CodexCredentialStore,
        client: CodexOAuthUsageClient = CodexOAuthUsageClient(),
        memory: OfficialQuotaMemory = OfficialQuotaMemory()
    ) {
        self.credentials = credentials
        self.client = client
        self.memory = memory
    }

    /// Uygulamanın gerçek kaynağı. Testler bunu **kullanmaz**.
    public static func live(root: URL) -> CodexOfficialQuota {
        CodexOfficialQuota(credentials: CodexCredentialStore(authURL: root.appendingPathComponent("auth.json")))
    }

    /// Tek bir okuma. Disiplin ``ClaudeOfficialQuota/read(now:reusingWithin:)`` ile aynı:
    /// 401/403'te dosya bir kez yeniden okunur, 429'da bekleme + fırlatma,
    /// ağ/5xx'te `unavailable`. API anahtarı modunda `notApplicable`.
    public func read(now: Date, reusingWithin maxAge: TimeInterval? = nil) async throws -> OfficialQuotaOutcome {
        if let until = memory.pausedUntil(at: now) {
            return .unavailable(
                reason: String(localized: "OpenAI rate limit — retrying after \(until.formatted(date: .omitted, time: .shortened))")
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
        let first: CodexCredentials
        switch loadCredentials() {
        case .loaded(let value): first = value
        case .failed(let outcome): return outcome
        }

        do {
            return .fresh(try await fetchReading(with: first, now: now))
        } catch QuotaEndpointError.unauthorized {
            credentials.forget()
            let second: CodexCredentials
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
        case loaded(CodexCredentials)
        case failed(OfficialQuotaOutcome)
    }

    private func loadCredentials() -> CredentialLoad {
        do {
            return .loaded(try credentials.load())
        } catch CodexCredentialError.apiKeyOnly {
            return .failed(.notApplicable(reason: String(localized: "API key mode: no ChatGPT quota, reading local logs.")))
        } catch let error as CodexCredentialError {
            return .failed(.needsAuth(hint: error.authHint))
        } catch {
            return .failed(.needsAuth(hint: CodexCredentialError.malformed.authHint))
        }
    }

    private func fetchReading(with credentials: CodexCredentials, now: Date) async throws -> OfficialQuotaMemory.Reading {
        let (limits, plan) = try await client.fetch(credentials: credentials, now: now)
        let reading = OfficialQuotaMemory.Reading(limits: limits, plan: plan, capturedAt: now)
        memory.remember(reading)
        return reading
    }
}
