import SwiftUI

/// Panel boş durumu: simge + tek satır başlık + isteğe bağlı kısa açıklama ve tek düğme.
///
/// `ContentUnavailableView`'ın panel ölçeğine indirilmiş hâli: başlık satır
/// ölçeğinde, açıklama caption. Panel yine içeriği kadar kalır; boş durum paneli
/// şişirmez.
public struct PerchEmptyState<Action: View>: View {
    private let title: String
    private let symbol: String
    private let description: String?
    private let action: Action

    /// - Parameters:
    ///   - title: Tek satırlık başlık.
    ///   - symbol: SF Symbol adı.
    ///   - description: İsteğe bağlı bir–iki satır açıklama.
    ///   - action: İsteğe bağlı tek düğme; `.borderless` ve accent renkte çizilir.
    public init(
        _ title: String,
        symbol: String,
        description: String? = nil,
        @ViewBuilder action: () -> Action
    ) {
        self.title = title
        self.symbol = symbol
        self.description = description
        self.action = action()
    }

    public var body: some View {
        VStack(spacing: Metrics.grid / 2) {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                .padding(.bottom, Metrics.grid / 2)
            Text(title)
                .font(.perchRowTitle.weight(.semibold))
                .foregroundStyle(.primary)
            if let description {
                Text(description)
                    .font(.perchCaption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            action
                .buttonStyle(.borderless)
                .tint(.accentColor)
                .font(.perchRowTitle)
                .padding(.top, Metrics.grid / 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Metrics.grid * 2)
        .accessibilityElement(children: .combine)
    }
}

public extension PerchEmptyState where Action == EmptyView {
    /// Düğmesiz boş durum.
    init(_ title: String, symbol: String, description: String? = nil) {
        self.init(title, symbol: symbol, description: description) { EmptyView() }
    }
}
