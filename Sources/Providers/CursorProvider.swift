import Foundation

// MARK: - Diskteki şema
//
// Cursor bir VS Code türevidir ve editör durumunu şurada tutar:
//
//   ~/Library/Application Support/Cursor/User/globalStorage/state.vscdb
//
// SQLite şeması: `ItemTable(key TEXT PRIMARY KEY, value BLOB)`.
// Aynı şema bu makinede kurulu olan VS Code'da doğrulandı
// (~/Library/Application Support/Code/User/globalStorage/state.vscdb).
//
// **Bu makinede Cursor kurulu değil** (ne /Applications/Cursor.app ne de
// Application Support dizini var), bu yüzden anahtar adları doğrulanamadı.
// Tam da bu yüzden sağlayıcı, anahtarı bulamadığında sessizce sıfır üretmez:
// `needsAuth` ya da açık bir `error` döndürür.

/// Cursor'ın yerel durumunda aranan anahtarlar.
nonisolated public enum CursorKeys {
    /// Oturum belirteci — varlığı "giriş yapılmış" demektir.
    public static let authPrefixes = ["cursorAuth/%"]
    /// Kullanım/üyelik taşıyabilecek anahtarlar.
    public static let usagePrefixes = ["%usage%", "%Usage%", "%membership%", "%Membership%"]

    /// Oturum belirteci taşıyan anahtar adları (ilk eşleşen kullanılır).
    public static let accessTokenKeys = ["cursorAuth/accessToken", "cursorAuth/refreshToken"]
    /// Üyelik türü.
    public static let membershipKey = "cursorAuth/stripeMembershipType"
}

/// Cursor durum veritabanından okunanların özeti.
nonisolated public struct CursorStateDigest: Hashable, Sendable {
    /// Oturum belirteci bulundu mu?
    public var isSignedIn: Bool
    /// `stripeMembershipType` gibi bir üyelik etiketi.
    public var membership: String?
    /// Kullanım gibi görünen ama şemasını bilmediğimiz satırlar.
    public var usageRows: [String: String]

    public init(isSignedIn: Bool, membership: String? = nil, usageRows: [String: String] = [:]) {
        self.isSignedIn = isSignedIn
        self.membership = membership
        self.usageRows = usageRows
    }
}

/// Cursor durum satırlarının saf ayrıştırıcısı.
nonisolated public enum CursorParsing {

    /// `ItemTable` satırlarını özetler.
    public static func digest(rows: [String: String]) -> CursorStateDigest {
        let signedIn = CursorKeys.accessTokenKeys.contains { key in
            (rows[key]?.isEmpty == false)
        }
        let usage = rows.filter { key, _ in
            key.localizedCaseInsensitiveContains("usage")
        }
        return CursorStateDigest(
            isSignedIn: signedIn,
            membership: rows[CursorKeys.membershipKey],
            usageRows: usage
        )
    }

    /// Kullanım satırlarından bir oran çıkarmayı dener.
    ///
    /// Şema bilinmediği için yalnız tanıdık anahtar adları aranır; bulunamazsa
    /// **`nil` döner** — tahmin edilmiş bir sayı üretilmez.
    public static func consumption(from digest: CursorStateDigest) -> Consumption? {
        let decoder = JSONDecoder()
        for value in digest.usageRows.values {
            guard let data = value.data(using: .utf8),
                  let root = try? decoder.decode(JSONValue.self, from: data)
            else { continue }
            let used = root.firstNumber(forAnyOf: ["numRequests", "used", "usedRequests", "requestsUsed"])
            let limit = root.firstNumber(forAnyOf: ["maxRequestUsage", "limit", "quota", "maxRequests"])
            if let used, let limit, limit > 0 {
                return Consumption(
                    ratio: used / limit,
                    basis: .requestBudget(used: Int(used), limit: Int(limit))
                )
            }
        }
        return nil
    }
}

// MARK: - Sağlayıcı

/// Cursor kullanımını editörün yerel `state.vscdb` durumundan okur.
///
/// Sadakat `.derived`. Cursor kurulu değilse ya da oturum açılmamışsa
/// `needsAuth`, veritabanı var ama beklenen satırlar yoksa açık bir `error`
/// döner — `PLAN.md` bölüm 7: sağlayıcının iç şeması değişince hata görünür olur.
nonisolated public struct CursorProvider: UsageProvider {
    public static let id = ProviderID.cursor
    public let displayName = "Cursor"
    public let fidelity = Fidelity.derived

    /// Denenecek `globalStorage` dizinleri (kararlı sürüm + nightly).
    public let candidateDirectories: [URL]
    private let clock: @Sendable () -> Date

    public init(
        candidateDirectories: [URL] = CursorProvider.defaultDirectories,
        clock: @escaping @Sendable () -> Date = { .now }
    ) {
        self.candidateDirectories = candidateDirectories
        self.clock = clock
    }

    /// Varsayılan arama yolları.
    public static var defaultDirectories: [URL] {
        let support = EdgelarkPaths.home.appendingPathComponent("Library/Application Support", isDirectory: true)
        return ["Cursor", "Cursor Nightly"].map {
            support.appendingPathComponent("\($0)/User/globalStorage", isDirectory: true)
        }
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
        guard let database = locateDatabase() else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: String(localized: "Cursor wasn't found on this Mac."),
                at: now
            )
        }
        try Task.checkCancellation()

        let rows: [String: String]
        do {
            rows = try ProviderIO.readKeyValueTable(
                at: database,
                table: "ItemTable",
                keyPrefixes: CursorKeys.authPrefixes + CursorKeys.usagePrefixes
            )
        } catch {
            return ProviderSnapshot(
                providerID: Self.id,
                fidelity: fidelity,
                status: .error(error.localizedDescription),
                capturedAt: now
            )
        }

        let digest = CursorParsing.digest(rows: rows)
        guard digest.isSignedIn else {
            return .needsAuth(
                Self.id,
                fidelity: fidelity,
                hint: String(localized: "Not signed in to Cursor."),
                at: now
            )
        }

        guard let consumption = CursorParsing.consumption(from: digest) else {
            // Oturum var ama ölçebileceğimiz bir satır yok. Sıfır yazmak yerine
            // ne olduğunu söylüyoruz.
            return ProviderSnapshot(
                providerID: Self.id,
                fidelity: fidelity,
                status: .error(String(localized: "Cursor doesn't write usage to its local state.")),
                capturedAt: now,
                note: digest.membership.map { String(localized: "Membership: \($0)") }
            )
        }

        return ProviderSnapshot(
            providerID: Self.id,
            fidelity: fidelity,
            status: .ok,
            limits: [
                UsageLimit(
                    id: "requests",
                    label: String(localized: "Request quota"),
                    consumption: consumption,
                    window: LimitWindow(kind: .monthly)
                )
            ],
            capturedAt: now,
            note: digest.membership.map { String(localized: "Membership: \($0)") }
        )
    }

    /// İlk bulunan `state.vscdb`.
    private func locateDatabase() -> URL? {
        for directory in candidateDirectories {
            let candidate = directory.appendingPathComponent("state.vscdb")
            if FileManager.default.isReadableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }
}
