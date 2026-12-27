import AppKit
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
                .font(.edgelarkCaption)
                .foregroundStyle(.secondary)
            if let badge {
                EdgelarkBadge(badge, tint: tint)
            }
        }
    }
}

/// Peek şeridinin canlılık durumu.
///
/// Belirsiz olması bilinçli: bir agent'ın ne kadar süreceği bilinmiyor, yüzdeli
/// bir çubuk uydurma olurdu. Şerit yalnız "bir iş sürüyor" der, ne kadar kaldığını
/// iddia etmez.
public enum PeekActivity: Equatable, Sendable {
    /// Hareket yok.
    case idle
    /// Bir iş sürüyor; şerit boyunca bir parlaklık gezinir.
    case running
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
    private let activity: PeekActivity
    private let content: Content

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Gezinen parlaklığın konumu (0…1). Yalnız ``PeekActivity/running`` iken kurulur.
    @State private var sweepPhase: CGFloat = 0

    /// - Parameters:
    ///   - edge: Şeridin yaslandığı ekran kenarı.
    ///   - tint: Kapsülün rengi.
    ///   - activity: Şerit canlı mı? Varsayılan ``PeekActivity/idle`` — mevcut
    ///     modüller değişmeden çalışsın diye.
    ///   - content: Çipin içeriği; birden fazla öğe kenara göre yan yana ya da alt alta dizilir.
    public init(
        edge: ScreenEdge,
        tint: Color = .secondary,
        activity: PeekActivity = .idle,
        @ViewBuilder content: () -> Content
    ) {
        self.edge = edge
        self.tint = tint
        self.activity = activity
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
        .edgelarkScreenEdge(edge)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Kenar boyunca uzanan çizgi.
    ///
    /// Uçları sönen bir gradyan kullanılıyor: şerit ekran kenarında sürekli
    /// durduğu için kesik uçlarda göz takılıyor, sönünce kenara karışıp
    /// "orada bir şey var" demekle yetiniyor. Ortadaki parlaklık da tam opak
    /// değil — her zaman görünen bir eleman dikkat çalmamalı.
    ///
    /// Increase Contrast açıkken gradyan düşer, çizgi düz renge döner: orada
    /// sönen uç okunurluğu düşürüyor.
    private var bar: some View {
        Capsule(style: .continuous)
            .fill(barFill)
            .overlay { sweep }
            // Parlaklık kapsülün dışına taşmasın; şeridin ucu keskinleşmemeli.
            .clipShape(Capsule(style: .continuous))
            .frame(
                width: edge.isHorizontal ? Metrics.peekLength : Metrics.peekThickness,
                height: edge.isHorizontal ? Metrics.peekThickness : Metrics.peekLength
            )
            // Şeridin duvar kâğıdından ayrılması için minik bir temas gölgesi;
            // açık duvar kâğıtlarında ikincil renk tek başına eriyordu.
            .shadow(
                color: Color(nsColor: .shadowColor).opacity(SurfaceInk.contactOpacity),
                radius: Metrics.shadowContact * EdgelarkElevation.chip.shadowScale
            )
    }

    /// Şerit boyunca gezinen parlaklık.
    ///
    /// Yalnız bir iş koşarken çizilir: her zaman ekranda duran bir elemanı sürekli
    /// oynatmak dikkat çalar. Reduce Motion açıkken hiç oynamaz — o durumda
    /// "koşuyor" bilgisini şeridin rengi taşır (`tint` zaten accent'a döner).
    /// Increase Contrast'ta da düşer; orada gezinen gradyan okunurluğu bozuyor.
    @ViewBuilder private var sweep: some View {
        if activity == .running, !reduceMotion, contrast != .increased {
            GeometryReader { proxy in
                let span = edge.isHorizontal ? proxy.size.width : proxy.size.height
                let travel = span + Metrics.peekSweepLength
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: tint.opacity(0), location: 0),
                                .init(color: tint.opacity(SurfaceInk.peekSweep), location: 0.5),
                                .init(color: tint.opacity(0), location: 1),
                            ],
                            startPoint: edge.isHorizontal ? .leading : .top,
                            endPoint: edge.isHorizontal ? .trailing : .bottom
                        )
                    )
                    .frame(
                        width: edge.isHorizontal ? Metrics.peekSweepLength : nil,
                        height: edge.isHorizontal ? nil : Metrics.peekSweepLength
                    )
                    .offset(
                        x: edge.isHorizontal ? -Metrics.peekSweepLength + travel * sweepPhase : 0,
                        y: edge.isHorizontal ? 0 : -Metrics.peekSweepLength + travel * sweepPhase
                    )
            }
            .onAppear {
                sweepPhase = 0
                withAnimation(.linear(duration: Motion.peekSweepDuration).repeatForever(autoreverses: false)) {
                    sweepPhase = 1
                }
            }
        }
    }

    private var barFill: AnyShapeStyle {
        guard contrast != .increased else { return AnyShapeStyle(tint) }
        return AnyShapeStyle(
            LinearGradient(
                stops: [
                    .init(color: tint.opacity(SurfaceInk.peekFade), location: 0),
                    .init(color: tint.opacity(SurfaceInk.peekCore), location: 0.5),
                    .init(color: tint.opacity(SurfaceInk.peekFade), location: 1),
                ],
                startPoint: edge.isHorizontal ? .leading : .top,
                endPoint: edge.isHorizontal ? .trailing : .bottom
            )
        )
    }

    private var chip: some View {
        EdgelarkSurface(cornerRadius: Metrics.cornerInner, elevation: .chip) {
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
