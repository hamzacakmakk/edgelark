import SwiftUI

// GEÇİCİ İSKELET — BİRLEŞTİRMEDE SİLİNECEK
//
// `docs/design/design-system-api.md` sözleşmesindeki tiplerden yalnız Shell'in
// kullandıkları (Metrics, Motion, PerchSurface, PeekStrip) burada asgari biçimde
// uygulanmıştır. DesignSystem iş kolu gerçek dosyaları (`Tokens.swift`, `Glass.swift`,
// `Chrome.swift` …) eklediğinde bu dosyanın tamamı silinir; imzalar birebir aynıdır,
// dolayısıyla Shell tarafında değişiklik gerekmez.

/// 8 pt grid ve panel ölçüleri.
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

/// Yalnız Apple spring'leri. Custom easing yasak (PLAN.md bölüm 5, madde 4).
public enum Motion {
    /// Panel aç/kapa.
    public static let panel: Animation = .snappy(duration: 0.28)
    /// Sayı ve oran geçişleri.
    public static let value: Animation = .smooth(duration: 0.22)
    /// Onay, tamamlanma.
    public static let confirm: Animation = .bouncy(duration: 0.32)

    /// Reduce Motion açıksa spring yerine sade bir fade döner.
    public static func adaptive(_ base: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : base
    }
}

/// Panelin cam katmanı. Gerçek uygulamada macOS 26'da `.glassEffect()`,
/// macOS 15'te `NSVisualEffectView(.hudWindow)` kullanılır.
public struct PerchSurface<Content: View>: View {
    private let cornerRadius: CGFloat
    private let tint: Color?
    private let content: Content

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
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(tint ?? .clear)
                            .opacity(tint == nil ? 0 : 0.12)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(.separator, lineWidth: Metrics.hairline)
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

public extension View {
    /// Yakın duran cam elemanları gruplar (macOS 26'da `NSGlassEffectContainerView`).
    func perchGlassGroup(spacing: CGFloat = Metrics.grid) -> some View {
        padding(spacing / 2)
    }
}

/// Kapalı hâldeki ipucu şeridi. Asla etkileşimli değildir.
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
        content
            .padding(.horizontal, Metrics.grid / 2)
            .background {
                Capsule(style: .continuous).fill(.regularMaterial)
            }
            .foregroundStyle(tint)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }

    @ViewBuilder private var content: some View {
        if edge.isHorizontal {
            HStack(spacing: Metrics.grid / 2) {
                Image(systemName: symbol).imageScale(.small)
                if let badge { Text(badge).font(.caption) }
            }
        } else {
            VStack(spacing: Metrics.grid / 2) {
                Image(systemName: symbol).imageScale(.small)
                if let badge { Text(badge).font(.caption) }
            }
        }
    }
}
