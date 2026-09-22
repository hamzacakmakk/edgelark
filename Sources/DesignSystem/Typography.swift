import SwiftUI

/// Perch'in tipografi ölçeği. Yalnız semantik ölçekler kullanılır; hardcoded
/// `.system(size:)` yasaktır (`PLAN.md` bölüm 5, madde 1).
///
/// Semantik ölçeklerde kalmak Dynamic Type ve "Increase Contrast" desteğini bedava getirir.
public extension Font {
    /// Panel başlığı — SF Pro Rounded, headline ölçeği.
    nonisolated static let perchPanelTitle: Font = .system(.headline, design: .rounded)

    /// Panel içi satır başlığı.
    nonisolated static let perchRowTitle: Font = .system(.body)

    /// Satırın sağındaki değer. Satır başlığıyla aynı ölçektedir ama rakamları
    /// sabit genişliktir: değer değişirken satırın sağı zıplamasın.
    nonisolated static let perchValue: Font = .system(.body).monospacedDigit()

    /// Alt başlık, ipucu ve ikincil metin.
    nonisolated static let perchCaption: Font = .system(.caption)

    /// Panel içi bölüm başlığı — büyük harfle çizilen yarı kalın caption.
    /// Finder kenar çubuğu / System Settings dili.
    nonisolated static let perchSectionTitle: Font = .system(.caption).weight(.semibold)

    /// Rozet metni: en küçük ölçek, yuvarlak tasarım ve sabit genişlikte rakam.
    /// Yuvarlak tasarım kapsül biçimiyle aynı dili konuşur.
    nonisolated static let perchBadge: Font = .system(.caption2, design: .rounded)
        .weight(.medium)
        .monospacedDigit()

    /// Sayı, oran, token ve süre gibi hizalanması gereken değerler.
    nonisolated static let perchMono: Font = .system(.caption, design: .monospaced)
}
