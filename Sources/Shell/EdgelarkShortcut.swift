import AppKit
import Carbon.HIToolbox

/// Global bir kısayol tuş bileşimi.
///
/// `keyCode` fiziksel tuştur (klavye düzeninden bağımsız), `modifiers` ise
/// `NSEvent.ModifierFlags`'in cihaz bağımsız alt kümesidir. Kalıcı biçim
/// `"<modifiers>:<keyCode>"` — plist'te okunabilir kalsın diye düz metin.
nonisolated public struct EdgelarkShortcut: Hashable, Sendable {
    /// Fiziksel tuş kodu (`kVK_ANSI_V` gibi).
    public let keyCode: UInt16
    /// Değiştiricilerin ham değeri. `NSEvent.ModifierFlags` `Hashable` değil,
    /// bu yüzden saklanan biçim ham `UInt`.
    public let modifierFlags: UInt

    /// Değiştirici tuşlar; yalnız ⌘⌥⌃⇧ saklanır.
    public var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlags) }

    public init(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifierFlags = modifiers.intersection(Self.allowedModifiers).rawValue
    }

    /// Saklanan ve karşılaştırılan değiştiriciler. `capsLock`, `function` ve
    /// `numericPad` dışarıda: Carbon onları global kısayolda taşımaz.
    public static let allowedModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// En az bir değiştirici olmalı; yoksa kısayol her yazarken tetiklenir.
    public var isValid: Bool {
        !modifiers.isEmpty && Self.keyName(for: keyCode) != nil
    }

    // MARK: Kalıcı biçim

    /// `"1572864:9"` gibi.
    public var storageString: String { "\(modifierFlags):\(keyCode)" }

    /// Kalıcı biçimden okur; bozuksa `nil`.
    public init?(storageString: String) {
        let parts = storageString.split(separator: ":")
        guard parts.count == 2,
              let rawModifiers = UInt(parts[0]),
              let code = UInt16(parts[1])
        else { return nil }
        self.init(keyCode: code, modifiers: NSEvent.ModifierFlags(rawValue: rawModifiers))
    }

    // MARK: Görünen ad

    /// Menülerdeki gibi: `⌥⌘V`. Sıra Apple'ın sırası (⌃⌥⇧⌘).
    public var displayString: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        text += Self.keyName(for: keyCode) ?? "?"
        return text
    }

    // MARK: Carbon köprüsü

    /// `RegisterEventHotKey`'in beklediği değiştirici maskesi.
    public var carbonModifiers: UInt32 {
        var mask: UInt32 = 0
        if modifiers.contains(.command) { mask |= UInt32(cmdKey) }
        if modifiers.contains(.option) { mask |= UInt32(optionKey) }
        if modifiers.contains(.control) { mask |= UInt32(controlKey) }
        if modifiers.contains(.shift) { mask |= UInt32(shiftKey) }
        return mask
    }

    /// Tuş kodunun görünen adı; tanınmayan tuşta `nil` (kısayol geçersiz sayılır).
    ///
    /// Harf ve rakamlar ANSI düzeninden okunur. Edgelark'ın kısayolları fiziksel tuşa
    /// bağlıdır: Türkçe Q klavyede de aynı tuş çalışır, yalnız etiket ANSI'dir.
    public static func keyName(for keyCode: UInt16) -> String? {
        names[Int(keyCode)]
    }

    private static let names: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_Space: String(localized: "Space"), kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Backslash: "\\",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_Grave: "`",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
        kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12",
    ]
}

// MARK: - Eylemler

/// Bir kısayolun tetiklediği iş.
///
/// Modül açmak ve komut paletini çağırmak dışında bir eylem yok — kısayol
/// sisteminin tamamı bu iki şeyden ibaret, gerisi paletin içinde yaşar.
nonisolated public enum ShortcutAction: Hashable, Sendable, Identifiable {
    /// Modülün zone'unu açar (pinli).
    case openModule(ModuleID)
    /// Komut paletini açar.
    case commandPalette

    public var id: String {
        switch self {
        case let .openModule(module): "module.\(module.rawValue)"
        case .commandPalette: "palette"
        }
    }

    /// Kalıcı ayar anahtarı.
    public var storageKey: String { id }

    public init?(storageKey: String) {
        if storageKey == "palette" {
            self = .commandPalette
        } else if storageKey.hasPrefix("module.") {
            self = .openModule(ModuleID(String(storageKey.dropFirst("module.".count))))
        } else {
            return nil
        }
    }
}
