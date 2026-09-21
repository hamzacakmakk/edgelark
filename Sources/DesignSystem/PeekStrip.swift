import SwiftUI

/// Kapalı hâldeki ipucu: kenara yaslanmış ince şerit, yanında modülün sembolü ve
/// isteğe bağlı rozeti.
///
/// Asla etkileşimli değildir — tıklama ve isabet testi kapalıdır, VoiceOver'dan
/// gizlidir. Erişilebilir yüzey panelin kendisidir; peek yalnız görsel bir ipucudur.
///
/// Yön: şerit kenar boyunca uzanır (üst/alt kenarda yatay, yan kenarlarda dikey) ve
/// sembol her zaman ekranın içine bakan tarafta durur. Geometri ``PeekStripLayout``'ta;
/// sembol yerine kapak ya da halka gösteren modüller doğrudan onu kullanır.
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
        PeekStripLayout(edge: edge, tint: tint) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.perchCaption)
                .foregroundStyle(.secondary)
            if let badge {
                PerchBadge(badge, tint: tint)
            }
        }
    }
}

/// Peek şeridinin iskeleti: kenar boyunca uzanan kapsül + ekranın içine bakan
/// tarafta cam bir çip. Çipin içeriği kenara göre yatay ya da dikey dizilir.
///
/// Tüm peek'ler aynı kalınlığı (`Metrics.peekThickness`), aynı çip yarıçapını
/// (`Metrics.cornerInner`) ve aynı çip kalınlığını (`Metrics.peekChip`) paylaşır;
/// modül yalnız çipin içine ne koyacağına karar verir.
public struct PeekStripLayout<Content: View>: View {
    private let edge: ScreenEdge
    private let tint: Color
    private let content: Content

    /// - Parameters:
    ///   - edge: Şeridin yaslandığı ekran kenarı.
    ///   - tint: Kapsülün rengi.
    ///   - content: Çipin içeriği; birden fazla öğe kenara göre yan yana ya da alt alta dizilir.
    public init(edge: ScreenEdge, tint: Color = .secondary, @ViewBuilder content: () -> Content) {
        self.edge = edge
        self.tint = tint
        self.content = content()
    }

    public var body: some View {
        Group {
            if edge.isHorizontal {
                VStack(spacing: Metrics.grid / 2) {
                    if edge == .bottom { chip }
                    bar
                    if edge == .top { chip }
                }
            } else {
                HStack(spacing: Metrics.grid / 2) {
                    if edge == .trailing { chip }
                    bar
                    if edge == .leading { chip }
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

    private var chip: some View {
        PerchSurface(cornerRadius: Metrics.cornerInner) {
            Group {
                if edge.isHorizontal {
                    HStack(spacing: Metrics.grid / 2) { content }
                        .frame(minHeight: Metrics.peekChip)
                } else {
                    VStack(spacing: Metrics.grid / 2) { content }
                        .frame(minWidth: Metrics.peekChip)
                }
            }
            .padding(.horizontal, edge.isHorizontal ? Metrics.grid : Metrics.grid / 2)
            .padding(.vertical, edge.isHorizontal ? Metrics.grid / 2 : Metrics.grid)
        }
    }
}
