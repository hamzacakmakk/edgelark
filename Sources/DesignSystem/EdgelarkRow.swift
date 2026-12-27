import SwiftUI

/// Panel içi satır. System Settings'in satır dili: solda sembol + başlık,
/// sağda değer.
///
/// VoiceOver için satırın tamamı tek öğedir; başlık, alt başlık ve sağdaki değer
/// birlikte okunur.
public struct EdgelarkRow<Trailing: View>: View {
    private let title: String
    private let symbol: String?
    private let symbolTint: Color?
    private let subtitle: String?
    private let trailing: Trailing

    /// - Parameters:
    ///   - title: Satırın başlığı.
    ///   - symbol: Solda gösterilen SF Symbol adı. `nil` ise sembol sütunu düşer.
    ///   - symbolTint: Sembolün rengi; `nil` ise ikincil. Yalnız durum taşıyan
    ///     satırlar (koşuyor, bekliyor) accent/uyarı rengi verir.
    ///   - subtitle: Başlığın altındaki ikincil satır.
    ///   - trailing: Sağdaki değer veya kontrol.
    public init(
        _ title: String,
        symbol: String? = nil,
        symbolTint: Color? = nil,
        subtitle: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.symbol = symbol
        self.symbolTint = symbolTint
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Metrics.grid) {
            if let symbol {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(symbolTint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                    .frame(width: Metrics.symbolColumn, alignment: .center)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: Metrics.grid / 4) {
                Text(title)
                    .font(.edgelarkRowTitle)
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.edgelarkCaption)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)

            Spacer(minLength: Metrics.grid)

            trailing
                .font(.edgelarkValue)
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: Metrics.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

public extension EdgelarkRow where Trailing == EmptyView {
    /// Sağ tarafı boş satır. Sözleşmedeki asıl imzanın kolaylık biçimidir.
    init(_ title: String, symbol: String? = nil, symbolTint: Color? = nil, subtitle: String? = nil) {
        self.init(title, symbol: symbol, symbolTint: symbolTint, subtitle: subtitle) { EmptyView() }
    }
}
