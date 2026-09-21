import SwiftUI

/// Notlar modülünün kapalıyken kenarda görünen ipucu şeridi.
///
/// Rozet yalnız **tamamlanmamış** görev varken çıkar; sıfırsa rozet yok — boş bir
/// "0" göstermek gürültüdür. Şerit etkileşimli değildir, ekran okuyucudan gizlidir;
/// içerik panel açıldığında okunur.
public struct NotesPeek: View {
    private let edge: ScreenEdge
    private let unfinishedCount: Int

    public init(edge: ScreenEdge, unfinishedCount: Int) {
        self.edge = edge
        self.unfinishedCount = unfinishedCount
    }

    public var body: some View {
        PeekStrip(
            edge: edge,
            symbol: "note.text",
            tint: unfinishedCount > 0 ? .accentColor : .secondary,
            badge: badge
        )
        .animation(Motion.value, value: unfinishedCount)
    }

    /// 99'dan sonrası şeride sığmaz; "99+" gösterilir.
    private var badge: String? {
        guard unfinishedCount > 0 else { return nil }
        return unfinishedCount > 99 ? "99+" : "\(unfinishedCount)"
    }
}
