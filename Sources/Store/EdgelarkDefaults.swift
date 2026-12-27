import Foundation
import Observation

// MARK: - Değer köprüsü

/// `UserDefaults` içinde doğrudan saklanabilen bir değer.
///
/// Amaç tip güvenliği: anahtar adları ve tipler tek yerde tanımlanır, çağrı
/// tarafında `as?` zinciri kalmaz.
nonisolated public protocol EdgelarkDefaultsValue: Sendable {
    /// Değeri okur; anahtar yoksa veya tip uyuşmuyorsa `nil`.
    static func edgelarkRead(from defaults: UserDefaults, key: String) -> Self?
    /// Değeri yazar.
    func edgelarkWrite(to defaults: UserDefaults, key: String)
}

nonisolated extension Bool: EdgelarkDefaultsValue {
    public static func edgelarkRead(from defaults: UserDefaults, key: String) -> Bool? {
        defaults.object(forKey: key) as? Bool
    }

    public func edgelarkWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension Int: EdgelarkDefaultsValue {
    public static func edgelarkRead(from defaults: UserDefaults, key: String) -> Int? {
        defaults.object(forKey: key) as? Int
    }

    public func edgelarkWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension Double: EdgelarkDefaultsValue {
    public static func edgelarkRead(from defaults: UserDefaults, key: String) -> Double? {
        defaults.object(forKey: key) as? Double
    }

    public func edgelarkWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension String: EdgelarkDefaultsValue {
    public static func edgelarkRead(from defaults: UserDefaults, key: String) -> String? {
        defaults.string(forKey: key)
    }

    public func edgelarkWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension URL: EdgelarkDefaultsValue {
    /// Dosya yolları plist'te okunabilir kalsın diye düz yol olarak saklanır.
    public static func edgelarkRead(from defaults: UserDefaults, key: String) -> URL? {
        guard let path = defaults.string(forKey: key), !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }

    public func edgelarkWrite(to defaults: UserDefaults, key: String) {
        defaults.set(standardizedFileURL.path, forKey: key)
    }
}

nonisolated extension Dictionary: EdgelarkDefaultsValue where Key == String, Value == String {
    public static func edgelarkRead(from defaults: UserDefaults, key: String) -> [String: String]? {
        defaults.dictionary(forKey: key) as? [String: String]
    }

    public func edgelarkWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

nonisolated extension Array: EdgelarkDefaultsValue where Element == String {
    public static func edgelarkRead(from defaults: UserDefaults, key: String) -> [String]? {
        defaults.stringArray(forKey: key)
    }

    public func edgelarkWrite(to defaults: UserDefaults, key: String) {
        defaults.set(self, forKey: key)
    }
}

// MARK: - Anahtar

/// Tip güvenli bir `UserDefaults` anahtarı: ad + varsayılan değer bir arada.
nonisolated public struct EdgelarkDefaultsKey<Value: EdgelarkDefaultsValue>: Sendable {
    public let name: String
    public let defaultValue: Value

    public init(_ name: String, default defaultValue: Value) {
        self.name = name
        self.defaultValue = defaultValue
    }
}

/// Edgelark'ın tüm `UserDefaults` anahtarları. Adlar kalıcıdır — değiştirilirse
/// kullanıcının ayarı sıfırlanır.
nonisolated public enum EdgelarkDefaultsKeys {
    /// Kullanıcının seçtiği not klasörü. Boşsa `FileStore.defaultNotesDirectory`.
    public static let notesDirectory = EdgelarkDefaultsKey<String>("notes.directory", default: "")
    /// Yazma durduktan sonra otomatik kaydetmeye kadar geçen süre (ms).
    public static let notesAutosaveDelay = EdgelarkDefaultsKey<Int>("notes.autosaveDelayMilliseconds", default: 800)
    /// Panelde erişilebilir görev listesi gösterilsin mi?
    public static let notesShowsTaskList = EdgelarkDefaultsKey<Bool>("notes.showsTaskList", default: true)
    /// Zone kimliği → modül kimliği eşleşmesi.
    public static let zoneAssignments = EdgelarkDefaultsKey<[String: String]>(ModuleRegistry.assignmentsDefaultsKey, default: [:])
    /// Raftaki öğe üst sınırı; aşılınca en eskiler düşer.
    public static let shelfMaximumItemCount = EdgelarkDefaultsKey<Int>("shelf.maximumItemCount", default: 200)
    /// Pano geçmişindeki (sabitlenmemiş) öğe üst sınırı; aşılınca en eskiler düşer.
    public static let clipboardMaximumItemCount = EdgelarkDefaultsKey<Int>("clipboard.maximumItemCount", default: 300)
    /// Kopyası pano geçmişine hiç alınmayan uygulamaların bundle kimlikleri.
    public static let clipboardIgnoredBundleIDs = EdgelarkDefaultsKey<[String]>("clipboard.ignoredBundleIDs", default: [])
    /// Yeni macOS ekran görüntüleri rafa otomatik alınsın mı?
    public static let shelfCapturesScreenshots = EdgelarkDefaultsKey<Bool>("shelf.capturesScreenshots", default: true)
    /// Yeni ekran görüntüsünde raf paneli kısa süre açılsın mı?
    public static let shelfRevealsOnScreenshot = EdgelarkDefaultsKey<Bool>("shelf.revealsOnScreenshot", default: true)

    /// Kısayol eylemi → tuş bileşimi (`EdgelarkShortcut.storageString`). Burada yer
    /// almayan eylem varsayılanını kullanır; boş dize "kapatıldı" demektir.
    public static let shortcutBindings = EdgelarkDefaultsKey<[String: String]>("shortcuts.bindings", default: [:])

    // MARK: Genel

    /// İlk çalıştırma akışı tamamlandı mı (ya da pencere kapatılarak geçildi mi)?
    public static let hasCompletedOnboarding = EdgelarkDefaultsKey<Bool>("onboarding.completed", default: false)
    /// Menü çubuğu simgesi gizli mi?
    public static let hidesMenuBarIcon = EdgelarkDefaultsKey<Bool>("general.hidesMenuBarIcon", default: false)
    /// Menü çubuğu simgesi canlı durumu (oturum sayacı, kota uyarısı) göstersin mi?
    /// Varsayılan açık: sabit bir işaret hiçbir şey anlatmıyor.
    public static let menuBarShowsLiveStatus = EdgelarkDefaultsKey<Bool>("general.menuBarShowsLiveStatus", default: true)

    // MARK: Kenar hassasiyeti (saniye)

    // Varsayılanlar `ZoneHoverTuning.default` ile birebir aynıdır (PLAN.md bölüm 2
    // jest tablosu: 120 / 250 / 400 ms). Literal yazılmalarının sebebi bu enum'un
    // `nonisolated`, `ZoneHoverTuning`'in ise MainActor izolasyonunda olmasıdır.

    /// İmleç kenara değince ipucu şeridinin belirmesine kadar geçen süre.
    public static let hoverPeekDelay = EdgelarkDefaultsKey<Double>("shell.hover.peekDelay", default: 0.120)
    /// İpucu şeridinden tam panele geçiş için beklenen ek süre.
    public static let hoverExpandDelay = EdgelarkDefaultsKey<Double>("shell.hover.expandDelay", default: 0.250)
    /// İmleç çıktıktan sonra panelin açık kaldığı süre.
    public static let hoverGraceInterval = EdgelarkDefaultsKey<Double>("shell.hover.graceInterval", default: 0.400)
    /// Modül isteğiyle (agent bitti vb.) kendiliğinden açılan panelin, imleç gelmezse
    /// ekranda kalma süresi. `ZoneManager.revealHoldDuration` ile aynı varsayılan.
    public static let revealHoldDuration = EdgelarkDefaultsKey<Double>("shell.revealHoldDuration", default: 8)

    // MARK: Modüller

    /// Kullanıcının kapattığı modüllerin kimlikleri (`ModuleID.rawValue`).
    public static let disabledModules = EdgelarkDefaultsKey<[String]>("modules.disabled", default: [])

    // MARK: Takvim

    /// Toplantıdan kaç dakika önce Takvim paneli kendiliğinden açılsın. 0 = kapalı.
    public static let calendarRevealMinutesBefore = EdgelarkDefaultsKey<Int>("calendar.revealMinutesBefore", default: 5)
    /// Yaklaşan toplantı için sistem bildirimi gönderilsin mi? Varsayılan kapalı.
    public static let calendarNotifies = EdgelarkDefaultsKey<Bool>("calendar.notifies", default: false)
}

// MARK: - Property wrapper

/// Tip güvenli `UserDefaults` erişimi.
///
/// ```swift
/// @EdgelarkDefault(EdgelarkDefaultsKeys.notesAutosaveDelay) var delay: Int
/// ```
///
/// Gözlemlenebilir arayüz gerekiyorsa `EdgelarkSettings` kullanılır; bu sarmalayıcı
/// arayüz dışı (UI'a bağlı olmayan) yerler içindir.
@propertyWrapper
nonisolated public struct EdgelarkDefault<Value: EdgelarkDefaultsValue> {
    private let key: EdgelarkDefaultsKey<Value>
    private let defaults: UserDefaults

    public init(_ key: EdgelarkDefaultsKey<Value>, defaults: UserDefaults = .standard) {
        self.key = key
        self.defaults = defaults
    }

    public var wrappedValue: Value {
        get { Value.edgelarkRead(from: defaults, key: key.name) ?? key.defaultValue }
        nonmutating set { newValue.edgelarkWrite(to: defaults, key: key.name) }
    }

    /// Anahtarı tamamen siler — sonraki okuma varsayılana döner.
    public func reset() {
        defaults.removeObject(forKey: key.name)
    }
}

// MARK: - Gözlemlenebilir ayarlar

/// Edgelark'ın kullanıcı tercihleri. SwiftUI bunu gözlemler; disk tarafı
/// `FileStore`'a bu nesnedeki yollar verilerek kurulur.
///
/// Tüm değerler `UserDefaults`'ta yaşar, nesnede kopya tutulmaz — başka bir
/// süreç (ör. `defaults write`) değeri değiştirdiğinde bir sonraki okuma günceldir.
@Observable
public final class EdgelarkSettings {
    /// Uygulama genelinde paylaşılan örnek.
    public static let shared = EdgelarkSettings()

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
    /// `~/Documents/Edgelark/Notes/`.
    ///
    /// Notlar kasıtlı olarak kullanıcının görebileceği bir yerde durur: düz `.md`
    /// dosyaları, lock-in yok. Edgelark silinse bile notlar kullanıcıda kalır.
    public var notesDirectory: URL {
        get {
            access(keyPath: \.notesDirectory)
            let raw = String.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.notesDirectory.name) ?? ""
            guard !raw.isEmpty else { return FileStore.defaultNotesDirectory }
            return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
        }
        set {
            withMutation(keyPath: \.notesDirectory) {
                defaults.set(newValue.standardizedFileURL.path, forKey: EdgelarkDefaultsKeys.notesDirectory.name)
            }
        }
    }

    /// Kullanıcı kendi klasörünü seçmiş mi, yoksa varsayılanda mı?
    public var usesDefaultNotesDirectory: Bool {
        access(keyPath: \.notesDirectory)
        let raw = String.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.notesDirectory.name) ?? ""
        return raw.isEmpty
    }

    /// Not klasörünü varsayılana döndürür.
    public func resetNotesDirectory() {
        withMutation(keyPath: \.notesDirectory) {
            defaults.removeObject(forKey: EdgelarkDefaultsKeys.notesDirectory.name)
        }
    }

    /// Yazma durduktan sonra otomatik kaydetmeye kadar geçen süre. Varsayılan 800 ms.
    public var notesAutosaveDelayMilliseconds: Int {
        get {
            access(keyPath: \.notesAutosaveDelayMilliseconds)
            let value = Int.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.notesAutosaveDelay.name)
                ?? EdgelarkDefaultsKeys.notesAutosaveDelay.defaultValue
            return max(100, min(value, 10_000))
        }
        set {
            withMutation(keyPath: \.notesAutosaveDelayMilliseconds) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.notesAutosaveDelay.name)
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
            return Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.notesShowsTaskList.name)
                ?? EdgelarkDefaultsKeys.notesShowsTaskList.defaultValue
        }
        set {
            withMutation(keyPath: \.notesShowsTaskList) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.notesShowsTaskList.name)
            }
        }
    }

    // MARK: Raf

    /// Raftaki öğe üst sınırı. Varsayılan 200; 10–2000 arasına kırpılır.
    public var shelfMaximumItemCount: Int {
        get {
            access(keyPath: \.shelfMaximumItemCount)
            let value = Int.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.shelfMaximumItemCount.name)
                ?? EdgelarkDefaultsKeys.shelfMaximumItemCount.defaultValue
            return max(10, min(value, 2_000))
        }
        set {
            withMutation(keyPath: \.shelfMaximumItemCount) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.shelfMaximumItemCount.name)
            }
        }
    }

    /// Yeni macOS ekran görüntüleri rafa otomatik alınır. Varsayılan açık.
    public var shelfCapturesScreenshots: Bool {
        get {
            access(keyPath: \.shelfCapturesScreenshots)
            return Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.shelfCapturesScreenshots.name)
                ?? EdgelarkDefaultsKeys.shelfCapturesScreenshots.defaultValue
        }
        set {
            withMutation(keyPath: \.shelfCapturesScreenshots) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.shelfCapturesScreenshots.name)
            }
        }
    }

    /// Yeni ekran görüntüsü rafa girince panel kısa süre açılır (Shell pinlemeden
    /// gösterir). Varsayılan açık.
    public var shelfRevealsOnScreenshot: Bool {
        get {
            access(keyPath: \.shelfRevealsOnScreenshot)
            return Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.shelfRevealsOnScreenshot.name)
                ?? EdgelarkDefaultsKeys.shelfRevealsOnScreenshot.defaultValue
        }
        set {
            withMutation(keyPath: \.shelfRevealsOnScreenshot) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.shelfRevealsOnScreenshot.name)
            }
        }
    }

    // MARK: Zone → modül ataması

    /// Hangi zone'da hangi modülün durduğu. Shell bunu okur, ayarlar yazar.
    public var zoneAssignments: [Zone: ModuleID] {
        get {
            access(keyPath: \.zoneAssignments)
            let raw = [String: String].edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.zoneAssignments.name) ?? [:]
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
                defaults.set(raw, forKey: EdgelarkDefaultsKeys.zoneAssignments.name)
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

    // MARK: Genel

    /// İlk çalıştırma akışı görüldü mü? Pencere kapatılsa bile `true` olur —
    /// kullanıcı bir kez "sonra" dediyse tekrar rahatsız etmeyiz.
    public var hasCompletedOnboarding: Bool {
        get {
            access(keyPath: \.hasCompletedOnboarding)
            return Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.hasCompletedOnboarding.name)
                ?? EdgelarkDefaultsKeys.hasCompletedOnboarding.defaultValue
        }
        set {
            withMutation(keyPath: \.hasCompletedOnboarding) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.hasCompletedOnboarding.name)
            }
        }
    }

    /// Menü çubuğu simgesi gizli mi? Varsayılan: görünür.
    public var hidesMenuBarIcon: Bool {
        get {
            access(keyPath: \.hidesMenuBarIcon)
            return Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.hidesMenuBarIcon.name)
                ?? EdgelarkDefaultsKeys.hidesMenuBarIcon.defaultValue
        }
        set {
            withMutation(keyPath: \.hidesMenuBarIcon) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.hidesMenuBarIcon.name)
            }
        }
    }

    /// Menü çubuğu simgesi canlı durumu göstersin mi? Varsayılan: göstersin.
    ///
    /// Kapalıyken menü çubuğunda yalnız sade marka işareti kalır: sayaç da,
    /// kota uyarısı da, menünün başındaki özet satırı da görünmez. Menü çubuğunu
    /// sessiz isteyen kullanıcı için yarım bir sadelik anlamsız olurdu.
    public var menuBarShowsLiveStatus: Bool {
        get {
            access(keyPath: \.menuBarShowsLiveStatus)
            return Bool.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.menuBarShowsLiveStatus.name)
                ?? EdgelarkDefaultsKeys.menuBarShowsLiveStatus.defaultValue
        }
        set {
            withMutation(keyPath: \.menuBarShowsLiveStatus) {
                defaults.set(newValue, forKey: EdgelarkDefaultsKeys.menuBarShowsLiveStatus.name)
            }
        }
    }

    // MARK: Kenar hassasiyeti

    /// Peek gecikmesinin izin verilen aralığı (saniye).
    public static let hoverPeekDelayRange: ClosedRange<TimeInterval> = 0.05...0.60
    /// Açılma gecikmesinin izin verilen aralığı (saniye).
    public static let hoverExpandDelayRange: ClosedRange<TimeInterval> = 0.10...1.20
    /// Grace süresinin izin verilen aralığı (saniye).
    public static let hoverGraceIntervalRange: ClosedRange<TimeInterval> = 0.10...1.50

    /// İmleç kenara değince ipucu şeridinin belirmesine kadar geçen süre.
    /// Aralık dışı değerler okurken ve yazarken kırpılır.
    public var hoverPeekDelay: TimeInterval {
        get {
            access(keyPath: \.hoverPeekDelay)
            return Self.clamped(
                Double.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.hoverPeekDelay.name)
                    ?? EdgelarkDefaultsKeys.hoverPeekDelay.defaultValue,
                to: Self.hoverPeekDelayRange
            )
        }
        set {
            withMutation(keyPath: \.hoverPeekDelay) {
                defaults.set(Self.clamped(newValue, to: Self.hoverPeekDelayRange), forKey: EdgelarkDefaultsKeys.hoverPeekDelay.name)
            }
        }
    }

    /// İpucu şeridinden tam panele geçiş için beklenen ek süre.
    public var hoverExpandDelay: TimeInterval {
        get {
            access(keyPath: \.hoverExpandDelay)
            return Self.clamped(
                Double.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.hoverExpandDelay.name)
                    ?? EdgelarkDefaultsKeys.hoverExpandDelay.defaultValue,
                to: Self.hoverExpandDelayRange
            )
        }
        set {
            withMutation(keyPath: \.hoverExpandDelay) {
                defaults.set(Self.clamped(newValue, to: Self.hoverExpandDelayRange), forKey: EdgelarkDefaultsKeys.hoverExpandDelay.name)
            }
        }
    }

    /// İmleç çıktıktan sonra panelin açık kaldığı süre.
    public var hoverGraceInterval: TimeInterval {
        get {
            access(keyPath: \.hoverGraceInterval)
            return Self.clamped(
                Double.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.hoverGraceInterval.name)
                    ?? EdgelarkDefaultsKeys.hoverGraceInterval.defaultValue,
                to: Self.hoverGraceIntervalRange
            )
        }
        set {
            withMutation(keyPath: \.hoverGraceInterval) {
                defaults.set(Self.clamped(newValue, to: Self.hoverGraceIntervalRange), forKey: EdgelarkDefaultsKeys.hoverGraceInterval.name)
            }
        }
    }

    /// Otomatik açılan panelin bekleme süresinin izin verilen aralığı (saniye).
    public static let revealHoldDurationRange: ClosedRange<TimeInterval> = 3...20

    /// Modül isteğiyle kendiliğinden açılan panelin, imleç gelmezse ekranda kalma
    /// süresi. `ZoneManager.revealHoldDuration`'a uygulanır.
    public var revealHoldDuration: TimeInterval {
        get {
            access(keyPath: \.revealHoldDuration)
            return Self.clamped(
                Double.edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.revealHoldDuration.name)
                    ?? EdgelarkDefaultsKeys.revealHoldDuration.defaultValue,
                to: Self.revealHoldDurationRange
            )
        }
        set {
            withMutation(keyPath: \.revealHoldDuration) {
                defaults.set(Self.clamped(newValue, to: Self.revealHoldDurationRange), forKey: EdgelarkDefaultsKeys.revealHoldDuration.name)
            }
        }
    }

    /// Kullanıcı dört süreyi de varsayılanda mı bırakmış?
    public var usesDefaultHoverTuning: Bool {
        access(keyPath: \.hoverPeekDelay)
        access(keyPath: \.hoverExpandDelay)
        access(keyPath: \.hoverGraceInterval)
        access(keyPath: \.revealHoldDuration)
        return defaults.object(forKey: EdgelarkDefaultsKeys.hoverPeekDelay.name) == nil
            && defaults.object(forKey: EdgelarkDefaultsKeys.hoverExpandDelay.name) == nil
            && defaults.object(forKey: EdgelarkDefaultsKeys.hoverGraceInterval.name) == nil
            && defaults.object(forKey: EdgelarkDefaultsKeys.revealHoldDuration.name) == nil
    }

    /// Üç eşik tek bir `ZoneHoverTuning` olarak. Hız koruması (velocity) kullanıcıya
    /// açılmaz; varsayılanda kalır. `ZoneManager.tuning`'e doğrudan atanabilir.
    public var hoverTuning: ZoneHoverTuning {
        get {
            var tuning = ZoneHoverTuning.default
            tuning.peekDelay = hoverPeekDelay
            tuning.expandDelay = hoverExpandDelay
            tuning.graceInterval = hoverGraceInterval
            return tuning
        }
        set {
            hoverPeekDelay = newValue.peekDelay
            hoverExpandDelay = newValue.expandDelay
            hoverGraceInterval = newValue.graceInterval
        }
    }

    /// Dört süreyi de siler — sonraki okuma `ZoneHoverTuning.default`'a ve
    /// `ZoneManager`'ın varsayılan bekleme süresine döner.
    public func resetHoverTuning() {
        withMutation(keyPath: \.hoverPeekDelay) {
            defaults.removeObject(forKey: EdgelarkDefaultsKeys.hoverPeekDelay.name)
        }
        withMutation(keyPath: \.hoverExpandDelay) {
            defaults.removeObject(forKey: EdgelarkDefaultsKeys.hoverExpandDelay.name)
        }
        withMutation(keyPath: \.hoverGraceInterval) {
            defaults.removeObject(forKey: EdgelarkDefaultsKeys.hoverGraceInterval.name)
        }
        withMutation(keyPath: \.revealHoldDuration) {
            defaults.removeObject(forKey: EdgelarkDefaultsKeys.revealHoldDuration.name)
        }
    }

    private static func clamped(_ value: TimeInterval, to range: ClosedRange<TimeInterval>) -> TimeInterval {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    // MARK: Modüller

    /// Kullanıcının kapattığı modüller. Kapalı modül zone'unda kalır ama Shell
    /// paneli göstermez; açılınca yerleşimi korunmuş olur.
    public var disabledModules: Set<ModuleID> {
        get {
            access(keyPath: \.disabledModules)
            let raw = [String].edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.disabledModules.name)
                ?? EdgelarkDefaultsKeys.disabledModules.defaultValue
            return Set(raw.map(ModuleID.init(_:)))
        }
        set {
            withMutation(keyPath: \.disabledModules) {
                let raw = newValue.map(\.rawValue).sorted()
                defaults.set(raw, forKey: EdgelarkDefaultsKeys.disabledModules.name)
            }
        }
    }

    // MARK: Kısayollar

    /// Kısayol eylemi → tuş bileşimi. Anahtar yoksa varsayılan geçerlidir; değer
    /// boş dizeyse kullanıcı o kısayolu bilerek kapatmıştır.
    public var shortcutBindings: [String: String] {
        get {
            access(keyPath: \.shortcutBindings)
            return [String: String].edgelarkRead(from: defaults, key: EdgelarkDefaultsKeys.shortcutBindings.name)
                ?? EdgelarkDefaultsKeys.shortcutBindings.defaultValue
        }
        set {
            withMutation(keyPath: \.shortcutBindings) {
                if newValue.isEmpty {
                    defaults.removeObject(forKey: EdgelarkDefaultsKeys.shortcutBindings.name)
                } else {
                    newValue.edgelarkWrite(to: defaults, key: EdgelarkDefaultsKeys.shortcutBindings.name)
                }
            }
        }
    }

    /// Modül açık mı? Bilinmeyen modüller açık sayılır.
    public func isModuleEnabled(_ id: ModuleID) -> Bool {
        !disabledModules.contains(id)
    }

    /// Modülü açar ya da kapatır.
    public func setModule(_ id: ModuleID, enabled: Bool) {
        var disabled = disabledModules
        if enabled {
            disabled.remove(id)
        } else {
            disabled.insert(id)
        }
        disabledModules = disabled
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
