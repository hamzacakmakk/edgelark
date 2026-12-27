import Foundation

/// Kısayollar (Shortcuts) komut satırı köprüsü.
///
/// macOS'ta Rahatsız Etmeyin / Odak için herkese açık bir API yok. Edgelark bu yüzden
/// kullanıcının Kısayollar'da oluşturduğu bir kısayolu `shortcuts run "<ad>"` ile
/// çalıştırır. Süreç MainActor dışında, `ProcessRunner`'ın kullanıcı kuyruğunda koşar
/// (bağlam çözümlemesinin `git`/`ps` kuyruğunu tıkamaz); 3 saniyede bitmezse öldürülür. Edgelark kullanıcının adına başka hiçbir şey çalıştırmaz.
nonisolated public enum FocusShortcuts {
    /// `shortcuts` aracının yolu. `PATH` araması yapılmaz.
    public static let executable = "/usr/bin/shortcuts"

    /// Çalıştırma için üst sınır.
    public static let timeout: TimeInterval = 3

    /// `shortcuts` bu makinede var mı?
    public static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: executable)
    }

    /// Kullanıcının kısayollarını listeler (`shortcuts list`). Araç yoksa veya
    /// hata olursa boş dizi.
    public static func list() async -> [String] {
        guard let output = await ProcessRunner.run(executable, ["list"], timeout: timeout, lane: .user),
              output.isUsable
        else { return [] }
        return parseList(output.text)
    }

    /// Verilen adlı kısayolu çalıştırır (`shortcuts run "<ad>"`).
    /// - Returns: Süreç sıfırla çıktıysa `true`; araç yoksa, ad boşsa, hata veya
    ///   zaman aşımı olduysa `false`.
    public static func run(_ name: String) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let output = await ProcessRunner.run(executable, ["run", trimmed], timeout: timeout, lane: .user) else {
            return false
        }
        return output.isUsable
    }

    /// `shortcuts list` çıktısını satır satır kısayol adlarına çevirir.
    /// Boş satırlar atılır, adlar yerel sıralamayla dizilir.
    public static func parseList(_ text: String) -> [String] {
        let names = text
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Ayarlar/popover'da gösterilen üç satırlık kurulum tarifi.
    public static let setupInstructions: [String] = [
        String(localized: "Create a new shortcut in the Shortcuts app."),
        String(localized: "Add the \"Set Focus\" action: Turn Do Not Disturb On until Turned Off."),
        String(localized: "Name the shortcut, then pick it from the list below or type its name."),
    ]
}
