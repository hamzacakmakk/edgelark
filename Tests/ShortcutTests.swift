import AppKit
import Carbon.HIToolbox
import XCTest

@testable import Edgelark

/// Global kısayolların modeli: kalıcı biçim, görünen ad, geçerlilik ve eylem
/// kimlikleri. `HotKeyCenter` sisteme kayıt yaptığı için burada test edilmez;
/// test edilen, kaydı besleyen saf mantıktır.
nonisolated final class ShortcutTests: XCTestCase {
    @MainActor
    func testKaliciBicimGidipGeliyor() {
        let shortcut = EdgelarkShortcut(keyCode: 9, modifiers: [.control, .option])
        let restored = EdgelarkShortcut(storageString: shortcut.storageString)
        XCTAssertEqual(restored, shortcut)
    }

    @MainActor
    func testBozukKaliciBicimNilDoner() {
        XCTAssertNil(EdgelarkShortcut(storageString: ""))
        XCTAssertNil(EdgelarkShortcut(storageString: "abc"))
        XCTAssertNil(EdgelarkShortcut(storageString: "1:2:3"))
    }

    /// Yalnız ⌘⌥⌃⇧ saklanır: Caps Lock ya da fn ile kaydedilen bir kısayol
    /// Carbon'a gönderilemez, sessizce düşerdi.
    @MainActor
    func testYalnizIzinliDegistiriciler() {
        let shortcut = EdgelarkShortcut(keyCode: 9, modifiers: [.command, .capsLock, .function, .numericPad])
        XCTAssertEqual(shortcut.modifiers, .command)
    }

    @MainActor
    func testGorunenAdAppleSirasinda() {
        let shortcut = EdgelarkShortcut(keyCode: 9, modifiers: [.command, .control, .option, .shift])
        XCTAssertEqual(shortcut.displayString, "⌃⌥⇧⌘V")
    }

    @MainActor
    func testBosluktusuAdlandirilir() {
        let shortcut = EdgelarkShortcut(keyCode: 49, modifiers: [.option])
        XCTAssertEqual(shortcut.displayString, "⌥Boşluk")
    }

    /// Değiştiricisiz kısayol her yazarken tetiklenirdi; geçersiz sayılır.
    @MainActor
    func testDegistiricisizKisayolGecersiz() {
        XCTAssertFalse(EdgelarkShortcut(keyCode: 9, modifiers: []).isValid)
        XCTAssertTrue(EdgelarkShortcut(keyCode: 9, modifiers: [.command]).isValid)
    }

    @MainActor
    func testTaninmayanTusGecersiz() {
        XCTAssertFalse(EdgelarkShortcut(keyCode: 9_999, modifiers: [.command]).isValid)
    }

    @MainActor
    func testCarbonDegistiriciMaskesi() {
        let shortcut = EdgelarkShortcut(keyCode: 9, modifiers: [.command, .option])
        XCTAssertEqual(shortcut.carbonModifiers & UInt32(cmdKey), UInt32(cmdKey))
        XCTAssertEqual(shortcut.carbonModifiers & UInt32(optionKey), UInt32(optionKey))
        XCTAssertEqual(shortcut.carbonModifiers & UInt32(shiftKey), 0)
    }

    @MainActor
    func testEylemKimligiGidipGeliyor() {
        for action in ShortcutManager.orderedActions {
            XCTAssertEqual(ShortcutAction(storageKey: action.storageKey), action)
        }
    }

    @MainActor
    func testBilinmeyenEylemKimligiNil() {
        XCTAssertNil(ShortcutAction(storageKey: "saçma"))
    }

    /// Kutudan çıkan bileşimler çakışmamalı — iki eylem aynı tuşa düşerse biri
    /// hiç kaydolmaz ve kullanıcı sebebini anlamaz.
    @MainActor
    func testVarsayilanlarBirbiriyleCakismiyor() {
        let shortcuts = ShortcutManager.orderedActions.compactMap { ShortcutManager.defaults[$0] }
        XCTAssertEqual(shortcuts.count, ShortcutManager.orderedActions.count, "Her eylemin varsayılanı olmalı")
        XCTAssertEqual(Set(shortcuts).count, shortcuts.count, "Varsayılanlar birbirinden farklı olmalı")
        for shortcut in shortcuts {
            XCTAssertTrue(shortcut.isValid, "Geçersiz varsayılan: \(shortcut.storageString)")
        }
    }

    // MARK: Komut paleti araması

    @MainActor
    private func command(_ title: String) -> EdgelarkCommand {
        EdgelarkCommand(id: title, title: title, symbolName: "square", run: {})
    }

    @MainActor
    func testAramaHarfleriAtlayabilir() {
        XCTAssertTrue(command("Pano").matches("pno"))
        XCTAssertTrue(command("Kenar Panellerini Yenile").matches("kpy"))
        XCTAssertFalse(command("Pano").matches("xyz"))
    }

    /// Türkçe karakter farkı aramayı bozmamalı: "calan" da "Çalan"ı bulmalı.
    @MainActor
    func testAramaTurkceKarakterDuyarsiz() {
        XCTAssertTrue(command("Çalan").matches("calan"))
        XCTAssertTrue(command("Kısayolları Düzenle").matches("kisayol"))
    }

    @MainActor
    func testBastanEslesenUsttedir() {
        XCTAssertLessThan(command("Pano").rank("pa"), command("Kapat Pano").rank("pa"))
    }

    // MARK: Zone aç/kapa

    /// Kısayola ikinci kez basmak paneli kaldırır.
    @MainActor
    func testAcikZoneTekrarIstenincePasifOlur() {
        let zone = Zone(.bottom, .end)
        var state = ZoneHoverState()

        _ = state.open(zone, at: 0)
        XCTAssertTrue(state.phase(for: zone).isOpen)

        _ = state.dismiss(zone, at: 1)
        XCTAssertFalse(state.phase(for: zone).isOpen)
    }
}
