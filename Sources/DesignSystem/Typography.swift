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

    /// Alt başlık, ipucu ve ikincil metin.
    nonisolated static let perchCaption: Font = .system(.caption)

    /// Sayı, oran, token ve süre gibi hizalanması gereken değerler.
    nonisolated static let perchMono: Font = .system(.caption, design: .monospaced)
}
