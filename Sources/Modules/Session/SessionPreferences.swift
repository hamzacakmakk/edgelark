import Foundation
import Observation

/// Oturum modülünün kullanıcı tercihleri.
///
/// Sistem etkileri oturum başlarken uygulanır ve her biri ayrı ayrı kapatılabilir.
/// Varsayılanlar: Rahatsız Etmeyin **açık** (kısayol adı boşsa atlanır), müzik
/// **kapalı**, Notlar'ı aç **açık**, planlanan süre bildirimi **açık**, ses
/// **kapalı** (`PLAN.md` bölüm 5, madde 9).
@MainActor
@Observable
public final class SessionPreferences {
    public static let shared = SessionPreferences()

    @ObservationIgnored private let defaults: UserDefaults

    /// `UserDefaults` anahtarları — Ayarlar paneli (Faz 5) aynılarını yazar.
    public enum Keys {
        public static let focusShortcutEnabled = "edgelark.session.focusShortcutEnabled"
        public static let focusShortcutName = "edgelark.session.focusShortcutName"
        public static let focusEndShortcutName = "edgelark.session.focusEndShortcutName"
        public static let musicEnabled = "edgelark.session.musicEnabled"
        public static let opensNotes = "edgelark.session.opensNotes"
        public static let notifyOnPlannedEnd = "edgelark.session.notifyOnPlannedEnd"
        public static let playSound = "edgelark.session.playSound"
        public static let lastPlannedMinutes = "edgelark.session.lastPlannedMinutes"
    }

    /// Süre seçicideki seçenekler (dakika). `nil` açık uçlu.
    public static let plannedMinuteChoices: [Int?] = [25, 50, 90, nil]

    /// `nonisolated`: varsayılan MainActor izolasyonu deinit'i de izole eder ve iç içe
    /// izole deinit zinciri (Engine → Reminder → Preferences) task bağlamı olmayan
    /// senkron kodda Swift runtime'ın back-deploy yolunda çöker (macOS 15 hedefi).
    nonisolated deinit {}

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.focusShortcutEnabled: true,
            Keys.focusShortcutName: "",
            Keys.focusEndShortcutName: "",
            Keys.musicEnabled: false,
            Keys.opensNotes: false,
            Keys.notifyOnPlannedEnd: true,
            Keys.playSound: false,
            Keys.lastPlannedMinutes: 25,
        ])
    }

    /// Oturum başlarken Rahatsız Etmeyin kısayolunu çalıştır. Varsayılan: **açık**.
    /// Kısayol adı boşsa adım atlanır ve panelde ipucu görünür.
    public var focusShortcutEnabled: Bool {
        get { access(keyPath: \.focusShortcutEnabled); return defaults.bool(forKey: Keys.focusShortcutEnabled) }
        set { withMutation(keyPath: \.focusShortcutEnabled) { defaults.set(newValue, forKey: Keys.focusShortcutEnabled) } }
    }

    /// Oturum başlarken çalıştırılan kısayolun adı. Boş = bağlı değil.
    public var focusShortcutName: String {
        get { access(keyPath: \.focusShortcutName); return defaults.string(forKey: Keys.focusShortcutName) ?? "" }
        set { withMutation(keyPath: \.focusShortcutName) { defaults.set(newValue, forKey: Keys.focusShortcutName) } }
    }

    /// Oturum biterken çalıştırılan kısayolun adı (Odak'ı kapatmak için). Boş = yok.
    public var focusEndShortcutName: String {
        get { access(keyPath: \.focusEndShortcutName); return defaults.string(forKey: Keys.focusEndShortcutName) ?? "" }
        set { withMutation(keyPath: \.focusEndShortcutName) { defaults.set(newValue, forKey: Keys.focusEndShortcutName) } }
    }

    /// Kısayol etkisi gerçekten uygulanabilir mi: açık **ve** ad dolu.
    public var isFocusShortcutConfigured: Bool {
        focusShortcutEnabled && !focusShortcutName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Oturumla birlikte müzik istensin mi. Varsayılan: **kapalı**.
    /// Now Playing modülü `edgelarkSessionDidStart` ile bu değeri alır.
    public var musicEnabled: Bool {
        get { access(keyPath: \.musicEnabled); return defaults.bool(forKey: Keys.musicEnabled) }
        set { withMutation(keyPath: \.musicEnabled) { defaults.set(newValue, forKey: Keys.musicEnabled) } }
    }

    /// Oturum başlarken Notlar panelini aç. Varsayılan: **kapalı** — Başla'ya
    /// basınca basılan panelin kapanıp ekranın başka yerinde Notlar'ın açılması
    /// hata gibi görünüyordu.
    public var opensNotes: Bool {
        get { access(keyPath: \.opensNotes); return defaults.bool(forKey: Keys.opensNotes) }
        set { withMutation(keyPath: \.opensNotes) { defaults.set(newValue, forKey: Keys.opensNotes) } }
    }

    /// Planlanan süre dolunca sistem bildirimi gönder. Varsayılan: **açık**.
    public var notifyOnPlannedEnd: Bool {
        get { access(keyPath: \.notifyOnPlannedEnd); return defaults.bool(forKey: Keys.notifyOnPlannedEnd) }
        set { withMutation(keyPath: \.notifyOnPlannedEnd) { defaults.set(newValue, forKey: Keys.notifyOnPlannedEnd) } }
    }

    /// Bildirim sesi. Varsayılan: **kapalı**.
    public var playSound: Bool {
        get { access(keyPath: \.playSound); return defaults.bool(forKey: Keys.playSound) }
        set { withMutation(keyPath: \.playSound) { defaults.set(newValue, forKey: Keys.playSound) } }
    }

    /// Son seçilen planlanan süre (dakika); `nil` açık uçlu. Seçici bunu hatırlar.
    public var lastPlannedMinutes: Int? {
        get {
            access(keyPath: \.lastPlannedMinutes)
            let value = defaults.integer(forKey: Keys.lastPlannedMinutes)
            return value > 0 ? value : nil
        }
        set {
            withMutation(keyPath: \.lastPlannedMinutes) {
                defaults.set(newValue ?? 0, forKey: Keys.lastPlannedMinutes)
            }
        }
    }
}
