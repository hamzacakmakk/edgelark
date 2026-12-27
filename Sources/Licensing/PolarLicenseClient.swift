import Foundation

// MARK: - Uzaktaki şema
//
// Polar lisans anahtarı doğrulaması (kimlik doğrulama gerektirmez):
//
//   POST https://api.polar.sh/v1/customer-portal/license-keys/validate
//   {"key": "EDGELARK-XXXX-…", "organization_id": "…"}
//
// 200 (kısaltılmış):
//   {"id":"…","status":"granted"|"revoked"|"disabled","display_key":"****-ABCD",
//    "expires_at":"2027-01-01T00:00:00.000000Z"|null,"limit_activations":3|null,
//    "usage":0,"limit_usage":null,"validations":12,"last_validated_at":"…"}
//
// 404: {"error":"ResourceNotFound","detail":"License key does not exist."}
// 403 / 422: {"detail":"License key is expired." | "…"} veya {"detail":[{"msg":"…"}]}
//
// Yalnız `status`, `expires_at`, `limit_activations`, `display_key` ayrıştırılır;
// geri kalan alanlar yok sayılır. Bilinmeyen `status` değeri ayrıştırma hatasıdır —
// uydurma bir durum üretilmez.

/// Polar'ın bildirdiği anahtar durumu.
nonisolated public enum PolarLicenseStatus: String, Codable, Sendable {
    case granted
    case revoked
    case disabled
}

/// `POST /license-keys/validate` 200 yanıtının Edgelark'ın kullandığı kısmı.
nonisolated public struct PolarLicenseResponse: Equatable, Sendable {
    public var status: PolarLicenseStatus
    /// `nil` ise ömür boyu lisans.
    public var expiresAt: Date?
    /// `nil` ise aktivasyon sınırı yok.
    public var limitActivations: Int?
    /// Kullanıcıya gösterilebilecek maskelenmiş anahtar ("****-ABCD").
    public var displayKey: String?

    public init(
        status: PolarLicenseStatus,
        expiresAt: Date? = nil,
        limitActivations: Int? = nil,
        displayKey: String? = nil
    ) {
        self.status = status
        self.expiresAt = expiresAt
        self.limitActivations = limitActivations
        self.displayKey = displayKey
    }

    /// Ham JSON'dan ayrıştırır. Eksik/bilinmeyen `status` → `nil`.
    public static func parse(_ data: Data) -> PolarLicenseResponse? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawStatus = object["status"] as? String,
              let status = PolarLicenseStatus(rawValue: rawStatus)
        else { return nil }

        return PolarLicenseResponse(
            status: status,
            expiresAt: (object["expires_at"] as? String).flatMap(PolarDate.parse),
            limitActivations: object["limit_activations"] as? Int,
            displayKey: object["display_key"] as? String
        )
    }
}

/// Polar'ın ISO 8601 tarihlerini (kesirli saniyeli ve saniyesiz) çözer.
nonisolated public enum PolarDate {
    public static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

/// Bir doğrulama çağrısının sonucu.
nonisolated public enum LicenseValidationOutcome: Equatable, Sendable {
    /// Sunucu anahtarı tanıdı (200). Durum `granted` olmayabilir; karar `LicensePolicy`'de.
    case recognized(PolarLicenseResponse)
    /// Sunucu anahtarı kesin olarak reddetti (4xx). Ağ sorunu değildir; grace uygulanmaz.
    case rejected(reason: String)
}

/// Doğrulama sırasında sunucuya ulaşılamadı ya da yanıt anlaşılamadı.
/// `LicenseManager` bunu **geçici** sayar ve son bilinen durumu korur.
nonisolated public enum LicenseValidationError: Error, Equatable, Sendable {
    /// Ağ hatası, zaman aşımı, DNS…
    case unreachable(String)
    /// 5xx.
    case serverError(statusCode: Int)
    /// 200 ama gövde anlaşılamadı.
    case malformedResponse
}

/// Anahtar doğrulayan her şeyin uyduğu sözleşme — testler sahte uygulama verir.
nonisolated public protocol LicenseValidating: Sendable {
    /// Anahtarı sunucuda doğrular. Geçici sorunlarda `LicenseValidationError` fırlatır.
    func validate(key: String, organizationID: String) async throws -> LicenseValidationOutcome
}

/// Polar'a `URLSession` ile konuşan istemci. MainActor dışında çalışır.
///
/// Test için `URLSessionConfiguration.protocolClasses`'a bir `URLProtocol` verilerek
/// ağ tamamen taklit edilebilir.
nonisolated public struct PolarLicenseClient: LicenseValidating {
    /// Polar'ın doğrulama ucu.
    public static let defaultEndpoint = URL(string: "https://api.polar.sh/v1/customer-portal/license-keys/validate")!
    /// İstek başına üst sınır; lisans denetimi arayüzü asla uzun süre bekletmemeli.
    public static let timeout: TimeInterval = 10

    private let session: URLSession
    private let endpoint: URL

    /// - Parameters:
    ///   - configuration: Test için `protocolClasses` ayarlanmış yapılandırma verilebilir.
    ///   - endpoint: Varsayılan Polar ucu; testte yerel sahte adres.
    public init(
        configuration: URLSessionConfiguration = .ephemeral,
        endpoint: URL = PolarLicenseClient.defaultEndpoint
    ) {
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
        self.endpoint = endpoint
    }

    public func validate(key: String, organizationID: String) async throws -> LicenseValidationOutcome {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Edgelark/\(Self.appVersion) macOS", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "key": key,
            "organization_id": organizationID,
        ])

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw LicenseValidationError.unreachable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw LicenseValidationError.malformedResponse
        }
        return try Self.interpret(statusCode: http.statusCode, body: data)
    }

    /// HTTP durum kodu + gövdeyi sonuca çevirir. Saf; testler doğrudan çağırabilir.
    public static func interpret(statusCode: Int, body: Data) throws -> LicenseValidationOutcome {
        switch statusCode {
        case 200 ..< 300:
            guard let parsed = PolarLicenseResponse.parse(body) else {
                throw LicenseValidationError.malformedResponse
            }
            return .recognized(parsed)
        case 404:
            return .rejected(reason: String(localized: "This license key wasn't found."))
        case 400 ..< 500:
            return .rejected(reason: Self.detail(from: body) ?? String(localized: "The license key wasn't accepted (\(statusCode))."))
        default:
            throw LicenseValidationError.serverError(statusCode: statusCode)
        }
    }

    /// Polar hata gövdesindeki `detail` alanı — düz metin ya da `[{"msg": …}]` listesi.
    static func detail(from body: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        if let text = object["detail"] as? String, !text.isEmpty { return text }
        if let items = object["detail"] as? [[String: Any]],
           let message = items.first?["msg"] as? String, !message.isEmpty {
            return message
        }
        return nil
    }

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }
}
