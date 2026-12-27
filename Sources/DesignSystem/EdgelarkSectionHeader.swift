import SwiftUI

/// Panel içi bölüm başlığı — Finder kenar çubuğu / System Settings dili:
/// büyük harfli ikincil caption, sağda isteğe bağlı adet veya değer.
///
/// Başlık ile satırlar arasında ek boşluk bırakılmaz; başlığın kendi yüksekliği
/// (`Metrics.sectionHeight`) nefes payıdır. Satırdan (`Metrics.rowHeight`)
/// alçaktır: aynı yükseklikte olunca başlık da bir satır gibi okunuyordu.
public struct EdgelarkSectionHeader<Trailing: View>: View {
    private let title: String
    private let trailing: Trailing

    /// - Parameters:
    ///   - title: Bölüm adı; büyük harfe çevrilerek gösterilir.
    ///   - trailing: Sağdaki adet/değer — genelde `EdgelarkBadge`.
    public init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: Metrics.grid) {
            Text(title)
                .font(.edgelarkSectionTitle)
                .textCase(.uppercase)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: Metrics.sectionHeight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

public extension EdgelarkSectionHeader where Trailing == EmptyView {
    /// Sağ tarafı boş bölüm başlığı.
    init(_ title: String) {
        self.init(title) { EmptyView() }
    }
}
