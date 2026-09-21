#if DEBUG
import SwiftUI

/// Satır dilinin tüm biçimleri: yalın, alt başlıklı, halka değerli, kontrol değerli.
private struct PerchRowGallery: View {
    @State private var enabled = true

    var body: some View {
        PerchSurface {
            VStack(spacing: Metrics.grid) {
                PerchRow("Claude Code", symbol: "sparkles") {
                    UsageRing(progress: 0.42, diameter: 20, lineWidth: 2.5)
                }
                Divider()
                PerchRow("Codex", symbol: "chevron.left.forwardslash.chevron.right", subtitle: "3 sa 12 dk sonra sıfırlanır") {
                    Text("78%").font(.perchMono)
                }
                Divider()
                PerchRow("Cursor", symbol: "cursorarrow.rays", subtitle: "yetki gerekiyor")
                Divider()
                PerchRow("Kenar sesleri", symbol: "speaker.wave.2") {
                    Toggle("", isOn: $enabled).labelsHidden().toggleStyle(.switch)
                }
            }
            .padding(Metrics.gutter)
        }
        .padding(Metrics.gutter * 2)
        .frame(width: 380)
    }
}

#Preview("PerchRow") {
    PerchRowGallery()
}
#endif
