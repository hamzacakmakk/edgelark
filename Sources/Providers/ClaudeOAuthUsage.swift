import Foundation

// MARK: - Uzaktaki şema
//
// Claude Code'un kendi `/usage` ekranının okuduğu uç (Codenotch'ta doğrulanmış):
//
//   GET https://api.anthropic.com/api/oauth/usage
//   Authorization: Bearer <keychain'deki accessToken>
//   anthropic-beta: oauth-2025-04-20
//
// Yanıt (tercih edilen, ileriye dönük şekil):
//   {"limits":[
//      {"kind":"session",    "percent":42.0,"resets_at":"2026-09-21T15:00:00.000000+00:00"},
//      {"kind":"weekly_all", "percent":18.5,"resets_at":"2026-09-25T09:00:00.000000+00:00"},
//      {"kind":"weekly_opus","percent":3.0, "resets_at":"…",
//       "scope":{"model":{"display_name":"Opus"}}}],
//    "five_hour":{"utilization":42.0,"resets_at":"…"},
//    "seven_day":{"utilization":18.5,"resets_at":"…"}}
//
// `limits[]` yeni türler eklendikçe büyür; `five_hour`/`seven_day` eski
// istemciler için korunur. Bir pencere sıfırlandığı anda `limits`'ten düşer ama
// `five_hour` onu hâlâ taşır — bu yüzden ikisi **birleştirilir**, yalnız biri
// okunmaz.
//
// Sayılar Anthropic'in kendi sayılarıdır: sadakat `.official`. Uç yayımlanmış
// bir API değildir; şema değişirse `malformed` görünür, tahmin üretilmez.

