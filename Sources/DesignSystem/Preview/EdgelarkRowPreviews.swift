#if DEBUG
import SwiftUI

/// Satır dilinin tüm biçimleri: yalın, alt başlıklı, halka değerli, kontrol değerli.
private struct EdgelarkRowGallery: View {
    @State private var enabled = true

    var body: some View {
        EdgelarkSurface {
            VStack(spacing: Metrics.grid) {
                EdgelarkRow("Claude Code", symbol: "sparkles") {
                    UsageRing(progress: 0.42, diameter: 20, lineWidth: 2.5)
                }
                Divider()
                EdgelarkRow("Codex", symbol: "chevron.left.forwardslash.chevron.right", subtitle: String(localized: "Resets in 3 h 12 min")) {
                    Text("78%").font(.edgelarkMono)
                }
                Divider()
                EdgelarkRow("Cursor", symbol: "cursorarrow.rays", subtitle: String(localized: "needs access"))
                Divider()
                EdgelarkRow(String(localized: "Edge sounds"), symbol: "speaker.wave.2") {
                    Toggle("", isOn: $enabled).labelsHidden().toggleStyle(.switch)
                }
            }
            .padding(Metrics.gutter)
        }
        .padding(Metrics.gutter * 2)
        .frame(width: 380)
    }
}

#Preview("EdgelarkRow") {
    EdgelarkRowGallery()
}
#endif
