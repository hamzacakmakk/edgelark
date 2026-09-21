import SwiftUI

/// Küçük yuvarlak rozet: peek şeridindeki sayı, bölüm başlığındaki adet, kısa durum.
///
/// Tek stil: `.caption2` mono rakam, `tint` renginde metin ve aynı rengin soluk
/// dolgusu. Modüller kendi rozetini uydurmaz.
public struct PerchBadge: View {
    private let text: String
    private let tint: Color

    /// - Parameters:
    ///   - text: Çok kısa metin — sayı, kısaltma, tek kelime.
    ///   - tint: Metin rengi; dolgu bunun soluk hâlidir. Varsayılan ikincil renk.
    public init(_ text: String, tint: Color = .secondary) {
        self.text = text
        self.tint = tint
    }

    public var body: some View {
        Text(text)
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, Metrics.grid * 0.75)
            .padding(.vertical, Metrics.grid / 8)
            .background(Capsule(style: .continuous).fill(tint.opacity(0.14)))
            .accessibilityLabel(text)
    }
}