/// `/api/oauth/usage` yanıtının saf ayrıştırıcısı.
nonisolated public enum ClaudeOAuthParsing {

    /// Yanıt gövdesini Edgelark limit satırlarına çevirir. Sıra: oturum, tüm
    /// modeller haftalık, sonra model kapsamlı pencereler.
    public static func limits(from data: Data) throws -> [UsageLimit] {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data), case .object = root else {
            throw QuotaEndpointError.malformed(String(localized: "`/api/oauth/usage` response isn't a JSON object"))
        }

        var result: [UsageLimit] = []
        if case .array(let items)? = root["limits"] {
            for item in items {
                // `kind` ve `percent` okumanın kendisidir; biri yoksa satır atlanır,
                // sıfır uydurulmaz. `scope` yalnız daha iyi bir ad içindir.
                guard let kind = item["kind"]?.stringValue, let percent = item["percent"]?.doubleValue else {
                    continue
                }
                guard !result.contains(where: { $0.id == kind }) else { continue }
                result.append(
                    limit(
                        kind: kind,
                        percent: percent,
                        resetsAt: item["resets_at"]?.stringValue.flatMap(ProviderIO.parseISO8601(_:)),
                        modelDisplayName: item["scope"]?["model"]?["display_name"]?.stringValue
                    )
                )
            }
        }

        func merge(_ node: JSONValue?, as kind: String) {
            guard let node, case .object = node,
                  let utilization = node["utilization"]?.doubleValue,
                  !result.contains(where: { $0.id == kind })
            else { return }
            result.append(
                limit(
                    kind: kind,
                    percent: utilization,
                    resetsAt: node["resets_at"]?.stringValue.flatMap(ProviderIO.parseISO8601(_:)),
                    modelDisplayName: nil
                )
            )
        }
        merge(root["five_hour"], as: "session")
        merge(root["seven_day"], as: "weekly_all")

        guard !result.isEmpty else { throw QuotaEndpointError.noLimits }
        return result.sorted { lhs, rhs in
            let left = rank(lhs.id), right = rank(rhs.id)
            return left == right ? lhs.id < rhs.id : left < right
        }
    }

    /// Tek bir limit satırı. `percent` 0...100 aralığında satıcının yüzdesidir.
    public static func limit(kind: String, percent: Double, resetsAt: Date?, modelDisplayName: String?) -> UsageLimit {
        let windowKind = windowKind(forKind: kind)
        let duration = duration(forKind: kind)
        return UsageLimit(
            id: kind,
            label: label(forKind: kind, modelDisplayName: modelDisplayName),
            consumption: Consumption(ratio: percent / 100, basis: .vendorReported),
            window: LimitWindow(
                kind: windowKind,
                duration: duration,
                startedAt: zip(resetsAt, duration).map { $0.addingTimeInterval(-$1) },
                resetsAt: resetsAt
            )
        )
    }

    /// Panelde gösterilen Türkçe etiket. Model adı yanıtta geliyorsa o kullanılır;
    /// model kapsamlı pencerenin türü her model için `weekly_scoped` gelebilir,
    /// hangi model olduğunu yalnız `scope` söyler.
    public static func label(forKind kind: String, modelDisplayName: String?) -> String {
        let named = modelDisplayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch kind {
        case "session": return LimitWindowKind.rolling5Hours.localizedName
        case "weekly_all": return LimitWindowKind.weekly.localizedName
        case "weekly_opus": return String(localized: "\(named.isEmpty ? "Opus" : named) weekly")
        case "weekly_sonnet": return String(localized: "\(named.isEmpty ? "Sonnet" : named) weekly")
        default: break
        }
        if !named.isEmpty { return String(localized: "\(named) weekly") }
        if kind == "weekly_scoped" || kind == "scoped" { return String(localized: "Model-specific weekly") }
        if kind.hasPrefix("weekly_") {
            return String(localized: "\(String(kind.dropFirst("weekly_".count)).capitalized) weekly")
        }
        return kind
    }

    /// Pencere türü: `session` 5 saat, `weekly_*` hafta, gerisi bilinmiyor.
    public static func windowKind(forKind kind: String) -> LimitWindowKind {
        if kind == "session" { return .rolling5Hours }
        if kind.hasPrefix("weekly_") { return .weekly }
        return .unknown
    }

    /// Pencere uzunluğu; bilinmeyen türler için `nil` (tahmin yok).
    public static func duration(forKind kind: String) -> TimeInterval? {
        switch windowKind(forKind: kind) {
        case .rolling5Hours: 5 * 3600
        case .weekly: 7 * 86400
        default: nil
        }
    }

    private static func rank(_ id: String) -> Int {
        if id == "session" { return 0 }
        if id == "weekly_all" { return 1 }
        return 2
    }

    private static func zip<A, B>(_ a: A?, _ b: B?) -> (A, B)? {
        guard let a, let b else { return nil }
        return (a, b)
    }
}

// MARK: - İstemci

/// `/api/oauth/usage` ucunu çağıran ince istemci. MainActor dışında çalışır.
///
/// Test için `URLSessionConfiguration.protocolClasses`'a bir `URLProtocol`
/// verilerek ağ tamamen taklit edilebilir; gerçek belirteçle asla çağrılmaz.
nonisolated public struct ClaudeOAuthUsageClient: Sendable {
    public static let defaultEndpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// OAuth istemcilerinin göndermesi gereken beta başlığı.
    public static let betaHeader = "oauth-2025-04-20"

    public let endpoint: URL
    private let session: URLSession

    /// - Parameters:
    ///   - configuration: test için `protocolClasses` ayarlanmış yapılandırma.
    ///   - endpoint: varsayılan Anthropic ucu; testte sahte adres.
    public init(
        configuration: URLSessionConfiguration = .ephemeral,
        endpoint: URL = ClaudeOAuthUsageClient.defaultEndpoint
    ) {
        self.endpoint = endpoint
        self.session = QuotaEndpoint.makeSession(configuration: configuration)
    }

    /// Belirteçle kota pencerelerini okur. Hatalar ``QuotaEndpointError``'dır.
    public func fetchLimits(accessToken: String, now: Date = .now) async throws -> [UsageLimit] {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "GET"
        request.timeoutInterval = QuotaEndpoint.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.betaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let reply = try await QuotaEndpoint.send(request, session: session, now: now)
        return try ClaudeOAuthParsing.limits(from: reply.data)
    }
}
