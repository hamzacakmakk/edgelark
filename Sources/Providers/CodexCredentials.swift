import Foundation

// MARK: - Diskteki şema
//
// Codex CLI oturumunu `~/.codex/auth.json` içinde tutar (bu makinede 0.153.4):
//
//   {"auth_mode":"chatgpt","OPENAI_API_KEY":null,"last_refresh":"…Z",
//    "tokens":{"access_token":"<JWT>","account_id":"<uuid>",
//              "id_token":"<JWT>","refresh_token":"…"}}
//
// `access_token` bir JWT'dir; `exp` iddiası yerel süre denetimi için okunur.
// `id_token` iddialarında `https://api.openai.com/auth` → `chatgpt_plan_type`
// ("plus", "pro", …) ve `email` vardır. Edgelark belirteci **yenilemez**; Codex
// kendi kullanımı sırasında yeniler ve dosyayı yeniden yazar.

/// Codex'in ChatGPT oturumu. Yalnız okunur.
nonisolated public struct CodexCredentials: Hashable, Sendable {
    public var accessToken: String
    /// `ChatGPT-Account-Id` başlığı için.
    public var accountID: String
    /// JWT `exp`; iddia yoksa `nil` (süre denetimi sunucuya kalır).
    public var expiresAt: Date?
    /// `chatgpt_plan_type` — bilinmiyorsa `nil`.
    public var planType: String?
    public var email: String?

    public init(accessToken: String, accountID: String, expiresAt: Date? = nil, planType: String? = nil, email: String? = nil) {
        self.accessToken = accessToken
        self.accountID = accountID
        self.expiresAt = expiresAt
        self.planType = planType
        self.email = email
    }

    public func isExpired(at now: Date = .now) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt <= now
    }
}

/// Kimlik bilgisi okunamama sebepleri; her biri eyleme dönük Türkçe ipucu taşır.
nonisolated public enum CodexCredentialError: Error, Hashable, Sendable {
    /// `auth.json` yok.
    case notFound
    /// Yalnız `OPENAI_API_KEY` var: API anahtarı modunda ChatGPT kotası yoktur.
    case apiKeyOnly
    /// `tokens` yok ya da boş.
    case signedOut
    /// JSON beklenen şekilde değil.
    case malformed
    /// Belirtecin süresi dolmuş; Codex çalıştırılınca yenilenir.
    case expired(Date)

    public var authHint: String {
        switch self {
        case .notFound, .signedOut:
            String(localized: "Not signed in to Codex: run `codex login` in a terminal.")
        case .apiKeyOnly:
            String(localized: "Codex is in API key mode; run `codex login` with a ChatGPT account to see the ChatGPT quota.")
        case .malformed:
            String(localized: "Couldn't decode Codex credentials: run `codex login` in a terminal.")
        case .expired:
            String(localized: "Codex token expired: run `codex` in a terminal to sign in again.")
        }
    }
}

/// `auth.json` ve JWT'lerin saf ayrıştırıcıları.
nonisolated public enum CodexCredentialParsing {
    /// `auth.json` içeriğini kimlik bilgisine çevirir.
    public static func decode(_ data: Data) throws -> CodexCredentials {
        guard let root = try? JSONDecoder().decode(JSONValue.self, from: data), case .object = root else {
            throw CodexCredentialError.malformed
        }
        let tokens = root["tokens"]
        let accessToken = tokens?["access_token"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let accountID = tokens?["account_id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if accessToken.isEmpty || accountID.isEmpty {
            if let key = root["OPENAI_API_KEY"]?.stringValue, !key.isEmpty { throw CodexCredentialError.apiKeyOnly }
            throw CodexCredentialError.signedOut
        }

        let accessClaims = jwtClaims(accessToken)
        let identityClaims = tokens?["id_token"]?.stringValue.flatMap(jwtClaims(_:))
        let auth = identityClaims?["https://api.openai.com/auth"]
        return CodexCredentials(
            accessToken: accessToken,
            accountID: accountID,
            expiresAt: accessClaims?["exp"]?.doubleValue.flatMap(ProviderIO.dateFromEpochSeconds(_:)),
            planType: auth?["chatgpt_plan_type"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
            email: identityClaims?["email"]?.stringValue
        )
    }

    /// JWT gövdesini (imza doğrulamadan) çözer. İmza sunucunun işidir; burada
    /// yalnız kimlik etiketleri ve yerel süre ipucu okunur.
    public static func jwtClaims(_ token: String) -> JSONValue? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .object = claims
        else { return nil }
        return claims
    }
}

/// `auth.json`'ı dosya değişmedikçe yeniden okumayan depo.
///
/// Codex belirteci yoklamalar arasında döndürebilir; dosyanın değişiklik
/// zamanı değişince yeniden çözülür. MainActor dışıdır.
nonisolated public final class CodexCredentialStore: @unchecked Sendable {
    public let authURL: URL
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var cached: (credentials: CodexCredentials, modified: Date?)?

    public init(authURL: URL, clock: @escaping @Sendable () -> Date = { .now }) {
        self.authURL = authURL
        self.clock = clock
    }

    /// Sunucu belirteci reddettiğinde: bir sonraki okuma dosyadan gelir.
    public func forget() {
        lock.lock()
        cached = nil
        lock.unlock()
    }

    /// Süresi dolmamış bir kimlik bilgisi döndürür ya da sebebiyle fırlatır.
    public func load() throws -> CodexCredentials {
        let now = clock()
        // `URL.resourceValues` aynı URL örneğinde önbelleklenir; dosya yeniden
        // yazılınca değişikliği görmek için `FileManager` sorulur.
        let modified = (try? FileManager.default.attributesOfItem(atPath: authURL.path))?[.modificationDate] as? Date

        lock.lock()
        if let cached, cached.modified == modified, !cached.credentials.isExpired(at: now) {
            lock.unlock()
            return cached.credentials
        }
        lock.unlock()

        guard let data = try? Data(contentsOf: authURL) else { throw CodexCredentialError.notFound }
        let credentials = try CodexCredentialParsing.decode(data)
        if credentials.isExpired(at: now) {
            forget()
            throw CodexCredentialError.expired(credentials.expiresAt ?? now)
        }
        lock.lock()
        cached = (credentials, modified)
        lock.unlock()
        return credentials
    }
}
