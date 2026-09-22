#if DEBUG
import SwiftUI

/// Tipografi ölçeği ve izin verilen semantik renkler tek ekranda.
private struct TypographyGallery: View {
    var body: some View {
        PerchSurface {
            VStack(alignment: .leading, spacing: Metrics.grid) {
                Text("Panel başlığı").font(.perchPanelTitle).foregroundStyle(.primary)
                Text("Satır başlığı").font(.perchRowTitle).foregroundStyle(.primary)
                Text("Satır değeri · 1 234").font(.perchValue).foregroundStyle(.secondary)
                Text("Bölüm başlığı").font(.perchSectionTitle).textCase(.uppercase).foregroundStyle(.secondary)
                Text("Alt başlık ve ipucu").font(.perchCaption).foregroundStyle(.secondary)
                Text("128k · 42% · 03:12").font(.perchMono).foregroundStyle(.secondary)
                PerchBadge("42", tint: .accentColor)
                Divider()
                Text("Accent").font(.perchRowTitle).foregroundStyle(.tint)
            }
            .padding(Metrics.gutter)
        }
        .padding(Metrics.gutter * 2)
        .frame(width: 320)
    }
}

#Preview("Tipografi") {
    TypographyGallery()
}
#endif
