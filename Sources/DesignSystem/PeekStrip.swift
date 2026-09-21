import SwiftUI

/// Kapalı hâldeki ipucu: kenara yaslanmış ince şerit, yanında modülün sembolü ve
/// isteğe bağlı rozeti.
///
/// Asla etkileşimli değildir — tıklama ve isabet testi kapalıdır, VoiceOver'dan
/// gizlidir. Erişilebilir yüzey panelin kendisidir; peek yalnız görsel bir ipucudur.
///
/// Yön: şerit kenar boyunca uzanır (üst/alt kenarda yatay, yan kenarlarda dikey) ve
/// sembol her zaman ekranın içine bakan tarafta durur.
public struct PeekStrip: View {
    private let edge: ScreenEdge
    private let symbol: String
    private let tint: Color
    private let badge: String?

    /// - Parameters:
    ///   - edge: Şeridin yaslandığı ekran kenarı; yön bundan türetilir.
    ///   - symbol: Modülün SF Symbol adı.
    ///   - tint: Şeridin rengi. Varsayılan ikincil semantik renk.
    ///   - badge: Şeridin yanında gösterilen çok kısa metin (sayı, kısaltma).
    public init(edge: ScreenEdge, symbol: String, tint: Color = .secondary, badge: String? = nil) {
        self.edge = edge
        self.symbol = symbol
        self.tint = tint
        self.badge = badge
    }

    public var body: some View {
        Group {
            if edge.isHorizontal {
                VStack(spacing: Metrics.grid / 2) {
                    if edge == .bottom { info }
                    bar
                    if edge == .top { info }
                }
            } else {
                HStack(spacing: Metrics.grid / 2) {
                    if edge == .trailing { info }
                    bar
                    if edge == .leading { info }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var bar: some View {
        Capsule(style: .continuous)
            .fill(tint)
            .frame(
                width: edge.isHorizontal ? Metrics.peekLength : Metrics.peekThickness,
                height: edge.isHorizontal ? Metrics.peekThickness : Metrics.peekLength
            )
    }

    private var info: some View {
        PerchSurface(cornerRadius: Metrics.cornerInner) {
            Group {
                if edge.isHorizontal {
                    HStack(spacing: Metrics.grid / 2) { symbolView; badgeView }
                } else {
                    VStack(spacing: Metrics.grid / 2) { symbolView; badgeView }
                }
            }
            .padding(.horizontal, Metrics.grid)
            .padding(.vertical, Metrics.grid / 2)
        }
    }

    private var symbolView: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.hierarchical)
            .font(.perchCaption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var badgeView: some View {
        if let badge {
            Text(badge)
                .font(.perchMono)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
