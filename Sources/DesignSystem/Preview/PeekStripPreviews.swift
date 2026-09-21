#if DEBUG
import SwiftUI

/// Dört kenarın ipucu şeridi. Şerit kenar boyunca uzanır, sembol ekranın içine bakar.
private struct PeekStripGallery: View {
    var body: some View {
        HStack(spacing: Metrics.gutter * 2) {
            PeekStrip(edge: .top, symbol: "sparkles", badge: "42%")
            PeekStrip(edge: .bottom, symbol: "music.note")
            PeekStrip(edge: .leading, symbol: "note.text", badge: "3")
            PeekStrip(edge: .trailing, symbol: "tray.full", tint: .accentColor)
        }
        .padding(Metrics.gutter * 2)
    }
}

#Preview("PeekStrip — dört kenar") {
    PeekStripGallery()
}

#Preview("PeekStrip — Reduce Transparency") {
    PeekStripGallery()
        .environment(\._accessibilityReduceTransparency, true)
}
#endif
