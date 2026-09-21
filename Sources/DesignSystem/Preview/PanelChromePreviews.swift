#if DEBUG
import SwiftUI

/// Panel iskeleti. Kenar `\.perchScreenEdge` ile verilir; alt kenarda başlık ve
/// eylem çubuğu yer değiştirir, yan kenarlarda eylemler kenara doğru hizalanır.
private struct PanelChromeSample: View {
    let edge: ScreenEdge

    var body: some View {
        PanelChrome(title: "Agent HUD", symbol: "bird", subtitle: "perch · main") {
            VStack(spacing: Metrics.grid) {
                PerchRow("Claude Code", symbol: "sparkles") {
                    UsageRing(progress: 0.42, diameter: 20, lineWidth: 2.5, active: true)
                }
                PerchRow("Codex", symbol: "chevron.left.forwardslash.chevron.right") {
                    UsageRing(progress: 0.78, diameter: 20, lineWidth: 2.5, waiting: true)
                }
            }
        } actions: {
            Button("Yenile") {}
            Button("Ayarlar…") {}
        }
        .buttonStyle(.accessoryBar)
        .perchScreenEdge(edge)
        .frame(width: PanelSize.compact.width)
        .padding(Metrics.gutter * 2)
    }
}

#Preview("PanelChrome — üst kenar") {
    PanelChromeSample(edge: .top)
}

#Preview("PanelChrome — alt kenar") {
    PanelChromeSample(edge: .bottom)
}

#Preview("PanelChrome — sol kenar") {
    PanelChromeSample(edge: .leading)
}

#Preview("PanelChrome — eylemsiz") {
    PanelChrome(title: "Notlar", symbol: "note.text", subtitle: "matchcut") {
        Text("Escape kaydeder ve kapatır.")
            .font(.perchCaption)
            .foregroundStyle(.secondary)
    }
    .frame(width: PanelSize.compact.width)
    .padding(Metrics.gutter * 2)
}
#endif
