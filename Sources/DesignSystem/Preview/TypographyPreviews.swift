#if DEBUG
import SwiftUI

/// Tipografi ölçeği ve izin verilen semantik renkler tek ekranda.
private struct TypographyGallery: View {
    var body: some View {
        EdgelarkSurface {
            VStack(alignment: .leading, spacing: Metrics.grid) {
                Text("Panel title").font(.edgelarkPanelTitle).foregroundStyle(.primary)
                Text("Row title").font(.edgelarkRowTitle).foregroundStyle(.primary)
                Text("Row value · 1,234").font(.edgelarkValue).foregroundStyle(.secondary)
                Text("Section title").font(.edgelarkSectionTitle).textCase(.uppercase).foregroundStyle(.secondary)
                Text("Subtitle and hint").font(.edgelarkCaption).foregroundStyle(.secondary)
                Text("128k · 42% · 03:12").font(.edgelarkMono).foregroundStyle(.secondary)
                EdgelarkBadge("42", tint: .accentColor)
                Divider()
                Text("Accent").font(.edgelarkRowTitle).foregroundStyle(.tint)
            }
            .padding(Metrics.gutter)
        }
        .padding(Metrics.gutter * 2)
        .frame(width: 320)
    }
}

#Preview("Typography") {
    TypographyGallery()
}
#endif
