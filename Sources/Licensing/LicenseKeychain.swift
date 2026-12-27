import Foundation
import Security

/// Lisans anahtarının saklandığı yer. Gerçek uygulama Keychain'dir; testler bellekte tutar.
nonisolated public protocol LicenseKeyStore: Sendable {
    /// Kayıtlı anahtar; yoksa `nil`.
    func read() async throws -> String?
    /// Anahtarı yazar (varsa üzerine).
    func write(_ key: String) async throws
    /// Anahtarı siler; yoksa hata vermez.
    func delete() async throws
}

/// Keychain işlemi başarısız oldu. `status` `SecCopyErrorMessageString` ile okunabilir.
nonisolated public struct KeychainError: Error, Equatable, Sendable {
    public let status: OSStatus
    public var message: String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "OSStatus \(status)"
    }
}

/// Lisans anahtarını kullanıcının giriş keychain'inde `kSecClassGenericPassword`
/// olarak saklar. Tüm çağrılar MainActor dışında yürütülür.
///
/// Anahtar `UserDefaults`'a değil Keychain'e konur: plist düz metin yedeklenir,
/// keychain öğesi ise cihaza bağlı ve şifrelidir. iCloud eşitlemesi kapalıdır —
/// aktivasyon sınırı cihaz başınadır.
nonisolated public struct KeychainLicenseStore: LicenseKeyStore {
    /// Keychain'de `kSecAttrService`.
    public let service: String
    /// Keychain'de `kSecAttrAccount`.
    public let account: String

    public init(
        service: String = "com.hamzacakmak.edgelark.license",
        account: String = "polar-license-key"
    ) {
        self.service = service
        self.account = account
    }

    public func read() async throws -> String? {
        try await Task.detached(priority: .utility) { try readSync() }.value
    }

    public func write(_ key: String) async throws {
        try await Task.detached(priority: .utility) { try writeSync(key) }.value
    }

    public func delete() async throws {
        try await Task.detached(priority: .utility) { try deleteSync() }.value
    }

    // MARK: Eşzamanlı çekirdek

    private var baseQuery: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
    }

    private func readSync() throws -> String? {
        var query = baseQuery
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return nil }
            return String(decoding: data, as: UTF8.self)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }

    private func writeSync(_ key: String) throws {
        let data = Data(key.utf8)
        let update: [CFString: Any] = [kSecValueData: data]
        let status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var insert = baseQuery
            insert[kSecValueData] = data
            insert[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
            insert[kSecAttrLabel] = "Edgelark license key"
            let addStatus = SecItemAdd(insert as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        default:
            throw KeychainError(status: status)
        }
    }

    private func deleteSync() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}
