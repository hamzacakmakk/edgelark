import Foundation

// MARK: - Uzaktaki şema
//
// GitHub Copilot kotası `gh` CLI'ın oturumu üzerinden okunur:
//
//   gh api /copilot_internal/user
//
// Bu makinede doğrulanmış yanıt (kısaltılmış):
//   {"login":"…","copilot_plan":"individual","access_type_sku":"free_limited_copilot",
//    "quota_reset_date":"2026-10-01",
//    "quota_snapshots":{
//      "chat":{"entitlement":200,"remaining":200,"percent_remaining":100.0,
//              "quota_remaining":200.0,"unlimited":false,"has_quota":true,
//              "overage_count":0,"quota_reset_at":0,"quota_id":"chat"},
//      "completions":{…"entitlement":2000…},
//      "premium_interactions":{…"has_quota":false…}}}
//
// `/copilot_internal/` GitHub'ın **yayımlanmış** REST yüzeyi değildir; editör
// eklentilerinin kullandığı iç uçtur. Bu yüzden sadakat `.official` değil
// `.derived`'dır ve uç değişirse kullanıcı bunu `error` olarak görür.

/// Tek bir Copilot kota kaydı.
nonisolated public struct CopilotQuota: Hashable, Sendable {
    public var id: String
    public var entitlement: Int
    public var remaining: Double
    public var percentRemaining: Double
    public var unlimited: Bool
    public var hasQuota: Bool
    /// Sıfırlanma anı; 0 ise hesap genelindeki `quota_reset_date` kullanılır.
    public var resetsAt: Date?

    public init(
        id: String,
        entitlement: Int,
        remaining: Double,
        percentRemaining: Double,
        unlimited: Bool,
        hasQuota: Bool,
        resetsAt: Date? = nil
    ) {
        self.id = id
        self.entitlement = entitlement
        self.remaining = remaining
        self.percentRemaining = percentRemaining
        self.unlimited = unlimited
        self.hasQuota = hasQuota
        self.resetsAt = resetsAt
    }

    /// Kullanıcıya gösterilen Türkçe etiket.
    public var localizedLabel: String {
        switch id {
        case "chat": String(localized: "Chat")
        case "completions": String(localized: "Completions")
        case "premium_interactions": String(localized: "Premium requests")
        default: id
        }
    }
}

/// `/copilot_internal/user` yanıtının özeti.
nonisolated public struct CopilotAccount: Hashable, Sendable {
    public var login: String?
    public var plan: String?
    public var quotas: [CopilotQuota]
    /// Hesap genelindeki aylık sıfırlanma günü.
    public var quotaResetDate: Date?

    public init(
        login: String? = nil,
        plan: String? = nil,
        quotas: [CopilotQuota] = [],
        quotaResetDate: Date? = nil
    ) {
        self.login = login
        self.plan = plan
        self.quotas = quotas
        self.quotaResetDate = quotaResetDate
    }
}

// MARK: - Ayrıştırma

/// Copilot yanıtlarının saf ayrıştırıcısı.
nonisolated public enum CopilotParsing {

    /// Panelde gösterim sırası: en anlamlı kota önce.
    public static let quotaOrder = ["premium_interactions", "chat", "completions"]

    /// `gh api /copilot_internal/user` yanıtını çözer.
    public static func account(from data: Data) throws -> CopilotAccount {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data), case .object = root else {
            throw ProviderError.schemaChanged(String(localized: "`gh api` response isn't a JSON object"))
        }
        guard case .object(let snapshots)? = root["quota_snapshots"] else {
            throw ProviderError.schemaChanged(String(localized: "`quota_snapshots` field is missing"))
        }

        let quotas: [CopilotQuota] = snapshots.map { key, node in
            let resetEpoch = node["quota_reset_at"]?.doubleValue ?? 0
            return CopilotQuota(
                id: node["quota_id"]?.stringValue ?? key,
                entitlement: Int(node["entitlement"]?.doubleValue ?? 0),
                remaining: node["remaining"]?.doubleValue ?? node["quota_remaining"]?.doubleValue ?? 0,
                percentRemaining: node["percent_remaining"]?.doubleValue ?? 0,
                unlimited: {
                    if case .bool(let value) = node["unlimited"] ?? .null { return value }
                    return false
                }(),
                hasQuota: {
                    if case .bool(let value) = node["has_quota"] ?? .null { return value }
                    return false
                }(),
                resetsAt: resetEpoch > 0 ? ProviderIO.dateFromEpochSeconds(resetEpoch) : nil
            )
        }
        .sorted { lhs, rhs in
            let left = quotaOrder.firstIndex(of: lhs.id) ?? quotaOrder.count
            let right = quotaOrder.firstIndex(of: rhs.id) ?? quotaOrder.count
            return left == right ? lhs.id < rhs.id : left < right
        }

        return CopilotAccount(
            login: root["login"]?.stringValue,
            plan: root["copilot_plan"]?.stringValue,
            quotas: quotas,
            quotaResetDate: root["quota_reset_date"]?.stringValue.flatMap(ProviderIO.parseDayStamp(_:))
        )
    }

    /// Hesabı Edgelark limit satırlarına çevirir.
    ///
    /// `has_quota == false` olan kayıtlar (bu hesapta `premium_interactions`)
    /// **atlanır** — hakkı olmayan bir kalemi %0 diye göstermek yanıltıcı olurdu.
    public static func limits(from account: CopilotAccount) -> [UsageLimit] {
        account.quotas.compactMap { quota in
            guard quota.hasQuota || quota.unlimited else { return nil }
            let consumption: Consumption? = quota.unlimited
                ? nil
                : Consumption(
                    ratio: (100 - quota.percentRemaining) / 100,
                    basis: .requestBudget(
                        used: max(0, quota.entitlement - Int(quota.remaining.rounded())),
                        limit: quota.entitlement
                    )
                )
            return UsageLimit(
                id: quota.id,
                label: quota.localizedLabel,
                consumption: consumption,
                window: LimitWindow(
                    kind: .monthly,
                    resetsAt: quota.resetsAt ?? account.quotaResetDate
                ),
                isUnlimited: quota.unlimited
            )
        }
    }
}

