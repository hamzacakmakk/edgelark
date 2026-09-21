import AppKit
import SwiftUI

// ⚠️ GEÇİCİ DOSYA — Agent HUD'ı derleyebilmek için yazıldı.
//
// `docs/design/design-system-api.md` sözleşmesindeki tipler `Sources/DesignSystem/`
// altında paralel bir iş kolunda yazılıyor. Gerçek dosyalar geldiğinde bu dosya
// **silinir**; imzalar birebir sözleşmeden alındığı için Agent HUD'da değişiklik
// gerekmez.
//
// İçerik: Metrics · Motion · PerchSurface · perchGlassGroup · UsageRing ·
// PerchRow · PanelChrome · PeekStrip · Font uzantıları.

/// 8 pt ızgara ve concentric köşe yarıçapları.
public enum Metrics {
    public static let grid: CGFloat = 8
    public static let gutter: CGFloat = 16
    public static let cornerOuter: CGFloat = 16
    public static let cornerInner: CGFloat = 10
    public static let rowHeight: CGFloat = 28
    public static let peekThickness: CGFloat = 6
    public static let peekLength: CGFloat = 72
    public static let hairline: CGFloat = 1 / 3
}

/// Yalnız Apple spring'leri. Custom easing yasak (`PLAN.md` bölüm 5, madde 4).
public enum Motion {
    /// Panel aç/kapa.
    public static let panel: Animation = .snappy(duration: 0.28)
    /// Sayı ve oran geçişleri.
    public static let value: Animation = .smooth(duration: 0.22)
    /// Onay, tamamlanma.
    public static let confirm: Animation = .bouncy(duration: 0.32)

    /// Reduce Motion açıksa spring yerine sade fade döner.
    public static func adaptive(_ base: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : base
    }
}

/// Cam katman. macOS 26'da `.glassEffect()`, öncesinde `.hudWindow` malzemesi.
public struct PerchSurface<Content: View>: View {
    private let cornerRadius: CGFloat
    private let tint: Color?
    private let content: Content

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        cornerRadius: CGFloat = Metrics.cornerOuter,
        tint: Color? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.tint = tint
        self.content = content()
    }

    public var body: some View {
        content
            .background {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                if reduceTransparency {
                    shape.fill(.background)
                } else {
                    shape.fill(.thinMaterial)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(tint ?? .perchSeparator, lineWidth: Metrics.hairline)
            }
    }
}

public extension View {
    /// Yakın duran cam elemanları gruplar (macOS 26 `NSGlassEffectContainerView`).
    func perchGlassGroup(spacing: CGFloat = Metrics.grid) -> some View {
        padding(spacing / 2)
    }
}

/// Agent HUD'ın ana görseli: çizilmiş tüketim halkası.
public struct UsageRing: View {
    private let progress: Double
    private let diameter: CGFloat
    private let lineWidth: CGFloat
    private let active: Bool
    private let waiting: Bool
    private let tint: Color
    private let label: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    /// - Parameters:
    ///   - progress: 0...1 tüketim oranı.
    ///   - active: içeride dönen ince yay (koşan oturum).
    ///   - waiting: kehribar nabız (girdi bekleniyor).
    public init(
        progress: Double,
        diameter: CGFloat = 28,
        lineWidth: CGFloat = 3,
        active: Bool = false,
        waiting: Bool = false,
        tint: Color = .accentColor,
        label: String? = nil
    ) {
        self.progress = progress
        self.diameter = diameter
        self.lineWidth = lineWidth
        self.active = active
        self.waiting = waiting
        self.tint = tint
        self.label = label
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(progress, 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(Motion.adaptive(Motion.value, reduceMotion: reduceMotion), value: progress)

            if active {
                Circle()
                    .trim(from: 0, to: 0.18)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth / 2, lineCap: .round))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .padding(lineWidth * 1.6)
            }

            if waiting {
                Circle()
                    .fill(.orange)
                    .frame(width: lineWidth * 1.4, height: lineWidth * 1.4)
                    .opacity(spin ? 0.35 : 1)
            }

            if let label {
                Text(label)
                    .font(.perchCaption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: diameter, height: diameter)
        .onAppear {
            guard active || waiting, !reduceMotion else { return }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: waiting)) {
                spin = true
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityValue("yüzde \(Int(progress * 100))")
    }
}

/// System Settings satır dili: solda sembol + başlık, sağda değer.
public struct PerchRow<Trailing: View>: View {
    private let title: String
    private let symbol: String?
    private let subtitle: String?
    private let trailing: Trailing

    public init(
        _ title: String,
        symbol: String? = nil,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.symbol = symbol
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Metrics.grid) {
            if let symbol {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: Metrics.grid * 2)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.perchRowTitle)
                if let subtitle {
                    Text(subtitle)
                        .font(.perchCaption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Metrics.grid)
            trailing
        }
        .frame(minHeight: Metrics.rowHeight)
    }
}

/// Her modülün `expandedView`'ının sarıldığı iskelet.
public struct PanelChrome<Content: View, Actions: View>: View {
    private let title: String
    private let symbol: String
    private let subtitle: String?
    private let content: Content
    private let actions: Actions

    public init(
        title: String,
        symbol: String,
        subtitle: String? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.symbol = symbol
        self.subtitle = subtitle
        self.content = content()
        self.actions = actions()
    }

    public var body: some View {
        PerchSurface {
            VStack(alignment: .leading, spacing: Metrics.grid) {
                HStack(spacing: Metrics.grid) {
                    Image(systemName: symbol)
                        .symbolRenderingMode(.hierarchical)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.perchPanelTitle)
                            .accessibilityAddTraits(.isHeader)
                        if let subtitle {
                            Text(subtitle)
                                .font(.perchCaption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                Divider()
                content
                Spacer(minLength: 0)
                HStack(spacing: Metrics.grid) { actions }
            }
            .padding(Metrics.gutter)
        }
    }
}

/// Kapalı hâldeki ince ipucu şeridi. Asla etkileşimli değildir.
public struct PeekStrip: View {
    private let edge: ScreenEdge
    private let symbol: String
    private let tint: Color
    private let badge: String?

    public init(edge: ScreenEdge, symbol: String, tint: Color = .secondary, badge: String? = nil) {
        self.edge = edge
        self.symbol = symbol
        self.tint = tint
        self.badge = badge
    }

    public var body: some View {
        let content = HStack(spacing: Metrics.grid / 2) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
            if let badge {
                Text(badge).font(.perchCaption)
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, Metrics.grid / 2)

        return Group {
            if edge.isHorizontal {
                content.frame(minWidth: Metrics.peekLength, minHeight: Metrics.peekThickness * 2)
            } else {
                content.frame(minWidth: Metrics.peekThickness * 2, minHeight: Metrics.peekLength)
            }
        }
        .allowsHitTesting(false)
    }
}

public extension Font {
    static let perchPanelTitle: Font = .system(.headline, design: .rounded)
    static let perchRowTitle: Font = .system(.body)
    static let perchCaption: Font = .system(.caption)
    static let perchMono: Font = .system(.caption, design: .monospaced)
}

extension ShapeStyle where Self == Color {
    /// Ayırıcı çizgiler için semantik renk.
    static var perchSeparator: Color { Color(nsColor: .separatorColor) }
}
