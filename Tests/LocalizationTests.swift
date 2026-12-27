import Foundation
import Testing
@testable import Edgelark

/// Arayüzün varsayılan dili İngilizce, ikinci dili Türkçe.
@Suite("Yerelleştirme")
struct LocalizationTests {
    private func table(_ language: String) throws -> [String: String] {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let url = URL(fileURLWithPath: path).appendingPathComponent("Localizable.strings")
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    @Test("Kaynak dil İngilizce, Türkçe katalog paketlenmiş")
    func bundledLanguages() {
        #expect(Bundle.main.developmentLocalization == "en")
        #expect(Bundle.main.localizations.contains("tr"))
    }

    @Test("Hiçbir anahtar Türkçe yazılmamış")
    func keysAreEnglish() throws {
        let turkish = CharacterSet(charactersIn: "çğışÇĞİŞ")
        let offenders = try table("tr").keys.filter { $0.rangeOfCharacter(from: turkish) != nil }
        #expect(offenders.isEmpty, "\(offenders)")
    }

    @Test("Türkçe çeviride yer tutucular kaynakla aynı")
    func placeholdersMatch() throws {
        let pattern = try NSRegularExpression(pattern: "%(?:\\d+\\$)?(lld|ld|d|@|f)")
        func specifiers(_ text: String) -> [String] {
            let clean = text.replacingOccurrences(of: "%%", with: "")
            return pattern.matches(in: clean, range: NSRange(clean.startIndex..., in: clean))
                .compactMap { Range($0.range(at: 1), in: clean).map { String(clean[$0]) } }
                .sorted()
        }
        for (key, value) in try table("tr") {
            #expect(specifiers(key) == specifiers(value), "\(key) → \(value)")
        }
    }
}
