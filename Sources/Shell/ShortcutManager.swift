import AppKit
import Observation

/// Global kısayolların sahibi: varsayılanlar, kullanıcı değişiklikleri, kayıt.
///
/// `HotKeyCenter` yalnız Carbon'la konuşur; hangi eylemin hangi tuşta olduğunu,
/// nelerin çakıştığını ve kullanıcının neyi kapattığını bu sınıf bilir.
///
/// Varsayılanlar bilinçli olarak ⌃⌥ bileşimleridir: ⌘'li bileşimlerin neredeyse
/// hepsi bir uygulamada bir işe yarıyor ve global kısayol onları **çalar**
/// (örneğin ⌥⌘V Finder'da "Buraya Taşı"). ⌃⌥ + harf pratikte boştur.
@MainActor
@Observable
public final class ShortcutManager {
    // Örtük isolated deinit macOS 15 back-deploy shim'inde çöküyor; açık ve nonisolated.
    nonisolated deinit {}

    /// Ayarlar ekranının gösterdiği tek satır.
    public struct Binding: Identifiable, Sendable {
        public let action: ShortcutAction
        public let title: String
        public let symbolName: String
        /// Güncel bileşim; kullanıcı kapattıysa `nil`.
        public let shortcut: EdgelarkShortcut?
        /// Sistem bu bileşimi vermedi (başka uygulama kullanıyor).
        public let isConflicting: Bool

        public var id: String { action.id }
    }

    /// Kutudan çıkan bileşimler.
    public static let defaults: [ShortcutAction: EdgelarkShortcut] = [
        .commandPalette: EdgelarkShortcut(keyCode: 49, modifiers: [.option]),            // ⌥Boşluk
        .openModule(.agentHUD): EdgelarkShortcut(keyCode: 0, modifiers: [.control, .option]),   // ⌃⌥A
        .openModule(.calendar): EdgelarkShortcut(keyCode: 8, modifiers: [.control, .option]),   // ⌃⌥C
        .openModule(.notes): EdgelarkShortcut(keyCode: 45, modifiers: [.control, .option]),     // ⌃⌥N
        .openModule(.nowPlaying): EdgelarkShortcut(keyCode: 46, modifiers: [.control, .option]), // ⌃⌥M
        .openModule(.session): EdgelarkShortcut(keyCode: 31, modifiers: [.control, .option]),   // ⌃⌥O
        .openModule(.shelf): EdgelarkShortcut(keyCode: 1, modifiers: [.control, .option]),      // ⌃⌥S
        .openModule(.clipboard): EdgelarkShortcut(keyCode: 9, modifiers: [.control, .option]),  // ⌃⌥V
    ]

    /// Ayarlar'daki sıra: önce palet, sonra modüller (kayıt sırası).
    public static let orderedActions: [ShortcutAction] = [
        .commandPalette,
        .openModule(.agentHUD),
        .openModule(.notes),
        .openModule(.session),
        .openModule(.nowPlaying),
        .openModule(.shelf),
        .openModule(.clipboard),
        .openModule(.calendar),
    ]

    /// Sistem bileşimi vermediği eylemler. Ayarlar bunu uyarı olarak gösterir.
    public private(set) var conflicting: Set<String> = []

    @ObservationIgnored private let settings: EdgelarkSettings
    @ObservationIgnored private let center: HotKeyCenter
    @ObservationIgnored private var handler: ((ShortcutAction) -> Void)?
    /// Modül başlığı ve simgesi; Ayarlar satırlarını adlandırmak için.
    @ObservationIgnored private var descriptors: [ModuleID: ModuleDescriptor] = [:]

    public init(settings: EdgelarkSettings = .shared, center: HotKeyCenter = .shared) {
        self.settings = settings
        self.center = center
    }

    // MARK: Yaşam döngüsü

    /// Kısayolları kaydeder. `handler` tetiklenen eylemi alır.
    public func start(modules: [ModuleDescriptor], handler: @escaping (ShortcutAction) -> Void) {
        self.handler = handler
        descriptors = Dictionary(uniqueKeysWithValues: modules.map { ($0.id, $0) })
        reregisterAll()
    }

    /// Tüm kısayolları bırakır (uygulama kapanırken).
    public func stop() {
        center.unregisterAll()
        conflicting.removeAll()
    }

    // MARK: Okuma

    /// Eylemin güncel bileşimi; kullanıcı kapattıysa `nil`.
    public func shortcut(for action: ShortcutAction) -> EdgelarkShortcut? {
        let stored = settings.shortcutBindings[action.storageKey]
        if let stored {
            // Boş dize = kullanıcı bilerek kapattı.
            return stored.isEmpty ? nil : EdgelarkShortcut(storageString: stored)
        }
        return Self.defaults[action]
    }

    /// Eylem varsayılanında mı?
    public func isDefault(_ action: ShortcutAction) -> Bool {
        settings.shortcutBindings[action.storageKey] == nil
    }

    /// Hepsi varsayılanda mı?
    public var usesDefaults: Bool { settings.shortcutBindings.isEmpty }

    /// Ayarlar ekranının listesi.
    public var bindings: [Binding] {
        Self.orderedActions.map { action in
            Binding(
                action: action,
                title: title(for: action),
                symbolName: symbolName(for: action),
                shortcut: shortcut(for: action),
                isConflicting: conflicting.contains(action.id)
            )
        }
    }

    /// Bu bileşim başka bir eyleme mi atanmış? Atanmışsa o eylem döner.
    public func owner(of shortcut: EdgelarkShortcut, excluding action: ShortcutAction) -> ShortcutAction? {
        Self.orderedActions.first { $0 != action && self.shortcut(for: $0) == shortcut }
    }

    // MARK: Yazma

    /// Bileşimi değiştirir. `nil` kısayolu kapatır.
    public func setShortcut(_ shortcut: EdgelarkShortcut?, for action: ShortcutAction) {
        var bindings = settings.shortcutBindings
        bindings[action.storageKey] = shortcut?.storageString ?? ""
        settings.shortcutBindings = bindings
        reregisterAll()
    }

    /// Eylemi varsayılanına döndürür.
    public func resetShortcut(for action: ShortcutAction) {
        var bindings = settings.shortcutBindings
        bindings.removeValue(forKey: action.storageKey)
        settings.shortcutBindings = bindings
        reregisterAll()
    }

    /// Tüm kısayolları varsayılana döndürür.
    public func resetAll() {
        settings.shortcutBindings = [:]
        reregisterAll()
    }

    // MARK: Kayıt

    private func reregisterAll() {
        center.unregisterAll()
        var failed: Set<String> = []
        for action in Self.orderedActions {
            guard let shortcut = shortcut(for: action) else { continue }
            let ok = center.register(shortcut, for: action.id) { [weak self] in
                self?.handler?(action)
            }
            if !ok { failed.insert(action.id) }
        }
        conflicting = failed
        let count = Self.orderedActions.count - failed.count
        EdgelarkLog.shell.info("Shortcuts installed: \(count, privacy: .public) registered")
    }

    // MARK: Adlandırma

    private func title(for action: ShortcutAction) -> String {
        switch action {
        case .commandPalette: String(localized: "Command palette")
        case let .openModule(id): descriptors[id]?.title ?? id.rawValue
        }
    }

    private func symbolName(for action: ShortcutAction) -> String {
        switch action {
        case .commandPalette: "command"
        case let .openModule(id): descriptors[id]?.symbolName ?? "square"
        }
    }
}
