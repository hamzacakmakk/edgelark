import Foundation
import Observation

// MARK: - Değer köprüsü

/// `UserDefaults` içinde doğrudan saklanabilen bir değer.
///
/// Amaç tip güvenliği: anahtar adları ve tipler tek yerde tanımlanır, çağrı
/// tarafında `as?` zinciri kalmaz.
nonisolated public protocol PerchDefaultsValue: Sendable {
    /// Değeri okur; anahtar yoksa veya tip uyuşmuyorsa `nil`.
    static func perchRead(from defaults: UserDefaults, key: String) -> Self?
    /// Değeri yazar.
    func perchWrite(to defaults: UserDefaults, key: String)
}

nonisolated extension Bool: PerchDefaultsValue {
    public static func perchRead(from defaults: UserDefaults, key: String) -> Bool? {
        defaults.object(forKey: key) as? Bool
    }

    public func perchWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension Int: PerchDefaultsValue {
    public static func perchRead(from defaults: UserDefaults, key: String) -> Int? {
        defaults.object(forKey: key) as? Int
    }

    public func perchWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension Double: PerchDefaultsValue {
    public static func perchRead(from defaults: UserDefaults, key: String) -> Double? {
        defaults.object(forKey: key) as? Double
    }

    public func perchWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension String: PerchDefaultsValue {
    public static func perchRead(from defaults: UserDefaults, key: String) -> String? {
        defaults.string(forKey: key)
    }

    public func perchWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension URL: PerchDefaultsValue {
    /// Dosya yolları plist'te okunabilir kalsın diye düz yol olarak saklanır.
    public static func perchRead(from defaults: UserDefaults, key: String) -> URL? {
        guard let path = defaults.string(forKey: key), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }

    public func perchWrite(to defaults: UserDefaults, key: String) {
        defaults.set(standardizedFileURL.path, forKey: key)
    }
}

nonisolated extension Dictionary: PerchDefaultsValue where Key == String, Value == String {
    public static func perchRead(from defaults: UserDefaults, key: String) -> [String: String]? {
        defaults.dictionary(forKey: key) as? [String: String]
    }

    public func perchWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

// MARK: - Anahtar

/// Tip güvenli bir `UserDefaults` anahtarı: ad + varsayılan değer bir arada.
nonisolated public struct PerchDefaultsKey<Value: PerchDefaultsValue>: Sendable {
    public let name: String
    public let defaultValue: Value

    public init(_ name: String, default defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

/// Perch'in tüm `UserDefaults` anahtarları. Adlar kalıcıdır — değiştirilirse
/// kullanıcının ayarı sıfırlanır.
nonisolated public enum PerchDefaultsKeys {
    /// Kullanıcının seçtiği not klasörü. Boşsa `FileStore.defaultNotesDirectory`.
    public static let notesDirectory = PerchDefaultsKey<String>("notes.directory", default: "")
    /// Yazma durduktan sonra otomatik kaydetmeye kadar geçen süre (ms).
    public static let notesAutosaveDelay = PerchDefaultsKey<Int>("notes.autosaveDelayMilliseconds", default: 800)
    /// Panelde erişilebilir görev listesi gösterilsin mi?
    public static let notesShowsTaskList = PerchDefaultsKey<Bool>("notes.showsTaskList", default: true)
    /// Zone kimliği → modül kimliği eşleşmesi.
    public static let zoneAssignments = PerchDefaultsKey<[String: String]>(ModuleRegistry.assignmentsDefaultsKey, default: [:])
    /// Raftaki öğe üst sınırı; aşılınca en eskiler düşer.
    public static let shelfMaximumItemCount = PerchDefaultsKey<Int>("shelf.maximumItemCount", default: 200)
}

// MARK: - Property wrapper

/// Tip güvenli `UserDefaults` erişimi.
///
/// ```swift
/// @PerchDefault(PerchDefaultsKeys.notesAutosaveDelay) var delay: Int
/// ```
///
/// Gözlemlenebilir arayüz gerekiyorsa `PerchSettings` kullanılır; bu sarmalayıcı
/// arayüz dışı (UI'a bağlı olmayan) yerler içindir.
@propertyWrapper
nonisolated public struct PerchDefault<Value: PerchDefaultsValue> {
    private let key: PerchDefaultsKey<Value>
    private let defaults: UserDefaults

    public init(_ key: PerchDefaultsKey<Value>, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    public var wrappedValue: Value {
        get { Value.perchRead(from: defaults, key: key.name) ?? key.defaultValue }
        nonmutating set { newValue.perchWrite(to: defaults, key: key.name) }
    }

    /// Anahtarı tamamen siler — sonraki okuma varsayılana döner.
    public func reset() {
        defaults.removeObject(forKey: key.name)
    }
}

// MARK: - Gözlemlenebilir ayarlar

/// Perch'in kullanıcı tercihleri. SwiftUI bunu gözlemler; disk tarafı
/// `FileStore`'a bu nesnedeki yollar verilerek kurulur.
///
/// Tüm değerler `UserDefaults`'ta yaşar, nesnede kopya tutulmaz — başka bir
/// süreç (ör. `defaults write`) değeri değiştirdiğinde bir sonraki okuma günceldir.
@Observable
public final class PerchSettings {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = PerchSettings()

    @ObservationIgnored private let defaults: UserDefaults

    /// Testlerin kendi `UserDefaults` suite'ini vermesi için.
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Bilinçli olarak açık ve `nonisolated`: varsayılan MainActor izolasyonu,
    /// açık deinit'i olmayan her MainActor sınıfına örtük bir *isolated deinit*
    /// üretir ve macOS 15 hedefinde bunu `swift_task_deinitOnExecutor…BackDeploy`
    /// shim'i üzerinden çağırır. Bu shim macOS 26 çalışma zamanında, nesne bir
    /// `Task` dışında (ör. senkron bir testin sonunda) serbest bırakılınca
    /// `pointer being freed was not allocated` ile çöküyor. Yıkımda yapılacak iş
    /// yok; `UserDefaults` iş parçacığı güvenlidir.
    nonisolated deinit {}

    // MARK: Notlar

    /// Notların tutulduğu klasör. Kullanıcı değiştirebilir; varsayılan
    /// `~/Documents/Perch/Notes/`.
    ///
    /// Notlar kasıtlı olarak kullanıcının görebileceği bir yerde durur: düz `.md`
    /// dosyaları, lock-in yok. Perch silinse bile notlar kullanıcıda kalır.
    public var notesDirectory: URL {
        get {
            access(keyPath: \.notesDirectory)
            let raw = String.perchRead(from: defaults, key: PerchDefaultsKeys.notesDirectory.name) ?? ""
            guard !raw.isEmpty else { return FileStore.defaultNotesDirectory }
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
        }
        set {
            withMutation(keyPath: \.notesDirectory) {
                defaults.set(newValue.standardizedFileURL.path, forKey: PerchDefaultsKeys.notesDirectory.name)
            }
        }
    }

    /// Kullanıcı kendi klasörünü seçmiş mi, yoksa varsayılanda mı?
    public var usesDefaultNotesDirectory: Bool {
        access(keyPath: \.notesDirectory)
        let raw = String.perchRead(from: defaults, key: PerchDefaultsKeys.notesDirectory.name) ?? ""
        return raw.isEmpty
    }

    /// Not klasörünü varsayılana döndürür.
    public func resetNotesDirectory() {
        withMutation(keyPath: \.notesDirectory) {
            defaults.removeObject(forKey: PerchDefaultsKeys.notesDirectory.name)
        }
    }

    /// Yazma durduktan sonra otomatik kaydetmeye kadar geçen süre. Varsayılan 800 ms.
    public var notesAutosaveDelayMilliseconds: Int {
        get {
            access(keyPath: \.notesAutosaveDelayMilliseconds)
            let value = Int.perchRead(from: defaults, key: PerchDefaultsKeys.notesAutosaveDelay.name)
                ?? PerchDefaultsKeys.notesAutosaveDelay.defaultValue
            return max(100, min(value, 10_000))
        }
        set {
            withMutation(keyPath: \.notesAutosaveDelayMilliseconds) {
                defaults.set(newValue, forKey: PerchDefaultsKeys.notesAutosaveDelay.name)
            }
        }
    }

    /// Otomatik kaydetme gecikmesi, `Task.sleep` için hazır.
    public var notesAutosaveDelay: Duration {
        .milliseconds(notesAutosaveDelayMilliseconds)
    }

    /// Panelde VoiceOver ve klavye için erişilebilir görev listesi gösterilsin mi?
    public var notesShowsTaskList: Bool {
        get {
            access(keyPath: \.notesShowsTaskList)
            return Bool.perchRead(from: defaults, key: PerchDefaultsKeys.notesShowsTaskList.name)
                ?? PerchDefaultsKeys.notesShowsTaskList.defaultValue
        }
        set {
            withMutation(keyPath: \.notesShowsTaskList) {
                defaults.set(newValue, forKey: PerchDefaultsKeys.notesShowsTaskList.name)
            }
        }
    }

    // MARK: Raf

    /// Raftaki öğe üst sınırı. Varsayılan 200; 10–2000 arasına kırpılır.
    public var shelfMaximumItemCount: Int {
        get {
            access(keyPath: \.shelfMaximumItemCount)
            let value = Int.perchRead(from: defaults, key: PerchDefaultsKeys.shelfMaximumItemCount.name)
                ?? PerchDefaultsKeys.shelfMaximumItemCount.defaultValue
            return max(10, min(value, 2_000))
        }
        set {
            withMutation(keyPath: \.shelfMaximumItemCount) {
                defaults.set(newValue, forKey: PerchDefaultsKeys.shelfMaximumItemCount.name)
            }
        }
    }

    // MARK: Zone → modül ataması

    /// Hangi zone'da hangi modülün durduğu. Shell bunu okur, ayarlar yazar.
    public var zoneAssignments: [Zone: ModuleID] {
        get {
            access(keyPath: \.zoneAssignments)
            let raw = [String: String].perchRead(from: defaults, key: PerchDefaultsKeys.zoneAssignments.name) ?? [:]
            var result: [Zone: ModuleID] = [:]
            for (zoneID, moduleID) in raw {
                guard let zone = Zone(zoneID: zoneID) else { continue }
                result[zone] = ModuleID(moduleID)
            }
            return result
        }
        set {
            withMutation(keyPath: \.zoneAssignments) {
                var raw: [String: String] = [:]
                for (zone, moduleID) in newValue {
                    raw[zone.id] = moduleID.rawValue
                }
                defaults.set(raw, forKey: PerchDefaultsKeys.zoneAssignments.name)
            }
        }
    }

    /// Bu zone'da duran modül.
    public func moduleID(in zone: Zone) -> ModuleID? {
        zoneAssignments[zone]
    }

    /// Modülü bir zone'a yerleştirir. `nil` verilirse zone boşaltılır.
    /// Bir modül aynı anda yalnız bir zone'da durur.
    public func assign(_ moduleID: ModuleID?, to zone: Zone) {
        var assignments = zoneAssignments
        if let moduleID {
            for (existingZone, existingModule) in assignments where existingModule == moduleID {
                assignments.removeValue(forKey: existingZone)
            }
            assignments[zone] = moduleID
        } else {
            assignments.removeValue(forKey: zone)
        }
        zoneAssignments = assignments
    }

    /// Modülün şu an hangi zone'da durduğu.
    public func zone(for moduleID: ModuleID) -> Zone? {
        zoneAssignments.first { $0.value == moduleID }?.key
    }

    /// Hiç atama yapılmamışsa modülün tercih ettiği ilk zone'a yerleştirir.
    /// İlk çalıştırmada Shell çağırır; kullanıcının seçimini asla ezmez.
    public func seedAssignmentIfNeeded(_ moduleID: ModuleID, preferredZones: [Zone]) {
        guard zone(for: moduleID) == nil else { return }
        let assignments = zoneAssignments
        guard let free = preferredZones.first(where: { assignments[$0] == nil }) else { return }
        assign(moduleID, to: free)
    }
}

// MARK: - Zone kimliği çözümleme

public extension Zone {
    /// `"leading.center"` biçimindeki kararlı kimliği tekrar `Zone`'a çevirir.
    /// Bilinmeyen bir kimlik `nil` döner — eski/bozuk ayar sessizce yok sayılır.
    init?(zoneID: String) {
        let parts = zoneID.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2,
              let edge = ScreenEdge(rawValue: String(parts[0])),
              let anchor = ZoneAnchor(rawValue: String(parts[1]))
        else { return nil }
        self.init(edge, anchor)
    }
}
