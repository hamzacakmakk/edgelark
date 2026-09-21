import SwiftUI

// ⚠️ GEÇİCİ DOSYA — SİLİNECEK
//
// `docs/design/design-system-api.md` sözleşmesinin Notlar modülünün ihtiyaç duyduğu
// en küçük alt kümesi. Gerçek DesignSystem paralel bir iş kolunda yazılıyor; o iş
// birleşince bu dosya olduğu gibi silinir (aynı isimler iki kez tanımlanamaz).
//
// Burada yalnız derlemenin yürümesi için gereken tipler var: Metrics, Motion,
// Font uzantıları, PerchRow, PanelChrome, PeekStrip. Görsel davranış kasten sade —
// Notlar modülü bu tiplerin *imzasına* bağımlı, gövdesine değil.

/// 8 pt grid ve panel ölçüleri.
nonisolated public enum Metrics {
    public static let grid: CGFloat = 8
    public static let gutter: CGFloat = 16
    public static let cornerOuter: CGFloat = 16
    public static let cornerInner: CGFloat = 10
    public static let rowHeight: CGFloat = 28
    public static let peekThickness: CGFloat = 6
    public static let peekLength: CGFloat = 72
    public static let hairline: CGFloat = 1 / 3
}

/// İzin verilen tek hareket dili: Apple spring'leri.
public enum Motion {
    public static let panel: Animation = .snappy(duration: 0.28)
    public static let value: Animation = .smooth(duration: 0.22)
    public static let confirm: Animation = .bouncy(duration: 0.32)

    /// Reduce Motion açıksa spring yerine sade fade.
    public static func adaptive(_ base: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : base
    }
}

/// Semantik tipografi ölçekleri. Hardcoded punto yok.
public extension Font {
    static let perchPanelTitle: Font = .system(.headline, design: .rounded)
    static let perchRowTitle: Font = .system(.body)
    static let perchCaption: Font = .system(.caption)
    static let perchMono: Font = .system(.caption, design: .monospaced)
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
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.perchRowTitle)
                if let subtitle {
                    Text(subtitle).font(.perchCaption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Metrics.grid)
            trailing
        }
        .frame(minHeight: Metrics.rowHeight)
    }
}

/// Her modülün `expandedView`'ını saran panel iskeleti.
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
        VStack(alignment: .leading, spacing: Metrics.grid) {
            HStack(spacing: Metrics.grid) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.perchPanelTitle)
                    if let subtitle {
                        Text(subtitle).font(.perchCaption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: Metrics.grid) { actions }
        }
        .padding(Metrics.gutter)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cornerOuter, style: .continuous)
                .fill(.background)
        )
    }
}

/// Kapalıyken kenarda duran ince ipucu şeridi. Asla etkileşimli değil.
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
        stack {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
            if let badge {
                Text(badge)
                    .font(.perchCaption)
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
        }
        .padding(Metrics.grid / 2)
        .background(
            RoundedRectangle(cornerRadius: Metrics.cornerInner, style: .continuous)
                .fill(.thinMaterial)
        )
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func stack<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if edge.isHorizontal {
            HStack(spacing: Metrics.grid / 2) { content() }
        } else {
            VStack(spacing: Metrics.grid / 2) { content() }
        }
    }
}
