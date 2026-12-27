import SwiftUI

/// Küçük yuvarlak rozet: peek şeridindeki sayı, bölüm başlığındaki adet, kısa durum.
///
/// Tek stil: `Font.edgelarkBadge` ölçeği, `tint` renginde metin ve aynı rengin soluk
/// dolgusu. Modüller kendi rozetini uydurmaz.
public struct EdgelarkBadge: View {
    private let text: String
    private let tint: Color

    @Environment(\.colorSchemeContrast) private var contrast

    /// - Parameters:
    ///   - text: Çok kısa metin — sayı, kısaltma, tek kelime.
    ///   - tint: Metin rengi; dolgu bunun soluk hâlidir. Varsayılan ikincil renk.
    public init(_ text: String, tint: Color = .secondary) {
        self.text = text
        self.tint = tint
    }

    public var body: some View {
        Text(text)
            .font(.edgelarkBadge)
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(.horizontal, Metrics.badgeInsetHorizontal)
            .padding(.vertical, Metrics.badgeInsetVertical)
            .background(Capsule(style: .continuous).fill(tint.opacity(fillOpacity)))
            // Increase Contrast açıkken soluk dolgu kayboluyor; kapsülün sınırı
            // kenarla belirtilir, dolgu da bir tık koyulaşır.
            .overlay {
                if contrast == .increased {
                    Capsule(style: .continuous)
                        .strokeBorder(tint.opacity(BadgeInk.border), lineWidth: Metrics.hairlineStrong)
                }
            }
            .accessibilityLabel(text)
    }

    private var fillOpacity: Double {
        contrast == .increased ? BadgeInk.fillContrast : BadgeInk.fill
    }
}

/// Rozetin dolgu ve kenar opaklıkları.
private enum BadgeInk {
    /// Dolgu çok soluk kalır: metin zaten tam renkte, dolgu koyulaşınca rozet
    /// satırın içinde tıklanabilir bir düğme gibi okunuyor.
    static let fill: Double = 0.14

    /// Increase Contrast açıkken dolgu bir tık koyulaşır.
    static let fillContrast: Double = 0.22

    /// Kontrast modunda kapsülün sınırını belirten kenar.
    static let border: Double = 0.55
}
