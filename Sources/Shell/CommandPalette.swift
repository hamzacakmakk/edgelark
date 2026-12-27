import AppKit
import Observation
import SwiftUI

// MARK: - Komut

/// Paletin çalıştırabileceği tek bir iş.
@MainActor
public struct EdgelarkCommand: Identifiable {
    public let id: String
    public let title: String
    /// Sağda soluk gösterilen bağlam (modülün zone'u, kısayolu vb.).
    public let subtitle: String?
    public let symbolName: String
    /// Eylemin global kısayolu; satırın sağında rozet olarak görünür.
    public let shortcut: EdgelarkShortcut?
    public let run: () -> Void

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String,
        shortcut: EdgelarkShortcut? = nil,
        run: @escaping () -> Void
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.shortcut = shortcut
        self.run = run
    }

    /// Aramaya uyuyor mu? Harf sırası korunduğu sürece aradaki harfler atlanabilir
    /// ("pno" → "Pano"); büyük/küçük ve Türkçe karakter farkı yok sayılır.
    public func matches(_ query: String) -> Bool {
        let needle = Self.fold(query)
        guard !needle.isEmpty else { return true }
        let haystack = Self.fold(title + " " + (subtitle ?? ""))
        var index = haystack.startIndex
        for character in needle {
            guard let found = haystack[index...].firstIndex(of: character) else { return false }
            index = haystack.index(after: found)
        }
        return true
    }

    /// Sıralama puanı: baştan tam eşleşme en üstte.
    public func rank(_ query: String) -> Int {
        let needle = Self.fold(query)
        guard !needle.isEmpty else { return 2 }
        let haystack = Self.fold(title)
        if haystack.hasPrefix(needle) { return 0 }
        if haystack.contains(needle) { return 1 }
        return 2
    }

    /// Aramayı karşılaştırılabilir hâle getirir.
    ///
    /// `diacriticInsensitive` Türkçe'nin ş/ğ/ü/ö/ç'sini halleder ama **noktasız ı
    /// aksanlı bir i değil, ayrı bir harftir** — katlama onu `i`'ye çevirmez ve
    /// "kisayol" yazan biri "Kısayolları"nı bulamazdı. O yüzden elle eşleniyor.
    /// Türkçe yerel ayarı bilerek kullanılmıyor: tr_TR'de `I` → `ı` katlanır ve
    /// sorun tersine döner.
    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
    }
}

// MARK: - Model

/// Paletin durumu: arama metni, süzülmüş liste, seçili satır.
@MainActor
@Observable
public final class CommandPaletteModel {
    nonisolated deinit {}

    /// Tüm komutlar; palet her açıldığında yeniden üretilir.
    public private(set) var commands: [EdgelarkCommand] = []
    /// Arama metni.
    public var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            selection = 0
        }
    }

    /// Seçili satırın `results` içindeki dizini.
    public var selection: Int = 0

    /// Palet kapanmak istiyor (komut çalıştı ya da Escape).
    @ObservationIgnored public var onDismiss: (() -> Void)?

    public init() {}

    /// Aramaya göre süzülmüş ve sıralanmış liste.
    public var results: [EdgelarkCommand] {
        commands
            .filter { $0.matches(query) }
            .enumerated()
            .sorted { lhs, rhs in
                let l = lhs.element.rank(query), r = rhs.element.rank(query)
                // Eşit puanda kayıt sırası korunur; liste her yazışta zıplamasın.
                return l == r ? lhs.offset < rhs.offset : l < r
            }
            .map(\.element)
    }

    /// Paleti yeni komutlarla doldurur ve aramayı sıfırlar.
    public func reload(_ commands: [EdgelarkCommand]) {
        self.commands = commands
        query = ""
        selection = 0
    }

    public func moveSelection(by delta: Int) {
        let count = results.count
        guard count > 0 else { return }
        selection = (selection + delta + count) % count
    }

    /// Seçili komutu çalıştırır ve paleti kapatır.
    public func runSelected() {
        let results = results
        guard results.indices.contains(selection) else { return }
        let command = results[selection]
        onDismiss?()
        command.run()
    }

    public func run(_ command: EdgelarkCommand) {
        onDismiss?()
        command.run()
    }
}
