import SwiftUI

/// İçeriği kadar yer kaplayan, içerik sığmayınca kaydıran dikey ScrollView.
///
/// Sıradan `ScrollView` verilen tüm yüksekliği kapar; panellerde iki satırlık
/// içeriğin altında boş alan bırakıyordu. Bu görünüm içeriğin yüksekliğini ölçer
/// ve en fazla o kadar ister; üst sınırı üstteki `frame(maxHeight:)` koyar.
public struct HuggingScrollView<Content: View>: View {
    private let content: Content
    @State private var contentHeight: CGFloat = 0

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        ScrollView(.vertical) {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollIndicators(.automatic)
        // İçerik sığıyorken lastik gibi esnemesin: panel zaten içeriği kadar
        // kalıyor, sığan bir listede kaydırma jesti paneli sallıyordu.
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: contentHeight > 0 ? contentHeight : nil)
    }
}
