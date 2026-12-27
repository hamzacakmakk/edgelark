import SwiftUI

/// Edgelark'ın tipografi ölçeği. Yalnız semantik ölçekler kullanılır; hardcoded
/// `.system(size:)` yasaktır (`PLAN.md` bölüm 5, madde 1).
///
/// Semantik ölçeklerde kalmak Dynamic Type ve "Increase Contrast" desteğini bedava getirir.
public extension Font {
    /// Panel başlığı — SF Pro Rounded, headline ölçeği.
    nonisolated static let edgelarkPanelTitle: Font = .system(.headline, design: .rounded)

    /// Panel içi satır başlığı.
    nonisolated static let edgelarkRowTitle: Font = .system(.body)

    /// Satırın sağındaki değer. Satır başlığıyla aynı ölçektedir ama rakamları
    /// sabit genişliktir: değer değişirken satırın sağı zıplamasın.
    nonisolated static let edgelarkValue: Font = .system(.body).monospacedDigit()

    /// Alt başlık, ipucu ve ikincil metin.
    nonisolated static let edgelarkCaption: Font = .system(.caption)

    /// Panel içi bölüm başlığı — büyük harfle çizilen yarı kalın caption.
    /// Finder kenar çubuğu / System Settings dili.
    nonisolated static let edgelarkSectionTitle: Font = .system(.caption).weight(.semibold)

    /// Rozet metni: en küçük ölçek, yuvarlak tasarım ve sabit genişlikte rakam.
    /// Yuvarlak tasarım kapsül biçimiyle aynı dili konuşur.
    nonisolated static let edgelarkBadge: Font = .system(.caption2, design: .rounded)
        .weight(.medium)
        .monospacedDigit()

    /// Sayı, oran, token ve süre gibi hizalanması gereken değerler.
    nonisolated static let edgelarkMono: Font = .system(.caption, design: .monospaced)
}
