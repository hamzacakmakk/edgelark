import SwiftUI

/// Panel içi bölüm başlığı — Finder kenar çubuğu / System Settings dili:
/// büyük harfli ikincil caption, sağda isteğe bağlı adet veya değer.
///
/// Başlık ile satırlar arasında ek boşluk bırakılmaz; satır yüksekliğinin
/// kendisi (`Metrics.grid * 3`) nefes payıdır.
public struct PerchSectionHeader<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    /// - Parameters:
    ///   - title: Bölüm adı; büyük harfe çevrilerek gösterilir.
    ///   - trailing: Sağdaki adet/değer — genelde `PerchBadge`.
    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Metrics.grid) {
            Text(title)
                .font(.perchCaption.weight(.semibold))
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: Metrics.grid * 3)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

public extension PerchSectionHeader where Trailing == EmptyView {
    /// Sağ tarafı boş bölüm başlığı.
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}