// MARK: - Sağlayıcı

/// GitHub Copilot kotasını `gh` CLI oturumu üzerinden okur.
///
/// Ağ çağrısı yapan tek sağlayıcıdır: `gh api` alt süreci 10 sn zaman aşımıyla
/// ve iptal edilebilir biçimde çalıştırılır (`Task` iptal edilirse süreç
/// sonlandırılır). `gh` yoksa veya oturum açılmamışsa `needsAuth` döner.
nonisolated public struct CopilotProvider: UsageProvider {
    public static let id = ProviderID.copilot
    public let displayName = "GitHub Copilot"
    public let fidelity = Fidelity.derived

    /// Ağ zaman aşımı.
    public let timeout: TimeInterval
    /// Test için `gh` yolunu elle vermeye izin verir.
    public let executableOverride: URL?
    private let clock: @Sendable () -> Date

    public init(
        timeout: TimeInterval = 10,
        executableOverride: URL? = nil,
        clock: @escaping @Sendable () -> Date = { .now }
    ) {
        self.timeout = timeout
        self.executableOverride = executableOverride
        self.clock = clock
    }

    /// `@concurrent`: bu iş global havuzda koşmalı.
    ///
    /// İmza `nonisolated async`'ti ama Swift 6.2'de nonisolated async fonksiyon
    /// **çağıranın** yürütücüsünde koşuyor; `UsageStore` MainActor olduğu için
    /// transcript okuma ve ayrıştırma ana iş parçacığında yapılıyordu ve arayüz
    /// kasıyordu (örnekleme: `JSONValue.init(from:)` ana iş parçacığında baskın).
    @concurrent
    public func fetch() async throws -> ProviderSnapshot {
        let now = clock()
        guard let executable = executableOverride ?? ProviderIO.locateExecutable("gh") else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: String(localized: "GitHub CLI isn't installed: `brew install gh`."),
                at: now
            )
        }

        let status = try await ProviderIO.run(executable, arguments: ["auth", "status"], timeout: timeout)
        guard status.status == 0 else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: String(localized: "Not signed in to GitHub: `gh auth login`."),
                at: now
            )
        }
        try Task.checkCancellation()

        let response = try await ProviderIO.run(
            executable,
            arguments: ["api", "/copilot_internal/user"],
            timeout: timeout
        )
        guard response.status == 0 else {
            return ProviderSnapshot(
                providerID: Self.id,
                fidelity: fidelity,
                status: .error("gh api: \(response.errorLine)"),
                capturedAt: now
            )
        }

        do {
            let account = try CopilotParsing.account(from: response.standardOutput)
            let limits = CopilotParsing.limits(from: account)
            return ProviderSnapshot(
                providerID: Self.id,
                fidelity: fidelity,
                status: limits.isEmpty
                    ? .error(String(localized: "No active Copilot quota on this account."))
                    : .ok,
                limits: limits,
                // Copilot yerel bir agent oturumu kavramı sunmuyor.
                sessions: [],
                capturedAt: now,
                note: account.plan.map { String(localized: "Plan: \($0)") }
            )
        } catch {
            return ProviderSnapshot(
                providerID: Self.id,
                fidelity: fidelity,
                status: .error(error.localizedDescription),
                capturedAt: now
            )
        }
    }
}
